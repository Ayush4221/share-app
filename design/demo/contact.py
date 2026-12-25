"""Puts the stills in build/film on one sheet:  python design/demo/contact.py [columns] [width]"""
import glob, sys
from PIL import Image, ImageDraw
cols, w = int((sys.argv + [3])[1]) if len(sys.argv) > 1 else 3, int(sys.argv[2]) if len(sys.argv) > 2 else 860
f = sorted(glob.glob('build/film/t*.jpg')); h = w * 9 // 16
o = Image.new('RGB', (cols * w, -(-len(f) // cols) * h))
for i, p in enumerate(f):
    m = Image.open(p).resize((w, h), Image.LANCZOS); ImageDraw.Draw(m).text((8, 6), p[-9:-4], fill='#c00'); o.paste(m, (i % cols * w, i // cols * h))
o.save('build/film/sheet.png')
