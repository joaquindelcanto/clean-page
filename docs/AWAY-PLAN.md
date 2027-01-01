# Work while the owner is away (Dec 30, 2026 – Jan 11, 2027)

The owner (Joaquin) is travelling and asked Claude to keep working on Clean Page, twice a day, on five items
(Dec 29). Each run is a fresh session started by a scheduled task: it reads this file and `docs/AWAY-LOG.md`,
does the next piece of work, and writes down what it did. Nobody is there to answer questions: when something
needs a decision, write the question in the log and move on to something else.

## Rules for every run

- Read `CLAUDE.md`, `docs/HANDOFF.md` and the last entries of `docs/AWAY-LOG.md` first.
- **Nothing reaches the owner's iPhone, Mac or the public downloads while he is away.** Never push app changes to
  `main`, never merge, never dispatch `ios-release.yml` or `release.yml`, never create tags or releases. Work on the
  branches below; check builds by dispatching the build workflows on the branch:
  `gh api -X POST repos/joaquindelcanto/clean-page/actions/workflows/<file>/dispatches -f ref=<branch>`
  (`desktop.yml` for Windows/Ubuntu, `build.yml` for Mac, `ios.yml` for iPhone/iPad), then read the result with
  `gh run list -R joaquindelcanto/clean-page --branch <branch>` and `gh run view <id> --log-failed`.
  `.NET` is installed in the workspace (`dotnet build desktop/CleanPage.Linux` works for a quick check);
  Swift is not.
- The only files pushed to `main`: `docs/AWAY-LOG.md` (and this plan, if it needs correcting). They trigger no
  builds.
- Branches: `away/desktop` (items 1 and 2), `away/light-surfaces` (item 4), `away/android` (item 5). Start a branch
  from `main` the first time; afterwards keep committing to it. Rebase is not needed: the owner merges when back.
- Keep `docs/HANDOFF.md` (and `docs/MAINTAINING.md` when workflows, tools or secrets change) up to date **on the
  branch**, in the same commit as the change, as CLAUDE.md asks.
- The repository is public: no secrets, no reports' contents, no pictures of the owner's artwork, nothing about
  Developer ID signing. Screenshots in build logs only with made-up content ("Sam Rivera").
- Commit as `-c user.name="Joaquin del Canto" -c user.email="joaquin@users.noreply.github.com"`, push with
  `git -c push.negotiate=true push -q origin <branch>`. End commit messages with the Co-Authored-By line used in
  the repository's history.
- Before stopping, append an entry to `docs/AWAY-LOG.md` on `main`: date and time, what was done, which branch and
  commit, build results, anything left half done, and questions for the owner. Plain language: he is an artist,
  not a programmer. Keep it short.
- Don't start anything you can't leave in a working state (builds passing) by the end of the run; if a run ends
  with a broken build, say so at the top of the log entry and fix it first next time.
- From January 12, 2027 on, do nothing except write one log line saying the plan has ended.

## Order of work

Each run: first item 3 if it is due, then continue with the first unfinished item of 1, 2, 4, 5.

### 1. Hidden pages on Windows and Ubuntu (`away/desktop`)
Same feature as on the Mac (HANDOFF, "Dec 29 — Hidden pages"): `hidden` in the project record (written only when
true, read by the C# `Projects.cs` so it round-trips with the Apple apps' files), Hide / Unhide in the page's menu,
"Visibility: Visible / Hidden" in the inspector, a Hidden section at the end of the page list that is locked until
the person proves it's them, "Lock Hidden", Remove All and exporting all pages leave hidden pages alone, the
reminder after hiding that their own photo file is not hidden.
- Windows: Windows Hello (`Windows.Security.Credentials.UI.UserConsentVerifier`), which falls back to the PIN or
  password; if Hello isn't set up, the Windows sign-in password through `CredUIPromptForWindowsCredentials` +
  `LogonUser`, or open without asking if neither is possible (as Photos does with no passcode). Lock when the
  window is minimised or the session locks (`SystemEvents.SessionSwitch`).
- Ubuntu: the account password, owner's request ("Ubuntu users have a general password for their account. Is it
  possible to use a prompt for that same password?"). A password dialog of our own, checked through PAM
  (`libpam.so.0`: `pam_start("login"…)`, `pam_authenticate`) for the current user, which works without root
  through `unix_chkpwd`. Never keep or log the password. Lock when the window is minimised.
- Books aren't on the desktop yet, so no book question here (see item 2).

### 2. Books on Windows and Ubuntu (`away/desktop`, after item 1)
The Apple apps' books (HANDOFF: Books, Dec 19–21; shared rules in `Shared/BookLibrary.swift` and
`Shared/BookFile.swift`): a book list in the sidebar, New Book, Arrange (add, move, take out pages), cover and page
settings, reading a book page by page, and book files (`.cleanbook`) to send and open with exactly the same format
and rules, so a book made on the Mac opens on Windows and back. Hidden pages follow the Dec 29 rules (shown only
while Hidden is unlocked; sending asks "Include the hidden pages?"). Port the rules faithfully from the Swift
files; keep the desktop look of the existing apps. Big item: work in stages that each build (data and file format
first, with a check that a book file written by the Swift rules opens, then screens).

