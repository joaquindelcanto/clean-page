# Refreshing the "Clean Page builds" dashboard

The scheduled task "Refresh the Clean Page builds dashboard" follows these steps every 3 hours. Anyone (or any
Claude session) can follow them by hand too.

Dashboard: https://claude.ai/artifact/Sw5Aah8LVubr3qeMSTwLd3 (artifact slug `d201326c-7d54-4a62-9d1f-e1b2ee271006`).

1. Get the latest repository: `git clone https://github.com/joaquindelcanto/clean-page.git` (or `git pull` in an
   existing copy). Nothing is committed or pushed by a refresh.
2. Collect the data: `python3 tools/dashboard_data.py <folder>` inside your working directory (not under /tmp,
   which the upload refuses). It writes `platforms.json`, `builds.json`, `changes.json`, `release.json` and
   `refresh.json`. It needs the `gh` command, signed in or not (everything it reads is public).
3. Upload the five files to the dashboard as assets in one call (the Artifact tool's upload_asset).
4. For each dataset, find its document: `platforms`, `builds` and `changes` are at `datasets/<name>`. `release` and
   `refresh` are at `drafts/shared/datasets/<name>` while the dashboard's draft is unpublished, otherwise at
   `datasets/<name>`: read the draft path first and use it if it exists. Then, in one db_write call, `update` each
   document (with the version just read) setting `source.url` to its new `/_blob/...` url and `updated` to
   `{"at": <refreshedAt from refresh.json>, "by": "Claude, from GitHub"}`.
5. Never delete assets (each deletion asks the owner for approval) and never change the dashboard's page files.
   If any step fails, stop and say which, without retrying more than once.
