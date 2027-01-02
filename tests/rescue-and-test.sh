#!/bin/sh
# Tests an installer's --rescue (upgrade/rescue.sh, "Rescue mode" in
# docs/upgrade.txt) on Linux, OpenBSD and NetBSD; FreeBSD has its own,
# tests/freebsd/rescue-and-test.sh. Run as root, from the top of the source
# tree, on a fresh system that is thrown away afterwards, such as the
# container or virtual machine of the "rescue" workflow:
#
#   sh tests/rescue-and-test.sh [INSTALLER]       (Linux: debian-12, rocky-9...;
#                                                 OpenBSD and NetBSD: none)
#   sh tests/rescue-and-test.sh --from-mysql ubuntu-26
#
# It installs Maia, puts a marker in its database and maia.conf and another
# application's database beside it, and then:
#
#   1. the installer without --rescue upgrades, as before, and says how to
#      have rescue mode instead;
#   2. --rescue answered with another word than "rescue" changes nothing;
#   3. --rescue, unattended, with MAIA_INSTALL_RESCUE_MAIADB=wipe: Maia's
#      folders are moved aside, its database dumped and dropped with its
#      account, the other database stays, and the new install passes
#      install-and-test.sh;
#   3b. with the server's root needing a password, and Maia's own login as
#      it was: --rescue as it comes keeps Maia's database, and the new
#      install uses it with the login it has;
#   4. with neither login working: --rescue stops with nothing changed, unless
#      MAIA_INSTALL_RESCUE_DBSERVER=erase is set; with it the server's data
#      folder is renamed, every database in it, and the new install, on a
#      new empty server (which each system makes in its own way), passes
#      install-and-test.sh. Its settings have a setting it does not know,
#      which would stop it starting again, and a stale MySQL 8 lock file
#      lies beside the socket: --rescue moves the settings aside (the
#      packages' own put back), removes the lock, and sees the server start
#      on its new, empty data folder.
#
# --from-mysql (Debian, Ubuntu) starts instead from MySQL's server from the
# distribution's packages, with another application's database in it:
#
#   1. the installer, asked for a local database, stops before it changes
#      anything: apt-get would remove MySQL's server to install MariaDB's;
#   2. --rescue, unattended, without MAIA_INSTALL_RESCUE_DBSERVER=erase, stops
#      with nothing changed;
#   3. with it, MySQL's server is removed, its data folder renamed with every
#      database in it, and MariaDB and Maia installed; the new install passes
#      install-and-test.sh.
#
# SpamAssassin is Maia's patched one in all of them, as every install has it
# (docs/spamassassin-source.txt): --rescue removes it, and installs the
# pinned release as on a new host. Without a download of it, --rescue changes
# nothing. MAIA_TEST_SA=package: the system's package instead, which
# installer.tmpl keeps.
set -u

failures=0
sa_mode=${MAIA_TEST_SA:-release}
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f upgrade/rescue.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }
export MAIA_COMPOSER_REQUIRED=1
from_mysql=0
if [ "${1:-}" = --from-mysql ]; then
    from_mysql=1
    shift
fi
case "$(uname)" in
OpenBSD)
    installer=openbsd
    run_installer() { sh installers/openbsd.sh "$@"; }
    install_test() { MAIA_TEST_INSTALLED=1 sh tests/openbsd/install-and-test.sh; }
    platform=openbsd-$(uname -r)
    ;;
NetBSD)
    PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
    export PATH
    installer=netbsd
    run_installer() { sh installers/netbsd.sh "$@"; }
    install_test() { MAIA_TEST_INSTALLED=1 sh tests/netbsd/install-and-test.sh; }
    platform=netbsd-$(uname -r)
    ;;
*)
    installer=${1:-debian-12}
    run_installer() { bash "installers/$installer.sh" "$@"; }
    install_test() { MAIA_TEST_INSTALLED=1 MAIA_TEST_SA=$sa_mode bash tests/linux/install-and-test.sh "$installer"; }
    platform=$installer
    ;;
