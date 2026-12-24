"""Turns `click` and `double` into presses that last, as a person's do: slow.py SCRIPT FOLDER. The
app then draws between a press and its release, which GPUI needs to clear a pressed look. It also
puts each `shot NAME` into FOLDER as NAME.png."""
import sys

folder = sys.argv[2]
for line in open(sys.argv[1], encoding="utf-8"):
    words = line.split()
    if words and words[0] in ("click", "double"):
        at, keys = " ".join(words[1:3]), " ".join(words[3:])
        print(f"move {at}\nwait 60")
        for _ in range(2 if words[0] == "double" else 1):
            print(f"down {at} {keys}\nwait 60\nup {at} {keys}\nwait 60")
        print("wait 550")
    elif words and words[0] == "shot":
        print(f"shot {folder}/{words[1]}.png")
    else:
        print(line.rstrip())
