#!/bin/sh
# tests/import/database.sh
#
# maia-db-import.pl: old Maia databases of both kinds and layouts
# (tests/import/old-database.pl), copied into new ones of both kinds, from the
# servers and from dumps; and what happens when it cannot. It starts a MariaDB
# and a PostgreSQL server of its own, in a folder of its own, which have the
# old and the new databases. Where Docker works, MySQL 8.4 is one more, as an
# old server and a new one. The servers of about 2010 are
# tests/import/old-hosts.sh's.
#
# Run as root (the servers run as nobody), with MariaDB's and PostgreSQL's
# server programs, and Perl's DBI, DBD::mysql and DBD::Pg.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
tool=$top/maia_scripts/maia-db-import.pl
failures=0
note() { printf '\n=== %s\n' "$*"; }
ok()   { printf 'ok   - %s\n' "$*"; }
fail() { printf 'FAIL - %s\n' "$*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/maia-db-test.XXXXXX) || exit 1
chmod 755 "$work"
. "$top/tests/import/servers.sh"
my84=no
if [ "${MAIA_TEST_DOCKER:-yes}" = yes ] && docker info >/dev/null 2>&1; then
    : >"$work/docker"
    docker run -d --name "$container" -p 127.0.0.1:33307:3306 -e MYSQL_ROOT_PASSWORD=root mysql:8.4 --max-allowed-packet=64M --log-bin-trust-function-creators=1 >/dev/null
    my8() { docker exec -i -e MYSQL_PWD=root "$container" mysql --protocol=tcp -h 127.0.0.1 -uroot "$@"; }
    if within my8 -e 'SELECT 1'; then my84=yes; ok "MySQL $(my8 -N -e 'SELECT VERSION()')"; else fail "MySQL 8.4 did not start"; fi
fi

old_password="it's \"old\""
# old KIND LAYOUT: the old database, made new, which the account "old" may read
old() {
    case "$1" in
    mysql)
        my -e "DROP DATABASE IF EXISTS old; CREATE DATABASE old CHARACTER SET latin1; CREATE OR REPLACE USER old@127.0.0.1 IDENTIFIED BY 'it''s \"old\"'; GRANT SELECT ON old.* TO old@127.0.0.1"
        perl "$top/tests/import/old-database.pl" mysql "$2" | my --default-character-set=latin1 --init-command="SET SESSION sql_mode=''" old
        ;;
    pgsql)
        pg -c 'DROP DATABASE IF EXISTS old' -c 'DROP ROLE IF EXISTS old' -c "CREATE ROLE old LOGIN PASSWORD 'it''s \"old\"'" >/dev/null 2>&1
        pg -c 'CREATE DATABASE old'
        perl "$top/tests/import/old-database.pl" pgsql "$2" | pg old >/dev/null
        pg old -c 'GRANT SELECT ON ALL TABLES IN SCHEMA public TO old'
        ;;
    mysql84)
        my8 -e "DROP DATABASE IF EXISTS old; CREATE DATABASE old CHARACTER SET latin1; DROP USER IF EXISTS old; CREATE USER old IDENTIFIED BY 'it''s \"old\"'; GRANT SELECT ON old.* TO old"
        perl "$top/tests/import/old-database.pl" mysql "$2" | my8 --default-character-set=latin1 --init-command="SET SESSION sql_mode=''" --max-allowed-packet=64M old
        ;;
    esac
}
# new KIND: the new database with Maia's tables, as the installer makes it, and
# the maia.conf that names it
new() {
    case "$1" in
    mysql)
        my -e "DROP DATABASE IF EXISTS maia; CREATE DATABASE maia; CREATE OR REPLACE USER maia@127.0.0.1 IDENTIFIED BY 'pw'; GRANT ALL ON maia.* TO maia@127.0.0.1"
        my --default-character-set=utf8mb4 maia <"$top/files/maia-mysql-linux.sql"
        MAIA_DB_TYPE=mysql MAIA_DB_PORT=$myport _dsn="DBI:mysql:database=maia;host=127.0.0.1;port=$myport"
        ;;
    pgsql)
        pg -c 'DROP DATABASE IF EXISTS maia' -c 'DROP ROLE IF EXISTS maia' -c "CREATE ROLE maia LOGIN PASSWORD 'pw'" >/dev/null 2>&1
        pg -c 'CREATE DATABASE maia OWNER maia'
        PGPASSWORD=pw psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$pgport" -U maia maia <"$top/files/maia-pgsql.sql" >/dev/null 2>"$work/schema.err" || { fail "Maia's tables in PostgreSQL"; cat "$work/schema.err"; }
        MAIA_DB_TYPE=pgsql MAIA_DB_PORT=$pgport _dsn="DBI:Pg:dbname=maia;host=127.0.0.1;port=$pgport"
        ;;
    mysql84)
        my8 -e "DROP DATABASE IF EXISTS maia; CREATE DATABASE maia; DROP USER IF EXISTS maia; CREATE USER maia IDENTIFIED BY 'pw'; GRANT ALL ON maia.* TO maia"
        my8 --default-character-set=utf8mb4 maia <"$top/files/maia-mysql-freebsd.sql"
        MAIA_DB_TYPE=mysql MAIA_DB_PORT=33307 _dsn="DBI:mysql:database=maia;host=127.0.0.1;port=33307;mysql_ssl=1;mysql_ssl_optional=1"
        ;;
    esac
    export MAIA_DB_TYPE MAIA_DB_PORT
    MAIA_DB_HOST=127.0.0.1 MAIA_DB_NAME=maia MAIA_DB_USER=maia MAIA_DB_PASSWORD=pw MAIA_TEST_RULES=no
    export MAIA_DB_HOST MAIA_DB_NAME MAIA_DB_USER MAIA_DB_PASSWORD MAIA_TEST_RULES
    printf '$dsn = "%s";\n$username = "maia";\n$password = "pw";\n1;\n' "$_dsn" >"$work/maia.conf"
}
# source_of KIND [PASSWORD]: how the old database is reached, as maia-export
# writes it
source_of() {
    case "$1" in mysql) _t=mysql _p=$myport ;; pgsql) _t=pgsql _p=$pgport ;; mysql84) _t=mysql _p=33307 ;; esac
    printf 'type\t%s\nhost\t127.0.0.1\nport\t%s\nname\told\nuser\told\npassword\t%s\nfrom\t/etc/maia.conf\n' "$_t" "$_p" "${2:-$old_password}"
}
import() { perl "$tool" --config "$work/maia.conf" "$@"; }
said() { grep -e "$1" "$work/said" >/dev/null; }
# arrived KIND LAYOUT WHAT
arrived() {
    if perl "$top/tests/import/old-database.pl" --check "$1" "$2" </dev/null >"$work/checked" 2>&1; then
        ok "$3: all of it arrived ($(grep -c '^ok' "$work/checked") checks)"
    else
        fail "$3:"; grep -v '^ok' "$work/checked"
    fi
}
# sums: what the new database holds
sums() {
    case "$MAIA_DB_TYPE" in
    mysql) mariadb-dump --no-defaults -h 127.0.0.1 -P "$myport" -umaia -ppw --skip-dump-date --skip-comments maia 2>/dev/null | cksum ;;
    pgsql) PGPASSWORD=pw "$pgbin/pg_dump" -h 127.0.0.1 -p "$pgport" -U maia maia | grep -v '^\\\(un\)\{0,1\}restrict' | cksum ;;
    esac
}

