#!/bin/bash
# Installs Maia Mailguard on this Linux system with the installer for it,
# unattended, and then sends mail through it.
#
# For a fresh system that is thrown away afterwards, such as the container of
# the "linux-installers" workflow: it installs packages, changes Postfix and
# Apache, and creates a database and an account. Run as root, from the top of
# the source tree, naming the installer or letting /etc/os-release pick it:
#
#   bash tests/linux/install-and-test.sh [debian-12|rocky-9|arch|...]
#
# Needs python3 besides what the installer brings.
#
# With MAIA_TEST_INSTALLED=1 it installs nothing and tests the install that is
# there: tests/linux/upgrade-and-test.sh tests an upgraded one so. For a host
# upgraded from an earlier layout (tests/linux/legacy-upgrade-and-test.sh),
# MAIA_TEST_NO_WEB=1 leaves out the web interface, MAIA_TEST_USER names the
# account maiad runs as (maia) and MAIA_TEST_TMP its temporary folder
# (/var/lib/maia/tmp).
#
# With MAIA_TEST_DB=pgsql (Debian and Ubuntu) the database is PostgreSQL's,
# on a server that the test sets up here and the installer reaches over TCP
# at 127.0.0.1, as it would one on another server: an empty database, which
# the installer is run against twice. Without DB_LOAD_TABLES in
# installer.tmpl it has to stop, with nothing changed in the database; with
# DB_LOAD_TABLES=yes it loads Maia's tables and installs.
#
# With MAIA_TEST_DELIVERY=server, filtered mail for the mail domain goes on
# to another mail server (DELIVERY=server in installer.tmpl), which
# tests/smtp-sink.py stands in for, on 127.0.0.1:2525: Postfix takes the
# domain, and its transport, from Maia's table of domains.
#
# With MAIA_TEST_DELIVERY=local, the mail domain's mail is delivered to
# mailboxes on this host (DELIVERY=local): the test's mail goes to
# tester@maia.test, into ~tester/Maildir, and tests/mailboxes-test.sh checks
# the certificate, Postfix's submission port, Dovecot, and the web
# interface's logins, which Dovecot checks.
#
# With MAIA_TEST_FIREWALLD=1 (the RHEL family) a firewalld runs on this host
# before the installer, which then opens the ports in it (tests/host-state.sh).
#
# With MAIA_TEST_INTERRUPT=1 the installer is stopped on its way first, and
# run again (interrupted_install, below; frontend/unfinished.sh).
set -u
no_web=${MAIA_TEST_NO_WEB:-0}
db_mode=${MAIA_TEST_DB:-mysql}
delivery=${MAIA_TEST_DELIVERY:-none}
# SpamAssassin is the release that files/spamassassin.pin names, as every
# install has it (docs/spamassassin-source.txt); with MAIA_TEST_SA=package,
# installer.tmpl keeps the system's package (SPAMASSASSIN=package).
sa_mode=${MAIA_TEST_SA:-release}
daemon_user=${MAIA_TEST_USER:-maia}
maiad_tmp=${MAIA_TEST_TMP:-/var/lib/maia/tmp}

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
# when the test started: what maiad logs from then on is checked for virus
# scanners that failed
test_started=$(date '+%Y-%m-%d %H:%M:%S')
# admin/configtest.php's page, for tests/warnings.sh
rm -f /tmp/configtest-php.html
# wait_until SECONDS COMMAND...: try the command once a second.
wait_until() {
    local limit=$1 n=0
    shift
    while [ "$n" -lt "$limit" ]; do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 1
        n=$((n + 1))
    done
    return 1
}
# sql: SQL from standard input, run in Maia's database; its rows, tab-separated
sql() {
    if [ "$db_mode" = pgsql ]; then
        PGPASSWORD=$password psql -h 127.0.0.1 -U "$dbuser" -d "$dbname" -q -A -t -F "$(printf '\t')"
    else
        $(command -v mariadb || echo mysql) --batch --skip-column-names "$dbname"
    fi
}
# delivery_lines: where filtered mail goes, added to installer.tmpl
delivery_lines() {
    case "$delivery" in
        server) printf 'MAILDOMAIN=%s\nDELIVERY=server\nNEXTHOP=127.0.0.1:2525\n' "$domain" >>installer.tmpl ;;
        local) printf 'MAILDOMAIN=%s\nDELIVERY=local\n' "$domain" >>installer.tmpl ;;
    esac
}
# pg_server: PostgreSQL's server set up on this host, standing for one on
# another server: an account with the test's password, and an empty
# database that it owns, reached over TCP
pg_server() {
    note "a PostgreSQL server, with an empty database"
    case "$family" in
        debian) DEBIAN_FRONTEND=noninteractive apt-get install -y -q postgresql >/tmp/pg-install.log 2>&1 ;;
        *) echo "MAIA_TEST_DB=pgsql is for Debian and Ubuntu" >&2; exit 2 ;;
    esac
    if [ $? = 0 ]; then ok "PostgreSQL's server is installed"; else fail "PostgreSQL's server could not be installed: $(tail -n 3 /tmp/pg-install.log)"; fi
    systemctl start postgresql >/dev/null 2>&1
    if wait_until 60 su postgres -c "psql -q -c 'SELECT 1'"; then ok "it runs"; else fail "it does not run"; fi
    su postgres -c "psql -q -v ON_ERROR_STOP=1" <<SQL || fail "the account and the database could not be made"
CREATE ROLE $dbuser LOGIN PASSWORD '$(printf '%s' "$password" | sed "s/'/''/g")';
CREATE DATABASE $dbname OWNER $dbuser ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C';
SQL
    if [ "$(echo "SELECT COUNT(*) FROM pg_tables WHERE schemaname = 'public';" | sql | tr -d '[:space:]')" = 0 ]; then
        ok "the account $dbuser reaches its database over TCP, which has no tables"
    else
        fail "the account $dbuser cannot reach an empty database over TCP"
    fi
}

