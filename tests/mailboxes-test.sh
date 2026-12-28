#!/bin/sh
# Mailboxes on this host (DELIVERY=local), once installed: the certificate,
# Postfix's delivery to ~/Maildir and its submission port, Dovecot, and
# what the mail programs can do (tests/mail-logins.py). Run as root, from
# the top of the source tree, where the installer ran (its installer.tmpl is
# read), by the install tests:
#
#   sh tests/mailboxes-test.sh DOMAIN WEB_URL PYTHON
#
# The account tester has to be there already: it is given a password here.
# Each check prints "ok   - ..." or "FAIL - ..."; the exit status is the
# number of failed checks.
set -u
domain=$1
web_url=$2
python=$3

case "$(uname -s)" in
Linux) lib=linux ;;
FreeBSD) lib=freebsd ;;
OpenBSD) lib=openbsd ;;
NetBSD) lib=netbsd ;;
esac
# the installer's own paths: tls_cert, tls_key, dovecot_conf_dir
. "./$lib/scripts/installer-lib.sh"
[ "$lib" = netbsd ] && PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }

# mode_owner FILE: its mode and owner, as "644 root"
mode_owner() {
    perl -e '@s = stat($ARGV[0]) or exit 1; printf "%o %s\n", $s[2] & 07777, scalar getpwuid($s[4])' "$1" 2>/dev/null
}

# the certificate and its key, signed by the host itself in the tests
crt=$(tls_cert)
key=$(tls_key)
got=$(mode_owner "$crt")
if [ "$got" = "644 root" ]; then ok "the certificate $crt is there, root's, mode 644"; else fail "the certificate $crt is '$got'"; fi
got=$(mode_owner "$key")
if [ "$got" = "600 root" ]; then ok "its key $key is root's, mode 600"; else fail "the key $key is '$got', not '600 root'"; fi
if tls_self_signed; then ok "it signs itself, for $(tmpl FQDN)"; else fail "it is not a certificate that signs itself"; fi

# Postfix
got=$(postconf -h home_mailbox)
if [ "$got" = Maildir/ ]; then ok "Postfix delivers to ~/Maildir (home_mailbox)"; else fail "home_mailbox is '$got'"; fi
got=$(postconf -h smtpd_tls_cert_file)
if [ "$got" = "$crt" ]; then ok "Postfix offers TLS with $crt"; else fail "smtpd_tls_cert_file is '$got'"; fi
if grep -q '^submission[[:space:]]' "$(postconf -h config_directory)/master.cf"; then
    ok "master.cf has the submission service, port 587"
else
    fail "master.cf has no submission service"
fi
if grep -q '^465[[:space:]]' "$(postconf -h config_directory)/master.cf"; then
    ok "and the one on port 465, with TLS from the start"
else
    fail "master.cf has no service on port 465"
fi
got=$(postfix check 2>&1)
if [ -z "$got" ]; then ok "postfix check has nothing to say"; else fail "postfix check: $got"; fi

# Dovecot
if pgrep -x dovecot >/dev/null 2>&1 || pgrep dovecot >/dev/null 2>&1; then ok "Dovecot runs"; else fail "Dovecot does not run"; fi
got=$(doveconf -n 2>&1 >/dev/null)
if [ -z "$got" ]; then ok "doveconf -n has nothing to warn of"; else fail "doveconf -n: $got"; fi
case "$(dovecot --version)" in
2.3*|2.2*) got=$(doveconf -h disable_plaintext_auth 2>&1); want=yes; setting=disable_plaintext_auth ;;
*) got=$(doveconf -h auth_allow_cleartext 2>&1); want=no; setting=auth_allow_cleartext ;;
esac
if [ "$got" = "$want" ]; then
    ok "Dovecot takes no password without TLS but from this host ($setting = $want)"
else
    fail "Dovecot's $setting is '$got', not $want"
fi
echo "Dovecot $(dovecot --version), $(dovecot_conf_dir)/dovecot.conf:"
doveconf -n 2>/dev/null | grep -v '^#' | sed 's/^/    /' | head -n 40

# the account tester, with a password, as an administrator would add one
password=Maia-test-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
case "$lib" in
linux) echo "tester:$password" | chpasswd ;;
freebsd) echo "$password" | pw usermod tester -h 0 ;;
openbsd) usermod -p "$(encrypt "$password")" tester ;;
netbsd) usermod -p "$(pwhash "$password")" tester ;;
esac || fail "tester's password could not be set"

# what the mail programs can do
"$python" tests/mail-logins.py "$domain" tester "$password" "$web_url"
failures=$((failures + $?))

# the account that the login made: named with the whole address
if [ "$web_url" != - ]; then
    conf=$(maia_conf_dir)/maia.conf
    got=$(perl -MDBI -e 'our ($dsn, $username, $password); do $ARGV[0]; my $d = DBI->connect($dsn, $username, $password) or exit 1;
        print join(" ", map { $_->[0] } @{$d->selectall_arrayref("SELECT user_name FROM maia_users WHERE user_name LIKE ? ORDER BY id", undef, "tester%")})' "$conf" 2>&1)
    if [ "$got" = "tester@$domain" ]; then ok "Maia names the account tester@$domain, with the whole address"; else fail "Maia's accounts of tester are '$got', not tester@$domain"; fi
    got=$(sed -n -e 's/^\$auth_method *= *//p' -e 's/^\$address_rewriting_type *= *//p' "$conf" | tr -d "\n';\"")
    if [ "$got" = 4imap ]; then ok "maia.conf goes by it too"; else fail "maia.conf's \$address_rewriting_type and \$auth_method: '$got'"; fi
fi

# the messages sent through ports 465 and 587, in the mailbox
home=$(getent passwd tester 2>/dev/null | cut -d: -f6)
[ -n "$home" ] || home=$(grep '^tester:' /etc/passwd | cut -d: -f6)
n=0
while [ "$n" -lt 120 ]; do
    grep -l -s '^Subject: Maia submission test' "$home"/Maildir/new/* "$home"/Maildir/cur/* >/dev/null 2>&1 \
        && grep -l -s '^Subject: Maia submissions test' "$home"/Maildir/new/* "$home"/Maildir/cur/* >/dev/null 2>&1 && break
    sleep 1
    n=$((n + 1))
done
if [ "$n" -lt 120 ]; then
    ok "the messages sent through ports 587 and 465 are in $home/Maildir"
else
    fail "the messages sent through ports 587 and 465 are not in $home/Maildir: $(grep -h -s '^Subject:' "$home"/Maildir/new/* "$home"/Maildir/cur/* | tr '\n' ' ')"
fi
exit "$failures"
