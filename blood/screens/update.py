"""Checks that people keep their work when Spectrum updates: update.py PACKAGES VERSION OUT.

Installs the newest stable release from GitHub, as a person has it. Its own command line fills the
library a new install uses. Then its updater applies the package in the folder PACKAGES, as the app's
Settings do, and the new version must start, list the same assets, histories, and videos, draw the
same pictures, and edit them; and the version before must read what it wrote, for whoever goes back.
Pictures of the updated app and what each version said go to OUT.

Only for a computer that is thrown away: it installs Spectrum and writes to its real library folder,
so it refuses to run where CI is not set, or where there is a library."""
import glob, json, os, platform, shutil, subprocess, sys, time

packages, version, out = os.path.abspath(sys.argv[1]), sys.argv[2], os.path.abspath(sys.argv[3])
mac = platform.system() == "Darwin"
home = os.path.expanduser("~")
data = f"{home}/Library/Application Support/Spectrum" if mac else os.path.join(os.environ["APPDATA"], "Spectrum", "data")
root = "/Applications/Spectrum.app" if mac else os.path.join(os.environ["LOCALAPPDATA"], "Spectrum")
programs = f"{root}/Contents/MacOS" if mac else os.path.join(root, "current")
end = "" if mac else ".exe"

if not os.environ.get("CI") or os.path.exists(data) or os.path.exists(root):
    sys.exit("This installs Spectrum and fills its library: run it only on a computer that is thrown away.")
for name in ("SPECTRUM_LIBRARY", "SPECTRUM_CACHE"):
    os.environ.pop(name, None)
os.makedirs(out, exist_ok=True)
work = os.path.join(out, "work")
os.makedirs(work)


def do(*command, **more):
    print("+", *command, flush=True)
    return subprocess.run(command, check=True, **more)


def ask(program, *words):
    done = subprocess.run([program, *words], capture_output=True, text=True, encoding="utf-8")
    if done.returncode:
        sys.exit(f"{program} {' '.join(words)}\n{done.stderr or done.stdout}")
    return json.loads(done.stdout) if done.stdout.strip() else None


def pixels(path):
    """A picture's pixels, however its file packs them."""
    return do("ffmpeg", "-hide_banner", "-loglevel", "error", "-i", path, "-pix_fmt", "rgba", "-f", "md5", "-", capture_output=True, text=True).stdout.strip()


def everything(cli, who):
    """All a version says about the library, and the pixels of what it exports."""
    said = {"library": ask(cli, "library"), "projects": ask(cli, "projects", "list")}
    for kind, asset in made.items():
        said[f"{kind} inspected"] = ask(cli, "video", "inspect", asset) if kind == "video" else ask(cli, kind, "inspect", "--asset", asset)
        said[f"{kind} history"] = ask(cli, "images", "history", "--asset", asset)
    for kind in ("images", "canvas"):
        picture = os.path.join(work, f"{who}-{kind}.png")
        ask(cli, kind, "export", made[kind], picture)
        said[f"{kind} exported"] = pixels(picture)
    with open(os.path.join(out, f"{who}.json"), "w", encoding="utf-8") as file:
        json.dump(said, file, indent=1, ensure_ascii=False, sort_keys=True)
    return said


def settled(before, after):
    """`after`, with the person put back where they were if all that happened is that the app brought
    them to the revision of the agent they work together with, as it does when it opens."""
    if not isinstance(after, dict) or "sessions" not in after:
        return after
    was = {s["id"]: s for s in before["sessions"]}
    agents = {s["cursor"] for s in before["sessions"] if s["actor"]["kind"] != "human"}
    sessions = [
        was[s["id"]] if s["id"] in was and s["actor"]["kind"] == "human" and s["cursor"] in agents else s for s in after["sessions"]
    ]
    return {**after, "sessions": sorted(sessions, key=lambda s: [b["id"] for b in before["sessions"]].index(s["id"]) if s["id"] in was else -1)}


def compare(before, after, what):
    wrong = [key for key in before if before[key] != settled(before[key], after[key])]
    if wrong:
        sys.exit(f"{what}: these changed: {', '.join(wrong)} (see {out})")
    print(f"{what}: the same", flush=True)


# The stable release, as a person has it.
get = ["gh", "release", "download", "-R", os.environ["GITHUB_REPOSITORY"], "-D", work, "-p"]
if mac:
    do(*get, "Spectrum-macOS.dmg")
    mount = os.path.join(work, "mount")
    do("hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", mount, os.path.join(work, "Spectrum-macOS.dmg"))
    do("ditto", f"{mount}/Spectrum.app", root)
    do("hdiutil", "detach", mount)
else:
    do(*get, "Spectrum-Windows-Setup.exe")
    do(os.path.join(work, "Spectrum-Windows-Setup.exe"), "--silent")