# install_timed INSTALLER: runs the installer unattended, with its output in
# /tmp/install.log as before (tests/warnings.sh reads it from its start), and
# a copy in /tmp/install-times.log with the time each line came, in seconds
# since the epoch (bash's own clock: printf %(%s)T forks nothing). Its exit
# status is install_status, the time it ended install_ended. If it still runs after install_watch seconds,
# what it is doing is shown once: an installer that hangs until the job's
# time limit would otherwise show nothing at all.
install_watch=1200
install_timed() {
    : >/tmp/install.log
    : >/tmp/install-times.log
    install_started=$(printf '%(%s)T' -1)
    { MAIA_INSTALL_UNATTENDED=1 bash "$1" </dev/null 2>&1; printf '%s %(%s)T\n' "$?" -1 >/tmp/install.status; } \
        | while IFS= read -r line || [ -n "$line" ]; do
            printf '%s\n' "$line" >>/tmp/install.log
            printf '%(%s)T %s\n' -1 "$line" >>/tmp/install-times.log
        done &
    local pipe=$! n=0
    while kill -0 "$pipe" 2>/dev/null; do
        sleep 5
        n=$((n + 5))
        if [ "$n" = "$install_watch" ] && kill -0 "$pipe" 2>/dev/null; then
            install_report
        fi
    done
    wait "$pipe"
    read -r install_status install_ended </tmp/install.status 2>/dev/null \
        || { install_status=unknown; install_ended=$(printf '%(%s)T' -1); }
}
# interrupted_install: with MAIA_TEST_INTERRUPT=1: another program has the
# packages when the install begins, which waits for it (Debian, Ubuntu); and it
# is stopped once maiad runs and the database is made. The install that
# follows is given another password, and starts it again.
interrupted_install() {
    local pid n=0 first=$password
    note "an install that is stopped on its way"
    if [ "$family" = debian ]; then
        perl -e 'use Fcntl; open(my $f, ">>", "/var/lib/dpkg/lock-frontend") or die;
            my $l = pack("s s l! l! i", F_WRLCK, 0, 0, 0, 0);
            fcntl($f, F_SETLK, $l) or die "no lock: $!"; print "held\n"; close STDOUT; sleep 40' >/tmp/lock-held 2>&1 &
        sleep 2
        grep -q held /tmp/lock-held && ok "another program has the packages, for 40 seconds" || fail "the lock could not be taken: $(cat /tmp/lock-held)"
    fi
    MAIA_INSTALL_UNATTENDED=1 setsid bash "installers/$installer.sh" </dev/null >/tmp/install-first.log 2>&1 &
    pid=$!
    while [ "$n" -lt 1500 ] && kill -0 "$pid" 2>/dev/null && ! grep -q "^==> Preparing the web interface" /tmp/install-first.log; do sleep 1; n=$((n + 1)); done
    sleep 1
    kill -TERM -- "-$pid" 2>/dev/null
    wait "$pid"
    echo "it was stopped after $n s, with status $?"
    tail -n 12 /tmp/install-first.log
    grep -q 'THE INSTALL DID NOT COME TO ITS END' /tmp/install-first.log && ok "it says that it did not come to its end" || fail "it does not say that it did not come to its end"
    [ -f /var/backups/maia-install-unfinished ] && ok "and that is on record" || fail "and there is no record of it"
    if [ "$family" = debian ]; then
        grep -q 'Another program installs packages on this host now' /tmp/install-first.log && grep -q '^It is done, after [1-9]' /tmp/install-first.log \
            && ! grep -q 'Could not get lock' /tmp/install-first.log \
            && ok "it waited for the program that had the packages" || fail "it did not wait for the program that had the packages: $(grep -m 3 -e lock -e 'Another program' /tmp/install-first.log)"
    fi
    password="${first}-again"
    sed -i '/^MAIAPASS=/d' installer.tmpl
    printf 'MAIAPASS=%s\n' "$password" >>installer.tmpl
    note "and the install that starts it again"
}
# install_report: what a slow installer is doing: its processes, the
# connections out of this system, what dnf last fetched and from where, and
# the installer's last lines.
install_report() {
    echo "--- the installer still runs after $((install_watch / 60)) minutes: what it is doing"
    ps -e --forest -o pid,etimes,args 2>/dev/null | grep -v -E '\[.*\]$' | cut -c1-200 | tail -n 40
    if command -v ss >/dev/null 2>&1; then
        echo "--- connections out of this system"
        ss -t -n state established 2>/dev/null | head -n 20
    fi
    for f in /var/log/dnf.librepo.log /var/log/dnf5.log /var/log/dnf.log; do
        [ -s "$f" ] || continue
        echo "--- the last of $f"
        tail -n 15 "$f" | cut -c1-200
    done
    echo "--- the installer's last lines"
    tail -n 15 /tmp/install.log | tr '\r' '\n' | grep -v '^$' | tail -n 15 | cut -c1-200
    echo "--- (the installer goes on)"
}
# install_pauses: how long the installer took, and its five longest pauses,
# each with the line it had written last, from /tmp/install-times.log.
install_pauses() {
    local ended=$install_ended
    echo "--- the installer took $(( (ended - install_started) / 60 )) min $(( (ended - install_started) % 60 )) s; its longest pauses:"
    awk -v start="$install_started" -v end="$ended" '
        function show(gap, line) { sub(/.*\r/, "", line); printf "%5d s after: %s\n", gap, substr(line, 1, 180) }
        { t = $1; line = $0; sub(/^[0-9]+ /, "", line)
          gap = t - (NR == 1 ? start : prev); if (gap > 0) show(gap, NR == 1 ? "(the start)" : prevline)
          prev = t; prevline = line }
        END { if (NR > 0 && end - prev > 0) show(end - prev, prevline " (the last line)") }
    ' /tmp/install-times.log | sort -rn | head -n 5
}
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f installers/debian-12.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The PEAR modules must come from Composer, not files/pear: a system where
# Composer does not work shows here (composer_fallback, in installer-lib.sh).
export MAIA_COMPOSER_REQUIRED=1

if [ $# -gt 0 ]; then
    installer=$1
else
    # as ./install looks: an installer for every release (arch, fedora),
    # else one for this release (debian-13)
    . /etc/os-release
    if [ -f "installers/$ID.sh" ]; then installer=$ID; else installer=$ID-${VERSION_ID%%.*}; fi
fi
[ -f "installers/$installer.sh" ] || { echo "there is no installer installers/$installer.sh" >&2; exit 2; }
case "$installer" in
    rocky-*|almalinux-*|centos-*|rhel-*|fedora)
             family=rhel;   clamd_group=virusgroup; web_user=apache ;;
    arch)    family=arch;   clamd_group=clamav;     web_user=http ;;
    *)       family=debian; clamd_group=clamav;     web_user=www-data ;;
esac

host=mx
domain=maia.test
fqdn=$host.$domain
# (names of its own, and a password with every character that means something
# to a shell, to SQL, or to Perl's, PHP's and Postfix's files)
dbname=maia_mail
dbuser=maia_app
password="te'st\"=\\\$#&%-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"

