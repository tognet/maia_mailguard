#!/bin/sh
# parts-and-test.sh: installs some of Maia's parts on this host, unattended
# (PARTS in installer.tmpl; docs/installer-questions.txt), and checks the
# result:
#
#   sh tests/parts-and-test.sh INSTALLER mx-scan|web|web-cron
#
#   mx-scan  the mail server and its scanner, with no web interface: maiad
#            runs, Postfix hands it mail, a GTUBE message sent through port
#            25 ends in the spam quarantine, and nothing of the web
#            interface is here
#            interface is here; cron runs sa-update, and restarts maiad
#            after it, and none of the maintenance jobs
#   web      the web interface alone: the login page and configtest.php
#            work, there is no maiad, and Postfix sends mail without a
#            content_filter, listening on this host only
#   web-cron the web interface with the maintenance jobs: the same, with
#            Maia's account, its scripts and what they need, and no maiad;
#            the five jobs are in the account's crontab, sa-update in
#            root's, and each job runs as cron runs it
#
# Then it runs the installer again, which upgrades what is here: nothing
# changes, and the part that is not here is shown as not here.
#
# INSTALLER is the installer's file: installers/debian-13.sh,
# installers/freebsd-15.sh, installers/openbsd.sh...
#
# A host with some of the parts has its database on another server. The
# test installs a database server here first, as that server would be, with
# a database for Maia: empty for a host that has Maia's scripts (the mail
# server and scanner, or the maintenance jobs), whose install loads Maia's
# tables (DB_LOAD_TABLES=yes); with Maia's tables for the web interface
# alone, as on a database server that mail servers use already.
#
# For a fresh system that is thrown away afterwards: the containers of the
# "linux-installers" workflow, the virtual machines of the BSDs'.
# Needs python3. Run as root, from the top of the source tree.
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
wait_until() {
    _limit=$1 _n=0
    shift
    while [ "$_n" -lt "$_limit" ]; do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 1
        _n=$((_n + 1))
    done
    return 1
}

installer=${1:?usage: sh tests/parts-and-test.sh installers/NAME.sh mx-scan|web|web-cron}
what=${2:?usage: sh tests/parts-and-test.sh installers/NAME.sh mx-scan|web|web-cron}
[ -f "$installer" ] || { echo "there is no $installer: run this from the top of the source tree" >&2; exit 2; }
case "$what" in
mx-scan) parts="mx scan" ;;
web) parts="web" ;;
web-cron) parts="web cron" ;;
*) echo "the parts are mx-scan, web or web-cron, not $what" >&2; exit 2 ;;
esac
case "$(head -n 1 "$installer")" in *bash*) run=bash ;; *) run=sh ;; esac
export MAIA_COMPOSER_REQUIRED=1

# this system: where Maia's files go, its account, the web server's group,
# Postfix's postconf, and how the test's own account is made
pc=postconf
pf_master=/etc/postfix/master.cf
conf=/etc/maia
web=/var/www/html/maia
scripts=/var/lib/maia/scripts
acct=maia
nologin=/usr/sbin/nologin
case "$(uname -s)" in
FreeBSD)
    release=$(freebsd-version -u 2>/dev/null || uname -r)
    platform="freebsd-${release%%-*}"
    conf=/usr/local/etc/maia-mailguard; web=/usr/local/www/maia-mailguard
    scripts=/usr/local/share/maia-mailguard/scripts; acct=vscan; www=www
    pf_master=/usr/local/etc/postfix/master.cf
    add_tester() { pw useradd tester -m -s /usr/sbin/nologin; }
    as_acct() { su -m "$acct" -c "$1"; }
    ;;
OpenBSD)
    platform="openbsd-$(uname -r)"
    web=/var/www/maia; acct=_maia; www=www; nologin=/sbin/nologin
    add_tester() { useradd -m -s /sbin/nologin tester; }
    as_acct() { su -s /bin/sh "$acct" -c "$1"; }
    ;;
