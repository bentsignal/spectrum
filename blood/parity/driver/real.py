"""Runs a script with real window messages: real.py EXE LIBRARY SCRIPT FOLDER.

The app is started as a person starts it and hears what Windows sends for a mouse and a keyboard,
through its own message loop, instead of its script driver's shortcuts. Its window is shown off the
screen, is active for its own thread only, and is copied with PrintWindow; nothing goes to any other
window. `project`, `open`, and `size` are left to the app's own driver; every other command is sent
from here. Works for both apps, so `diff.py` can compare the pictures."""
import ctypes, os, subprocess, sys, tempfile, time
from ctypes import wintypes as w
from PIL import Image

u, k, g = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("kernel32"), ctypes.WinDLL("gdi32")
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
for f, a, r in [
    (u.PostMessageW, [w.HWND, w.UINT, w.WPARAM, w.LPARAM], w.BOOL),
    (u.SendMessageTimeoutW, [w.HWND, w.UINT, w.WPARAM, w.LPARAM, w.UINT, w.UINT, ctypes.c_void_p], ctypes.c_ssize_t),
    (u.GetWindowThreadProcessId, [w.HWND, ctypes.POINTER(w.DWORD)], w.DWORD),
    (u.SetWindowPos, [w.HWND, w.HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, w.UINT], w.BOOL),
    (u.PrintWindow, [w.HWND, w.HDC, w.UINT], w.BOOL), (u.GetDC, [w.HWND], w.HDC), (u.ReleaseDC, [w.HWND, w.HDC], ctypes.c_int),
    (u.SetActiveWindow, [w.HWND], w.HWND), (u.SetFocus, [w.HWND], w.HWND), (u.ShowWindow, [w.HWND, ctypes.c_int], w.BOOL),
    (u.IsWindow, [w.HWND], w.BOOL), (u.VkKeyScanW, [w.WCHAR], ctypes.c_short),
    (g.CreateCompatibleDC, [w.HDC], w.HDC), (g.CreateCompatibleBitmap, [w.HDC, ctypes.c_int, ctypes.c_int], w.HBITMAP),
    (g.SelectObject, [w.HDC, w.HGDIOBJ], w.HGDIOBJ), (g.DeleteObject, [w.HGDIOBJ], w.BOOL), (g.DeleteDC, [w.HDC], w.BOOL),
    (g.GetDIBits, [w.HDC, w.HBITMAP, w.UINT, w.UINT, ctypes.c_void_p, ctypes.c_void_p, w.UINT], ctypes.c_int),
]:
    f.argtypes, f.restype = a, r

KEYS = {"enter": 13, "escape": 27, "tab": 9, "space": 32, "backspace": 8, "delete": 46, "left": 37, "up": 38, "right": 39,
        "down": 40, "home": 36, "end": 35, "pageup": 33, "pagedown": 34, "shift": 16, "ctrl": 17, "alt": 18,
        **{f"f{n}": 111 + n for n in range(1, 13)}}
EXTENDED = {33, 34, 35, 36, 37, 38, 39, 40, 46}
HELD = {"shift": (16, 0xA0, 4), "ctrl": (17, 0xA2, 8), "alt": (18, 0xA4, 0)}
BUTTONS = {"left": (0x201, 1), "right": (0x204, 2), "middle": (0x207, 16)}