if [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
    # tests/linux/upgrade-and-test.sh: the install is there already, upgraded
    note "$(. /etc/os-release; echo "$PRETTY_NAME"): the install that is here"
    # (the database and its login, as this host's maia.conf has them)
    eval "$(perl -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my @v = (dbname => $dsn =~ /^DBI:\w+:(?:.*?(?:database|dbname)=)?([^:;]+)/i ? $1 : "", dbuser => $username, password => $password);
        while (my ($n, $v) = splice(@v, 0, 2)) { $v =~ s/\x27/\x27\\\x27\x27/g; print "$n=\x27$v\x27\n" }' /etc/maia/maia.conf)"
else
    note "$(. /etc/os-release; echo "$PRETTY_NAME"): installers/$installer.sh, unattended"
    if [ "$db_mode" = pgsql ]; then
        pg_server
        cat >installer.tmpl <<TMPL
HOST=$host
FQDN=$fqdn
DOMAIN=$domain
DBSERVER=127.0.0.1
DBUSER=$dbuser
DBNAME=$dbname
MAIAPASS=$password
WEBSRV=$fqdn
DBTYPE=pgsql
TMPL
        delivery_lines
        # an empty database, and no DB_LOAD_TABLES: the installer stops
        note "the installer, without DB_LOAD_TABLES"
        MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/install-stop.log 2>&1
        stop_status=$?
        grep -E '^(warning|error): ' /tmp/install-stop.log
        if [ "$stop_status" != 0 ] && grep -q 'DB_LOAD_TABLES=yes' /tmp/install-stop.log; then
            ok "it stops at the empty database, saying how to have the tables loaded"
        else
            fail "it did not stop at the empty database (status $stop_status)"
            tail -n 20 /tmp/install-stop.log
        fi
        if [ "$(echo "SELECT COUNT(*) FROM pg_tables WHERE schemaname = 'public';" | sql | tr -d '[:space:]')" = 0 ]; then
            ok "the database is as it was: no tables"
        else
            fail "the database has tables after the installer stopped"
        fi
        if [ ! -e /etc/maia/maia.conf ] && [ ! -e /usr/local/sbin/maiad ]; then
            ok "nothing of Maia's is installed yet"
        else
            fail "the installer installed Maia's configuration or maiad before it stopped"
        fi
        echo "DB_LOAD_TABLES=yes" >>installer.tmpl
        # everything but the database on this host, as the installer's
        # questions write it: the maintenance jobs are this host's
        echo "PARTS=mx scan web cron" >>installer.tmpl
        note "the installer, with DB_LOAD_TABLES=yes"
    else
        cat >installer.tmpl <<TMPL
HOST=$host
FQDN=$fqdn
DOMAIN=$domain
DBSERVER=localhost
DBUSER=$dbuser
DBNAME=$dbname
MAIAPASS=$password
WEBSRV=$fqdn
DB_INSTALL
TMPL
        delivery_lines
    fi
    [ "$sa_mode" = package ] && echo "SPAMASSASSIN=package" >>installer.tmpl
    # (KAM's rules from the start, on one of the systems)
    [ "$db_mode" = pgsql ] && echo "SA_CHANNELS=kam" >>installer.tmpl
    # what is this host's own, before (tests/host-state.sh)
    sh tests/host-state.sh before
    failures=$((failures + $?))
    [ "${MAIA_TEST_INTERRUPT:-0}" = 1 ] && interrupted_install
    install_timed "installers/$installer.sh"
    if [ "$install_status" = 0 ]; then
        ok "the installer ran to its end"
    else
        fail "the installer stopped with status $install_status"
    fi
    install_pauses
    if [ "${MAIA_TEST_INTERRUPT:-0}" = 1 ]; then
        grep -q '^warning: The install that began here on .* did not come to its end: it stopped at' /tmp/install.log \
            && grep -q '^It is started again, over what is here' /tmp/install.log \
            && ok "it found the one that did not finish, and started it again" || fail "it did not start the install again"
    fi
    echo "--- what the installer reported as a problem"
    grep -i -E 'no match for argument|unable to find a match|^error|^E: |not found|cannot|can.t locate|conflict|failed|no such file' /tmp/install.log \
        | grep -v -i -e 'htmlpurifier' -e 'Errors[A-Za-z]*\.php' | cut -c1-240 | sort | uniq -c | sort -rn | head -n 60
    echo "--- the installer's output, without the package managers' progress"
    grep -v -E -e '^(Get|Hit|Ign|Fetched|Selecting|Preparing|Unpacking|Setting up|Processing triggers|Reading|Building|Downloading|Installing|Verifying|Running scriptlet|Complete!|Dependencies resolved|Transaction|Upgrading|Cleanup|  Installing|  Verifying|  Running|  Preparing|  Cleanup)' \
        -e '^\(Reading database' -e '^$' -e '^-->' -e '^\[' /tmp/install.log | cut -c1-240 | tail -n 150
    echo "--- end of the installer's output"
    note "what is this host's own, the ports and the services"
    sh tests/host-state.sh after /tmp/install.log
    failures=$((failures + $?))
fi

note "what the installer left behind"
web_config=/var/www/html/maia/config.php
[ "$no_web" = 1 ] && web_config=
for file in /usr/local/sbin/maiad /etc/maia/maiad.conf /etc/maia/maia.conf \
        $web_config /var/lib/maia/scripts/configtest.pl; do
    if [ -s "$file" ]; then ok "$file is there"; else fail "$file is missing"; fi
done
# the configuration files hold the database password: root's, readable by
# the group that needs them, and by no other account
private() {
    local got
    got=$(stat -c '%U:%G %a' "$1" 2>&1)
    if [ "$got" = "root:$2 640" ]; then ok "$1 is root:$2, mode 640"; else fail "$1 is '$got', not 'root:$2 640'"; fi
}
private /etc/maia/maiad.conf "$(id -gn "$daemon_user")"
private /etc/maia/maia.conf "$(id -gn "$daemon_user")"
[ -n "$web_config" ] && private "$web_config" "$web_user"
if [ "$(readlink /var/lib/maia/maiad)" = /usr/local/sbin/maiad ]; then
    ok "/var/lib/maia/maiad is a link to /usr/local/sbin/maiad"
else
    fail "/var/lib/maia/maiad is not a link to /usr/local/sbin/maiad: $(ls -l /var/lib/maia/maiad 2>&1)"
fi
# clamd reads the files maiad puts there through the group, so the directory
# has to be in the virus scanner's group and pass it on to what is made in it.
tmp_owner=$(stat -c '%G %a' "$maiad_tmp" 2>&1)
if [ "$tmp_owner" = "$clamd_group 2775" ]; then
    ok "$maiad_tmp is in group $clamd_group, mode 2775"
else
    fail "$maiad_tmp is '$tmp_owner', not '$clamd_group 2775'"
fi
if command -v 7zz >/dev/null || command -v 7z >/dev/null || command -v 7za >/dev/null; then
    ok "7-Zip is installed"
elif [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
    echo "7-Zip is not installed: the version upgraded from did not install it, and an upgrade installs only what configtest.pl finds missing"
else
    fail "7-Zip is not installed"
fi
if [ "$db_mode" = pgsql ]; then
    # sql logs in as maia, with its password, over TCP
    tables=$(echo "SELECT tablename FROM pg_tables WHERE schemaname = 'public';" | sql 2>&1 | wc -l)
    if [ "$tables" -ge 20 ]; then ok "the database has Maia's tables ($tables)"; else fail "the database has $tables tables"; fi
    if grep -q "^\$dsn = 'DBI:Pg:dbname=$dbname;host=127.0.0.1;port=5432';" /etc/maia/maia.conf \
        && grep -q "DBI:Pg:dbname=$dbname;host=127.0.0.1;port=5432" /etc/maia/maiad.conf \
        && { [ "$no_web" = 1 ] || grep -q "'pgsql:host=127.0.0.1;port=5432;dbname=$dbname'" "$web_config"; }; then
        ok "maia.conf, maiad.conf and config.php connect to PostgreSQL"
    else
        fail "the configuration does not connect to PostgreSQL: $(grep -h -E '^\$dsn|^@lookup_sql_dsn|^ *\$maia_sql_dsn' /etc/maia/maia.conf /etc/maia/maiad.conf $web_config 2>&1 | tr '\n' ' ')"
    fi
    got=$(echo "SELECT language_name FROM maia_languages WHERE abbreviation = 'ca';" | sql)
    if [ "$got" = "Català" ]; then
        ok "the tables' text is loaded as UTF-8 (Català)"
    else
        fail "maia_languages has '$got' for Catalan, not 'Català'"
    fi
    got=$(echo "SELECT reminder_template_file FROM maia_config WHERE id = 0;" | sql)
    if [ "$got" = /var/lib/maia/templates/reminder.tpl ]; then
        ok "maia_config names the reminder template with its folder"
    else
        fail "maia_config.reminder_template_file is '$got'"
    fi
else
    tables=$(echo "SHOW TABLES;" | sql 2>&1 | wc -l)
    if [ "$tables" -ge 20 ]; then ok "the database has Maia's tables ($tables)"; else fail "the database has $tables tables"; fi
    if echo "SELECT 1;" | mysql --batch --skip-column-names -u "$dbuser" -p"$password" "$dbname" >/dev/null 2>&1; then
        ok "the account $dbuser can log in to the database $dbname with its password"
    else
        fail "the account $dbuser cannot log in to the database $dbname"
    fi
fi

# clamd's unit, by whichever of the distributions' names for it is running,
# or else set to start at boot: clamd@scan on Rocky Linux 9, clamd on the
# EL 10 systems, clamav-daemon on Debian, Ubuntu and Arch.
clamd_unit=
for unit in clamd@scan clamd clamav-daemon; do
    if systemctl -q is-active "$unit" 2>/dev/null; then clamd_unit=$unit; break; fi
done
if [ -z "$clamd_unit" ]; then
    for unit in clamd@scan clamd clamav-daemon; do
        case "$(systemctl is-enabled "$unit" 2>/dev/null)" in
            enabled|enabled-runtime|static|indirect|alias) clamd_unit=$unit; break ;;
        esac
    done
fi
if [ -z "$clamd_unit" ]; then
    fail "none of clamd@scan, clamd and clamav-daemon is running or set to start"
    clamd_unit=clamav-daemon
    [ "$family" = rhel ] && clamd_unit=clamd@scan
fi
echo "clamd's unit: $clamd_unit ($(systemctl is-enabled "$clamd_unit" 2>&1) at boot)"

# ClamAV: freshclam needs the Internet and is sometimes refused. Without its
# signatures, a signature for the EICAR test file alone lets clamd start,
# which is all this test needs.
note "the virus scanner"
wait_until 240 sh -c 'ls /var/lib/clamav/main.c[vl]d /var/lib/clamav/daily.c[vl]d' || true
if ls /var/lib/clamav/*.c[vl]d >/dev/null 2>&1; then
    echo "signatures from freshclam: $(ls /var/lib/clamav | tr '\n' ' ')"
else
    echo "freshclam left no signatures; using one for the EICAR test file alone"
    mkdir -p /var/lib/clamav
    echo '44d88612fea8a8f36de82e1278abb02f:68:Eicar-Test-Signature' >/var/lib/clamav/test.hdb
    chown -R --reference=/var/lib/clamav /var/lib/clamav/test.hdb 2>/dev/null || true
fi
systemctl restart "$clamd_unit" || systemctl start "$clamd_unit"
if wait_until 240 test -S /run/clamav/clamd.ctl; then
    ok "clamd is listening on /run/clamav/clamd.ctl"
else
    fail "clamd is not listening on /run/clamav/clamd.ctl"
    systemctl status "$clamd_unit" --no-pager 2>&1 | tail -n 15
fi
systemctl restart maiad

note "services"
db_port=3306 db_unit=mariadb
[ "$db_mode" = pgsql ] && db_port=5432 db_unit=postgresql
ports="25 80 $db_port 10024 10025"
[ "$no_web" = 1 ] && ports="25 $db_port 10024 10025"
for port in $ports; do
    if wait_until 120 port_open "$port"; then ok "port $port answers"; else fail "nothing answers on port $port"; fi
done
for unit in maiad "$clamd_unit" postfix $db_unit; do
    state=$(systemctl is-active "$unit" 2>&1)
    if [ "$state" = active ]; then ok "$unit is running"; else fail "$unit is $state"; fi
done
ps -e -o user:12,args | grep -e '[m]aiad' -e '[c]lamd' -e '[m]ariadbd' -e '[m]ysqld' -e '[a]pache2' -e '[h]ttpd' -e '[p]hp-fpm' \
    -e '[p]ostfix/master' | cut -c1-110 | sort | uniq -c | sort -rn | head -n 12

note "PHP"
php -m 2>/dev/null | grep -i -x mcrypt >/dev/null && echo "PHP's command line has the mcrypt extension" \
    || echo "PHP's command line has no mcrypt extension (configtest.php below says what the web interface uses)"
# Debian and Ubuntu: one PHP, and the system's own: from another repository,
# apt takes a newer one as well (Debian 13's installer added such a one once)
if command -v dpkg-query >/dev/null 2>&1; then
    got=$(dpkg-query -W -f '${db:Status-Abbrev}${Package} ${Version}\n' 'php*-common' 2>/dev/null | sed -n 's/^ii *\(php[0-9.]*[0-9]-common\)/\1/p')
    if [ "$(printf '%s\n' "$got" | wc -l)" = 1 ] && ! grep -r -q packages.sury.org /etc/apt/sources.list.d /etc/apt/sources.list 2>/dev/null; then
        ok "there is one PHP, the system's: ${got:-none, as there is no web interface}"
    else
        fail "more than one PHP, or another repository for it: $(echo $got) $(grep -r -h packages.sury.org /etc/apt/sources.list.d /etc/apt/sources.list 2>/dev/null)"
    fi
fi

note "SpamAssassin"
sa_log=/tmp/install.log
[ "${MAIA_TEST_INSTALLED:-0}" = 1 ] && sa_log=
if [ "$sa_mode" = package ]; then
    sh tests/sa-release-test.sh package
else
    sh tests/sa-release-test.sh release ${sa_log:+"$sa_log"}
fi
failures=$((failures + $?))

note "configtest.pl"
su -s /bin/sh "$daemon_user" -c /var/lib/maia/scripts/configtest.pl >/tmp/configtest.log 2>&1
status=$?
cut -c1-200 /tmp/configtest.log
# An upgraded install may lack GeoIP2::Database::Reader, new in 1.0.6 for
# SpamAssassin's optional RelayCountry plugin: the installers install it,
# the upgrade, which installs only what is required, says it is missing
ct_problems=$(grep -i -e 'FAILED' -e 'not found' -e 'NOT INSTALLED' /tmp/configtest.log)
if [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
    ct_problems=$(printf '%s\n' "$ct_problems" | grep -v '^GeoIP2::Database::Reader ')
fi
if [ "$status" = 0 ] && [ -z "$ct_problems" ]; then
    ok "configtest.pl has nothing to complain about"
else
    fail "configtest.pl (status $status) reports problems, above"
fi
if grep -q -E '^(MySQL|PostgreSQL) Server *: +[0-9][0-9.]* : OK$' /tmp/configtest.log; then
    ok "configtest.pl knows the database server's version, and finds it OK"
else
    fail "configtest.pl does not report the database server's version as OK: $(grep -E '^(MySQL|PostgreSQL) Server' /tmp/configtest.log)"
fi
if grep -q '^maiad install path *: OK$' /tmp/configtest.log; then
    ok "configtest.pl finds maiad installed as it should be, in /usr/local/sbin, with the link"
else
    fail "configtest.pl does not report maiad's install path as OK"
fi

note "SpamAssassin's DMARC checks"
sh tests/dmarc.sh "$daemon_user"
failures=$((failures + $?))

# A new install takes messages of up to 25 MB: Postfix, maiad
# (maia_config.size_limit), and the database server, which has to take a
# quarantined message whole, in one row (max_allowed_packet). An upgraded
# install keeps the site's limits.
if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "message size"
    pf_size=$(postconf -h message_size_limit 2>/dev/null)
    if [ "$pf_size" = 26214400 ]; then
        ok "Postfix takes messages of up to 25 MB (message_size_limit)"
    else
        fail "Postfix's message_size_limit is $pf_size, not 26214400"
    fi
    db_size=$(echo "SELECT size_limit FROM maia_config WHERE id = 0;" | sql | tr -d '[:space:]')
    if [ "$db_size" = 26214400 ]; then
        ok "maiad takes messages of up to 25 MB (maia_config.size_limit)"
    else
        fail "maia_config.size_limit is $db_size, not 26214400"
    fi
    # PostgreSQL has no max_allowed_packet: a row takes a message whole
    if [ "$db_mode" != pgsql ]; then
        # (Ubuntu 26.04's MariaDB has another folder than the others': the
        # installer made a second, empty database in the one it expected)
        db_dir=$(echo 'SELECT @@datadir;' | sql | tr -d '[:space:]'); db_dir=${db_dir%/}
        db_dirs=$(ls -d /var/lib/mysql/mysql /var/lib/mariadb/mysql 2>/dev/null | tr '\n' ' ')
        if [ "$db_dirs" = "$db_dir/mysql " ] && [ "$(sh linux/scripts/mariadb-datadir.sh)" = "$db_dir" ]; then
            ok "the database server's data is in $db_dir, and nowhere else, and mariadb-datadir.sh says so"
        else
            fail "the server has its data in $db_dir, mariadb-datadir.sh says $(sh linux/scripts/mariadb-datadir.sh), and these are there: $db_dirs"
        fi
        packet=$(echo 'SELECT @@max_allowed_packet;' | sql | tr -d '[:space:]')
        if [ "${packet:-0}" -ge 26215424 ] 2>/dev/null; then
            ok "the database server takes rows of up to $packet bytes (max_allowed_packet)"
        else
            fail "the database server's max_allowed_packet is $packet, below 26215424"
        fi
        if grep -q '^Message size limit *: OK' /tmp/configtest.log; then
            ok "configtest.pl finds the message size limit OK"
        else
            fail "configtest.pl does not report the message size limit as OK: $(grep '^Message size limit' /tmp/configtest.log)"
        fi
    fi
fi

# A domain, and a policy that filters: upstream's default policy lets
# everything through.
note "a domain that is filtered"
if [ "$delivery" != none ]; then
    # (the install's own, medium without an answer)
    grep -q "^ok: stopped in mail for $domain: viruses, and spam from a score of 7" /tmp/install.log && grep -q "^Stopped in mail for $domain, and kept in the quarantine:" /tmp/install.log \
        && ok "the install has viruses and spam stopped in $domain's mail, and says so" \
        || { fail "how $domain's mail is filtered is not said:"; grep -i -e 'stopped in' -e 'is filtered' /tmp/install.log; }
fi
if /var/lib/maia/scripts/maiadbtool.pl --add-domain "$fqdn" >/tmp/add-domain.log 2>&1; then
    ok "maiadbtool.pl added the domain $fqdn"
else
    fail "maiadbtool.pl --add-domain: $(tail -n 5 /tmp/add-domain.log | tr '\n' ' ')"
fi
echo "UPDATE policy SET virus_lover = 'N', spam_lover = 'N', banned_files_lover = 'Y', bad_header_lover = 'Y',
          bypass_virus_checks = 'N', bypass_spam_checks = 'N', bypass_banned_checks = 'Y', bypass_header_checks = 'Y',
          discard_viruses = 'N', discard_spam = 'N', spam_modifies_subj = 'N',
          spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5;" | sql \
    || fail "the policies could not be set"
useradd -m -s /usr/sbin/nologin tester >/dev/null 2>&1 || true
recipient=tester@$fqdn
mailbox=/var/mail/tester
[ -d /var/mail ] || mailbox=/var/spool/mail/tester
if [ "$delivery" = local ]; then
    # the mail domain's mail, delivered to the account's ~/Maildir
    recipient=tester@$domain
    mailbox=$(getent passwd tester | cut -d: -f6)/Maildir
fi

note "mail through Postfix, the filter, and back"
send() {
    # KIND SUBJECT [more options for send-mail.py, such as --size BYTES]
    local subject=$2
    _kind=$1
    shift 2
    python3 tests/freebsd/send-mail.py --to "$recipient" --kind "$_kind" --subject "$subject" "$@"
    local status=$?
    case "$status" in
        0) ok "$subject: accepted by Postfix" ;;
        3) echo "skip - $subject: the program to make that archive is not installed" ;;
        *) fail "$subject: not accepted" ;;
    esac
    return "$status"
}
# Mail and quarantined copies from an earlier run of this test on this host
# (the upgrade tests run it more than once) do not count: only what comes
# after this point.
first_id=$(echo "SELECT COALESCE(MAX(id), 0) FROM maia_mail;" | sql | tr -d '[:space:]')
if [ "$delivery" = local ]; then
    # a Maildir's messages, by their names (Dovecot adds flags after ":2,"
    # when it moves one to cur)
    maildir_names() { (cd "$mailbox" 2>/dev/null && find new cur -type f) | sed 's,^.*/,,; s/:2,.*//' | sort; }
    maildir_names >/tmp/maildir-before
    new_mail() {
        maildir_names | comm -13 /tmp/maildir-before - | while read -r f; do
            cat "$mailbox/new/$f" "$mailbox/cur/$f":2,* 2>/dev/null
        done
    }
else
    mail_from=$(wc -c 2>/dev/null <"$mailbox" | tr -d ' ')
    new_mail() { tail -c "+$((${mail_from:-0} + 1))" "$mailbox" 2>/dev/null; }
fi
delivered() { new_mail | grep -q "^Subject: $1\$"; }
quarantined() {
    echo "SELECT COUNT(*) FROM maia_mail m JOIN maia_mail_recipients r ON r.mail_id = m.id
           WHERE m.subject = '$1' AND r.type IN ($2) AND m.id > ${first_id:-0};" | sql | tr -d '[:space:]'
}
caught() { [ "$(quarantined "$1" "$2")" = 1 ]; }

send clean "Maia clean test"
if wait_until 240 delivered "Maia clean test"; then
    ok "the clean message went through the filter and into the mailbox"
else
    fail "the clean message did not arrive in the mailbox"
fi
if new_mail | grep -q '^X-Virus-Scanned\|^X-Spam'; then
    ok "it carries the filter's headers"
else
    fail "the delivered message has no header from the filter"
fi

send spam "Maia GTUBE test"
if wait_until 240 caught "Maia GTUBE test" "'S','P'"; then
    ok "the GTUBE message is in the spam quarantine"
else
    fail "the GTUBE message is not in the spam quarantine ($(quarantined 'Maia GTUBE test' "'S','P'"))"
fi

# Plain, and in ZIP and 7z archives: clamd has to read the parts maiad
# unpacked into its temp directory.
for kind in virus zip-virus 7z-virus; do
    subject="Maia EICAR test, $kind"
    if send "$kind" "$subject"; then
        if wait_until 240 caught "$subject" "'V'"; then
            ok "$subject: in the virus quarantine"
        else
            fail "$subject: not in the virus quarantine ($(quarantined "$subject" "'V'"))"
        fi
    fi
done
# 20 MB, with the EICAR test file: more than Postfix's own default (10 MB),
# maiad's limit before 1.0.6 (1 MB) and MariaDB's max_allowed_packet (16
# MB), within the 25 MB a new install takes. It is quarantined whole.
if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    subject="Maia EICAR test, 20 MB"
    if send virus "$subject" --size 20000000; then
        if wait_until 300 caught "$subject" "'V'"; then
            stored=$(echo "SELECT MAX(LENGTH(contents)) FROM maia_mail WHERE subject = '$subject' AND id > ${first_id:-0};" | sql | tr -d '[:space:]')
            if [ "${stored:-0}" -ge 20000000 ] 2>/dev/null; then
                ok "$subject: in the virus quarantine, whole ($stored bytes)"
            else
                fail "$subject: in the virus quarantine, but $stored bytes of it, not 20000000 or more"
            fi
        else
            fail "$subject: not in the virus quarantine ($(quarantined "$subject" "'V'"))"
        fi
    fi
fi
sleep 5
if new_mail | grep -q -e '^Subject: Maia GTUBE test' -e '^Subject: Maia EICAR test'; then
    fail "spam or a virus was delivered to the mailbox"
else
    ok "neither spam nor a virus was delivered"
fi
# A virus scanner that failed: maiad then goes on to the next, the backup
# scanner (clamscan) last, which still finds the test viruses, only slowly.
# clamd has to scan the mail itself.
scanner_failed=$(journalctl --no-pager -q --since "$test_started" 2>/dev/null |
    grep -e 'av-scanner FAILED' -e 'ask_av (.*) FAILED' -e 'all primary virus scanners failed' \
         -e 'ALL VIRUS SCANNERS FAILED' -e 'File path check failure')
if [ -n "$scanner_failed" ]; then
    fail "a virus scanner failed, and maiad went on to the next:"
    echo "$scanner_failed" | tail -n 5 | cut -c1-240
else
    ok "clamd scanned the mail itself: no virus scanner failed"
fi

# Where filtered mail goes, by the domain's transport in Maia's table of
# domains, which Postfix reads: on to the mail server that
# tests/smtp-sink.py stands in for (MAIA_TEST_DELIVERY=server), or to
# mailboxes here (local)
if [ "$delivery" != none ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    if [ "$delivery" = server ]; then
        note "mail for $domain: on to the next mail server, by Maia's table of domains"
        want_transport="smtp:[127.0.0.1]:2525"
    else
        note "mail for $domain: to mailboxes here, by Maia's table of domains"
        want_transport="local:"
    fi
    pf_dir=$(postconf -h config_directory)
    for f in local-domains relay-domains transport; do
        got=$(stat -c '%U:%G %a' "$pf_dir/maia-$f.cf" 2>&1)
        if [ "$got" = "root:postfix 640" ]; then
            ok "$pf_dir/maia-$f.cf is root:postfix, mode 640"
        else
            fail "$pf_dir/maia-$f.cf is '$got', not 'root:postfix 640'"
        fi
    done
    lookup=$([ "$db_mode" = pgsql ] && echo pgsql || echo mysql)
    for p in mydestination:local-domains relay_domains:relay-domains transport_maps:transport; do
        param=${p%%:*} map=proxy:$lookup:$pf_dir/maia-${p#*:}.cf
        if postconf -h "$param" | grep -q "$map"; then
            ok "$param has $map"
        else
            fail "$param is '$(postconf -h "$param")'"
        fi
    done
    if postconf -h parent_domain_matches_subdomains | grep -q relay_domains; then
        fail "parent_domain_matches_subdomains still has relay_domains: subdomains are relayed too"
    else
        ok "relay_domains is not in parent_domain_matches_subdomains"
    fi
    got=$(echo "SELECT transport FROM maia_domains WHERE domain = '@$domain';" | sql)
    if [ "$got" = "$want_transport" ]; then
        ok "Maia's table has @$domain, with the transport $want_transport"
    else
        fail "@$domain's transport in Maia's table is '$got'"
    fi
    got=$(echo "SELECT COUNT(*) FROM maia_users WHERE user_name = '@$domain';" | sql | tr -d '[:space:]')
    if [ "$got" = 1 ]; then ok "it has its domain default user, as the web interface adds"; else fail "@$domain has $got domain default users"; fi

    # what an outside mail server is told (XCLIENT, tests/smtp-rcpt.py)
    postconf -e smtpd_authorized_xclient_hosts=127.0.0.1
    postfix reload >/dev/null 2>&1
    sleep 2
    answer() {
        local got
        got=$(python3 tests/smtp-rcpt.py "$1")
        case "$got" in
            $2) ok "RCPT TO:<$1> from outside: $got" ;;
            *) fail "RCPT TO:<$1> from outside: $got, not $2" ;;
        esac
    }
    if [ "$delivery" = local ]; then
        answer "tester@$domain" '250 *'
        answer "someone@$domain" '550 *User unknown*'
    else
        answer "someone@$domain" '250 *'
    fi
    answer "someone@sub.$domain" '4[0-9][0-9] *Relay access denied*'
    answer "someone@not-maia.example" '4[0-9][0-9] *Relay access denied*'
    # a domain added afterwards: nothing to change in Postfix
    /var/lib/maia/scripts/maiadbtool.pl --add-domain "later.$domain" >/dev/null 2>&1
    answer "someone@later.$domain" '4[0-9][0-9] *Relay access denied*'
    echo "UPDATE maia_domains SET transport = '$want_transport' WHERE domain = '@later.$domain';" | sql
    # (another address than before: an smtpd process keeps its answer for the
    # address it resolved last, and the same one could come from it)
    answer "tester@later.$domain" '250 *'
fi
if [ "$delivery" = server ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    python3 tests/smtp-sink.py 2525 /tmp/sink >/tmp/smtp-sink.log 2>&1 &
    sink=$!
    sleep 1
    at_sink() { grep -l -s "^Subject: $1" /tmp/sink/*.eml; }
    recipient=someone@$domain
    send clean "Maia relay test"
    if wait_until 240 at_sink "Maia relay test"; then
        ok "the clean message for $recipient went through the filter, on to the next server"
        if grep -q '^X-Virus-Scanned' "$(at_sink "Maia relay test" | head -n 1)"; then
            ok "it carries the filter's headers"
        else
            fail "the message at the next server has no header from the filter"
        fi
    else
        fail "the clean message for $recipient did not reach the next server"
        postqueue -p 2>/dev/null | tail -n 5
    fi
    send spam "Maia relay GTUBE test"
    if wait_until 240 caught "Maia relay GTUBE test" "'S','P'"; then
        ok "the GTUBE message for $recipient is in the spam quarantine"
    else
        fail "the GTUBE message for $recipient is not in the spam quarantine"
    fi
    sleep 5
    if at_sink "Maia relay GTUBE test" >/dev/null; then
        fail "the GTUBE message reached the next server"
    else
        ok "it did not reach the next server"
    fi
    kill "$sink" 2>/dev/null
    recipient=tester@$fqdn

    # the database stopped: mail for the domain is deferred, not refused,
    # and taken again soon after it is back (Postfix tries a database host
    # that failed again after a minute)
    db_service=mariadb
    [ "$db_mode" = pgsql ] && db_service=postgresql
    systemctl stop "$db_service"
    # (until the database no longer answers: Debian's postgresql.service
    # is stopped before its clusters are, and systemctl returns meanwhile)
    db_down() { ! echo "SELECT 1;" | sql >/dev/null 2>&1; }
    wait_until 60 db_down || fail "the database still answers, a minute after it was stopped"
    # (addresses that no smtpd process has looked up: one keeps its answer
    # for the address it looked up last, and would not ask the database)
    answer "stopped@$domain" '4[0-9][0-9] *Temporary lookup failure*'
    systemctl start "$db_service"
    if wait_until 150 sh -c "python3 tests/smtp-rcpt.py back-\$(date +%s)@$domain | grep -q '^250 '"; then
        ok "with the database back, mail for $domain is taken again"
    else
        fail "with the database back, mail for $domain is not taken: $(python3 tests/smtp-rcpt.py "back-last@$domain")"
    fi
fi
if [ "$delivery" != none ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    postconf -X smtpd_authorized_xclient_hosts
    postfix reload >/dev/null 2>&1
fi

echo "what the filter recorded:"
echo "SELECT r.type, m.subject FROM maia_mail m JOIN maia_mail_recipients r ON r.mail_id = m.id ORDER BY m.id;" | sql

if [ "$no_web" != 1 ]; then
    note "the web interface"
    page=$(curl -s -S --max-time 30 "http://127.0.0.1/maia/login.php" 2>&1)
    if echo "$page" | grep -q 'id="loginform"'; then
        ok "the login page is served"
    else
        fail "no login form at http://127.0.0.1/maia/login.php: $(echo "$page" | head -n 5 | cut -c1-200)"
    fi
    # the folder's own address: index.php must be its index page. It sends
    # the browser on, to login.php when no one is logged in (else to
    # welcome.php); the redirect is not followed, as later ones go to the
    # host's name.
    got=$(curl -s -S -o /dev/null --max-time 30 -w '%{http_code} %{redirect_url}' "http://127.0.0.1/maia/" 2>&1)
    case "$got" in
        30[0-9]\ *login.php*|30[0-9]\ *welcome.php*) ok "http://127.0.0.1/maia/ is served by index.php" ;;
        *) fail "http://127.0.0.1/maia/ is not served by index.php: $(echo "$got" | cut -c1-200)" ;;
    esac
    page=$(curl -s -S --max-time 60 "http://127.0.0.1/maia/admin/configtest.php" 2>&1)
    printf '%s\n' "$page" >/tmp/configtest-php.html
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
    # Mail stored encrypted can be read in the web interface only with the mcrypt
    # extension or phpseclib's mcrypt_compat.
    if echo "$page" | sed -e 's/<[^>]*>/ /g' | grep -q -i -e 'mcrypt extension version' -e "mcrypt_compat (no mcrypt"; then
        ok "the web interface can decrypt mail stored encrypted ($(echo "$page" | sed -e 's/<[^>]*>/ /g' | grep -o -i -e 'mcrypt extension version [0-9.]*' -e "phpseclib's mcrypt_compat" | head -n 1))"
    else
        fail "the web interface has neither the mcrypt extension nor phpseclib's mcrypt_compat"
    fi

    # The PEAR modules, as Composer installed them from
    # files/composer/composer.lock, in /usr/share/maia/vendor: configtest.php
    # says so, and has each module there with its version, with PEAR's own
    # registry and PEAR/Config.php moved aside for a moment (the modules
    # depend on neither).
    pear_rows() { echo "$1" | tr -d '\n' | sed 's|</tr>|\n|g' | sed -e 's/<[^>]*>/ /g' | tr -s ' ' | sed 's/^ //' | grep -E '^(PEAR|Net_IMAP )'; }
    # (the registry is in PEAR's metadata_dir where it has one, as on Fedora
    # and the RHEL family, /var/lib/pear; else in its php_dir)
    pear_php=$(pear config-get php_dir 2>/dev/null)
    pear_meta=$(pear config-get metadata_dir 2>/dev/null)
    [ -n "$pear_meta" ] || pear_meta=$pear_php
    moved=
    if [ -n "$pear_php" ] && [ -d "$pear_meta/.registry" ]; then
        mv "$pear_meta/.registry" "$pear_meta/.registry-maia-test" && moved="$moved $pear_meta/.registry"
    fi
    if [ -n "$pear_php" ] && [ -f "$pear_php/PEAR/Config.php" ]; then
        mv "$pear_php/PEAR/Config.php" "$pear_php/PEAR/Config.php-maia-test" && moved="$moved $pear_php/PEAR/Config.php"
    fi
    page=$(curl -s -S --max-time 60 "http://127.0.0.1/maia/admin/configtest.php" 2>&1)
    for f in $moved; do mv "$f-maia-test" "$f"; done
    rows=$(pear_rows "$page")
    bad=
    for m in PEAR PEAR::Mail_mimeDecode PEAR::Pager PEAR::Net_Socket PEAR::Net_SMTP PEAR::Auth_SASL \
            Net_IMAP PEAR::Net_POP3 PEAR::Log; do
        echo "$rows" | grep -q "^$m OK : [0-9]" || bad="$bad
  $m: $(echo "$rows" | grep "^$m " | head -n 1 | cut -c1-160)"
    done
    if echo "$page" | grep -q -i -e 'Fatal error' -e 'Parse error' -e 'Uncaught'; then
        fail "without PEAR's registry, admin/configtest.php ends in a PHP error"
    elif ! echo "$rows" | grep -q '^PEAR modules from OK : Composer, in /usr/share/maia/vendor'; then
        fail "the PEAR modules do not come from Composer: $(echo "$rows" | grep '^PEAR modules from' | cut -c1-200)"
    elif [ -n "$bad" ]; then
        fail "these PEAR modules are not there with their versions:$bad"
    else
        ok "the PEAR modules come from Composer, in /usr/share/maia/vendor, each with its version"
    fi
    if grep -q 'lock file is not up to date' /tmp/install.log 2>/dev/null; then
        fail "files/composer/composer.lock is not up to date with composer.json"
    fi

    # Mail_mimeDecode as the message viewer uses it, from the web interface's
    # folder with nothing but autoload.php to find it: a quoted-printable body
    # (PEAR's release 1.5.6 stops PHP 8 there, with create_function)
    printf 'Subject: qp\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nCaf=C3=A9 =3D 1\r\n' >/tmp/qp.eml
    body=$(cd /var/www/html/maia && php -d include_path=. -r 'require "autoload.php"; require_once "Mail/mimeDecode.php";
        $m = new Mail_mimeDecode(file_get_contents($argv[1]));
        $s = $m->decode(array("include_bodies" => true, "decode_bodies" => true, "decode_headers" => false));
        echo trim($s->body);' /tmp/qp.eml 2>&1)
    if [ "$body" = "Café = 1" ]; then
        ok "Mail_mimeDecode decodes a quoted-printable body"
    else
        fail "Mail_mimeDecode does not decode a quoted-printable body: $(echo "$body" | head -n 2 | cut -c1-200)"
    fi

    # Maia's IMAP client, as auth_imap() loads it: from Composer's folder, and
    # a server that can not be reached is a refusal at once, not a hang
    imap=$(cd /var/www/html/maia && php -d include_path=. -r 'require "autoload.php"; require_once "Net/IMAP.php";
        $c = new ReflectionClass("Net_IMAP"); echo $c->getFileName(), "\n";
        $auth_imap_timeout = 5;
        $i = new Net_IMAP("127.0.0.1", 1);
        $r = $i->login("someone", "secret", false, false);
        $i->disconnect();
        echo is_object($r) ? $r->getMessage() : var_export($r, true), "\n";' 2>/dev/null)
    case "$imap" in
        */maia/net-imap/Net/IMAP.php*"could not be reached"*)
            ok "Maia's IMAP client is the Net_IMAP PHP finds, and refuses a server that is not there" ;;
        *)
            fail "Maia's IMAP client is not the Net_IMAP PHP finds, or did not refuse: $(echo "$imap" | tr '\n' ' ' | cut -c1-200)" ;;
    esac

    # Its defaults, as PEAR's Net_IMAP had them: an IMAP server on this host
    # that offers no STARTTLS gets the login unencrypted, unless
    # $auth_imap_allow_plaintext is false (a stand-in server, on port 14143)
    python3 - <<'PY' &
import socket, threading
def serve(c):
    f = c.makefile("rwb")
    f.write(b"* OK stand-in IMAP\r\n"); f.flush()
    for line in f:
        tag, cmd = (line.decode().strip().split(" ", 1) + [""])[:2]
        if cmd.upper().startswith("CAPABILITY"):
            f.write(("* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n%s OK\r\n" % tag).encode())
        elif cmd.upper().startswith("AUTHENTICATE"):
            f.write(b"+ \r\n"); f.flush(); f.readline()
            f.write(("%s OK logged in\r\n" % tag).encode())
        elif cmd.upper().startswith("LOGOUT"):
            f.write(("* BYE\r\n%s OK\r\n" % tag).encode()); f.flush(); break
        else:
            f.write(("%s OK\r\n" % tag).encode())
        f.flush()
    c.close()
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 14143)); s.listen(5); s.settimeout(60)
try:
    while True:
        c, _ = s.accept(); threading.Thread(target=serve, args=(c,), daemon=True).start()