NetBSD)
    PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH
    platform="netbsd-$(uname -r)"
    web=/var/www/maia; acct=_maia; www=www; nologin=/sbin/nologin
    pc="/usr/pkg/sbin/postconf -c /usr/pkg/etc/postfix"
    pf_master=/usr/pkg/etc/postfix/master.cf
    add_tester() { useradd -m -s /sbin/nologin tester; }
    as_acct() { su -m "$acct" -c "$1"; }
    ;;
*)
    platform=$(basename "$installer" .sh)
    if command -v apt-get >/dev/null 2>&1; then www=www-data
    elif command -v pacman >/dev/null 2>&1; then www=http
    else www=apache; fi
    add_tester() { useradd -m -s "$nologin" tester; }
    as_acct() { su -s /bin/sh "$acct" -c "$1"; }
    ;;
esac

host=parts
domain=maia.test
fqdn=$host.$domain
password=test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
dbname=maia_$(echo "$what" | tr -d -)
# (NetBSD's package has no python3, only python3.13)
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
[ -n "$python" ] || { echo "python3 is needed" >&2; exit 2; }
client=$(command -v mariadb || command -v mysql || echo mariadb)
sql() { "$client" -u root --batch --skip-column-names "$@"; }
http() {
    "$python" -c 'import sys, urllib.request
sys.stdout.write(urllib.request.urlopen(sys.argv[1], timeout=90).read().decode("utf-8", "replace"))' "$1" 2>&1
}
listens() {
    "$python" -c 'import socket, sys
socket.create_connection(("127.0.0.1", int(sys.argv[1])), 5).close()' "$1" 2>/dev/null
}

# ------------------------------------------------------------ the database
note "a database server, as the one this host's database is on"
{
    case "$(uname -s)" in
    FreeBSD)
        pkg install -y mysql84-server && sysrc mysql_enable=YES && service mysql-server start
        ;;
    OpenBSD)
        pkg_add -I mariadb-server && { [ -d /var/mysql/mysql ] || mariadb-install-db >/dev/null; } \
            && rcctl enable mysqld && rcctl start mysqld
        ;;
    NetBSD)
        # (pkgsrc's packages, from the mirror the installer uses, and
        # its rc.d script, as installers/netbsd.sh installs MariaDB)
        # (in a shell of its own: the installer's ok and fail are not this
        # test's)
        ( . ./netbsd/scripts/installer-lib.sh
          . ./netbsd/scripts/packages-lib.sh
          pkgin_mariadb mariadb-server ) \
            && install -o root -g wheel -m 555 /usr/pkg/share/examples/rc.d/mariadb /etc/rc.d/mariadb \
            && echo mariadb=YES >>/etc/rc.conf && /etc/rc.d/mariadb start
        ;;
    *)
        if command -v apt-get >/dev/null 2>&1; then
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -q && apt-get install -y -q mariadb-server && systemctl enable --now mariadb
        elif command -v pacman >/dev/null 2>&1; then
            pacman -Sy --noconfirm --needed mariadb \
                && mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql \
                && systemctl enable --now mariadb
        else
            yum install -y mariadb-server && systemctl enable --now mariadb
        fi
        ;;
    esac
} >/tmp/parts-db.log 2>&1 || { tail -n 20 /tmp/parts-db.log; fail "the database server could not be installed"; exit 1; }
client=$(command -v mariadb || command -v mysql || echo mariadb)
wait_until 90 sql -e 'SELECT 1' || { fail "the database server does not answer"; exit 1; }
# rows as large as the messages maiad keeps, as that server would be set
# (the installers set it for the one they install: db_packet_conf)
sql -e 'SET GLOBAL max_allowed_packet = 67108864' || fail "max_allowed_packet could not be set"
ok "a database server runs here"
note "an empty database $dbname, and its account"
if sql <<SQL
DROP DATABASE IF EXISTS $dbname;
CREATE DATABASE $dbname CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
DROP USER IF EXISTS '$dbname'@'localhost';
CREATE USER '$dbname'@'localhost' IDENTIFIED BY '$password';
GRANT CREATE, DROP, ALTER, INDEX, SELECT, INSERT, UPDATE, DELETE ON $dbname.* TO '$dbname'@'localhost';
SQL
then
    ok "the database $dbname is there, empty"
    if [ "$what" = web ]; then
        schema=files/maia-mysql-linux.sql
        [ "$(uname -s)" = FreeBSD ] && schema=files/maia-mysql-freebsd.sql
        sql "$dbname" <"$schema" && ok "it has Maia's tables, from $schema" || fail "Maia's tables could not be loaded"
    fi
