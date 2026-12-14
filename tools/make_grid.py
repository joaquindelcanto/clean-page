import sys, glob, os
from PIL import Image, ImageDraw
suf = sys.argv[2]; names = sorted(set(os.path.basename(p)[:-4] for p in glob.glob('out/*.jpg') if not p.endswith(' IG.jpg') and not p.endswith(' keep.jpg')))
cells = []
for n in names:
    im = Image.open('out/%s%s.jpg' % (n, suf)); im.thumbnail((380, 470)); c = Image.new('RGB', (400, 500), (70, 70, 70)); c.paste(im, (10, 8))
    ImageDraw.Draw(c).text((10, 484), n[:50], fill=(255, 255, 255)); cells.append(c)
sheet = Image.new('RGB', (400 * 5, 500 * ((len(cells) + 4) // 5)), (40, 40, 40))
for i, c in enumerate(cells): sheet.paste(c, ((i % 5) * 400, (i // 5) * 500))
sheet.save(sys.argv[1], quality=85)
