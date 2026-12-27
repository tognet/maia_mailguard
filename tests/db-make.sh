#!/bin/sh
# db-make.sh: the installers' own database step (db_make, in
# installer-lib.sh; process-changes.sh) on a MySQL or MariaDB server that runs
# on this host: the database and the account get the names and the password in
# installer.tmpl, whatever characters that has, and the configuration made
# from it, maia.conf, maiad.conf and config.php, logs in with them. And what
# is on the server already stays as it is.
#
# It makes databases and accounts whose names begin with maiatest, and drops
# them again. Run as root, from the top of the source tree, on a machine whose
# database server may be used for it:
#
#   MAIA_DB_TEST=1 sh tests/db-make.sh
#
# MAIA_TEST_ROOTPASS: the password of the server's root, where it has one.
[ "${MAIA_DB_TEST:-0}" = 1 ] || { echo "it makes and drops databases on this host's server: set MAIA_DB_TEST=1" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 2
tree=$(pwd)
case "$(uname -s)" in
FreeBSD) os=freebsd ;;
OpenBSD) os=openbsd ;;
NetBSD) os=netbsd ;;
*) os=linux ;;
esac
failed=0
work=$(mktemp -d) || exit 2
for d in files frontend linux freebsd openbsd netbsd; do ln -s "$tree/$d" "$work/$d"; done
cd "$work" || exit 2
. "./$os/scripts/installer-lib.sh"
UNATTENDED=1
# (the lib has an ok and a fail of its own, which db_make uses: these are the
# test's)
pass() { echo "ok   - $*"; }
bad() { echo "FAIL - $*"; failed=1; }

# tmpl_write NAME ACCOUNT PASSWORD: installer.tmpl
tmpl_write() {
    {
        printf 'HOST=mx\nFQDN=mx.example.com\nDOMAIN=example.com\nDBSERVER=localhost\nWEBSRV=mx.example.com\n'
        printf 'DBNAME=%s\nDBUSER=%s\n' "$1" "$2"
        printf 'MAIAPASS=%s\n' "$3"
        [ -z "${MAIA_TEST_ROOTPASS:-}" ] || printf 'ROOTPASS=%s\n' "$MAIA_TEST_ROOTPASS"
        echo DB_INSTALL
    } >installer.tmpl
}
clean() {
    for _u in $(db_root -N -B -e "SELECT DISTINCT User FROM mysql.user WHERE User LIKE 'maiatest%'" 2>/dev/null); do
        db_root -e "DROP USER IF EXISTS '$_u'@'localhost', '$_u'@'%'" 2>/dev/null
    done
    for _d in $(db_root -N -B -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME LIKE 'maiatest%'" 2>/dev/null); do
        db_root -e "DROP DATABASE $(db_name "$_d")"
    done
}
tmpl_write maiatest maiatest x
trap 'clean; rm -rf "$work"' EXIT
clean
db_root -N -e 'SELECT VERSION()' || { bad "the database server cannot be used as its root"; exit 1; }

# logins: each of the three files logs in, with the driver that reads it
logins() {
    _l=$(db_try maia.conf) || { echo "maia.conf: $_l"; return 1; }
    _l=$(perl -MDBI -e '
        local $/; open(my $f, "<", "maiad.conf") or die; my ($c) = <$f> =~ /^(\@lookup_sql_dsn = .*?;)$/m;
        our @lookup_sql_dsn; eval $c; die $@ if $@;
        DBI->connect(@{$lookup_sql_dsn[0]}, { PrintError => 0 }) or die "$DBI::errstr\n"' 2>&1) || { echo "maiad.conf: $_l"; return 1; }
    if command -v php >/dev/null 2>&1 && php -m 2>/dev/null | grep -q -x pdo_mysql; then
        _l=$(php -r 'include "./config.php"; new PDO($maia_sql_dsn, $maia_dbuser, $maia_dbuser_pass); echo "=in";' 2>&1)
        case "$_l" in *"=in") ;; *) echo "config.php: $_l"; return 1 ;; esac
    fi
}
# make NAME ACCOUNT PASSWORD: the step; what it says in out, its status in status
make() {
    tmpl_write "$1" "$2" "$3"
    sh "./$os/scripts/process-changes.sh" >out 2>&1 || { status=9; return; }
    db_make >out 2>&1
    status=$?
}
tables() { db_root -N -B -e "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = $(db_text "$1")"; }

# 1. the names and the password, as they are given
n=0
while IFS='|' read -r name account; do
    n=$((n + 1))
    make "$name" "$account" "plain-$n"
    if [ "$status" = 0 ] && _w=$(logins) && [ "$(tables "$name")" -ge 20 ]; then
        pass "the database $name and the account $account: made, with Maia's tables, and each file logs in"
    else
        bad "the database $name and the account $account (status $status): $_w"; cat out
    fi
done <<'NAMES'
maiatest|maiatest
maiatest_mail|maiatest-app
maiatest-2.db|maiatest.x_1
NAMES
clean
while IFS= read -r password; do
    make maiatest maiatest "$password"
    if [ "$status" = 0 ] && _w=$(logins); then
        printf 'ok   - the password %s logs in from each file\n' "$password"
    else
        bad "the password $password (status $status): $_w"; cat out
    fi
    clean
