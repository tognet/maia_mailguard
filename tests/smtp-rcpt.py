#!/usr/bin/env python3
"""Asks Postfix on 127.0.0.1:25 whether it takes mail for an address from a
client on another network, and prints its answer to RCPT TO: the code and
the text.

    smtp-rcpt.py ADDRESS

From this host, Postfix takes mail for any address: the host is in
mynetworks, and may relay. XCLIENT makes the session one from 192.0.2.10
instead, an address of no network of Postfix's, so that the answer is the
one an outside mail server gets. Postfix allows XCLIENT only from the hosts
in smtpd_authorized_xclient_hosts: the test sets it to 127.0.0.1 for the
while. Exit status: 0 with an answer, 1 without one."""
import smtplib
import sys

try:
    s = smtplib.SMTP("127.0.0.1", 25, local_hostname="client.example", timeout=60)
    s.ehlo()
    code, msg = s.docmd("XCLIENT", "ADDR=192.0.2.10 NAME=[UNAVAILABLE]")
    if code != 220:
        print("XCLIENT refused: %d %s" % (code, msg.decode(errors="replace")))
        sys.exit(1)
    s.ehlo()
    s.mail("sender@example.org")
    code, msg = s.rcpt(sys.argv[1])
    print("%d %s" % (code, msg.decode(errors="replace")))
    s.quit()
except (OSError, smtplib.SMTPException) as e:
    print("no answer: %s" % e)
    sys.exit(1)
