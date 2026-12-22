#!/bin/bash
# Keeps track of a feedback report: its status, notes on what was done about it, and whether the owner replied.
# Run from the project folder on the owner's Mac (Claude runs it through the Claude app's connection to the folder).
# Uses Claude's key in .feedback/read-key (made by "macOS/Let Claude Read Feedback.command"), which can do these
# things but can't remove anything; notes added with it show as "Claude" on the reports page.
#   tools/update-feedback.sh <report> [--status new|seen|done] [--note "text"] [--replied yes|no]
#   <report> is the report's ID, or its first 8 characters (as in .feedback/reports/<date> <id8>).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -s .feedback/read-key ] || { echo "No key yet: run macOS/Let Claude Read Feedback.command"; exit 1; }
exec python3 - "$@" <<'PY'
import json, sys, urllib.request, urllib.error
SERVER = "https://clean-page-feedback.joaquin-delcanto.workers.dev"
key = open(".feedback/read-key").read().strip()       # read here, never put on a command line

def call(method, path, body=None):
    req = urllib.request.Request(SERVER + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                 headers={"Authorization": "Bearer " + key, "Content-Type": "application/json",
                                          "User-Agent": "CleanPage-tools/1"})   # Cloudflare turns away Python's own name (error 1010)
    try:
        with urllib.request.urlopen(req, timeout=30) as r: return json.load(r)
    except urllib.error.HTTPError as e:
        sys.exit("The server said: " + e.read().decode(errors="replace"))

args = sys.argv[1:]
if not args or args[0].startswith("-"): sys.exit(__doc__ or "usage: tools/update-feedback.sh <report> [--status S] [--note TEXT] [--replied yes|no]")
want, opts = args[0].lower(), args[1:]
reports = call("GET", "/v1/reports?limit=500")["reports"]
found = [r for r in reports if r["id"].startswith(want)]
if len(found) != 1: sys.exit("No report starts with " + want if not found else "More than one report starts with " + want)
rid = found[0]["id"]
i = 0
while i < len(opts):
    o = opts[i]; v = opts[i + 1] if i + 1 < len(opts) else sys.exit("Missing a value after " + o)
    if o == "--status": call("POST", "/v1/reports/%s/status" % rid, {"status": v})
    elif o == "--note": call("POST", "/v1/reports/%s/notes" % rid, {"text": v})
    elif o == "--replied": call("POST", "/v1/reports/%s/replied" % rid, {"replied": v.lower() in ("yes", "true", "1")})
    else: sys.exit("Unknown option " + o)
    i += 2
r = [x for x in call("GET", "/v1/reports?limit=500")["reports"] if x["id"] == rid][0]
print(r["created"][:16], r["kind"], "·", r["status"], "·", "replied " + r["replied"][:10] if r.get("replied") else ("not replied" if r.get("contact") else "no email given"))
for n in r.get("notes") or []: print("  " + n["created"][:10], "Claude:" if n["author"] == "claude" else "You:", n["text"])
PY