### 3. Feedback pass (every 3 days; private repository)
`joaquindelcanto/clean-page-feedback` (read its CLAUDE.md: never copy report contents anywhere public). Fetch new
reports with `{"fetch":"new"}`, read them, and for each add a short note: what it's about, whether it looks like a
bug, an idea or a question, likely cause if visible, and which item or file it relates to. Set status "seen". Don't
change "replied", don't contact anyone, don't fix app code for them on `main` (a fix may go on a branch, mentioned
in the note). Then `{"clear_inbox": true}`. In the log: how many reports, one line each, no personal details.

### 4. Light coloured surfaces (`away/light-surfaces`)
Pages on coloured card or kraft paper still turn white (HANDOFF: "Not yet: light coloured surfaces"). The engine
can't tell kraft paper from white paper under warm light by colour alone; look for other signs (the page outline's
surroundings, the colour in shade vs. light, what the ink looks like, saturation well beyond any lamp's) and keep
such a surface's colour the way dark surfaces are kept (`CPAnalysis.surface = 1`). It must not change white paper:
check with `tools/test_core.py` that the samples come out the same before and after (build the core with
`gcc -O2 -shared -fPIC -o tools/libcp.so Core/cleanpage_core.c -lm`; keep a copy of the library built from `main`
to compare against, and never overwrite a library that is loaded). The owner's 21 samples are in the private
repository under `samples/` (his permission, Dec 29). They are his own artwork: use them only inside the
workspace, never publish them, never put them in the public repository or a build log.

### 5. Android groundwork (`away/android`)
Planned in the project's `claude/clean-page-mobile-plan.md` (Project doc). A Kotlin + Jetpack Compose app in
`android/` that builds the shared C core with the NDK (JNI wrapper for `cp_analyze`, `cp_render`, `cp_find_page`,
`cp_straighten`), a GitHub workflow `android.yml` that runs on push to `away/android` and builds a debug APK, and a
first screen that opens a picture from the device and shows the cleaned version. No Play Store, no signing keys.
Add any library to the third-party list in `LICENSE`.

## After the five items (added Jan 1, 2027 by the run that finished item 5)
Items 1, 2, 4 and 5 all have a first version. From now on, each run does the feedback pass if it's due, then the
first unfinished of these, one piece per run, each left building:
- **a. The owner's own idea report of Dec 30 (3f660324):** new pages start with contrast 1.3 and vividness 1.22
  (where he put the sliders) instead of 1.0, in every app (Swift `PhotoSettings`, C# `PhotoSettings`, Android
  `PhotoSettings`; Reset goes back to these; saved pages keep what they have). On a new branch `away/defaults` from
  `main`. Run `tools/test_core.py` before and after on the samples and say in the log what changes (every picture
  will look punchier). Leave it for him to merge or drop.
- **b. Android, next stages (`away/android`)**, in the iPhone app's order: Color and Framing controls (the same
  sliders and ranges as `iOS/Sources/Controls.swift`); saving and sharing through the system share sheet (cleaned,
  3:4, transparent PNG); saved pages; corner editing. No camera yet, no Play Store, no signing keys. Keep the
  emulator check and its screenshots passing.
- When a and b are done: only the feedback pass, and otherwise a one-line log entry.
