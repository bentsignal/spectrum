"""Puts the full-bleed art on a Windows app icon's rounded square.

    Blender -b --factory-startup -P windows-plate.py -- <art.png> <out.png>

Windows shows icons unmasked, so the square keeps a 6% margin and rounded
corners, as Windows 11 app icons do. The output is 1024 pixels.
"""

import sys

import bpy
import numpy as np

source, destination = sys.argv[sys.argv.index("--") + 1 :][:2]
OUT = 1024
MARGIN = 0.06
RADIUS = 0.2  # of the square's side
SUPERSAMPLE = 4

image = bpy.data.images.load(source)
w, h = image.size
art = np.array(image.pixels[:], dtype=np.float32).reshape(h, w, 4)
# Box-downsample the art to the square's size.
side = int(round(OUT * (1 - 2 * MARGIN)))
factor = w // side if w % side == 0 else None
if factor:
    art = art.reshape(side, factor, side, factor, 4).mean(axis=(1, 3))
else:
    scaled = bpy.data.images.load(source)
    scaled.scale(side, side)
    art = np.array(scaled.pixels[:], dtype=np.float32).reshape(side, side, 4)

# Coverage of the rounded square, antialiased by supersampling.
n = side * SUPERSAMPLE
coords = (np.arange(n) + 0.5) / n * side
x = coords[None, :]
y = coords[:, None]
r = RADIUS * side
dx = np.maximum(np.maximum(r - x, x - (side - r)), 0)
dy = np.maximum(np.maximum(r - y, y - (side - r)), 0)
inside = (dx * dx + dy * dy) <= r * r
coverage = inside.reshape(side, SUPERSAMPLE, side, SUPERSAMPLE).mean(axis=(1, 3))

out = np.zeros((OUT, OUT, 4), dtype=np.float32)
offset = (OUT - side) // 2
region = out[offset : offset + side, offset : offset + side]
region[..., :3] = art[..., :3]
region[..., 3] = coverage

result = bpy.data.images.new("plate", OUT, OUT, alpha=True)
result.pixels[:] = out.ravel()
result.filepath_raw = destination
result.file_format = "PNG"
result.save()