else
    fail "the database $dbname could not be made"
    exit 1
fi

# -------------------------------------------------------------- the install
note "$installer, unattended: PARTS=$parts"
cat >installer.tmpl <<TMPL
HOST=$host
FQDN=$fqdn
DOMAIN=$domain
DBSERVER=localhost
DBUSER=$dbname
DBNAME=$dbname
MAIAPASS=$password
WEBSRV=$fqdn
PARTS=$parts
TMPL
[ "$what" = web ] || echo DB_LOAD_TABLES=yes >>installer.tmpl
sh tests/host-state.sh before
failures=$((failures + $?))
MAIA_INSTALL_UNATTENDED=1 "$run" "$installer" </dev/null >/tmp/parts-install.log 2>&1
status=$?
if [ "$status" = 0 ]; then
    ok "the installer ran to its end"
else
    fail "the installer stopped with status $status"
    grep -v -e '^Get:' -e '^Selecting' -e '^Preparing' -e '^Unpacking' -e '^Setting up' \
        -e '^Processing' /tmp/parts-install.log | cut -c1-240 | tail -n 80
fi
sed -n '/The install is done/,$p' /tmp/parts-install.log | cut -c1-200
sh tests/host-state.sh after /tmp/parts-install.log
failures=$((failures + $?))
[ "$(sql -e 'SHOW TABLES' "$dbname" | wc -l)" -gt 20 ] && ok "the database has Maia's tables" \
    || fail "the database $dbname has not got Maia's tables"

