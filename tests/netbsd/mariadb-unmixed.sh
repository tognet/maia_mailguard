#!/bin/sh
# tests/netbsd/mariadb-unmixed.sh
#
# A MariaDB server of another release than the client, on NetBSD
# (mariadb_unmixed, netbsd/scripts/packages-lib.sh): replaced where it has no
# databases, and left alone where it has some. With stand-ins for pkg_info,
# pkgin and pkg_delete, so it runs anywhere, and changes nothing. On NetBSD
# itself tests/rescue-and-test.sh has it with the packages.
set -u
cd "$(dirname "$0")/../.." || exit 2
failures=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/maia-mariadb-test.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' 0
mkdir "$work/bin"
cat >"$work/bin/pkg_info" <<'P'
#!/bin/sh
# pkg_info [-q] -e 'NAME-[0-9]*'
for p in "$@"; do :; done
p=${p%-*}
grep "^$p-[0-9]" "$WORK/installed"
P
cat >"$work/bin/pkg_delete" <<'P'
#!/bin/sh
echo "pkg_delete $*" >>"$WORK/did"
[ ! -f "$WORK/locked" ] || { echo "pkg_delete: it is locked"; exit 1; }
grep -v "^$1-[0-9]" "$WORK/installed" >"$WORK/new"
mv "$WORK/new" "$WORK/installed"
P
cat >"$work/bin/pkgin" <<'P'
#!/bin/sh
case "$*" in
avail) cat "$WORK/avail" ;;
"-y install "*) echo "$*" >>"$WORK/did"; for p in "$@"; do :; done; echo "$p" >>"$WORK/installed" ;;
esac
P
chmod 755 "$work/bin"/*
# run SERVER CLIENT: pkgin_mariadb mariadb-server, on a host that has these, with
# the data folder $work/data as it is
run() {
    : >"$work/did"
    : >"$work/installed"
    [ -z "$1" ] || echo "mariadb-server-$1" >>"$work/installed"
    [ -z "$2" ] || echo "mariadb-client-$2" >>"$work/installed"
    WORK=$work DATA=$work/data PATH=$work/bin:$PATH sh -c '
        . ./netbsd/scripts/installer-lib.sh
        . ./netbsd/scripts/packages-lib.sh
        PATH=$WORK/bin:$PATH
        pkgin_updated=1
        mariadb_datadir_is() { echo "$DATA"; }
        pkgin_mariadb mariadb-server' >"$work/said" 2>&1
    status=$?
}
has() { grep -x "$1" "$work/installed" >/dev/null; }
printf 'mariadb-client-11.4.12nb6 client\nmariadb-server-11.4.12nb7 server\nmariadb-client-11.8.8nb6 client\nmariadb-server-11.8.8nb7 server\n' >"$work/avail"

mkdir "$work/data"
run 11.8.8nb7 11.4.12nb6
if [ "$status" = 0 ] && has mariadb-server-11.4.12nb7 && ! has mariadb-server-11.8.8nb7 && grep "takes its place" "$work/said" >/dev/null; then ok "11.8's server beside 11.4's client, without databases: 11.4's takes its place"; else fail "without databases (status $status):"; cat "$work/said" "$work/did"; fi

touch "$work/data/ibdata1" "$work/data/aria_log_control"
run 11.8.8nb7 11.4.12nb6
left=$(ls -d "$work"/data.maia-* 2>/dev/null)
if [ "$status" = 0 ] && has mariadb-server-11.4.12nb7 && [ -z "$(ls -A "$work/data")" ] && [ -f "$left/ibdata1" ] && [ -f "$left/aria_log_control" ]; then ok "what a start that failed left is moved aside"; else fail "with leftovers (status $status):"; cat "$work/said"; ls -R "$work"; fi

mkdir "$work/data/mysql" "$work/data/maia"
touch "$work/data/ibdata1"
run 11.8.8nb7 11.4.12nb6
if [ "$status" = 0 ] && has mariadb-server-11.8.8nb7 && [ ! -s "$work/did" ] && [ -f "$work/data/ibdata1" ] && grep "is here already" "$work/said" >/dev/null; then ok "with databases it stays, and its data too"; else fail "with databases (status $status):"; cat "$work/said" "$work/did"; fi
rm -r "$work/data/mysql" "$work/data/maia" "$work/data/ibdata1"

run 11.8.8nb7 11.8.8nb6
if [ "$status" = 0 ] && has mariadb-server-11.8.8nb7 && [ ! -s "$work/did" ]; then ok "one of the client's release stays"; else fail "one release (status $status):"; cat "$work/said" "$work/did"; fi

run "" 11.4.12nb6
if [ "$status" = 0 ] && has mariadb-server-11.4.12nb7 && ! grep pkg_delete "$work/did" >/dev/null; then ok "no server: the client's release is installed"; else fail "no server (status $status):"; cat "$work/said" "$work/did"; fi

touch "$work/locked"
run 11.8.8nb7 11.4.12nb6
if [ "$status" = 1 ] && has mariadb-server-11.8.8nb7 && grep "it is locked" "$work/said" >/dev/null; then ok "one that cannot be removed: it says so"; else fail "a locked one (status $status):"; cat "$work/said"; fi
rm "$work/locked"

grep -v 'server-11.4' "$work/avail" >"$work/new" && mv "$work/new" "$work/avail"
run 11.8.8nb7 11.4.12nb6
if has mariadb-server-11.8.8nb7 && [ ! -s "$work/did" ] && grep "pkgin has no server 11.4" "$work/said" >/dev/null; then ok "no server of the client's release to be had: nothing is removed"; else fail "none to be had (status $status):"; cat "$work/said" "$work/did"; fi

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi
echo "$failures checks failed"
exit 1
