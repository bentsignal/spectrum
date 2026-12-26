"""Runs a script in one of the two apps on a fresh copy of a library, and says how much memory it
held and how long things took: measure.py EXE LIBRARY SCRIPT OUT. The library is copied to OUT, with
the app's log, pictures, and timings. Windows only."""
import ctypes, ctypes.wintypes as w, json, os, shutil, subprocess, sys, time

exe, library, script, out = [os.path.abspath(p) for p in sys.argv[1:5]]
kernel = ctypes.WinDLL("kernel32")
class Memory(ctypes.Structure):
    _fields_ = [("cb", w.DWORD), ("faults", w.DWORD)] + [(n, ctypes.c_size_t) for n in (
        "peak_set", "set", "peak_paged", "paged", "peak_other", "other", "pagefile", "peak_pagefile", "private")]
def busy():
    t = [w.FILETIME() for _ in range(4)]
    kernel.GetProcessTimes(handle, *map(ctypes.byref, t))
    return sum(x.dwHighDateTime * 2**32 + x.dwLowDateTime for x in t[2:]) / 1e7
class Throttling(ctypes.Structure):
    _fields_ = [("version", w.ULONG), ("control", w.ULONG), ("state", w.ULONG)]

shutil.rmtree(out, ignore_errors=True)
shutil.copytree(library, os.path.join(out, "library"))
text = open(script, encoding="utf-8").read().replace("shot ", "shot " + out.replace("\\", "/") + "/")
lines = [l + ".png" if l.startswith("shot ") else l for l in text.splitlines()]
open(os.path.join(out, "script.txt"), "w", encoding="utf-8").write("\n".join(lines))
# Older releases know their library only from here: without it, they would open the person's own.
copy = os.path.join(out, "library")
assert os.path.isfile(os.path.join(copy, "library.sqlite")), copy
env = dict(os.environ, SPECTRUM_LIBRARY=copy, SPECTRUM_CACHE=os.path.join(out, "cache"), SPECTRUM_PERF_LOG=os.path.join(out, "perf.json"))
log = open(os.path.join(out, "log.txt"), "wb")
p = subprocess.Popen([exe, "--library", copy, "--script", os.path.join(out, "script.txt")],
                     env=env, stdout=log, stderr=log)
handle = w.HANDLE(int(p._handle))
# Windows would keep a program without a window in view on the slow cores.
fast = Throttling(1, 1, 0)
kernel.SetProcessInformation(handle, 4, ctypes.byref(fast), 12)
began, samples, m = time.time(), [], Memory()
m.cb = ctypes.sizeof(m)
while p.poll() is None and time.time() - began < 300:
    kernel.K32GetProcessMemoryInfo(handle, ctypes.byref(m), m.cb)
    samples.append((round(time.time() - began, 1), m.private >> 20, round(busy(), 1)))
    time.sleep(0.1)
p.kill()
print(f"exit {p.returncode} after {time.time() - began:.0f} s; private MB: most {max(s[1] for s in samples)}, last {samples[-2][1]}")
print("  MB each second:", " ".join(str(s[1]) for s in samples[::10]))
print("  processor seconds:", " ".join(str(s[2]) for s in samples[::10]))
perf = os.path.join(out, "perf.json")
if os.path.exists(perf):
    for kind, v in json.load(open(perf)).items():
        print(f"  {kind:32} n {v['count']:5} p50 {v['p50']:8.1f} p95 {v['p95']:8.1f} max {v['max']:8.1f}")
shutil.rmtree(os.path.join(out, "library"), ignore_errors=True)
shutil.rmtree(os.path.join(out, "cache"), ignore_errors=True)
