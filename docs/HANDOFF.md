# Clean Page: handoff notes

Read this first if you are picking up work on Clean Page in a new conversation. It is written for an AI assistant (or a developer) who has not seen the earlier conversations.

Last updated: Dec 16, 2026.

## 1. What this is

Clean Page is a small offline app made for Joaquin, first for the Mac; Windows and Ubuntu versions were added Dec 16 for friends to try (section 6b), and an iPhone/iPad app the same day (section 6c). It turns phone photos of his drawings (crayon and colored pencil on white sketchbook paper) into clean images for sharing online. It reproduces a cleanup that was first done by hand in earlier chats.

For each photo the app:
1. finds the page and straightens it,
2. removes the color cast, uneven lighting and shadows so the paper is white and colors are true,
3. frames the artwork,
4. saves a full-resolution JPEG, and optionally a 3:4 Instagram version (1080x1440), a transparent PNG, and a print-size version at a width and height in inches.

Hard requirements from the user: works with no internet, fast, light on CPU (must not heat the laptop), simple interface, distributable to a few friends as a .dmg.

## 2. Where everything lives

On the user's Mac: `~/Development/Projects/Claude/clean-page/` (moved there on Dec 14, 2026; it was `~/Desktop/Claude/Artwork photo correction app/`). This folder is the root of a git repository named `clean-page` (see section 3).

