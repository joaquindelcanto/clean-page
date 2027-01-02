#!/usr/bin/env python3
"""Checks the Android app's page pipeline (android/app/src/main/cpp/cp_session.c) on a computer.

Builds cp_session.c with the C engine into a library, then:
  1. a made-up photo: a white page with a drawing, turned and shaded on a dark table. The page must be found
     within a few pixels, and the cleaned paper must come out white;
  2. the public welcome photo (macOS/Resources/welcome-before.jpg), cleaned at full size and as a small preview;
  3. the Framing choices: Keep page, the margin, and "Add margin on" for each side.
Usage: python3 tools/test_android_session.py [output folder]   (needs gcc, numpy and Pillow)
"""
import ctypes, os, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CPP = os.path.join(ROOT, "android", "app", "src", "main", "cpp")


class Rect(ctypes.Structure):
    _fields_ = [("x", ctypes.c_int32), ("y", ctypes.c_int32), ("w", ctypes.c_int32), ("h", ctypes.c_int32)]


class Tone(ctypes.Structure):
    _fields_ = [("knee0", ctypes.c_float), ("knee1", ctypes.c_float), ("contrast", ctypes.c_float), ("saturation", ctypes.c_float)]


def build(tmp):
    lib = os.path.join(tmp, "libcps.so")
    subprocess.check_call(["gcc", "-O2", "-shared", "-fPIC", "-o", lib,
                           "-I", os.path.join(ROOT, "Core"), os.path.join(ROOT, "Core", "cleanpage_core.c"),
                           os.path.join(CPP, "cp_session.c"), "-lm"])
    L = ctypes.CDLL(lib)
    P, F = ctypes.c_void_p, ctypes.POINTER(ctypes.c_float)
    L.cps_open.restype = P
    L.cps_open.argtypes = [ctypes.c_char_p, ctypes.c_int32, ctypes.c_int32, ctypes.c_int32, F]
    L.cps_close.argtypes = [P]
    L.cps_quad.restype = ctypes.c_int32
    L.cps_quad.argtypes = [P, F]
    L.cps_page_size.argtypes = [P, ctypes.POINTER(ctypes.c_int32), ctypes.POINTER(ctypes.c_int32)]
    I = ctypes.POINTER(ctypes.c_int32)
    L.cps_layout.argtypes = [P, ctypes.c_int32, ctypes.c_float, I, ctypes.POINTER(Rect), ctypes.POINTER(Rect)]
    L.cps_auto_margins.argtypes = [P, I]
    L.cps_preview_scale.restype = ctypes.c_double
    L.cps_preview_scale.argtypes = [P]
    L.cps_tone.restype = Tone
    L.cps_tone.argtypes = [ctypes.c_float] * 3
    L.cps_render.restype = ctypes.c_int32
    L.cps_render.argtypes = [P, Rect, ctypes.POINTER(Tone), ctypes.c_char_p, ctypes.c_int32, ctypes.c_int32, ctypes.c_int32]
    return L


def open_photo(L, img, quad=None):
    a = np.ascontiguousarray(np.asarray(img.convert("RGBA"), dtype=np.uint8))
    h, w = a.shape[:2]
    q = (ctypes.c_float * 8)(*quad) if quad else None
    s = L.cps_open(a.tobytes(), w, h, w * 4, q)
    assert s, "cps_open failed"
    return s


def render(L, s, r, out_w, out_h, tone):
    buf = ctypes.create_string_buffer(out_w * out_h * 4)
    assert L.cps_render(s, r, ctypes.byref(tone), buf, out_w, out_h, out_w * 4) == 0, "cps_render failed"
    return Image.frombuffer("RGBA", (out_w, out_h), buf.raw, "raw", "RGBA", 0, 1).convert("RGB")


