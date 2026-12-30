#!/usr/bin/env python3
"""Book files by the Swift rules (Shared/BookFile.swift, Shared/Books.swift, Shared/Projects.swift), written
independently of the C# port so the two can be checked against each other (Dec 30, 2026).

  python3 swift_rules.py write <folder>   makes <folder>/swift.cleanbook and <folder>/expected.json
  python3 swift_rules.py read <file>      reads a book file as Swift would (every required key), checks each page's
                                          fingerprint against its file and record, and the book's version

Only made-up content: the "photos" are random bytes.
"""
import json, os, random, struct, sys, uuid
from datetime import datetime, timezone

MAGIC = b"CLEANBOOK1\n"


def swift_description(v: float) -> str:
    """Swift's String(Double): shortest round-trip digits; Python's repr follows the same rules for these values."""
    return repr(float(v))


def swift_json_number(v: float) -> str:
    s = swift_description(v)
    return s[:-2] if s.endswith(".0") else s


def fnv36(text: str) -> str:
    h = 1469598103934665603
    for b in text.encode("utf-8"):
        h = ((h ^ b) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    out = ""
    while h:
        out = digits[h % 36] + out
        h //= 36
    return out or "0"


def settings_json(s: dict) -> str:
    # PhotoSettings.encode: optional margins only when set; JSONEncoder sortedKeys, compact
    parts = []
    for k in sorted(s.keys(), key=lambda k: k.encode("utf-8")):
        v = s[k]
        if isinstance(v, bool):
            parts.append('"%s":%s' % (k, "true" if v else "false"))
        else:
            parts.append('"%s":%s' % (k, swift_json_number(v)))
    return "{" + ",".join(parts) + "}"


def fingerprint(r: dict, file_size: int) -> str:
    quad = ";".join("%.4f,%.4f" % (p[0], p[1]) for p in (r.get("quad") or []))
    return fnv36("|".join([r.get("name", "Artwork"), r.get("dateMade", ""), r.get("media", ""), r.get("description", ""),
                           r.get("notes", ""), r.get("artist", ""), str(r.get("rotation", 0)), quad,
                           settings_json(r["settings"]), str(file_size)]))


def version(book: dict, prints: dict) -> str:
    pages = [pid + ":" + prints[pid] for pid in book["pages"] if pid in prints]
    return fnv36("|".join([book["title"], book["subtitle"], book["cloth"], book.get("coverPage", ""), book["layout"],
                           swift_description(book["pageWidth"]), swift_description(book["pageHeight"]),
                           swift_description(book["margin"])]) + "#" + ",".join(pages))


def iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def uid() -> str:
    return str(uuid.uuid4()).upper()


def write(folder: str):
    os.makedirs(folder, exist_ok=True)
    rnd = random.Random(30)
    now = iso(datetime(2026, 12, 30, 8, 43, 0, tzinfo=timezone.utc))
    default = {"contrast": 1.0, "keepPage": False, "margin": 0.2, "printHeight": 10.0, "printMatchOrientation": True,
               "printWidth": 8.0, "vividness": 1.0, "whitening": 0.5}
    pages_in = [
        # plain page, automatic corners
        ({"name": "Sam Rivera Sketch", "settings": dict(default), "rotation": 0}, "original.jpg"),
        # hand-placed corners with values on a %.4f rounding tie and long doubles, odd slider values, margins set,
        # every detail filled in, accents and emoji, hidden
        ({"name": "Árbol de la vida 🌳", "dateMade": "about 2010", "media": "Crayón | pencil", "description": "Line one\nline two",
          "notes": "private", "artist": "Sam Rivera", "rotation": 3, "hidden": True,
          "quad": [[1234.03125, 10.00005], [3999.123456789, 12.5], [4011.96875, 2999.99995], [8.0, 3001.0001]],
          "settings": dict(default, margin=0.35000000000000003, whitening=0.7, contrast=1.15, vividness=0.95,
                           marginL=True, marginB=False, printWidth=8.5, printHeight=11.0, printMatchOrientation=False,
                           keepPage=True)}, "original.heic"),
        # a finished picture (someone else's page, kept as received)
        ({"name": "Received piece", "settings": dict(default), "rotation": 0}, "picture.jpg"),
    ]
    pages, files = [], []
    for rec, fname in pages_in:
        pid = uid()
        data = bytes(rnd.getrandbits(8) for _ in range(rnd.randint(2000, 9000)))
        r = {"id": pid, "created": now, "modified": now, "originalFileName": fname}
        r.update(rec)
        kind = "picture" if fname.startswith("picture") else "original"
        pages.append({"id": pid, "kind": kind, "record": r, "fileName": fname, "fingerprint": fingerprint(r, len(data))})
        files.append(data)
    book = {"id": uid(), "title": "Winter Book — ñ", "subtitle": "Sketches", "cloth": "plum", "coverPage": pages[1]["id"],
            "pages": [p["id"] for p in pages], "layout": "bookPage", "pageWidth": 8.27, "pageHeight": 11.69, "margin": 0.75,
            "created": now}
    prints = {p["id"]: p["fingerprint"] for p in pages}
    ver = version(book, prints)
    offset = 0
    for p, data in zip(pages, files):
        p["offset"], p["length"] = offset, len(data)
        offset += len(data)
    manifest = {"format": 1, "sent": now, "from": {"name": "Sam Rivera", "library": uid()}, "device": "Mac",
                "forOthers": False, "book": book, "version": ver, "pages": pages}
    js = json.dumps(manifest, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    with open(os.path.join(folder, "swift.cleanbook"), "wb") as f:
        f.write(MAGIC + struct.pack(">Q", len(js)) + js)
        for data in files:
            f.write(data)
    expected = {"version": ver, "pages": [{"id": p["id"], "fingerprint": p["fingerprint"], "length": p["length"]} for p in pages],
                "settingsJson": [settings_json(p["record"]["settings"]) for p in pages]}
    json.dump(expected, open(os.path.join(folder, "expected.json"), "w"), indent=1)
    print("wrote", os.path.join(folder, "swift.cleanbook"), "version", ver)


REQUIRED_MANIFEST = ["format", "sent", "from", "forOthers", "book", "version", "pages"]
REQUIRED_PAGE = ["id", "kind", "record", "fileName", "fingerprint", "offset", "length"]


def read(path: str) -> int:
    raw = open(path, "rb").read()
    assert raw[:len(MAGIC)] == MAGIC, "not a book"
    n = struct.unpack(">Q", raw[len(MAGIC):len(MAGIC) + 8])[0]
    start = len(MAGIC) + 8 + n
    m = json.loads(raw[len(MAGIC) + 8:start].decode("utf-8"))
    problems = []
    for k in REQUIRED_MANIFEST:
        if k not in m: problems.append("manifest lacks " + k)
    for k in ["name", "library"]:
        if k not in m.get("from", {}): problems.append("from lacks " + k)
    b = m["book"]
    if "id" not in b: problems.append("book lacks id")
    for key in ["sent"]:
        try: datetime.strptime(m[key], "%Y-%m-%dT%H:%M:%SZ")
        except Exception: problems.append("date not in Swift's .iso8601 form: " + str(m.get(key)))
    try: datetime.strptime(b["created"], "%Y-%m-%dT%H:%M:%SZ")
    except Exception: problems.append("book date not in Swift's .iso8601 form")
    prints = {}
    for p in m["pages"]:
        for k in REQUIRED_PAGE:
            if k not in p: problems.append("page lacks " + k)
        r = p["record"]
        for k in ["created", "modified"]:
            try: datetime.strptime(r[k], "%Y-%m-%dT%H:%M:%SZ")
            except Exception: problems.append("record date not in Swift's .iso8601 form: " + str(r.get(k)))
        if r["id"] != r["id"].upper(): problems.append("lower-case id")
        data = raw[start + p["offset"]:start + p["offset"] + p["length"]]
        if len(data) != p["length"]: problems.append("page file cut short")
        fp = fingerprint(r, len(data))
        # a book for someone else carries each page's fingerprint from the original (BookLibrary.makeBookFile),
        # and so does a finished picture passed on, so only your own photos are checked
        if not m["forOthers"] and p["kind"] == "original" and fp != p["fingerprint"]:
            problems.append("fingerprint differs for %s: Swift rules %s, file %s (settings %s)" % (r.get("name"), fp, p["fingerprint"], settings_json(r["settings"])))
        prints[p["id"]] = p["fingerprint"]
    v = version(b, prints)
    if v != m["version"]: problems.append("version differs: Swift rules %s, file %s" % (v, m["version"]))
    for line in problems: print("PROBLEM:", line)
    print("read %s: %d pages, version %s, %s" % (os.path.basename(path), len(m["pages"]), m["version"], "OK" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    if sys.argv[1] == "write": write(sys.argv[2])
    else: sys.exit(read(sys.argv[2]))
