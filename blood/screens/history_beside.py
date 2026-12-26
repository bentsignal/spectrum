"""Edits the photo from the command line while an app runs history-watch: history_beside.py LIBRARY
LOG, started by compare.sh. Each `beside-WHO-N` picture in the app's log is a sign that it is WHO's
turn to edit; the app is waiting then. SPECTRUM is the command line program."""
import json, os, re, subprocess, sys, time

library, log = sys.argv[1:3]
exe = os.environ["SPECTRUM"]
PHOTO = "9b10e54f-242f-4056-a216-0564843d9f66"


def run(*args, session=None):
    head = [exe, "--library", library] + (["--session", session] if session else [])
    done = subprocess.run(head + list(args), capture_output=True, text=True, encoding="utf-8")
    if done.returncode:
        print(args, done.stderr, file=sys.stderr)
    return done.stdout


sessions = {s["actor"]["display_name"].split()[0].lower(): s["id"] for s in json.loads(run("images", "history", "--asset", PHOTO))["sessions"]}
done = 0
until = time.time() + 600
while time.time() < until:
    text = open(log, encoding="utf-8", errors="replace").read() if os.path.exists(log) else ""
    asked = re.findall(r"beside-(\w+)-(\d+)", text)
    for who, n in asked[done:]:
        for i in range(2):
            run("images", "edit", "--asset", PHOTO, f"--exposure={int(n) * 0.3 - 0.6 + i * 0.2:.2f}", f"--temperature={int(n) * 30 - 60}", session=sessions[who])
    done = len(asked)
    time.sleep(0.1)
