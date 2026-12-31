#!/bin/sh
# tests/import/ssh.sh
#
# ./install --import USER@HOST (frontend/import-ssh.sh), with an ssh server of
# this host's own as the old host, on a port of its own: accounts that become
# root with sudo, doas and su, with a password and without, with sh and csh; old
# hosts are folders (old-host.sh, ssh-server.sh). The way through ssh to an old
# database is in database-steps.sh.
#
# It makes accounts, writes sudo's and doas's settings and sets root's
# password: only on a host that is thrown away afterwards. Run as root, with
# MAIA_TEST_THROWAWAY=1, on Linux, FreeBSD, OpenBSD or NetBSD. It needs python3.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
failures=0
note() { printf '\n=== %s\n' "$*"; }
ok()   { printf 'ok   - %s\n' "$*"; }
fail() { printf 'FAIL - %s\n' "$*"; failures=$((failures + 1)); }
[ "${MAIA_TEST_THROWAWAY:-0}" = 1 ] || { echo "this is for a host that is thrown away afterwards (MAIA_TEST_THROWAWAY=1)" >&2; exit 2; }
work=$(mktemp -d /tmp/maia-ssh-test.XXXXXX) || exit 1
chmod 755 "$work"
stop_sshd() { :; }
at_end() { stop_sshd; rm -rf "${work:?}"; }
trap at_end 0
python=$(command -v python3 || ls /usr/pkg/bin/python3* /usr/local/bin/python3* 2>/dev/null | head -n 1)
case "$(uname -s)" in
FreeBSD) os=freebsd ;;
OpenBSD) os=openbsd ;;
NetBSD) os=netbsd ;;
*) os=linux ;;
esac
echo "$(uname -sr), $(ssh -V 2>&1)"

. "$top/tests/import/ssh-server.sh"