# --------------------------------------------------------------- what is here
# the crontabs: Maia's five jobs in its account's, on the host that has the
# maintenance jobs; sa-update in root's where SpamAssassin's rules are
jobs_in() {
    crontab -u "$1" -l 2>/dev/null | grep -c -E "^[0-9][0-9,* ]*[[:space:]]$scripts/(process-quarantine|stats-snapshot|expire-quarantine-cache|load-sa-rules|send-quarantine-digests)\.pl > /dev/null\$"
}
note "what is here"
if [ "$what" != mx-scan ]; then
    got=$(ls -l "$web/config.php" 2>&1 | awk '{print $1, $3 ":" $4}')
    [ "$got" = "-rw-r----- root:$www" ] && ok "config.php is root:$www, mode 640" \
        || fail "config.php is '$got', not '-rw-r----- root:$www'"
    listens 10024 && fail "something answers on maiad's port, 10024" || ok "no maiad answers on port 10024"
    if [ "$what" = web ]; then
        [ ! -e /usr/local/sbin/maiad ] && [ ! -e "$conf/maiad.conf" ] && ! id "$acct" >/dev/null 2>&1 \
            && ok "there is no maiad, no maiad.conf and no $acct account" \
            || fail "maiad, maiad.conf or the $acct account is here"
        [ "$(jobs_in root)" = 0 ] && ! crontab -u root -l 2>/dev/null | grep -q sa-update \
            && ok "cron runs nothing of Maia's here" || fail "root's crontab has jobs of Maia's"
    else
        [ ! -e /usr/local/sbin/maiad ] && [ ! -e "$conf/maiad.conf" ] \
            && ok "there is no maiad and no maiad.conf" || fail "maiad or maiad.conf is here"
        id "$acct" >/dev/null 2>&1 && [ -x "$scripts/process-quarantine.pl" ] && [ -f "$conf/maia.conf" ] \
            && ok "the $acct account, Maia's scripts and maia.conf are here" \
            || fail "the $acct account, Maia's scripts or maia.conf is not here"
        ct=$(crontab -u "$acct" -l 2>/dev/null)
        if [ "$(jobs_in "$acct")" = 5 ] && printf '%s\n' "$ct" | grep -q '^# begin_maia_cron$' \
                && printf '%s\n' "$ct" | grep -q "^#9 21 \* \* 1[[:space:]]$scripts/send-quarantine-reminders.pl"; then
            ok "the crontab of $acct has Maia's five jobs, and the weekly reminder commented out"
        else
            fail "the crontab of $acct does not have Maia's jobs as the installer sets them up:"
            printf '%s\n' "$ct" | sed 's/^/  /'
        fi
        rt=$(crontab -u root -l 2>/dev/null)
        printf '%s\n' "$rt" | grep -q -E '^3 3 \* \* \*[[:space:]]/[^ ]*/sa-update > /dev/null$' \
            && ok "root's crontab runs sa-update each night, with no maiad to restart" \
            || { fail "root's crontab does not run sa-update so:"; printf '%s\n' "$rt" | sed 's/^/  /'; }
        grep -q "cron runs Maia's maintenance jobs, from the crontab of" /tmp/parts-install.log \
            && grep -q 'This host runs them: the' /tmp/parts-install.log \
            && ok "the installer says so, where it sets them up and at its end" \
            || fail "the installer does not say that it set the maintenance jobs up"
        # SpamAssassin's Bayes data and TxRep, in Maia's database
        sh tests/sa-sql-test.sh /tmp/parts-install.log cron
        failures=$((failures + $?))
        # each job once, as cron runs it: as the account, with the crontab's PATH
        cron_path=$(printf '%s\n' "$ct" | sed -n 's/^PATH=//p')
        : >/tmp/parts-cron-stderr.log
        for job in process-quarantine stats-snapshot expire-quarantine-cache load-sa-rules send-quarantine-digests; do
            if as_acct "PATH=$cron_path $scripts/$job.pl" >"/tmp/parts-cron-$job.log" 2>"/tmp/parts-cron-$job.err"; then
                ok "$job.pl runs as $acct, as cron runs it"
            else
                fail "$job.pl, as cron runs it, stopped with status $?: $(cat "/tmp/parts-cron-$job.log" "/tmp/parts-cron-$job.err" | tail -n 3 | cut -c1-200 | tr '\n' ' ')"
            fi
            grep -v '^[[:space:]]*$' "/tmp/parts-cron-$job.log" | head -n 5 | sed "s/^/  $job.pl: /"
            # what a job says on stderr, cron mails to the account at each
            # run: checked with the warnings, below
            sed "s/^/$job.pl: /" "/tmp/parts-cron-$job.err" >>/tmp/parts-cron-stderr.log
        done
    fi
    [ -z "$($pc -h content_filter)" ] && ok "Postfix has no content_filter" \
        || fail "Postfix hands mail to $($pc -h content_filter)"
    [ "$($pc -h inet_interfaces)" = loopback-only ] && ok "Postfix listens on this host only" \
        || fail "Postfix listens on $($pc -h inet_interfaces)"
    grep -q '^127\.0\.0\.1:10025[[:space:]]' "$pf_master" && ok "Postfix takes mail on 127.0.0.1:10025" \
        || fail "master.cf has no 127.0.0.1:10025 service"

    note "mail the web interface sends"
    id tester >/dev/null 2>&1 || add_tester >/dev/null 2>&1
    sent() {
        "$python" - "$fqdn" <<'PY'
import smtplib, sys
s = smtplib.SMTP("127.0.0.1", 10025, timeout=30)
s.sendmail("maia@" + sys.argv[1], ["tester@" + sys.argv[1]],
           "From: maia@%s\r\nTo: tester@%s\r\nSubject: through 10025\r\n\r\nAs the web interface sends it.\r\n"
           % (sys.argv[1], sys.argv[1]))
s.quit()
PY
    }
    sent && ok "127.0.0.1:10025 takes the mail" || fail "127.0.0.1:10025 does not take the mail"
    queue_empty() { postqueue -p 2>&1 | grep -q 'Mail queue is empty'; }
    if wait_until 60 queue_empty; then
        ok "Postfix delivered it: its queue is empty"
    else
        fail "mail waits in Postfix's queue:"; postqueue -p 2>&1 | head -n 20
    fi

    note "the web interface"
    page=$(http "http://127.0.0.1/maia/login.php")
    if echo "$page" | grep -q 'id="loginform"'; then
        ok "the login page is served"
    else
        fail "no login form at http://127.0.0.1/maia/login.php: $(echo "$page" | head -n 5 | cut -c1-200)"
    fi
    page=$(http "http://127.0.0.1/maia/admin/configtest.php")
    printf '%s\n' "$page" >/tmp/parts-configtest-php.html
    echo "$page" | sed -e 's/<[^>]*>/ /g' -e 's/&nbsp;/ /g' | tr -s ' \t' ' ' | grep -v '^ *$' | cut -c1-160 | head -n 80
    if echo "$page" | grep -q -i -e 'Fatal error' -e 'Parse error' -e 'Uncaught'; then
        fail "admin/configtest.php ends in a PHP error"
    elif ! echo "$page" | grep -q -i 'mcrypt'; then
        fail "admin/configtest.php did not run to its end: no mcrypt row"
    elif echo "$page" | grep -q -i 'FAILED'; then
        fail "admin/configtest.php reports a failure, above"
    else
        ok "admin/configtest.php has nothing to complain about"
    fi
    set -- install:/tmp/parts-install.log configtest.php:/tmp/parts-configtest-php.html
    [ "$what" = web-cron ] && set -- "$@" cron:/tmp/parts-cron-stderr.log
