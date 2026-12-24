"""Makes a copy of the demo library whose photo, canvas, and video have long histories, to compare the
History mode on: history_library.py SPECTRUM.EXE DEMO OUT. The person and four agents edit, branch,
and name branches through the Rust command line. Run once, then `DEMO=OUT compare.sh history-...`."""
import json, os, shutil, subprocess, sys

exe, demo, out = sys.argv[1:4]
PHOTO = "9b10e54f-242f-4056-a216-0564843d9f66"
CANVAS = "e938d778-24b1-4fad-8cdf-f053ded0296b"
VIDEO = "2126329f-6cc8-4f5f-91b4-ac631202556e"

if os.path.exists(out):
    # Media files are read-only.
    shutil.rmtree(out, onexc=lambda remove, path, _: (os.chmod(path, 0o666), remove(path)))
shutil.copytree(demo, out)


def run(*args, session=None):
    head = [exe, "--library", out] + (["--session", session] if session else [])
    done = subprocess.run(head + list(args), capture_output=True, text=True, encoding="utf-8")
    if done.returncode:
        sys.exit(f"{args}: {done.stderr}")
    return json.loads(done.stdout) if done.stdout.strip().startswith(("{", "[")) else done.stdout


def agent(asset, name):
    """An agent's session on the asset, from where the person is, leaving them there."""
    return run("agent", "start", asset, "--mode", "separate", "--name", name)["session"]


def history(asset):
    return run("images", "history", "--asset", asset)


def person(asset):
    """The person's session, which the first agent's start makes."""
    return next(s["id"] for s in history(asset)["sessions"] if s["actor"]["kind"] == "human")


def place(asset, session):
    return next(s["cursor"] for s in history(asset)["sessions"] if s["id"] == session)


def edit(session, **values):
    args = [f"--{k}={v}" for k, v in values.items()]
    run("images", "edit", "--asset", PHOTO, *args, session=session)


def jump(asset, session, to):
    run("images", "history-jump", "--asset", asset, to, session=session)


def name(asset, revision, text):
    run("images", "history-name", "--asset", asset, revision, text)


# The photo: a long main line, branches off it, and branches off those.
helper = agent(PHOTO, "Helper")
me = person(PHOTO)
main = [place(PHOTO, me)]
for i in range(24):
    edit(me, exposure=round((i % 7 - 3) / 5, 2), contrast=i)
    main.append(place(PHOTO, me))
moody = agent(PHOTO, "Moody grades for the winter series, second attempt")
for at, who, steps, title in [
    (4, helper, 6, "Warm"),
    (4, me, 3, None),
    (9, moody, 9, "A very long name for a branch, longer than anyone would want in a sidebar"),
    (15, helper, 2, None),
    (20, me, 5, "Portra-ish æøå 日本"),
]:
    jump(PHOTO, who, main[at])
    for i in range(steps):
        edit(who, temperature=i * 6 - 12, saturation=(at * 7 + i * 5) % 60 - 30)
    if title:
        name(PHOTO, place(PHOTO, who), title)
    if at == 9:
        # A branch off the branch.
        warm = place(PHOTO, helper)
        jump(PHOTO, helper, place(PHOTO, who))
        for i in range(3):
            edit(helper, vignette=-i * 10 - 5)
        jump(PHOTO, helper, warm)
jump(PHOTO, me, main[-1])

# The canvas: a person and an agent.
layout = agent(CANVAS, "Layout")
me = person(CANVAS)
layer = run("canvas", "inspect", "--asset", CANVAS)["document"]["layers"][-1]["id"]
start = place(CANVAS, me)
for i in range(6):
    run("canvas", "opacity", "--asset", CANVAS, str(layer), str(round(0.9 - i * 0.1, 1)), session=me)
for i in range(4):
    run("canvas", "rotate", "--asset", CANVAS, str(layer), str(i * 7 + 5), session=layout)
name(CANVAS, place(CANVAS, layout), "Tilted")

# The video.
cutter = agent(VIDEO, "Cutter")
me = person(VIDEO)
for i in range(5):
    run("video", "command", VIDEO, json.dumps({"command": "set_background", "color": [i * 40, 20, 60]}), session=me)
for i in range(3):
    run("video", "command", VIDEO, json.dumps({"command": "split", "at": 705600000 * (i + 1) // 2, "clips": []}), session=cutter)

for asset, what in [(PHOTO, "photo"), (CANVAS, "canvas"), (VIDEO, "video")]:
    h = history(asset)
    print(what, len(h["revisions"]), "revisions", [(s["actor"]["display_name"], s["id"]) for s in h["sessions"]])
