# Releases

A version tag makes a release: GitHub Actions builds the app, signs it with Developer ID, has Apple notarize it, packs `Gallium.dmg` and publishes it with a signed update feed. Installed apps read that feed through Sparkle. If signing, notarization or a check fails, nothing is published.

## Make a release

1. Set `MARKETING_VERSION` in `project.yml` (`1.2.3`; it is also the build number).
2. Write what changed, for users, in `scripts/release/notes/<version>.en.md` and `<version>.de.md`.
3. Run the UI tests on a free Mac (AGENTS.md) and the dry run below. Merge to `main`.
4. Tag that commit: `git tag v1.2.3 && git push origin v1.2.3`.
5. Approve the job "Sign and notarize" on the run's page.
6. Open the DMG on another Mac, and let an older installed version update itself: it must keep its permissions and settings.

A failed run published nothing. For a passing problem (Apple or GitHub down) re-run the failed jobs. For a real one delete the tag (`git push --delete origin v1.2.3`), fix, and tag again. A published version is never replaced: publish a higher one.

**Dry run**, without keys or Apple, in a clean checkout. It signs ad hoc, updates 0.0.1 to 0.0.2 in a temporary folder, and checks that changed or wrongly signed updates are refused:

```sh
ADHOC=1 scripts/release/release build
scripts/release/test-update
```

**Without CI**, on a Mac with the keys from the setup below in its login keychain:

```sh
export APPLE_TEAM_ID=<team ID>
scripts/release/release build sign
scripts/release/release publish      # needs the pushed tag
```

## How it is protected

| Job | Has | Does not have |
| --- | --- | --- |
| Build | source and dependencies | any secret |
| Sign and notarize | the secrets, after approval | write access to the repository; code from the build is signed but never run |
| Publish | write access for the release | the signing secrets |

- The workflow starts only from a version tag on a commit of `main`. The secrets belong to the environment `release`, which accepts only version tags. Pull requests, also from forks, can reach neither.
- The certificate lives in a temporary keychain that is deleted even when the job fails. Secrets travel through standard input or private files, never through arguments.
- Sparkle's tools see the update key, so they come from a download with a pinned checksum. Raising Sparkle in `project.yml` means raising `scripts/release/sparkle-tools` too; it stops otherwise.

## What the app may do

Hardened runtime, library validation on, no sandbox: a sandboxed app cannot control other apps.

| Ability | What it needs | Entitlement |
| --- | --- | --- |
| Microphone | `NSMicrophoneUsageDescription`, the user's consent | `com.apple.security.device.audio-input`, the only one |
| System audio (echo cancelling) | `NSAudioCaptureUsageDescription`, consent | none |
| Reading and controlling other apps | consent for Accessibility | none |
| Seeing the screen | consent for Screen Recording | none |
| Opening apps and pages, starting installed agents | nothing | none |

`com.apple.security.automation.apple-events` is missing on purpose: Gallium sends no Apple events. `scripts/release/verify` stops a release whose entitlements differ from `App/Gallium.entitlements`.

macOS ties permissions to the app's designated requirement: bundle ID, Developer ID, team. It names no single certificate, so a new certificate of the same team keeps them. `verify` compares the requirement with the expected text on every release. Never change the bundle ID or the team.

Sparkle's XPC services are removed, because only sandboxed apps use them. `Autoupdate`, `Updater.app` and the framework are signed one by one, from the inside out.

## Updates

- Sparkle asks on the second launch whether to check automatically. Until then only "Check for Updates…" in the menu looks. No system profile is sent; GitHub sees the IP address and the versions of Gallium and Sparkle.
- The feed is `appcast.xml` of the latest release. Feed, notes and download are signed with the update key, and the app checks them before it unpacks anything.
- A build without `SPARKLE_PUBLIC_ED_KEY` has no updates and hides the menu item.

## Setup, once

Nothing here costs money beyond the Apple membership. Work in a private folder, and delete it at the end:

```sh
mkdir -m 700 ~/gallium-signing && cd ~/gallium-signing && umask 077
```

### 1. Developer ID certificate

*Whoever has its private key can sign software in your name.* Apple allows five of them. The old one expires on 1 February 2027 and its key is not on this Mac, so it cannot be used. Apps signed before a certificate expires keep working.

Apple reserves this for the Account Holder ([help](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)). `asc certificates create --certificate-type DEVELOPER_ID_APPLICATION_G2` exists, but an API key is not the Account Holder and is reported to be refused with a 403. So use the website.

```sh
# Private key and request. The key never leaves this Mac unencrypted.
openssl req -new -newkey rsa:2048 -nodes -keyout developer-id.key -out developer-id.csr -subj "/CN=Gallium Developer ID"
```