esac
[ -f "installers/$installer.sh" ] || { echo "there is no installers/$installer.sh" >&2; exit 2; }
client=$(command -v mariadb || command -v mysql || echo mariadb)
sql()  { "$client" -u root -N -B -e "$1" 2>/dev/null; }
conf=/etc/maia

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
    if [ "$sa_mode" = package ]; then echo "SPAMASSASSIN=package" >>installer.tmpl; fi
    [ -z "${unlock:-}" ] || echo UPGRADE_UNLOCK >>installer.tmpl
}
unlock=
# refused_for_holds LOG: --rescue, unattended and without UPGRADE_UNLOCK,
# with the packages in $held on hold: it has to stop, and name them
refused_for_holds() {
    if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase run_installer --rescue </dev/null >"$1" 2>&1; then
        fail "the installer went on"
    else
        ok "the installer stopped"
    fi
    sed -n '/What --rescue does/,$p' "$1"
    _named=1
    for _p in $held; do sed -n '/^error: unattended: these packages are on hold/,$p' "$1" | grep -q -w -e "$_p" || _named=0; done
    [ "$_named" = 1 ] && grep -q 'UPGRADE_UNLOCK' "$1" && ! grep -q '^==> Rescue mode$' "$1" \
        && ok "it named what is on hold ($(echo $held)), and the line that lets it go on" || fail "it did not name what is on hold"
}
newpass() { echo "test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"; }
backups() { ls -d /var/backups/maia-rescue-* 2>/dev/null | wc -l | tr -d ' '; }
# installed_check LOG: install-and-test.sh's checks of the install that is
# here, and the warnings in the installer's output LOG
installed_check() {
    # (its checks of what the installer said read it here: where
    # Maia's patched SpamAssassin came from, and on NetBSD whether a package
    # replaced MariaDB's client)
    [ "$1" = /tmp/install.log ] || cp "$1" /tmp/install.log
    install_test && ok "install-and-test.sh passes on the new install" \
        || fail "install-and-test.sh found problems on the new install, above"
    if sh tests/warnings.sh "$platform" install:"$1"; then
        ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
    else
        fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
    fi
}
# finish: the count, and the exit status
finish() {
    echo
    if [ "$failures" -gt 0 ]; then
        echo "$failures check(s) failed in rescue mode with installers/$installer.sh --rescue"
        exit 1
    fi
    echo "all checks passed in rescue mode with installers/$installer.sh --rescue"
    exit 0
}
# erased DATADIR: the server was cleared: the old data folder is beside,
# with its databases, and the new server has none but Maia's (in its own data
# folder, which for MariaDB on Ubuntu 26.04 is not MySQL's)
erased() {
    new_data=$(sql 'SELECT @@datadir'); new_data=${new_data%/}
    old_data=$(ls -d "$1".maia-rescue-* 2>/dev/null | tail -n 1)
    [ -n "$old_data" ] && [ -d "$old_data/other_app" ] \
        && ok "the old data folder is $old_data, with its databases" || fail "the old data folder is not kept beside"
    [ ! -d "$1/other_app" ] && [ ! -d "$new_data/other_app" ] && [ -d "$new_data/maia" ] \
        && ok "the new server has Maia's database alone, in $new_data" || fail "the new server's databases are not as expected"
    sql 'SELECT 1' | grep -q -x 1 && ok "root logs in to the new server as the installers do" \
        || fail "root does not log in to the new server"
}

