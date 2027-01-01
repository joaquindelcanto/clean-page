# Maintaining Clean Page

How Clean Page is built, released and signed, where every credential lives, and how to keep the project going, written so that someone who has never used Claude could take over.

**This file contains no passwords or keys, only where they are and how to replace them. Never add a secret value here.** The repository is public.

Last updated: January 1, 2027 (Android groundwork on the branch `away/android`: the `android/` folder, `android.yml` and the Android tool versions to keep current; earlier, December 22, 2026: private feedback repository, report notes, the feedback server on Cloudflare).

---

## 1. The pieces

| What | Where |
|---|---|
| Source code | GitHub, public: https://github.com/joaquindelcanto/clean-page |
| Working copy | `~/Development/Projects/Claude/clean-page` on Joaquin's Mac (synced with GitHub Desktop) |
| Releases (downloads for users) | https://github.com/joaquindelcanto/clean-page/releases (newest: `/releases/latest/download/` followed by `Clean-Page.dmg`, `Clean-Page-Windows.zip` or `Clean-Page-Ubuntu-amd64.deb`) |
| Automatic builds | GitHub Actions: https://github.com/joaquindelcanto/clean-page/actions |
| Secrets used by the builds | Repository Settings > Secrets and variables > Actions |
| Apple developer account | https://developer.apple.com/account (individual membership, Team ID `65X6425BY6`) |
| iPhone/iPad app, testers | App Store Connect: https://appstoreconnect.apple.com (app "Clean Page", bundle ID `app.cleanpage.CleanPage`), TestFlight tab |
| Privacy policy (linked from App Store Connect) | https://github.com/joaquindelcanto/clean-page/blob/main/PRIVACY.md (the file `PRIVACY.md`; update it, and its date, if the apps ever collect or send anything new) |
| Technical notes on the app itself | `docs/HANDOFF.md` (how the image processing and interface work, history of decisions) |
| Feedback reports (Send Feedback) | A small program and database on Cloudflare, in Joaquin's Cloudflare account: https://dash.cloudflare.com > Workers & Pages > `clean-page-feedback` (database: Storage & Databases > D1 > `clean-page-feedback`). Reports are read at https://clean-page-feedback.joaquin-delcanto.workers.dev/admin with the feedback key. The apps send to that address (`Shared/Feedback.swift`, `desktop/CleanPage.Shared/Feedback.cs`). Code in `server/`. |

