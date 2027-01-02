#!/usr/bin/env python3
"""Uses an app through `bloodrive act`, and compares what came of it with a text file.

    act.py serve PORT LOG                    serves fixture/, and writes down what a page says
                                             happened in it
    act.py steps PROGRAM PID LOG FILE KIND [all]
                                             gives the commands in FILE. Without "all", it
                                             stops at the line "# Only on a virtual Mac"
    act.py times PROGRAM PID LOG NAME ON OFF COUNT
                                             gives two commands in turn, and prints how long
                                             that takes

FILE has commands ("> set {Gift wrap} off"), what bloodrive says afterwards, and what the
app itself noticed ("~ change Gift wrap = off"). {Gift wrap} stands for the number that the
list gives it, and {Remove 2} for the second thing with that name. A line that starts with
"(Safari)" is only for that KIND of app. So one file fits every browser.

LOG has one line for everything that happened in the app. The first one can be its pid.
"""
import difflib
import http.server
import os
import re
import select
import subprocess
import sys
import time


def serve(port, log):
    class Page(http.server.SimpleHTTPRequestHandler):
        def do_POST(self):
            what = self.rfile.read(int(self.headers["Content-Length"])).decode()
            with open(log, "a") as f:
                f.write(f"{time.clock_gettime(time.CLOCK_UPTIME_RAW)} {what}\n")
            self.send_response(204)
            self.end_headers()

        def end_headers(self):
            self.send_header("Cache-Control", "no-store")
            super().end_headers()

        def log_message(self, *_):
            pass

    os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fixture"))
    http.server.ThreadingHTTPServer(("127.0.0.1", int(port)), Page).serve_forever()


class Act:
    """A session with `bloodrive act`."""

    def __init__(self, program, pid, log):
        self.log, self.read, self.text = log, 0, b""
        self.p = subprocess.Popen([program, "act", "--pid", pid, "--timing"], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.effects()
        self.list = self.until(b"\n> ")

    def until(self, *ends):
        """What it prints up to one of these."""
        out, end = b"", time.time() + 30
        while not any(out.endswith(e) for e in ends):
            if time.time() > end or not select.select([self.p.stdout], [], [], 30)[0]:
                sys.exit(f"bloodrive said nothing for 30 s, after:\n{out.decode()}")
            more = os.read(self.p.stdout.fileno(), 65536)
            if not more:
                sys.exit(f"bloodrive has quit, after:\n{out.decode()}")
            out += more
        return out.decode()

    def number(self, name):
        """The number of something in the list, by its name."""
        nth = re.fullmatch(r"(.*) (\d)", name)
        lines = [m for m in re.finditer(r'^ *#(\d+) [a-z ]+? "(.*?)"', self.list, re.M)]
        found = [m[1] for m in lines if m[2] == name]
        if not found and nth:
            found = [m[1] for m in lines if m[2] == nth[1]][int(nth[2]) - 1:]
        return "#" + (found[0] if found else "0")

    def effects(self):
        """What happened in the app since the last time, with the time."""
        try:
            with open(self.log) as f:
                lines = f.read().split("\n")[:-1]
        except FileNotFoundError:
            return []
        new, self.read = lines[self.read:], len(lines)
        return [line.split(" ", 1) for line in new if " " in line]

    def say(self, command, answer="no"):
        """Gives a command, and returns what came of it and its times."""
        names = {self.number(n): n for n in re.findall(r"\{(.*?)\}", command)}
        for number, name in names.items():
            command = command.replace("{" + name + "}", number)
        self.p.stdin.write((command + "\n").encode())
        self.p.stdin.flush()
        out = self.until(b"\n> ", b"(yes or no) ")
        asked = ""
        if out.endswith("(yes or no) "):
            asked = out[:-len(" (yes or no) ")] + f" {answer}\n"
            self.p.stdin.write((answer + "\n").encode())
            self.p.stdin.flush()
            out = self.until(b"\n> ")
        known = time.clock_gettime(time.CLOCK_UPTIME_RAW)
        said, _, rest = out.partition("\n")
        if re.search(r"^\S.* · ", rest, re.M):
            self.list = rest
        for number, name in names.items():
            said = re.sub(re.escape(number) + r"\b", lambda _: "{" + name + "}", said)
        took = re.search(r" \((\d+) ms\)$", said)
        to_call = re.search(r"command to call ([\d.]+) ms", rest)
        return (asked + (said[:took.start()] if took else said), known,
                float(took[1]) if took else None, float(to_call[1]) if to_call else None)


def steps(program, pid, log, file, kind, *more):
    with open(file) as f:
        lines = [re.fullmatch(r"(?:\((\w+)\) )?(.*)", line) for line in f.read().split("\n")]
    wanted = "\n".join(m[2] for m in lines if m[1] in (None, kind))
    if not more:
        wanted = wanted.split("# Only on a virtual Mac\n")[0]
    act, got = Act(program, pid, log), []
    for line in wanted.split("\n"):
        if line.startswith("> "):
            command, _, answer = line[2:].partition(" → ")
            got += [line, act.say(command, answer or "no")[0]]
            # Whatever would happen twice has to get the time to do that.
            time.sleep(0.25)
            got += ["~ " + what for _, what in act.effects()]
        elif line.startswith("#") or not line:
            got.append(line)
    time.sleep(1)
    got = "\n".join(got + ["~ later: " + what for _, what in act.effects()])
    diff = list(difflib.unified_diff(wanted.split("\n"), got.split("\n"), "expected", "got", lineterm=""))
    print("\n".join(diff))
    sys.exit(1 if diff else 0)


def times(program, pid, log, name, on, off, count):
    act, call, known, app = Act(program, pid, log), [], [], []
    for i in range(int(count)):
        said, at, took, to_call = act.say(off if i % 2 else on)
        effects = act.effects()
        if took is None or not effects:
            sys.exit(f"{name}: {said}, and the app noticed {effects}")
        call.append(to_call)
        known.append(took)
        # What's left of the time once the app has reacted is ours.
        app.append(max(0, took - (at - float(effects[0][0])) * 1000))

    def of(all):
        all = sorted(all)
        return f"median {all[len(all) // 2]:5.1f}, p95 {all[int(len(all) * 0.95)]:5.1f}, slowest {all[-1]:5.1f} ms"
    print(f"{name:14} command to call: {of(call)}\n{'':14} call to outcome: {of(known)}\n{'':14} of that, the app: {of(app)}")


if __name__ == "__main__":
    {"serve": serve, "steps": steps, "times": times}[sys.argv[1]](*sys.argv[2:])
