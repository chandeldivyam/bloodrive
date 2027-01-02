#!/usr/bin/env python3
"""stress.py ACT_PY PROGRAM PID LOG SECONDS

Lets an old message scroll into sight again and again, and counts how often bloodrive says that it
has appeared, which is never true here. Also lets an old one scroll out of sight.
"""
import importlib.util
import sys
import time

spec = importlib.util.spec_from_file_location("act", sys.argv[1])
act = importlib.util.module_from_spec(spec)
spec.loader.exec_module(act)

s = act.Act(*sys.argv[2:5])
end, tries, wrong, other, round_ = time.time() + float(sys.argv[5]), 0, [], [], 1
while time.time() < end:
    for before, command in (("Latest", 'press {Up} expect "OK"'), ("Older", 'press {Down} expect no "So long"')):
        round_ += 1
        said = s.say(f'press {{{before}}} expect "Round {round_}"', "yes")[0]
        if "Worked" not in said:
            other.append(said[:200])
            # So that the numbers agree again.
            continue
        said = s.say(command, "yes")[0]
        tries += 1
        if "Worked" in said:
            wrong.append(f"{command}: {said[:160]}")
        elif "Unclear" not in said:
            other.append(said[:200])
print(f"{tries} tries, {len(wrong)} wrong")
for line in (wrong[:3] + other[:3]):
    print("   ", line.replace("\n", " | "))