if [ "$from_mysql" = 1 ]; then
    note "$installer, with MySQL's server from the distribution's packages"
    DEBIAN_FRONTEND=noninteractive apt-get install -y -q mysql-server >/tmp/mysql-install.log 2>&1 \
        || { tail -n 20 /tmp/mysql-install.log; fail "mysql-server could not be installed"; finish; }
    systemctl start mysql
    client=$(command -v mysql)
    n=0
    until [ "$(sql 'SELECT 1')" = 1 ] || [ "$n" -ge 60 ]; do sleep 1; n=$((n + 1)); done
    sql "CREATE DATABASE other_app; CREATE TABLE other_app.t (id INT); INSERT INTO other_app.t VALUES (7);"
    datadir=$(sql 'SELECT @@datadir'); datadir=${datadir%/}
    [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] \
        && ok "$(sql 'SELECT VERSION()') runs, with another application's database in $datadir" \
        || { fail "MySQL does not answer"; finish; }
    mysql_pkgs() { dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'mysql-server*' 2>/dev/null | awk '$1 ~ /^.i/ { print $2 }'; }

    note "1. the installer stops: apt-get would remove MySQL's server to install MariaDB's"
    tmpl "$(newpass)"
    if MAIA_INSTALL_UNATTENDED=1 run_installer </dev/null >/tmp/install-stopped.log 2>&1; then
        fail "the installer went on"
    else
        ok "the installer stopped"
    fi
    grep -A 14 'cannot be installed beside' /tmp/install-stopped.log | head -n 16
    grep -q 'cannot be installed beside mariadb-server' /tmp/install-stopped.log && grep -q -- '--rescue' /tmp/install-stopped.log \
        && ok "it said why, and named --rescue" || fail "it did not say why"
    [ -n "$(mysql_pkgs)" ] && [ ! -d "$conf" ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] \
        && ok "nothing changed: MySQL is there, and nothing of Maia's" || fail "something changed"

    note "2. --rescue, unattended, without MAIA_INSTALL_RESCUE_DBSERVER=erase"
    if MAIA_INSTALL_UNATTENDED=1 run_installer --rescue </dev/null >/tmp/rescue-refused.log 2>&1; then
        fail "the installer went on"
    else
        ok "the installer stopped"
    fi
    sed -n '/Rescue mode (--rescue): what is here/,$p' /tmp/rescue-refused.log | head -n 40
    grep -q 'other_app' /tmp/rescue-refused.log && grep -q 'needs MAIA_INSTALL_RESCUE_DBSERVER=erase' /tmp/rescue-refused.log \
        && ok "it listed the databases, and asked for MAIA_INSTALL_RESCUE_DBSERVER=erase" \
        || fail "it did not list the databases, or did not ask for the setting"
    [ -n "$(mysql_pkgs)" ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && [ "$(backups)" = 0 ] \
        && ok "nothing changed" || fail "something changed"

    note "MySQL's packages are on hold: without UPGRADE_UNLOCK, --rescue stops"
    held=$(mysql_pkgs)
    # shellcheck disable=SC2086
    apt-mark hold $held
    refused_for_holds /tmp/rescue-held.log
    [ -n "$(mysql_pkgs)" ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && [ "$(backups)" = 0 ] \
        && ok "nothing changed" || fail "something changed"

    note "3. --rescue with MAIA_INSTALL_RESCUE_DBSERVER=erase: MySQL goes, MariaDB and Maia come"
    unlock=1
    pass3=$(newpass)
    tmpl "$pass3"
    if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase run_installer --rescue \
            </dev/null >/tmp/install.log 2>&1; then
        ok "the installer ran to its end"
    else
        fail "the installer stopped with status $?"
        tail -n 40 /tmp/install.log
    fi
    sed -n '/What --rescue does/,/Ready for a new install/p' /tmp/install.log
    client=$(command -v mariadb || command -v mysql)
    [ -z "$(mysql_pkgs)" ] && ok "MySQL's server packages are gone" || fail "MySQL's server packages are still there: $(mysql_pkgs | tr '\n' ' ')"
    sql 'SELECT VERSION()' | grep -q -i mariadb && ok "the server now is MariaDB $(sql 'SELECT VERSION()')" \
        || fail "the server is not MariaDB: $(sql 'SELECT VERSION()')"
    erased "$datadir"
    grep -q "$pass3" "$conf/maia.conf" && ok "maia.conf is the new install's" || fail "maia.conf is not the new install's"
    installed_check /tmp/install.log
    finish
fi

# NetBSD: a host as installers before 1.0.6 left it, with MariaDB's newest server
# beside the client that postfix-mysql is built for (docs/README-netbsd.txt)
mariadb_of() { pkg_info -e "mariadb-$1-[0-9]*" 2>/dev/null | sed -n 's/^mariadb-[a-z]*-\([0-9]*\.[0-9]*\).*/\1/p' | head -n 1; }
if [ "$installer" = netbsd ]; then
    note "MariaDB's newest server, as installers before 1.0.6 took it"
    sh -c '. ./netbsd/scripts/installer-lib.sh; . ./netbsd/scripts/packages-lib.sh; pkgin_all mariadb-server' >/tmp/mariadb-newest.log 2>&1 \
        || { tail -n 20 /tmp/mariadb-newest.log; fail "mariadb-server could not be installed"; finish; }
    echo "the server is $(mariadb_of server), the client $(mariadb_of client)"
fi

note "installers/$installer.sh, unattended"
tmpl "$(newpass)"
if MAIA_INSTALL_UNATTENDED=1 run_installer </dev/null >/tmp/first-install.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/first-install.log
    finish
fi
# (what is wrong with it shows here, and not first in what comes after)
if sh tests/warnings.sh "$platform" install:/tmp/first-install.log; then
    ok "the installer warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the installer's warnings that tests/expected-warnings.txt does not list, above"
fi
if [ "$installer" = netbsd ]; then
    if [ "$(mariadb_of server)" != "$(mariadb_of client)" ]; then
        ok "MariaDB's server is $(mariadb_of server) and its client $(mariadb_of client) now, as on such a host"
        MAIA_TEST_MARIADB_MIXED=1
        export MAIA_TEST_MARIADB_MIXED
    else fail "server and client are both $(mariadb_of server): nothing here is as on such a host any more"; fi
fi
client=$(command -v mariadb || command -v mysql)
datadir=$(sql 'SELECT @@datadir'); datadir=${datadir%/}
sql "CREATE TABLE maia.rescue_marker (id INT); INSERT INTO maia.rescue_marker VALUES (1);
     CREATE DATABASE other_app; CREATE TABLE other_app.t (id INT); INSERT INTO other_app.t VALUES (7);"
echo "# rescue-test marker" >>"$conf/maia.conf"
[ "$(sql 'SELECT COUNT(*) FROM maia.rescue_marker')" = 1 ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] \
    && ok "a marker in Maia's database and maia.conf, and another database beside it, in $datadir" \
    || fail "the markers could not be made"
markers_there() {
    grep -q 'rescue-test marker' "$conf/maia.conf" 2>/dev/null \
        && [ "$(sql 'SELECT COUNT(*) FROM maia.rescue_marker')" = 1 ]
}

note "1. without --rescue, the installer upgrades"
# Arch: a Perl module the installer builds from CPAN, gone missing. The
# upgrade builds it again with cpanm, which Arch keeps in
# /usr/bin/vendor_perl, where only a login shell's PATH looks, and this
# shell's does not.
forks_pm=
if [ "$installer" = arch ]; then
    forks_pm=$(perl -e 'for (@INC) { if (-f "$_/forks.pm") { print "$_/forks.pm"; last } }')
    case ":$PATH:" in
    *:/usr/bin/vendor_perl:*) echo "skip - the upgrade's own PATH for cpanm: this shell has /usr/bin/vendor_perl in its PATH"; forks_pm= ;;
    esac
    [ -z "$forks_pm" ] || rm -f "$forks_pm"
fi
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
[ "$sa_mode" = package ] && echo "SPAMASSASSIN=package" >>installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 run_installer </dev/null >/tmp/upgrade.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
    tail -n 30 /tmp/upgrade.log
fi
if [ -n "$forks_pm" ]; then
    [ -f "$forks_pm" ] && ! grep -q 'cpanm: command not found' /tmp/upgrade.log \
        && ok "Arch: the upgrade built the Perl module that was missing (forks), with cpanm from /usr/bin/vendor_perl" \
        || { fail "Arch: the upgrade did not build the missing Perl module forks:"; grep -n -i -e cpanm -e forks /tmp/upgrade.log | head -n 20; }
fi
grep -q 'run this installer with --rescue' /tmp/upgrade.log && grep -q 'The upgrade is done' /tmp/upgrade.log \
    && ok "it upgraded, and said how to have rescue mode instead" || fail "it did not upgrade, or did not mention --rescue"
markers_there && [ "$(backups)" = 0 ] && ok "the markers stay" || fail "the markers are gone after the upgrade"

note "2. --rescue, its list taken as it comes, answered with another word than \"rescue\""
# The list is asked a line at a time here, as plain text: Enter takes each
# as it comes. The database server and Maia's database, which work, come
# unticked, and so does the web server, and what is not on this host.
tmpl "$(newpass)"
if printf '\n\n\n\n\n\n\n\n\nyes\n' | MAIA_INSTALL_PLAIN=1 run_installer --rescue >/tmp/rescue-no.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
grep -q 'Type "rescue" to go on' /tmp/rescue-no.log && grep -q 'nothing changed' /tmp/rescue-no.log \
    && ok "it asked for the word, and said nothing changed" || fail "it did not ask, or did not say so"
sed -n '/Rescue mode (--rescue): what is here/,$p' /tmp/rescue-no.log
if [ -e /etc/dovecot ] || [ -e /usr/local/etc/dovecot ] || [ -e /usr/pkg/etc/dovecot ]; then _dc='Dovecot: .* \[Y/n\]'; else _dc='Dovecot: not installed \[y/N\]'; fi
grep -q "Maia's folders: [0-9]* found.* \[Y/n\]" /tmp/rescue-no.log && grep -q 'Database server: works, holds 1 other database too \[y/N\]' /tmp/rescue-no.log \
    && grep -q "Wipe Maia's database: reinstall Maia's schema (maia, .* MB) \[y/N\]" /tmp/rescue-no.log \
    && grep -q 'Postfix: installed, /[^ ]* \[Y/n\]' /tmp/rescue-no.log && grep -q "$_dc" /tmp/rescue-no.log \
    && grep -q 'ClamAV: installed, .* \[Y/n\]' /tmp/rescue-no.log && grep -q 'SpamAssassin: installed, [0-9.]*\(-maia[0-9]*\)*,* .* \[Y/n\]' /tmp/rescue-no.log \
    && grep -q "Cron jobs: the installer's, of .* \[Y/n\]" /tmp/rescue-no.log && grep -q 'Web server (.*): .* \[y/N\]' /tmp/rescue-no.log \
    && ok "the list has every line, with what was found of each: ticked where something is here, but for the database, which works, and the web server" \
    || fail "the list is not as expected"
grep -q "its login works (the account maia, from $conf/maia.conf)" /tmp/rescue-no.log && grep -q "with this version's layout" /tmp/rescue-no.log \
    && grep -q "Maia's database maia (.* MB) stays" /tmp/rescue-no.log && ! grep -q -e 'drops ' -e 'starts the database server here over' /tmp/rescue-no.log \
    && ok "it logged in as Maia does, found the database in order, and said that it stays" || fail "it did not say what it found of Maia's database, or would not keep it"
grep -q -e '- Postfix: moves ' /tmp/rescue-no.log && grep -q 'the mail in its queue, are not touched' /tmp/rescue-no.log \
    && grep -q -e '- ClamAV: moves ' /tmp/rescue-no.log && grep -q -e '- SpamAssassin: moves ' /tmp/rescue-no.log \
    && grep -q "takes the installer's cron jobs out of the crontab of" /tmp/rescue-no.log \
    && ! grep -q -e '- The web server' /tmp/rescue-no.log \
    && ok "and what it would do with Postfix, ClamAV, SpamAssassin and the cron jobs; nothing with the web server" \
    || fail "it did not say what it would do with the rest"
markers_there && [ "$(backups)" = 0 ] && ok "nothing changed" || fail "something changed"

note "2b. the database server ticked, with another database in it: a second word"
# (yes to Maia's folders and to the server, with which Maia's database goes
# unasked; the six lines after it as they come; then the first word)
if printf '\ny\n\n\n\n\n\n\nrescue\nno\n' | MAIA_INSTALL_PLAIN=1 run_installer --rescue >/tmp/rescue-no2.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
grep -q "Wipe Maia's database: .*: with the line above" /tmp/rescue-no2.log \
    && grep -q 'with EVERY database in it' /tmp/rescue-no2.log && grep -q 'other_app' /tmp/rescue-no2.log \
    && grep -q 'Type "erase all databases" to go on' /tmp/rescue-no2.log && grep -q 'nothing changed' /tmp/rescue-no2.log \
    && ok "it named the other database, asked for \"erase all databases\", and said nothing changed" \
    || { fail "the second word was not asked for as expected:"; sed -n '/What --rescue does/,$p' /tmp/rescue-no2.log; }
markers_there && [ "$(backups)" = 0 ] && [ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && ok "nothing changed" || fail "something changed"

# a certificate in Maia's tls/ (mailboxes on this host), which may be a real
# one put there: --rescue leaves it where it is
install -d -m 755 "$conf/tls"
printf '[req]\nprompt = no\ndistinguished_name = dn\n[dn]\nCN = rescue-test certificate\n' >/tmp/rescue-test.cnf
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config /tmp/rescue-test.cnf -keyout "$conf/tls/mail.key" -out "$conf/tls/mail.crt" 2>/dev/null
chmod 600 "$conf/tls/mail.key"
cat "$conf/tls/mail.crt" "$conf/tls/mail.key" >/tmp/rescue-test.tls

note "3. --rescue, unattended, Maia's database wiped, with a dump, and ClamAV kept as it is"
# (the settings of the mail server and of the scanner's programs: where
# this system has them, as upgrade/rescue.sh has it)
case "$(uname -s)" in
FreeBSD) pf_set=/usr/local/etc/postfix; sa_set=/usr/local/etc/mail/spamassassin; clam_set=/usr/local/etc/clamd.conf ;;
OpenBSD) pf_set=/etc/postfix; sa_set=/etc/mail/spamassassin; clam_set=/etc/clamd.conf ;;
NetBSD) pf_set=/usr/pkg/etc/postfix; sa_set=/usr/pkg/etc/spamassassin; clam_set=/usr/pkg/etc/clamd.conf ;;
*)
    pf_set=/etc/postfix; sa_set=/etc/mail/spamassassin
    [ -d /etc/spamassassin ] && sa_set=/etc/spamassassin
    clam_set=/etc/clamav
    [ -d /etc/clamd.d ] && clam_set=/etc/clamd.d
    ;;
