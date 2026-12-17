#!/usr/bin/env python3
"""Scratch: sends a set of real-world-like messages through Postfix to maiad,
one at a time, and reports what Postfix's LMTP client logged for each
(sent, deferred, lost connection). Usage: lmtp-repro.py ROUND RECIPIENT"""
import io, os, random, smtplib, subprocess, sys, tarfile, time, zipfile
from email.message import EmailMessage
from email.headerregistry import Address

rnd = random.Random(42)
def blob(n):
    return bytes(rnd.getrandbits(8) for _ in range(n)) if n < 200000 else os.urandom(n)
def zipped(files):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files:
            z.writestr(name, data)
    return b.getvalue()
words = ("mail filter quarantine spam virus message server database account offer "
         "invoice shipment meeting report update security password unsubscribe").split()
def text(n):
    out, size = [], 0
    while size < n:
        w = rnd.choice(words); out.append(w); size += len(w) + 1
    return " ".join(out)
def wrapped(n):
    t = text(n).split()
    lines, line = [], []
    for w in t:
        line.append(w)
        if len(" ".join(line)) > 70:
            lines.append(" ".join(line)); line = []
    lines.append(" ".join(line))
    return "\n".join(lines) + "\n"

def base(subject, to):
    m = EmailMessage()
    m["From"] = "Sender <sender@example.net>"
    m["To"] = to
    m["Subject"] = subject
    m["Message-ID"] = "<%d.%d@example.net>" % (time.time() * 1000, rnd.randint(0, 10**9))
    return m

def messages(to, rnd_label):
    s = lambda k: "repro %s %s" % (rnd_label, k)
    m = base(s("plain"), to); m.set_content(wrapped(2000)); yield "plain", m
    m = base(s("utf8 Ünïcödé ✓ ✉"), to); m.set_content("Grüße aus Köln, ☃ ✓ — " + wrapped(5000), charset="utf-8", cte="8bit"); yield "utf8-8bit", m
    m = base(s("html newsletter"), to); m.set_content(wrapped(20000))
    html = "<html><body>" + "".join('<p><a href="http://example%d.com/track?id=%d">%s</a></p>' % (i % 40, i, text(200)) for i in range(600)) + "</body></html>"
    m.add_alternative(html, subtype="html"); yield "html-newsletter", m
    m = base(s("inline images"), to); m.set_content("see images")
    m.add_alternative("<html><body>" + "".join('<img src="cid:img%d">' % i for i in range(5)) + "</body></html>", subtype="html")
    for i in range(5):
        m.get_payload()[1].add_related(blob(300000), "image", "png", cid="<img%d>" % i)
    yield "inline-images", m
    m = base(s("pdf attachment"), to); m.set_content("attached"); m.add_attachment(b"%PDF-1.7\n" + blob(3000000), "application", "pdf", filename="report.pdf"); yield "pdf-3MB", m
    m = base(s("long line"), to); m.set_content(text(1500000).replace("\n", " "), cte="quoted-printable"); yield "long-line-qp", m
    inner = zipped([("a%d.txt" % i, wrapped(2000)) for i in range(5)])
    m = base(s("nested zip"), to); m.set_content("zip"); m.add_attachment(zipped([("inner.zip", inner), ("x.txt", "x")]), "application", "zip", filename="nested.zip"); yield "nested-zip", m
    m = base(s("docx like"), to); m.set_content("doc")
    m.add_attachment(zipped([("word/part%d.xml" % i, "<x>%s</x>" % text(500)) for i in range(500)]), "application", "vnd.openxmlformats-officedocument.wordprocessingml.document", filename="letter.docx"); yield "docx-500-entries", m
    tb = io.BytesIO()
    with tarfile.open(fileobj=tb, mode="w:gz") as t:
        for i in range(20):
            d = wrapped(10000).encode(); ti = tarfile.TarInfo("f%d.txt" % i); ti.size = len(d); t.addfile(ti, io.BytesIO(d))
    m = base(s("tar gz"), to); m.set_content("tar"); m.add_attachment(tb.getvalue(), "application", "gzip", filename="logs.tar.gz"); yield "tar-gz", m
    inner = base("inner 3", to); inner.set_content(wrapped(3000))
    for level in (2, 1):
        outer = base("inner %d" % level, to); outer.set_content("forwarded"); outer.add_attachment(inner); inner = outer
    m = base(s("forwarded nested"), to); m.set_content("fwd"); m.add_attachment(inner); yield "rfc822-nested", m
    m = base(s("many parts"), to); m.set_content("parts")
    for i in range(300):
        m.add_attachment(text(300).encode(), "application", "octet-stream", filename="p%d.bin" % i)
    yield "300-parts", m
    m = base(s("big attachment"), to); m.set_content("big"); m.add_attachment(blob(6000000), "application", "octet-stream", filename="big.bin"); yield "6MB-binary", m
    m = base(s("spammy urls"), to)
    m.set_content("Cheap meds, act now! " + " ".join("http://spam%d.example.biz/buy?x=%d" % (i, i) for i in range(150)) + "\n" + wrapped(3000)); yield "spammy-urls", m