except socket.timeout:
    pass
PY
    imap_server=$!
    sleep 1
    imap_login() {
        (cd /var/www/html/maia && php -d include_path=. -r 'require "autoload.php"; require_once "Net/IMAP.php";
            if ($argv[1] !== "") { $auth_imap_allow_plaintext = false; }
            $i = new Net_IMAP("localhost", 14143);
            $r = $i->login("someone", "secret", false, false);
            $i->disconnect();
            echo $r === true ? "logged in" : $r->getMessage();' "$1" 2>/dev/null)
    }
    got=$(imap_login "")
    if [ "$got" = "logged in" ]; then
        ok "Maia's IMAP client logs in to a server on this host that offers no STARTTLS"
    else
        fail "Maia's IMAP client did not log in to a server on this host without STARTTLS: $got"
    fi
    got=$(imap_login no-plaintext)
    case "$got" in
        *"could not be reached"*) ok "with \$auth_imap_allow_plaintext false, it refuses that server" ;;
        *) fail "with \$auth_imap_allow_plaintext false, it did not refuse that server: $got" ;;
    esac
    kill "$imap_server" 2>/dev/null
fi

# Mailboxes on this host (MAIA_TEST_DELIVERY=local): the certificate, port
# 587, IMAP and POP3, and the web interface's logins, which Dovecot checks
if [ "$delivery" = local ]; then
    note "mailboxes on this host"
    web=http://127.0.0.1/maia
    [ "$no_web" = 1 ] && web=-
    sh tests/mailboxes-test.sh "$domain" "$web" python3
    failures=$((failures + $?))
    if [ "$no_web" != 1 ]; then
        got=$(echo "SELECT COUNT(*) FROM maia_users WHERE user_name = 'tester@$domain';" | sql | tr -d '[:space:]')
        if [ "$got" = 1 ]; then
            ok "the first login made tester's account in Maia"
        else
            fail "Maia has $got accounts named tester after the login"
        fi
    fi
    # the installer's Postfix step again, as an upgrade runs it: what it set
    # up is kept as it is
    if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
        pf_dir=$(postconf -h config_directory)
        dv_conf=$(ls /etc/dovecot/dovecot.conf 2>/dev/null)
        before=$(cat "$pf_dir/main.cf" "$pf_dir/master.cf" "$dv_conf" | cksum)
        if bash linux/scripts/postfix-setup.sh >/tmp/postfix-again.log 2>&1; then
            ok "the installer's Postfix step runs again without a problem"
        else
            fail "the installer's Postfix step, run again: $(grep -E '^(warning|error): ' /tmp/postfix-again.log | head -n 3)"
        fi
        if [ "$(cat "$pf_dir/main.cf" "$pf_dir/master.cf" "$dv_conf" | cksum)" = "$before" ]; then
            ok "main.cf, master.cf and dovecot.conf are as they were"
        else
            fail "running it again changed main.cf, master.cf or dovecot.conf"
        fi
        # a mail setup of the host's own: the Postfix step keeps it, unless
        # MAIL_SETUP=replace (tests/mail-setup-own-test.sh)
        sh tests/mail-setup-own-test.sh
        failures=$((failures + $?))
    fi
