import ctypes as C, numpy as np, cv2, os, sys, io, time, glob
from PIL import Image, ImageOps, ImageCms
# build first:  gcc -O2 -shared -fPIC -o libcp.so ../Core/cleanpage_core.c -lm
L = C.CDLL(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'libcp.so'))
class Tone(C.Structure): _fields_=[('knee0',C.c_float),('knee1',C.c_float),('contrast',C.c_float),('saturation',C.c_float)]
class An(C.Structure): _fields_=[(n,C.c_float) for n in ('trimL','trimR','trimT','trimB','boxX0','boxY0','boxX1','boxY1')]+[(n,C.c_int32) for n in ('bleedL','bleedR','bleedT','bleedB','hasArt')]+[(n,C.c_float) for n in ('patchX','patchY','patchW','patchH','coverL','coverR','coverT','coverB')]+[('surface',C.c_int32)]+[(n,C.c_float) for n in ('surfaceR','surfaceG','surfaceB')]
class Rect(C.Structure): _fields_=[(n,C.c_int32) for n in 'xywh']
L.cp_default_tone.restype = Tone
L.cp_analyze.restype = C.c_void_p
u8p = C.POINTER(C.c_uint8)
def ptr(a): return a.ctypes.data_as(u8p)
def load(path):
    im = Image.open(path); im = ImageOps.exif_transpose(im); icc = im.info.get('icc_profile'); im = im.convert('RGB')
    if icc:
        try: im = ImageCms.profileToProfile(im, ImageCms.ImageCmsProfile(io.BytesIO(icc)), ImageCms.createProfile('sRGB'), outputMode='RGB')
        except Exception: pass
    return np.ascontiguousarray(np.dstack([np.asarray(im), np.full(im.size[::-1], 255, np.uint8)]))
def run(path, keep=False, margin=0.20, tone=None, quad=None):
    a = load(path); H, W = a.shape[:2]; t0 = time.time()
    q = (C.c_float * 8)()
    found = (L.cp_detect_page(ptr(a), W, H, W * 4, q) == 1) if quad is None else 1
    qq = np.array(list(q), np.float32).reshape(4, 2) if quad is None else np.array(quad, np.float32)
    t1 = time.time()
    if found:
        wt = np.linalg.norm(qq[1]-qq[0]); wb = np.linalg.norm(qq[2]-qq[3]); hl = np.linalg.norm(qq[3]-qq[0]); hr = np.linalg.norm(qq[2]-qq[1])
        pw, ph = int(round(max(wt, wb))), int(round(max(hl, hr)))
        M = cv2.getPerspectiveTransform(qq, np.array([[0,0],[pw,0],[pw,ph],[0,ph]], np.float32))
        page = cv2.warpPerspective(a, M, (pw, ph), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
        i = int(round((0.003 if quad is None else 0.0) * max(pw, ph))); page = np.ascontiguousarray(page[i:ph-i, i:pw-i] if i > 0 else page)   # same insets as Engine.straighten
    else: page = a
    ph, pw = page.shape[:2]; an = An(); t2 = time.time()
    f = L.cp_analyze(ptr(page), pw, ph, pw * 4, C.byref(an)); t3 = time.time()
    tn = tone or L.cp_default_tone(); m = Rect(); ig = Rect()
    L.cp_layout(C.byref(an), pw, ph, int(keep), C.c_float(margin), C.byref(m), C.byref(ig))
    out = np.zeros((m.h, m.w, 4), np.uint8)
    L.cp_render(C.c_void_p(f), C.byref(an), ptr(page), pw, ph, pw * 4, m.x, m.y, ptr(out), m.w, m.h, m.w * 4, C.byref(tn)); t4 = time.time()
    igf = np.zeros((ig.h, ig.w, 4), np.uint8)
    L.cp_render(C.c_void_p(f), C.byref(an), ptr(page), pw, ph, pw * 4, ig.x, ig.y, ptr(igf), ig.w, ig.h, ig.w * 4, C.byref(tn))
    igs = np.zeros((1440, 1080, 4), np.uint8); L.cp_resize(ptr(igf), ig.w, ig.h, ig.w * 4, ptr(igs), 1080, 1440, 1080 * 4)
    L.cp_field_free(C.c_void_p(f))
    info = dict(found=found, bleed=''.join(k for k, v in zip('LRTB', (an.bleedL, an.bleedR, an.bleedT, an.bleedB)) if v) or '-', trim=[round(v, 3) for v in (an.trimL, an.trimR, an.trimT, an.trimB)],
                cover=[round(100 * v, 1) for v in (an.coverL, an.coverR, an.coverT, an.coverB)], t=dict(detect=round(t1-t0, 2), analyze=round(t3-t2, 2), render=round(t4-t3, 2)), main=(m.x, m.y, m.w, m.h), page=(pw, ph), surface=an.surface)
    return out, igs, page, info
if __name__ == '__main__':
    # usage: python3 test_core.py <Samples folder> [name filter ...]
    # Runs every "[ORIGINAL] *.jpeg" under the Samples folder through the C core and writes out/<name>.jpg,
    # out/<name> keep.jpg (Keep page mode) and out/<name> IG.jpg (3:4). Then: python3 make_grid.py grid.jpg ""
    root = sys.argv[1]; os.makedirs('out', exist_ok=True)
    only = sys.argv[2:]
    for p in sorted(glob.glob(root + '/*/[[]ORIGINAL[]]*.jpeg')):
        name = os.path.splitext(os.path.basename(p))[0][11:]
        if only and not any(o.lower() in name.lower() for o in only): continue
        out, ig, page, info = run(p)
        Image.fromarray(out[..., :3]).save('out/%s.jpg' % name, quality=90); Image.fromarray(ig[..., :3]).save('out/%s IG.jpg' % name, quality=90)
        keep, _, _, _ = run(p, keep=True); Image.fromarray(keep[..., :3]).save('out/%s keep.jpg' % name, quality=90)
        print('%-34s' % name[:34], info, flush=True)