class App:
    def __init__(self, exe, library, setup, folder):
        self.log = open(os.path.join(folder, "app.txt"), "w")
        script = os.path.join(folder, "driver.txt")
        with open(script, "w") as f: f.write(setup + "\nwait 3600000\n")
        # The Rust app knows its library by the variable alone.
        self.child = subprocess.Popen([exe, "--library", library, "--script", script], stdout=self.log, stderr=subprocess.STDOUT,
                                      env=dict(os.environ, SPECTRUM_LIBRARY=library))
        self.h = self.find()
        self.thread = u.GetWindowThreadProcessId(self.h, None)
        self.last, self.held = (None, 0, 0), []

    def find(self):
        found = []
        kind = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
        def one(h, _):
            pid = w.DWORD(); u.GetWindowThreadProcessId(h, ctypes.byref(pid))
            box = w.RECT(); u.GetClientRect(w.HWND(h), ctypes.byref(box))
            if pid.value == self.child.pid and box.right > 300 and box.bottom > 200: found.append(h)
            return True
        for _ in range(200):
            u.EnumWindows(kind(one), 0)
            if found: return found[0]
            if self.child.poll() is not None: sys.exit("the app ended")
            time.sleep(0.05)
        sys.exit("no window")

    def show(self):
        # Beside every monitor: drawn by Windows, seen by nobody.
        far = u.GetSystemMetrics(76) + u.GetSystemMetrics(78) + 200
        u.SetWindowPos(self.h, None, far, 0, 0, 0, 0x0001 | 0x0004 | 0x0010 | 0x0040)
        u.AttachThreadInput(k.GetCurrentThreadId(), self.thread, True)
        u.SetActiveWindow(self.h); u.SetFocus(self.h)

    def size(self, width, height):
        """The size of what is inside the window, as `size` gives it."""
        out, box, s = w.RECT(), w.RECT(), self.scale()
        u.GetWindowRect(self.h, ctypes.byref(out)); u.GetClientRect(self.h, ctypes.byref(box))
        extra = out.right - out.left - box.right, out.bottom - out.top - box.bottom
        u.SetWindowPos(self.h, None, 0, 0, int(width * s) + extra[0], int(height * s) + extra[1], 0x0002 | 0x0004 | 0x0010)
        self.settle()

    def settle(self):
        u.SendMessageTimeoutW(self.h, 0, 0, 0, 2, 5000, None)

    def scale(self): return (u.GetDpiForWindow(self.h) or 96) / 96

    def place(self, x, y):
        s = self.scale()
        return (int(y * s) & 0xffff) << 16 | (int(x * s) & 0xffff)

    def hold(self, names):
        """Which modifier keys are down, as the app's thread has them."""
        for n in [n for n in self.held if n not in names]: self.held.remove(n); self.state(); self.stroke(HELD[n][0], up=True)
        for n in [n for n in names if n not in self.held]: self.held.append(n); self.state(); self.stroke(HELD[n][0])

    def state(self):
        self.settle()
        keys = (ctypes.c_ubyte * 256)()
        for n in self.held:
            for code in HELD[n][:2]: keys[code] = 0x80
        u.SetKeyboardState(keys)

    def stroke(self, code, up=False):
        scan = u.MapVirtualKeyW(code, 0)
        alt = "alt" in self.held
        lp = 1 | scan << 16 | (code in EXTENDED) << 24 | (alt << 29) | (0xC0000000 if up else 0)
        u.PostMessageW(self.h, (0x105 if up else 0x104) if alt or code == 18 else (0x101 if up else 0x100), code, ctypes.c_ssize_t(lp if lp < 1 << 63 else lp - (1 << 64)).value)
        self.settle()

    def key(self, name):
        mods = []
        while len(name) > 1 and name.split("-")[0] in HELD and "-" in name: mods.append(name.split("-")[0]); name = name[len(mods[-1]) + 1:]
        if name in KEYS: code = KEYS[name]
        else:
            found = u.VkKeyScanW(name); code = found & 0xff
            if found >> 8 & 1 and "shift" not in mods: mods.append("shift")
        before = list(self.held)
        self.hold(before + [m for m in mods if m not in before])
        self.stroke(code); self.stroke(code, up=True)
        self.hold(before)

    def text(self, words):
        """Each letter as its key where the layout has one, or as the character alone, as an emoji
        panel or a paste from another keyboard brings it."""
        for c in words:
            found = u.VkKeyScanW(c) if ord(c) < 0x10000 else -1
            if found == -1 or found >> 8 & 6:
                for unit in memoryview(c.encode("utf-16-le")).cast("H"): u.PostMessageW(self.h, 0x102, unit, 1)
                self.settle()
            else: self.key(c)

    def mouse(self, what, x, y, words):
        mods = [m for m in HELD if m in words]
        name = next((b for b in ("right", "middle") if b in words), "left")
        message, bit = BUTTONS[name]
        flags = sum(HELD[m][2] for m in set(mods + self.held))
        if mods: self.hold(mods)
        at = self.place(x, y)
        if what in ("move", "drag"): u.PostMessageW(self.h, 0x200, flags | (bit if what == "drag" else 0), at)
        elif what == "down":
            now = time.monotonic()
            again = self.last[0] is not None and now - self.last[0] < 0.5 and abs(x - self.last[1]) <= 2 and abs(y - self.last[2]) <= 2
            twice = again and u.GetClassLongW(self.h, -26) & 8
            u.PostMessageW(self.h, message + 2 if twice else message, flags | bit, at)
            self.last = (None if again else now, x, y)
        else: u.PostMessageW(self.h, message + 1, flags, at)
        self.settle()
        if mods: self.hold([])

    def wheel(self, x, y, across, down, words):
        mods = [m for m in HELD if m in words]
        self.mouse("move", x, y, [])
        if mods: self.hold(mods)
        s, p = self.scale(), w.POINT()
        p.x, p.y = int(x * s), int(y * s); u.ClientToScreen(self.h, ctypes.byref(p))
        at = ctypes.c_ssize_t((p.y & 0xffff) << 16 | p.x & 0xffff).value
        flags = sum(HELD[m][2] for m in mods)
        for message, turns in ((0x20E, across), (0x20A, down)):
            if turns: u.PostMessageW(self.h, message, (int(turns * 120) & 0xffff) << 16 | flags, at)
        self.settle()
        if mods: self.hold([])

    def shot(self, path):
        time.sleep(0.25)
        box = w.RECT(); u.GetClientRect(self.h, ctypes.byref(box))
        width, height = box.right, box.bottom
        screen = u.GetDC(None); dc = g.CreateCompatibleDC(screen); bitmap = g.CreateCompatibleBitmap(screen, width, height)
        old = g.SelectObject(dc, bitmap)
        u.PrintWindow(self.h, dc, 3)
        g.SelectObject(dc, old)
        head = (ctypes.c_byte * 40)(); ctypes.memmove(head, ctypes.byref((ctypes.c_int32 * 3)(40, width, -height)), 12)
        ctypes.memmove(ctypes.addressof(head) + 12, ctypes.byref((ctypes.c_int16 * 2)(1, 32)), 4)
        data = (ctypes.c_ubyte * (width * height * 4))()
        g.GetDIBits(dc, bitmap, 0, height, data, head, 0)
        g.DeleteObject(bitmap); g.DeleteDC(dc); u.ReleaseDC(None, screen)
        Image.frombuffer("RGB", (width, height), bytes(data), "raw", "BGRX", 0, 1).save(path)

    def close(self):
        """As the window's close button has it, so the app ends itself."""
        self.hold([])
        u.PostMessageW(self.h, 0x10, 0, 0)
        try: self.child.wait(15)
        except subprocess.TimeoutExpired: print("the app did not close"); self.child.kill()
        else:
            if self.child.returncode: print(f"closed with {self.child.returncode}")


