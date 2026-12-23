# Gallium website

Static Astro site in English (`/`) and German (`/de/`) with one Cloudflare Pages Function for the waitlist.

```sh
npm ci
npm run dev        # pages only, without the waitlist API
npm run check      # types, lint, format
npm test           # waitlist logic against fakes
npm run test:e2e   # builds, runs in Cloudflare's local runtime against fakes, sends no mail
npm run assets     # renders orb.webp, icon.png and share images again after a shader or headline change (Mac)
```

## Orb

`src/scripts/liquid-orb.frag.glsl` is the WebGL 2 port of `design/orb/liquid-orb.wgsl`.
It runs only while it is on screen, in a visible tab, not paused and without Reduce Motion, and renders fewer pixels on slow GPUs.
In every other case, and without WebGL 2, `public/orb.webp` stays.

## Waitlist

1. The form posts to `/api/waitlist`. The function checks origin, hidden field, consent, five sign-ups per connection in ten minutes, and Turnstile.
2. It sends a confirmation mail and stores nothing. The signed link carries address, language and expiry (two to three days) behind `#`, so no server log sees it.
3. The page behind the link has a button, because mail scanners open links. The button posts to `/api/waitlist/confirm`, which adds the contact and sends a welcome mail with a signed link to leave.
4. `/api/waitlist/leave` deletes the contact, or takes it off this list only if it is also in another segment of the same Resend account.

There is no database. Resend's idempotency key, a keyed hash of mailbox and UTC day, allows one confirmation mail per address and day.
The limit per connection uses Cloudflare's cache, counts per data center and is best effort.
The unsubscribe link in a Resend broadcast only marks the contact. Delete unsubscribed waitlist contacts after every broadcast, because the privacy notice promises deletion.
Resend's `unsubscribed` flag is global: someone who unsubscribed there and is also on another list stays unsubscribed after joining again.

## Setup, once

The waitlist stays closed, and the page says so, until the build settings below are complete. The function answers "closed" until its secrets are.

### Resend

1. API key **Sending access**, restricted to `mail.lucabecker.dev`: `RESEND_SENDING_KEY`.
2. API key **Full access**: `RESEND_CONTACTS_KEY`. Resend has no narrower permission that can write contacts, and this key reaches the whole account. A separate Resend team for Gallium would contain it.
3. Two segments, for example "Gallium waitlist EN" and "Gallium waitlist DE". Their ids: `RESEND_SEGMENT_EN`, `RESEND_SEGMENT_DE`.
4. A contact property `gallium_consent` of type string. It stores version, language and time of the consent.
5. Leave open and click tracking off for the domain (the default).

### Cloudflare

1. `npx wrangler login`, then `npx wrangler pages project create <project> --production-branch main`.
2. Turnstile widget (Managed) for the site's hostname: a site key and a secret key.
3. Function secrets, each with `npx wrangler pages secret put <NAME> --project-name <project>`:
   `RESEND_SENDING_KEY`, `RESEND_CONTACTS_KEY`, `RESEND_SEGMENT_EN`, `RESEND_SEGMENT_DE`,
   `MAIL_FROM` (for example `Gallium <gallium@mail.lucabecker.dev>`),
   `WAITLIST_SECRET` (`openssl rand -base64 48`; changing it breaks every link already sent),
   `TURNSTILE_SECRET_KEY`.
4. API token for GitHub with the single permission Account / Cloudflare Pages / Edit.
5. Once the own domain is attached: one WAF rate limiting rule on `/api/waitlist`.

### GitHub, environment `website`

| Name                                         | Kind                    | Value                                                                          |
| -------------------------------------------- | ----------------------- | ------------------------------------------------------------------------------ |
| `CLOUDFLARE_API_TOKEN`                       | secret                  | the token above                                                                |
| `LEGAL_NAME`, `LEGAL_ADDRESS`, `LEGAL_EMAIL` | secret                  | operator for imprint and privacy notice; address lines separated by `\|`       |
| `LEGAL_PROCESSING_EN`, `LEGAL_PROCESSING_DE` | variable                | checked wording on processor contracts, transfers to the USA and log retention |
| `CLOUDFLARE_ACCOUNT_ID`                      | variable                | account id                                                                     |
| `SITE_URL`                                   | variable                | public address, for example `https://<project>.pages.dev`                      |
| `TURNSTILE_SITE_KEY`                         | variable                | site key                                                                       |
| `CLOUDFLARE_PAGES_PROJECT`                   | **repository** variable | project name; switches deployment on                                           |

After that every change on `main` deploys. To publish a changed setting, run the workflow "Website" by hand.

## Comparison

`src/i18n/comparison.ts` holds the text and `sources.md` the evidence.
The section is off by default. After Lucas has approved the text, set the variable `SHOW_COMPARISON` to `true` in the GitHub environment `website`.
