#!/bin/sh
# own-mail.sh: gives this host, before Maia, a mail setup of its own, as an
# administrator would have: Dovecot, a certificate, and a submission service
# in Postfix's master.cf. For the trials.
case "$(uname -s)" in
FreeBSD) lib=freebsd; pkg install -y postfix dovecot ;;
OpenBSD) lib=openbsd; pkg_add -I postfix--mysql%stable dovecot-- ;;
NetBSD) lib=netbsd; pkgin -y install postfix dovecot; for s in postfix dovecot; do install -m 555 /usr/pkg/share/examples/rc.d/$s /etc/rc.d/$s; done; PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH ;;
*) lib=linux
    if command -v apt-get >/dev/null 2>&1; then DEBIAN_FRONTEND=noninteractive apt-get install -y -q postfix dovecot-imapd dovecot-pop3d openssl
    elif command -v pacman >/dev/null 2>&1; then pacman -Sy --noconfirm --needed postfix dovecot openssl
    else yum install -y postfix dovecot openssl; fi ;;
esac >/tmp/own-mail.log 2>&1 || { tail -20 /tmp/own-mail.log; echo "the packages could not be installed"; }
. "./$lib/scripts/installer-lib.sh"
printf 'DOMAIN=maia.test\nFQDN=mx.maia.test\nMAILDOMAIN=maia.test\nDELIVERY=local\n' >installer.tmpl
pc=$(pf_postconf_path)
[ -n "$pc" ] || { echo "there is no postconf"; exit 1; }
mkdir -p /etc/ssl
printf '[req]\nprompt = no\ndistinguished_name = dn\n[dn]\nCN = own.maia.test\n' >/tmp/cnf
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config /tmp/cnf -keyout /etc/ssl/own.key -out /etc/ssl/own.crt >/dev/null 2>&1
chmod 600 /etc/ssl/own.key
tls_cert() { echo /etc/ssl/own.crt; }
tls_key() { echo /etc/ssl/own.key; }
rm -f "$(dovecot_conf_dir)/dovecot.conf"
dovecot_setup "$pc" || exit 1
dv=$(dovecot_conf_dir)/dovecot.conf
sed "1,/paths\\.\$/d" "$dv" >"$dv.own" && { echo "# this host's own"; cat "$dv.own"; } >"$dv" && rm -f "$dv.own"
$pc -e "smtpd_tls_cert_file = /etc/ssl/own.crt" "smtpd_tls_key_file = /etc/ssl/own.key" "home_mailbox = Maildir/"
mcf=$($pc -h config_directory)/master.cf
cat >>"$mcf" <<'OWN'
submission inet n       -       n       -       -       smtpd
  -o syslog_name=postfix/own-submission
  -o smtpd_tls_security_level=encrypt
  -o smtpd_sasl_auth_enable=yes
  -o smtpd_sasl_type=dovecot
  -o smtpd_sasl_path=private/auth
  -o smtpd_recipient_restrictions=permit_sasl_authenticated,reject
OWN
# (its socket for logins goes in a folder that Postfix makes as it starts)
if [ "$lib" = linux ]; then systemctl start postfix; else "$($pc -h command_directory)/postfix" start; fi >/dev/null 2>&1
dovecot_start
rm -f installer.tmpl
echo "found, as the installer looks for it:"
mail_setup_found "$pc"
[ -n "$(mail_setup_found "$pc")" ]
