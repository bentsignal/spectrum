"""Runs a script with a Mac's own mouse and keyboard events: real.py EXE LIBRARY SCRIPT FOLDER.

What `../real.py` is on Windows. The events are posted where a mouse's and a keyboard's come in, so
the app hears of them through the system as it would from a person: only for a computer nobody is
using, such as a build machine. The scripts are the same: `ctrl` with a key or the pointer is the
Command key here, and places count from the window's top left corner.

Needs pyobjc-framework-Quartz, pyobjc-framework-ApplicationServices, Pillow, and the right to post
events and to photograph the screen."""
import os, subprocess, sys, time
import Quartz as q
import ApplicationServices as ax

CODES = {c: n for n, c in {
    0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e",
    15: "r", 16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
    28: "8", 29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 36: "enter", 37: "l", 38: "j", 39: "'",
    40: "k", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".", 48: "tab", 49: "space", 50: "`",
    51: "backspace", 53: "escape", 117: "delete", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
    123: "left", 124: "right", 125: "down", 126: "up", 122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6"}.items()}
SHIFTED = dict(zip('~!@#$%^&*()_+{}|:"<>?', "`1234567890-=[]\\;',./"))
HELD = {"ctrl": (55, q.kCGEventFlagMaskCommand), "shift": (56, q.kCGEventFlagMaskShift), "alt": (58, q.kCGEventFlagMaskAlternate)}
BUTTONS = {"left": (q.kCGEventLeftMouseDown, q.kCGEventLeftMouseUp, q.kCGEventLeftMouseDragged, q.kCGMouseButtonLeft),
           "right": (q.kCGEventRightMouseDown, q.kCGEventRightMouseUp, q.kCGEventRightMouseDragged, q.kCGMouseButtonRight),
           "middle": (q.kCGEventOtherMouseDown, q.kCGEventOtherMouseUp, q.kCGEventOtherMouseDragged, q.kCGMouseButtonCenter)}


class App:
    def __init__(self, exe, library, setup, folder):
        self.folder, self.held, self.last, self.clicks = folder, [], (0, 0, 0), 1
        script = os.path.join(folder, "driver.txt")
        with open(script, "w") as f: f.write(setup + "\nwait 3600000\n")
        self.log = open(os.path.join(folder, "app.txt"), "w")
        # The Rust app knows its library by the variable alone, and Blood's hides its window without `--shown`.
        self.child = subprocess.Popen([exe, "--library", library, "--shown", "--script", script], stdout=self.log,
                                      stderr=subprocess.STDOUT, env=dict(os.environ, SPECTRUM_LIBRARY=library))
        self.source = q.CGEventSourceCreate(q.kCGEventSourceStateHIDSystemState)
        self.find()

    def windows(self):
        listed = q.CGWindowListCopyWindowInfo(q.kCGWindowListOptionOnScreenOnly, q.kCGNullWindowID) or []
        return [w for w in listed if w["kCGWindowOwnerPID"] == self.child.pid]

    def find(self):
        for _ in range(400):
            big = [w for w in self.windows() if w["kCGWindowLayer"] == 0 and w["kCGWindowBounds"]["Width"] > 300]
            if big:
                self.id, self.box = big[-1]["kCGWindowNumber"], big[-1]["kCGWindowBounds"]
                return
            if self.child.poll() is not None: sys.exit("the app ended")
            time.sleep(0.05)
        sys.exit("no window")

    def alive(self): return self.child.poll() is None

    def flags(self, more=()): return sum(HELD[m][1] for m in {*self.held, *more})

    def post(self, event, more=()):
        q.CGEventSetFlags(event, self.flags(more))
        q.CGEventPost(q.kCGHIDEventTap, event)
        time.sleep(0.004)

    def hold(self, names):
        names = [n for n in names if n in HELD]
        for n in [n for n in self.held if n not in names]:
            self.held.remove(n); self.post(q.CGEventCreateKeyboardEvent(self.source, HELD[n][0], False))
        for n in [n for n in names if n not in self.held]:
            self.held.append(n); self.post(q.CGEventCreateKeyboardEvent(self.source, HELD[n][0], True))

    def stroke(self, code, letter=None):
        for down in (True, False):
            e = q.CGEventCreateKeyboardEvent(self.source, code, down)
            if letter: q.CGEventKeyboardSetUnicodeString(e, len(letter.encode("utf-16-le")) // 2, letter)
            self.post(e)
            time.sleep(0.01)

    def key(self, name):
        mods = []
        while "-" in name[1:] and name.split("-")[0] in HELD: mods.append(name.split("-")[0]); name = name[len(mods[-1]) + 1:]
        if name in SHIFTED: name = SHIFTED[name]; mods.append("shift")
        elif len(name) == 1 and name.isupper(): name = name.lower(); mods.append("shift")
        before = list(self.held)
        self.hold(before + [m for m in mods if m not in before])
        self.stroke(CODES[name])
        self.hold(before)

    def text(self, words):
        for c in words:
            if c == " ": self.key("space")
            elif c in CODES or c in SHIFTED or c.lower() in CODES: self.key(c)
            else: self.stroke(0, c)
            time.sleep(0.03)

    def at(self, x, y): return (self.box["X"] + x, self.box["Y"] + y)

    def mouse(self, what, x, y, words):
        mods = [m for m in HELD if m in words]
        down, up, drag, button = BUTTONS[next((b for b in ("right", "middle") if b in words), "left")]
        before = list(self.held)
        if mods: self.hold(before + mods)
        kind = {"move": q.kCGEventMouseMoved, "drag": drag, "down": down, "up": up}[what]
        if what == "down":
            now = time.monotonic()
            near = abs(x - self.last[1]) <= 2 and abs(y - self.last[2]) <= 2
            self.clicks = self.clicks + 1 if now - self.last[0] < 0.4 and near else 1
            self.last = (now, x, y)
        e = q.CGEventCreateMouseEvent(self.source, kind, self.at(x, y), button)
        if what in ("down", "up"): q.CGEventSetIntegerValueField(e, q.kCGMouseEventClickState, self.clicks)
        self.post(e)
        if mods: self.hold(before)

    def wheel(self, x, y, across, down, words):
        mods = [m for m in HELD if m in words]
        self.mouse("move", x, y, [])
        before = list(self.held)
        if mods: self.hold(before + mods)
        # A notch is as far here as on Windows: three lines.
        e = q.CGEventCreateScrollWheelEvent(self.source, q.kCGScrollEventUnitLine, 2, round(down * 3), round(across * 3))
        self.post(e)
        if mods: self.hold(before)

    def set(self, what, value):
        app = ax.AXUIElementCreateApplication(self.child.pid)
        wrong, all_ = ax.AXUIElementCopyAttributeValue(app, "AXWindows", None)
        if wrong or not all_: self.say(f"no window for {what}: {wrong}"); return
        wrong = ax.AXUIElementSetAttributeValue(all_[0], what, value)
        if wrong: self.say(f"{what} was refused: {wrong}")

    def size(self, width, height):
        self.set("AXSize", ax.AXValueCreate(ax.kAXValueCGSizeType, (width, height)))
        time.sleep(0.5); self.find()

    def state(self, name):
        """Minimized, full screen, and neither. A person zooms with a double click at the top."""
        if name == "minimize": self.set("AXMinimized", True)
        elif name == "maximize": self.set("AXFullScreen", True)
        else: self.set("AXMinimized", False); self.set("AXFullScreen", False)
        time.sleep(2)
        if name != "minimize": self.find()

    def shot(self, name):
        time.sleep(0.25)
        self.say("shot " + name)
        path = os.path.join(self.folder, name + ".png")
        # The window alone, without its shadow.
        subprocess.run(["screencapture", "-x", "-o", f"-l{self.id}", path], check=False)

    def say(self, words):
        with open(os.path.join(self.folder, "said.txt"), "a", encoding="utf-8") as f: f.write(words + "\n")

    def dialog(self, path):
        """Answers the panel the app has open: its folder and name are typed, as a person can."""
        for _ in range(60):
            panels = [w for w in self.windows() if w["kCGWindowNumber"] != self.id and w["kCGWindowBounds"]["Width"] > 300]
            if panels: break
            time.sleep(0.1)
        else: self.say("no dialog"); return
        time.sleep(1)
        self.say("dialog")
        if not path: self.key("escape"); time.sleep(0.8); return
        self.key("ctrl-shift-g"); time.sleep(1); self.text(path); time.sleep(0.5); self.key("enter"); time.sleep(1); self.key("enter"); time.sleep(0.8)

    def clipboard(self): self.say("clipboard " + repr(subprocess.run(["pbpaste"], capture_output=True, text=True).stdout))

    def close(self):
        self.hold([])
        self.child.terminate()
        try: self.child.wait(10)
        except subprocess.TimeoutExpired: self.child.kill()


COST = {"shot": 0.9, "click": 0.9, "double": 1.1, "key": 0.2, "text": 0.6, "wheel": 0.1}


def cost(line):
    a = line.split()
    return float(a[1]) / 1000 if a[0] == "wait" else COST.get(a[0], 0.05)


def main():
    exe, library, path, folder = sys.argv[1:5]
    os.makedirs(folder, exist_ok=True)
    lines = [l.strip() for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")]
    first = next((i for i, l in enumerate(lines) if l.split()[0] not in ("size", "project", "open", "wait")), len(lines))
    # An `open` later on is the app's own too, at a time by which everything before it is surely done.
    setup, opens, at = lines[:first], [], 0.0
    for line in lines[first:]:
        if line.startswith("open "):
            when = at * 1.25 + 6 if not opens else opens[-1] + (at - gone) * 1.25 + 6
            setup += [f"wait {int((when - (opens[-1] + 1.5 if opens else 0)) * 1000)}", line]
            opens.append(when); gone = at
        at += cost(line)
    app = App(os.path.abspath(exe), os.path.abspath(library), "\n".join(setup), folder)
    waits = sum(cost(l) if l.startswith("wait") else 1.5 for l in lines[:first] if not l.startswith("size"))
    begun = time.monotonic() + waits
    time.sleep(waits + 3)
    app.find()
    app.say(f"window {dict(app.box)}")
    for line in lines[first:]:
        a = line.split()
        n = lambda i: float(a[i])
        match a[0]:
            case "wait": time.sleep(n(1) / 1000)
            case "shot": app.shot(a[1])
            case "key": app.key(a[1]); time.sleep(0.06)
            case "text": app.text(line[5:]); time.sleep(0.06)
            case "hold": app.hold(a[1:])
            case "wheel": app.wheel(n(1), n(2), n(3), n(4), a[5:])
            case "click" | "double":
                app.mouse("move", n(1), n(2), []); time.sleep(0.06)
                for _ in range(2 if a[0] == "double" else 1):
                    app.mouse("down", n(1), n(2), a[3:]); time.sleep(0.06); app.mouse("up", n(1), n(2), a[3:]); time.sleep(0.06)
                time.sleep(0.55)
            case "move" | "drag" | "down" | "up": app.mouse(a[0], n(1), n(2), a[3:])
            case "dialog":
                to = os.path.join(os.path.dirname(os.path.abspath(folder)), "files", line[7:].strip()) if len(a) > 1 else ""
                if to:
                    os.makedirs(os.path.dirname(to), exist_ok=True)
                    if os.path.isfile(to): os.remove(to)
                app.dialog(to)
            case "clipboard": app.clipboard()
            case "size": app.size(n(1), n(2))
            case "maximize" | "minimize" | "restore": app.state(a[0])
            case "open": time.sleep(max(begun + opens.pop(0) - time.monotonic(), 0) + 3.5)
            case _: print("not a command here:", line)
        # A frame for each, as from a hand.
        time.sleep(0.016)
        if not app.alive(): sys.exit(f"the app is gone after: {line}")
    app.close()


if __name__ == "__main__": main()
