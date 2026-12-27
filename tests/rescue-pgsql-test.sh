#!/bin/sh
# Tests --rescue (upgrade/rescue.sh) with Maia's database in a PostgreSQL
# server on this host, which --rescue reaches with Maia's own login alone:
# kept, and used by the install that follows; then wiped, and Maia's tables
# loaded again. Run as root from the top of the source tree, at the end of
# tests/linux/install-and-test.sh with MAIA_TEST_DB=pgsql, on the install
# that it made, with that install's installer.tmpl:
#
#   sh tests/rescue-pgsql-test.sh INSTALLER       (debian-13)
#
# (MariaDB's and MySQL's: tests/rescue-and-test.sh and the FreeBSD one.)
set -u
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
installer=$1
conf=/etc/maia/maia.conf
. ./linux/scripts/installer-lib.sh
# (its messages are the installers' own)
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
db() { perl -MDBI -e 'our ($dsn, $username, $password); do $ARGV[0];
    my $d = DBI->connect($dsn, $username, $password, {PrintError => 0}) or do { print $DBI::errstr; exit 1 };
    if ($ARGV[1] =~ /^\s*SELECT/i) { print join("|", map { $_ // "" } @$_), "\n" for @{$d->selectall_arrayref($ARGV[1]) || []} }
    else { $d->do($ARGV[1]) or print $d->errstr }' "$conf" "$1"; }

db "INSERT INTO maia_viruses (virus_name, count) VALUES ('Rescue-Test', 41)"
[ "$(db "SELECT count FROM maia_viruses WHERE virus_name = 'Rescue-Test'")" = 41 ] \
    && ok "a marker is in Maia's database, in PostgreSQL" || fail "the marker could not be put in Maia's database"
grep -q '^SPAMASSASSIN=' installer.tmpl || echo "SPAMASSASSIN=package" >>installer.tmpl
login=$(sed -n '/^\$dsn/p;/^\$username/p;/^\$password/p' "$conf")

if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_KEEP="postfix dovecot clamav spamassassin" \
        bash "installers/$installer.sh" --rescue </dev/null >/tmp/rescue-pgsql.log 2>&1; then
    ok "the installer, with --rescue, ran to its end"
else
    fail "the installer, with --rescue, stopped with status $?"
    tail -n 40 /tmp/rescue-pgsql.log
fi
sed -n '/^Maia.s .*database here/,/^  /p;/What --rescue does/,/Ready for a new install/p' /tmp/rescue-pgsql.log
grep -q "Maia's PostgreSQL database here, .*: its login works" /tmp/rescue-pgsql.log && grep -q "with this version's layout" /tmp/rescue-pgsql.log \
    && grep -q "Maia's database .* stays, with its users" /tmp/rescue-pgsql.log \
    && ok "it logged in as Maia does, found the database in order, and kept it" || fail "it did not keep the database as expected"
[ "$(db "SELECT count FROM maia_viruses WHERE virus_name = 'Rescue-Test'")" = 41 ] \
    && [ "$(sed -n '/^\$dsn/p;/^\$username/p;/^\$password/p' "$conf")" = "$login" ] \
    && ok "the new install uses it, and the marker is there still" || fail "the new install does not use the database that was kept"
for _ in $(seq 1 60); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"

cp "$conf" /tmp/rescue-pgsql.conf
conf=/tmp/rescue-pgsql.conf
MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_MAIADB=wipe MAIA_INSTALL_RESCUE_DUMP=1 \
    MAIA_INSTALL_RESCUE_KEEP="postfix dovecot clamav spamassassin" sh upgrade/maia-upgrade.sh --rescue \
    </dev/null >/tmp/rescue-pgsql-wipe.log 2>&1 && ok "--rescue with MAIA_INSTALL_RESCUE_MAIADB=wipe ran to its end" \
    || { fail "--rescue with MAIA_INSTALL_RESCUE_MAIADB=wipe stopped with status $?"; tail -n 20 /tmp/rescue-pgsql-wipe.log; }
sed -n '/What --rescue does/,$p' /tmp/rescue-pgsql-wipe.log
backup=$(ls -d /var/backups/maia-rescue-2* | tail -n 1)
[ "$(db_maia_tables "$conf" files/maia-pgsql.sql | cut -d ' ' -f 1)" = 0 ] && grep -q "Rescue-Test" "$backup/database.sql" \
    && ok "Maia's tables are gone, and a dump of them is in $backup" || fail "Maia's tables are not gone, or there is no dump of them"
_err=$(db_load_tables "$conf" files/maia-pgsql.sql) && [ "$(db_maia_tables "$conf" files/maia-pgsql.sql | awk '{ print ($1 == $2) }')" = 1 ] \
    && [ "$(db "SELECT COUNT(*) FROM maia_viruses WHERE virus_name = 'Rescue-Test'")" = 0 ] \
    && ok "they load again into the empty database, with Maia's own login" || fail "they could not be loaded again: ${_err:-}"
exit "$failures"