else
    [ ! -e "$web/config.php" ] && [ ! -e "$web/login.php" ] && ok "nothing of the web interface is in $web" \
        || fail "the web interface is in $web"
    wait_until 120 listens 10024 && ok "maiad answers on port 10024" || fail "maiad does not answer on port 10024"
    got=$($pc -h content_filter)
    [ "$got" = "maia:[127.0.0.1]:10024" ] && ok "Postfix hands mail to maiad" \
        || fail "Postfix's content_filter is '$got'"
    [ "$(jobs_in "$acct")" = 0 ] && ! crontab -u "$acct" -l 2>/dev/null | grep -q begin_maia_cron \
        && grep -q 'no maintenance jobs are set up here' /tmp/parts-install.log \
        && ok "none of the maintenance jobs are set up here, and the installer says so" \
        || fail "the maintenance jobs are in the crontab of $acct, or the installer does not say they are not"
    crontab -u root -l 2>/dev/null | grep -q -E '^3 3 \* \* \*[[:space:]]/[^ ]*/sa-update > /dev/null && .*maiad' \
        && ok "root's crontab runs sa-update each night, and restarts maiad when it fetched new rules" \
        || { fail "root's crontab does not run sa-update so:"; crontab -u root -l 2>&1 | sed 's/^/  /'; }
    # (what it finds that is not OK is checked with the warnings, below)
    "$scripts/configtest.pl" >/tmp/parts-configtest.log 2>&1
    echo "configtest.pl: status $?, $(grep -c -e ': OK' -e 'PASSED' /tmp/parts-configtest.log) rows OK or PASSED"

    note "mail through Postfix and the scanner"
    id tester >/dev/null 2>&1 || add_tester >/dev/null 2>&1
    if "$scripts/maiadbtool.pl" --add-domain "$fqdn" >/tmp/parts-add-domain.log 2>&1; then
        ok "maiadbtool.pl added the domain $fqdn"
    else
        fail "maiadbtool.pl --add-domain: $(tail -n 5 /tmp/parts-add-domain.log | tr '\n' ' ')"
    fi
    echo "UPDATE policy SET virus_lover = 'N', spam_lover = 'N', banned_files_lover = 'Y', bad_header_lover = 'Y',
              bypass_virus_checks = 'N', bypass_spam_checks = 'N', bypass_banned_checks = 'Y', bypass_header_checks = 'Y',
              discard_viruses = 'N', discard_spam = 'N', spam_modifies_subj = 'N',
              spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5;" | sql "$dbname" \
        || fail "the policies could not be set"
    quarantined() {
        [ "$(echo "SELECT COUNT(*) FROM maia_mail m JOIN maia_mail_recipients r ON r.mail_id = m.id
                    WHERE m.subject = '$1' AND r.type IN ($2);" | sql "$dbname" | tr -d '[:space:]')" = 1 ]
    }
    for kind in spam virus; do
        subject="Maia parts test, $kind"
        case "$kind" in spam) type="'S'" ;; *) type="'V'" ;; esac
        if "$python" tests/freebsd/send-mail.py --to "tester@$fqdn" --kind "$kind" --subject "$subject"; then
            ok "$subject: accepted by Postfix"
            wait_until 300 quarantined "$subject" "$type" && ok "$subject: in the quarantine" \
                || fail "$subject: not in the quarantine"
        else
            fail "$subject: not accepted"
        fi
    done
    # SpamAssassin's Bayes data and TxRep, in Maia's database
    sh tests/sa-sql-test.sh /tmp/parts-install.log scanned
    failures=$((failures + $?))
    set -- install:/tmp/parts-install.log configtest.pl:/tmp/parts-configtest.log