On [developer.apple.com/account/resources/certificates/add](https://developer.apple.com/account/resources/certificates/add) choose **Developer ID Application**, then **G2 Sub-CA**, upload `developer-id.csr` and save the download as `developer-id.cer` in the folder. Then:

```sh
# Certificate, key and Apple's intermediate certificate in one file with a random password.
curl -fsSO https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer
openssl x509 -inform der -in developer-id.cer -out developer-id.pem
openssl x509 -inform der -in DeveloperIDG2CA.cer -out g2.pem
openssl rand -hex 32 > p12-password
/usr/bin/openssl pkcs12 -export -inkey developer-id.key -in developer-id.pem -certfile g2.pem -out developer-id.p12 -passout file:p12-password
openssl x509 -in developer-id.pem -noout -subject -issuer -enddate     # issuer must say OU=G2; OU of the subject is the team ID
```

### 2. Notarization key

*Lets CI send software to Apple for its malware check.* Apple cannot limit it to one app: with the role Developer it also reaches your other apps in App Store Connect, with that role's rights. It cannot create a Developer ID certificate.

In [App Store Connect > Users and Access > Integrations](https://appstoreconnect.apple.com/access/integrations/api) create a **team key** named `gallium-notary` with the role **Developer** (reported to be enough; Apple does not document the minimum, and `store-credentials` or the first run shows it). Individual keys do not work with `notarytool`. The download works once; save it as `notary.p8` in the folder. Note the key ID and the issuer ID.

### 3. Update key

*Installed apps accept only updates signed with it.* This stores the private key in your login keychain, under the account "gallium", and prints the public one:

```sh
tools=$(~/Developer/gallium/scripts/release/sparkle-tools)
$tools/generate_keys --account gallium
$tools/generate_keys --account gallium -x sparkle-key
```

Put the public key into `SPARKLE_PUBLIC_ED_KEY` in `project.yml`; it is not secret.

### 4. GitHub

*The environment holds the secrets back until you approve a run; the tag rule lets only you create version tags; immutable releases stop anyone from swapping a published download.*

```sh
repo=itslucadev/gallium
gh api -X PUT repos/$repo/environments/release --input - <<JSON
{ "reviewers": [{ "type": "User", "id": $(gh api user --jq .id) }], "prevent_self_review": false,
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true } }
JSON
gh api -X POST repos/$repo/environments/release/deployment-branch-policies -f name='v*.*.*' -f type=tag
gh api -X POST repos/$repo/rulesets --input - <<'JSON'
{ "name": "Version tags", "target": "tag", "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/tags/v*"], "exclude": [] } },
  "rules": [{ "type": "creation" }, { "type": "update" }, { "type": "deletion" }],
  "bypass_actors": [{ "actor_type": "RepositoryRole", "actor_id": 5, "bypass_mode": "always" }] }
JSON
gh api -X PUT repos/$repo/immutable-releases

base64 -i developer-id.p12       | gh secret set DEVELOPER_ID_P12          --repo $repo --env release
gh secret set DEVELOPER_ID_P12_PASSWORD --repo $repo --env release < p12-password
gh secret set NOTARY_KEY                --repo $repo --env release < notary.p8
gh secret set NOTARY_KEY_ID             --repo $repo --env release      # asks for the value
gh secret set NOTARY_ISSUER_ID          --repo $repo --env release      # asks for the value
gh secret set SPARKLE_PRIVATE_KEY       --repo $repo --env release < sparkle-key
gh variable set APPLE_TEAM_ID           --repo $repo --env release      # asks for the value
```

Then switch off "Allow administrators to bypass configured protection rules" in Settings > Environments > release.

### 5. Back up and clean up

Store `developer-id.p12`, `p12-password`, `notary.p8` and `sparkle-key` in your password manager. GitHub never shows a secret again. Then `rm -rf ~/gallium-signing`.

Only to release without CI: before deleting, `open developer-id.p12` (adds it to the login keychain) and `xcrun notarytool store-credentials gallium-notary --key notary.p8 --key-id <key ID> --issuer <issuer ID>`.

## A key is lost or leaked

Never replace the certificate and the update key in the same release. An installed app accepts a change of one only because the other still matches.

| Key | Lost | Leaked |
| --- | --- | --- |
| Developer ID | Create a new certificate (setup 1), replace the two secrets. Users notice nothing. | First release a version signed with a new certificate and give users time to update. Then revoke the old one: revoking stops **every** app signed with it, also installed ones. Revoke at once if malware signed with it is around. |
| Update key | New key (setup 3, account `gallium-2`), new public key in `project.yml`, release. Installed apps reject the new feed at first and accept it after 20 days without a valid one, because the DMG is notarized and from the same team. | The same, at once. The key alone is not enough for an attacker: they also need write access to the releases. |
| Notarization key | New key (setup 2), replace the three secrets. | Revoke it in App Store Connect first, then the same. |
| Certificate and update key together | Users have to download the new version by hand. | The same, and revoke the certificate. |

After any leak also check the GitHub account: sessions, tokens, the runs of "Release" and the published files.