note "the tables it knows are Maia's"
sed -n '/^my @maia_tables/,/;/p' "$tool" | tr -c 'a-z_\n' ' ' | tr ' ' '\n' | grep -v -x -e my -e qw -e '' -e maia_tables | sort >"$work/knows"
for f in maia-mysql-linux.sql maia-mysql-freebsd.sql maia-pgsql.sql; do
    sed -n 's/^[ 	]*[Cc][Rr][Ee][Aa][Tt][Ee] [Tt][Aa][Bb][Ll][Ee] \([A-Za-z_]*\).*/\1/p' "$top/files/$f" | tr 'A-Z' 'a-z' | sort >"$work/has"
    if cmp -s "$work/knows" "$work/has"; then ok "as files/$f makes them"; else fail "files/$f has other tables:"; diff "$work/knows" "$work/has"; fi
done

note "from the servers"
old mysql 1.0.2a; old pgsql 1.0; new mysql
source_of mysql | import --report >"$work/said" 2>&1
if said '^report status=ok$' && said '^report source_schema=9$' && said '^report source_mails=3$' && said '^report target_accounts=0$'; then ok "--report says what both hold"; else fail "--report:"; cat "$work/said"; fi
if source_of mysql | import --copy >"$work/said" 2>&1; then arrived mysql 1.0.2a "MySQL, the layout of 1.0.2a, into MariaDB"; else fail "--copy from MySQL:"; cat "$work/said"; fi
sed "s,\"/etc/maia/maia.conf\",\"$work/maia.conf\"," "$top/maia_scripts/maiadbtool.pl" >"$work/maiadbtool.pl"
if perl "$work/maiadbtool.pl" --check-layout >"$work/said" 2>&1; then ok "its layout is the current one"; else fail "the layout after the copy:"; cat "$work/said"; fi
if perl "$work/maiadbtool.pl" --check-data >"$work/said" 2>&1; then ok "and its rows point at each other as they should"; else fail "maiadbtool.pl --check-data:"; cat "$work/said"; fi
if ! source_of pgsql | import --copy >"$work/said" 2>&1 && said 'of its own already, which would go: --replace'; then ok "a database with accounts is not replaced unasked"; else fail "--copy over a database in use:"; cat "$work/said"; fi
if source_of pgsql | import --copy --replace >"$work/said" 2>&1; then arrived pgsql 1.0 "PostgreSQL, the layout of 1.0, into MariaDB in its place"; else fail "--copy --replace from PostgreSQL:"; cat "$work/said"; fi
new pgsql
if source_of mysql | import --copy >"$work/said" 2>&1; then arrived mysql 1.0.2a "MySQL into PostgreSQL"; else fail "--copy into PostgreSQL:"; cat "$work/said"; fi
old pgsql 1.0.2a
if source_of pgsql | import --copy --replace >"$work/said" 2>&1; then arrived pgsql 1.0.2a "PostgreSQL, the layout of 1.0.2a, into PostgreSQL"; else fail "--copy from PostgreSQL to PostgreSQL:"; cat "$work/said"; fi
if perl "$work/maiadbtool.pl" --check-layout >"$work/said" 2>&1 && perl "$work/maiadbtool.pl" --check-data >>"$work/said" 2>&1; then ok "its layout is the current one, and its rows are in order"; else fail "the layout or the rows after the copy:"; cat "$work/said"; fi
if [ "$my84" = yes ]; then
    old mysql84 1.0; new mysql84
    if source_of mysql84 | import --copy >"$work/said" 2>&1; then
        MAIA_DB_TYPE=mysql MAIA_DB_OPTIONS=";mysql_ssl=1;mysql_ssl_optional=1"
        export MAIA_DB_OPTIONS
        arrived mysql 1.0 "MySQL 8.4 into MySQL 8.4"
        unset MAIA_DB_OPTIONS
    else fail "--copy from MySQL 8.4 to MySQL 8.4:"; cat "$work/said"; fi
    new pgsql
    if source_of mysql84 | import --copy >"$work/said" 2>&1; then arrived mysql 1.0 "MySQL 8.4 into PostgreSQL"; else fail "--copy from MySQL 8.4:"; cat "$work/said"; fi
