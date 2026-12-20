#!/bin/bash
# Tests an installer's --fresh (upgrade/fresh.sh, "Starting over" in
# docs/upgrade.txt): installs Maia, puts a marker in its database and
# maia.conf and another application's database beside it, and then:
#
#   1. the installer without --fresh upgrades, as before, and says how to
#      start over instead;
#   2. --fresh answered with another word than "fresh" changes nothing;
#   3. --fresh, unattended, with the database server usable: Maia's folders
#      are moved aside, its database dumped and dropped with its account, the
#      other database stays, and the new install passes install-and-test.sh;
#   4. with the server's root needing a password, which the installers do
#      not use: --fresh stops with nothing changed, unless
#      MAIA_INSTALL_FRESH_DBSERVER=erase is set; with it the server's data
#      folder is renamed, every database in it, and the new install, on a
#      new empty server, passes install-and-test.sh.
#
# For a fresh system that is thrown away afterwards, such as the container of
# the "linux-installers" workflow. Run as root, from the top of the source
# tree, naming the installer (Debian or Ubuntu: the root of their MariaDB logs
# in through its Unix socket):
#
#   bash tests/linux/fresh-and-test.sh [debian-12]
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
sql()  { mariadb -u root -N -B -e "$1" 2>/dev/null; }

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f upgrade/fresh.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }
export MAIA_COMPOSER_REQUIRED=1
installer=${1:-debian-12}

host=mx
domain=maia.test
fqdn=$host.$domain
# tmpl PASSWORD: installer.tmpl for an unattended install with a local server
tmpl() {
    cat >installer.tmpl <<TMPL
HOST=$host
FQDN=$fqdn
DOMAIN=$domain
DBSERVER=localhost
DBUSER=maia
DBNAME=maia
MAIAPASS=$1
WEBSRV=$fqdn
DB_INSTALL
TMPL
}
newpass() { echo "test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"; }
backups() { ls -d /var/backups/maia-fresh-* 2>/dev/null | wc -l; }
# installed_check LOG: install-and-test.sh's checks of the install that is
# here, and the warnings in the installer's output LOG
installed_check() {
    MAIA_TEST_INSTALLED=1 bash tests/linux/install-and-test.sh "$installer" \
        && ok "install-and-test.sh passes on the new install" \
        || fail "install-and-test.sh found problems on the new install, above"
    if sh tests/warnings.sh "$installer" install:"$1"; then
        ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
    else
        fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
    fi
}

note "installers/$installer.sh, unattended"
tmpl "$(newpass)"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/first-install.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/first-install.log
    exit 1
fi
sql "CREATE TABLE maia.fresh_marker (id INT); INSERT INTO maia.fresh_marker VALUES (1);
     CREATE DATABASE other_app; CREATE TABLE other_app.t (id INT); INSERT INTO other_app.t VALUES (7);"
echo "# fresh-test marker" >>/etc/maia/maia.conf
[ "$(sql 'SELECT COUNT(*) FROM maia.fresh_marker')" = 1 ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] \
    && ok "a marker in Maia's database and maia.conf, and another database beside it" \
    || fail "the markers could not be made"
markers_there() {
    grep -q 'fresh-test marker' /etc/maia/maia.conf 2>/dev/null \
        && [ "$(sql 'SELECT COUNT(*) FROM maia.fresh_marker')" = 1 ]
}

note "1. without --fresh, the installer upgrades"
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
    tail -n 30 /tmp/upgrade.log
fi
grep -q 'run this installer with --fresh' /tmp/upgrade.log && grep -q 'The upgrade is done' /tmp/upgrade.log \
    && ok "it upgraded, and said how to start over instead" || fail "it did not upgrade, or did not mention --fresh"
markers_there && [ "$(backups)" = 0 ] && ok "the markers stay" || fail "the markers are gone after the upgrade"

note "2. --fresh, answered with another word than \"fresh\""
tmpl "$(newpass)"
if printf 'yes\n' | bash "installers/$installer.sh" --fresh >/tmp/fresh-no.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
grep -q 'Type "fresh" to go on' /tmp/fresh-no.log && grep -q 'nothing changed' /tmp/fresh-no.log \
    && ok "it asked for the word, and said nothing changed" || fail "it did not ask, or did not say so"
sed -n '/Starting over (--fresh): what is here/,/What --fresh does/p' /tmp/fresh-no.log
grep -q 'drops the database maia' /tmp/fresh-no.log \
    && ok "it said it would drop Maia's database" || fail "it did not say what it would do with Maia's database"