esac
echo "# rescue-test marker" >>"$pf_set/main.cf"
echo "# rescue-test marker" >"$sa_set/rescue-test.cf"
# (what the removal of the packages is not to take with it: SpamAssassin's
# rules and ClamAV's signatures, which some systems' packages delete as they
# are removed, and Postfix's queue)
case "$(uname -s)" in
FreeBSD|OpenBSD) sa_db=/var/db/spamassassin; clam_db=/var/db/clamav ;;
NetBSD) sa_db=/var/spamassassin; clam_db=/var/clamav ;;
*) sa_db=/var/lib/spamassassin; clam_db=/var/lib/clamav ;;
esac
queue=$(postconf -h queue_directory 2>/dev/null)
[ -d "$sa_db" ] && [ -d "$clam_db" ] && [ -d "$queue" ] \
    || fail "the rules, the signatures or the queue are not where the test expects them ($sa_db, $clam_db, $queue)"
echo "rescue-test marker" >"$sa_db/rescue-test.marker"
echo "rescue-test marker" >"$queue/rescue-test.marker"
cron_before=$(crontab -u root -l 2>/dev/null | grep -c 'begin_maia_cron')
if [ "$sa_mode" = release ]; then
    sa_release=$(sed -n 's/^VERSION=//p' files/spamassassin.pin)
    sa_pinned=$sa_release-$(sed -n 's/^PATCH_TAG=//p' files/spamassassin.pin)
    sa_pm=$(perl -MMail::SpamAssassin -e 'print $INC{"Mail/SpamAssassin.pm"}')
    echo "# rescue-test marker" >>"$sa_pm"
    # (no release can be downloaded: a pin whose checksums fit nothing)
    _none=0000000000000000000000000000000000000000000000000000000000000000
    sed -e "s/^SHA256=.*/SHA256=$_none/" -e "s/^RULES_SHA256=.*/RULES_SHA256=$_none/" \
        files/spamassassin.pin >/tmp/no-such-release.pin
    tmpl "$(newpass)"
    if MAIA_SPAMASSASSIN_PIN=/tmp/no-such-release.pin MAIA_INSTALL_UNATTENDED=1 run_installer --rescue \
            </dev/null >/tmp/rescue-sa-no.log 2>&1; then
        fail "--rescue went on without SpamAssassin's release"
    else
        ok "--rescue stops when SpamAssassin's release cannot be had"
    fi
    sed -n '/^==> Rescue mode$/,$p' /tmp/rescue-sa-no.log | grep -i -e spamassassin -e changed
    grep -q 'Nothing changed: without it' /tmp/rescue-sa-no.log && markers_there && [ "$(backups)" = 0 ] \
        && [ -f "$sa_set/rescue-test.cf" ] && grep -q 'rescue-test marker' "$sa_pm" \
        && ok "and nothing has changed" || fail "it did not say that nothing changed, or something did"
