#!/bin/sh
# tests/import/ssh.sh
#
# ./install --import USER@HOST (frontend/import-ssh.sh), with an ssh server of
# this host's own as the old host, on a port of its own: accounts that become
# root with sudo, doas and su, with a password and without, with sh and csh; old
# hosts are folders (old-host.sh, ssh-server.sh). Jails of an old host, which are
# real ones on FreeBSD (jail-host.sh). Several old hosts, one of which does not
# work at first, and ./install --import-save. The way through ssh to an old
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
jails_end() { :; }
at_end() { stop_sshd; jails_end; rm -rf "${work:?}"; }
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
if [ "$(ls -d /tmp/maia-ssh.?????? | wc -l | tr -d ' ')" = 1 ] && [ -S "$(grep '^mail.example.org' "$MAIA_IMPORT_HOME/ssh-logins" | cut -f 4)/c/s" ]; then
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

# --- jails, and several old hosts
here=127.0.0.1:$sshport
note "a jail's name, where there are no jails"
if command -v jls >/dev/null 2>&1; then echo "(this system has jails)"
else
    keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh ssh://old-web/mailfilter >said 2>&1 </dev/null
    if [ $? = 1 ] && said "is not a FreeBSD host with jails"; then ok "it says so"; else fail "no jails:"; cat said; fi
    nothing_left
fi

note "an old host with jails"
. "$top/tests/import/jail-host.sh"
# nothing_in_jails: nor is anything left in them
nothing_in_jails() {
    left=$(ls -d "$jails"/*/tmp/maia-export.* "$jails"/*/var/tmp/maia-export.* 2>/dev/null)
    if [ -n "$left" ]; then fail "left in a jail: $left"; else ok "and nothing in a jail"; fi
    nothing_left
}
# fetched: of the jail mailfilter, with its login by name and its 127.0.0.1
fetched() {
    [ -f got/mx2.example.net/maiad.conf ] && [ -d got/mx2.example.net/postfix ] \
        && [ "$(cut -f 1,2,5 got/ssh-logins | tr '\t' ' ')" = "mx2.example.net old-jails@$here/mailfilter $jail_ip" ]
}
for j in mailfilter "$jail_number" MX2.example.net; do
    rm -rf got
    keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "ssh://old-jails@$here/$j" >said 2>&1 </dev/null
    if [ $? = 0 ] && said "HOSTS: mx2.example.net" && said "it runs, with /usr/local/etc/maiad.conf" && fetched; then ok "the jail, as $j"; else fail "the jail as $j:"; cat said got/ssh-logins; fi
done
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
nothing_in_jails
rm -rf got
keyed ON_TERMINAL_SECONDS=90 "$python" "$top/tests/on-terminal.py" "when:Is that right?=" "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh ssh://old-jails@$here/mailfilter" >said 2>&1
if [ $? = 0 ] && said "HOSTS: mx2.example.net" && fetched; then ok "with maia-export's question on the terminal"; else fail "on the terminal:"; cat said; fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
nothing_in_jails

note "the wrong jail, or none"
# says LOGIN TEXT WHAT: TEXT is what is said of it
says() {
    keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "ssh://$1" >said 2>&1 </dev/null
    if [ $? = 1 ] && said "$2"; then ok "$3"; else fail "$3:"; cat said; fi
}
listed="Running there: $jail_number mailfilter (mx2.example.net)"
says "old-jails@$here/mailfiter" "There is no running jail \"mailfiter\" on old-jails@$here. Is it started, and is that its right name or number? $listed" "a name that no jail has"
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
says "old-jails@$here/99" "There is no running jail \"99\"" "a number that none has"
says "old-jails@$here/spare" "The jail \"spare\" is set up on old-jails@$here (/etc/jail.conf" "one that does not run"
if said "but does not run. Start it there: $jail_start"; then ok "and how it is started"; else fail "how it is started:"; cat said; fi
says "old-jails@$here/www" "No Maia Mailguard was found in the jail \"www\" on old-jails@$here. Is that the right jail? $listed" "a jail without Maia"
says "old-jails@$here/apart" "No Maia Mailguard was found in the jail \"apart\"" "one without a host name"
says "old-jails@$here" "No Maia Mailguard was found on old-jails@$here itself. If it is in a jail there, name that too: ssh://old-jails@$here/JAIL. $listed" "the host alone, which has no Maia"
# (the stand-in for jexec writes down what it runs)
if [ -f "$jails/calls" ]; then
    : >"$jails/calls"
    says "old-jails@$here" "$listed" "once more"
    if [ -s "$jails/calls" ]; then fail "a jail was looked into:"; cat "$jails/calls"; else ok "and none of its jails is looked into"; fi
fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
says "old-jails@$here/a;b" "is not a login that ssh can use" "what is no jail's name"
# (before anybody has to type root's password)
keyed ON_TERMINAL_SECONDS=60 "$python" "$top/tests/on-terminal.py" "when:Login [=stop" "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh ssh://old-su@$here/mailfiter" >said 2>&1
if [ $? = 1 ] && said "There is no running jail" && ! said "ROOT" && ! said "has to be root"; then ok "it is said before root's password is asked for"; else fail "before the password:"; cat said; fi
nothing_in_jails

note "several old hosts, and one that is wrong at first"
rm -rf got
before=$(grep -c "Accepted .* for old-jails" "$work/sshd.log")
keyed ON_TERMINAL_SECONDS=120 "$python" "$top/tests/on-terminal.py" "when:Is that right?=|Login [old-jails@$here/mailfiter]=nobody;here|Login [=old-jails@$here/mailfilter|Is that right?=" \
    "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh 'ssh://old-key@$here
ssh://old-jails@$here/mailfiter'" >said 2>&1
if [ $? = 0 ] && said "HOSTS: mail.example.org mx2.example.net" && said "What the others gave is kept" && said "is not a login that ssh can use" && [ -f got/mail.example.org/amavisd.conf ] && [ -f got/mx2.example.net/maiad.conf ]; then
    ok "only that one is asked for again"
else fail "asked again:"; cat said; fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
if [ "$(($(grep -c "Accepted .* for old-jails" "$work/sshd.log") - before))" = 1 ]; then ok "over the connection that was open"; else fail "it logged in more than once:"; grep "for old-jails" "$work/sshd.log" | tail -n 4; fi
rm -rf got
keyed ON_TERMINAL_SECONDS=120 "$python" "$top/tests/on-terminal.py" "when:Login [=skip|Is that right?=" "MAIA_INSTALL_UNATTENDED=0 sh fetch.sh 'ssh://old-jails@$here/mailfiter
ssh://old-key@$here'" >said 2>&1
if [ $? = 0 ] && said "HOSTS: mail.example.org"; then ok "or it is left out"; else fail "left out:"; cat said; fi
nothing_in_jails

note "./install --import-save"
save() { keyed MAIA_INSTALL_FROM="$work/in" "$@" >said 2>&1; }
ln -s "$top/install" "$work/in/install"
mkdir "$work/saved"
# (a login that does not work leaves the other one)
save sh ./install --unattended --import-save "$work/saved/exports" "ssh://old-jails@$here/www" "ssh://old-web" </dev/null
if [ $? = 1 ] && said "No Maia Mailguard was found in the jail" && said "run ./install --import-save $work/saved/exports again" && [ "$(ls "$work/saved/exports" | grep -c '^maia-export-mail.example.org-[0-9]*.tar.gz$')" = 1 ]; then ok "one that does not work, and one that does"; else fail "--import-save (1):"; cat said; ls -la "$work/saved/exports"; fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
save "$python" "$top/tests/on-terminal.py" "when:Is that right?=" "sh ./install --import-save $work/saved/exports old-jails@$here/mailfilter"
if [ $? = 0 ] && [ "$(ls "$work/saved/exports" | grep -c '^maia-export-')" = 2 ] && said "maia-export-mail.example.org" && said "maia-export-mx2.example.net" && said "./install --import $work/saved/exports"; then ok "another one beside it"; else fail "--import-save (2):"; cat said; ls -la "$work/saved/exports"; fi
[ -z "${MAIA_TEST_SHOW:-}" ] || cat said
if [ "$(ls -lA "$work/saved/exports" | grep -c '^-rw-------')" = 3 ] && [ "$(ls -A "$work/saved/exports" | grep -c .)" = 3 ] && ls -ld "$work/saved/exports" | grep '^drwx------' >/dev/null; then ok "for root alone, and nothing else is in it"; else fail "the folder:"; ls -laR "$work/saved"; fi
if [ "$(cut -f 1,2,4,5 "$work/saved/exports/ssh-logins" | tr '\t' ' ' | sort | tr '\n' ',')" = "mail.example.org old-web - -,mx2.example.net old-jails@$here/mailfilter - $jail_ip," ]; then ok "with how they were reached"; else fail "ssh-logins:"; cat "$work/saved/exports/ssh-logins"; fi
if [ -e "$MAIA_IMPORT_HOME" ] && [ -n "$(find "$MAIA_IMPORT_HOME" -newer "$work/saved" 2>/dev/null)" ]; then fail "it began an import:"; ls -lR "$MAIA_IMPORT_HOME"; else ok "and no import was begun"; fi
nothing_in_jails
rm -rf got
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "$work/saved/exports" >said 2>&1 </dev/null
if [ $? = 0 ] && said "HOSTS: mail.example.org mx2.example.net" && [ "$(cut -f 1 got/ssh-logins | sort | tr '\n' ' ')" = "mail.example.org mx2.example.net " ]; then ok "--import takes the folder, and knows the logins"; else fail "the folder, imported:"; cat said; fi
rm -rf got
keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "ssh://old-web
$work/saved/exports" >said 2>&1 </dev/null
if [ $? = 0 ] && [ "$(cut -f 1 got/ssh-logins | sort | tr '\n' ' ')" = "mail.example.org mx2.example.net " ] && grep '^mail.example.org.*/tmp/maia-ssh' got/ssh-logins >/dev/null; then ok "beside a login, whose connection stays known"; else fail "a login and the folder:"; cat said got/ssh-logins; fi
nothing_in_jails

