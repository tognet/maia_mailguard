#!/bin/sh
# Scratch probe: the installer's mailbox functions (installer-lib.sh) on this
# system: Postfix delivering to Maildir with port 587, and Dovecot, then
# logins over IMAP, POP3 and SMTP AUTH.
set -u
os=$(uname -s)
case "$os" in
Linux) lib=linux ;;
FreeBSD) lib=freebsd ;;
OpenBSD) lib=openbsd ;;
NetBSD) lib=netbsd ;;
esac
. ./$lib/scripts/installer-lib.sh
[ "$os" = NetBSD ] && . ./netbsd/scripts/packages-lib.sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/pkg/sbin:/usr/pkg/bin:$PATH
printf 'HOST=mx\nFQDN=mx.maia.test\nDOMAIN=maia.test\nDBSERVER=localhost\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=x\nWEBSRV=mx.maia.test\nDB_INSTALL\nDELIVERY=local\n' >installer.tmpl
stage "postfix"
case "$os" in
Linux)
  . /etc/os-release
  if command -v apt-get >/dev/null; then export DEBIAN_FRONTEND=noninteractive; apt-get update -q >/dev/null; apt-get install -y -q postfix openssl python3 >/dev/null 2>&1
  elif command -v dnf >/dev/null; then dnf -y -q install postfix openssl python3 procps-ng >/dev/null 2>&1
  else pacman -Syu --noconfirm --needed postfix openssl python >/dev/null 2>&1; fi
  ;;
FreeBSD) pkg install -y postfix >/dev/null 2>&1; postalias /etc/aliases ;;
OpenBSD) pkg_add -I postfix--%stable >/dev/null 2>&1; /usr/local/sbin/postfix-enable >/dev/null; rcctl stop smtpd >/dev/null 2>&1 ;;
NetBSD) pkgin_all postfix >/dev/null; /usr/sbin/postfix stop >/dev/null 2>&1; cat /usr/pkg/share/examples/postfix/mailer.conf >/etc/mailer.conf ;;
esac
pc=postconf
command -v postconf; postconf -h mail_version
postconf -e "myhostname=mx.maia.test" "mydomain=maia.test" 'mydestination=$myhostname, localhost, maia.test' inet_interfaces=all
[ -f "$(postconf -h config_directory)/aliases" ] || true
newaliases 2>/dev/null || postalias /etc/aliases 2>/dev/null
tls_setup
pf_mailboxes postconf "$(postconf -h config_directory)/master.cf"
dovecot_install >/tmp/dv-install.log 2>&1 || tail -5 /tmp/dv-install.log
dovecot --version
dovecot_setup postconf
echo "----- doveconf -n"; doveconf -n 2>&1 | head -60
echo "----- pam services"; ls /etc/pam.d 2>/dev/null | grep -E '^(dovecot|imap|pop|smtp|login|other|system-auth)' | tr '\n' ' '; echo
# the probe's own logs: no syslog in the containers
postconf maillog_file=/var/log/postfix-probe.log
echo "log_path = /var/log/dovecot-probe.log" >>"$(dovecot_conf_dir)/dovecot.conf"
echo "----- start"
# a bare container: no systemd-tmpfiles has made Postfix's queue folder
# (Fedora and EL10), nor has Postfix started yet; mailboxes_setup's check
[ -d /var/spool/postfix ] || { systemd-tmpfiles --create 2>/dev/null; mkdir -p /var/spool/postfix; }
[ -d "$(postconf -h queue_directory)/private" ] || "$(postconf -h command_directory)/postfix" check
# (to files: the daemons keep what they were started with open, and $(...)
# would wait for them)
if [ "$os" = Linux ]; then dovecot </dev/null >/tmp/dv-start.log 2>&1; echo "dovecot: exit $?"; cat /tmp/dv-start.log; postfix start </dev/null >/tmp/pf-start.log 2>&1; echo "postfix: exit $?"; cat /tmp/pf-start.log; else dovecot_start; postfix start 2>&1 || postfix reload; fi
sleep 3
ls -l "$(postconf -h queue_directory)/private/auth"
echo "----- account"
case "$os" in
Linux) useradd -m -s /sbin/nologin tester 2>&1; echo 'tester:Tester-pass-1' | chpasswd ;;
FreeBSD) pw useradd tester -m -s /usr/sbin/nologin; echo 'Tester-pass-1' | pw usermod tester -h 0 ;;
OpenBSD) useradd -m -s /sbin/nologin tester; usermod -p "$(encrypt 'Tester-pass-1')" tester ;;
NetBSD) useradd -m -s /sbin/nologin tester; usermod -p "$(pwhash 'Tester-pass-1')" tester ;;
esac
id tester
echo "----- logins"
PY=$(command -v python3 || command -v python3.13 || command -v python3.12 || ls /usr/pkg/bin/python3* /usr/local/bin/python3* 2>/dev/null | head -1)
$PY - <<'PYEOF' 2>&1 | tee /tmp/logins.out
import smtplib, imaplib, poplib, ssl, time, glob, os
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
def t(name, f):
    try: print("OK  ", name, f())
    except Exception as e: print("FAIL", name, repr(e)[:160])
t("smtp 25 to tester", lambda: (smtplib.SMTP("127.0.0.1", 25).sendmail("a@example.org", ["tester@maia.test"], "Subject: p25\r\n\r\nhi\r\n")))
def sub():
    s = smtplib.SMTP("127.0.0.1", 587); s.starttls(context=ctx); s.login("tester", "Tester-pass-1")
    s.sendmail("tester@maia.test", ["tester@maia.test"], "Subject: p587\r\n\r\nhi\r\n"); s.quit(); return "sent"
t("submission login", sub)
time.sleep(4)
home = os.path.expanduser("~tester")
t("maildir", lambda: len(glob.glob(home + "/Maildir/new/*")))
def imap():
    m = imaplib.IMAP4("127.0.0.1", 143); m.starttls(ssl_context=ctx); r = m.login("tester", "Tester-pass-1"); n = m.select("INBOX"); m.logout(); return (r[0], n)
t("imap starttls", imap)
def imaps():
    m = imaplib.IMAP4_SSL("127.0.0.1", 993, ssl_context=ctx); r = m.login("tester", "Tester-pass-1"); m.logout(); return r[0]
t("imaps", imaps)
def pop():
    p = poplib.POP3("127.0.0.1", 110); p.stls(context=ctx); p.user("tester"); r = p.pass_("Tester-pass-1"); s = p.stat(); p.quit(); return (r[:12], s)
t("pop3 stls", pop)
def wrong():
    m = imaplib.IMAP4("127.0.0.1", 143); m.starttls(ssl_context=ctx)
    try: m.login("tester", "wrong"); return "ACCEPTED (bad)"
    except imaplib.IMAP4.error as e: return "refused " + str(e)[:40]
t("wrong password", wrong)
PYEOF
echo "----- logs"
for f in /var/log/maillog /var/log/mail.log; do [ -f $f ] && grep -i -E 'dovecot|warning|error|fatal' $f | tail -15; done
journalctl -q -n 1 >/dev/null 2>&1 || true
doveadm log errors 2>/dev/null | tail -10
for f in /var/log/postfix-probe.log /var/log/dovecot-probe.log; do [ -f $f ] && { echo "--- $f"; tail -n 25 $f; }; done
if grep -q '^FAIL' /tmp/logins.out; then echo "probe: some checks failed"; exit 1; fi