fi

note "a Maia of today, from one kind to the other"
# What was copied goes on to the other kind of server, as a site that changes
# servers has it
new mysql
if source_of mysql | import --copy >"$work/said" 2>&1; then :; else fail "the first copy:"; cat "$work/said"; fi
new pgsql
if printf 'type\tmysql\nhost\t127.0.0.1\nport\t%s\nname\tmaia\nuser\tmaia\npassword\tpw\n' "$myport" | import --copy >"$work/said" 2>&1; then
    arrived mysql 1.0.2a "MariaDB to PostgreSQL, both of today"
else fail "MariaDB to PostgreSQL:"; cat "$work/said"; fi
new mysql
if printf 'type\tpgsql\nhost\t127.0.0.1\nport\t%s\nname\tmaia\nuser\tmaia\npassword\tpw\n' "$pgport" | import --copy >"$work/said" 2>&1; then
    arrived mysql 1.0.2a "and back"
else fail "PostgreSQL to MariaDB:"; cat "$work/said"; fi

note "from dumps, with maia-export's options"
mariadb-dump --no-defaults -S "$work/run/my.sock" -uroot --skip-lock-tables --skip-add-locks --single-transaction --quick --hex-blob \
    --complete-insert --default-character-set=binary --max-allowed-packet=64M old | gzip >"$work/mysql.gz"
"$pgbin/pg_dump" -h "$work/run" -p "$pgport" -U postgres -O -x old | gzip >"$work/pgsql.gz"
gzip -dc "$work/mysql.gz" | head -c 100000 | gzip >"$work/half.gz"
for kind in mysql pgsql; do
    if import --copy --replace --dump "$work/$kind.gz" </dev/null >"$work/said" 2>&1; then arrived "$kind" 1.0.2a "a dump of $kind"; else fail "--dump of $kind:"; cat "$work/said"; fi