Folders: `server/` (the feedback server: `src/worker.js`, the database's tables in `migrations/`), `Core/` (image-processing engine in C, shared by all platforms), `Shared/` (Swift shared by the Mac and iPhone/iPad apps), `macOS/` (the Mac app and its build scripts), `iOS/` (the iPhone/iPad app; `iOS/project.yml` describes its Xcode project), `desktop/` (the Windows and Ubuntu apps, written in C# with .NET 10, and their packaging), `android/` (the Android app, started January 2027: Kotlin, with the same engine built by Android's NDK), `.github/workflows/` (GitHub's build instructions), `docs/`, `tools/` (test scripts). The photos in `Samples/` and `Tests/` stay on the Mac only and are not in git.

## 2. Building on your own Mac

Needs Xcode (free from the Mac App Store; open it once to accept its license).

1. Double-click `macOS/Build Clean Page.command`.
2. It produces `macOS/build/Clean Page.app` and `macOS/Clean Page.dmg`, and opens the app.
3. If it fails, the details are in `macOS/build/build-log.txt`.

These everyday builds are signed "ad hoc" (no Apple certificate) and are for testing. Builds to give to other people come from GitHub (section 4).

The iPhone/iPad app is built by GitHub too (section 3), so Xcode is never needed for it. To open it in Xcode anyway: `brew install xcodegen`, then in Terminal `cd iOS && xcodegen generate`, and open `iOS/CleanPage.xcodeproj` (made from `iOS/project.yml`; it is not kept in git). Plug in the iPhone, pick it at the top of the window and press Run.

The Windows and Ubuntu versions are built only by GitHub (section 3); you don't need a Windows or Linux computer. A developer who wants to build them by hand needs the .NET 10 SDK: on Ubuntu, `desktop/linux/build-deb.sh 1.2 amd64` makes the package in `desktop/out/`; on Windows (with `clang` from the Visual Studio installer or LLVM), `dotnet publish desktop/CleanPage.Windows -c Release -r win-x64 --self-contained`.

## 3. Automatic builds (GitHub Actions)

Eight workflows in `.github/workflows/`:

- **`build.yml`** builds the Mac app on every push to `main` that changes its code. A red X on the Actions page means the code no longer builds; open the run to see why. Started by hand with "screenshots" ticked, it also prints pictures of the app's screens into the log, and the start of a crash report if the app crashed meanwhile. It uses no secrets.
- **`desktop.yml`** builds the Windows and Ubuntu apps on every change to their code (or to the shared engine), installs or runs them and cleans a test photo. Started by hand (Actions > Build Windows and Ubuntu apps > Run workflow, tick "screenshot") it also prints screenshots of the Windows app into its log. It uses no secrets.
- **`android.yml`** builds the Android app as a test version (a debug APK) on every change to its code or the shared engine, after first checking the app's page-cleaning steps on the computer. It then runs the app on an Android emulator with a made-up photo and prints screenshots into the log. The APK is kept as a download of the run for 14 days (Actions > Build Android app > the run > Artifacts). It signs nothing for a store and uses no secrets.
- **`release.yml`** builds, signs, notarizes and publishes a version for all three systems (section 4).
- **`mac-dev.yml`** builds "Clean Page Dev", the development version of the Mac app, after every change to the Mac app or the shared engine on `main` (or by hand: Actions > Mac dev build > Run workflow). It is signed and notarized like a release, with the same secrets, and published to the rolling `dev` pre-release (section 4b). It never runs for pull requests.
- **`ios.yml`** builds the iPhone/iPad app for Apple's simulator on every change to its code (or to `Core/` or `Shared/`). Started by hand (Actions > Build iPhone and iPad app > Run workflow, tick "screenshots") it also runs the app in iPhone 13 mini and 12.9-inch iPad Pro simulators and prints pictures of its screens into the log. It signs nothing and uses no secrets.
- **`ios-release.yml`** builds the iPhone/iPad app, signs it and uploads it to TestFlight (section 4a).
- **`feedback-server.yml`** puts the feedback server (`server/`) on Cloudflare whenever it changes on `main`, or by hand (Actions > Feedback server > Run workflow): it makes the database if needed, updates its tables, uploads the program, gives it the feedback key, and checks it answers (the last lines of the log show its address). It does nothing until the three Cloudflare secrets are set (6.7), and never runs for pull requests.

The Mac jobs run on GitHub's Intel Macs (`macos-15-intel`), because its Apple Silicon machines were often fully booked in December 2026. The app is built for both kinds of Mac either way. **GitHub expects to offer Intel machines until about August 2027:** before then, change `macos-15-intel` to `macos-15` (or a newer label) in `build.yml` and `release.yml`. The Windows and Ubuntu jobs run on `windows-latest` and `ubuntu-24.04`. The iPhone/iPad jobs run on `macos-26-intel` (Xcode 26 or newer is required for App Store Connect uploads) and download XcodeGen (version in the workflows' `XCODEGEN` line). Builds cost nothing because the repository is public.

## 4. Publishing a new version

**Shortcut:** the "Clean Page builds" dashboard in Claude (https://claude.ai/artifact/Sw5Aah8LVubr3qeMSTwLd3, refreshed every 3 hours by a scheduled task in Claude, steps in `tools/REFRESH-DASHBOARD.md`) has a "Next desktop release" section with the version and release notes from `docs/NEXT-RELEASE.md`. Its **Review and publish on GitHub** button opens GitHub's new-release form with the tag, title and notes already filled in (steps 2 to 4 below); check them and click **Publish release**. Without the dashboard, the same link can be made with `python3 tools/dashboard_data.py <folder>` (`release.json`), or follow the steps by hand:

1. Make sure the latest code is on GitHub and its build on the Actions page is green.
2. On GitHub, go to Releases > **Draft a new release**.
3. **Choose a tag:** type a new version number starting with `v` and higher than the last one (e.g. `v1.2`), choose "Create new tag", target `main`.
4. **Title:** `Clean Page 1.2`. **Description:** what's new, in plain language. This text is also shown in the app's update window (it may use Markdown such as `**bold**` and `- lists`).
5. Click **Publish release**.
6. GitHub's release build starts automatically and takes about 5 to 15 minutes (Apple's notarization is the slow part). Watch it on the Actions page. When it is done, the release has `Clean-Page.dmg` and `appcast.xml` (Mac), `Clean-Page-Windows.zip`, `Clean-Page-Ubuntu-amd64.deb`, and `latest.json` (read by the Windows and Ubuntu apps). `latest.json` is added last, only if all three systems built, so no one is told about a version whose download is missing.
7. Within a day, everyone's Clean Page on Mac offers the update (or immediately with Clean Page > Check for Updates…). Windows and Ubuntu copies show a notice with a Download button the next time they open.