app, cli = os.path.join(programs, "spectrum-desktop" + end), os.path.join(programs, "spectrum" + end)
# Kept to read the library with afterwards.
old = os.path.join(work, "before.app" if mac else "before")
shutil.copytree(root if mac else programs, old, symlinks=True)
old_cli = os.path.join(old, "Contents/MacOS/spectrum" if mac else "spectrum.exe")
print("installed", subprocess.run([app if mac else cli, "--version"], capture_output=True, text=True).stdout.strip(), flush=True)

# A person's library, made by that release.
photo, clip = os.path.join(work, "Coast.png"), os.path.join(work, "Clip.mp4")
make = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i"]
do(*make, "gradients=s=1800x1200:c0=0x203a5c:c1=0xe8b27a:c2=0x6a2f3b:n=3:seed=4", "-frames:v", "1", photo)
do(*make, "testsrc2=s=1280x720:r=30:d=3", "-f", "lavfi", "-i", "sine=440:d=3", "-pix_fmt", "yuv420p", "-c:v", "mpeg4", "-q:v", "3", "-c:a", "aac", clip)
brought = ask(cli, "import", photo, clip, "--new-project", "Reise 日本")
project, (image, footage) = brought["project"], [a["id"] for a in brought["assets"]]
canvas = ask(cli, "canvas", "new", "Poster", "--width", "1200", "--height", "800", "--project", project)["id"]
video = ask(cli, "video", "new", "Trailer", "--like", footage, "--project", project)["id"]
made = {"images": image, "canvas": canvas, "video": video}
for exposure in ("0.4", "0.8", "-0.2"):
    ask(cli, "images", "edit", "--asset", image, f"--exposure={exposure}", "--contrast=12")
ask(cli, "images", "undo", "--asset", image)
ask(cli, "images", "edit", "--asset", image, "--saturation=20")
ask(cli, "canvas", "place", canvas, image)
ask(cli, "canvas", "--asset", canvas, "add-text", "Hamburg AVATAR fi", "--x", "80", "--y", "80")
ask(cli, "video", "add", video, footage)
with open(os.path.join(data, "settings.json"), "w", encoding="utf-8") as file:
    json.dump({"update_track": "nightly"}, file)
before = everything(cli, "before")

# The update, as the app asks its updater for it. It starts the new version, in a real window.
package = glob.glob(os.path.join(packages, "*-full.nupkg"))[0]
updater = os.path.join(programs, "UpdateMac") if mac else os.path.join(root, "Update.exe")
# The updater replaces itself on a Mac, so it runs from a copy.
if mac:
    shutil.copy2(updater, os.path.join(work, "UpdateMac"))
    updater = os.path.join(work, "UpdateMac")
do(updater, "apply", "--package", package, "--root", root, timeout=300)
time.sleep(15)
listed = do(*(["pgrep", "-lf", "spectrum-desktop"] if mac else ["tasklist", "/fi", "imagename eq spectrum-desktop.exe"]), capture_output=True, text=True).stdout
if "spectrum-desktop" not in listed:
    sys.exit("the updated app did not start, or ended by itself")
do(*(["pkill", "-f", "spectrum-desktop"] if mac else ["taskkill", "/im", "spectrum-desktop.exe", "/f"]))
time.sleep(3)
manifest = open(os.path.join(root, "Contents/Resources/sq.version") if mac and not os.path.exists(f"{programs}/sq.version") else os.path.join(programs, "sq.version"), encoding="utf-8-sig").read()
if f"<version>{version}</version>" not in manifest.lower():
    sys.exit(f"the update to {version} was not installed:\n{manifest}")
print("updated to", version, flush=True)

compare(before, everything(cli, "after"), "The library after the update")

# The app itself opens that library, without being told where it is.
script = os.path.join(work, "script.txt")
shots = out.replace("\\", "/")
with open(script, "w", encoding="utf-8", newline="\n") as file:
    file.write(f"size 1280 820\nwait 1500\nshot {shots}/home.png\nproject {project}\nwait 1500\nshot {shots}/project.png\n")
    for kind, asset in (("image", image), ("canvas", canvas), ("video", video)):
        file.write(f"open {kind} {asset}\nwait 2500\nshot {shots}/{kind}.png\n")
do(app, "--script", script, timeout=120)
for name in ("home", "project", "image", "canvas", "video"):
    if not os.path.exists(os.path.join(out, name + ".png")):
        sys.exit(f"no picture of {name}")

# An edit by the new version, and back to the one before.
ask(cli, "images", "edit", "--asset", image, "--exposure=0.6")
compare(everything(cli, "edited"), everything(old_cli, "back"), "The new version's edit, read by the one before")
shutil.rmtree(work, ignore_errors=True)
print("People keep their work.")
