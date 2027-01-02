"""setup.py PROGRAM PID OUT: goes through Mail's "Add Account" with bloodrive, and fills in whatever it asks for."""
import os
import re
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts"))
import act

a = act.Act(sys.argv[1], sys.argv[2], "/dev/null")
ANSWERS = [  # the first that fits a field's name
    (r"^mail\.example\.com$", "mail.example.com"), (r"password", "secret"),
    (r"e-?mail|example\.com|address", "ada@example.com"), (r"user ?name", "ada"), (r"name", "Ada"),
]
BUTTONS = ["Sign In", "Continue", "Next", "Connect", "Done", "OK", "Other Mail Account"]
done = set()
for turn in range(14):
    print(f"##### turn {turn}\n{a.list}", flush=True)
    os.system(f"screencapture -x {sys.argv[3]}.{turn}.png")
    if 'button "New Message"' in a.list and "Add Account" not in a.list:
        break
    for number, kind, name, rest in re.findall(r'^ *(#\d+) (field|password field|search field) (?:"(.*?)"|with no name)?(.*)$', a.list, re.M):
        if kind == "search field":
            continue
        text = next((t for p, t in ANSWERS if re.search(p, name + (" password" if kind == "password field" else ""), re.I)), "ada@example.com")
        if f'= "{text}"' in rest or "filled in" in rest:
            continue
        if "=" in rest:  # the wrong one
            a.say(f'set {number} ""', "yes")
        print(f'> type {name or "(no name)"}:', a.say(f'type {number} "{text}"', "yes")[0], flush=True)
    a.list, _ = a.look()
    if "Mail Privacy Protection" in a.list:  # its choices say that they're disabled
        os.system(f"{os.path.dirname(sys.argv[3])}/tap {sys.argv[2]} MAIL_PRIVACY_PROTECTION_DISABLE")
        time.sleep(1)
        a.list, _ = a.look()
        print(a.list, flush=True)
    for b in BUTTONS:
        m = re.search(rf'^ *(#\d+) button "{b}"(.*)$', a.list, re.M)
        if m and "disabled" not in m[2]:
            print(f"> press {b}:", a.say(f"press {m[1]}", "yes")[0], flush=True)
            break
    time.sleep(6)
    a.list, _ = a.look()
print(f"##### at the end\n{a.list}", flush=True)
