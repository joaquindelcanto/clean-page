# Maintaining Clean Page

How Clean Page is built, released and signed, where every credential lives, and how to keep the project going, written so that someone who has never used Claude could take over.

**This file contains no passwords or keys, only where they are and how to replace them. Never add a secret value here.** The repository is public.

Last updated: December 16, 2026 (Clean Page 1.1.1; signed releases and in-app updates tested end to end).

---

## 1. The pieces

| What | Where |
|---|---|
| Source code | GitHub, public: https://github.com/joaquindelcanto/clean-page |
| Working copy | `~/Development/Projects/Claude/clean-page` on Joaquin's Mac (synced with GitHub Desktop) |
| Releases (downloads for users) | https://github.com/joaquindelcanto/clean-page/releases (newest: `/releases/latest/download/Clean-Page.dmg`) |
| Automatic builds | GitHub Actions: https://github.com/joaquindelcanto/clean-page/actions |
| Secrets used by the builds | Repository Settings > Secrets and variables > Actions |
| Apple developer account | https://developer.apple.com/account (individual membership, Team ID `65X6425BY6`) |
| Technical notes on the app itself | `docs/HANDOFF.md` (how the image processing and interface work, history of decisions) |

Folders: `Core/` (image-processing engine in C, shared by all platforms), `Shared/` (Swift shared by the Mac and future iPhone/iPad apps), `macOS/` (the Mac app and its build scripts), `.github/workflows/` (GitHub's build instructions), `docs/`, `tools/` (test scripts). The photos in `Samples/` and `Tests/` stay on the Mac only and are not in git.

## 2. Building on your own Mac

Needs Xcode (free from the Mac App Store; open it once to accept its license).

1. Double-click `macOS/Build Clean Page.command`.
2. It produces `macOS/build/Clean Page.app` and `macOS/Clean Page.dmg`, and opens the app.
3. If it fails, the details are in `macOS/build/build-log.txt`.

These everyday builds are signed "ad hoc" (no Apple certificate) and are for testing. Builds to give to other people come from GitHub (section 4).

## 3. Automatic builds (GitHub Actions)

Two workflows in `.github/workflows/`:

- **`build.yml`** builds the app on every push to `main` that changes the code. A red X on the Actions page means the code no longer builds; open the run to see why. It uses no secrets.
- **`release.yml`** builds, signs, notarizes and publishes a version (section 4).

Both run on GitHub's Intel Macs (`macos-15-intel`), because its Apple Silicon machines were often fully booked in December 2026. The app is built for both kinds of Mac either way. **GitHub expects to offer Intel machines until about August 2027:** before then, change `macos-15-intel` to `macos-15` (or a newer label) in both files. Builds cost nothing because the repository is public.

## 4. Publishing a new version

1. Make sure the latest code is on GitHub and its build on the Actions page is green.
2. On GitHub, go to Releases > **Draft a new release**.
3. **Choose a tag:** type a new version number starting with `v` and higher than the last one (e.g. `v1.2`), choose "Create new tag", target `main`.
4. **Title:** `Clean Page 1.2`. **Description:** what's new, in plain language. This text is also shown in the app's update window (it may use Markdown such as `**bold**` and `- lists`).
5. Click **Publish release**.
6. GitHub's release build starts automatically and takes about 5 to 15 minutes (Apple's notarization is the slow part). Watch it on the Actions page. When it is done, `Clean-Page.dmg` and `appcast.xml` appear on the release.
7. Within a day, everyone's Clean Page offers the update (or immediately with Clean Page > Check for Updates…).

People who still have a "1.0 (1)" copy (the first .dmg, or a local test build from before December 15) have no updater: they need to download the newest version once from the link above. To check which copy you are running, see Clean Page > About Clean Page; local test builds in `macOS/build/` can be opened by Spotlight or the Dock by mistake.

What the release build does, in order: checks the update key; imports the Developer ID certificate into a temporary keychain; builds the app with the version number from the tag; signs the app and its update framework with the Developer ID certificate; signs the disk image; sends it to Apple for notarization and waits; staples Apple's approval to the disk image and checks it the way a Mac would; signs the disk image with the update key; writes `appcast.xml`; uploads both files; deletes the temporary keychain. If any step fails, nothing is published, and the run's log says which secret or step to fix (see section 8).

To rebuild an existing version (for example after fixing a secret): Actions > Release Mac app > Run workflow, and enter the tag (e.g. `v1.2`).

Version numbers: the name (1.2) comes from the tag; the build number, which the updater compares, is the number of commits, so it always goes up.

## 5. How in-app updates work

