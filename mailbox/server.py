"""server.py CERT KEY IMAP_PORT SMTP_PORT LOG: a mail server for one made-up person, for a throwaway Mac.

It takes any password, keeps everything in memory, and sends nothing on. What's sent through it ends up in the
LOG, next to each command that it got.
"""
import asyncio
import base64
import email.utils
import re
import ssl
import sys

CERT, KEY, IMAP, SMTP, LOG = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
FIRST = (
    "From: Eve <eve@bloodrive.test>\r\nTo: Ada <ada@bloodrive.test>\r\nSubject: Lunch on Friday?\r\n"
    "Date: Sat, 02 Jan 2027 09:00:00 +0000\r\nMessage-ID: <1@bloodrive.test>\r\nMIME-Version: 1.0\r\n"
    "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 7bit\r\n\r\n"
    "Hi Ada,\r\n\r\nlunch on Friday at one?\r\n\r\nEve\r\n"
).encode()


class Box:
    def __init__(self):
        self.mails, self.next = [], 1

    def add(self, raw, flags=()):
        self.mails.append({"uid": self.next, "raw": raw, "flags": set(flags), "date": "02-Jan-2027 09:00:00 +0000"})
        self.next += 1


boxes = {name: Box() for name in ("INBOX", "Drafts", "Sent Messages", "Trash", "Junk")}
boxes["INBOX"].add(FIRST)


def log(*what):
    with open(LOG, "a") as f:
        print(*what, file=f, flush=True)


def tokens(text, literals):
    """Words, quoted texts, {n} literals and lists in brackets, as nested Python lists."""
    out, stack, i = [], [], 0
    while i < len(text):
        c = text[i]
        if c == " ":
            i += 1
        elif c == "(":
            stack.append(out)
            out = []
            i += 1
        elif c == ")":
            done, out = out, stack.pop()
            out.append(done)
            i += 1
        elif c == '"':
            m = re.compile(r'"((?:[^"\\]|\\.)*)"').match(text, i)
            out.append(re.sub(r"\\(.)", r"\1", m[1]))
            i = m.end()
        elif m := re.compile(r"\{(\d+)\+?\}").match(text, i):
            out.append(literals.pop(0))
            i = m.end()
        else:
            m = re.compile(r"(?:[^\s()\[\"]|\[[^\]]*\])+").match(text, i)
            out.append(m[0])
            i = m.end()
    return out


def chosen(box, which, by_uid):
    """The places of the messages in a set such as 1:3,5:*."""
    last = (box.mails[-1]["uid"] if box.mails else 0) if by_uid else len(box.mails)
    out = []
    for part in which.split(","):
        a, _, b = part.partition(":")
        a = last if a == "*" else int(a)
        b = a if not b else last if b == "*" else int(b)
        low, high = min(a, b), max(a, b)
        out += [i for i, m in enumerate(box.mails) if low <= (m["uid"] if by_uid else i + 1) <= high and i not in out]
    return sorted(out)


def part_of(raw, section):
    head, _, body = raw.partition(b"\r\n\r\n")
    s = section.upper()
    if s in ("", "0"):
        return raw
    if s in ("HEADER", "MIME", "1.MIME"):
        return head + b"\r\n\r\n"
    if s.startswith("HEADER.FIELDS"):
        names = [n.upper() for n in re.search(r"\((.*?)\)", s)[1].split()]
        lines = re.findall(rb"[^\r\n]+(?:\r\n[ \t][^\r\n]*)*", head)
        want = [x for x in lines if (x.split(b":")[0].decode().upper() in names) != s.startswith("HEADER.FIELDS.NOT")]
        return b"".join(x + b"\r\n" for x in want) + b"\r\n"
    return body


def header(raw, name):
    m = re.search(rb"(?im)^" + name.encode() + rb":[ \t]*((?:[^\r\n]|\r\n[ \t])*)", raw.partition(b"\r\n\r\n")[0] + b"\r\n")
    return m[1].decode("utf-8", "replace") if m else ""


