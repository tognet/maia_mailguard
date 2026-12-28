#!/bin/sh
# Tests the FreeBSD installer's --rescue (upgrade/rescue.sh, "Rescue mode" in
# docs/upgrade.txt), and its stop where MariaDB is installed. With a MariaDB
# server from the packages, and another application's database in it:
#
#   1. the installer stops before it changes anything: Maia's Perl driver
#      from the packages needs MySQL 8.4's client, which cannot be installed
#      beside MariaDB's;
#   2. --rescue, unattended, without MAIA_INSTALL_RESCUE_DBSERVER=erase, stops
#      with nothing changed;
#   3. with it, MariaDB's packages are removed, its data folder renamed with
#      every database in it, MySQL 8.4 installed and Maia with it, and the new
#      install passes install-and-test.sh;
#   4. --rescue once more, with that server usable: Maia's folders are moved
#      aside and its database dropped with its account, the server is kept,
#      and the new install answers;
#   5. a server that cannot be used and that its rc.d script cannot stop:
#      root needs a password, its pid file is not where the script looks
#      (as when the host's name changed), mysqld_safe would restart it, and
#      MariaDB's settings are left from before, which MySQL 8.4 does not
#      know (a [client-server] socket in /var/run/mysql, and a setting
#      through conf.d that stops it starting again). --rescue stops it all
#      the same (mysqld_safe first), moves the settings aside for the
#      package's own (my.cnf.sample and the keyring folder, and no my.cnf),
#      sees it start on its new, empty data folder, and the new install
#      passes install-and-test.sh. The folder for clamd's socket is root's,
#      as on the host this was reported from, where clamd then could not
#      start: the installer makes it clamd's again.
#
# For a fresh system that is thrown away afterwards, such as the virtual
# machine of the "rescue" workflow. Run as root, from the top of the source
# tree:
#
#   sh tests/freebsd/rescue-and-test.sh
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
sql()  { $(command -v mariadb || echo mysql) -u root -N -B -e "$1" 2>/dev/null; }

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f upgrade/rescue.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }
export MAIA_COMPOSER_REQUIRED=1
release=$(freebsd-version -u)
installer=installers/freebsd-${release%%.*}.sh
platform=freebsd-${release%%-*}
conf=/usr/local/etc/maia-mailguard

host=mx
domain=maia.test
fqdn=$host.$domain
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
    [ -z "$unlock" ] || echo UPGRADE_UNLOCK >>installer.tmpl
}
unlock=
locked() { pkg query -a '%k %n' | sed -n 's/^1 //p' | sort | tr '\n' ' '; }
# refused_for_locks LOG NAME...: --rescue, unattended and without
# UPGRADE_UNLOCK: it has to stop, and name these packages
refused_for_locks() {
    _log=$1
    shift
    if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase sh "$installer" --rescue </dev/null >"$_log" 2>&1; then
        fail "the installer went on"
    else
        ok "the installer stopped"
    fi
    sed -n '/What --rescue does/,$p' "$_log"
    _named=1
    for _p in "$@"; do sed -n '/^error: unattended: these packages are locked/,$p' "$_log" | grep -q -w -e "$_p" || _named=0; done
    [ "$_named" = 1 ] && grep -q 'UPGRADE_UNLOCK' "$_log" && ! grep -q '^==> Rescue mode$' "$_log" \
        && ok "it named what is locked ($*), and the line that lets it go on" || fail "it did not name what is locked"
}
newpass() { echo "test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"; }
backups() { ls -d /var/backups/maia-rescue-* 2>/dev/null | wc -l | tr -d ' '; }
mariadb_pkgs() { pkg query -g '%n' 'mariadb*' 2>/dev/null; }

note "FreeBSD $release, with a MariaDB server from the packages"
mariadb_server=
for p in mariadb114-server mariadb1011-server mariadb118-server; do
    if pkg rquery '%n' "$p" >/dev/null 2>&1 && [ -n "$(pkg rquery '%n' "$p" 2>/dev/null)" ]; then
        mariadb_server=$p
        break
    fi
