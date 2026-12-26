"""Compares two folders of pictures: diff.py BEFORE AFTER OUT. For each picture of the same name it says
how many pixels differ by more than 8 of 255 and in which box, and writes both side by side with a
map of the differences to OUT."""
import sys, os
from PIL import Image
import numpy as np

before, after, out = sys.argv[1:4]
only = set(sys.argv[4:])
os.makedirs(out, exist_ok=True)
for name in sorted(os.listdir(before)):
    if not name.endswith(".png") or (only and name[:-4] not in only): continue
    path = os.path.join(after, name)
    if not os.path.exists(path): print(f"{name:32} missing"); continue
    a = np.asarray(Image.open(os.path.join(before, name)).convert("RGB")).astype(int)
    b = np.asarray(Image.open(path).convert("RGB")).astype(int)
    if a.shape != b.shape: print(f"{name:32} size {a.shape[1::-1]} against {b.shape[1::-1]}"); continue
    d = np.abs(a - b).max(axis=2)
    bad = d > 8
    ys, xs = np.nonzero(bad)
    box = f"in {xs.min()},{ys.min()} to {xs.max()},{ys.max()}" if len(xs) else ""
    print(f"{name:32} {bad.sum():8} px differ, {(d > 0).sum():8} at all, most {d.max():3} {box}")
    show = np.zeros_like(a); show[..., 0] = np.minimum(d * 4, 255); show[..., 1] = show[..., 2] = a.mean(axis=2) / 4
    Image.fromarray(np.concatenate([a, b, show], axis=1).astype("uint8")).save(os.path.join(out, name))