# --- the import
mkdir "$work/in" "$work/tmp"
for d in frontend linux freebsd openbsd netbsd upgrade maia_scripts maia-export files php maia_templates; do ln -s "$top/$d" "$work/in/$d"; done
cd "$work/in" || exit 1
TMPDIR=$work/tmp MAIA_IMPORT_HOME=$work/home/maia-import PATH=$PATH:/usr/local/sbin:/usr/sbin:$work/bin
export TMPDIR MAIA_IMPORT_HOME PATH
# (sudo may have started this)
unset SUDO_USER DOAS_USER
cat >fetch.sh <<'X'
. ./OS/scripts/installer-lib.sh
. ./frontend/import.sh
a_dump() { import_ssh_dump "$import_hosts"; }
trap import_done EXIT
if ! import_open "$1"; then fail "$problem"; exit 1; fi
import_use "${import_hosts%% *}"
echo "HOSTS: $import_hosts"
rm -rf got
cp -R "$import_in" got
if [ -n "${2:-}" ]; then "$2" || echo "PROBLEM: $problem"; fi
X
sed "s,/OS/,/$os/," fetch.sh >fetch.new && mv fetch.new fetch.sh
said() { tr '\r\n' '  ' <said | tr -s ' ' | grep -F -e "$1" >/dev/null; }
# nothing_left: on the old host, and in /tmp here
nothing_left() {
    sleep 1
    left=$(ls -d /tmp/maia-export.* /var/tmp/maia-export.* /tmp/maia-ssh.?????? "$work"/tmp/* 2>/dev/null)
    if [ -n "$left" ]; then fail "left behind: $left"; ls -lR $left | head -n 20; rm -rf $left; else ok "nothing is left on either host"; fi
}
keyed() { env SUDO_USER=new-admin "$@"; }

# (what is asked on the way: NetBSD's ssh takes a new host's key unasked)
if [ "$has_sudo" = 1 ]; then _su="sudo asks for the password of>assword=su-pw|"; else _su=; fi
if [ "$os" = netbsd ]; then _yes=; else _yes="(yes/no=yes|"; fi

note "an account with a password, csh, and sudo"
rm -rf got
if [ "$has_sudo" = 1 ]; then
    ON_TERMINAL_SECONDS=90 "$python" "$top/tests/on-terminal.py" "when:${_yes}password:=sudo-pw|sudo asks for the password of>assword=sudo-pw|Is that right?=" "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh ssh://old-sudo@127.0.0.1:$sshport" >said 2>&1
    if [ $? = 0 ] && said "HOSTS: web1.example.com" && said "sudo asks for the password of old-sudo" && said "What this host does for Maia" && [ -f got/web1.example.com/config.php ] && ! grep -E 'sudo-pw|Written:|Shared connection' said >/dev/null; then
        ok "ssh and sudo ask for it, maia-export asks what the host is, and its file arrives"
    else fail "with sudo:"; cat said; fi
    [ -z "${MAIA_TEST_SHOW:-}" ] || cat said
    nothing_left
else echo "(no sudo here)"; fi

note "an account without root's rights: su"
rm -rf got
keyed ON_TERMINAL_SECONDS=90 "$python" "$top/tests/on-terminal.py" "when:${_su}su asks for ROOT's>assword:=root-pw|Is that right?=" "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh ssh://old-su@127.0.0.1:$sshport" >said 2>&1
if [ $? = 0 ] && said "HOSTS: web.example.net" && [ -f got/web.example.net/config.php ] && ! grep root-pw said >/dev/null; then
    ok "root's password is asked for by su, where nothing else goes"
else fail "with su:"; cat said; fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
nothing_left

note "with keys, and nobody to ask"
rm -rf got
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-web >said 2>&1 </dev/null
if [ $? = 0 ] && said "HOSTS: mail.example.org" && [ -f got/mail.example.org/amavisd.conf ] && [ "$(cut -f 1,2 got/ssh-logins | tr '\t' ' ')" = "mail.example.org old-web" ]; then
    ok "the keys and the names in ~/.ssh/config of the one who used sudo here"
else fail "with keys:"; cat said; fi
nothing_left
DOAS_USER=new-admin MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-web >said 2>&1 </dev/null
if [ $? = 0 ] && said "HOSTS: mail.example.org"; then ok "and of the one who used doas"; else fail "with DOAS_USER:"; cat said; fi
rm -rf got
nothing_left

note "in the installer's questions"
# (a new host that takes over: first a login that is none, then two old hosts;
# whose database's server only listens for its own host)
rm -rf "$MAIA_IMPORT_HOME" installer.tmpl
cat >listen.py <<'X'
import socket
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 3306))
s.listen(5)
while True:
    s.accept()[0].close()
X
"$python" listen.py &
listener=$!
keyed ON_TERMINAL_SECONDS=150 "$python" "$top/tests/on-terminal.py" "when:Number [1]: =3|before.)=you@bad;host|before.)=old-key@127.0.0.1:$sshport old-su@127.0.0.1:$sshport|Is that right?=|${_su}su asks for ROOT's>assword:=root-pw|Is that right?=|*It is shown=new-pw|The same password once more=new-pw|*This host's full name=mx.example.org|*yes or no: =yes" \
    "MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 MAIA_RESCUE_RECORD=$work/none sh ./$os/scripts/get-info.sh" >said 2>&1
status=$?
kill "$listener"
if [ "$status" = 0 ] && said "is not a login that ssh can use" && [ "$(cat "$MAIA_IMPORT_HOME/used" | grep -c .)" -gt 5 ] && [ -f "$MAIA_IMPORT_HOME/web.example.net/config.php" ] \
    && grep -x IMPORT_DB=copy installer.tmpl >/dev/null && ! grep IMPORT_DB_FROM installer.tmpl >/dev/null && said "the old one, maia on mail.example.org, through ssh to old-key@127.0.0.1:$sshport" && ! said root-pw && ! said new-pw; then
    ok "both old hosts are read, and the database is reached through one of them"
else fail "the questions (status $status):"; cat said installer.tmpl; fi
# (for the copy)
if [ "$(ls -d /tmp/maia-ssh.?????? | wc -l | tr -d ' ')" = 1 ] && [ -S "$(sed -n 's/^mail.example.org.*	//p' "$MAIA_IMPORT_HOME/ssh-logins")/c/s" ]; then
    ok "that connection stays open, and only that one"
else fail "the connections:"; ls -l /tmp/maia-ssh.*; cat "$MAIA_IMPORT_HOME/ssh-logins"; fi
sh -c ". ./$os/scripts/installer-lib.sh; . ./frontend/import.sh; import_ssh_close"
nothing_left

note "what does not work"
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-su@127.0.0.1:$sshport >said 2>&1 </dev/null
if [ $? = 1 ] && said "could not be run as root on old-su@127.0.0.1:$sshport"; then ok "no root without a password: it says so"; else fail "no root:"; cat said; fi
nothing_left
MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://root@127.0.0.1:$sshport >said 2>&1 </dev/null
if [ $? = 1 ] && said "No login on root@127.0.0.1:$sshport over ssh"; then ok "no login: it says so"; else fail "no login:"; cat said; fi
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://root@127.0.0.1:$sshport >said 2>&1 </dev/null
if [ $? = 1 ] && said "name your own account there"; then ok "root is not let in: it says to use another account"; else fail "root:"; cat said; fi
MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-key@127.0.0.1:1 >said 2>&1 </dev/null
if [ $? = 1 ] && said "Connection refused"; then ok "no server there: it says so"; else fail "no server:"; cat said; fi
for bad in 'you@-oProxyCommand=x' '-oProxyCommand=x@host' 'you@host;reboot' 'you@' 'you@host:22x'; do
    MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "ssh://$bad" >said 2>&1 </dev/null
    if [ $? = 1 ] && said "is not a login that ssh can use"; then ok "'$bad' is none"; else fail "'$bad':"; cat said; fi
done
nothing_left

note "a dump that cannot be made there"
# (the old host's database is not asked: MAIA_EXPORT_ROOT)
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-web a_dump >said 2>&1 </dev/null
if said "PROBLEM: maia-export wrote nothing on old-web: --dump: the database did not answer" && ! ls "$work/home"/maia-export-* >/dev/null 2>&1; then ok "it says why"; else fail "a dump:"; cat said; fi
nothing_left

note "maia-export through a pipe of one's own"
MAIA_EXPORT_ROOT=$work/webcron MAIA_EXPORT_PS=$work/webcron/ps MAIA_EXPORT_HOST=web1.example.com sh maia-export --yes --stdout 2>said | cat >piped.tar.gz
if gzip -dc piped.tar.gz 2>/dev/null | tar tf - | grep '^maia-export-web1.example.com/manifest$' >/dev/null && said "Written to standard output"; then ok "--stdout"; else fail "--stdout:"; cat said; fi
if ls maia-export-*.tar.gz >/dev/null 2>&1; then fail "it left a file"; else ok "and no file here"; fi

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi
echo "$failures checks failed; what the ssh server says:"
grep -v -e 'Starting session' -e 'Close session' "$work/sshd.log" | tail -n 60
exit 1