done
[ -n "$mariadb_server" ] || { fail "the packages have no MariaDB server"; exit 1; }
pkg install -y "$mariadb_server" >/tmp/mariadb-install.log 2>&1 || { tail -n 20 /tmp/mariadb-install.log; fail "$mariadb_server could not be installed"; exit 1; }
sysrc mysql_enable=YES >/dev/null
service mysql-server start >/dev/null 2>&1
n=0
until [ "$(sql 'SELECT 1')" = 1 ] || [ "$n" -ge 90 ]; do sleep 1; n=$((n + 1)); done
sql "CREATE DATABASE other_app; CREATE TABLE other_app.t (id INT); INSERT INTO other_app.t VALUES (7);"
[ "$(sql 'SELECT id FROM other_app.t')" = 7 ] \
    && ok "$(pkg query '%n-%v' "$mariadb_server") runs, with another application's database" \
    || { fail "MariaDB does not answer"; exit 1; }

note "1. the installer stops: MySQL 8.4's client cannot be installed beside MariaDB's"
tmpl "$(newpass)"
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/install-stopped.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
grep -A 12 'cannot be installed beside' /tmp/install-stopped.log | head -n 14
grep -q 'cannot be installed beside mysql84-client' /tmp/install-stopped.log && grep -q -- '--rescue' /tmp/install-stopped.log \
    && ok "it said why, and named --rescue" || fail "it did not say why"
pkg info -e "$mariadb_server" && ! pkg info -e p5-DBD-mysql && [ ! -d "$conf" ] \
    && ok "nothing changed: MariaDB is there, and nothing of Maia's" || fail "something changed"

note "2. --rescue, unattended, without MAIA_INSTALL_RESCUE_DBSERVER=erase"
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" --rescue </dev/null >/tmp/rescue-refused.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
sed -n '/Rescue mode (--rescue): what is here/,$p' /tmp/rescue-refused.log | head -n 40
grep -q 'other_app' /tmp/rescue-refused.log && grep -q 'needs MAIA_INSTALL_RESCUE_DBSERVER=erase' /tmp/rescue-refused.log \
    && ok "it listed the databases, and asked for MAIA_INSTALL_RESCUE_DBSERVER=erase" \
    || fail "it did not list the databases, or did not ask for the setting"
pkg info -e "$mariadb_server" && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && [ "$(backups)" = 0 ] \
    && ok "nothing changed" || fail "something changed"

note "MariaDB's packages are locked: without UPGRADE_UNLOCK, --rescue stops"
for p in $(mariadb_pkgs); do pkg lock -y "$p"; done
# shellcheck disable=SC2046
refused_for_locks /tmp/rescue-locked-3.log $(mariadb_pkgs)
pkg info -e "$mariadb_server" && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && [ "$(backups)" = 0 ] \
    && ok "nothing changed" || fail "something changed"
unlock=1

note "3. --rescue with MAIA_INSTALL_RESCUE_DBSERVER=erase: MariaDB goes, MySQL 8.4 and Maia come"
pass3=$(newpass)
tmpl "$pass3"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase sh "$installer" --rescue \
        </dev/null >/tmp/install.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/install.log
fi
sed -n '/What --rescue does/,/Ready for a new install/p' /tmp/install.log
old_data=$(ls -d /var/db/mysql.maia-rescue-* 2>/dev/null | tail -n 1)
[ -z "$(mariadb_pkgs)" ] && ok "MariaDB's packages are gone" || fail "MariaDB's packages are still there: $(mariadb_pkgs | tr '\n' ' ')"
[ -n "$old_data" ] && [ -d "$old_data/other_app" ] && ok "its data folder is $old_data, with other_app" \
    || fail "its data folder is not kept beside"
pkg info -e mysql84-server && pkg info -e p5-DBD-mysql && ok "mysql84-server and p5-DBD-mysql are installed" \
    || fail "mysql84-server or p5-DBD-mysql is missing"
grep -q "$pass3" "$conf/maia.conf" && ok "maia.conf is the new install's" || fail "maia.conf is not the new install's"
MAIA_TEST_INSTALLED=1 sh tests/freebsd/install-and-test.sh \
    && ok "install-and-test.sh passes on the new install" || fail "install-and-test.sh found problems, above"
if sh tests/warnings.sh "$platform" install:/tmp/install.log; then
    ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
fi

