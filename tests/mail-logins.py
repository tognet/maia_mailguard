#!/usr/bin/env python3
"""The mail programs' side of mailboxes on this host (DELIVERY=local): what
Postfix and Dovecot let an account do, and what they refuse.

    mail-logins.py DOMAIN USER PASSWORD WEB_URL

USER is a system account with PASSWORD, whose address is USER@DOMAIN.
WEB_URL is Maia's web interface (http://127.0.0.1/maia), whose logins
Dovecot checks too, or - where there is none. (Dovecot takes a password without TLS from this host
itself, by any of its addresses, and from no other: that is not tried
here, but its setting is, by tests/mailboxes-test.sh.)

Each check prints "ok   - ..." or "FAIL - ...". Ports 465 and 587 are tested last
with a message each to USER@DOMAIN, Subjects "Maia submissions test" and "Maia
submission test", which the caller looks for in the mailbox. Exit status: the number of failed checks.
"""
import http.client
import imaplib
import poplib
import smtplib
import ssl
import sys
import urllib.parse

domain, user, password, web_url = sys.argv[1:5]
mailbox = "%s@%s" % (user, domain)
failures = 0

# the certificate may sign itself: not checked here
ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE


def ok(text):
    print("ok   - " + text)


def fail(text):
    global failures
    failures += 1
    print("FAIL - " + text)


def check(text, f):
    """f returns None when all is well, or what went wrong"""
    try:
        wrong = f()
    except Exception as e:
        wrong = "%s: %s" % (type(e).__name__, e)
    if wrong:
        fail("%s: %s" % (text, str(wrong)[:200]))
    else:
        ok(text)


def unknown_refused():
    s = smtplib.SMTP("127.0.0.1", 25, timeout=60)
    s.ehlo()
    s.mail("sender@example.org")
    code, msg = s.rcpt("no-such-account@" + domain)
    s.quit()
    if code // 100 != 5:
        return "RCPT TO:<no-such-account@%s>: %d %s" % (domain, code, msg.decode(errors="replace"))


# port 465: TLS from the start
def submissions_sends():
    s = smtplib.SMTP_SSL("127.0.0.1", 465, context=ctx, timeout=60)
    s.login(user, password)
    s.sendmail(mailbox, [mailbox], "From: %s\r\nTo: %s\r\nSubject: Maia submissions test\r\n\r\n"
               "Sent through port 465, logged in.\r\n" % (mailbox, mailbox))
    s.quit()


def submissions_needs_login():
    s = smtplib.SMTP_SSL("127.0.0.1", 465, context=ctx, timeout=60)
    s.ehlo()
    s.mail(mailbox)
    code, msg = s.rcpt("someone@example.org")
    s.quit()
    if code // 100 == 2:
        return "RCPT TO:<someone@example.org> without a login: %d %s" % (code, msg.decode(errors="replace"))


def submissions_wrong_password():
    s = smtplib.SMTP_SSL("127.0.0.1", 465, context=ctx, timeout=60)
    try:
        s.login(user, password + "-wrong")
    except smtplib.SMTPAuthenticationError:
        s.quit()
        return None
    s.quit()
    return "a wrong password logged in"


def submission_needs_tls():
    s = smtplib.SMTP("127.0.0.1", 587, timeout=60)
    s.ehlo()
    if s.has_extn("auth"):
        return "AUTH is offered before STARTTLS"
    code, msg = s.mail("sender@example.org")
    s.quit()
    if code // 100 == 2:
        return "MAIL FROM taken without TLS"


def submission_needs_login():
    s = smtplib.SMTP("127.0.0.1", 587, timeout=60)
    s.starttls(context=ctx)
    s.ehlo()
    if not s.has_extn("auth"):
        return "no AUTH after STARTTLS"
    s.mail("sender@example.org")
    code, msg = s.rcpt("someone@example.com")
    s.quit()
    if code // 100 == 2:
        return "a recipient elsewhere taken without a login"


def submission_wrong_password():
    s = smtplib.SMTP("127.0.0.1", 587, timeout=60)
    s.starttls(context=ctx)
    try:
        s.login(user, password + "-wrong")
    except smtplib.SMTPAuthenticationError:
        s.quit()
        return None
    s.quit()
    return "a wrong password logged in"


def submission_sends():
    s = smtplib.SMTP("127.0.0.1", 587, timeout=60)
    s.starttls(context=ctx)
    s.login(user, password)
    s.sendmail(mailbox, [mailbox], "From: %s\r\nTo: %s\r\nSubject: Maia submission test\r\n\r\n"
               "Sent through port 587, logged in.\r\n" % (mailbox, mailbox))
    s.quit()