People who still have a "1.0 (1)" copy (the first .dmg, or a local test build from before December 15) have no updater: they need to download the newest version once from the link above. To check which copy you are running, see Clean Page > About Clean Page; local test builds in `macOS/build/` can be opened by Spotlight or the Dock by mistake.

What the Mac part of the release build does, in order: checks the update key; imports the Developer ID certificate into a temporary keychain; builds the app with the version number from the tag; signs the app and its update framework with the Developer ID certificate; signs the disk image; sends it to Apple for notarization and waits; staples Apple's approval to the disk image and checks it the way a Mac would; signs the disk image with the update key; writes `appcast.xml`; uploads both files; deletes the temporary keychain. If any step fails, nothing is published for the Mac, and the run's log says which secret or step to fix (see section 8). Alongside it, a Windows machine builds "Clean Page.exe" (one file with its own copy of .NET), checks that it cleans a photo, and zips it with `desktop/windows/Read Me First.txt`; an Ubuntu machine builds the .deb with `desktop/linux/build-deb.sh`, installs it and checks it cleans a photo. The Windows and Ubuntu downloads are not signed (section 6.5).

To rebuild an existing version (for example after fixing a secret): Actions > Release > Run workflow, and enter the tag (e.g. `v1.2`).

Version numbers: the name (1.2) comes from the tag; the build number, which the updater compares, is the number of commits, so it always goes up.

## 4a. Sending the iPhone/iPad app to TestFlight

Publishing a release (section 4) also builds the iPhone/iPad app with the same version number and uploads it to TestFlight. To send a test build without a release: Actions > "TestFlight: iPhone and iPad app" > Run workflow, enter the version (e.g. `1.2`).

1. The upload takes about 10 to 20 minutes; Apple then processes the build for another 10 to 30 minutes. It appears under the app's TestFlight tab in App Store Connect.
2. **You (internal testing):** in TestFlight > Internal Testing, make a group (e.g. "Me"), add yourself and turn on automatic distribution. Each new build then arrives in the TestFlight app on your iPhone without review.
3. **Friends (external testing):** in TestFlight > External Testing, make a group, add their emails or turn on a public link. The first build for external testers goes through Apple's quick Beta App Review (usually under a day); it needs a short "What to Test" text, a feedback email, and a privacy policy link if Apple asks for one.
4. **Builds expire after 90 days** in TestFlight. Testers need a newer build before then (Run workflow again).

How the upload signs the app: the workflow uses the App Store Connect API key (6.4). With Admin access, Xcode asks Apple for a cloud-managed distribution certificate and makes the App Store provisioning profile on the fly, so no certificate or profile is stored on GitHub or in the repository. Build numbers are the number of commits plus the workflow's run number (for example `152.3`), so they always go up.