note "4. --rescue once more, with MySQL 8.4 usable: Maia's database is dropped, the server kept"
# a certificate in Maia's tls/ (mailboxes on this host), which may be a real
# one put there: --rescue leaves it where it is
install -d -m 755 "$conf/tls"
printf '[req]\nprompt = no\ndistinguished_name = dn\n[dn]\nCN = rescue-test certificate\n' >/tmp/rescue-test.cnf
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config /tmp/rescue-test.cnf -keyout "$conf/tls/mail.key" -out "$conf/tls/mail.crt" 2>/dev/null
chmod 600 "$conf/tls/mail.key"
cat "$conf/tls/mail.crt" "$conf/tls/mail.key" >/tmp/rescue-test.tls
sql "CREATE TABLE maia.rescue_marker (id INT); INSERT INTO maia.rescue_marker VALUES (1);"
echo "# rescue-test marker" >>"$conf/maia.conf"
n=$(backups)
# (locked: two that --rescue removes, and one that only the install after it
# names, among others on its line)
locks="clamav p5-DBD-Pg postfix-mysql"
for p in $locks; do pkg lock -y "$p"; done
unlock=
tmpl "$(newpass)"
# shellcheck disable=SC2086
refused_for_locks /tmp/rescue-locked-4.log $locks
[ "$(sql 'SELECT id FROM maia.rescue_marker')" = 1 ] && [ "$(backups)" = "$n" ] && [ "$(locked)" = "$locks " ] \
    && ok "nothing changed" || fail "something changed: locked now: $(locked)"
unlock=1
pass4=$(newpass)
tmpl "$pass4"
# (what the removal of the packages is not to take with it)
echo "rescue-test marker" >/var/db/clamav/rescue-test.marker
echo "rescue-test marker" >/var/db/spamassassin/rescue-test.marker
echo "rescue-test marker" >/var/spool/postfix/rescue-test.marker
sigs_before=$(ls -i /var/db/clamav/main.c[vl]d 2>/dev/null)
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_MAIADB=wipe sh "$installer" --rescue </dev/null >/tmp/install-again.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/install-again.log
fi
sed -n '/What --rescue does/,/Ready for a new install/p' /tmp/install-again.log
grep -q 'dropped the database maia' /tmp/install-again.log && grep -q 'dropped the account maia' /tmp/install-again.log \
    && ok "it dropped Maia's database and its account" || fail "it did not drop Maia's database and its account"
grep -q 'the database server installed here is kept: mysql84-server' /tmp/install-again.log \
    && ok "the installer kept the server" || fail "the installer did not say it kept the server"
# (the mail server and the scanner's programs, ticked as the list comes:
# their settings moved to the backup folder, and their packages removed,
# and installed as on a new host, with their own)
_b=$(ls -d /var/backups/maia-rescue-* | tail -n 1)
[ -f "$_b/moved/usr/local/etc/postfix/main.cf" ] && [ -f /usr/local/etc/postfix/main.cf ] \
    && [ -d "$_b/moved/usr/local/etc/mail/spamassassin" ] && [ -d /usr/local/etc/mail/spamassassin ] \
    && [ -f "$_b/moved/usr/local/etc/clamd.conf" ] && [ -f /usr/local/etc/clamd.conf ] \
    && [ ! -e "$_b/moved/usr/local/etc/apache24" ] \
    && ok "Postfix's, ClamAV's and SpamAssassin's settings are in the backup folder, and new ones in place; the web server's stay" \
    || fail "Postfix, ClamAV or SpamAssassin was not cleared as expected, or the web server's settings were moved"
_first=$(grep -n -e 'its packages are downloaded' -e '^ok: moved ' /tmp/install-again.log | head -n 1)
case "$_first" in
*'its packages are downloaded'*) ok "the packages were downloaded before anything changed" ;;
*) fail "the packages were not downloaded before anything changed: the first of it is \"$_first\"" ;;
esac
grep -q '^ok: SpamAssassin: [0-9.]*-maia[0-9]*, patched (.*), is installed as on a new host' /tmp/install-again.log \
    && grep -q '^ok: SpamAssassin: [0-9.]*-maia[0-9]*, patched (.*), is downloaded and built' /tmp/install-again.log \
    && ok "Maia's patched SpamAssassin was installed as on a new host" || fail "Maia's patched SpamAssassin was not installed again"
for _name in Postfix ClamAV; do
    grep -q "^ok: $_name: its packages are removed" /tmp/install-again.log \
        && grep -q "^ok: $_name: installed as on a new host" /tmp/install-again.log \
        && ok "$_name's packages were removed, and installed as on a new host" \
        || fail "$_name's packages were not removed and installed"
done
grep 'locked' /tmp/install-again.log
grep -q '^  locked (pkg lock): postfix-mysql$' /tmp/install-again.log && [ "$(locked)" = "$locks " ] \
    && ok "it said what is locked, and it is locked again: $locks" || fail "it did not say what is locked, or not all is locked again: $(locked)"
