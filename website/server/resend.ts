import type { WaitlistConfig } from "./env";

/** Resend rejects requests without a User-Agent. */
const USER_AGENT = "gallium-website/1.0";

export class ResendError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string) {
    super(`Resend answered ${status} ${code}`);
    this.name = "ResendError";
    this.status = status;
    this.code = code;
  }
}

export interface Mail {
  headers?: Record<string, string>;
  html: string;
  subject: string;
  text: string;
  to: string;
}

interface Contact {
  id: string;
  unsubscribed: boolean;
}

interface SegmentList {
  data: { id: string }[];
  has_more: boolean;
}

interface CallOptions {
  body?: string;
  idempotencyKey?: string;
  key: string;
  method: "DELETE" | "GET" | "PATCH" | "POST";
  path: string;
}

const CONSENT_PROPERTY = "gallium_consent";

const call = async (
  config: WaitlistConfig,
  { body, idempotencyKey, key, method, path }: CallOptions
): Promise<Response> => {
  const headers = new Headers({
    authorization: `Bearer ${key}`,
    "user-agent": USER_AGENT,
  });

  if (body) {
    headers.set("content-type", "application/json");
  }

  if (idempotencyKey) {
    headers.set("idempotency-key", idempotencyKey);
  }

  const response = await fetch(`${config.resendUrl}${path}`, {
    body,
    headers,
    method,
  });

  if (response.ok) {
    return response;
  }

  let code = "unknown";

  try {
    const error = await response.json<{ name?: string }>();

    code = error.name ?? code;
  } catch {
    // A body that is not JSON carries no error name.
  }

  throw new ResendError(response.status, code);
};

const isRepeat = (error: ResendError): boolean =>
  error.code === "invalid_idempotent_request" ||
  error.code === "concurrent_idempotent_requests";

/** Sends a mail once per key and 24 hours. A repeat counts as sent. */
export const sendMail = async (
  config: WaitlistConfig,
  mail: Mail,
  idempotencyKey: string
): Promise<void> => {
  try {
    await call(config, {
      body: JSON.stringify({ ...mail, from: config.from, to: [mail.to] }),
      idempotencyKey,
      key: config.sendingKey,
      method: "POST",
      path: "/emails",
    });
  } catch (error) {
    if (error instanceof ResendError && isRepeat(error)) {
      return;
    }

    throw error;
  }
};

const contacts = async (
  config: WaitlistConfig,
  options: Omit<CallOptions, "key">
): Promise<Response> =>
  await call(config, {
    ...options,
    key: config.contactsKey,
    path: `/contacts${options.path}`,
  });

/** Returns `null` when Resend does not know the contact. */
const orMissing = async (
  request: Promise<Response>
): Promise<Response | null> => {
  try {
    return await request;
  } catch (error) {
    if (error instanceof ResendError && error.status === 404) {
      return null;
    }

    throw error;
  }
};

/** Segments of the contact that this site does not own: other lists in the same Resend account. */
const hasOtherSegments = (
  config: WaitlistConfig,
  { data, has_more: hasMore }: SegmentList
): boolean => {
  const own = new Set(Object.values(config.segments));

  return hasMore || data.some(({ id }) => !own.has(id));
};

const listSegments = async (
  config: WaitlistConfig,
  id: string
): Promise<SegmentList | null> => {
  const response = await orMissing(
    contacts(config, { method: "GET", path: `/${id}/segments` })
  );

  return response ? await response.json<SegmentList>() : null;
};

interface Joining {
  consent: string;
  email: string;
  lang: keyof WaitlistConfig["segments"];
}

const updateContact = async (
  config: WaitlistConfig,
  contact: Contact,
  { consent, lang }: Joining
): Promise<void> => {
  const segments = await listSegments(config, contact.id);

  // `unsubscribed` is global. A new consent for Gallium must not revive other lists.
  const canResubscribe =
    contact.unsubscribed &&
    segments !== null &&
    !hasOtherSegments(config, segments);

  const properties = { [CONSENT_PROPERTY]: consent };

  await contacts(config, {
    body: JSON.stringify(
      canResubscribe ? { properties, unsubscribed: false } : { properties }
    ),
    method: "PATCH",
    path: `/${contact.id}`,
  });
  await contacts(config, {
    method: "POST",
    path: `/${contact.id}/segments/${config.segments[lang]}`,
  });

  const otherLang = config.segments[lang === "en" ? "de" : "en"];

  if (segments?.data.some(({ id }) => id === otherLang)) {
    await contacts(config, {
      method: "DELETE",
      path: `/${contact.id}/segments/${otherLang}`,
    });
  }
};

/** Adds the confirmed address to the list of its language and returns the contact id. */
export const joinList = async (
  config: WaitlistConfig,
  joining: Joining
): Promise<string> => {
  const found = await orMissing(
    contacts(config, {
      method: "GET",
      path: `/${encodeURIComponent(joining.email)}`,
    })
  );

  if (found) {
    const contact = await found.json<Contact>();

    await updateContact(config, contact, joining);

    return contact.id;
  }

  const created = await contacts(config, {
    body: JSON.stringify({
      email: joining.email,
      properties: { [CONSENT_PROPERTY]: joining.consent },
      segments: [{ id: config.segments[joining.lang] }],
      unsubscribed: false,
    }),
    method: "POST",
    path: "",
  });

  const { id } = await created.json<{ id: string }>();

  return id;
};

/**
 * Takes the contact off the waitlist. The contact itself is deleted unless another list in the
 * same Resend account still uses it.
 */
export const leaveList = async (
  config: WaitlistConfig,
  contactId: string
): Promise<void> => {
  const path = `/${encodeURIComponent(contactId)}`;
  const segments = await listSegments(config, encodeURIComponent(contactId));

  if (!segments) {
    return;
  }

  if (!hasOtherSegments(config, segments)) {
    await orMissing(contacts(config, { method: "DELETE", path }));

    return;
  }

  // Removing both lists covers a long segment list that Resend returns in pages.
  await Promise.all(
    Object.values(config.segments).map((id) =>
      orMissing(
        contacts(config, { method: "DELETE", path: `${path}/segments/${id}` })
      )
    )
  );
};