| Path | What it is |
|---|---|
| `Core/cleanpage_core.c`, `.h` | The image-processing engine. Plain C, no dependencies. Shared by every platform (Mac, iPhone/iPad, later Android). |
| `Shared/Engine.swift` | Loading, page finding, straightening, calling the C core, saving files. No Mac-only code, so the iPhone/iPad app uses it too. |
| `Shared/Projects.swift` | Saved projects (`ProjectRecord`, `ProjectStore`), shared by the Mac and iPhone/iPad apps. |
| `macOS/Sources/Model.swift` | Mac app state: photo list, selection, background work, export, rename, rotate, zoom, saved projects. |
| `macOS/Sources/Views.swift` | The Mac interface and the app entry point. |
| `macOS/Sources/Welcome.swift` | The welcome guide (empty list, and Help > How to Use Clean Page). |
| `macOS/Sources/Updates.swift` | In-app updates (Sparkle) and the Check for Updates… menu item. |
| `macOS/Set Up Apple Signing.command` | One-time setup of the Developer ID certificate and notarization secrets on GitHub. |
| `macOS/Sparkle.sh`, `macOS/Set Up Updates.command` | Sparkle download (pinned version and checksum) and the one-time update-key setup. |
| `macOS/Sources/Zoom.swift` | `ZoomView` (zoomable, pannable image used by the preview and the corner editor) and `ZoomControls`. |
| `macOS/Resources/` | Files copied into the app: `welcome-before.jpg` / `welcome-after.jpg` (the user's Heart Energies, photo and Clean Page result, 480 px tall). |
| `macOS/Build Clean Page.command` | Double-click build script. Compiles `../Core`, `../Shared` and `Sources`; produces `macOS/build/Clean Page.app` and `macOS/Clean Page.dmg`. |
| `macOS/build/build-log.txt` | Compiler output from the last build. Read this when a build fails. |
| `macOS/Info.plist`, `macOS/AppIcon.iconset/` | Bundle metadata and icon. |
| `macOS/Read Me First.txt` | Instructions for friends; copied into the .dmg. |
| `desktop/CleanPage.Shared/` | Windows and Ubuntu: shared C# (.NET 10). `Native.cs` (P/Invoke to the C core, `PixelBuffer`), `Settings.cs`, `Files.cs` (codec interface, JPEG dpi, hand-written PDF, names), `Engine.cs` (page finding, straightening, rendering, export), `Projects.cs`, `AppModel.cs` (port of Model.swift), `Updates.cs` (latest.json check). |
| `desktop/CleanPage.Linux/` | Ubuntu app: GTK 4 + libadwaita through GirCore 0.8.1. `App.cs` (window, sidebar, actions, dialogs), `Inspector.cs`, `ImageView.cs` (cairo preview, zoom, corners), `Welcome.cs`, `LinuxCodec.cs` (GdkPixbuf). Executable `clean-page`. |
| `desktop/CleanPage.Windows/` | Windows app: WPF with the Fluent (Windows 11) theme, interface built in code (no XAML). `MainWindow.cs`, `Inspector.cs`, `ImageCanvas.cs`, `Welcome.cs`, `Ui.cs` (helpers), `WindowsCodec.cs` (WIC). Executable `Clean Page.exe`. |
| `desktop/linux/` | `build-deb.sh` (the .deb), desktop entry, `README.txt` for Ubuntu users. |
| `desktop/windows/` | `CleanPage.ico`, `app.manifest` (DPI awareness, long paths), `Read Me First.txt` for Windows users (zipped with the .exe). |
| `iOS/Sources/` | The iPhone/iPad app (SwiftUI, iOS 17+): `App.swift` (entry, root view, iPhone/iPad switch, photo picker, share and file presenters), `Model.swift` (projects, open drawing, rendering, share files, Save to Photos), `ProjectsView.swift` (grid, add bar, welcome guide), `EditorView.swift` (iPhone clean-up screen), `Controls.swift` (Framing, Color, Print Size controls, zoomable picture), `CornersView.swift` (corner editor with magnifier), `ShareView.swift`, `CameraView.swift` (camera, live outline, level, auto capture), `PadView.swift` (iPad sidebar, picture, inspector). |
| `iOS/project.yml` | The Xcode project for XcodeGen (generated on GitHub; `CleanPage.xcodeproj` and `Info.plist` are not in git). Bridging header is `Core/cleanpage_core.h`; sources also include `Shared/` and `Core/`. |
| `iOS/Assets.xcassets` | App icon (the Mac icon squared off, no transparency) and `Logo` for the welcome guide. |
| `iOS/Set Up TestFlight.command` | One-time setup: app ID, App Store Connect app, API key secrets. |
| `LICENSE` | All rights reserved (Joaquin del Canto, Dec 16): the code is public for viewing only; desktop apps are given away free and the phone apps will be sold. Lists third-party licenses (Sparkle, .NET, GirCore, GTK/libadwaita); add any new third-party component there. |
| `PRIVACY.md` | Privacy policy for all versions (collects nothing; desktop apps check GitHub for updates). Linked from TestFlight Test Information; keep it true when adding features. |
| `tools/` | Scripts for testing the C core on Linux (section 7). |
| `docs/HANDOFF.md` | This file. A copy is kept as the claude.ai project doc `clean-page-app-spec`. |
| `Tests/` | Where the user drops photos that came out wrong, with the app's output in `Tests/Cleaned/`. Look here when a problem is reported. Not in git. |
| `Samples/` | 21 original photos, each with the user's hand-cleaned version, some with a `3x4 IG` version. These are the reference for "correct". Never modify them. Not in git (personal artwork, about 270 MB). |

There is no Xcode project for the Mac app. The build script compiles the sources directly.

## 3. How to work on it (important constraints)

- **You cannot run the app yourself.** The assistant's shell on the user's Mac (`device_bash`) is a Linux sandbox. It can read and edit files in the connected folder but cannot run Xcode, `swiftc` or the app.
- **The loop that works:** edit and push; GitHub's build check (`build.yml`) compiles the Mac app and you read the result yourself (see "Pushing and checking builds" below). Fix compile errors before involving the user. Then ask the user to quit Clean Page and double-click `macOS/Build Clean Page.command` to try the behaviour; if a local build fails, read `macOS/build/build-log.txt`. Keep Swift changes small, conventional and carefully checked.
- **The C core can be compiled and tested on Linux** (section 7). Prefer putting image logic in the C core for this reason. The Swift side should stay a thin layer.
- The user must have the folder connected to the conversation (the "Add folder" button in the Claude desktop app) for you to reach these files.
- Files cannot be deleted from the connected folder without asking the user for permission (`device_request_delete_permission`). Overwriting is fine. Git needs that permission, because it creates and removes lock files inside `.git`; without it, commands fail with "File exists".
- **Git:** the folder is a git repository (branch `main`), created Dec 14. Commit each finished change with `git` in `device_bash` (author "Joaquin del Canto"), with a clear message. `.gitignore` leaves out build output, the .dmg, `Samples/` and `Tests/`. The GitHub repository is also named `clean-page` (below).
- **GitHub:** public repository https://github.com/joaquindelcanto/clean-page (made public Dec 14 by the user, so builds are free and release downloads need no login). The user pushes with GitHub Desktop ("Push origin"). Workflows in `.github/workflows/` (plus `desktop.yml` for Windows and Ubuntu, section 3 below and 6b): `build.yml` runs `macOS/Build Clean Page.command` on one of GitHub's Macs for every push to `main` that touches `Core/`, `Shared/` or `macOS/`, and keeps the build log and .dmg as run artifacts; `release.yml` runs when a release is published on the Releases page (and on a pushed `v*` tag), builds with `CP_VERSION` (tag without the v) and `CP_BUILD` (commit count) written into the app's Info.plist, and attaches `Clean-Page.dmg` to the release. Newest download: https://github.com/joaquindelcanto/clean-page/releases/latest/download/Clean-Page.dmg. The build script detects GitHub (`$CI`): it prints the log on failure and does not try to open the app. When GitHub is connected to claude.ai, read the run results with the GitHub tools instead of asking the user to build.
- **Pushing and checking builds (GitHub connected to claude.ai on Dec 14):** the device shell cannot push (no credentials) but can `git pull --ff-only` from the public origin. Either commit in the user's folder and carry the commits to a cloud clone with `git bundle` (create it in `macOS/build/`, which git ignores, stage it, fetch it in the clone, push), or commit in the cloud clone, push, then `git pull --ff-only` in the user's folder. Then `gh run list` / `gh run view <id> --log` (or `--log-failed`) show the result; the build script prints its full log into the job output when it fails. Downloading run artifacts and GraphQL calls are blocked from the cloud session; use `gh api` REST calls (e.g. `POST .../actions/workflows/build.yml/dispatches` with `inputs[runner]`).
- **Build machines:** GitHub's Apple Silicon machines (`macos-15`) were repeatedly at capacity (Dec 14 and 15; jobs queued for 15+ minutes and were dropped). Since Dec 15 both workflows default to `macos-15-intel`, at the user's request; it starts at once and builds the same universal app in about 2 minutes. GitHub expects to offer Intel machines until about Aug 2027: switch back before then. Both workflows also take a `runner` input when started by hand.
- **Developer ID certificate:** Xcode 27.2's Manage Certificates refused to create it for the user ("only the Account Holder"), a known Xcode problem when the account shows as Admin; Apple's DTS advises managing Developer ID certificates on the developer website instead. `Set Up Apple Signing.command` now walks through that: a CSR from Keychain Access's Certificate Assistant, the certificate created at developer.apple.com, double-clicked into the login keychain.
- **Owner's maintenance guide:** `docs/MAINTAINING.md` (created Dec 16 at the user's request) explains, for a person without Claude, how to build, release, and where each credential lives and how to replace it, plus yearly obligations. Keep it current in the same commit as any change to workflows, scripts, signing, updates or secrets. `CLAUDE.md` at the repository root says the same for future sessions.
- **Secrets (the repository is public):** signing certificates (.p12) and their passwords, Apple notarization keys (.p8) or app-specific passwords, and the Sparkle private key never go in the repository, in a commit message, in a workflow file, or in this chat. The user pastes them directly into GitHub's encrypted Actions secrets. Workflows that use secrets run only for releases and tags made by the owner (`release.yml`), never on `pull_request` or `pull_request_target`, and must not echo them. `build.yml` is read-only and uses no secrets. `.gitignore` blocks key and certificate file types. Public by design: the app's certificate and Team ID (inside every signed app), the bundle id, and the Sparkle public key. Checked Dec 14: no secrets or personal paths in the history; the two welcome images (the user's Heart Energies, 480 px) are public; flagged to the user Dec 14.
- **In-app updates (Sparkle 2.11.0, added Dec 15):** `macOS/Sparkle.sh` pins the Sparkle version and download checksum and fetches it into `macOS/build/` (git-ignored); the build script links it (`-F`, rpath `@executable_path/../Frameworks`), copies `Sparkle.framework` into the app, signs only the app ad hoc (no `--deep`, so Sparkle keeps its own signature) and runs `codesign --verify --deep --strict`. `macOS/Sources/Updates.swift` starts `SPUStandardUpdaterController` at launch and adds Clean Page > Check for Updates…, but only when `SUPublicEDKey` in `Info.plist` is a real key (it starts as `SET-UP-UPDATES-FIRST`). Info.plist: `SUFeedURL` = `.../releases/latest/download/appcast.xml`, `SUEnableAutomaticChecks`, `SUVerifyUpdateBeforeExtraction`. The build number (`CFBundleVersion`, which Sparkle compares) is the commit count in every build, local ones included, so a local build is never offered an older release. Key setup: the user double-clicks `macOS/Set Up Updates.command` once: it creates the EdDSA key in their login Keychain ("Private key for signing Sparkle updates", their backup), writes the public key into Info.plist, puts the private key on the clipboard (never on screen or in a file in the repo), opens GitHub's new-secret page for `SPARKLE_PRIVATE_KEY`, and clears the clipboard afterwards. `release.yml` refuses to run unless the secret matches Info.plist's public key, signs the .dmg with `sign_update -p --ed-key-file -` (key on stdin), and attaches `appcast.xml` (one item, markdown release notes from the GitHub release text or the tag message) next to `Clean-Page.dmg`. To publish a version: the cloud session cannot create releases or push tags (refused), so write the release notes and give the user a prefilled link, `https://github.com/joaquindelcanto/clean-page/releases/new?tag=vX.Y&target=main&title=...&body=...` (URL-encoded), to click Publish; the workflow does the rest. Publishing fires both the release and the tag-push events; a concurrency group runs the two builds one after the other, and the second simply replaces the files, which is harmless. Friends on 1.0 (no updater) must install the first version with updates by hand.
- **Apple signing (added Dec 15, for releases after 1.1):** `release.yml` imports the Developer ID certificate into a throwaway keychain (random password, deleted at the end), checks the notarization login early (`notarytool history`), and sets `SIGN_IDENTITY`. With it, the build script signs inside out with `--options runtime --timestamp`: Sparkle's Installer.xpc, Downloader.xpc (`--preserve-metadata=entitlements`), Autoupdate, Updater.app, the framework, then the app; no entitlements are needed. Without it (everyday local builds) it signs ad hoc as before. The workflow then signs the .dmg, notarizes it (`notarytool submit --wait`; on rejection it prints `notarytool log`), staples it, checks the app inside with `spctl`, and only then signs the stapled .dmg for Sparkle. Secrets: `MACOS_CERTIFICATE_P12` (base64), `MACOS_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_APP_PASSWORD` (app-specific password), `APPLE_TEAM_ID`, all entered by the user with `macOS/Set Up Apple Signing.command`, which creates nothing in the repo and deletes the exported .p12 afterwards. Releases fail rather than go out unsigned if any is missing. 1.1 is ad hoc; Sparkle allows the move to Developer ID because updates are checked with the unchanged EdDSA key, and from then on Sparkle also requires later versions to come from the same Developer ID team.
- **Windows and Ubuntu apps:** nobody involved has a Windows or Linux computer; the user will hand them to friends. Ubuntu can be run in the cloud session: install `dotnet-sdk-10.0`, `libadwaita-1-0`, `xvfb`, `xdotool`, `imagemagick`, `librsvg2-common`, then `dotnet build desktop/CleanPage.Linux` and run it under Xvfb (`GDK_BACKEND=x11 GSK_RENDERER=cairo`), clicking with xdotool and screenshotting with `import -window root`. Both apps also have a headless mode, `--process <outdir> files…`, which cleans photos with default settings (used by the workflows). The Windows app compiles in the cloud session (`EnableWindowsTargeting`; the engine DLL step is skipped off Windows) but only runs on GitHub: `desktop.yml` builds and tests both on every change, and when dispatched with `inputs[screenshot]=true` (REST: `POST .../actions/workflows/desktop.yml/dispatches`) prints base64 JPEG screenshots of the Windows app between `SCREENSHOT-BEGIN <name>` and `SCREENSHOT-END` lines in the job log (`gh api .../actions/jobs/<id>/logs`). Needs `api.nuget.org` allowed in claude.ai (added Dec 16).
- **iPhone/iPad app:** compiled only on GitHub (`ios.yml`, simulator build on `macos-26-intel`). Read the result yourself (`gh api .../actions/jobs/<id>/logs`, errors are printed). Dispatch `ios.yml` with `inputs[screenshots]=true` to get screenshots from iPhone 13 mini and 12.9-inch iPad Pro simulators (base64 JPEG between `SCREENSHOT-BEGIN <name>` / `SCREENSHOT-END`): welcome, projects, editor, print view, corners, share. The workflow seeds two projects into the simulator app's container and opens them with the launch arguments `-CPOpen <uuid> -CPScreen share|corners|print` (handled in `AppModel.openForScreenshots`, inert without them). The camera can't be tested in the simulator (it shows "There is no camera here."). Testers get builds through TestFlight (`ios-release.yml`, MAINTAINING.md 4a).
- If you rewrite the build script, restore its executable bit (`chmod +x`).
- "I rebuilt but don't see the new feature" has so far meant an old copy was on screen: either Clean Page was still running during the build, or the user opened an older copy from the Applications folder. The build script now closes any running copy before opening the new one. To confirm a build contains a change, compare the timestamps of the sources and `macOS/build/`. You can also `grep` new interface text in `macOS/build/Clean Page.app/Contents/MacOS/CleanPage`, but only text longer than 15 characters shows up there (Swift stores shorter strings inline).
- Xcode's license must be accepted once on the Mac (`sudo xcodebuild -license accept`, or open Xcode and click Agree). The build script detects and explains this.
- The user is an artist, not a programmer. Explain in plain language and avoid asking them to run commands when a double-click will do.

## 4. Product decisions already made (do not re-ask)

- Name: Clean Page. Bundle id `app.cleanpage.CleanPage`. macOS 13+, universal (Apple Silicon and Intel).
- Scope: artwork on white paper only. Colored paper and paintings that cover the whole surface are out of scope.
- Automatic first pass, then manual tweaks: draggable page corners and a few sliders.
- Default look matches the hand-cleaned samples: lighting and white-paper correction only. Contrast and Vividness sliders exist but start at neutral (1.0).
- Framing, per photo:
  - "Center artwork" (default): artwork centered in an even margin. A side where the artwork runs off the page gets no margin, so no artificial cut-off edge appears. Four "Add margin on" checkboxes (Left, Right, Top, Bottom) show the app's choice and let the user override it per side.
  - Artwork that merely comes close to, or lightly touches, a page edge (a letter or two of text) must still get a margin and must not be clipped. The user reported this with Song of My Kingdom.
  - Corners the user places by hand are used exactly. Only automatically found outlines are shaved inward (0.3%).
  - "Keep page": the page as photographed, empty space included.
- Default margin is roomy: 0.20 x sqrt(artwork width x height) per side, matching the user's Heart and Triangle sample.
- Added margin must look like a continuation of the paper. It is filled with a mirrored tile sampled from the photo's own cleaned bare paper, not flat white.
- Saving: into a `Cleaned` folder next to each original (or a folder the user picks). This avoids overwriting the user's existing files. A leading `[ORIGINAL] ` is stripped from names. Files: `Name.jpg`, `Name 3x4 IG.jpg`, `Name transparent.png`.
- Originals are never modified, with one exception the user asked for: the opt-in "Also rename the original file" toggle.
- Print size (added Dec 12): the user types a width and height in inches (or picks from Sizes: 4x6, 5x7, 8x10, 8.5x11, 11x14, 12x16, 16x20, 18x24). The size is set per piece (in `PhotoSettings`, default 8 x 10, copied by Apply to All and cleared by Reset), at the user's request on Dec 12. The "Print size version" toggle in the Save section is global, like the Instagram and PNG toggles, and reveals the per-piece "Print Size" section in the inspector. "Turn to match the artwork" (per piece, on by default) uses the size sideways for landscape artwork. The framing is grown to that proportion the same way as the 3:4 version (paper added on sides with room; trimmed only if the artwork runs off both opposite sides). The app shows the photo's native dpi at that size with a plain-language rating (300+ great, 200+ good, 150+ fine for casual prints, below that low). The saved file `Name 8 x 10 in.jpg` is resampled to a whole-number dpi (the native dpi, capped at 600), so it is exactly W x H inches, with the dpi stored in the file (DPI, JFIF and TIFF fields). It is never enlarged to fake a higher dpi. Optional "Also save as PDF" (global toggle `printPDF`, under "Print size version") also writes `Name 8 x 10 in.pdf`: one page exactly W x H inches (72 points per inch) with the same image filling it, embedded as JPEG via `CGImage(jpegDataProviderSource:)` so the PDF stays small (`Engine.writePDF`).
- Welcome screen (Dec 12, user's choices): shown whenever the list is empty (sidebar hidden then), and as a sheet from Help > How to Use Clean Page. Content: icon and name, one-line purpose, a before/after of the user's own Heart Energies (they agreed friends will see it), three steps (Add photos, Check each one, Save), Choose Photos button, four photo-taking tips, and the offline/privacy line. Kept simple and minimal at the user's request; no list of export formats.
- Saved projects (Dec 14, user's request, on both Mac and iPhone/iPad): every photo in the list is a saved project. Its name, rotation, hand-placed corners and all settings are written to disk shortly after each change and restored at launch, so the user can return to a piece later. Removing a photo (x on the row, right-click, Delete key, Remove All) asks for confirmation first, then forgets the project; the photo file is never deleted. No iCloud sync between devices for now (user's decision).
- Windows and Ubuntu (Dec 16, user's choices): same features and wording as the Mac, but a native look on each (Windows 11 Fluent; GNOME/libadwaita, which takes Ubuntu's accent colour). Distributed for now as an unsigned direct download (Windows: a zip with one self-contained `Clean Page.exe`; Ubuntu: a .deb for amd64), with the Microsoft Store and a Linux store (Snap Store or Flathub) left for later. Updates: a notice with a Download link, no self-install. WPF was chosen over WinUI 3 because it can be compiled and checked from Linux and needs no installer or runtime; with `ThemeMode.System` it looks like Windows 11 (Mica-style colours, rounded controls, light/dark).
- iPhone/iPad (Dec 16, user's choices; plan in the project doc `clean-page-mobile-plan`, mockups approved in the Design canvas "Clean Page for iPhone and iPad", https://claude.ai/artifact/LkFJaXHqjNEieD99Fcg8UL): first version includes everything, the camera too, with the page outline shown live before the photo is taken. GitHub builds and uploads to TestFlight; the user has an iPhone 13 mini (iOS 27.2.1, the phone layout is designed for its 375-pt screen) and a friend tests on a 12.9-inch iPad Pro (6th gen). Icons on the welcome buttons are camera and photo; Save to Photos / Save to Files use photo and folder icons (user's request).
- Distribution (Mac): a .dmg on GitHub Releases, signed with the user's Developer ID and notarized since 1.1.1 (Dec 15), so it opens after macOS's ordinary "downloaded from the Internet" question. Updates come through the app (Sparkle). The user joined the Apple Developer Program on Dec 14 (individual; Team ID 65X6425BY6).

## 5. How the processing works

Data flow for one photo:

```
file -> CIImage (upright, + user rotation)             Engine.loadCI
     -> page corners                                   Engine.detectPage  (C: cp_detect_page + Apple Vision)
     -> straightened page, RGBA8 sRGB bitmap           Engine.straighten + Engine.rasterize (Core Image)
     -> analysis: lighting field, trims, artwork box   C: cp_analyze   (once per photo, about 0.3-1 s)
     -> layout rectangles (main and 3:4)               C: cp_layout
     -> cleaned pixels                                 C: cp_render    (fast; re-run when a slider moves)
     -> JPEG / PNG                                     Engine.export (ImageIO)
```

Key idea, measured from the samples: the hand-cleaned image equals the photo divided by the estimated bare-paper color at each point (in linear light), with values above roughly 93% pushed to pure white. That one division fixes color cast, uneven light and shadows together.

`cp_analyze` (work resolution: long side 1024):
1. Slight denoise. Morphological closing gives a local reference that removes strokes but keeps shadows.
2. Bare-paper mask: pixels close to that reference in every channel and low in fine texture. The texture measure is detrended so soft shadow edges are not mistaken for texture, and its threshold adapts to grainy paper.
3. Lighting field: masked Gaussian blur of the paper pixels at five scales (30% down to 0.6% of the image), coarse to fine, each finer scale used where enough paper is nearby.
4. Calibration: the field is scaled so typical bare paper lands exactly on 1.0. Without this, grainy paper (the Creative Me sample) came out slightly grey.
5. Edge trim: steps past spiral-binding holes and table slivers (a busy band that starts at an edge, ends within 13% and is followed by clean paper). Two safeguards (Dec 12): (a) if over 30% of the dark pixels in the band are colourful (chroma > 0.35), it is artwork, not binding, and the side is not trimmed (a title written near the top edge of Song of My Kingdom was being cut off; binding and table edges measure 0-12%, that title 58%); (b) if artwork reaches into the band from the page proper (a component with pixels in the band and pixels clear of every edge strip), the cut stops just outside it and only the other dark things in the band (holes, coil) are painted out with paper (`pre` mask), so a stroke ending between the binding holes is kept whole.
6. Artwork: ink = cleaned min channel below 0.85. Two labeling passes. Pass 0 joins ink lightly and removes junk: pieces that touch the boundary and are thin (1.5%) or long and narrow along the edge, plus faint blobs hugging an edge (no dark core; leftover shadow). Pass 1 groups the remaining ink more generously; those groups are the artwork and give the artwork box. Specks are ignored.
7. Run-off ("bleed") per side is decided by coverage: the share of that side's length with artwork within 0.8% of the boundary (`coverL/R/T/B` in `CPAnalysis`). A side bleeds at 10% or more. If two sides bleed, or the artwork box spans 92% of the page both ways with total coverage of 12% or more, the artwork fills the page and all four sides bleed (the page is kept as is). Measured on the samples: text touching an edge covers 5-8% (must not bleed), page-filling drawings 12-50% in total.
8. Paint-out mask: the junk, plus a 2% frame along the page boundary wherever no artwork group is near. Page edges collect shadows, curl and slivers of background; this removes them.
9. Paper patch: the largest square of clean bare paper, used as the margin tile.

An earlier version called any ink group confined to a 7% edge band "junk" and erased it. That deleted real letters at the edge ("ly" in Song of My Kingdom). Do not bring that rule back.

`cp_render`: per pixel, sRGB to linear, multiply by the interpolated gain, tone curve via lookup table (knee to white, then contrast, then saturation). Outside the page, and wherever the paint-out mask is set, it uses the mirrored paper tile. A very short feather (0.15%) softens the page boundary.

`cp_layout`: on a bleeding side the cut is exactly at the (trimmed) page edge; other sides get box + margin. Swift applies the user's per-side overrides by rewriting the bleed flags before calling it (`Engine.adjustedAnalysis`). The 3:4 region comes from `fit_aspect`, which `cp_layout_fit` also uses for any other proportion (print sizes).

`cp_detect_page` returns 0 (paper fills the frame), 1 (outline found) or 2 (background present, no clean outline). Its corners start as the blob's extreme points along the diagonals; cleaning up the blob rounds the corners, so those points sit inside the real corners and can cut through artwork (this clipped the bottom-left of Heart Energies and made the app think the drawing filled the page). `refine_quad` (Dec 12) fits a robust straight line to the middle 76% of each side and moves each corner to where neighbouring lines meet, but only if the move is under 2% of the image size; bigger moves happened when a side was fitted to bright cloth beside the page (Song of My Kingdom). In Swift, `Engine.detectPage` also asks Apple's `VNDetectDocumentSegmentationRequest`, scores each candidate outline by how often the inside is brighter than the outside along its border (`edgeScore`), and keeps the better one. Below a score of 0.3 it uses the whole photo.

Slider mapping (`PhotoSettings.tone`): whitening w in 0...1 gives knee0 = 0.975 - 0.12w and knee1 = knee0 + 0.06 (default w = 0.5 gives 0.915 / 0.975, the fitted values). Contrast is a power applied after the knee. Vividness is a saturation multiplier.

Coordinates: page corners ("quad") are in photo pixels, origin top-left, order top-left, top-right, bottom-right, bottom-left. Core Image uses a bottom-left origin; the flip happens only inside `Engine.straighten` and `Engine.loadCI`. `CPAnalysis` values are fractions of the page size so they apply to both the full-resolution page and the smaller preview copy.

## 6. How the app is structured

- `PhotoItem` (one per photo): url, name (for saved files), rotation (quarter turns clockwise), settings, quad (nil = find automatically), status. Each is a saved project: changes call `onChange`, and `AppModel.watch` saves the item's `record` 0.5 s later.
- Saved projects (`Shared/Projects.swift`): `ProjectStore` keeps one folder per project in `~/Library/Application Support/Clean Page/Projects/<id>/project.json` (the app is not sandboxed). On the Mac the original is referenced by path plus a bookmark (`URL.bookmarkData`), which follows the file if it is moved; on iPhone/iPad the original will be copied into the project folder (`storeOriginal`, `originalFileName`). Decoding is written by hand with defaults for every field, so adding settings later never breaks older project files. A project whose photo cannot be found still loads, shows "Photo not found", and can be removed.
- `PageSession`: the heavy data for one photo (full-resolution page, 1400 px preview copy, analysis, lighting field). Only the selected photo keeps one in memory; export builds others on demand.
- `AppModel`: all work runs on one serial background queue (`work`). `Ticket` objects cancel superseded loads and renders. UI state is published on the main thread.
- Views: sidebar list (hover x, right-click "Remove from List" and the Delete key remove one photo; "Remove All" bar at the bottom; removing only clears the list, never deletes files), preview pane (Cleaned / Instagram 3:4 / Print / Transparent / Original switch, Rotate button, corner editor), inspector (Name, Framing, Color, Save). The Transparent view runs the preview through `cp_white_to_alpha` and shows it over a checkerboard. The Print view shows the print framing and, in the bar, the size and dpi.
- Zoom (Dec 13): state lives in `AppModel` (`zoom`, 1 = fit, max 8; `zoomCenter`, the image point at the middle of the view, 0...1). `AppModel.displayRect` turns that into where the image sits. Pinch (`MagnificationGesture`), drag to pan, double-click (`SpatialTapGesture`) zooms to 3x on that spot or back to fit, Command-scroll zooms, two-finger scroll pans (a local `NSEvent` scroll-wheel monitor, active only while the pointer is over the preview), View menu Zoom In / Out / to Fit (Command =, -, 0), and the − / Fit / + buttons in the preview bar. Zoom resets to fit on changing photo, view or corner editing. Past 1.25x (`zoomedIn`) the preview is rendered from the full-resolution page and the Original view and corner editor use the full-resolution photo (`PageSession.originalFull()`, made on first use), so details are sharp. `ZoomView` draws only the visible part of the image (`CGImage.cropping`) so large zooms stay light. Corner dots stay the same size at any zoom.
- Print size: `PrintSpec` / `PrintInfo` / `Engine.printLayout` / `Engine.printInfo` in Engine.swift; the size lives in `PhotoSettings` (`printWidth`, `printHeight`, `printMatchOrientation`); the on/off toggle (`printEnabled`, stored in UserDefaults) and the dpi text (`printSummary`) are in `AppModel`; controls in `PrintSizeControls` in Views.swift.

Things that bit or nearly bit during development:
- A struct named `Settings` clashes with SwiftUI's `Settings` scene; it is called `PhotoSettings`.
- In the corner editor, `.gesture` must be attached before `.position`, otherwise every handle's drag area covers the whole view.
- `onChange(of:) { value in }` (one parameter) is used because the target is macOS 13. It is deprecated on newer SDKs but compiles.
- `cp_render` must be called once for the whole output region. Splitting it into strips breaks the feathering at the page boundary.
- Bitmaps are created with `createCGImage` then drawn into a `CGContext` so row order is certain (top row first).
- When reusing the selected photo's session for export, check `isLoading` so a stale session (after rotate or corner changes) is not used.

## 6b. Windows and Ubuntu apps

Same behaviour as the Mac app; the code is a C# port of `Model.swift`, `Engine.swift` and `Projects.swift` (`desktop/CleanPage.Shared`) with a native interface per system. Differences from the Mac:
- **No Apple Vision and no Core Image.** Straightening, rotation and choosing the page outline are in the C core (Dec 16): `cp_straighten_size`, `cp_straighten` (homography, bilinear), `cp_rotate90`, `cp_edge_score` (port of Swift's `edgeScore`) and `cp_find_page` (`cp_detect_page`, then the score check, else the whole photo). The engine is built as `libcleanpage.so` / `cleanpage.dll` (`CP_API` marks exported functions on Windows) by an MSBuild target in each app's csproj (gcc on Linux, clang on Windows). Page finding is therefore only the built-in finder: photos where Apple's detector helped (School of Love on the glossy table) need Adjust Corners more often.
- Images: Ubuntu uses GdkPixbuf (JPEG, PNG, TIFF, WebP; HEIC with `heif-gdk-pixbuf`, recommended by the .deb); Windows uses WIC (HEIC needs Microsoft's free HEIF Image Extensions). Photos are turned upright from their EXIF orientation. JPEG dpi is written into the JFIF header; the PDF is written by hand (`Pdf.SinglePage`) with the JPEG embedded.
- Saved projects and preferences: `~/.local/share/Clean Page/` (Ubuntu) and `%LOCALAPPDATA%\Clean Page\` (Windows), `Projects/<ID>/project.json` with the Mac's keys (originals referenced by path only, no bookmarks), plus `preferences.json`.
- Updates: `Updates.Check` reads `releases/latest/download/latest.json` (`{version, notes, page, downloads:{windows, linux, mac}}`, written by `release.yml` after all three platforms are uploaded) and shows a banner with Download / Not Now (skipped version remembered).
- Interface: sidebar with photo list, the view switcher (Cleaned / Instagram 3:4 / Print / Transparent / Original), the preview with zoom (Ctrl+scroll, pinch, double-click, − Fit +) and corner editing, and the inspector with the same sections as the Mac. Scrolling over the inspector scrolls it rather than moving a slider. Shortcuts: Ctrl+O, Ctrl+R, Ctrl+plus/minus/0, F1 (guide), Delete.
- Ubuntu targets libadwaita 1.5 / GTK 4.14 (Ubuntu 24.04 LTS); don't use newer APIs.

## 6c. iPhone and iPad app

SwiftUI, iOS 17+, iPhone portrait only, iPad all orientations. Uses `Shared/Engine.swift` and `Shared/Projects.swift` unchanged.
- **Projects:** each photo (camera or library) is copied into its project folder (`ProjectStore.storeOriginal`, `original.heic` from the camera, the library's own format from the picker with `preferredItemEncoding: .current`). `thumbnail.jpg` (400 px, the last cleaned render) is written there whenever the Cleaned view renders, and shown in the grid. Newest first. Removing (context menu, Select mode, editor menu) asks first and deletes the project folder, which includes the copied photo; pictures already saved to Photos or Files are untouched. New drawings are named "Drawing <Mon d>".
- **Layout:** `RootView` picks `PhoneRootView` (NavigationStack: Projects grid or Welcome, then `EditorView` pushed by `model.selection`) for compact width, `PadRootView` (NavigationSplitView, inspector with `.inspector`) for regular width. Camera (`fullScreenCover`), photo picker, guide, removal alert and share sheet hang off the model's `show…` flags so any screen can open them.
- **Editor (iPhone):** picture (pinch, double-tap 3×, drag; past 1.25× `model.zoomedIn` re-renders at full resolution), view switcher with short labels (Cleaned, 3:4, Print, PNG, Original), one tool panel at a time (Framing, Color, Print Size), Corners and Rotate buttons. Name menu in the title: Rename, Reset Adjustments, Use These Settings for All Drawings, Remove Drawing.
- **Corners:** the 1600-px original with the outline; dragging a dot shows a 3× magnifier above (or below) the finger. Find Page Again re-detects; Use Whole Photo; Done saves only if something was changed. No pinch zoom here (the magnifier replaces it).
- **Share:** switches for Cleaned, Instagram 3:4, Transparent PNG, Print size, PDF (kept in UserDefaults); files are made with `Engine.export` into a temporary folder, then `UIActivityViewController` (Share), PhotoKit add-only (Save to Photos; PDFs skipped) or `UIDocumentPickerViewController(forExporting:)` (Save to Files).
- **Camera:** `AVCaptureSession` (.photo preset, back wide camera, HEVC at the largest photo size, flash off, quality priority). Video frames are checked about ten times a second with `VNDetectDocumentSegmentationRequest` (orientation `.right` in portrait), outlines with area 12-98% are kept, smoothed and drawn over the 3:4 viewfinder with the outside dimmed. CoreMotion gravity drives the level (shown when the phone is within about 35° of flat; yellow when within ~3.5°). AUTO (on by default, remembered) takes the photo when the outline has moved less than 1.5% for one second while the phone is still; a ring fills on the shutter meanwhile. The full photo is detected again by `Engine.detectPage` when it opens (Vision plus the C finder), so the live outline is only a guide. On iPad the angle follows the interface orientation.
- Info.plist (from `project.yml`): camera and add-to-Photos usage texts, `ITSAppUsesNonExemptEncryption` false (no export-compliance question), display name "Clean Page", version from `MARKETING_VERSION` (release tag on GitHub) and build `<commit count>.<run number>`.
- Not yet: iCloud sync (user said no for now), multiple photos at once from the library, pinch zoom in the corner editor.

## 7. Testing the C core on Linux

Needs gcc, Python 3 with numpy, Pillow and opencv (`cv2`). From `tools/`:

```
gcc -O2 -shared -fPIC -o libcp.so ../Core/cleanpage_core.c -lm
python3 test_core.py "<path to Samples>"          # all samples; add words to filter by name
python3 make_grid.py grid.jpg ""                  # overview of centered results ("" / " keep" / " IG")
```

`test_core.py` mimics what the Swift side does (page detect, perspective warp with OpenCV, analyze, layout, render, 3:4) and writes results to `out/`. Compare against the hand-cleaned files in `Samples/`. It does not exercise Apple's Vision detector or any Swift code.

If you change the `CPAnalysis`, `CPTone` or `CPRect` structs, update the matching ctypes definitions in `test_core.py`.

## 8. Status and known issues

Working, confirmed by the user on Nov 16: the app builds, runs and cleans photos ("working well so far").

Everything up to and including zoom: built and running on the user's Mac. Dec 14 changes (restructure, saved projects, removal confirmation): confirmed working by the user on Dec 15.

Releases (Dec 15): 1.1 published (ad hoc signed, first version with in-app updates; friends install it by hand). 1.1.1 published the same night: first release signed with the Developer ID certificate and notarized (`spctl`: "accepted, source=Notarized Developer ID"). Tested by the user: 1.1 updated itself to 1.1.1 through Check for Updates, and a fresh browser download of 1.1.1 opened with only macOS's ordinary "downloaded from the Internet" question, no Open Anyway step. Note: old "1.0 (1)" copies (local builds from before Dec 15, or the first .dmg) have no updater; anyone with one must download the newest version by hand once.

Windows and Ubuntu (Dec 16): Ubuntu app tested in the cloud session under Xvfb (welcome, adding photos, saved projects, corners, zoom, all views, removal dialog, saving every format, guide, rotate) and the .deb installed and run; Windows app built and run on GitHub's Windows machines (headless clean of a photo, screenshots of the window). Neither has been used by a person on a real computer yet. Not tested at all: drag and drop of files, the update notice (needs the first release with `latest.json`), HEIC files.

iPhone/iPad (Dec 16): builds on GitHub; screens checked in iPhone 13 mini and 12.9-inch iPad Pro simulators. Not yet run on a real device: the camera, live outline, level and auto capture, Save to Photos and Files, and performance with 12 MP photos are untested until the first TestFlight build.

Known issues:
- The `School of Love` card photographed on a glossy wood table gets the wrong page outline from the built-in finder (table glare). Since Dec 12 its title is kept but more wood shows (before, part of the title was cut away with the wood). Workaround: Adjust Corners. How Apple's detector does on it in the app is unknown.
- Paper photographed on cloth of nearly the same brightness (Song of My Kingdom) can still give a slightly loose outline; the 2% corner limit keeps it from getting worse.
- Faint perforation lines beside spiral holes can show as a very light dotted line near the binding edge.
- `School of Love Storm`: the faint title at the very top is slightly clipped at the page edge.
- With Contrast or Vividness pushed high, the mirrored paper tile in the margins can show a faint repeating pattern.
- The built-in page finder assumes a roughly upright page (corners are the extreme points along the two diagonals).
- At "Fit" the preview is rendered from a 1400 px copy, so very fine grain looks slightly cleaner there than in the saved file. Zoomed in past 1.25x it is rendered at full resolution.
- If the page outline extends past the real paper edge onto a light background (Song of My Kingdom lies on cream cloth), the paper's edge line can remain as a faint streak inside the result, deeper than the 2% frame clean-up reaches. Workaround: Adjust Corners. A possible fix is snapping each outline side inward to a long edge-parallel line.
- In "Center artwork" mode, Self-Portrait Creator (legs run off the bottom, coverage about 2%) now gets a bottom margin. The user's own version keeps the page; use "Keep page" or untick Bottom.
- No undo.

## 9. Ideas not yet done

- A before/after split view.
- Drag photos onto the Dock icon; remember window size.
- Choose the paper tile by lowest variance rather than largest size, to reduce visible repetition.
- Let the user drag the final crop rectangle directly, not only the page corners.

## 10. Change log

- Nov 15: requirements gathered; Python prototype fitted to the samples; C core written and tested on 15 samples; Swift app and build script written.
- Nov 16: first build succeeded on the user's Mac after accepting the Xcode license. Added Rotate, Name, and the rename-original toggle. Wrote this handoff.
- Nov 16 (later): user reported Song of My Kingdom clipped on the right with no margin, and a shadow streak in a corner. Reworked edge handling in the C core (two-pass junk, coverage-based run-off, frame paint-out, no extra inset on bleeding sides), made hand-placed corners exact, added the per-side margin checkboxes. Core re-tested on 15 samples; built and confirmed by the user. Then added the Transparent preview tab.
- Dec 12: added the print size feature (width and height in inches, dpi readout, Print preview tab, print-size JPEG with dpi stored). New C function `cp_layout_fit`. Then, at the user's request, made the size per piece instead of shared. Added removing single photos and "Remove All". Added the print PDF option. Replaced the bare empty state with a welcome guide (Welcome.swift, Resources/ images, build script copies Resources/). The first welcome example showed the bottom-left of Heart Energies clipped and no margin; traced to rounded page corners. Added `refine_quad` (straight-side corner fitting), the colour safeguard and the keep-artwork-in-binding-strip rule for edge trims. All 15 test samples re-checked; welcome example regenerated with a moderate margin (0.12, the app default stays 0.20).
- Dec 13: added zoom and pan to the preview and the corner editor, with full-resolution detail when zoomed in.
- Dec 14: the user moved the folder to `~/Development/Projects/Claude/clean-page`, made it a git repository, and restructured it for several platforms (`Core/`, `Shared/`, `macOS/`, `docs/`, `tools/`). Added saved projects (Mac now; shared code ready for iPhone/iPad) and a confirmation before removing photos. Planning for the iPhone/iPad app is in the project doc `clean-page-mobile-plan`.
- Dec 14 (later): repository public on GitHub; added GitHub Actions workflows for automatic build checks and releases.
- Dec 15: in-app updates (Sparkle), Apple Developer ID signing and notarization of releases, Intel build machines by default; releases 1.1 and 1.1.1.
- Dec 16: owner's maintenance guide `docs/MAINTAINING.md` and `CLAUDE.md`. Windows (WPF, Fluent) and Ubuntu (GTK 4/libadwaita) apps in `desktop/`, sharing the C core, which gained straightening and page choice; `desktop.yml` build checks; `release.yml` now also publishes the Windows zip, the Ubuntu .deb and `latest.json`. Release 1.2 published by the user with all three downloads. iPhone/iPad mockups approved, then the app in `iOS/` with `ios.yml` (build check, simulator screenshots) and `ios-release.yml` (TestFlight).