fi
held=
if command -v apt-mark >/dev/null 2>&1; then
    note "packages on hold: without UPGRADE_UNLOCK, --rescue stops with nothing changed"
    held=postfix
    [ "$sa_mode" = package ] && held="postfix spamassassin"
    # shellcheck disable=SC2086
    apt-mark hold $held
    tmpl "$(newpass)"
    refused_for_holds /tmp/rescue-held.log
    markers_there && [ "$(backups)" = 0 ] && [ -f "$sa_set/rescue-test.cf" ] && grep -q 'rescue-test marker' "$pf_set/main.cf" \
        && ok "nothing changed" || fail "something changed"
    note "with it, --rescue goes on"
    unlock=1
fi
pass3=$(newpass)
tmpl "$pass3"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_MAIADB=wipe MAIA_INSTALL_RESCUE_DUMP=1 MAIA_INSTALL_RESCUE_KEEP=clamav run_installer --rescue \
        </dev/null >/tmp/rescue-install.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
fi
sed -n '/Rescue mode (--rescue)/,/Ready for a new install/p' /tmp/rescue-install.log
# (what it did, without what it found and what it said it would do)
sed -n '/^==> Rescue mode$/,/Ready for a new install/p' /tmp/rescue-install.log >/tmp/rescue-install.log.items
backup=$(ls -d /var/backups/maia-rescue-* 2>/dev/null | tail -n 1)
! grep -q 'installed on this host already' /tmp/rescue-install.log \
    && ok "it did not upgrade" || fail "it upgraded"
[ -n "$backup" ] && grep -q 'rescue-test marker' "$backup/moved$conf/maia.conf" \
    && ok "the old configuration is in $backup/moved" || fail "the old configuration is not in the backup folder"
[ -n "$backup" ] && grep -q rescue_marker "$backup/database.sql" 2>/dev/null \
    && ok "the old database is dumped to $backup/database.sql" || fail "there is no dump of the old database"
[ -z "$(sql "SHOW TABLES FROM maia LIKE 'rescue_marker'")" ] && ! grep -q 'rescue-test marker' "$conf/maia.conf" \
    && ok "the new install has neither marker" || fail "a marker is still there"