grep -q '^ok: locked (pkg lock), and unlocked for this:.* p5-DBD-Pg' /tmp/install-again.log && ! grep -q 'may not be modified' /tmp/install-again.log \
    && ok "the installer unlocked p5-DBD-Pg for its line of modules, and pkg refused none" || fail "a locked package was in the installer's way"
grep -q 'rescue-test marker' /var/db/clamav/rescue-test.marker 2>/dev/null && [ -n "$sigs_before" ] \
    && [ "$(ls -i /var/db/clamav/main.c[vl]d 2>/dev/null)" = "$sigs_before" ] \
    && grep -q 'rescue-test marker' /var/db/spamassassin/rescue-test.marker 2>/dev/null \
    && grep -q 'rescue-test marker' /var/spool/postfix/rescue-test.marker 2>/dev/null \
    && ! ls -d /var/db/clamav.maia-rescue* /var/db/spamassassin.maia-rescue* >/dev/null 2>&1 \
    && ok "ClamAV's signatures (the same files), SpamAssassin's rules and Postfix's queue are kept" \
    || fail "ClamAV's signatures, SpamAssassin's rules or Postfix's queue were not kept"
rm -f /var/db/clamav/rescue-test.marker /var/db/spamassassin/rescue-test.marker /var/spool/postfix/rescue-test.marker
_said=$(sed -n '/^==> Rescue mode$/,/Ready for a new install/p' /tmp/install-again.log \
    | grep -e '^mv: ' -e '^cp: ' -e '^warning: ' -e '^pkg: ' -e '[Nn]o such file' -e 'missing file' -e 'can be removed' -e 'should manually remove')
[ -z "$_said" ] && ok "--rescue moved, removed and installed without a complaint" \
    || { fail "--rescue said, while clearing:"; echo "$_said" | head -n 20; }
[ "$(backups)" -gt "$n" ] && grep -q 'rescue-test marker' "$(ls -d /var/backups/maia-rescue-* | tail -n 1)/moved$conf/maia.conf" \
    && ok "the old configuration is in the backup folder" || fail "the old configuration is not in the backup folder"
[ -z "$(sql "SHOW TABLES FROM maia LIKE 'rescue_marker'")" ] && grep -q "$pass4" "$conf/maia.conf" \
    && ok "the new install has neither marker, and the new password" || fail "the new install is not a new one"
cat "$conf/tls/mail.crt" "$conf/tls/mail.key" 2>/dev/null | cmp -s - /tmp/rescue-test.tls \
    && [ ! -e "$(ls -d /var/backups/maia-rescue-* | tail -n 1)/moved$conf/tls" ] \
    && ok "the TLS certificate and key in $conf/tls stayed where they were" \
    || fail "the TLS certificate and key in $conf/tls did not stay where they were"
echo "SELECT 1;" | mysql -N -B -u maia -p"$pass4" maia >/dev/null 2>&1 \
    && ok "the account maia logs in with the new password" || fail "the account maia does not log in with the new password"
n=0
until service maiad onestatus >/dev/null 2>&1 || [ "$n" -ge 60 ]; do sleep 1; n=$((n + 1)); done
service maiad onestatus >/dev/null 2>&1 && ok "maiad runs" || fail "maiad does not run"
if sh tests/warnings.sh "$platform" install:/tmp/install-again.log; then
    ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
fi

note "5. a server that cannot be used, and that its rc.d script cannot stop"
pid_file=/var/db/mysql/$(hostname).pid
for u in $(sql "SELECT CONCAT(User, '@', QUOTE(Host)) FROM mysql.user WHERE User = 'maia'"); do
    sql "ALTER USER $u IDENTIFIED BY '$(newpass)'"
done
sql "ALTER USER 'root'@'localhost' IDENTIFIED BY '$(newpass)'"
sql 'SELECT 1' | grep -q -x 1 && fail "root still logs in without a password" || ok "root needs a password now"
mv "$pid_file" "$pid_file.elsewhere" && ok "its pid file is not where the rc.d script looks" \
    || fail "its pid file is not $pid_file"
service mysql-server onestatus >/dev/null 2>&1 && fail "the rc.d script still finds it" \
    || ok "the rc.d script does not find it, which runs all the same: $(pgrep -j none -x mysqld | tr '\n' ' ')"
pgrep -j none -f mysqld_safe >/dev/null && ok "mysqld_safe is there to restart it" || fail "there is no mysqld_safe"
mkdir -p /usr/local/etc/mysql/conf.d
printf '[client-server]\nsocket = /var/run/mysql/mysql.sock\n\n!includedir /usr/local/etc/mysql/conf.d/\n' \
    >/usr/local/etc/mysql/my.cnf
