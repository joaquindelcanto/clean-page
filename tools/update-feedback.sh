#!/bin/bash
# Keeps track of a feedback report: its status, notes on what was done about it, and whether the owner replied.
# Run from the project folder on the owner's Mac (Claude runs it through the Claude app's connection to the folder).
# Uses Claude's key in .feedback/read-key (made by "macOS/Let Claude Read Feedback.command"), which can do these
# things but can't remove anything; notes added with it show as "Claude" on the reports page.
#   tools/update-feedback.sh <report> [--status new|seen|done] [--note "text" [--image picture.jpg ...]] [--replied yes|no]
#   --image (up to four) adds a JPEG or PNG to the note, such as a before-and-after; large ones are made smaller first.
#   <report> is the report's ID, or its first 8 characters (as in .feedback/reports/<date> <id8>).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -s .feedback/read-key ] || { echo "No key yet: run macOS/Let Claude Read Feedback.command"; exit 1; }
exec python3 - "$@" <<'PY'
import base64, json, os, subprocess, sys, tempfile, urllib.request, urllib.error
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
def picture(path):
    """A picture as base64, made smaller (JPEG, at most 2400 pixels) with macOS's sips if over 1.8 MB."""
    if not os.path.isfile(path): sys.exit("No such picture: " + path)
    data = open(path, "rb").read()
    if len(data) > 1_800_000 or not (data[:3] == b"\xff\xd8\xff" or data[:4] == b"\x89PNG"):
        out = os.path.join(tempfile.mkdtemp(), "picture.jpg")
        subprocess.run(["sips", "-Z", "2400", "-s", "format", "jpeg", "-s", "formatOptions", "80", path, "--out", out],
                       check=True, stdout=subprocess.DEVNULL)
        data = open(out, "rb").read()
    return base64.b64encode(data).decode()

status = note = replied = None
images = []
i = 0
while i < len(opts):
    o = opts[i]; v = opts[i + 1] if i + 1 < len(opts) else sys.exit("Missing a value after " + o)
    if o == "--status": status = v
    elif o == "--note": note = v
    elif o == "--image": images.append(picture(v))
    elif o == "--replied": replied = v.lower() in ("yes", "true", "1")
    else: sys.exit("Unknown option " + o)
    i += 2
if images and not note: sys.exit("Pictures go with a note: add --note \"...\"")
if note: call("POST", "/v1/reports/%s/notes" % rid, {"text": note, "images": images})
if status: call("POST", "/v1/reports/%s/status" % rid, {"status": status})
if replied is not None: call("POST", "/v1/reports/%s/replied" % rid, {"replied": replied})
r = [x for x in call("GET", "/v1/reports?limit=500")["reports"] if x["id"] == rid][0]
print(r["created"][:16], r["kind"], "·", r["status"], "·", "replied " + r["replied"][:10] if r.get("replied") else ("not replied" if r.get("contact") else "no email given"))
for n in r.get("notes") or []:
    pics = len(n.get("images") or [])
    print("  " + n["created"][:10], "Claude:" if n["author"] == "claude" else "You:", n["text"] + (" [%d picture%s]" % (pics, "" if pics == 1 else "s") if pics else ""))
PY