grep -q "$pass3" "$conf/maia.conf" && ok "maia.conf has the new password" || fail "maia.conf has not the new password"
[ "$(sql 'SELECT id FROM other_app.t')" = 7 ] && ok "the other database stays" || fail "the other database is gone"
cat "$conf/tls/mail.crt" "$conf/tls/mail.key" 2>/dev/null | cmp -s - /tmp/rescue-test.tls \
    && [ ! -e "$(ls -d /var/backups/maia-rescue-* | tail -n 1)/moved$conf/tls" ] \
    && ok "the TLS certificate and key in $conf/tls stayed where they were" \
    || fail "the TLS certificate and key in $conf/tls did not stay where they were"
# Postfix and SpamAssassin: their settings in the backup folder, the
# packages' own in their place for the new install to set up; ClamAV, kept,
# and the web server, which is not ticked as it comes, as they were
[ -n "$backup" ] && grep -q 'rescue-test marker' "$backup/moved$pf_set/main.cf" 2>/dev/null && [ -f "$pf_set/main.cf" ] \
    && ! grep -q 'rescue-test marker' "$pf_set/main.cf" \
    && ok "Postfix's settings are in $backup/moved, and its package's own are in $pf_set" \
    || fail "Postfix's settings were not moved aside, or its package's own are not in $pf_set"
[ -n "$backup" ] && grep -q 'rescue-test marker' "$backup/moved$sa_set/rescue-test.cf" 2>/dev/null && [ -d "$sa_set" ] \
    && [ ! -e "$sa_set/rescue-test.cf" ] \
    && ok "SpamAssassin's settings are in $backup/moved, and its package's own are in $sa_set" \
    || fail "SpamAssassin's settings were not moved aside, or its package's own are not in $sa_set"
# their packages: downloaded before anything changed, removed, and
# installed as on a new host
_first=$(grep -n -e 'its packages are downloaded' -e '^ok: moved ' -e '^ok: dumped ' /tmp/rescue-install.log | head -n 1)
case "$_first" in
*'its packages are downloaded'*) ok "the packages were downloaded before anything changed" ;;
*) fail "the packages were not downloaded before anything changed: the first of it is \"$_first\"" ;;
esac
_names="Postfix SpamAssassin"
if [ "$sa_mode" = release ]; then
    _names=Postfix
    grep -q "^SpamAssassin: installed, Maia's patched SpamAssassin $sa_pinned" /tmp/rescue-install.log \
        && grep -q "removes Maia's patched SpamAssassin $sa_pinned" /tmp/rescue-install.log \
        && ok "it said that SpamAssassin is Maia's patched one here, and that it removes it" \
        || fail "it did not say what it found and would do of Maia's patched SpamAssassin"
    grep -q "^ok: the SpamAssassin that Maia installed before, $sa_pinned, is removed" /tmp/rescue-install.log \
        && grep -q "^ok: SpamAssassin: $sa_pinned, patched (.*), is installed as on a new host" /tmp/rescue-install.log \
        && [ -f "$sa_pm" ] && ! grep -q 'rescue-test marker' "$sa_pm" \
        && ok "SpamAssassin $sa_pinned was removed, and installed, patched, as on a new host" \
        || fail "Maia's patched SpamAssassin was not removed and installed"
    grep -q "^VERSION=$sa_release\$" "$conf/spamassassin-source" 2>/dev/null \
        && grep -q "Maia's patched SpamAssassin $sa_pinned is installed already" /tmp/rescue-install.log \
        && ok "the installer after it knew the release, and left it" \
        || fail "the installer after --rescue did not know SpamAssassin for a release of its own"
fi
for _name in $_names; do
    grep -q "^ok: $_name: its packages are removed" /tmp/rescue-install.log \
        && grep -q "^ok: $_name: installed as on a new host" /tmp/rescue-install.log \
        && ok "$_name's packages were removed, and installed as on a new host" \
        || fail "$_name's packages were not removed and installed"
done
if [ -n "$held" ]; then
    grep -q '^  on hold (apt-mark hold): postfix$' /tmp/rescue-install.log && [ "$(apt-mark showhold | tr '\n' ' ')" = "$held " ] \
        && ok "it said what is on hold, and it is on hold again: $held" \
        || fail "it did not say what is on hold, or it is not on hold again: $(apt-mark showhold | tr '\n' ' ')"
fi
grep -q 'rescue-test marker' "$sa_db/rescue-test.marker" 2>/dev/null && ! ls -d "$sa_db".maia-rescue* >/dev/null 2>&1 \
    && ok "SpamAssassin's rules in $sa_db are kept" || fail "SpamAssassin's rules in $sa_db were not kept"
grep -q 'rescue-test marker' "$queue/rescue-test.marker" 2>/dev/null \
    && ok "Postfix's queue in $queue is kept" || fail "Postfix's queue in $queue was not kept"
rm -f "$queue/rescue-test.marker"
[ -n "$backup" ] && [ ! -e "$backup/moved$clam_set" ] && ! grep -q 'ClamAV: ' /tmp/rescue-install.log.items \
    && ok "ClamAV, kept with MAIA_INSTALL_RESCUE_KEEP, is as it was" || fail "ClamAV was not left as it was"
[ -n "$backup" ] && ! grep -q -e 'The web server (.*): ' /tmp/rescue-install.log.items \
    && ok "the web server's settings are as they were: its line is not ticked as it comes" || fail "the web server's settings were moved"
