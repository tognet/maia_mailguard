#!/bin/sh
# https-test.sh: HTTPS for the web interface, as the installer set it up
# (frontend/https.sh). The install tests of every system run it, as root, from
# the top of the source tree, on a host with the web interface:
#
#   sh tests/https-test.sh [LOG]
#
# LOG is the installer's output. It changes the web server's settings on the
# way (a certificate of a name of its own, the way on from http, settings of the
# site's own on port 443, settings that do not work), and puts all back.
# It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
t_ok()   { echo "ok   - $*"; }
t_fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
case "$(uname -s)" in FreeBSD) lib=freebsd ;; OpenBSD) lib=openbsd ;; NetBSD) lib=netbsd; PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH ;; *) lib=linux ;; esac
UNATTENDED=1
. "./$lib/scripts/installer-lib.sh"
. ./frontend/firewall.sh
. ./frontend/https.sh
https_paths
name=$(tmpl WEBSRV); [ -n "$name" ] || name=$(tmpl FQDN)
work=$(mktemp -d /tmp/https-test.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' EXIT
# get URL: its status, and where it sends on to; the page is in $work/page
# (with Python, which has TLS on every host that is tested: Perl's own needs
# modules that a host with the web interface alone does not have)
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v config | head -n 1)
get() {
    "$python" -c '
import http.client, ssl, sys, urllib.parse
u = urllib.parse.urlsplit(sys.argv[1])
try:
    if u.scheme == "https":
        c = ssl.create_default_context(); c.check_hostname = False; c.verify_mode = ssl.CERT_NONE
        h = http.client.HTTPSConnection(u.hostname, 443, timeout=60, context=c)
    else:
        h = http.client.HTTPConnection(u.hostname, 80, timeout=60)
    h.request("GET", u.path + ("?" + u.query if u.query else ""))
    r = h.getresponse(); body = r.read()
    print(r.status, r.getheader("Location") or "")
except Exception as e:
    body = b""
    print("nothing:", e)
open(sys.argv[2], "wb").write(body)' "$1" "$work/page"
}
page() { # URL WHAT
    got=$(get "$1")
    case "$got" in "200 "*) grep -q -e 'id="loginform"' -e 'action="xlogin\.php"' "$work/page" && { t_ok "$2"; return 0; } ;; esac
    t_fail "$2: $1 answers $got: $(tr '\n' ' ' <"$work/page" | cut -c1-200)"
}
shown_cert() { openssl s_client -connect 127.0.0.1:443 -servername "$name" </dev/null 2>/dev/null | openssl x509 -noout -fingerprint 2>/dev/null; }
file_cert() { openssl x509 -noout -fingerprint -in "$1" 2>/dev/null; }

if [ -n "${1:-}" ]; then
    grep -q "^ok: https://$name/maia/ is there, beside http" "$1" && t_ok "the installer says that it set HTTPS up" \
        || { t_fail "the installer does not say that it set HTTPS up:"; sed -n '/^==> HTTPS for the web/,/^==> /p' "$1" | head -n 20; }
    grep -q "https://$name/maia/login.php?super=register" "$1" && ! grep -q "[^s]://$name/maia/login.php" "$1" \
        && t_ok "and its last words send the administrator to https" || t_fail "its last words do not send the administrator to https: $(grep -m 3 "://$name/maia/" "$1")"
fi
page https://localhost/maia/login.php "the login page, with https"
page http://localhost/maia/login.php "and with http"
crt=$(tls_cert)
[ -n "$(shown_cert)" ] && [ "$(shown_cert)" = "$(file_cert "$crt")" ] && t_ok "the certificate is $crt" || t_fail "the web server does not show $crt: $(shown_cert)"
if tls_self_signed; then
    openssl x509 -noout -text -in "$crt" | grep -q "DNS:$name" && t_ok "it is for $name" || t_fail "it is not for $name: $(openssl x509 -noout -text -in "$crt" | grep 'DNS:')"
fi
for v in 1 1_1; do
    openssl s_client "-tls$v" -connect 127.0.0.1:443 </dev/null 2>/dev/null | grep -q '^ *Cipher *: *[A-Z0-9]*-' && t_fail "it takes TLS $v" || t_ok "it takes no TLS $v"
