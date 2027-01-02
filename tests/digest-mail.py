#!/usr/bin/env python3
"""Checks a quarantine digest, for tests/digest.sh.

    digest-mail.py FILE user=ID [euid=ID] [for=RECIPIENT] [html=only]
                   summary=TEXT list="KIND|HEADING" item="ID|SUBJECT|SENDER|TIME|SCORE"...

The lists and the messages in them have to be in this order, and no others;
each message with its own links, which its token says. Says what is not so, and
exits with 1 then."""
import email, email.policy, html.parser, re, sys, urllib.parse

wrong = []


def want(what, is_, should):
    if is_ != should:
        wrong.append(f"{what}:\n    is   {is_!r}\n    not  {should!r}")


args = [a.split("=", 1) for a in sys.argv[2:]]
opt = {k: v for k, v in args if k not in ("list", "item")}
lists = []
for k, v in args:
    if k == "list":
        lists.append((*v.split("|"), []))
    elif k == "item":
        lists[-1][2].append(v.split("|"))
euid = opt.get("euid", opt["user"])
base = "https://mail.example.org/maia"


class Page(html.parser.HTMLParser):
    """the text, piece by piece, with the links in it, and whether what is
    opened is closed"""

    def __init__(self):
        super().__init__()
        self.text, self.open, self.href, self.quiet = [], [], None, 0

    def handle_starttag(self, tag, attrs):
        if tag in ("br", "meta"):
            return
        self.open.append(tag)
        if tag == "a":
            self.href = dict(attrs)["href"]
        if tag in ("style", "title"):
            self.quiet += 1

    def handle_endtag(self, tag):
        if not self.open or self.open[-1] != tag:
            wrong.append(f"</{tag}> in {self.open}")
            return
        self.open.pop()
        if tag == "a":
            self.href = None
        if tag in ("style", "title"):
            self.quiet -= 1

    def handle_data(self, data):
        data = " ".join(data.split())
        if data and not self.quiet:
            self.text.append((data, self.href))


def query(url):
    page, _, q = url.partition("?")
    return page, dict(urllib.parse.parse_qsl(q, keep_blank_values=True, strict_parsing=True))


raw = open(sys.argv[1], "rb").read()
if max(raw) > 127:
    wrong.append("it is not 7-bit")
if max(len(line) for line in raw.split(b"\r\n")) > 998:
    wrong.append("a line is longer than 998 characters")
mail = email.message_from_bytes(raw, policy=email.policy.default)
want("the subject", mail["Subject"], "Maia Mailguard Quarantine Digest")
parts = list(mail.walk())
if opt.get("html") == "only":
    want("the parts", [p.get_content_type() for p in parts], ["text/html"])
    plain = None
else:
    want("the parts", [p.get_content_type() for p in parts], ["multipart/alternative", "text/plain", "text/html"])
    plain = parts[1].get_content().replace("\r\n", "\n")
page = Page()
page.feed(parts[-1].get_content())
page.close()
want("what is left open", page.open, [])
text = page.text

# --- the HTML part, as a list of texts and links
account = {"id": opt["user"], "euid": euid}
code = query(next(u for t, u in text if t == "Log in"))[1].get("token", "")
if not re.fullmatch(r"[A-Z0-9]{64}", code):
    wrong.append(f"the login link's token: {code!r}")
kinds = {"report_" + kind: "true" for kind, _, _ in lists}


def token(n):
    return "token" + n.zfill(59)


def links(kind, n):
    act = {**account, "token": token(n), "user_token": code, "type": kind}
    see = {**account, "token": token(n), "user_token": code, "cache_type": kind, "mail_id": n}
    return see, act


shape, seen = [], []
should = [("Maia Mailguard", None), ("Log in", ("confirm.php", {**account, "token": code, "manage": "true"})),
          (opt["summary"], None), (f"For {opt.get('for', mail['X-Sink-Rcpt'])}. If a decision was wrong, use that message's button.", None)]
for kind, heading, items in lists:
    should += [(heading, None), (str(len(items)), None)]
    for n, subject, sender, time, score in items:
        see, act = links(kind, n)
        button, also = ("Report spam", "and block sender") if kind == "ham" else ("Release", "and allow sender")
        should += [(subject, ("viewer.php", see)), (sender, None), ("·", None)]
        should += [(f"{time} · score", None), (score, None)] if score else [(time, None)]
        should += [(button, ("rescue.php", act)), (also, ("rescue.php", {**act, "wblist": "true"}))]
should += [("Is everything else right?", None),
           ("This confirms all remaining messages, and clears them from your quarantine and your list of delivered mail.", None),
           ("Confirm the rest", ("confirm.php", {**account, "token": code, **kinds})),
           ("Held messages are deleted after 30 days. Questions? Write to", None),
           ("postmaster@example.org", "mailto:postmaster@example.org"), (".", None)]
for t, u in text:
    if u and not u.startswith("mailto:"):
        where, q = query(u)
        if not where.startswith(base + "/"):
            wrong.append(f"a link to {u}")
        # (when the digest was made)
        if where.endswith("/confirm.php") and not re.fullmatch(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d", q.pop("ts", "")):
            wrong.append(f"no time in {u}")
        u = (where[len(base) + 1:], q)
    seen.append((t, u))
for i, (a, b) in enumerate(zip(seen, should)):
    if a != b:
        want(f"the HTML part, text {i + 1}", a, b)
        break
want("how many texts the HTML part has", len(seen), len(should))

# --- the plain-text part: the same, one under the other
if plain is not None:
    lines = [line for line in plain.split("\n") if line]
    want("the first line", lines[0], "Maia Mailguard: " + opt["summary"])
    lines = lines[next(i for i, line in enumerate(lines) if line.startswith("====")):]
    should = []
    for kind, heading, items in lists:
        should.append(f"==== {heading}: {len(items)} ====")
        for n, subject, sender, time, score in items:
            see, act = links(kind, n)
            should += ["Subject:  " + subject, "From:     " + sender, "Received: " + time]
            should += ["Score:    " + score] if score else []
            should += ["Report spam:" if kind == "ham" else "Release:", ("rescue.php", act), "Read it:", ("viewer.php", see)]
    should += ["==== Is everything else right? ====", "This confirms all remaining messages, and clears them from your quarantine",
               "and your list of delivered mail:", ("confirm.php", {**account, "token": code, **kinds}),
               "Held messages are deleted after 30 days.", "Questions? Write to postmaster@example.org."]
    seen = []
    for line in lines:
        if line.startswith("https:"):
            where, q = query(line)
            q.pop("ts", "")
            line = (where[len(base) + 1:], q)
        seen.append(line)
    for i, (a, b) in enumerate(zip(seen, should)):
        if a != b:
            want(f"the plain-text part, line {i + 1}", a, b)
            break
    want("how many lines the plain-text part has", len(seen), len(should))

print("\n".join(wrong))
sys.exit(1 if wrong else 0)
