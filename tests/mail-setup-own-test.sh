#!/bin/sh
# A mail setup of the host's own, and the installer's Postfix step over it
# (mailboxes_setup, mail_setup_found in installer-lib.sh), on a host with
# mailboxes set up by the installer already (DELIVERY=local). Run as root,
# from the top of the source tree, where the installer ran (its
# installer.tmpl is read and changed back), by the Linux and FreeBSD install
# tests:
#
#   sh tests/mail-setup-own-test.sh
#
# The host is given a setup of its own: a dovecot.conf that Maia's installer
# did not write, a TLS certificate of its own in main.cf, delivery through
# procmail, and a submission service of its own in master.cf. Then the
# Postfix step runs twice:
#
#   1. as installer.tmpl has it (no MAIL_SETUP, so keep): each of them is
#      kept as it is, Dovecot's configuration not touched;
#   2. with MAIL_SETUP=replace: each is moved aside (-save-<number>, the
#      submission service commented out), and Maia's set up in its place.
#
# The host is Maia's again afterwards. Each check prints "ok   - ..." or
# "FAIL - ..."; the exit status is the number of failed checks.
set -u
case "$(uname -s)" in
Linux) lib=linux; step="bash linux/scripts/postfix-setup.sh" ;;
FreeBSD) lib=freebsd; step="sh freebsd/scripts/postfix-setup.sh" ;;
*) echo "FAIL - only Linux and FreeBSD have the installer's Postfix step by itself"; exit 1 ;;
esac
. "./$lib/scripts/installer-lib.sh"
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }

pc=$(pf_postconf_path)
pf_dir=$($pc -h config_directory)
mcf=$pf_dir/master.cf
dv=$(dovecot_conf_dir)/dovecot.conf
maia_crt=$(maia_conf_dir)/tls/mail.crt
procmail=/usr/bin/procmail
[ "$lib" = freebsd ] && procmail=/usr/local/bin/procmail
dovecot_runs() {
  if [ "$lib" = freebsd ]; then service dovecot status >/dev/null 2>&1; else systemctl is-active -q dovecot; fi
}
found=$(mail_setup_found "$pc")
if [ -z "$found" ]; then
  ok "Maia's own mail setup is not taken for the host's own"
else
  fail "Maia's own mail setup is taken for the host's own: $found"
fi

# the host's own setup
{ echo "# this host's own Dovecot configuration (a test)"; grep -v '^#' "$dv"; } >/tmp/own-dovecot.conf
cat /tmp/own-dovecot.conf >"$dv"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=own.$(tmpl FQDN)" \
  -keyout /etc/ssl/own-test.key -out /etc/ssl/own-test.crt >/dev/null 2>&1
chmod 600 /etc/ssl/own-test.key
$pc -e "smtpd_tls_cert_file = /etc/ssl/own-test.crt" "smtpd_tls_key_file = /etc/ssl/own-test.key" \
  "mailbox_command = $procmail -a \"\$EXTENSION\""
awk '/^# begin maia submission/ { s = 1 } !s { print } /^# end maia submission/ { s = 0 }' "$mcf" >/tmp/own-master.cf
cat >>/tmp/own-master.cf <<'OWN'
submission inet n       -       n       -       -       smtpd
  -o syslog_name=postfix/own-submission
  -o smtpd_tls_security_level=encrypt
465        inet n       -       n       -       -       smtpd
  -o syslog_name=postfix/own-submissions
  -o smtpd_tls_wrappermode=yes
OWN
cat /tmp/own-master.cf >"$mcf"
found=$(mail_setup_found "$pc")
if [ "$(echo "$found" | grep -c .)" = 4 ]; then
  ok "the host's own setup is found: its dovecot.conf, certificate, delivery and submission service"
else
  fail "the host's own setup, as found: $found"
fi

# 1. kept, as installer.tmpl has no MAIL_SETUP
$step </dev/null >/tmp/own-keep.log 2>&1 || fail "the Postfix step, with the host's own setup: $(grep -E '^(warning|error): ' /tmp/own-keep.log | head -n 3)"
grep -q "This host's own mail setup is kept" /tmp/own-keep.log \
  && ok "the Postfix step says it keeps the host's own setup" || fail "the Postfix step does not say it keeps the host's own setup"