EICAR = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
def sized(to, rnd_label, targets):
    for t in targets:
        m = base("repro %s %d bytes" % (rnd_label, t), to)
        m.set_content(wrapped(t - 1200), cte="7bit")
        if rnd_label.startswith("virus"):
            m.add_attachment(EICAR.encode(), "application", "octet-stream", filename="eicar.com")
        yield "%s-%d" % ("virus" if rnd_label.startswith("virus") else "text", t), m

def main():
    rnd_label, to = sys.argv[1], sys.argv[2]
    mode = sys.argv[3] if len(sys.argv) > 3 else "mix"
    log = "/var/log/maillog"
    results = []
    gen = messages(to, rnd_label) if mode == "mix" else \
        sized(to, rnd_label, [1000000, 15000000, 16000000, 16400000, 16600000, 16700000])
    for kind, msg in gen:
        data = msg.as_bytes()
        start = os.path.getsize(log)
        t0 = time.time()
        try:
            with smtplib.SMTP("127.0.0.1", 25, timeout=300) as smtp:
                smtp.ehlo("client.example.net")
                smtp.mail("sender@example.net", ["SIZE=%d" % len(data)] if "size" in smtp.esmtp_features else [])
                smtp.rcpt(to)
                code, resp = smtp.data(data)
            qid = resp.decode().split("queued as ")[-1].strip() if code == 250 else None
        except Exception as e:
            results.append((kind, len(data), "SMTP error: %s" % e)); print("%-18s %9d  %s" % results[-1], flush=True); continue
        if not qid:
            results.append((kind, len(data), "not queued: %s %s" % (code, resp))); print("%-18s %9d  %s" % results[-1], flush=True); continue
        status = "no LMTP result within 300 s"
        while time.time() - t0 < 300:
            with open(log, "rb") as f:
                f.seek(start)
                new = f.read().decode("utf-8", "replace")
            hits = [l for l in new.splitlines() if qid + ":" in l and "relay=127.0.0.1[127.0.0.1]:10024" in l]
            if hits:
                status = hits[0].split("status=", 1)[-1]
                break
            time.sleep(1)
        results.append((kind, len(data), "%s (%.0f s)" % (status, time.time() - t0)))
        print("%-18s %9d  %s" % results[-1], flush=True)
        ps = subprocess.run(["ps", "-axo", "pid,rss,vsz,command"], capture_output=True, text=True).stdout
        kids = [l.split()[:3] for l in ps.splitlines() if "maiad (ch" in l]
        print("    children (pid rss vsz, KB): %s" % "  ".join("/".join(k) for k in kids), flush=True)
    bad = [r for r in results if not r[2].startswith("sent")]
    print("ROUND %s: %d of %d not sent" % (rnd_label, len(bad), len(results)))

main()
