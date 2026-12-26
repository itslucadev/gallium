import { fingerprint } from "./token";

const WINDOW_SECONDS = 600;
const MAX_REQUESTS = 5;

/**
 * Counts sign-ups per visitor in Cloudflare's cache, which needs no database.
 * Best effort: every data center counts for itself. Turnstile and the one mail per address
 * and day are the strict limits.
 */
export const isOverLimit = async (
  request: Request,
  secret: string,
  now: number
): Promise<boolean> => {
  const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
  const visitor = await fingerprint(ip, secret);
  const window = Math.floor(now / 1000 / WINDOW_SECONDS);
  const { origin } = new URL(request.url);
  const key = `${origin}/__rate/${visitor}/${window}`;
  const cache = await caches.open("waitlist-rate");
  const cached = await cache.match(key);
  const count = cached ? Number(await cached.text()) : 0;

  if (count >= MAX_REQUESTS) {
    return true;
  }

  await cache.put(
    key,
    new Response(String(count + 1), {
      headers: { "cache-control": `max-age=${WINDOW_SECONDS}` },
    })
  );

  return false;
};