done
https_ours && t_ok "its settings are in $https_file" || t_fail "$https_file is not there, or not Maia's"
case "$https_on" in debian) unit=apache2 ;; rhel | arch) unit=httpd ;; *) unit= ;; esac
if [ -n "$unit" ] && [ -d /run/systemd/system ]; then
    systemctl is-active -q "$unit" && t_ok "the web server runs as systemd's service $unit" || t_fail "the web server does not run as systemd's service $unit"
fi

# again: nothing is there twice
https_setup >"$work/again" 2>&1
[ "$https_is" = maia ] && t_ok "set up again, it is as it was" || { t_fail "set up again:"; cat "$work/again"; }
page https://localhost/maia/login.php "with the login page"

# another certificate, by installer.tmpl
# (not in /tmp, of which systemd gives the web server one of its own; and NetBSD
# has no configuration for openssl)
cp installer.tmpl "$work/tmpl"
other=$(maia_conf_dir)/https-test
mkdir -p "$other"
trap 'rm -rf "${work:?}" "${other:?}"' EXIT
printf '[req]\nprompt = no\ndistinguished_name = dn\n[dn]\nCN = another.example\n' >"$work/cnf"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config "$work/cnf" -keyout "$other/a.key" -out "$other/a.crt" >/dev/null 2>&1
printf 'TLS_CERT=%s\nTLS_KEY=%s\n' "$other/a.crt" "$other/a.key" >>installer.tmpl
own=$(pf_own_cert "$(pf_postconf_path)")
https_setup >"$work/other" 2>&1
if [ -n "$own" ]; then echo "(Postfix has a certificate of its own here: that is taken before another)"
elif [ "$(shown_cert)" = "$(file_cert "$other/a.crt")" ]; then t_ok "TLS_CERT and TLS_KEY in installer.tmpl are what it shows then"
else t_fail "TLS_CERT in installer.tmpl is not what it shows: $(cat "$work/other")"; fi
cat "$work/tmpl" >installer.tmpl
maia_tls_cert=; maia_tls_key=
https_setup >/dev/null 2>&1
[ "$(shown_cert)" = "$(file_cert "$crt")" ] && t_ok "and without them, Maia's again" || t_fail "Maia's certificate is not back: $(shown_cert)"

# everyone sent on to https: the lines that its settings have for that
cp "$https_file" "$work/https.conf"
if [ "$https_on" = openbsd ]; then
    cp /etc/httpd.conf "$work/httpd.conf"
    # (as the comment says: before the other locations of the server on port 80)
    sed -n 's/^#\(	.*\)/\1/p' "$https_file" >"$work/on"
    awk -v on="$work/on" '{ print } /listen on .*port 80/ && !d { d = 1; while ((getline l < on) > 0) print l }' "$work/httpd.conf" >/etc/httpd.conf
else
    sed -e '/^#<LocationMatch/,/^#<\/LocationMatch>/s/^#//' "$work/https.conf" >"$https_file"
fi
$https_test >"$work/test" 2>&1 && t_ok "with the way on from http, the settings are right" || { t_fail "with the way on from http, the settings are wrong:"; cat "$work/test"; }
https_go >/dev/null 2>&1 </dev/null; sleep 3
got=$(get "http://localhost/maia/login.php?super=register")
case "$got" in 301\ https://*/maia/login.php\?super=register) t_ok "http://localhost/maia/login.php?super=register goes on to ${got#* }" ;; *) t_fail "http is not sent on: $got" ;; esac
page https://localhost/maia/login.php "and https works then"
cat "$work/https.conf" >"$https_file"; [ ! -f "$work/httpd.conf" ] || cat "$work/httpd.conf" >/etc/httpd.conf
https_go >/dev/null 2>&1 </dev/null; sleep 3