If the upload fails, the first red step says why: "Check the secrets" (a secret is missing: run the setup script), "Sign and upload to TestFlight" (the log shows Apple's reason: most often an agreement to accept in App Store Connect, a key without Admin access, a revoked key, or a version number lower than one already uploaded).

## 4b. Trying changes first: Clean Page Dev

"Clean Page Dev" is a second copy of the Mac app for trying changes before they are published. It installs beside the real Clean Page and never touches it: it has its own app ID (`app.cleanpage.CleanPage.dev`), its own pages (`~/Library/Application Support/Clean Page Dev`), settings, save folder (Pictures > Clean Page Dev) and an icon with an orange DEV band. `mac-dev.yml` builds it after each change to the Mac app or the shared engine and replaces the files of the `dev` pre-release on the Releases page (https://github.com/joaquindelcanto/clean-page/releases/tag/dev): `Clean-Page-Dev.dmg` and `appcast-dev.xml`. The dev app reads that feed and offers each new dev build like an update; its version reads like "1.4 dev", with the build number (the count of commits) in brackets.

- **Install once:** download https://github.com/joaquindelcanto/clean-page/releases/download/dev/Clean-Page-Dev.dmg and drag Clean Page Dev to Applications.
- **Real users are not affected:** the real app and the Windows and Ubuntu apps only read `releases/latest/...`, and GitHub never counts a pre-release as the latest release. The `dev` tag stays where it was first made (GitHub doesn't let the workflow move a tag past commits that change workflow files); each dev build replaces the release's files, and its notes name the commit. `release.yml` and `ios-release.yml` ignore it.
- **Then publish** as in section 4 when the dev build looks right.
- The version name comes from the first line of `docs/NEXT-RELEASE.md`.

## 5. How in-app updates work

Clean Page uses **Sparkle** (https://sparkle-project.org), version 2.11.0, set in `macOS/Sparkle.sh` together with the download's checksum. Once a day, and from Clean Page > Check for Updates…, the app reads `https://github.com/joaquindelcanto/clean-page/releases/latest/download/appcast.xml`. If it describes a newer build, the app shows the release notes and offers to install. It only installs a download whose signature matches the public key in `macOS/Info.plist` (`SUPublicEDKey`), and, because releases are now Apple-signed, Sparkle also expects later versions to be signed by the same Apple team.

**Windows and Ubuntu** have no automatic installer. Each time it opens, the app reads `https://github.com/joaquindelcanto/clean-page/releases/latest/download/latest.json` (`desktop/CleanPage.Shared/Updates.cs`); if the version there is newer, a notice offers Download (opens the file's link in the browser) or Not Now (skips that version). It only opens links inside this GitHub repository. The person then installs the new file over the old one, and their photos and settings are kept.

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

### 6.4 App Store Connect API key (TestFlight uploads)

| | |
|---|---|
| What it does | Lets GitHub sign the iPhone/iPad app for the App Store and upload builds to TestFlight. |
| Created | With `iOS/Set Up TestFlight.command`: App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys, named "GitHub Clean Page", access Admin. |
| Stored | GitHub secrets `ASC_KEY_ID` (the key's ID, also in its file name AuthKey_<ID>.p8), `ASC_ISSUER_ID` (shown above the list of keys) and `ASC_KEY_P8` (the .p8 file, base64 encoded). A copy of the .p8 file in your password manager. Apple lets you download it only once. |
| Expires | Never, until revoked. |
| If lost | Make a new key the same way, run the setup script again, and revoke the old key. Nothing else changes. |
| If leaked | Revoke it at once on the same page (anyone holding it could act on your App Store Connect account), then make a new one. |

### 6.5 Windows and Ubuntu

No credentials. (The Android app has none yet either: its test versions are signed with a throwaway debug key made on each build. Publishing on Google Play would add an upload key here.) The Windows .exe is not code-signed, so Windows SmartScreen shows "Windows protected your PC" the first time (More info > Run anyway); `Read Me First.txt` explains this. Ways to remove the warning later: publish in the Microsoft Store (one-time developer registration fee; the Store signs the app), or buy a code-signing service such as Microsoft's Trusted Signing (monthly fee). Either would add a credential to this section. The Ubuntu .deb is not signed either, which is normal for a package downloaded from a website.

### 6.7 Cloudflare (feedback server)

Three GitHub secrets, set with `macOS/Set Up Feedback.command`:
- `CLOUDFLARE_ACCOUNT_ID`: which Cloudflare account (not very secret, kept there anyway).
- `CLOUDFLARE_API_TOKEN`: a Cloudflare user API token named "Clean Page feedback server" with three permissions: Workers Scripts Edit, D1 Edit, Account Settings Read. The setup script opens Cloudflare's token page with these filled in (a "template URL"; Dec 21, 2026). It can change Workers and databases in the account, nothing else (not billing, not other settings). It doesn't expire. If it leaks, delete it at https://dash.cloudflare.com/profile/api-tokens and make a new one (run the script again; step 4 is the only one needed).
- `FEEDBACK_READ_TOKEN` (optional): Claude's key, made by `macOS/Let Claude Read Feedback.command`. It can list reports, see their pictures, set their status (New / Seen / Done), add notes about what was done (with pictures), and mark a report replied; it can't remove reports or notes (only the feedback key can remove a note). Notes added with it show as "Claude" on the reports page; `tools/update-feedback.sh` uses it (Dec 22, 2026). Kept in the Mac's Keychain as "Clean Page feedback read key" and in `.feedback/read-key` in the project folder (git ignores `.feedback/`), where `tools/fetch-feedback.sh` uses it to download reports into `.feedback/reports/`. Claude's connection also needs the server's address in claude.ai > Settings > Capabilities > allowed domains. To stop Claude reading reports: delete the secret and run the Feedback server workflow (the key stops working), and delete `.feedback/`.
- `FEEDBACK_ADMIN_TOKEN`: the feedback key, for reading reports at the `/admin` page. Kept in the Mac's Keychain as "Clean Page feedback key" (Keychain Access > search "Clean Page feedback" > Show password). To change it: delete that Keychain item, run the script (step 5 makes a new key), then run the Feedback server workflow.

**Private repository `clean-page-feedback` (Dec 22, 2026).** So Claude can read reports and add notes without the Mac, Claude's key is also a secret (`FEEDBACK_READ_TOKEN`) in a separate *private* GitHub repository, clean-page-feedback, made with `macOS/Set Up Private Feedback Repository.command`. Its one job (`Feedback`) runs when Claude pushes a request file there and carries it out; reports it downloads for Claude are put on a branch there, deleted once read and in any case once a day. It must stay private: this repository and its job logs are public, and reports hold people's emails and pictures. If Claude's key is ever changed, run that script again too (it replaces the secret there). The free plan's 2,000 minutes a month for private repositories are far more than this needs. To stop it, delete that repository (or just its secret).

The free Workers plan allows 100,000 requests a day; a free D1 database can hold up to 500 MB. A report's page photo is at most 1.9 MB, so the database holds a few hundred reports with photos; delete the photos of reports marked Done now and then (below). If it ever fills, upgrade to Workers Paid (10 GB per database) or delete old reports from the D1 console (Storage & Databases > D1 > `clean-page-feedback` > Console), e.g. `DELETE FROM attachments WHERE report_id IN (SELECT id FROM reports WHERE status = 'done');`.

### 6.6 Accounts

- **GitHub account** (joaquindelcanto): whoever controls it can publish updates to everyone. Keep two-factor sign-in on. The Claude GitHub App has access to this repository only; remove it under GitHub Settings > Applications if no longer wanted.
- **Apple ID / Apple Developer Program**: keep two-factor sign-in on.
- **Cloudflare account** (feedback server): keep two-step verification on. Whoever controls it can read feedback reports.

To add or replace secrets: repository Settings > Secrets and variables > Actions. Use the setup scripts, which move each value from the Mac to GitHub without showing it or saving it in the project:
- `macOS/Set Up Updates.command`: the update key.
- `macOS/Set Up Apple Signing.command`: the five Apple signing secrets.
- `iOS/Set Up TestFlight.command`: the app's identifier, the app in App Store Connect, and the three TestFlight secrets.
- `macOS/Set Up Feedback.command`: the three Cloudflare secrets for the feedback server.
- `macOS/Let Claude Read Feedback.command`: Claude's key, to read reports and keep track of them (6.7).
- `macOS/Set Up Private Feedback Repository.command`: makes the private clean-page-feedback repository and gives it Claude's key, so Claude doesn't need the Mac for feedback (6.7).

## 7. Backups (do this once)

1. **Update key:** run `macOS/build/Sparkle-2.11.0/bin/generate_keys -x ~/Desktop/sparkle-key.txt` in Terminal, store the file's contents somewhere safe and private (for example a secure note in the Passwords app, or a password manager), then delete the file.
2. **Developer ID certificate:** export it from Keychain Access (My Certificates > select it > File > Export Items… > .p12, with a strong password) and keep the file and its password together in the same safe place. If it is lost, a new certificate can be made instead (6.2), so this is a convenience.
3. **App Store Connect API key:** the AuthKey_….p8 file in your password manager (the setup script asks for this). If it is lost, make a new key instead (6.4).
4. Time Machine also backs up the login Keychain.

## 8. Things that need attention over time

| When | What | What happens if ignored |
|---|---|---|
| Every year | Renew the Apple Developer Program membership. | Releases fail at the signing or notarization step, and TestFlight stops. Mac copies already installed keep working. |
| When Apple asks | Accept new agreements at https://developer.apple.com/account (and App Store Connect). | Certificate creation, notarization and TestFlight uploads fail until accepted. |
| Before the certificate expires | Replace the Developer ID certificate (6.2). | Releases fail at signing. |
| Before about August 2027 | Move both workflows off `macos-15-intel` (section 3). | Builds stop starting. |
| Now and then | Update Sparkle (section 5) and the actions used in the workflows (`actions/checkout`, `actions/upload-artifact`, `actions/setup-node`). | Eventually, GitHub warnings or failing builds. |
| Now and then (Cloudflare's tool) | `feedback-server.yml` installs Wrangler 4 (`wrangler@4`). When Cloudflare moves to Wrangler 5, change that line and check the workflow still runs. The server's `compatibility_date` (in `server/wrangler.template.toml`) can stay as it is. | Eventually, the deploy step fails; the running server keeps working. |
| Once a year (Android) | Google Play requires apps to target a recent Android version (about one year old). Raise `targetSdk` and `compileSdk` in `android/app/build.gradle.kts` (and `platforms;android-…` in `android.yml`), and with them the Android Gradle plugin and Kotlin versions in `android/build.gradle.kts`, `GRADLE_VERSION` and `NDK_VERSION` in `android.yml` (and `ndkVersion` in `android/app/build.gradle.kts`). | Only matters once the app is on Google Play: new versions are refused there. The test build keeps working. |
| After changing your Apple ID password | New app-specific password (6.3). | Notarization fails. |
| Before November 2028 | Move the Windows and Ubuntu apps to the next long-term .NET (change `net10.0` in the three `desktop/*/*.csproj` files and `10.0.x` in `desktop.yml` and `release.yml`). .NET 10 gets security fixes until November 2028. | Builds keep working, but without security fixes. |
| At least every 90 days while friends are testing | Send a new TestFlight build (section 4a). | Testers can no longer open the app. |
| Each spring (next: April 2027, Xcode 27 / iOS 27 SDK) | Apple raises the Xcode version needed for App Store Connect uploads. The iOS workflows use the newest non-beta Xcode on GitHub's machine (shown in the "Tools" step). If it is too old, switch `macos-26-intel` to a newer machine label in `ios.yml` and `ios-release.yml`. The upload log warns months ahead ("SDK version issue"). | TestFlight uploads fail. |
| When GitHub announces it is retiring its Ubuntu 24.04 machines (likely 2027 or 2028) | Change `ubuntu-24.04` in `desktop.yml` and `release.yml` to a newer Ubuntu. | Builds stop starting. |

When a release fails, the first red step in the run says what is wrong:
- "Check the update key" fails: `SPARKLE_PRIVATE_KEY` is missing or doesn't match `Info.plist`.
- "Import the Developer ID certificate" fails: certificate, password, Team ID or Apple login is wrong or expired; the message names which.
- "Notarize with Apple" fails: the log shows Apple's reason. Most often an agreement to accept or an expired membership.
- A run stays "Queued" for a long time: GitHub has no free machine of that type; wait, or start it again on another machine type (Run workflow > runner).

## 9. Other documentation

- `docs/HANDOFF.md`: detailed technical notes on the app (image processing, interface, file formats, decisions and their reasons), kept up to date with every change.
- `macOS/Read Me First.txt`, `desktop/windows/Read Me First.txt`, `desktop/linux/README.txt`: the instructions for users on each system.
- The claude.ai project "Artwork Photo Cleanup" keeps copies of the handoff notes and the plan for the iPhone/iPad version. The approved iPhone/iPad screen mockups are the Design canvas "Clean Page for iPhone and iPad" (https://claude.ai/artifact/LkFJaXHqjNEieD99Fcg8UL).
