#!/bin/bash
# Downloads feedback reports and their pictures into .feedback/ (git ignores it), for Claude to read.
# Run from the project folder, on the owner's Mac (Claude runs it through the Claude app's connection to the
# folder). Needs the read-only key in .feedback/read-key (made by "macOS/Let Claude Read Feedback.command").
#   tools/fetch-feedback.sh [status]     status: new (default), seen, done or all
# To set a report's status, add a note or mark it replied: tools/update-feedback.sh
set -euo pipefail
cd "$(dirname "$0")/.."
SERVER="https://clean-page-feedback.joaquin-delcanto.workers.dev"
KEYFILE=".feedback/read-key"
[ -s "$KEYFILE" ] || { echo "No read-only key yet: run macOS/Let Claude Read Feedback.command"; exit 1; }
STATUS="${1:-new}"
Q="limit=100"; [ "$STATUS" != "all" ] && Q="$Q&status=$STATUS"
AUTH="Authorization: Bearer $(cat "$KEYFILE")"
mkdir -p .feedback/reports
curl -fsS -H "$AUTH" "$SERVER/v1/reports?$Q" -o .feedback/reports.json
python3 - <<'PY'
import json, os, subprocess
data = json.load(open(".feedback/reports.json"))["reports"]
key = open(".feedback/read-key").read().strip()
for r in data:
    d = os.path.join(".feedback/reports", r["created"][:10] + " " + r["id"][:8])
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "report.json"), "w") as f: json.dump(r, f, indent=2)
    for kind in [k for k in (r.get("pictures") or "").split(",") if k]:
        path = os.path.join(d, kind + (".png" if kind == "transparent" else ".jpg"))
        if os.path.exists(path): continue
        subprocess.run(["curl", "-fsS", "-H", "Authorization: Bearer " + key, "-o", path,
                        "https://clean-page-feedback.joaquin-delcanto.workers.dev/v1/reports/" + r["id"] + "/picture/" + kind], check=False)
    reply = ("replied" if r.get("replied") else "no reply yet") if r.get("contact") else "no email"
    print(r["created"][:16], r["kind"].ljust(8), r["status"].ljust(5), reply.ljust(13), (r.get("pictures") or "-").ljust(28), d)
    for n in r.get("notes") or []: print("    " + n["created"][:10], "Claude:" if n["author"] == "claude" else "You:", n["text"][:200])
PY