note "the database in a jail"
# (what 127.0.0.1 is in the jail, is another address on its host, which can have
# a database of its own)
cat >answer.py <<'X'
import socket, sys
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((sys.argv[1], 3307))
s.listen(5)
while True:
    c = s.accept()[0]
    c.sendall(sys.argv[2].encode())
    c.close()
X
cat >reach.sh <<'X'
. ./OS/scripts/installer-lib.sh
. ./frontend/import.sh
import_in=$1
if import_through_shut; then echo "SHUT: $problem"; import_ssh_close; exit 1; fi
import_through || { echo "PROBLEM: $problem"; import_ssh_close; exit 1; }
"$2" -c 'import socket, sys; s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), 10); print("THERE: " + s.recv(20).decode())' "$import_port"
cut -f 5 "$1/ssh-logins"
import_ssh_close
X
sed "s,/OS/,/$os/," reach.sh >reach.new && mv reach.new reach.sh
mkdir db
printf 'type\tmysql\nport\t3307\nthere\t127.0.0.1\nthrough\tmx2.example.net\n' >db/old-database
# reach LOCAL [JAIL]
reach() {
    printf 'mx2.example.net\told-jails@%s/%s\t-\t-\t%s\n' "$here" "${2:-mailfilter}" "$1" >db/ssh-logins
    keyed MAIA_INSTALL_UNATTENDED=1 sh reach.sh "$work/in/db" "$python" >said 2>&1 </dev/null
}
case "$os" in
linux | freebsd)
    "$python" answer.py 127.0.0.1 host &
    one=$!
    # (in a real jail, bound to 127.0.0.1 as the database's server would be)
    if [ "$os" = freebsd ]; then cp answer.py "$jails/mailfilter/root/"; in_jail "$python" /root/answer.py 127.0.0.1 jail &
    else "$python" answer.py "$jail_ip" jail & fi
    two=$!
    sleep 2
    for l in "$jail_ip" "?"; do
        reach "$l"
        if [ $? = 0 ] && said "THERE: jail $jail_ip"; then ok "it is the jail's that is reached ($l)"; else fail "the jail's database ($l):"; cat said; fi
    done
    reach "?" www
    if [ $? = 0 ] && said "THERE: host -"; then ok "the host's, for a jail with its addresses"; else fail "the jail www:"; cat said; fi
    kill "$one" "$two"
    ;;
*) echo "(no second address for 127.0.0.1 here)" ;;
esac
reach "?" apart
if [ $? = 1 ] && said "has a network of its own, and its host does not reach the database"; then ok "a jail with a network of its own: it says so"; else fail "the jail apart:"; cat said; fi
nothing_in_jails

note "jails before FreeBSD 8"
if jails_of 7; then
    rm -rf got
    keyed MAIA_INSTALL_UNATTENDED=1 sh fetch.sh "ssh://old-jails@$here/mailfilter" >said 2>&1 </dev/null
    if [ $? = 0 ] && said "HOSTS: mx2.example.net" && fetched; then ok "by the name that rc.d/jail wrote down"; else fail "an old jail:"; cat said got/ssh-logins; fi
    says "old-jails@$here/spare" "There is no running jail \"spare\" on old-jails@$here. Is it started, and is that its right name or number? $listed 4 (www.example.net)" "a name that no jail has"
    nothing_in_jails
else echo "(on Linux alone)"; fi

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi
echo "$failures checks failed; what the ssh server says:"
grep -v -e 'Starting session' -e 'Close session' "$work/sshd.log" | tail -n 60
exit 1