fi

# What the installer, configtest.pl, configtest.php and the mail log warned
# about, each checked against tests/expected-warnings.txt
# The cron jobs the installer set up (cron_install, in installer-lib.sh),
# as this host has every part (the database too, or PARTS says so, with
# PostgreSQL): on a new install; an upgraded one
# keeps what it had.
if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    # SpamAssassin's Bayes data and TxRep, in Maia's database
    note "SpamAssassin's Bayes data and TxRep"
    sh tests/sa-sql-test.sh /tmp/install.log scanned cron
    failures=$((failures + $?))
    note "the cron jobs"
    ct=$(crontab -u "$daemon_user" -l 2>/dev/null)
    n=$(printf '%s\n' "$ct" | grep -c -E "^[0-9][0-9,* ]*[[:space:]]/var/lib/maia/scripts/(process-quarantine|stats-snapshot|expire-quarantine-cache|load-sa-rules|send-quarantine-digests)\.pl > /dev/null\$")
    if [ "$n" = 5 ] && printf '%s\n' "$ct" | grep -q '^# begin_maia_cron$' && printf '%s\n' "$ct" | grep -q '^# end_maia_cron$' \
            && printf '%s\n' "$ct" | grep -q "^#9 21 \* \* 1[[:space:]]/var/lib/maia/scripts/send-quarantine-reminders.pl"; then
        ok "the crontab of $daemon_user has Maia's five jobs, the digests among them, and the weekly reminder commented out"
    else
        fail "the crontab of $daemon_user does not have Maia's jobs as the installer sets them up:"
        printf '%s\n' "$ct" | sed 's/^/  /'
    fi
    crontab -u root -l 2>/dev/null | grep -q -E '^3 3 \* \* \*[[:space:]]/[^ ]*/(maia-)?sa-update > /dev/null && .*maiad' \
        && ok "root's crontab runs sa-update each night (maia-sa-update, where there are channels), and restarts maiad when it fetched new rules" \
        || { fail "root's crontab does not run sa-update:"; crontab -u root -l 2>&1 | sed 's/^/  /'; }
    grep -q "cron runs Maia's maintenance jobs, from the crontab of" /tmp/install.log \
        && grep -q 'installer put them in the crontab of' /tmp/install.log \
        && ok "the installer says so, where it sets them up and at its end" \
        || fail "the installer does not say that it set the cron jobs up"
    cron_unit=
    for u in cron crond cronie; do systemctl cat "$u.service" >/dev/null 2>&1 && { cron_unit=$u; break; }; done
    [ -n "$cron_unit" ] && systemctl is-active -q "$cron_unit" && systemctl is-enabled -q "$cron_unit" \
        && ok "cron ($cron_unit) runs, and is set to start at boot" || fail "cron does not run, or is not set to start at boot (${cron_unit:-no unit})"
    # each job once, as cron runs it: as the account, with the crontab's PATH
    cron_path=$(printf '%s\n' "$ct" | sed -n 's/^PATH=//p')
    : >/tmp/cron-stderr.log
    for job in process-quarantine stats-snapshot expire-quarantine-cache load-sa-rules send-quarantine-digests; do
        if su -s /bin/sh "$daemon_user" -c "PATH=$cron_path /var/lib/maia/scripts/$job.pl" >"/tmp/cron-$job.log" 2>"/tmp/cron-$job.err"; then
            ok "$job.pl runs as $daemon_user, as cron runs it"
        else
            fail "$job.pl, as cron runs it, stopped with status $?: $(cat "/tmp/cron-$job.log" "/tmp/cron-$job.err" | tail -n 3 | cut -c1-200 | tr '\n' ' ')"
        fi
        grep -v '^[[:space:]]*$' "/tmp/cron-$job.log" | head -n 5 | sed "s/^/  $job.pl: /"
        # what a job says on stderr, cron mails to the account at each run:
        # checked with the warnings, at the end
        sed "s/^/$job.pl: /" "/tmp/cron-$job.err" >>/tmp/cron-stderr.log
    done
    # setting them up again adds nothing
    before=$(crontab -u "$daemon_user" -l 2>/dev/null | grep -c 'begin_maia_cron')
    sh ./install --cron >/tmp/cron-again.log 2>&1
    [ "$before" = 1 ] && [ "$(crontab -u "$daemon_user" -l 2>/dev/null | grep -c 'begin_maia_cron')" = 1 ] \
        && grep -q 'left as it is' /tmp/cron-again.log \
        && ok "./install --cron finds them there, asks nothing, and leaves the crontab as it is" \
        || { fail "./install --cron changed the crontab, or stopped:"; tail -n 5 /tmp/cron-again.log; }
    cron_acct="$daemon_user"
    # with the jobs out of the crontab: ./install --cron shows them, says
    # that one host only runs them, and asks. Enter is no, and changes
    # nothing; y sets them up again.
    crontab -u "$cron_acct" -l 2>/dev/null | sed '/^# begin_maia_cron/,/^# end_maia_cron/d' >/tmp/cron-without
    crontab -u "$cron_acct" /tmp/cron-without
    printf '\n' | sh ./install --cron >/tmp/cron-no.log 2>&1
    status=$?
    [ "$status" = 1 ] && [ "$(crontab -u "$cron_acct" -l 2>/dev/null | grep -c 'begin_maia_cron')" = 0 ] \
        && grep -q 'ONE host' /tmp/cron-no.log && grep -q 'twice' /tmp/cron-no.log \
        && grep -q 'send-quarantine-digests.pl' /tmp/cron-no.log && grep -q 'process-quarantine.pl' /tmp/cron-no.log \
        && grep -q 'Nothing was changed' /tmp/cron-no.log \
        && ok "./install --cron names the jobs, says one host only runs them, and asks: Enter changes nothing" \
        || { fail "./install --cron, answered with Enter (status $status):"; cat /tmp/cron-no.log; }
    printf 'y\n' | sh ./install --cron >/tmp/cron-yes.log 2>&1
    status=$?
    [ "$status" = 0 ] && [ "$(crontab -u "$cron_acct" -l 2>/dev/null | grep -c 'begin_maia_cron')" = 1 ] \
        && ok "answered y, it sets them up" \
        || { fail "./install --cron, answered y (status $status):"; cat /tmp/cron-yes.log; }