done

note "SpamAssassin's data, under another name"
for to in mysql pgsql; do
    new $to
    if source_of mysql | import --copy --sa-user maia >"$work/said" 2>&1 && said "SpamAssassin's Bayes data, which was filed under vscan, is now under maia" && said "AWL data"; then
        case "$to" in mysql) got=$(my -N maia -e 'SELECT username, token_count FROM bayes_vars; SELECT DISTINCT username FROM awl' | tr '\t\n' '  ') ;;
        pgsql) got=$(pg maia -At -F ' ' -c 'SELECT username, token_count FROM bayes_vars' -c 'SELECT DISTINCT username FROM awl' | tr '\n' ' ') ;; esac
        [ "$got" = "maia 400 maia " ] && ok "into $to: what was the old account's is maia's" || fail "the names in $to: $got"
    else fail "--sa-user into $to:"; cat "$work/said"; fi
done

note "once more, into a database that is in use"
# (a domain that both have, with another way for its mail in the new one; and
# one that only the new one has)
for to in mysql pgsql; do
    new $to
    source_of mysql | import --copy >"$work/said" 2>&1 || { fail "the first copy into $to:"; cat "$work/said"; }
    if said '^  smtp_server: old.example.org$' && said '^  reminder_template_file: old-reminder.tpl$'; then ok "into $to: the settings that stay are named, with what the old one had"; else fail "the settings that stay:"; cat "$work/said"; fi
    sql="UPDATE maia_domains SET transport = 'smtp:[10.0.0.77]' WHERE domain = '@example.org'; INSERT INTO maia_domains (domain, routing_domain, transport) VALUES ('@only.example', 'only.example', 'smtp:[10.0.0.78]:26'); DELETE FROM maia_mail_recipients"
    case "$to" in mysql) my maia -e "$sql" ;; pgsql) pg maia -c "$sql" >/dev/null ;; esac
    if source_of mysql | import --copy --replace --keep-routes >"$work/said" 2>&1 && said '^Only the new database had the domain only.example (transport smtp:\[10.0.0.78\]:26).$'; then
        sql="SELECT domain, transport FROM maia_domains WHERE domain LIKE '%example%' ORDER BY domain"
        case "$to" in mysql) got=$(my -N maia -e "$sql" | tr '\t\n' '= ') ;; pgsql) got=$(pg maia -At -F = -c "$sql" | tr '\n' ' ') ;; esac
        case "$got" in
        "@example.net="*" @example.org=smtp:[10.0.0.77] ") ok "into $to: where a domain's mail goes stays, and a domain that would be lost is named" ;;
        *) fail "the domains in $to: $got" ;;
        esac
        case "$to" in mysql) my maia -e "UPDATE maia_domains SET transport = ':' WHERE domain = '@example.org'" ;; pgsql) pg maia -c "UPDATE maia_domains SET transport = ':' WHERE domain = '@example.org'" >/dev/null ;; esac
        arrived mysql 1.0.2a "the second copy into $to"
    else fail "--copy --replace --keep-routes into $to:"; cat "$work/said"; fi
    # (and by hand, without --keep-routes: the domain goes all the same)
    sql="UPDATE maia_domains SET transport = 'smtp:[10.0.0.77]' WHERE domain = '@example.org'; INSERT INTO maia_domains (domain, routing_domain, transport) VALUES ('@only.example', 'only.example', ':')"
    case "$to" in mysql) my maia -e "$sql" ;; pgsql) pg maia -c "$sql" >/dev/null ;; esac
    if source_of mysql | import --copy --replace >"$work/said" 2>&1 && said '^Only the new database had the domain only.example (transport :).$'; then
        arrived mysql 1.0.2a "into $to without --keep-routes: a domain that is lost is named too, and"
    else fail "--copy --replace into $to:"; cat "$work/said"; fi
done
status=0; source_of mysql | perl "$tool" --config "$work/none.conf" --report --source-only >"$work/said" 2>&1 || status=$?
if [ "$status" = 0 ] && said '^report status=ok' && said '^report source_mails=3$' && ! said '^report target_accounts=[1-9]'; then ok "the old one alone can be looked at, without a maia.conf"; else fail "--source-only (status $status):"; cat "$work/said"; fi

