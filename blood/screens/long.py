"""Makes a library with a long video in it, to compare how the timeline drags, trims, and scrolls:
long.py CLI DEMO OUT. OUT is a copy of the demo library whose Trip holds 700 clips over ten
minutes: footage with its sound in one-second pieces, and stills over it."""
import json, os, shutil, subprocess, sys

cli, demo, out = map(os.path.abspath, sys.argv[1:4])
SECOND, TRIP = 705600000, "2126329f-6cc8-4f5f-91b4-ac631202556e"
DRIFT, FRACTAL = "dc2fde82-86b8-4301-8300-07daad53e5b5", "341c7ea3-e7c4-4690-9750-c1bfeb030ca3"
shutil.rmtree(out, ignore_errors=True)
shutil.copytree(demo, out)


def run(*words):
    done = subprocess.run([cli, "--library", out, "video", *words], capture_output=True, text=True)
    if done.returncode:
        sys.exit(done.stderr or done.stdout)
    return json.loads(done.stdout)


edit = run("inspect", TRIP)
tracks = {t["name"]: t["id"] for t in edit["tracks"]}
ids = [c["id"] for t in edit["tracks"] for c in t["clips"]]
commands = [{"command": "delete", "clips": ids}]
for i in range(300):
    commands.append({"command": "add_clip", "source": {"kind": "footage", "asset": DRIFT}, "track": tracks["V1"],
                     "at": i * 2 * SECOND, "source_in": i % 4 * SECOND, "duration": 2 * SECOND,
                     "source_duration": 6 * SECOND, "name": f"Drift {i}"})
for i in range(100):
    commands.append({"command": "add_clip", "source": {"kind": "image", "asset": FRACTAL}, "track": tracks["V2"],
                     "at": (i * 6 + 1) * SECOND, "duration": 3 * SECOND, "name": f"Fractal {i}"})
for start in range(0, len(commands), 80):
    run("command", TRIP, json.dumps(commands[start:start + 80]))
print(sum(len(t["clips"]) for t in run("inspect", TRIP)["tracks"]), "clips")
