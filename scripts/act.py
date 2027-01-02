#!/usr/bin/env python3
"""Uses an app through `bloodrive act`, and compares what came of it with a text file.

    act.py serve LOG                         serves fixture/ on a free port, which it prints,
                                             and writes down what a page says happened in it
    act.py steps PROGRAM PID LOG FILE KIND [all]
                                             gives the commands in FILE. Without "all", it
                                             stops at the line "# Only on a virtual Mac"
    act.py times PROGRAM PID LOG NAME COUNT COMMAND...
                                             gives these commands in turn, COUNT in all, and
                                             prints how long that takes

FILE has commands ("> set {Gift wrap} off"), what bloodrive says afterwards, and what the
app itself noticed ("~ change Gift wrap = off"). {Gift wrap} stands for the number that the
list gives it, and {Remove 2} for the second thing with that name, also in what it says. "→ yes" after a command is
the answer if it's asked for one, which is otherwise no. A line that starts with "(Safari)"
is only for that KIND of app. So one file fits every browser. If a line has " | " in it, either
side is fine, and a "…" at its end stands for anything.

LOG has one line for everything that happened in the app. The first one can be its pid.

On a virtual Mac, macOS is sometimes too busy to hear anyone who would want to stop it, or an
app is too busy to answer. Then bloodrive sends nothing, and the command is given again.
"""
import difflib
import http.server
import itertools
import os
import re
import select
import subprocess
import sys
import time

BUSY = re.compile(r"Stopped, because I couldn't tell any more whether you touch anything\.|"
                  r"^Not sent: .* doesn't answer\.", re.M)


def now():
    """The clock that the logs use as well, in seconds."""
    return time.clock_gettime(time.CLOCK_UPTIME_RAW)


def serve(log):
    class Page(http.server.SimpleHTTPRequestHandler):
        def do_POST(self):
            what = self.rfile.read(int(self.headers["Content-Length"])).decode()
            with open(log, "a") as f:
                f.write(f"{now():.6f} {what}\n")
            self.send_response(204)
            self.end_headers()

        def end_headers(self):
            self.send_header("Cache-Control", "no-store")
            super().end_headers()

        def log_message(self, *_):
            pass

    os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fixture"))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
    print(server.server_port, flush=True)
    server.serve_forever()