printf '[mysqld]\nrescue_test_unknown_setting = 1\n' >/usr/local/etc/mysql/conf.d/server.cnf
service clamav_clamd stop >/dev/null 2>&1
chown root:wheel /var/run/clamav && chmod 755 /var/run/clamav \
    && ok "the folder for clamd's socket, /var/run/clamav, is root's" || fail "there is no /var/run/clamav"
olds() { ls -d /var/db/mysql.maia-rescue-* 2>/dev/null | wc -l | tr -d ' '; }
n_old=$(olds)
pass5=$(newpass)
tmpl "$pass5"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase sh "$installer" --rescue \
        </dev/null >/tmp/install-5.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/install-5.log
fi
sed -n '/What --rescue does/,/Ready for a new install/p' /tmp/install-5.log
backup=$(ls -d /var/backups/maia-rescue-* 2>/dev/null | tail -n 1)
grep -q 'killed what restarts the server' /tmp/install-5.log && grep -q 'stopped the database server' /tmp/install-5.log \
    && ok "it stopped the server, mysqld_safe first" || fail "it did not stop the server as it should"
[ "$(olds)" -gt "$n_old" ] && ok "the old data folder is kept beside" \
    || fail "the old data folder is not kept beside"
grep -r -q rescue_test_unknown_setting "$backup/moved/usr/local/etc/mysql" 2>/dev/null \
    && [ ! -e /usr/local/etc/mysql/my.cnf ] && [ ! -e /usr/local/etc/mysql/conf.d ] \
    && ok "MariaDB's settings are in $backup/moved" || fail "MariaDB's settings were not moved aside"
echo "moved: $(cd "$backup/moved/usr/local/etc/mysql" && find . | sort | tr '\n' ' ')"
echo "back:  $(cd /usr/local/etc/mysql && find . | sort | tr '\n' ' ')"
# (what pkg has there, files and folders: each back, a folder as pkg made it)
own=$( { pkg query '%Fp' mysql84-server mysql84-client; pkg query '%D' mysql84-server mysql84-client; } 2>/dev/null \
    | grep '^/usr/local/etc/mysql/' | sort -u)
missing=
for f in $own; do [ -e "$f" ] || missing="$missing $f"; done
if [ -d "$backup/moved/usr/local/etc/mysql/keyring" ]; then
    [ "$(stat -f '%Su %Lp' /usr/local/etc/mysql/keyring 2>/dev/null)" = \
      "$(stat -f '%Su %Lp' "$backup/moved/usr/local/etc/mysql/keyring")" ] \
        && ok "MySQL's keyring folder is back, as it was: $(stat -f '%Su:%Sg %Lp' /usr/local/etc/mysql/keyring)" \
        || fail "MySQL's keyring folder is not back as it was"
fi
[ -n "$own" ] && [ -z "$missing" ] && [ ! -e /usr/local/etc/mysql/my.cnf ] \
    && ok "the packages' own are back, and no my.cnf, as pkg leaves it: $(echo $own)" \
    || fail "the packages' own settings are not all back:${missing:- (pkg has none listed there)}"
grep -q "for clamd's socket, is clamav's again" /tmp/install-5.log \
    && [ "$(stat -f '%Su' /var/run/clamav)" = clamav ] && ! grep -q 'clamd did not start' /tmp/install-5.log \
    && ok "the installer made /var/run/clamav clamd's again, and clamd started" \
    || fail "the installer did not make /var/run/clamav clamd's again, or clamd did not start"
grep -q 'the database server starts on the new data folder' /tmp/install-5.log \
    && ok "--rescue saw the server start on its new, empty data folder" \
    || fail "--rescue did not see the server start on its new, empty data folder"
grep -q "$pass5" "$conf/maia.conf" && sql 'SELECT 1' | grep -q -x 1 \
    && ok "the new install's maia.conf, and root logs in to the new server as the installer does" \
    || fail "the new install is not a new one"
MAIA_TEST_INSTALLED=1 sh tests/freebsd/install-and-test.sh \
    && ok "install-and-test.sh passes on the new install" || fail "install-and-test.sh found problems, above"
if sh tests/warnings.sh "$platform" install:/tmp/install-5.log; then
    ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
fi

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed in rescue mode with $installer --rescue"
    exit 1
fi
echo "all checks passed in rescue mode with $installer --rescue"