def made_up_photo():
    """A 3000 x 2250 'phone photo': brown table, a white page turned a little, warm light falling off, a drawing."""
    W, H = 3000, 2250
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    table = np.stack([np.full((H, W), 92.0), np.full((H, W), 64.0), np.full((H, W), 45.0)], -1)
    quad = [(700, 260), (2330, 330), (2270, 2020), (640, 1960)]
    mask = Image.new("L", (W, H), 0)
    ImageDraw.Draw(mask).polygon(quad, fill=255)
    m = np.asarray(mask, dtype=np.float32)[..., None] / 255
    paper = np.stack([np.full((H, W), 250.0), np.full((H, W), 246.0), np.full((H, W), 236.0)], -1)
    img = table * (1 - m) + paper * m
    light = 1.0 - 0.28 * (xx / W) - 0.12 * (yy / H)            # brighter at the top left
    img = img * light[..., None] * np.array([1.0, 0.96, 0.86])  # warm lamp
    pic = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(pic)
    d.ellipse((1100, 700, 1800, 1400), outline=(40, 60, 150), width=22)
    d.line((1000, 1600, 1900, 1550), fill=(170, 40, 40), width=30)
    d.text((1150, 1750), "Sam Rivera", fill=(30, 30, 30))
    return pic, [c for p in quad for c in p]


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else None
    if out:
        os.makedirs(out, exist_ok=True)
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        L = build(tmp)
        tone = L.cps_tone(0.5, 1.0, 1.0)

        # 1. made-up photo
        pic, truth = made_up_photo()
        s = open_photo(L, pic)
        q = (ctypes.c_float * 8)()
        found = L.cps_quad(s, q)
        err = max(abs(q[i] - truth[i]) for i in range(8))
        print(f"made-up photo: outline found={found}, largest corner error {err:.1f} px")
        if not found or err > 20:
            failures.append("page outline on the made-up photo")
        pw, ph = ctypes.c_int32(), ctypes.c_int32()
        L.cps_page_size(s, ctypes.byref(pw), ctypes.byref(ph))
        m, ig = Rect(), Rect()
        L.cps_layout(s, 1, 0.2, None, ctypes.byref(m), ctypes.byref(ig))
        full = render(L, s, m, m.w, m.h, tone)
        a = np.asarray(full, dtype=np.float32)
        corner = a[: a.shape[0] // 8, -a.shape[1] // 8:]            # bare paper, top right (the darkest part before)
        print(f"  page {pw.value} x {ph.value}, picture {m.w} x {m.h}, bare paper now {corner.reshape(-1, 3).mean(0).round(1)}")
        if corner.mean() < 245 or np.ptp(corner.reshape(-1, 3).mean(0)) > 6:
            failures.append("paper isn't white on the made-up photo")
        small_w = 600
        small = render(L, s, m, small_w, round(m.h * small_w / m.w), tone)   # preview path
        diff = np.abs(np.asarray(small, dtype=np.float32) - np.asarray(full.resize(small.size, Image.BOX), dtype=np.float32)).mean()
        print(f"  small preview vs full size shrunk: mean difference {diff:.2f}")
        if diff > 4:
            failures.append("preview differs from the full-size picture")
        if out:
            pic.save(os.path.join(out, "made-up-photo.jpg"), quality=85)
            full.save(os.path.join(out, "made-up-cleaned.jpg"), quality=90)
        L.cps_close(s)

        # corners given by hand are used as they are
        s = open_photo(L, pic, truth)
        L.cps_quad(s, q)
        if max(abs(q[i] - truth[i]) for i in range(8)) > 0.01:
            failures.append("corners given by hand were changed")
        L.cps_close(s)

        # 2. the welcome photo
        welcome = Image.open(os.path.join(ROOT, "macOS", "Resources", "welcome-before.jpg"))
        s = open_photo(L, welcome)
        L.cps_layout(s, 0, 0.2, None, ctypes.byref(m), ctypes.byref(ig))
        w = render(L, s, m, m.w, m.h, tone)
        print(f"welcome photo {welcome.size}: outline found={L.cps_quad(s, q)}, picture {m.w} x {m.h}")
        if out:
            w.save(os.path.join(out, "welcome-cleaned.jpg"), quality=90)
            render(L, s, ig, 540, 720, tone).save(os.path.join(out, "welcome-3x4.jpg"), quality=90)

        # 3. Framing, on the welcome photo: what the app chose, then the person's choices
        auto = (ctypes.c_int32 * 4)()
        L.cps_auto_margins(s, auto)
        base = (m.x, m.y, m.w, m.h)
        print(f"  margins the app chose (left, right, top, bottom): {list(auto)}; preview scale {L.cps_preview_scale(s):.3f}")
        if not 0 < L.cps_preview_scale(s) <= 1:
            failures.append("preview scale out of range")
        same = (ctypes.c_int32 * 4)(*auto)                 # the app's own choice given explicitly: same picture
        L.cps_layout(s, 0, 0.2, same, ctypes.byref(m), ctypes.byref(ig))
        if (m.x, m.y, m.w, m.h) != base:
            failures.append("giving the app's own margin choice changed the picture")
        for side, name in enumerate(["left", "right", "top", "bottom"]):
            flip = (ctypes.c_int32 * 4)(-1, -1, -1, -1)
            flip[side] = 0 if auto[side] else 1
            L.cps_layout(s, 0, 0.2, flip, ctypes.byref(m), ctypes.byref(ig))
            r = (m.x, m.y, m.w, m.h)
            # the opposite side's edge stays where it was; this side's edge moves (out for a margin, in for none)
            moved = {0: r[0] != base[0], 1: r[0] + r[2] != base[0] + base[2],
                     2: r[1] != base[1], 3: r[1] + r[3] != base[1] + base[3]}
            kept = {0: 1, 1: 0, 2: 3, 3: 2}[side]
            if not moved[side] or moved[kept]:
                failures.append(f"'Add margin on {name}' didn't move only the {name} edge")
        wide, narrow = Rect(), Rect()
        L.cps_layout(s, 0, 0.40, None, ctypes.byref(wide), ctypes.byref(ig))
        L.cps_layout(s, 0, 0.02, None, ctypes.byref(narrow), ctypes.byref(ig))
        print(f"  margin 0.02 -> {narrow.w} x {narrow.h}, 0.40 -> {wide.w} x {wide.h}")
        if not (wide.w > narrow.w or wide.h > narrow.h):
            failures.append("a bigger margin didn't make the picture bigger")
        pw, ph = ctypes.c_int32(), ctypes.c_int32()
        L.cps_page_size(s, ctypes.byref(pw), ctypes.byref(ph))
        L.cps_layout(s, 1, 0.2, None, ctypes.byref(m), ctypes.byref(ig))
        print(f"  keep page: {m.w} x {m.h} (page {pw.value} x {ph.value}, less any edge trimmed)")
        L.cps_close(s)

        # a photo too small to use is refused, not crashed on
        tiny = np.zeros((8, 8, 4), np.uint8).tobytes()
        if L.cps_open(tiny, 8, 8, 32, None):
            failures.append("a tiny photo was accepted")

    if failures:
        print("FAILED: " + "; ".join(failures))
        sys.exit(1)
    print("All checks passed.")


if __name__ == "__main__":
    main()
