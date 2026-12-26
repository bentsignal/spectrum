"""Puts pictures on one sheet, half size, three across: sheet.py OUT.png PICTURE..."""
import os, sys
from PIL import Image, ImageDraw

out, files = sys.argv[1], sys.argv[2:]
pictures = [Image.open(f).convert("RGB") for f in files]
pictures = [p.resize((640, p.height * 640 // p.width), Image.LANCZOS) for p in pictures]
tall = max(p.height for p in pictures) + 14
sheet = Image.new("RGB", (1920, tall * ((len(files) + 2) // 3)), (90, 0, 90))
draw = ImageDraw.Draw(sheet)
for n, (name, picture) in enumerate(zip(files, pictures)):
    x, y = n % 3 * 640, n // 3 * tall
    sheet.paste(picture, (x, y + 14))
    draw.text((x + 4, y + 1), os.path.basename(name), fill="white")
sheet.save(out)
