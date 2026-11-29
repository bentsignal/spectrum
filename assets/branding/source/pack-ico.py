"""Packs PNG images into a Windows .ico, each entry stored as PNG.

    python3 pack-ico.py <out.ico> <image.png>...
"""

import struct
import sys


def png_size(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise SystemExit("not a PNG")
    return struct.unpack(">II", data[16:24])


def main():
    destination, *sources = sys.argv[1:]
    images = [open(path, "rb").read() for path in sources]
    header = struct.pack("<HHH", 0, 1, len(images))
    offset = len(header) + 16 * len(images)
    entries, payload = b"", b""
    for data in images:
        width, height = png_size(data)
        # 256 is written as 0.
        entries += struct.pack(
            "<BBBBHHII", width % 256, height % 256, 0, 0, 1, 32, len(data), offset
        )
        payload += data
        offset += len(data)
    with open(destination, "wb") as out:
        out.write(header + entries + payload)


main()