note "what cannot be done changes nothing"
new mysql
source_of mysql | import --copy >/dev/null 2>&1
before=$(sums)
status=0; import --copy --replace --dump "$work/half.gz" </dev/null >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && grep -e 'is not a complete dump' -e 'cannot be read' "$work/said" >/dev/null && [ "$(sums)" = "$before" ]; then ok "half a dump is refused"; else fail "half a dump: status $status"; cat "$work/said"; fi
for kind in mysql pgsql; do
    status=0; source_of $kind wrong | import --copy --replace >"$work/said" 2>&1 || status=$?
    if [ "$status" = 3 ] && said 'does not answer' && ! said wrong; then ok "a $kind server that lets nobody in: status 3, and the password is not shown"; else fail "a wrong password: status $status"; cat "$work/said"; fi
done
status=0; printf 'type\tmysql\nhost\t127.0.0.1\nport\t%s\nname\tmaia\nuser\tmaia\npassword\tpw\n' "$myport" | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'there is nothing to copy' && [ "$(sums)" = "$before" ]; then ok "a database is not copied onto itself"; else fail "the new database as the old one: status $status"; cat "$work/said"; fi
my old -e 'DELETE FROM maia_users'
status=0; source_of mysql | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'the copy stopped, and nothing was changed: the old database has no accounts' && [ "$(sums)" = "$before" ]; then
    ok "a copy that stops at its end leaves the new database as it was"
else fail "a copy that stops: status $status"; cat "$work/said"; fi
my maia -e 'SET foreign_key_checks = 0; ALTER TABLE maia_domains ENGINE=MyISAM; ALTER TABLE maia_viruses ENGINE=MyISAM'
before=$(sums)
status=0; source_of mysql | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'could not be brought back if the copy stopped half-way (MyISAM): maia_domains, maia_viruses\. .* ALTER TABLE maia_domains ENGINE=InnoDB; ALTER TABLE maia_viruses ENGINE=InnoDB;$' && [ "$(sums)" = "$before" ]; then
    ok "a new database with tables that have no transactions is refused, with what changes them"
else fail "MyISAM: status $status"; cat "$work/said"; fi
source_of mysql | import --report >"$work/said" 2>&1
if said '^report status=target-unfit$' && said '^report error=.*MyISAM'; then ok "and --report says so"; else fail "--report with MyISAM:"; cat "$work/said"; fi
my maia -e "$(sed -n 's/.*this changes them: //p' "$work/said")"
status=0; source_of mysql | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'the old database has no accounts'; then ok "which does it"; else fail "after ALTER TABLE: status $status"; cat "$work/said"; fi
my old -e 'DROP TABLE maia_mail_recipients'
source_of mysql | import --report >"$work/said" 2>&1
if said '^report status=source-unfit$' && said 'maia_mail_recipients'; then ok "a database without Maia's tables is told apart"; else fail "tables missing:"; cat "$work/said"; fi
new pgsql
source_of pgsql | import --copy >/dev/null 2>&1
before=$(sums)
status=0; printf 'type\tpgsql\nhost\t127.0.0.1\nport\t%s\nname\tmaia\nuser\tmaia\npassword\tpw\n' "$pgport" | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'there is nothing to copy' && [ "$(sums)" = "$before" ]; then ok "nor one of PostgreSQL"; else fail "PostgreSQL's new database as the old one: status $status"; cat "$work/said"; fi
pg maia -c 'DROP TABLE maia_tokens' >/dev/null
source_of pgsql | import --report >"$work/said" 2>&1
if said '^report status=target-empty$' && said 'maia_tokens'; then ok "a new database without all of Maia's tables is refused"; else fail "the new database without a table:"; cat "$work/said"; fi
old mysql 1.0; new mysql
my old -e "ALTER TABLE users DROP INDEX email; INSERT INTO users (id, email, maia_user_id, maia_domain_id) VALUES (50, 'bob@example.org', 4, 2)"
status=0; source_of mysql | import --copy --replace >"$work/said" 2>&1 || status=$?
if [ "$status" = 2 ] && said 'users, 1 rows: .*[Dd]uplicate' && said 'users .* 5 rows, and 1 left out'; then
    ok "a row that the new database refuses is left out and named, and the rest is copied"
else fail "an address that is there twice: status $status"; cat "$work/said"; fi
status=0; perl "$tool" --config "$work/no-such.conf" --report </dev/null >"$work/said" 2>&1 || status=$?
if [ "$status" = 1 ] && said 'could not be opened'; then ok "without maia.conf it says so"; else fail "no maia.conf: status $status"; cat "$work/said"; fi

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; else echo "$failures checks failed"; exit 1; fi
