"""Puts the screenshots from build/shots side by side, for a quick look:  python tools/test/sheet.py [per row]"""
import glob, os, sys
from PIL import Image, ImageDraw
per = int(sys.argv[1]) if len(sys.argv) > 1 else 6
files = sorted(glob.glob('build/shots/[0-9]*.png'))
for k in range(0, len(files), per):
    part = files[k:k + per]
    sheet = Image.new('RGB', (len(part) * 374, 800), '#888')
    for i, f in enumerate(part):
        im = Image.open(f).convert('RGB'); im.thumbnail((364, 790), Image.LANCZOS)
        sheet.paste(im, (i * 374, 5)); ImageDraw.Draw(sheet).text((i * 374 + 4, 6), os.path.basename(f), fill='#c00')
    sheet.save(f'build/shots/sheet{k // per}.png')
print(len(files))