done <<'PASSWORDS'
ab=cd=ef
it's
back\slash\n\\two
quo"te
do$lar${x}`id`#/@&%s;|<>!*?~^
'"\=$#
\'
ñandú€
PASSWORDS

# 2. what is there already
make maiatest maiatest first
db_root maiatest -e "INSERT INTO maia_domains (domain) VALUES ('@kept.example')"
make maiatest maiatest first
[ "$status" = 0 ] && grep -q 'kept as they are' out && [ "$(db_root -N -B maiatest -e "SELECT COUNT(*) FROM maia_domains WHERE domain = '@kept.example'")" = 1 ] \
    && pass "a database that has Maia's tables is kept, and that is said" || { bad "a database that has Maia's tables (status $status):"; cat out; }
make maiatest maiatest second
[ "$status" != 0 ] && grep -q 'with another password' out \
    && pass "an account that is there with another password: it says so, and stops" || { bad "an account with another password (status $status):"; cat out; }
make maiatest maiatest first >/dev/null
[ "$status" = 0 ] && pass "and it keeps the password it had" || { bad "the account's password was changed:"; cat out; }
db_root maiatest -e 'SET FOREIGN_KEY_CHECKS = 0; DROP TABLE maia_users'
make maiatest maiatest first
[ "$status" != 0 ] && grep -q "of Maia's [0-9]* tables, not all" out \
    && pass "a database with some of Maia's tables is left alone" || { bad "a database with some of Maia's tables (status $status):"; cat out; }
clean
db_root -e 'CREATE DATABASE maiatest; CREATE TABLE maiatest.other (id INT)'
make maiatest maiatest first
[ "$status" = 0 ] && grep -q "other tables than Maia's (1), which stay" out && logins >/dev/null \
    && pass "a database with other tables gets Maia's beside them" || { bad "a database with other tables (status $status):"; cat out; }

# 2b. what an install that did not finish made itself (frontend/unfinished.sh):
# its account gets the new password, and a database that it did not load all
# of the tables into is made anew, unless there is something else in it
clean
MAIA_INSTALL_RECORD=$work/record; MAIA_INSTALL_GOING=1
. ./frontend/unfinished.sh
echo "STARTED=now" >record
make maiatest maiatest first
[ "$status" = 0 ] && record_has DB_MADE maiatest && record_has DBUSER_MADE maiatest && record_has DB_LOADED maiatest \
    && pass "an install writes down the database and the account that it makes" || { bad "an install's record (status $status):"; cat out record; }
make maiatest maiatest second
[ "$status" = 0 ] && grep -q "has Maia's tables, from the install that did not finish" out && logins >/dev/null \
    && pass "started again with another password: its account gets that, and its tables stay" || { bad "an install that is started again (status $status):"; cat out; }
db_root maiatest -e 'SET FOREIGN_KEY_CHECKS = 0; DROP TABLE maia_users'
make maiatest maiatest second
[ "$status" != 0 ] && grep -q "of Maia's [0-9]* tables, not all" out \
    && pass "a table that is gone after it had loaded them all: left alone" || { bad "a table that is gone since (status $status):"; cat out; }
grep -v '^DB_LOADED=' record >r2 && cat r2 >record
db_root maiatest -e 'CREATE TABLE other (id INT)'
make maiatest maiatest second
[ "$status" != 0 ] && grep -q "of Maia's [0-9]* tables, not all" out \
    && pass "and so is one with something else in it" || { bad "a database with something else in it (status $status):"; cat out; }
db_root maiatest -e 'DROP TABLE other'
make maiatest maiatest second
[ "$status" = 0 ] && grep -q 'is made anew' out && logins >/dev/null \
    && pass "one that it stopped in while it loaded the tables is made anew" || { bad "a database with some of the tables (status $status):"; cat out; }
rm -f record
MAIA_INSTALL_GOING=0

# 3. the server's own names are refused before anything is made
for l in DBNAME=mysql DBUSER=root 'DBNAME=a`b' "DBUSER=o'k"; do
    tmpl_write maiatest maiatest x
    tmpl_set "${l%%=*}" "${l#*=}"
    if tmpl_check >out 2>&1; then bad "installer.tmpl with $l was taken"; else pass "installer.tmpl with $l is refused"; fi
done

# (and no password is shown with the rest of installer.tmpl)
tmpl_write maiatest maiatest 'hidden=1'
tmpl_set ROOTPASS 'hidden=2'
MAIA_INSTALL_UNATTENDED=1 sh "./$os/scripts/get-info.sh" >out 2>&1
[ "$?" = 0 ] && ! grep -q hidden out && [ "$(grep -c 'PASS=(not shown)' out)" = 2 ] && grep -q '^FQDN=mx.example.com' out \
    && pass "an unattended install shows its parameters, and neither password" || { bad "an unattended install's parameters:"; cat out; }

# 4. a root's password that is wrong is said, not asked for
tmpl_write maiatest maiatest x
tmpl_set ROOTPASS "not-the-password'\"\\"
if [ -n "${MAIA_TEST_ROOTPASS:-}" ]; then
    db_make >out 2>&1
    [ "$?" != 0 ] && grep -q 'does not let the installer in' out \
        && pass "a wrong password for the server's root: it says so" || { bad "a wrong password for the server's root:"; cat out; }
fi
tmpl_write maiatest maiatest x
exit $failed