Clean Page uses **Sparkle** (https://sparkle-project.org), version 2.11.0, set in `macOS/Sparkle.sh` together with the download's checksum. Once a day, and from Clean Page > Check for Updates…, the app reads `https://github.com/joaquindelcanto/clean-page/releases/latest/download/appcast.xml`. If it describes a newer build, the app shows the release notes and offers to install. It only installs a download whose signature matches the public key in `macOS/Info.plist` (`SUPublicEDKey`), and, because releases are now Apple-signed, Sparkle also expects later versions to be signed by the same Apple team.

To move to a newer Sparkle: change `SPARKLE_VERSION` and `SPARKLE_SHA256` in `macOS/Sparkle.sh` (the checksum is listed with each Sparkle release on GitHub), build, and test an update before publishing.

## 6. Credentials

None of these values are in the repository. GitHub secrets can be replaced but never read back, so **the copies on your Mac are the only backups**.

### 6.1 Update-signing key (Sparkle EdDSA key): the most important one

| | |
|---|---|
| What it does | Proves to everyone's Clean Page that an update really comes from you. |
| Created | December 15, 2026, with `macOS/Set Up Updates.command` (runs Sparkle's `generate_keys`). |
| Private half | Mac login Keychain, item "Private key for signing Sparkle updates"; and GitHub secret `SPARKLE_PRIVATE_KEY`. |
| Public half | `SUPublicEDKey` in `macOS/Info.plist` (public by design). |
| Expires | Never. |
| If lost | Serious. Installed copies only accept updates signed with this key, so without it they can't be updated, and everyone would have to download a new version by hand. GitHub can't give it back. **Keep a backup** (section 7). |
| If leaked | Someone could sign a fake update; they would still need to publish it in your GitHub releases. Make a new key and switch to it as Sparkle's documentation on changing keys describes; ask for help. |
| To set it up again on a new Mac | With the backup file: run Sparkle's `generate_keys -f <file>` (in `macOS/build/Sparkle-2.11.0/bin/` after one local build) to import it into the Keychain. |

### 6.2 Developer ID Application certificate (Apple signing)

| | |
|---|---|
| What it does | Lets macOS confirm the app comes from you, so it opens without warnings. |
| Name | "Developer ID Application: JOAQUIN DELCANTO (65X6425BY6)" |
| Created | December 15, 2026, on https://developer.apple.com/account/resources/certificates (type Developer ID Application, Developer ID - G2), from a certificate request made in Keychain Access > Certificate Assistant. Xcode refused to create it ("only the Account Holder"), a known Xcode problem. |
| Stored | Certificate and its private key in the Mac login Keychain (My Certificates). GitHub secrets `MACOS_CERTIFICATE_P12` (the exported .p12 file, base64 encoded) and `MACOS_CERTIFICATE_PASSWORD` (a random password made up by the setup script; it only protects that export and is not kept anywhere else). |
| Needs | Apple's "Developer ID - G2" intermediate certificate in the Keychain (https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer). The release build installs its own copy. |
| Expires | See the expiry date in Keychain Access. Copies signed before it expires keep working. |
| To replace | Create a new one on the developer website (Apple allows up to five), add it to the Keychain, and run `macOS/Set Up Apple Signing.command` again. Same team, so updates keep working. |
| If leaked | Revoke it on the developer website and create a new one; contact Apple Developer Support if the app may be affected. |

### 6.3 Notarization login

| GitHub secret | What | Where it comes from |
|---|---|---|
| `APPLE_ID` | The Apple ID email of the developer membership | |
| `APPLE_APP_PASSWORD` | An app-specific password, labelled "Clean Page on GitHub" | https://account.apple.com > Sign-In and Security > App-Specific Passwords. Can be revoked there at any time. **Changing your Apple ID password revokes it**: make a new one and replace the secret. |
| `APPLE_TEAM_ID` | `65X6425BY6` | Not secret (it is inside every signed app); kept with the others for convenience. |

### 6.4 Accounts

- **GitHub account** (joaquindelcanto): whoever controls it can publish updates to everyone. Keep two-factor sign-in on. The Claude GitHub App has access to this repository only; remove it under GitHub Settings > Applications if no longer wanted.
- **Apple ID / Apple Developer Program**: keep two-factor sign-in on.

To add or replace secrets: repository Settings > Secrets and variables > Actions. Use the setup scripts, which move each value from the Mac to GitHub without showing it or saving it in the project:
- `macOS/Set Up Updates.command`: the update key.
- `macOS/Set Up Apple Signing.command`: the five Apple signing secrets.

## 7. Backups (do this once)

1. **Update key:** run `macOS/build/Sparkle-2.11.0/bin/generate_keys -x ~/Desktop/sparkle-key.txt` in Terminal, store the file's contents somewhere safe and private (for example a secure note in the Passwords app, or a password manager), then delete the file.
2. **Developer ID certificate:** export it from Keychain Access (My Certificates > select it > File > Export Items… > .p12, with a strong password) and keep the file and its password together in the same safe place. If it is lost, a new certificate can be made instead (6.2), so this is a convenience.
3. Time Machine also backs up the login Keychain.

## 8. Things that need attention over time

| When | What | What happens if ignored |
|---|---|---|
| Every year | Renew the Apple Developer Program membership. | Releases fail at the signing or notarization step. Copies already installed keep working. |
| When Apple asks | Accept new agreements at https://developer.apple.com/account (and App Store Connect). | Certificate creation and notarization fail until accepted. |
| Before the certificate expires | Replace the Developer ID certificate (6.2). | Releases fail at signing. |
| Before about August 2027 | Move both workflows off `macos-15-intel` (section 3). | Builds stop starting. |
| Now and then | Update Sparkle (section 5) and the actions used in the workflows (`actions/checkout`, `actions/upload-artifact`). | Eventually, GitHub warnings or failing builds. |
| After changing your Apple ID password | New app-specific password (6.3). | Notarization fails. |

When a release fails, the first red step in the run says what is wrong:
- "Check the update key" fails: `SPARKLE_PRIVATE_KEY` is missing or doesn't match `Info.plist`.
- "Import the Developer ID certificate" fails: certificate, password, Team ID or Apple login is wrong or expired; the message names which.
- "Notarize with Apple" fails: the log shows Apple's reason. Most often an agreement to accept or an expired membership.
- A run stays "Queued" for a long time: GitHub has no free machine of that type; wait, or start it again on another machine type (Run workflow > runner).

## 9. Other documentation

- `docs/HANDOFF.md`: detailed technical notes on the app (image processing, interface, file formats, decisions and their reasons), kept up to date with every change.
- `macOS/Read Me First.txt`: the instructions included in the .dmg for users.
- The claude.ai project "Artwork Photo Cleanup" keeps copies of the handoff notes and the plan for the iPhone/iPad version.
