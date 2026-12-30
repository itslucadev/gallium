/** Stands in for Resend and Turnstile. Keeps everything in memory and sends nothing. */
import { createServer } from "node:http";
import type { IncomingMessage } from "node:http";
import type { AddressInfo } from "node:net";
import { text } from "node:stream/consumers";

export interface SentMail {
  from: string;
  headers?: Record<string, string>;
  html: string;
  subject: string;
  text: string;
  to: string[];
}

export interface FakeContact {
  email: string;
  id: string;
  properties: Record<string, string>;
  segments: string[];
  unsubscribed: boolean;
}

interface Answer {
  body: object;
  status?: number;
}

interface ContactInput {
  email?: string;
  properties?: Record<string, string>;
  segments?: { id: string }[];
  unsubscribed?: boolean;
}

export const FAKE = {
  contactsKey: "re_fake_full",
  sendingKey: "re_fake_sending",
  turnstileSecret: "fake-turnstile-secret",
  turnstileToken: "human",
} as const;

const notFound: Answer = {
  body: { message: "Not found", name: "not_found", statusCode: 404 },
  status: 404,
};

export class FakeServices {
  contacts: FakeContact[] = [];
  mails: SentMail[] = [];
  /** Makes the next mail fail the way Resend reports an empty quota. */
  isQuotaEmpty = false;
  readonly #sent = new Map<string, string>();
  readonly #server = createServer(async (request, response) => {
    const { body, status = 200 } = this.#route(request, await text(request));

    response.writeHead(status, { "content-type": "application/json" });
    response.end(JSON.stringify(body));
  });

  async start(port = 0): Promise<string> {
    const { promise, resolve } = Promise.withResolvers<string>();

    this.#server.listen(port, "127.0.0.1", () => {
      // SAFETY: a server that listens on a port reports an AddressInfo.
      const { port: actual } = this.#server.address() as AddressInfo;

      resolve(`http://127.0.0.1:${actual}`);
    });

    return await promise;
  }

  stop(): void {
    this.#server.close();
  }

  reset(): void {
    this.contacts = [];
    this.mails = [];
    this.isQuotaEmpty = false;
    this.#sent.clear();
  }

  #route(request: IncomingMessage, body: string): Answer {
    const url = request.url ?? "/";

    if (url === "/state") {
      return { body: { contacts: this.contacts, mails: this.mails } };
    }

    if (url === "/siteverify") {
      // SAFETY: only our own server code posts here, with exactly these fields.
      const { response, secret } = JSON.parse(body) as Record<string, string>;

      return {
        body: {
          success:
            secret === FAKE.turnstileSecret && response === FAKE.turnstileToken,
        },
      };
    }

    if (!request.headers["user-agent"]) {
      return { body: { name: "validation_error" }, status: 403 };
    }

    const isMail = url === "/emails";
    const key = request.headers.authorization?.replace("Bearer ", "");

    // The sending key may only send, as at Resend.
    if (key !== (isMail ? FAKE.sendingKey : FAKE.contactsKey)) {
      return { body: { name: "restricted_api_key" }, status: 401 };
    }

    return isMail
      ? this.#send(String(request.headers["idempotency-key"]), body)
      : this.#contact(request.method ?? "GET", url, body);
  }

  #send(key: string, body: string): Answer {
    if (this.isQuotaEmpty) {
      return { body: { name: "daily_quota_exceeded" }, status: 429 };
    }

    const earlier = this.#sent.get(key);

    if (earlier !== undefined) {
      return earlier === body
        ? { body: { id: "same" } }
        : { body: { name: "invalid_idempotent_request" }, status: 409 };
    }

    this.#sent.set(key, body);
    // SAFETY: only our own server code posts here, with a mail it built itself.
    this.mails.push(JSON.parse(body) as SentMail);

    return { body: { id: "new" } };
  }

  #contact(method: string, url: string, body: string): Answer {
    const [who, list, segment] = url
      .split("/")
      .slice(2)
      .map((part) => decodeURIComponent(part));

    // SAFETY: only our own server code posts here, with exactly these fields.
    const input = (body ? JSON.parse(body) : {}) as ContactInput;

    if (!who) {
      const contact: FakeContact = {
        email: input.email ?? "",
        id: crypto.randomUUID(),
        properties: input.properties ?? {},
        segments: input.segments?.map(({ id }) => id) ?? [],
        unsubscribed: input.unsubscribed ?? false,
      };

      this.contacts.push(contact);

      return { body: { id: contact.id, object: "contact" }, status: 201 };
    }

    const contact = this.contacts.find(
      ({ email, id }) => email === who || id === who
    );

    if (!contact) {
      return notFound;
    }

    if (list) {
      return FakeServices.#segments(contact, method, segment);
    }

    if (method === "DELETE") {
      this.contacts = this.contacts.filter(({ id }) => id !== contact.id);
    } else if (method === "PATCH") {
      Object.assign(contact.properties, input.properties);
      contact.unsubscribed = input.unsubscribed ?? contact.unsubscribed;
    }

    return { body: { ...contact, object: "contact" } };
  }

  static #segments(contact: FakeContact, method: string, segment = ""): Answer {
    if (method === "GET") {
      return {
        body: { data: contact.segments.map((id) => ({ id })), has_more: false },
      };
    }

    const others = contact.segments.filter((id) => id !== segment);

    contact.segments = method === "POST" ? [...others, segment] : others;

    return { body: { id: segment } };
  }
}