cmp -s "$dv" /tmp/own-dovecot.conf && ok "its dovecot.conf is kept as it is" || fail "its dovecot.conf was changed"
[ "$($pc -h smtpd_tls_cert_file)" = /etc/ssl/own-test.crt ] && [ "$($pc -h smtpd_tls_key_file)" = /etc/ssl/own-test.key ] \
  && ok "its certificate is kept in main.cf" || fail "its certificate in main.cf: $($pc -h smtpd_tls_cert_file)"
case "$($pc -h mailbox_command)" in
"$procmail "*) ok "its delivery through procmail is kept" ;;
*) fail "its delivery: mailbox_command = $($pc -h mailbox_command)" ;;
esac
grep -q '^submission inet' "$mcf" && grep -q 'own-submission$' "$mcf" && [ "$(grep -c '^465 ' "$mcf")" = 1 ] && ! grep -q '^# begin maia submission' "$mcf" \
  && ok "its submission service is kept, and Maia's is not added" || fail "master.cf's submission services were changed"

# 2. moved aside, with MAIL_SETUP=replace
echo "MAIL_SETUP=replace" >>installer.tmpl
$step </dev/null >/tmp/own-replace.log 2>&1 || fail "the Postfix step, MAIL_SETUP=replace: $(grep -E '^(warning|error): ' /tmp/own-replace.log | head -n 3)"
sed '/^MAIL_SETUP=/d' installer.tmpl >installer.tmpl.own-test && cat installer.tmpl.own-test >installer.tmpl
rm -f installer.tmpl.own-test
grep -q "This host's own mail setup is moved aside" /tmp/own-replace.log \
  && ok "the Postfix step says it moves the host's own setup aside" || fail "the Postfix step does not say it moves it aside"
head -n 1 "$dv" | grep -q "^# Written by Maia's installer" && ok "dovecot.conf is Maia's" || fail "dovecot.conf is not Maia's"
saved=$(grep -l "this host's own Dovecot configuration" "$dv"-save-* 2>/dev/null | head -n 1)
[ -n "$saved" ] && ok "the host's own dovecot.conf is kept beside it: $saved" || fail "the host's own dovecot.conf is not kept beside it"
[ "$($pc -h smtpd_tls_cert_file)" = "$maia_crt" ] && ok "Postfix's certificate is Maia's, $maia_crt" \
  || fail "Postfix's certificate: $($pc -h smtpd_tls_cert_file)"
[ -z "$($pc -h mailbox_command)" ] && [ "$($pc -h home_mailbox)" = Maildir/ ] \
  && ok "Postfix delivers to ~/Maildir" || fail "Postfix's delivery: mailbox_command = $($pc -h mailbox_command)"
grep -q '^#submission inet' "$mcf" && grep -q '^#465 ' "$mcf" && [ "$(grep -c '^465 ' "$mcf")" = 1 ] && grep -q '^#.*own-submission' "$mcf" && grep -q '^# begin maia submission' "$mcf" \
  && ok "its submission service is commented out, and Maia's added" || fail "master.cf's submission services are not as they should be"
saved=$(grep -l 'own-submission' "$mcf"-save-* 2>/dev/null | head -n 1)
[ -n "$saved" ] && ok "master.cf as it was is kept beside it: $saved" || fail "master.cf as it was is not kept beside it"
found=$(mail_setup_found "$pc")
[ -z "$found" ] && ok "nothing of the host's own is left" || fail "left of the host's own: $found"
got=$("$($pc -h command_directory)/postfix" check 2>&1)
[ -z "$got" ] && ok "postfix check has nothing to say" || fail "postfix check: $got"
dovecot_runs && ok "Dovecot runs" || fail "Dovecot does not run"
rm -f /etc/ssl/own-test.crt /etc/ssl/own-test.key
"$($pc -h command_directory)/postfix" reload >/dev/null 2>&1
exit "$failures"
