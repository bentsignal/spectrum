"""cmp.py RUST.json BLOOD.json: each check's value in both, and which is over its budget or slower than Rust."""
import json,sys
a,b=[{(s["scenario"],c["metric"],c["stat"]):c for s in json.load(open(f))["scenarios"] for c in s["checks"]} for f in sys.argv[1:3]]
w=0;n=0
for k in b:
    r,c=a.get(k),b[k]
    if r is None or k[1] in("error_shown",): continue
    n+=1; slower=c["value"]>r["value"]*1.1 and c["value"]-r["value"]>3; w+=slower
    print(f"{k[0]:18}{k[1]:26}{k[2]:6} rust {r['value']:8.1f} blood {c['value']:8.1f} budget {c['budget']:7.0f} {'OVER ' if not c['pass'] else ''}{'slower' if slower else ''}")
print(n,"checks, Blood slower in",w)