COST = {"shot": 0.7, "click": 0.9, "double": 1.1, "key": 0.2, "text": 0.6, "wheel": 0.1}


def cost(line):
    """About how long a command takes, in seconds."""
    a = line.split()
    return float(a[1]) / 1000 if a[0] == "wait" else COST.get(a[0], 0.05)


def main():
    exe, library, path, folder = sys.argv[1:5]
    os.makedirs(folder, exist_ok=True)
    lines = [l.strip() for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")]
    first = next((i for i, l in enumerate(lines) if l.split()[0] not in ("size", "project", "open", "wait")), len(lines))
    # An `open` later on is the driver's too, at a time by which everything before it is surely done.
    setup, opens, at = lines[:first], [], 0.0
    for line in lines[first:]:
        if line.startswith("open "):
            when = at * 1.25 + 6 if not opens else opens[-1] + (at - gone) * 1.25 + 6
            setup += [f"wait {int((when - (opens[-1] + 1.5 if opens else 0)) * 1000)}", line]
            opens.append(when); gone = at
        at += cost(line)
    app = App(exe, library, "\n".join(setup), folder)
    waits = sum(cost(l) if l.startswith("wait") else 1.5 for l in lines[:first] if not l.startswith("size"))
    begun = time.monotonic() + waits
    time.sleep(1.5); app.show(); time.sleep(waits + 1)
    for line in lines[first:]:
        a = line.split()
        n = lambda i: float(a[i])
        match a[0]:
            case "wait": time.sleep(n(1) / 1000)
            case "shot":
                app.shot(os.path.join(folder, a[1] + ".png"))
                # What works beside the app waits for these lines.
                with open(os.path.join(folder, "log.txt"), "a") as f: f.write(line + "\n")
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
            case "size": app.size(n(1), n(2))
            case "open":
                left = begun + opens.pop(0) - time.monotonic()
                if left < 1: print("too late for:", line)
                time.sleep(max(left, 0) + 3.5)
            case _: print("not a command here:", line)
        if not u.IsWindow(app.h): sys.exit(f"the window is gone after: {line}")
    app.close()


main()