def imap_starttls():
    m = imaplib.IMAP4("127.0.0.1", 143, timeout=60)
    m.starttls(ssl_context=ctx)
    m.login(user, password)
    typ, data = m.select("INBOX")
    m.logout()
    if typ != "OK":
        return "INBOX: %s %s" % (typ, data)


def imaps():
    m = imaplib.IMAP4_SSL("127.0.0.1", 993, ssl_context=ctx, timeout=60)
    m.login(user, password)
    m.logout()


def imap_wrong_password():
    m = imaplib.IMAP4("127.0.0.1", 143, timeout=60)
    m.starttls(ssl_context=ctx)
    try:
        m.login(user, password + "-wrong")
    except imaplib.IMAP4.error:
        return None
    return "a wrong password logged in"


def pop3_stls():
    p = poplib.POP3("127.0.0.1", 110, timeout=60)
    p.stls(context=ctx)
    p.user(user)
    p.pass_(password)
    p.stat()
    p.quit()


def pop3s():
    p = poplib.POP3_SSL("127.0.0.1", 995, context=ctx, timeout=60)
    p.user(user)
    p.pass_(password)
    p.quit()


def imap_full_address():
    # the address, as mail programs often fill it in, in another case
    m = imaplib.IMAP4_SSL("127.0.0.1", 993, ssl_context=ctx, timeout=60)
    m.login(user.capitalize() + "@" + domain.upper(), password)
    typ, data = m.select("INBOX")
    m.logout()
    if typ != "OK":
        return "INBOX: %s %s" % (typ, data)


def pop3_full_address():
    p = poplib.POP3_SSL("127.0.0.1", 995, context=ctx, timeout=60)
    p.user(mailbox)
    p.pass_(password)
    p.stat()
    p.quit()


def submission_full_address():
    s = smtplib.SMTP("127.0.0.1", 587, timeout=60)
    s.starttls(context=ctx)
    s.login(mailbox, password)
    s.quit()


def other_domain_refused():
    m = imaplib.IMAP4_SSL("127.0.0.1", 993, ssl_context=ctx, timeout=60)
    try:
        m.login(user + "@not-maia.example", password)
    except imaplib.IMAP4.error:
        return None
    return "%s@not-maia.example logged in" % user


def web_login(web_url):
    url = urllib.parse.urlsplit(web_url)
    if url.scheme == "https":
        conn = http.client.HTTPSConnection(url.hostname, url.port or 443, timeout=60, context=ctx)
    else:
        conn = http.client.HTTPConnection(url.hostname, url.port or 80, timeout=60)
    body = urllib.parse.urlencode({"super": "", "offset": "0", "address": mailbox,
                                   "pwd": password, "submit": "Login"})
    conn.request("POST", url.path.rstrip("/") + "/xlogin.php", body,
                 {"Content-Type": "application/x-www-form-urlencoded"})
    r = conn.getresponse()
    location = r.getheader("Location") or ""
    r.read()
    conn.close()
    if r.status not in (301, 302, 303) or "index.php" not in location:
        return "%s/xlogin.php answered %d %s" % (web_url, r.status, location or "(no redirect)")


check("RCPT TO an account that is not there is refused", unknown_refused)
check("port 587 takes no login and no mail before STARTTLS", submission_needs_tls)
check("port 587 takes no mail for elsewhere without a login", submission_needs_login)
check("port 587 refuses a wrong password", submission_wrong_password)
check("IMAP on 143, after STARTTLS: %s logs in" % user, imap_starttls)
check("IMAP on 993 (TLS): %s logs in" % user, imaps)
check("IMAP refuses a wrong password", imap_wrong_password)
check("POP3 on 110, after STLS: %s logs in" % user, pop3_stls)
check("POP3 on 995 (TLS): %s logs in" % user, pop3s)
check("IMAP: the address, %s, logs in (in any case)" % (user.capitalize() + "@" + domain.upper()), imap_full_address)
check("POP3: the address, %s, logs in" % mailbox, pop3_full_address)
check("port 587: the address, %s, logs in" % mailbox, submission_full_address)
check("IMAP refuses %s@not-maia.example: no domain but %s is dropped" % (user, domain), other_domain_refused)
if web_url != "-":
    check("Maia's web interface: %s logs in with the mailbox's password" % mailbox, lambda: web_login(web_url))
    check("and over https", lambda: web_login(web_url.replace("http://", "https://")))
check("port 465 takes no mail for elsewhere without a login", submissions_needs_login)
check("port 465 refuses a wrong password", submissions_wrong_password)
check("port 465, logged in as %s: a message to %s is taken" % (user, mailbox), submissions_sends)
check("port 587, logged in as %s: a message to %s is taken" % (user, mailbox), submission_sends)
sys.exit(failures)