markers_there && [ "$(backups)" = 0 ] && ok "nothing changed" || fail "something changed"

note "3. --fresh, unattended, with a dump"
pass3=$(newpass)
tmpl "$pass3"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_FRESH_DUMP=1 bash "installers/$installer.sh" --fresh \
        </dev/null >/tmp/fresh-install.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
fi
sed -n '/Starting over (--fresh)/,/Ready for a new install/p' /tmp/fresh-install.log
backup=$(ls -d /var/backups/maia-fresh-* 2>/dev/null | tail -n 1)
! grep -q 'installed on this host already' /tmp/fresh-install.log \
    && ok "it did not upgrade" || fail "it upgraded"
[ -n "$backup" ] && grep -q 'fresh-test marker' "$backup/moved/etc/maia/maia.conf" \
    && ok "the old configuration is in $backup/moved" || fail "the old configuration is not in the backup folder"
[ -n "$backup" ] && grep -q fresh_marker "$backup/database.sql" 2>/dev/null \
    && ok "the old database is dumped to $backup/database.sql" || fail "there is no dump of the old database"
[ -z "$(sql "SHOW TABLES FROM maia LIKE 'fresh_marker'")" ] && ! grep -q 'fresh-test marker' /etc/maia/maia.conf \
    && ok "the new install has neither marker" || fail "a marker is still there"
grep -q "$pass3" /etc/maia/maia.conf && ok "maia.conf has the new password" || fail "maia.conf has not the new password"
[ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && ok "the other database stays" || fail "the other database is gone"
installed_check /tmp/fresh-install.log

note "4. the server's root needs a password: --fresh clears the server only with MAIA_INSTALL_FRESH_DBSERVER=erase"
echo "# fresh-test marker" >>/etc/maia/maia.conf
sql "ALTER USER root@localhost IDENTIFIED VIA mysql_native_password USING PASSWORD('$(newpass)')"
mariadb -u root -e 'SELECT 1' >/dev/null 2>&1 && fail "root still logs in without a password" \
    || ok "root needs a password now"
n=$(backups)
tmpl "$(newpass)"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" --fresh </dev/null >/tmp/fresh-refused.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
sed -n '/The database server here/,$p' /tmp/fresh-refused.log | head -n 30
grep -q 'needs MAIA_INSTALL_FRESH_DBSERVER=erase' /tmp/fresh-refused.log && grep -q 'other_app' /tmp/fresh-refused.log \
    && ok "it listed the databases, and asked for MAIA_INSTALL_FRESH_DBSERVER=erase" \
    || fail "it did not list the databases, or did not ask for the setting"
grep -q 'fresh-test marker' /etc/maia/maia.conf && [ -d /var/lib/mysql/other_app ] && [ "$(backups)" = "$n" ] \
    && ok "nothing changed" || fail "something changed"

pass4=$(newpass)
tmpl "$pass4"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_FRESH_DBSERVER=erase bash "installers/$installer.sh" --fresh \
        </dev/null >/tmp/fresh-erase.log 2>&1; then
    ok "with it, the installer ran to its end"
else
    fail "with it, the installer stopped with status $?"
fi
sed -n '/Clearing the database server/,/Ready for a new install/p' /tmp/fresh-erase.log
old_data=$(ls -d /var/lib/mysql.maia-fresh-* 2>/dev/null | tail -n 1)
[ -n "$old_data" ] && [ -d "$old_data/other_app" ] && [ -d "$old_data/maia" ] \
    && ok "the old data folder is $old_data, with its databases" || fail "the old data folder is not kept beside"
[ ! -d /var/lib/mysql/other_app ] && [ -d /var/lib/mysql/maia ] \
    && ok "the new server has Maia's database alone" || fail "the new server's databases are not as expected"
mariadb -u root -e 'SELECT 1' >/dev/null 2>&1 && ok "root logs in to the new server as the installers do" \
    || fail "root does not log in to the new server"
grep -q "$pass4" /etc/maia/maia.conf && ! grep -q 'fresh-test marker' /etc/maia/maia.conf \
    && ok "maia.conf is the new install's" || fail "maia.conf is not the new install's"
installed_check /tmp/fresh-erase.log

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed starting over with installers/$installer.sh --fresh"
    exit 1
fi
echo "all checks passed starting over with installers/$installer.sh --fresh"