[ "$cron_before" = 1 ] && grep -q "took the installer's cron jobs out of the crontab of root" /tmp/rescue-install.log \
    && [ -f "$backup/crontab-root.txt" ] && [ "$(crontab -u root -l 2>/dev/null | grep -c 'begin_maia_cron')" = 1 ] \
    && ok "the installer's cron jobs were taken out, the crontabs kept in $backup, and the new install set its own up" \
    || fail "the cron jobs were not taken out and set up again (root's crontab had $cron_before of the installer's blocks before)"
# what --rescue itself says: nothing that could not be moved, and none of
# the package manager's remarks on what was asked of it
_said=$(sed -n '/^==> Rescue mode$/,/Ready for a new install/p' /tmp/rescue-install.log \
    | grep -e '^mv: ' -e '^cp: ' -e 'does not exist$' -e '^nothing to do' -e '^warning: ' -e '^You should also run ' \
        -e 'remove failed' -e '[Nn]o such file' -e 'missing file' -e 'can be removed' -e 'should manually remove')
[ -z "$_said" ] && ok "--rescue moved, removed and installed without a complaint" \
    || { fail "--rescue said, while clearing:"; echo "$_said" | head -n 20; }
installed_check /tmp/rescue-install.log

note "3b. the server's root needs a password, Maia's own login works: its database is kept"
echo "# rescue-test marker" >>"$conf/maia.conf"
sql "CREATE TABLE maia.rescue_marker (id INT); INSERT INTO maia.rescue_marker VALUES (1);
     INSERT INTO maia.maia_viruses (virus_name, count) VALUES ('Rescue-Test', 41)"
rootpw=$(newpass)
sql "ALTER USER root@localhost IDENTIFIED VIA mysql_native_password USING PASSWORD('$rootpw')"
sql 'SELECT 1' | grep -q -x 1 && fail "root still logs in without a password" || ok "root needs a password now"
rootsql() { MYSQL_PWD=$rootpw "$client" -u root -N -B -e "$1" 2>/dev/null; }
unlock_was=$unlock
[ -z "$held" ] || unlock=1
new_pass=$(newpass)
tmpl "$new_pass"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_KEEP="postfix dovecot clamav spamassassin" run_installer --rescue \
        </dev/null >/tmp/rescue-kept.log 2>&1; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $?"
    tail -n 40 /tmp/rescue-kept.log
fi
unlock=$unlock_was
sed -n '/^Maia.s .*database here/,/^  /p;/What --rescue does/,/^ok: maia.conf/p' /tmp/rescue-kept.log
grep -q "root does not log in to it as the installers do" /tmp/rescue-kept.log && grep -q "database here, maia: its login works" /tmp/rescue-kept.log \
    && ok "it used Maia's own login, as root's does not work" || fail "it did not say that Maia's own login works"
grep -q -x 'DB_KEPT=yes' installer.tmpl && ! grep -q -x DB_INSTALL installer.tmpl && grep -q "^MAIAPASS=$pass3\$" installer.tmpl \
    && ok "installer.tmpl has the database, and its login, in place of DB_INSTALL" || { fail "installer.tmpl is not as expected:"; grep -v MAIAPASS installer.tmpl; }
grep -q "the database has Maia's tables" /tmp/rescue-kept.log && grep -q "$pass3" "$conf/maia.conf" \
    && ! grep -q 'rescue-test marker' "$conf/maia.conf" \
    && ok "the new install uses it with the login it had" || fail "the new install does not use the database that was kept"
[ "$(rootsql 'SELECT COUNT(*) FROM maia.rescue_marker')" = 1 ] && [ "$(rootsql "SELECT count FROM maia.maia_viruses WHERE virus_name = 'Rescue-Test'")" = 41 ] \
    && [ "$(rootsql 'SELECT id FROM other_app.t')" = 7 ] \
    && ok "what was in it is there still, and the other database too" || fail "the database that was kept has lost something"
[ ! -e /var/backups/maia-rescue-database ] && ok "the login that was written down for the install is gone" || fail "/var/backups/maia-rescue-database is still there"
rootsql "ALTER USER root@localhost IDENTIFIED VIA mysql_native_password USING PASSWORD('')"
[ "$(sql 'SELECT 1')" = 1 ] || fail "root's password could not be taken away again"
sql "DELETE FROM maia.maia_viruses WHERE virus_name = 'Rescue-Test'; DROP TABLE maia.rescue_marker"
installed_check /tmp/rescue-kept.log

note "4. neither root's nor Maia's login works: --rescue clears the server only with MAIA_INSTALL_RESCUE_DBSERVER=erase"
echo "# rescue-test marker" >>"$conf/maia.conf"
for _u in $(sql "SELECT CONCAT(User, '@', QUOTE(Host)) FROM mysql.user WHERE User = 'maia'"); do
    sql "ALTER USER $_u IDENTIFIED BY '$(newpass)'"
done
sql "ALTER USER root@localhost IDENTIFIED VIA mysql_native_password USING PASSWORD('$(newpass)')"
sql 'SELECT 1' | grep -q -x 1 && fail "root still logs in without a password" || ok "root needs a password now, and Maia's login does not work"
n=$(backups)
tmpl "$(newpass)"
if MAIA_INSTALL_UNATTENDED=1 run_installer --rescue </dev/null >/tmp/rescue-refused.log 2>&1; then
    fail "the installer went on"
else
    ok "the installer stopped"
fi
sed -n '/The database server here/,$p' /tmp/rescue-refused.log | head -n 30
grep -q 'needs MAIA_INSTALL_RESCUE_DBSERVER=erase' /tmp/rescue-refused.log && grep -q 'other_app' /tmp/rescue-refused.log \
    && ok "it listed the databases, and asked for MAIA_INSTALL_RESCUE_DBSERVER=erase" \
    || fail "it did not list the databases, or did not ask for the setting"
