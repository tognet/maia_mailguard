#!/bin/sh
# db-reachable.sh: the installer's check that a database on another server
# can be reached (db_reachable, db_try, db_why, in installer-lib.sh), without
# a database: unattended, details that reach nothing stop the install with
# the reason, unless installer.tmpl has DB_LATER; with DB_INSTALL nothing is
# checked here. And where the installers set Maia's cron jobs up
# (cron_here, cron_install): only where the database is on this host too.
# Needs Perl's DBI and DBD::mysql. Run from the top of the source tree:
# sh tests/db-reachable.sh
cd "$(dirname "$0")/.." || exit 2
lib=$(pwd)/linux/scripts/installer-lib.sh
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work" || exit 2

# run_check DSN TMPL: db_reachable, unattended, with maia.conf's $dsn DSN
# and installer.tmpl TMPL; its output in out, its status in status
run_check() {
  printf '$dsn = "%s";\n$username = "maia";\n$password = "secret";\n1;\n' "$1" >maia.conf
  printf '%b' "$2" >installer.tmpl
  (OS=linux MAIA_INSTALL_UNATTENDED=1; . "$lib"; db_reachable) >out 2>&1
  status=$?
}
expect() { grep -q -F "$1" out && ok "$2" || { fail "$2"; sed 's/^/    /' out; }; }

run_check "DBI:mysql:maia:127.0.0.1:1" 'DBSERVER=127.0.0.1\n'
[ "$status" != 0 ] && ok "details that reach nothing stop the unattended install" \
    || fail "details that reach nothing did not stop the unattended install"
expect "Nothing answers at 127.0.0.1" "it says nothing answers at the server's address"
expect "add a line DB_LATER" "it says how to go on without the database"

run_check "DBI:mysql:maia:localhost:3306" 'DBSERVER=localhost\n'
expect "Nothing answers on this host's local socket" "with localhost, it names the local socket"

run_check "DBI:mysql:maia:no-such-host.invalid:3306" 'DBSERVER=no-such-host.invalid\n'
expect "is not known here" "an unknown host name is said to be unknown"

run_check "DBI:mysql:maia:127.0.0.1:1" 'DBSERVER=127.0.0.1\nDB_LATER\n'
[ "$status" = 0 ] && ok "with DB_LATER, the install goes on" || fail "with DB_LATER, the install stopped"

run_check "DBI:mysql:maia:127.0.0.1:1" 'DBSERVER=localhost\nDB_INSTALL\n'
[ "$status" = 0 ] && [ ! -s out ] && ok "with DB_INSTALL, nothing is checked here" \
    || fail "with DB_INSTALL, it checked: $(cat out)"

# The cron jobs run on one host only: the installers set them up where the
# database is on this host too, and nowhere else.
# cron_case TMPL: cron_install with installer.tmpl TMPL, where the database
# is elsewhere (it sets nothing up then); its output in out. Its status is
# cron_here's.
cron_case() {
  printf '%b' "$1" >installer.tmpl
  (OS=linux MAIA_INSTALL_UNATTENDED=1; . "$lib"; cron_here) >/dev/null 2>&1
}
cron_case 'DBSERVER=localhost\nDB_INSTALL\n' && ok "cron jobs belong here: the installer makes the database here (DB_INSTALL)" \
    || fail "with DB_INSTALL, the cron jobs are not for this host"
cron_case 'DBSERVER=localhost\n' && ok "cron jobs belong here: the database is on localhost" \
    || fail "with the database on localhost, the cron jobs are not for this host"
cron_case 'DBSERVER=127.0.0.1\n' && ok "cron jobs belong here: the database is on 127.0.0.1" \
    || fail "with the database on 127.0.0.1, the cron jobs are not for this host"
cron_case 'HOST=mx\nFQDN=mx.example.com\nDBSERVER=mx.example.com\n' && ok "cron jobs belong here: the database is on this host, by its name" \
    || fail "with the database on this host's own name, the cron jobs are not for this host"
cron_case 'HOST=mx\nFQDN=mx.example.com\nDBSERVER=db.example.com\n' && fail "with the database on another host, the cron jobs are for this host" \
    || ok "cron jobs do not belong here: the database is on another host"
# (there, cron_install sets nothing up, and says where they go)
(OS=linux MAIA_INSTALL_UNATTENDED=1; . "$lib"; cron_install; echo "state=$cron_state"; cron_summary) >out 2>&1
expect "state=elsewhere" "with the database on another host, the installer sets no cron job up"
expect "no cron jobs are set up here: Maia's database is on db.example.com" "it says why"
expect "sh upgrade/maia-upgrade.sh --cron" "its closing text says how the host that is to run them gets them"

exit $failed