fi

# ------------------------------------------------------- the installer again
note "the installer again, which upgrades: nothing changes"
cp installer.tmpl /tmp/parts-installer.tmpl
printf 'UPGRADE\n' >installer.tmpl
MAIA_INSTALL_UNATTENDED=1 "$run" "$installer" </dev/null >/tmp/parts-upgrade.log 2>&1
status=$?
sed -n '/What this host does/,/^$/p;/The upgrade is done/,$p' /tmp/parts-upgrade.log | cut -c1-200
[ "$status" = 0 ] && ok "the upgrade ran to its end" || { fail "the upgrade stopped with status $status"; tail -n 30 /tmp/parts-upgrade.log; }
if [ "$what" != mx-scan ]; then
    if [ "$what" = web-cron ]; then
        grep -q -E '^  cron +in use' /tmp/parts-upgrade.log && ok "the maintenance jobs are shown as in use" \
            || fail "the upgrade does not show the maintenance jobs as in use"
    fi
    grep -q -E '^  scan +not here' /tmp/parts-upgrade.log && grep -q -E '^  web +in use' /tmp/parts-upgrade.log \
        && ok "the scanner is shown as not here, the web interface as in use" \
        || fail "the upgrade does not show the scanner as not here and the web interface as in use"
    grep -q -e 'nothing needed changing' -e 'Replaced: 0 files; new: 0 ' /tmp/parts-upgrade.log \
        && ok "nothing needed changing" || fail "the upgrade changed something"
    # (config.php as the installer wrote it is not one the site changed: no
    # .pkgnew beside it. FreeBSD's installer fills in a placeholder of the
    # template's own, and Arch's sets its Smarty path: the upgrade knows
    # both, upgrade/merge-site-settings.pl.)
    if grep -q 'Kept as they are' /tmp/parts-upgrade.log; then
        fail "the upgrade takes a file the installer wrote for one the site changed, and put a .pkgnew beside it:"
        sed -n '/Kept as they are/,/^$/p' /tmp/parts-upgrade.log
        for _d in /var/backups/maia-upgrade-*/diffs; do
            [ -d "$_d" ] && find "$_d" -type f -exec cat {} + | head -n 40
        done
    else
        ok "the upgrade finds config.php as this version would write it: no .pkgnew"
    fi
    grep -q -e '-X content_filter' /tmp/parts-upgrade.log && fail "the upgrade says to take out a content_filter there is not" \
        || ok "the upgrade says nothing about a content_filter"
else
    grep -q -E '^  web +not here' /tmp/parts-upgrade.log && grep -q -E '^  scan +in use' /tmp/parts-upgrade.log \
        && ok "the web interface is shown as not here, the scanner as in use" \
        || fail "the upgrade does not show the web interface as not here and the scanner as in use"
fi

