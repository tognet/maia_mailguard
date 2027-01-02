#!/bin/sh
# Installs Maia Mailguard on this FreeBSD system with the installer for its
# release, unattended, and then sends mail through it.
#
# For a fresh system that is thrown away afterwards, such as the virtual
# machine of the "freebsd" workflow: it installs packages, changes Postfix
# and Apache, and creates a database and an account. Run as root, from the
# top of the source tree:
#
#   sh tests/freebsd/install-and-test.sh
#
# Needs python3 besides what the installer brings.
#
# With MAIA_TEST_INSTALLED=1 it installs nothing and tests the install that is
# there: tests/freebsd/upgrade-and-test.sh tests an upgraded one so. With
# MAIA_TEST_NO_WEB=1 as well it leaves out the web interface, for a host
# that has only the scanner (tests/freebsd/package-upgrade-and-test.sh);
# MAIA_TEST_WEB_URL gives the web interface's address, if it is not
# http://127.0.0.1/maia.
#
# A new install finds a folder of another's at /usr/local/www/apache24/
# data/maia, which the Alias /maia leaves unserved, with WEB_MAIA=move in
# installer.tmpl: the installer moves it aside, to maia.moved.
#
# With MAIA_TEST_DB=pgsql the database is PostgreSQL's, on a server that the
# test sets up here and the installer reaches over TCP at 127.0.0.1, as it
# would one on another server: an empty database, which the installer is run
# against twice. Without DB_LOAD_TABLES in installer.tmpl it has to stop,
# with nothing changed in the database; with DB_LOAD_TABLES=yes it loads
# Maia's tables and installs.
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
set -u
no_web=${MAIA_TEST_NO_WEB:-0}
db_mode=${MAIA_TEST_DB:-mysql}
delivery=${MAIA_TEST_DELIVERY:-none}
# where the web interface is served: /maia, as on the other platforms;
# MAIA_TEST_WEB_URL for another place
web_url=${MAIA_TEST_WEB_URL:-http://127.0.0.1/maia}

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
# maiad's syslog files, and how big they were when the test started: what
# maiad logs from then on is checked for virus scanners that failed
maiad_logs_start=/tmp/maiad-logs-at-start
# admin/configtest.php's page, for tests/warnings.sh
rm -f /tmp/configtest-php.html
for f in /var/log/maillog /var/log/maiad.log /var/log/maia/maiad.log; do
    echo "$f $(wc -c 2>/dev/null <"$f" | tr -d ' ')"
done >"$maiad_logs_start"
maiad_logged() {
    while read -r f n; do
        [ -f "$f" ] && tail -c "+$((${n:-0} + 1))" "$f"
    done <"$maiad_logs_start"
}
# wait_until SECONDS COMMAND...: try the command once a second.
wait_until() {
    _limit=$1
    shift
    _n=0
    while [ "$_n" -lt "$_limit" ]; do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 1
        _n=$((_n + 1))
    done
    return 1
}
# sql: SQL from standard input, run in Maia's database; its rows, tab-separated
sql() {
    if [ "$db_mode" = pgsql ]; then
        PGPASSWORD=$password psql -h 127.0.0.1 -U "$dbuser" -d "$dbname" -q -A -t -F "$(printf '\t')"
    else
        mysql --batch --skip-column-names "$dbname"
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
# database that it owns, reached over TCP with that password. Its
# version is the one whose client Perl's driver, p5-DBD-Pg, uses: the
# installer installs that driver, and two versions' clients conflict.
pg_server() {
    note "a PostgreSQL server, with an empty database"
    _client=$(pkg rquery '%dn' p5-DBD-Pg 2>/dev/null | grep -E '^postgresql[0-9]+-client$' | head -n 1)
    _server=${_client%-client}-server
    if [ -n "$_client" ] && pkg install -y "$_server" >/tmp/pg-install.log 2>&1; then
        ok "PostgreSQL's server is installed ($_server, as p5-DBD-Pg's $_client)"
    else
        fail "PostgreSQL's server could not be installed (${_server:-no version found}): $(tail -n 3 /tmp/pg-install.log 2>&1)"
    fi
    sysrc postgresql_enable=YES >/dev/null
    sysrc postgresql_initdb_flags="--encoding=utf-8 --lc-collate=C --auth-local=trust --auth-host=scram-sha-256" >/dev/null
    service postgresql initdb >/tmp/pg-initdb.log 2>&1
    service postgresql start >/dev/null 2>&1
    if wait_until 60 su -m postgres -c "psql -q -d postgres -c 'SELECT 1'"; then ok "it runs"; else fail "it does not run: $(tail -n 3 /tmp/pg-initdb.log)"; fi
    su -m postgres -c "psql -q -d postgres -v ON_ERROR_STOP=1" <<SQL || fail "the account and the database could not be made"
CREATE ROLE $dbuser LOGIN PASSWORD '$(printf '%s' "$password" | sed "s/'/''/g")';
CREATE DATABASE $dbname OWNER $dbuser ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C';
SQL
    if [ "$(echo "SELECT COUNT(*) FROM pg_tables WHERE schemaname = 'public';" | sql | tr -d '[:space:]')" = 0 ]; then
        ok "the account $dbuser reaches its database over TCP, which has no tables"
    else
        fail "the account $dbuser cannot reach an empty database over TCP"
    fi
}

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f installers/freebsd-15.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The PEAR modules must come from Composer, not files/pear: a system where
# Composer does not work shows here (composer_fallback, in installer-lib.sh).
export MAIA_COMPOSER_REQUIRED=1

release=$(freebsd-version -u)
major=${release%%.*}
installer=installers/freebsd-$major.sh
[ -f "$installer" ] || { echo "there is no installer for FreeBSD $major" >&2; exit 2; }

host=mx
domain=maia.test
fqdn=$host.$domain
# (names of its own, and a password with every character that means something
# to a shell, to SQL, or to Perl's, PHP's and Postfix's files)
dbname=maia_mail
dbuser=maia_app
password="te'st\"=\\\$#&%-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"

if [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
    # tests/freebsd/upgrade-and-test.sh: the install is there already, upgraded
    note "FreeBSD $release: the install that is here"
    # (the database and its login, as this host's maia.conf has them)
    eval "$(perl -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my @v = (dbname => $dsn =~ /^DBI:\w+:(?:.*?(?:database|dbname)=)?([^:;]+)/i ? $1 : "", dbuser => $username, password => $password);
        while (my ($n, $v) = splice(@v, 0, 2)) { $v =~ s/\x27/\x27\\\x27\x27/g; print "$n=\x27$v\x27\n" }' /usr/local/etc/maia-mailguard/maia.conf)"
else
    note "FreeBSD $release: $installer, unattended"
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
        MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/install-stop.log 2>&1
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
        if [ ! -e /usr/local/etc/maia-mailguard/maia.conf ] && [ ! -e /usr/local/sbin/maiad ]; then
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
    # something else named maia in Apache's document root already, which the
    # installer is told to move aside
    mkdir -p /usr/local/www/apache24/data/maia
    echo "another site's page" >/usr/local/www/apache24/data/maia/index.html
    echo "WEB_MAIA=move" >>installer.tmpl
    # what is this host's own, before (tests/host-state.sh)
    sh tests/host-state.sh before
    failures=$((failures + $?))
    if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/install.log 2>&1; then
        ok "the installer ran to its end"
    else
        fail "the installer stopped with status $?"
    fi
    echo "--- the installer's output, without pkg's progress"
    grep -v -e '^\[[0-9]*/[0-9]*\]' -e '^Fetching ' -e '^Extracting ' -e '^Installing ' -e '^Checking integrity' \
        -e '^Proceed with ' -e '^$' /tmp/install.log | cut -c1-240 | tail -n 400
    echo "--- end of the installer's output"
    note "what is this host's own, the ports and the services"
    sh tests/host-state.sh after /tmp/install.log
    failures=$((failures + $?))
fi

note "what the installer left behind"
pkg info -x '^mysql|^mariadb|^php[0-9]+-[0-9]|^apache24|^postfix|^clamav|^spamassassin|^perl5|^7-zip|^unrar|^rar-' 2>/dev/null \
    | tr '\n' ' '
echo
web_config=/usr/local/www/maia-mailguard/config.php
[ "$no_web" = 1 ] && web_config=
for file in /usr/local/sbin/maiad /usr/local/etc/maia-mailguard/maiad.conf /usr/local/etc/maia-mailguard/maia.conf \
        $web_config /usr/local/share/maia-mailguard/scripts/configtest.pl; do
    if [ -s "$file" ]; then ok "$file is there"; else fail "$file is missing"; fi
done
# the configuration files hold the database password: root's, readable by
# the group that needs them, and by no other account
private() {
    _got=$(stat -f '%Su:%Sg %Lp' "$1" 2>&1)
    if [ "$_got" = "root:$2 640" ]; then ok "$1 is root:$2, mode 640"; else fail "$1 is '$_got', not 'root:$2 640'"; fi
}
private /usr/local/etc/maia-mailguard/maiad.conf vscan
private /usr/local/etc/maia-mailguard/maia.conf vscan
[ -n "$web_config" ] && private "$web_config" www
if [ "$db_mode" = pgsql ]; then
    # sql logs in as maia, with its password, over TCP
    tables=$(echo "SELECT tablename FROM pg_tables WHERE schemaname = 'public';" | sql 2>&1 | wc -l | tr -d ' ')
    if [ "$tables" -ge 20 ]; then ok "the database has Maia's tables ($tables)"; else fail "the database has $tables tables"; fi
    conf=/usr/local/etc/maia-mailguard
    if grep -q "^\$dsn = 'DBI:Pg:dbname=$dbname;host=127.0.0.1;port=5432';" $conf/maia.conf \
        && grep -q "DBI:Pg:dbname=$dbname;host=127.0.0.1;port=5432" $conf/maiad.conf \
        && { [ "$no_web" = 1 ] || grep -q "'pgsql:host=127.0.0.1;port=5432;dbname=$dbname'" "$web_config"; }; then
        ok "maia.conf, maiad.conf and config.php connect to PostgreSQL"
    else
        fail "the configuration does not connect to PostgreSQL: $(grep -h -E '^\$dsn|^@lookup_sql_dsn|^ *\$maia_sql_dsn' $conf/maia.conf $conf/maiad.conf $web_config 2>&1 | tr '\n' ' ')"
    fi
    got=$(echo "SELECT language_name FROM maia_languages WHERE abbreviation = 'ca';" | sql)
    if [ "$got" = "Català" ]; then
        ok "the tables' text is loaded as UTF-8 (Català)"
    else
        fail "maia_languages has '$got' for Catalan, not 'Català'"
    fi
    got=$(echo "SELECT reminder_template_file FROM maia_config WHERE id = 0;" | sql)
    if [ "$got" = /usr/local/etc/maia-mailguard/templates/reminder.tpl ]; then
        ok "maia_config names the reminder template with its folder"
    else
        fail "maia_config.reminder_template_file is '$got'"
    fi
else
    tables=$(echo "SHOW TABLES;" | sql 2>&1 | wc -l | tr -d ' ')
    if [ "$tables" -ge 20 ]; then ok "the database has Maia's tables ($tables)"; else fail "the database has $tables tables"; fi
    if echo "SELECT 1;" | mysql --batch --skip-column-names -u "$dbuser" -p"$password" "$dbname" >/dev/null 2>&1; then
        ok "the account $dbuser can log in to the database $dbname with its password"
    else
        fail "the account $dbuser cannot log in to the database $dbname"
    fi
fi

# ClamAV: freshclam, in the installer, needs the Internet and is sometimes
# refused. Without its signatures a signature for the EICAR test file alone
# lets clamd start, which is all this test needs.
note "the virus scanner"
if ls /var/db/clamav/*.c[vl]d >/dev/null 2>&1; then
    echo "signatures from freshclam: $(ls /var/db/clamav | tr '\n' ' ')"
else
    echo "freshclam left no signatures; using one for the EICAR test file alone"
    mkdir -p /var/db/clamav
    echo '44d88612fea8a8f36de82e1278abb02f:68:Eicar-Test-Signature' >/var/db/clamav/test.hdb
    chown -R clamav:clamav /var/db/clamav
fi
service clamav_clamd restart >/dev/null 2>&1 || service clamav_clamd start
if wait_until 180 test -S /var/run/clamav/clamd.sock; then ok "clamd is listening"; else fail "clamd did not start"; fi
service maiad restart >/dev/null 2>&1 || service maiad start

note "services"
ports="25 80 10024 10025"
[ "$no_web" = 1 ] && ports="25 10024 10025"
for port in $ports; do
    if wait_until 120 nc -z 127.0.0.1 "$port"; then ok "port $port answers"; else fail "nothing answers on port $port"; fi
done
ps -ax -o user,command | grep -e '[m]aiad' -e '[c]lamd' -e '[m]ysqld' -e '[h]ttpd' -e '[p]hp-fpm' -e '[p]ostfix/master' \
    | cut -c1-110 | sort | uniq -c | sort -rn | head -n 12

note "SpamAssassin"
# (docs/spamassassin-source.txt; its own output says where it came from)
if [ "${MAIA_TEST_SA:-release}" = package ]; then
    sh tests/sa-release-test.sh package
elif [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
    sh tests/sa-release-test.sh release
else
    sh tests/sa-release-test.sh release /tmp/install.log
fi
failures=$((failures + $?))

note "SpamAssassin's rules"
rules=$(find /var/db/spamassassin -name '*.cf' 2>/dev/null | wc -l | tr -d ' ')
if [ "$rules" -ge 20 ]; then ok "sa-update fetched the rules ($rules files)"; else fail "SpamAssassin has $rules rule files in /var/db/spamassassin"; fi

if [ "$no_web" != 1 ]; then
    note "PHP"
    if php -m 2>/dev/null | grep -q -x mcrypt; then
        ok "PHP has the mcrypt extension ($(pkg info -x '^php83-(pecl-)?mcrypt' 2>/dev/null | tr '\n' ' '))"
    else
        fail "PHP has no mcrypt extension"
    fi
    # (what takes its place where there is no such package. An installer
    # before this check left it out, and the upgrade installs it only where
    # the web interface needs it)
    if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
        [ -f /usr/local/share/pear/phpseclib/mcrypt_compat/mcrypt.php ] && [ -d /usr/local/share/pear/phpseclib/Crypt ] \
            && ok "phpseclib, with its mcrypt_compat, is in /usr/local/share/pear" \
            || fail "phpseclib or its mcrypt_compat is not in /usr/local/share/pear: $(ls /usr/local/share/pear/phpseclib 2>&1 | tr '\n' ' ')"
    fi
fi

note "configtest.pl"
/usr/local/share/maia-mailguard/scripts/configtest.pl >/tmp/configtest.log 2>&1
status=$?
cat /tmp/configtest.log | cut -c1-200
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
# maiad is started as root, so configtest.pl checks that it is root's, in a
# directory only root can change (docs/maiad-install-path.txt). Then once
# more with /usr/local/sbin writable by its group for a moment, which it has
# to report.
if grep -q '^maiad install path *: OK$' /tmp/configtest.log; then
    ok "configtest.pl finds maiad installed as it should be, in /usr/local/sbin"
else
    fail "configtest.pl does not report maiad's install path as OK"
fi

# (on the BSDs a child that is still at work holds the port: tests/
# maiad-stop.pl)
note "maiad's stop, with a child that is busy"
perl tests/maiad-stop.pl /usr/local/sbin/maiad
failures=$((failures + $?))

note "SpamAssassin's DMARC checks"
sh tests/dmarc.sh vscan
failures=$((failures + $?))

# (its plugin is off in FreeBSD's package of SpamAssassin, frontend/
# sa-plugins.sh; whether Razor's servers answer is not looked at. --lint alone
# leaves the network checks out)
note "SpamAssassin's Razor checks"
( cd / && su -m vscan -c 'env HOME=/var/maiad spamassassin -x -D razor2 --net --lint' ) >/tmp/razor.log 2>&1
if grep -q 'razor2 is available, version' /tmp/razor.log; then
    ok "SpamAssassin has Razor's plugin on, and it finds its module: $(sed -n 's/.*razor2 is available, //p' /tmp/razor.log | head -n 1)"
else
    fail "SpamAssassin does not use Razor:"
    head -n 5 /tmp/razor.log
fi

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
sbin_mode=$(stat -f %Mp%Lp /usr/local/sbin)
chmod g+w /usr/local/sbin
/usr/local/share/maia-mailguard/scripts/configtest.pl >/tmp/configtest-sbin.log 2>&1
chmod "$sbin_mode" /usr/local/sbin
if grep -q '^maiad install path *: WARNING : directory /usr/local/sbin is writable by group or others$' /tmp/configtest-sbin.log; then
    ok "configtest.pl warns when /usr/local/sbin is writable by its group"
else
    fail "configtest.pl does not warn when /usr/local/sbin is writable by its group"
    grep 'maiad install path' /tmp/configtest-sbin.log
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
if /usr/local/share/maia-mailguard/scripts/maiadbtool.pl --add-domain "$fqdn" >/tmp/add-domain.log 2>&1; then
    ok "maiadbtool.pl added the domain $fqdn"
else
    fail "maiadbtool.pl --add-domain: $(tail -n 5 /tmp/add-domain.log | tr '\n' ' ')"
fi
echo "UPDATE policy SET virus_lover = 'N', spam_lover = 'N', banned_files_lover = 'Y', bad_header_lover = 'Y',
          bypass_virus_checks = 'N', bypass_spam_checks = 'N', bypass_banned_checks = 'Y', bypass_header_checks = 'Y',
          discard_viruses = 'N', discard_spam = 'N', spam_modifies_subj = 'N',
          spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5;" | sql \
    || fail "the policies could not be set"
pw useradd tester -m -s /usr/sbin/nologin >/dev/null 2>&1 || true
recipient=tester@$fqdn
mailbox=/var/mail/tester
if [ "$delivery" = local ]; then
    # the mail domain's mail, delivered to the account's ~/Maildir
    recipient=tester@$domain
    mailbox=$(pw usershow tester | cut -d: -f9)/Maildir
fi

note "mail through Postfix, the filter, and back"
send() {
    # KIND SUBJECT [more options for send-mail.py, such as --size BYTES]
    _subject=$2
    _kind=$1
    shift 2
    python3 tests/freebsd/send-mail.py --to "$recipient" --kind "$_kind" --subject "$_subject" "$@"
    _status=$?
    case "$_status" in
        0) ok "$_subject: accepted by Postfix" ;;
        3) echo "skip - $_subject: the program to make that archive is not installed" ;;
        *) fail "$_subject: not accepted" ;;
    esac
    return "$_status"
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

for kind in virus zip-virus rar-virus 7z-virus; do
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
scanner_failed=$(maiad_logged | grep -e 'av-scanner FAILED' -e 'ask_av (.*) FAILED' \
    -e 'all primary virus scanners failed' -e 'ALL VIRUS SCANNERS FAILED' -e 'File path check failure')
if [ -n "$scanner_failed" ]; then
    fail "a virus scanner failed, and maiad went on to the next:"
    echo "$scanner_failed" | tail -n 5 | cut -c1-240
else
    ok "clamd scanned the mail itself: no virus scanner failed"
fi
# Where filtered mail goes (MAIA_TEST_DELIVERY=server): on to the mail
# server that tests/smtp-sink.py stands in for (MAIA_TEST_DELIVERY=server),
# or to mailboxes here (local), by the domain's transport in Maia's table of
# domains, which Postfix reads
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
        _got=$(stat -f '%Su:%Sg %Lp' "$pf_dir/maia-$f.cf" 2>&1)
        if [ "$_got" = "root:postfix 640" ]; then
            ok "$pf_dir/maia-$f.cf is root:postfix, mode 640"
        else
            fail "$pf_dir/maia-$f.cf is '$_got', not 'root:postfix 640'"
        fi
    done
    lookup=mysql
    [ "$db_mode" = pgsql ] && lookup=pgsql
    if pkg info -e "postfix-$lookup"; then ok "Postfix is postfix-$lookup"; else fail "postfix-$lookup is not installed: $(pkg info -x '^postfix' | tr '\n' ' ')"; fi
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
    _got=$(echo "SELECT transport FROM maia_domains WHERE domain = '@$domain';" | sql)
    if [ "$_got" = "$want_transport" ]; then
        ok "Maia's table has @$domain, with the transport $want_transport"
    else
        fail "@$domain's transport in Maia's table is '$_got'"
    fi
    _got=$(echo "SELECT COUNT(*) FROM maia_users WHERE user_name = '@$domain';" | sql | tr -d '[:space:]')
    if [ "$_got" = 1 ]; then ok "it has its domain default user, as the web interface adds"; else fail "@$domain has $_got domain default users"; fi

    # what an outside mail server is told (XCLIENT, tests/smtp-rcpt.py)
    postconf -e smtpd_authorized_xclient_hosts=127.0.0.1
    postfix reload >/dev/null 2>&1
    sleep 2
    answer() {
        _got=$(python3 tests/smtp-rcpt.py "$1")
        case "$_got" in
            $2) ok "RCPT TO:<$1> from outside: $_got" ;;
            *) fail "RCPT TO:<$1> from outside: $_got, not $2" ;;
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
    /usr/local/share/maia-mailguard/scripts/maiadbtool.pl --add-domain "later.$domain" >/dev/null 2>&1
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
    db_service=mysql-server
    [ "$db_mode" = pgsql ] && db_service=postgresql
    service "$db_service" stop >/dev/null 2>&1
    # (until the database no longer answers: Debian's postgresql.service
    # is stopped before its clusters are, and systemctl returns meanwhile)
    db_down() { ! echo "SELECT 1;" | sql >/dev/null 2>&1; }
    wait_until 60 db_down || fail "the database still answers, a minute after it was stopped"
    # (addresses that no smtpd process has looked up: one keeps its answer
    # for the address it looked up last, and would not ask the database)
    answer "stopped@$domain" '4[0-9][0-9] *Temporary lookup failure*'
    service "$db_service" start >/dev/null 2>&1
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
    # at /maia, through the Alias in the installer's Includes/maia.conf, and
    # no link in Apache's document root
    if [ -z "${MAIA_TEST_WEB_URL:-}" ]; then
        # (php.conf: on a new install; the upgrade leaves an earlier one that
        # does not name the installers' link of before as it is)
        cmp -s freebsd/etc/maia.conf /usr/local/etc/apache24/Includes/maia.conf \
            && { [ "${MAIA_TEST_INSTALLED:-0}" = 1 ] || cmp -s freebsd/etc/php.conf /usr/local/etc/apache24/Includes/php.conf; } \
            && ok "Apache's Includes has this version's maia.conf, with the Alias /maia, and php.conf" \
            || fail "Apache's Includes does not have this version's maia.conf and php.conf"
        [ ! -e /usr/local/www/apache24/data/maia ] && [ ! -L /usr/local/www/apache24/data/maia ] \
            && [ ! -e /usr/local/www/apache24/data/maia-mailguard ] && [ ! -L /usr/local/www/apache24/data/maia-mailguard ] \
            && ok "Apache's document root has no maia and no maia-mailguard" \
            || fail "Apache's document root has a maia or a maia-mailguard: $(ls -l /usr/local/www/apache24/data | tr '\n' ' ')"
        # the installer's look at Apache's configuration: nothing to say of
        # the one here; a warning when httpd.conf does not read Includes/
        (
            ok() { :; }
            warn() { echo "warning: $*"; }
            . ./freebsd/scripts/web-packages.sh
            apache_checks >/tmp/apache-checks.log 2>&1
            sed 's|^Include etc/apache24/Includes/|#&|' /usr/local/etc/apache24/httpd.conf >/tmp/httpd-no-includes.conf
            apache_checks /tmp/httpd-no-includes.conf >/tmp/apache-checks-no-includes.log 2>&1
            true
        )
        [ ! -s /tmp/apache-checks.log ] && ok "apache_checks has nothing to say of Apache's configuration here" \
            || { fail "apache_checks warns of Apache's configuration here:"; cat /tmp/apache-checks.log; }
        ! cmp -s /usr/local/etc/apache24/httpd.conf /tmp/httpd-no-includes.conf \
            && grep -q 'does not read Apache.s Includes folder' /tmp/apache-checks-no-includes.log \
            && ok "with the Include line commented out, apache_checks says that PHP and /maia/ need it" \
            || { fail "apache_checks does not warn of an httpd.conf without the Include line:"; cat /tmp/apache-checks-no-includes.log; }
    fi
    if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
        # the address by the host's full name, and no other; how to become
        # the administrator is the last thing the installer says, under a
        # heading of its own
        grep -q "https://$fqdn/maia/login.php?super=register" /tmp/install.log \
            && grep -q "https://$fqdn/maia/admin/configtest.php" /tmp/install.log \
            && ! grep -q 'https*://[^ ]*/maia-mailguard/' /tmp/install.log \
            && ! grep -q "https*://$host/maia/" /tmp/install.log \
            && ok "the installer names https://$fqdn/maia/ at its end, by the host's full name" \
            || fail "the installer names another address at its end than https://$fqdn/maia/"
        last=$(grep -n "Last step: register Maia's first administrator" /tmp/install.log | tail -n 1 | cut -d: -f1)
        [ -n "$last" ] && sed -n "$last,\$p" /tmp/install.log | grep -q "https://$fqdn/maia/login.php?super=register" \
            && [ "$(sed -n "$last,\$p" /tmp/install.log | grep -c .)" -le 7 ] \
            && ok "registering the first administrator is the installer's last word, under its own heading" \
            || { fail "registering the first administrator is not the last thing the installer says:"; tail -n 12 /tmp/install.log; }
        [ -f /usr/local/www/apache24/maia.moved/index.html ] \
            && grep -q "another site's page" /usr/local/www/apache24/maia.moved/index.html \
            && grep -q 'moved /usr/local/www/apache24/data/maia aside' /tmp/install.log \
            && ok "what was at /usr/local/www/apache24/data/maia is moved aside, to /usr/local/www/apache24/maia.moved" \
            || fail "what was at /usr/local/www/apache24/data/maia is not moved aside to maia.moved"
    fi
    page=$(fetch -q -o - "$web_url/login.php" 2>&1)
    if echo "$page" | grep -q 'id="loginform"'; then
        ok "the login page is served"
    else
        fail "no login form at $web_url/login.php: $(echo "$page" | head -n 5 | cut -c1-200)"
    fi
    # the folder's own address: index.php must be its index page, in the
    # installer's Apache setup. It sends the browser on, to login.php when
    # no one is logged in (else to welcome.php); the redirect is not
    # followed, as later ones go to the host's name.
    if [ -z "${MAIA_TEST_WEB_URL:-}" ]; then
        got=$(python3 - "$web_url/" <<'PY' 2>&1
import sys, urllib.parse, http.client
u = urllib.parse.urlsplit(sys.argv[1])
c = http.client.HTTPConnection(u.hostname, u.port or 80, timeout=30)
c.request("GET", u.path)
r = c.getresponse()
print(r.status, r.getheader("Location") or "")
PY
)
        case "$got" in
            30[0-9]\ *login.php*|30[0-9]\ *welcome.php*) ok "$web_url/ is served by index.php" ;;
            *) fail "$web_url/ is not served by index.php: $(echo "$got" | tail -n 1 | cut -c1-200)" ;;
        esac
    fi
    if page=$(fetch -q -o - "$web_url/admin/configtest.php" 2>&1); then :; else
        fail "admin/configtest.php could not be fetched: $(echo "$page" | head -n 2 | cut -c1-200)"
    fi
    printf '%s\n' "$page" >/tmp/configtest-php.html
    echo "$page" | sed -e 's/<[^>]*>/ /g' -e 's/&nbsp;/ /g' | tr -s ' \t' ' ' | grep -v '^ *$' | cut -c1-160 | head -n 80
    if echo "$page" | grep -q -i -e 'Fatal error' -e 'Parse error' -e 'Uncaught'; then
        fail "admin/configtest.php ends in a PHP error"
    elif echo "$page" | grep -q -i 'FAILED'; then
        fail "admin/configtest.php reports a failure, above"
    else
        ok "admin/configtest.php has nothing to complain about"
    fi

    # The PEAR modules, as Composer installed them from
    # files/composer/composer.lock, in /usr/local/share/maia-mailguard/vendor:
    # configtest.php says so, and has each module there with its version.
    rows=$(echo "$page" | tr -d '\n' | awk '{ gsub(/<\/tr>/, "\n"); print }' \
        | sed -e 's/<[^>]*>/ /g' | tr -s ' ' | sed 's/^ //' | grep -E '^(PEAR|Net_IMAP )')
    bad=
    for m in PEAR PEAR::Mail_mimeDecode PEAR::Pager PEAR::Net_Socket PEAR::Net_SMTP PEAR::Auth_SASL \
            Net_IMAP PEAR::Net_POP3 PEAR::Log; do
        echo "$rows" | grep -q "^$m OK : [0-9]" || bad="$bad $m"
    done
    if ! echo "$rows" | grep -q '^PEAR modules from OK : Composer, in /usr/local/share/maia-mailguard/vendor'; then
        fail "the PEAR modules do not come from Composer: $(echo "$rows" | grep '^PEAR modules from' | cut -c1-200)"
    elif [ -n "$bad" ]; then
        fail "these PEAR modules are not there with their versions:$bad"
    else
        ok "the PEAR modules come from Composer, in /usr/local/share/maia-mailguard/vendor, each with its version"
    fi
    if grep -q 'lock file is not up to date' /tmp/install.log 2>/dev/null; then
        fail "files/composer/composer.lock is not up to date with composer.json"
    fi

    # Mail_mimeDecode as the message viewer uses it, from the web interface's
    # folder with nothing but autoload.php to find it: a quoted-printable body
    # (PEAR's release 1.5.6 stops PHP 8 there, with create_function)
    php_cli=php
    for p in php php-8.3 php83; do
        if command -v "$p" >/dev/null 2>&1; then php_cli=$p; break; fi
    done
    printf 'Subject: qp\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nCaf=C3=A9 =3D 1\r\n' >/tmp/qp.eml
    body=$(cd /usr/local/www/maia-mailguard && "$php_cli" -d include_path=. -r 'require "autoload.php"; require_once "Mail/mimeDecode.php";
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
    imap=$(cd /usr/local/www/maia-mailguard && "$php_cli" -d include_path=. -r 'require "autoload.php"; require_once "Net/IMAP.php";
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
fi

# Mailboxes on this host (MAIA_TEST_DELIVERY=local): the certificate, port
# 587, IMAP and POP3, and the web interface's logins, which Dovecot checks
if [ "$delivery" = local ]; then
    note "mailboxes on this host"
    web=$web_url
    [ "$no_web" = 1 ] && web=-
    sh tests/mailboxes-test.sh "$domain" "$web" python3
    failures=$((failures + $?))
    if [ "$no_web" != 1 ]; then
        _got=$(echo "SELECT COUNT(*) FROM maia_users WHERE user_name = 'tester@$domain';" | sql | tr -d '[:space:]')
        if [ "$_got" = 1 ]; then
            ok "the first login made tester's account in Maia"
        else
            fail "Maia has $_got accounts named tester after the login"
        fi
    fi
    # the installer's Postfix step again, as an upgrade runs it: what it set
    # up is kept as it is
    if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
        _files="/usr/local/etc/postfix/main.cf /usr/local/etc/postfix/master.cf /usr/local/etc/dovecot/dovecot.conf"
        _before=$(cat $_files | cksum)
        if sh freebsd/scripts/postfix-setup.sh >/tmp/postfix-again.log 2>&1; then
            ok "the installer's Postfix step runs again without a problem"
        else
            fail "the installer's Postfix step, run again: $(grep -E '^(warning|error): ' /tmp/postfix-again.log | head -n 3)"
        fi
        if [ "$(cat $_files | cksum)" = "$_before" ]; then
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
    ct=$(crontab -u vscan -l 2>/dev/null)
    n=$(printf '%s\n' "$ct" | grep -c -E "^[0-9][0-9,* ]*[[:space:]]/usr/local/share/maia-mailguard/scripts/(process-quarantine|stats-snapshot|expire-quarantine-cache|load-sa-rules|send-quarantine-digests)\.pl > /dev/null\$")
    if [ "$n" = 5 ] && printf '%s\n' "$ct" | grep -q '^# begin_maia_cron$' && printf '%s\n' "$ct" | grep -q '^# end_maia_cron$' \
            && printf '%s\n' "$ct" | grep -q "^#9 21 \* \* 1[[:space:]]/usr/local/share/maia-mailguard/scripts/send-quarantine-reminders.pl"; then
        ok "the crontab of vscan has Maia's five jobs, the digests among them, and the weekly reminder commented out"
    else
        fail "the crontab of vscan does not have Maia's jobs as the installer sets them up:"
        printf '%s\n' "$ct" | sed 's/^/  /'
    fi
    crontab -u root -l 2>/dev/null | grep -q -E '^3 3 \* \* \*[[:space:]]/[^ ]*/sa-update > /dev/null && .*maiad' \
        && ok "root's crontab runs sa-update each night, and restarts maiad when it fetched new rules" \
        || { fail "root's crontab does not run sa-update:"; crontab -u root -l 2>&1 | sed 's/^/  /'; }
    grep -q "cron runs Maia's maintenance jobs, from the crontab of" /tmp/install.log \
        && grep -q 'installer put them in the crontab of' /tmp/install.log \
        && ok "the installer says so, where it sets them up and at its end" \
        || fail "the installer does not say that it set the cron jobs up"
    # each job once, as cron runs it: as the account, with the crontab's PATH
    cron_path=$(printf '%s\n' "$ct" | sed -n 's/^PATH=//p')
    : >/tmp/cron-stderr.log
    for job in process-quarantine stats-snapshot expire-quarantine-cache load-sa-rules send-quarantine-digests; do
        if su -m vscan -c "PATH=$cron_path /usr/local/share/maia-mailguard/scripts/$job.pl" >"/tmp/cron-$job.log" 2>"/tmp/cron-$job.err"; then
            ok "$job.pl runs as vscan, as cron runs it"
        else
            fail "$job.pl, as cron runs it, stopped with status $?: $(cat "/tmp/cron-$job.log" "/tmp/cron-$job.err" | tail -n 3 | cut -c1-200 | tr '\n' ' ')"
        fi
        grep -v '^[[:space:]]*$' "/tmp/cron-$job.log" | head -n 5 | sed "s/^/  $job.pl: /"
        # what a job says on stderr, cron mails to the account at each run:
        # checked with the warnings, at the end
        sed "s/^/$job.pl: /" "/tmp/cron-$job.err" >>/tmp/cron-stderr.log
    done
    # setting them up again adds nothing
    before=$(crontab -u vscan -l 2>/dev/null | grep -c 'begin_maia_cron')
    sh ./install --cron >/tmp/cron-again.log 2>&1
    [ "$before" = 1 ] && [ "$(crontab -u vscan -l 2>/dev/null | grep -c 'begin_maia_cron')" = 1 ] \
        && grep -q 'left as it is' /tmp/cron-again.log \
        && ok "./install --cron finds them there, asks nothing, and leaves the crontab as it is" \
        || { fail "./install --cron changed the crontab, or stopped:"; tail -n 5 /tmp/cron-again.log; }
    cron_acct=vscan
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
maiad_logged >/tmp/maillog-test.txt
set -- configtest.pl:/tmp/configtest.log configtest.php:/tmp/configtest-php.html maillog:/tmp/maillog-test.txt
[ "${MAIA_TEST_INSTALLED:-0}" = 1 ] || set -- install:/tmp/install.log cron:/tmp/cron-stderr.log "$@"
# an upgraded install is named so (debian-12-upgraded): what only the upgrade
# leaves is listed for it alone
platform="freebsd-${release%%-*}"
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
    if [ "${MAIA_TEST_INSTALLED:-0}" = 1 ]; then
        sh tests/check-and-test.sh whole '^Files: ' '^Configuration: ' '^Services: ' '^Jobs: ' '^SpamAssassin: ' '^Viruses: ' '^Database: '
        failures=$((failures + $?))
    else
        sh tests/check-and-test.sh whole "$@"
        failures=$((failures + $?))
        sh tests/check-and-test.sh broken "$@"
        failures=$((failures + $?))
        sh tests/check-and-test.sh mail "$recipient"
        failures=$((failures + $?))
        sh tests/check-and-test.sh asked "scan web cron"
        failures=$((failures + $?))
    fi
fi

# Channels of rules for SpamAssassin: KAM's, from its own servers
if [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "channels of rules for SpamAssassin"
    sh tests/sa-channels-test.sh real
    failures=$((failures + $?))
fi

# the way back from Maia's patched SpamAssassin to the system's package,
# last: what is tested above is the release
if [ "${MAIA_TEST_SA:-release}" != package ] && [ "${MAIA_TEST_INSTALLED:-0}" != 1 ]; then
    note "the system's package of SpamAssassin again (frontend/sa-package-back.sh)"
    sh tests/sa-release-test.sh back
    failures=$((failures + $?))
fi

if [ "$failures" -gt 0 ]; then
    note "the mail log's last lines"
    tail -n 120 /var/log/maillog 2>/dev/null | cut -c1-260
    echo
    echo "$failures check(s) failed on FreeBSD $release"
    exit 1
fi
echo
echo "all checks passed on FreeBSD $release"