fi

note "warnings"
journalctl --no-pager -q --since "$test_started" >/tmp/maillog-test.txt 2>/dev/null
set -- configtest.pl:/tmp/configtest.log configtest.php:/tmp/configtest-php.html maillog:/tmp/maillog-test.txt
[ "${MAIA_TEST_INSTALLED:-0}" = 1 ] || set -- install:/tmp/install.log cron:/tmp/cron-stderr.log "$@"
# an upgraded install is named so (debian-12-upgraded): what only the upgrade
# leaves is listed for it alone
platform="$installer"
[ "${MAIA_TEST_INSTALLED:-0}" = 1 ] && platform=$platform-upgraded
if sh tests/warnings.sh "$platform" "$@"; then
    ok "nothing warned of but what tests/expected-warnings.txt lists"
else
    fail "warnings that tests/expected-warnings.txt does not list, above"
fi

# HTTPS for the web interface (frontend/https.sh)
if [ "$no_web" != 1 ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "HTTPS for the web interface"
    sh tests/https-test.sh /tmp/install.log
    failures=$((failures + $?))
fi

# ./install --check (tests/check-and-test.sh): on this whole host, and then
# with one thing after another broken, and with three messages sent through
# it; after an upgrade, which keeps what the site had, that it finds no
# problem
if [ "$no_web" != 1 ]; then
    note "./install --check"
    set --
    [ "$sa_mode" != package ] || set -- "^SpamAssassin: the system's"
    if [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
        # (the installers before 1.0.6 did not bring cron, which a container
        # image has not)
        CHECK_PROBLEM='^Jobs: cron does not run' sh tests/check-and-test.sh whole '^Files: ' '^Configuration: ' '^Services: ' '^Jobs: ' '^SpamAssassin: ' '^Viruses: ' '^Database: '
        failures=$((failures + $?))
    else
        sh tests/check-and-test.sh whole "$@"
        failures=$((failures + $?))
        sh tests/check-and-test.sh broken "$@"
        failures=$((failures + $?))
        sh tests/check-and-test.sh mail "$recipient"
        failures=$((failures + $?))
        if [ "${MAIA_TEST_FIREWALLD:-0}" = 1 ]; then
            sh tests/check-and-test.sh upgrade
            failures=$((failures + $?))
        fi
        sh tests/check-and-test.sh asked "scan web cron"
        failures=$((failures + $?))
    fi
fi

# Channels of rules for SpamAssassin: KAM's own from its servers on two of
# the systems, one of which has them from the install
if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "channels of rules for SpamAssassin"
    case "$installer:$db_mode:$sa_mode" in
    *:pgsql:*) set -- real present ;;
    rocky-10:*) set -- real ;;
    *) set -- ;;
    esac
    sh tests/sa-channels-test.sh "$@"
    failures=$((failures + $?))
fi

# the way back from Maia's patched SpamAssassin to the system's package,
# last: what is tested above is the release
if [ "$sa_mode" != package ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "the system's package of SpamAssassin again (frontend/sa-package-back.sh)"
    sh tests/sa-release-test.sh back
    failures=$((failures + $?))
fi

# --rescue with the database in PostgreSQL, last of all: it takes this
# install apart
if [ "$db_mode" = pgsql ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "--rescue, with Maia's database in PostgreSQL"
    sh tests/rescue-pgsql-test.sh debian-13
    failures=$((failures + $?))
fi

if [ "$failures" -gt 0 ]; then
    note "the system log's last lines"
    journalctl --no-pager -q -n 150 2>/dev/null | cut -c1-260
    echo
    echo "$failures check(s) failed with installers/$installer.sh"
    exit 1
fi
echo
echo "all checks passed with installers/$installer.sh"