# (maia.conf as the installer wrote it, the scripts' lock folder too on a
# host with no maiad, is not one the site changed: no .pkgnew beside it)
if [ "$what" != web ]; then
    grep -q "^  $conf/maia.conf\$" /tmp/parts-upgrade.log || [ -e "$conf/maia.conf.pkgnew" ] \
        && fail "the upgrade takes maia.conf for one the site changed, and put a .pkgnew beside it" \
        || ok "the upgrade finds maia.conf as this version would write it"
fi

# What the installer and the upgrade warned about, each checked against
# tests/expected-warnings.txt
note "warnings"
if sh tests/warnings.sh "$platform" "$@" upgrade:/tmp/parts-upgrade.log; then
    ok "nothing warned of but what tests/expected-warnings.txt lists"
else
    fail "warnings that tests/expected-warnings.txt does not list, above"
fi

if [ "$what" != mx-scan ]; then
    note "HTTPS for the web interface"
    # (with the install's own answers)
    cp installer.tmpl /tmp/parts-upgrade.tmpl
    cp /tmp/parts-installer.tmpl installer.tmpl
    sh tests/https-test.sh /tmp/parts-install.log
    failures=$((failures + $?))
    cp /tmp/parts-upgrade.tmpl installer.tmpl
fi

# ./install --check, on a host with some of the parts
note "./install --check"
CHECK_SECTIONS=6 sh tests/check-and-test.sh whole
failures=$((failures + $?))

# (all of the above is unattended: with someone there, both show the parts that
# are here as a list to tick)
note "./install and ./install --check with their questions, on a terminal"
case "$what" in mx-scan) roles=scan ;; web) roles=web ;; *) roles="web cron" ;; esac
sh tests/check-and-test.sh asked "$roles"
failures=$((failures + $?))

if [ "$what" != mx-scan ]; then
    note "a content_filter left over from before 1.0.6: the upgrade says how to take it out"
    $pc -e 'content_filter=maia:[127.0.0.1]:10024'
    MAIA_INSTALL_UNATTENDED=1 "$run" "$installer" </dev/null >/tmp/parts-upgrade-filter.log 2>&1
    sed -n '/The upgrade is done/,$p' /tmp/parts-upgrade-filter.log | cut -c1-200
    grep -q -e '-X content_filter' /tmp/parts-upgrade-filter.log && ok "the upgrade says how to take it out" \
        || fail "the upgrade says nothing about the content_filter"
    [ "$($pc -h content_filter)" = 'maia:[127.0.0.1]:10024' ] && ok "and leaves Postfix as it is" \
        || fail "the upgrade changed Postfix's content_filter"
    $pc -X content_filter

    # The exchange login method is gone in 1.0.6: a config.php that still
    # names it is said, and left as it is
    note "a config.php that logs users in with the exchange method: the upgrade says to use imap"
    cfg=$web/config.php
    cp -p "$cfg" /tmp/parts-config.php-before
    perl -pi -e 's/^(\s*)\$auth_method\s*=.*/$1\$auth_method = "exchange";/' "$cfg"
    MAIA_INSTALL_UNATTENDED=1 "$run" "$installer" </dev/null >/tmp/parts-upgrade-exchange.log 2>&1
    sed -n '/The upgrade is done/,$p' /tmp/parts-upgrade-exchange.log | cut -c1-200
    grep -q 'logs users in with the exchange method, which this version removed' /tmp/parts-upgrade-exchange.log \
        && grep -q 'auth_method = "imap";' /tmp/parts-upgrade-exchange.log \
        && ok "the upgrade says the exchange method is gone, and to use imap" \
        || fail "the upgrade says nothing about the exchange method"
    grep -q '^ *\$auth_method = "exchange";$' "$cfg" && ok "and leaves config.php as it is" \
        || fail "the upgrade changed config.php"
    sh ./install --check --unattended >/tmp/parts-check.log 2>&1
    grep -q 'logs users in with the exchange method' /tmp/parts-check.log && ok "so does ./install --check" \
        || { fail "./install --check says nothing about the exchange method"; tail -n 20 /tmp/parts-check.log; }
    cp -p /tmp/parts-config.php-before "$cfg"
fi

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed with $installer, PARTS=$parts"
    exit 1
fi
echo "all checks passed with $installer, PARTS=$parts"