class Act:
    """A session with `bloodrive act`."""

    def __init__(self, program, pid, log):
        self.log, self.read, self.busy = log, 0, 0
        self.p = subprocess.Popen([program, "act", "--pid", pid, "--timing"], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.effects()
        self.list, _ = self.until(b"\n> ")

    def until(self, *ends):
        """What it prints up to one of these, and when the first line of that was there."""
        out, end, first = b"", time.time() + 30, None
        while not any(out.endswith(e) for e in ends):
            if time.time() > end or not select.select([self.p.stdout], [], [], 30)[0]:
                sys.exit(f"bloodrive said nothing for 30 s, after:\n{out.decode()}")
            more = os.read(self.p.stdout.fileno(), 65536)
            if not more:
                sys.exit(f"bloodrive has quit, after:\n{out.decode()}")
            out += more
            if first is None and b"\n" in out:
                first = now()
        return out.decode(), first

    def line(self, number):
        """What the list says about a number."""
        found = re.search(rf"^ *{number} .*", self.list, re.M)
        return found[0].strip() if found else "nothing"

    def number(self, name):
        """The number of something in the list, by its name."""
        nth = re.fullmatch(r"(.*) (\d)", name)
        lines = list(re.finditer(r'^ *(#\d+) [a-z ]+? "(.*?)"', self.list, re.M))
        found = [m[1] for m in lines if m[2] == name]
        if not found and nth:
            found = [m[1] for m in lines if m[2] == nth[1]][int(nth[2]) - 1:]
        return found[0] if found else "#0"

    def effects(self):
        """What happened in the app since the last time, with the time."""
        try:
            with open(self.log) as f:
                lines = f.read().split("\n")[:-1]
        except FileNotFoundError:
            return []
        new, self.read = lines[self.read:], len(lines)
        return [line.split(" ", 1) for line in new if " " in line]

    def wait_for(self, count, most=3):
        """Waits until that much more has happened in the app, for up to `most` seconds."""
        end, read = time.time() + most, self.read
        while len(self.effects()) < count and time.time() < end:
            self.read = read
            time.sleep(0.05)
        self.read = read

    def say(self, command, answer="no", wanted=""):
        """Gives a command. Returns what came of it, when that was known, and its times."""
        opened = False
        for _ in range(10):
            before = self.line(self.number((re.findall(r"\{(.*?)\}", command) + [""])[0]))
            out = self.once(command, "yes" if opened else answer, wanted)
            if opened:
                # Nobody was asked the first time.
                out = (out[0].split("\n")[-1], *out[1:])
            if not BUSY.search(out[0]) or re.search("^Sent: ", out[0], re.M):
                break
            self.busy += 1
            others = self.choices()
            if "nothing was chosen" in out[0]:
                # The popup was pressed, and its menu may still be about to open.
                opened, end = True, time.time() + 2
                while not others and time.time() < end:
                    time.sleep(0.1)
                    self.list, _ = self.look()
                    others = self.choices()
            if others:
                # The menu is open. Choosing what was chosen before closes it again. That can
                # fail as well while the Mac is so busy.
                chosen = re.search(r'= "(.*?)"', before)[1]
                others.remove(chosen)
                for _ in range(10):
                    self.once(f'press {{{chosen}}} expect no "{others[0]}"', "yes")
                    if not self.choices():
                        break
                # A native popup reports that, a moment after its menu has closed.
                self.wait_for(1, 1)
                self.effects()
        return out

    def choices(self):
        """What's in the menu that's open."""
        return re.findall(r'menu item "(.*?)"', self.list)

    def look(self):
        """A new list, without doing anything."""
        self.p.stdin.write(b"\n")
        self.p.stdin.flush()
        return self.until(b"\n> ")

    def once(self, command, answer, wanted=""):
        names = {self.number(n): n for n in re.findall(r"\{(.*?)\}", command + wanted)}
        for number, name in names.items():
            command = command.replace("{" + name + "}", number)
        self.p.stdin.write((command + "\n").encode())
        self.p.stdin.flush()
        out, known = self.until(b"\n> ", b"(yes or no) ")
        asked = ""
        if out.endswith("(yes or no) "):
            asked = out[:-len(" (yes or no) ")] + f" {answer}\n"
            self.p.stdin.write((answer + "\n").encode())
            self.p.stdin.flush()
            out, known = self.until(b"\n> ")
        said, _, rest = out.partition("\n")
        if re.search(r"^\S.* · ", rest, re.M):
            self.list = rest
        took = re.search(r" \((\d+) ms\)$", said)
        said = said[:took.start()] if took else said
        # The new list mustn't contradict what we've just been told.
        state = re.fullmatch(r'Worked: (#\d+) (?:is (.*)|says (".*"))\.', said)
        # It shortens long texts.
        if state and (f"· {state[2]}" if state[2] else "= " + state[3].removesuffix('…"')) not in self.line(state[1]):
            said += f" But the list has: {self.line(state[1])}"
        for number, name in names.items():
            said = re.sub(re.escape(number) + r"\b", lambda _: "{" + name + "}", said)
        to_call = re.search(r"command to call ([\d.]+) ms", rest)
        # It waits until the window has been quiet for a moment before it says anything.
        to_list = re.search(r"outcome to list (\d+) ms", rest)
        known -= int(to_list[1]) / 1000 if to_list else 0
        return asked + said, known, *(float(m[1]) if m else None for m in (took, to_call, to_list))


def fits(said, wanted):
    return any(said == w or (w.endswith("…") and said.startswith(w[:-1])) for w in wanted.split(" | "))


def steps(program, pid, log, file, kind, *more):
    with open(file) as f:
        lines = [re.fullmatch(r"(?:\((\w+)\) )?(.*)", line) for line in f.read().split("\n")]
    wanted = "\n".join(m[2] for m in lines if m[1] in (None, kind))
    if not more:
        wanted = wanted.split("# Only on a virtual Mac\n")[0]
    act, got = Act(program, pid, log), []
    wanted = wanted.split("\n")
    for i, line in enumerate(wanted):
        if line.startswith("> "):
            command, _, answer = line[2:].partition(" → ")
            said = act.say(command, answer or "no", wanted[i + 1])[0]
            got += [line, wanted[i + 1] if fits(said, wanted[i + 1]) else said]
            # A page that nobody sees can take its time. And whatever would happen twice has
            # to get the time to do that.
            effects = list(itertools.takewhile(lambda l: l.startswith("~ "), wanted[i + 2:]))
            act.wait_for(len(effects))
            time.sleep(0.25)
            got += ["~ " + what for _, what in act.effects()]
        elif line.startswith("#") or not line:
            got.append(line)
    time.sleep(1)
    got = "\n".join(got + ["~ later: " + what for _, what in act.effects()])
    diff = list(difflib.unified_diff(wanted, got.split("\n"), "expected", "got", lineterm=""))
    if diff:
        print("\n".join(diff))
    if act.busy:
        print(f"{act.busy} commands were given again, because macOS or the app was too busy.")
    sys.exit(1 if diff else 0)


def times(program, pid, log, name, count, *commands):
    act, call, known, app, quiet = Act(program, pid, log), [], [], [], []
    for i in range(int(count)):
        said, at, took, to_call, to_list = act.say(commands[i % len(commands)])
        effects = act.effects()
        if not said.startswith("Worked") or "But the list" in said or not effects:
            sys.exit(f"{name}: {said}, and the app noticed {effects}")
        call.append(to_call)
        known.append(took)
        quiet.append(to_list)
        # What we need after the app has done it is ours, and the rest is the app's.
        app.append(max(0, took - (at - float(effects[-1][0])) * 1000))
    for what, all in (("command to call", call), ("call to outcome", known), ("of that, the app", app), ("outcome to list", quiet)):
        all = sorted(all)
        print(f"{name:20} {what:17} median {all[len(all) // 2]:5.1f}, p95 {all[int(len(all) * 0.95)]:5.1f}, slowest {all[-1]:5.1f} ms")


if __name__ == "__main__":
    {"serve": serve, "steps": steps, "times": times}[sys.argv[1]](*sys.argv[2:])
