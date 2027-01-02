"""explore.py PROGRAM PID NAME: gives the commands from the standard input, and prints everything."""
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import act

a = act.Act(sys.argv[1], sys.argv[2], "/dev/null")
print(a.list, flush=True)
n = 0
for line in sys.stdin.read().split("\n"):
    if not line.strip():
        continue
    if line.startswith("wait "):
        time.sleep(float(line[5:]))
        a.list, _ = a.look()
        print(f"##### {line}\n{a.list}", flush=True)
        continue
    t = time.time()
    # Of {this|that}, the first one that's in the list.
    line = re.sub(r"\{(.*?\|.*?)\}", lambda m: "{" + next((x for x in m[1].split("|") if f' "{x}"' in a.list), m[1]) + "}", line)
    said = a.say(line, "yes")[0]
    n += 1
    print(f"##### > {line}\n{said}   ({time.time() - t:.1f} s)\n{a.list}", flush=True)
    os.system(f"screencapture -x {sys.argv[3]}.{n}.png")