def quoted(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"' if s else "NIL"


def people(value):
    out = [f"({quoted(n)} NIL {quoted(a.partition('@')[0])} {quoted(a.partition('@')[2])})" for n, a in email.utils.getaddresses([value]) if a]
    return f"({''.join(out)})" if out else "NIL"


def structure(raw):
    kind = header(raw, "Content-Type") or "text/plain; charset=us-ascii"
    main, _, sub = kind.split(";")[0].strip().partition("/")
    body = part_of(raw, "TEXT")
    charset = re.search(r'charset="?([^";\s]+)', kind, re.I)
    params = f'("CHARSET" {quoted(charset[1])})' if charset else "NIL"
    how = header(raw, "Content-Transfer-Encoding") or "7BIT"
    if main.lower() != "text":
        main, sub = "text", "plain"
    return f'({quoted(main.upper())} {quoted(sub.upper())} {params} NIL NIL {quoted(how.upper())} {len(body)} {body.count(bytes([10]))} NIL NIL NIL NIL)'


def fetched(box, i, items, by_uid):
    m, out = box.mails[i], []
    if by_uid and not any(x.upper() == "UID" for x in items):
        out.append(b"UID %d" % m["uid"])
    for item in items:
        up = item.upper()
        if up == "FLAGS":
            out.append(f"FLAGS ({' '.join(sorted(m['flags']))})".encode())
        elif up == "UID":
            out.append(b"UID %d" % m["uid"])
        elif up == "INTERNALDATE":
            out.append(f'INTERNALDATE "{m["date"]}"'.encode())
        elif up == "RFC822.SIZE":
            out.append(b"RFC822.SIZE %d" % len(m["raw"]))
        elif up in ("BODYSTRUCTURE", "BODY"):
            out.append(f"{up} {structure(m['raw'])}".encode())
        elif up == "ENVELOPE":
            raw = m["raw"]
            sender = people(header(raw, "From"))
            out.append(f'ENVELOPE ({quoted(header(raw, "Date"))} {quoted(header(raw, "Subject"))} {sender} {sender} {sender} {people(header(raw, "To"))} {people(header(raw, "Cc"))} NIL {quoted(header(raw, "In-Reply-To"))} {quoted(header(raw, "Message-ID"))})'.encode())
        elif up.startswith("RFC822"):
            data = part_of(m["raw"], {"RFC822": "", "RFC822.HEADER": "HEADER", "RFC822.TEXT": "TEXT"}[up])
            out.append(f"{up} {{{len(data)}}}\r\n".encode() + data)
        elif x := re.fullmatch(r"BODY(?:\.PEEK)?\[(.*?)\](?:<(\d+)\.(\d+)>)?", item, re.I):
            data = part_of(m["raw"], x[1])
            where = ""
            if x[2]:
                data, where = data[int(x[2]):int(x[2]) + int(x[3])], f"<{x[2]}>"
            out.append(f"BODY[{x[1]}]{where} {{{len(data)}}}\r\n".encode() + data)
            if "PEEK" not in up:
                m["flags"].add("\\Seen")
    return b"* %d FETCH (" % (i + 1) + b" ".join(out) + b")\r\n"


async def imap(r, w):
    can = "IMAP4rev1 AUTH=PLAIN LITERAL+ UIDPLUS IDLE NAMESPACE"
    box = None

    def say(text):
        w.write(text if isinstance(text, bytes) else (text + "\r\n").encode())

    say(f"* OK [CAPABILITY {can}] hello")
    while line := await r.readline():
        line = line.decode("utf-8", "replace").rstrip("\r\n")
        literals, tail = [], line
        while m := re.search(r"\{(\d+)(\+?)\}$", tail):
            if not m[2]:
                say("+ go on")
                await w.drain()
            literals.append(await r.readexactly(int(m[1])))
            tail = (await r.readline()).decode("utf-8", "replace").rstrip("\r\n")
            line += tail
        if not line:
            continue
        log("imap", line if not re.search(r" (LOGIN|AUTHENTICATE) ", line, re.I) else line.split()[1])
        try:
            tag, verb, *rest = tokens(line, literals)
        except (ValueError, TypeError, IndexError):
            say("* BAD what?")
            continue
        rest = [x.decode("utf-8", "replace") if isinstance(x, bytes) and verb.upper() != "APPEND" else x for x in rest]
        verb, by_uid = verb.upper(), False
        if verb == "UID":
            verb, by_uid, rest = rest[0].upper(), True, rest[1:]
        name = rest[0] if rest and isinstance(rest[0], str) else ""
        name = "INBOX" if name.upper() == "INBOX" else name
        done = "OK done"
        if verb == "CAPABILITY":
            say(f"* CAPABILITY {can}")
        elif verb == "AUTHENTICATE":
            if len(rest) < 2:
                say("+ ")
                await w.drain()
                await r.readline()
        elif verb == "NAMESPACE":
            say('* NAMESPACE (("" "/")) NIL NIL')
        elif verb in ("LIST", "LSUB"):
            pattern = rest[1] if len(rest) > 1 and isinstance(rest[1], str) else "*"
            if pattern == "":
                say(f'* {verb} (\\Noselect) "/" ""')
            else:
                wanted = re.compile(re.escape(rest[0] + pattern).replace("\\*", ".*").replace("%", "[^/]*") + "$", re.I)
                for n in boxes:
                    if wanted.match(n):
                        say(f'* {verb} (\\HasNoChildren) "/" "{n}"')
        elif verb == "CREATE":
            boxes.setdefault(name, Box())
        elif verb == "STATUS":
            b = boxes.get(name)
            if b:
                have = {"MESSAGES": len(b.mails), "RECENT": 0, "UIDNEXT": b.next, "UIDVALIDITY": 1, "UNSEEN": sum("\\Seen" not in m["flags"] for m in b.mails)}
                say(f'* STATUS "{name}" ({" ".join(f"{x.upper()} {have.get(x.upper(), 0)}" for x in rest[1])})')
            else:
                done = "NO there's no such mailbox"
        elif verb in ("SELECT", "EXAMINE"):
            box = boxes.get(name)
            if box:
                say(f"* {len(box.mails)} EXISTS")
                say("* 0 RECENT")
                say("* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)")
                say("* OK [PERMANENTFLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft \\*)] fine")
                say("* OK [UIDVALIDITY 1] fine")
                say(f"* OK [UIDNEXT {box.next}] fine")
                done = "OK [READ-WRITE] done" if verb == "SELECT" else "OK [READ-ONLY] done"
            else:
                done = "NO there's no such mailbox"
        elif verb in ("CLOSE", "UNSELECT", "EXPUNGE"):
            if box and verb != "UNSELECT":
                for i in reversed([i for i, m in enumerate(box.mails) if "\\Deleted" in m["flags"]]):
                    del box.mails[i]
                    if verb == "EXPUNGE":
                        say(f"* {i + 1} EXPUNGE")
            if verb != "EXPUNGE":
                box = None
        elif verb == "APPEND":
            b = boxes.setdefault(name, Box())
            b.add(rest[-1], [x for x in rest[1] if isinstance(x, str)] if len(rest) > 2 and isinstance(rest[1], list) else ())
            log(f"kept in {name}:\n" + rest[-1].decode("utf-8", "replace"))
            done = f"OK [APPENDUID 1 {b.next - 1}] done"
        elif verb == "SEARCH" and box is not None:
            all_ = [m["uid"] if by_uid else i + 1 for i, m in enumerate(box.mails)]
            words = [x for x in rest if isinstance(x, str)]
            if "UNSEEN" in (x.upper() for x in words):
                all_ = [m["uid"] if by_uid else i + 1 for i, m in enumerate(box.mails) if "\\Seen" not in m["flags"]]
            sets = [x for x in words if re.fullmatch(r"[\d:*,]+", x)]
            if sets:
                some = chosen(box, sets[0], "UID" in (x.upper() for x in words) or by_uid)
                all_ = [x for x in all_ if x in [box.mails[i]["uid"] if by_uid else i + 1 for i in some]]
            say("* SEARCH" + "".join(f" {x}" for x in all_))
        elif verb == "FETCH" and box is not None:
            items = rest[1] if isinstance(rest[1], list) else [rest[1]]
            items = {"ALL": ["FLAGS", "INTERNALDATE", "RFC822.SIZE", "ENVELOPE"], "FAST": ["FLAGS", "INTERNALDATE", "RFC822.SIZE"]}.get(str(items[0]).upper(), items)
            for i in chosen(box, rest[0], by_uid):
                say(fetched(box, i, items, by_uid))
        elif verb == "STORE" and box is not None:
            flags = set(rest[2] if isinstance(rest[2], list) else rest[2:])
            for i in chosen(box, rest[0], by_uid):
                m = box.mails[i]
                m["flags"] = m["flags"] | flags if rest[1][0] == "+" else m["flags"] - flags if rest[1][0] == "-" else flags
                if "SILENT" not in rest[1].upper():
                    say(fetched(box, i, ["FLAGS"], by_uid))
        elif verb in ("COPY", "MOVE") and box is not None:
            for i in chosen(box, rest[0], by_uid):
                boxes.setdefault(rest[1], Box()).add(box.mails[i]["raw"], box.mails[i]["flags"])
        elif verb == "IDLE":
            say("+ waiting")
            await w.drain()
            await r.readline()
        elif verb == "LOGOUT":
            say("* BYE")
        elif verb not in ("LOGIN", "NOOP", "CHECK", "SUBSCRIBE", "UNSUBSCRIBE", "ID"):
            done = "BAD I don't know that"
        say(f"{tag} {done}")
        await w.drain()
        if verb == "LOGOUT":
            break
    w.close()


async def smtp(r, w):
    def say(text):
        w.write((text + "\r\n").encode())

    say("220 hello")
    while line := await r.readline():
        line = line.decode("utf-8", "replace").rstrip("\r\n")
        verb = line[:4].upper()
        log("smtp", line if verb != "AUTH" else verb)
        if verb == "EHLO":
            say("250-hello")
            say("250-AUTH PLAIN LOGIN")
            say("250-8BITMIME")
            say("250 SIZE 50000000")
        elif verb == "AUTH":
            words = line.split()
            if words[1].upper() == "PLAIN" and len(words) < 3:
                say("334 ")
                await r.readline()
            elif words[1].upper() == "LOGIN":
                for ask in ("Username:", "Password:")[len(words) - 2:]:
                    say("334 " + base64.b64encode(ask.encode()).decode())
                    await w.drain()
                    await r.readline()
            say("235 fine")
        elif verb == "DATA":
            say("354 go on")
            await w.drain()
            mail = []
            while (x := await r.readline()) not in (b".\r\n", b""):
                mail.append(x[1:] if x.startswith(b"..") else x)
            log("SENT:\n" + b"".join(mail).decode("utf-8", "replace"))
            say("250 fine")
        elif verb == "QUIT":
            say("221 bye")
            await w.drain()
            break
        else:
            say("250 fine")
        await w.drain()
    w.close()


async def main():
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(CERT, KEY)
    a = await asyncio.start_server(imap, "127.0.0.1", IMAP, ssl=tls, limit=1 << 24)
    b = await asyncio.start_server(smtp, "127.0.0.1", SMTP, ssl=tls, limit=1 << 24)
    log("ready")
    async with a, b:
        await asyncio.gather(a.serve_forever(), b.serve_forever())


asyncio.run(main())
