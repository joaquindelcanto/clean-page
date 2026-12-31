# Made-up test pages for light coloured surfaces (Dec 31, 2026): one simple drawing ("Sam Rivera", circles, pencil
# hatching, a red and a blue marker) on white paper, kraft paper and coloured card, under white light, a warm lamp, a
# very warm lamp and blue shade, with and without the camera's white balance partly correcting the colour.
# Each page goes through the C core and the script prints whether its surface was kept (1) or made white (0).
#   gcc -O2 -shared -fPIC -o libcp.so ../Core/cleanpage_core.c -lm
#   python3 test_surfaces.py [out folder]        (pictures of each page and its result go there if given)
# Expected: every white page 0; kraft, orange, pink, green and yellow mostly 1; grey card always 0 (it looks like
# white paper in dim light); blue card only now and then (under a warm lamp it looks like white paper).
import os, sys, numpy as np, cv2
from PIL import Image, ImageDraw, ImageFont
import test_core as T

W, H = 1500, 1150
rng = np.random.default_rng(7)
PAPERS = {'white': (0.86, 0.86, 0.84), 'kraft': (0.55, 0.37, 0.23), 'orange': (0.95, 0.52, 0.19), 'pink': (0.95, 0.58, 0.64),
          'green': (0.52, 0.79, 0.52), 'yellow': (0.95, 0.87, 0.40), 'blue': (0.46, 0.64, 0.87), 'grey': (0.50, 0.50, 0.50)}
LIGHTS = {'white light': (1, 1, 1), 'warm lamp': (1.5, 1, 0.58), 'very warm lamp': (1.85, 1, 0.37), 'shade': (0.82, 1, 1.35)}

def drawing():
    """marker dyes multiply the paper's colour (m); black ink and pencil cover it (o, with coverage oa)"""
    m = np.ones((H, W, 3), np.float32); o = np.zeros((H, W, 3), np.float32); oa = np.zeros((H, W, 1), np.float32)
    def stroke(fn, refl, opaque=False):
        im = Image.new('L', (W, H), 0); fn(ImageDraw.Draw(im))
        a = cv2.GaussianBlur(np.asarray(im, np.float32) / 255, (0, 0), 1.2)[..., None]
        if opaque: o[:] = o * (1 - a) + np.array(refl, np.float32) * a; oa[:] = oa * (1 - a) + 0.97 * a
        else: m[:] = m * (1 - a) + m * np.array(refl, np.float32) * a
    try: font = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', 90)
    except Exception: font = ImageFont.load_default()
    stroke(lambda d: [d.ellipse((400, 250, 900, 750), outline=255, width=9), d.line((300, 850, 1200, 820), fill=255, width=9),
                      d.rectangle((1000, 300, 1250, 600), outline=255, width=9)], (0.05, 0.05, 0.05), True)
    stroke(lambda d: d.text((420, 900), 'Sam Rivera', font=font, fill=255), (0.06, 0.06, 0.07), True)
    stroke(lambda d: [d.line((450 + 12 * i, 420, 520 + 12 * i, 600), fill=255, width=3) for i in range(25)], (0.35, 0.35, 0.36), True)
    stroke(lambda d: d.ellipse((560, 420, 740, 580), fill=255), (0.75, 0.12, 0.12))
    stroke(lambda d: d.line((1020, 650, 1230, 700), fill=255, width=14), (0.10, 0.15, 0.55))
    return m, o, oa

def photograph(paper, light, balance=0.0, flare=0.02):
    m, o, oa = drawing()
    grain = 1 + 0.03 * cv2.GaussianBlur(rng.standard_normal((H, W)).astype(np.float32), (0, 0), 1.5)[..., None]
    refl = np.array(PAPERS[paper], np.float32) * grain * m * (1 - oa) + o * oa
    yy, xx = np.mgrid[0:H, 0:W]; falloff = (1 - 0.35 * ((xx / W - 0.2) ** 2 + (yy / H - 0.1) ** 2))[..., None]
    L = np.array(LIGHTS[light], np.float32); img = refl * (L / L.max()) * falloff
    img = img + flare * img.mean((0, 1))
    if balance: img = img * (img.mean((0, 1)).mean() / img.mean((0, 1))) ** balance        # the camera's white balance, partly
    img = img * (0.80 / np.percentile(img.max(2), 99)) + 0.006 * rng.standard_normal(img.shape)
    s = np.where(img <= 0.0031308, 12.92 * img, 1.055 * np.clip(img, 0, None) ** (1 / 2.4) - 0.055)
    return (np.clip(s, 0, 1) * 255 + 0.5).astype(np.uint8)

if __name__ == '__main__':
    out = sys.argv[1] if len(sys.argv) > 1 else None
    tmp = os.path.join(out or '.', '_page.jpg')
    if out: os.makedirs(out, exist_ok=True)
    for paper in PAPERS:
        row = []
        for light in LIGHTS:
            for balance in (0.0, 0.6):
                Image.fromarray(photograph(paper, light, balance)).save(tmp, quality=92)
                res, _, _, info = T.run(tmp, quad=[[0, 0], [W, 0], [W, H], [0, H]])
                row.append('%s%s=%d' % (light, ' (balanced)' if balance else '', info['surface']))
                if out:
                    name = '%s - %s%s' % (paper, light, ' balanced' if balance else '')
                    os.replace(tmp, os.path.join(out, name + ' photo.jpg'))
                    Image.fromarray(res[..., :3]).save(os.path.join(out, name + ' result.jpg'), quality=88)
        print('%-7s %s' % (paper, '  '.join(row)), flush=True)
    if os.path.exists(tmp): os.remove(tmp)
