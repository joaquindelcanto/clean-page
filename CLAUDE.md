# Notes for Claude

Clean Page: an offline Mac app (iPhone/iPad and Android planned) that cleans up phone photos of drawings.

- Read `docs/HANDOFF.md` before working: it explains the code, how to build, and how changes are tested and shipped.
- `docs/MAINTAINING.md` is the owner's guide to building, releasing, credentials and recurring obligations, written so the project can continue without Claude. Whenever a change affects any of those (workflows, build scripts, signing, updates, secrets, versions of tools, deadlines), update it in the same commit, and update its "Last updated" line.
- Keep `docs/HANDOFF.md` up to date with every change to the app.
- The repository is public. Never put passwords, keys, certificates or other secret values in any file, commit message or chat; the owner enters them directly into GitHub's encrypted secrets with the setup scripts in `macOS/`.
- All rights reserved (`LICENSE`). When adding a third-party library, add it to the third-party list in `LICENSE`. Don't suggest open-source licenses or copying code in from projects whose license requires sharing ours.