# settings that do not work: the web interface goes on without HTTPS
https_conf_as_it_is=$(cat "$https_file")
( https_conf() { echo "$https_mark"; echo "ThisIsNoSetting on"; }; https_setup; echo "is $https_is, $web_scheme" ) >"$work/bad" 2>&1
grep -q '^is failed, http$' "$work/bad" && grep -q 'HTTPS could not be set up' "$work/bad" && [ -f "$https_file.failed" ] && [ ! -f "$https_file" ] \
    && t_ok "settings that the web server does not take are put away, and it is said" || { t_fail "settings that the web server does not take:"; cat "$work/bad"; }
rm -f "$https_file.failed"
# the same, where it is the certificate and the key that do not go together,
# which Apache finds out only when it starts: its reason is shown
openssl genrsa -out "$work/other.key" 2048 2>/dev/null
( https_conf() { printf '%s\n' "$https_conf_as_it_is" | sed "s|$(tls_key)|$work/other.key|"; }; https_setup; echo "is $https_is, $web_scheme" ) >"$work/bad" 2>&1
if grep -q '^is failed, http$' "$work/bad" && [ ! -f "$https_file" ] && { [ "$https_on" = openbsd ] || grep -q 'AH0[0-9]*: ' "$work/bad"; }; then
    t_ok "with a key that is not the certificate's, the web server's own reason is shown"
else t_fail "a key that is not the certificate's:"; cat "$work/bad"; fi
page http://localhost/maia/login.php "and http goes on"
rm -f "$https_file.failed"

# and where installer.tmpl names a key of another certificate, or a file that
# is no certificate: it is not tried, and what is wrong is said
for pair in "$crt $work/other.key" "$work/other.key $work/other.key"; do
    printf 'TLS_CERT=%s\nTLS_KEY=%s\n' "${pair% *}" "${pair#* }" >>installer.tmpl
    ( maia_tls_cert=; maia_tls_key=; pf_own_cert() { :; }; https_setup; echo "is $https_is, $web_scheme" ) >"$work/pair" 2>&1
    grep -q '^is failed, http$' "$work/pair" && grep -q -e 'is not the one of the certificate' -e 'is not a certificate that can be read' "$work/pair" \
        && t_ok "a wrong certificate or key is named: $(grep -m 1 'TLS_CERT and TLS_KEY' "$work/pair")" || { t_fail "a wrong certificate or key:"; cat "$work/pair"; }
    cat "$work/tmpl" >installer.tmpl
done

# settings of the site's own on port 443: left as they are
https_setup >/dev/null 2>&1
grep -v "^$https_mark" "$https_file" >"$work/own"; cat "$work/own" >"$https_file"
( https_setup; echo "is $https_is, $web_scheme" ) >"$work/kept" 2>&1
grep -q '^is own, https$' "$work/kept" && cmp -s "$work/own" "$https_file" && t_ok "a web server with HTTPS of its own is left as it is" || { t_fail "a web server with HTTPS of its own:"; cat "$work/kept"; }

# left out: WEB_HTTPS=no
https_off; https_go >/dev/null 2>&1 </dev/null; sleep 3
# (the RHEL family's mod_ssl has a site of its own there, with its own
# certificate: https_stock)
quiet() { if https_stock; then [ "$(shown_cert)" != "$(file_cert "$crt")" ]; else ! https_answers; fi; }
quiet && t_ok "taken away, there is nothing of it on port 443" || t_fail "port 443 answers with TLS without it"
echo WEB_HTTPS=no >>installer.tmpl
( https_setup; echo "is $https_is, $web_scheme" ) >"$work/no" 2>&1
grep -q '^is no, http$' "$work/no" && quiet && [ ! -f "$https_file" ] && t_ok "WEB_HTTPS=no leaves it out" || { t_fail "WEB_HTTPS=no:"; cat "$work/no"; }
cat "$work/tmpl" >installer.tmpl

# and as it was
https_setup >"$work/back" 2>&1
[ "$https_is" = maia ] && [ "$(cat "$https_file")" = "$https_conf_as_it_is" ] && t_ok "it is back as the installer had set it up" || { t_fail "it is not back:"; cat "$work/back"; }
page https://localhost/maia/login.php "with the login page"
page http://localhost/maia/login.php "and http"
exit "$failures"