grep -q 'rescue-test marker' "$conf/maia.conf" && [ -d "$datadir/other_app" ] && [ "$(backups)" = "$n" ] \
    && ok "nothing changed" || fail "something changed"

# a setting the server does not know, which would stop it starting again,
# and a stale lock file beside the socket
if [ -d /etc/mysql/mariadb.conf.d ]; then
    bad_cnf=/etc/mysql/mariadb.conf.d/99-rescue-test.cnf
elif [ -d /etc/my.cnf.d ]; then
    bad_cnf=/etc/my.cnf.d/rescue-test.cnf
elif [ -f /usr/pkg/etc/my.cnf ]; then
    bad_cnf=/usr/pkg/etc/my.cnf
else
    bad_cnf=/etc/my.cnf
fi
printf '\n[mysqld]\nrescue_test_unknown_setting = 1\n' >>"$bad_cnf"
: >/tmp/mysql.sock.lock

# ClamAV, which is cleared this time: its signatures are kept, the same files
echo "rescue-test marker" >"$clam_db/rescue-test.marker"
sigs_before=$(ls -i "$clam_db"/main.c[vl]d 2>/dev/null)
pass4=$(newpass)
tmpl "$pass4"
if MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_RESCUE_DBSERVER=erase run_installer --rescue \
        </dev/null >/tmp/rescue-erase.log 2>&1; then
    ok "with it, the installer ran to its end"
else
    fail "with it, the installer stopped with status $?"
    tail -n 40 /tmp/rescue-erase.log
fi
sed -n '/What --rescue does/,/Ready for a new install/p' /tmp/rescue-erase.log
erased "$datadir"
backup=$(ls -d /var/backups/maia-rescue-* 2>/dev/null | tail -n 1)
grep -q "moved the server's settings" /tmp/rescue-erase.log && grep -r -q rescue_test_unknown_setting "$backup/moved" \
    && ! grep -q -s rescue_test_unknown_setting "$bad_cnf" \
    && ok "the server's settings, with the setting it does not know, are in $backup/moved" \
    || fail "the server's settings were not moved aside, or the setting it does not know is still in $bad_cnf"
grep -q -e "the server's packages' own settings are back" -e "has no settings of its own" /tmp/rescue-erase.log \
    && ok "its packages' own settings were put back (none where the package has none: pkgsrc's MariaDB)" \
    || fail "its packages' own settings were not put back"
[ ! -e /tmp/mysql.sock.lock ] && ok "the stale lock file /tmp/mysql.sock.lock is gone" \
    || fail "the stale lock file /tmp/mysql.sock.lock is still there"
# (NetBSD: the server was of another release than the client, and could not have
# made its first tables)
if [ "${MAIA_TEST_MARIADB_MIXED:-0}" = 1 ]; then
    unset MAIA_TEST_MARIADB_MIXED
    grep -q "so the server $(mariadb_of client) takes its place" /tmp/rescue-erase.log && [ "$(mariadb_of server)" = "$(mariadb_of client)" ] \
        && ok "the server, which has no databases now, was replaced with the client's release, $(mariadb_of client)" \
        || fail "the server is $(mariadb_of server) still, and the client $(mariadb_of client)"
fi
grep -q 'the database server starts on the new data folder' /tmp/rescue-erase.log \
    && ok "--rescue saw the server start on its new, empty data folder" \
    || fail "--rescue did not see the server start on its new, empty data folder"
grep -q "$pass4" "$conf/maia.conf" && ! grep -q 'rescue-test marker' "$conf/maia.conf" \
    && ok "maia.conf is the new install's" || fail "maia.conf is not the new install's"
grep -q '^ok: ClamAV: its packages are removed' /tmp/rescue-erase.log \
    && grep -q '^ok: ClamAV: installed as on a new host' /tmp/rescue-erase.log \
    && ok "ClamAV's packages were removed, and installed as on a new host" \
    || fail "ClamAV's packages were not removed and installed"
grep -q 'rescue-test marker' "$clam_db/rescue-test.marker" 2>/dev/null && [ -n "$sigs_before" ] \
    && [ "$(ls -i "$clam_db"/main.c[vl]d 2>/dev/null)" = "$sigs_before" ] && ! ls -d "$clam_db".maia-rescue* >/dev/null 2>&1 \
    && ok "ClamAV's signatures in $clam_db are kept: the same files" \
    || fail "ClamAV's signatures in $clam_db were not kept (main was \"$sigs_before\", is \"$(ls -i "$clam_db"/main.c[vl]d 2>/dev/null)\")"
rm -f "$clam_db/rescue-test.marker"
# (a mail from cron may have come in while Maia's login did not work, above:
# maiad put it off, and the check at the end quotes that from the log)
sed '/lookup failed: SQL server(s) not reachable/d' /tmp/rescue-erase.log >/tmp/rescue-erase-read.log
# (and that mail waits in Postfix's queue for its next try. It goes through now,
# or the check at the end says so)
if ! postqueue -p 2>/dev/null | grep -i 'queue is empty' >/dev/null; then
    echo "mail that waited in Postfix's queue:"
    postqueue -p
    postqueue -f
    n=0
    until postqueue -p 2>/dev/null | grep -i 'queue is empty' >/dev/null || [ "$n" -ge 90 ]; do sleep 1; n=$((n + 1)); done
    echo "(after $n seconds: $(postqueue -p | tail -n 1))"
fi
installed_check /tmp/rescue-erase-read.log
finish
