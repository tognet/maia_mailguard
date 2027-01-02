#!/bin/sh
# tests/import/database-steps.sh
#
# What an install does about a database (frontend/import-db.sh), without
# installing anything: a database of an old layout that a new host is to use,
# brought up to date after a question and a dump, which can be put back; and an
# old one that is looked at and copied. It starts a MariaDB and a PostgreSQL
# server of its own (tests/import/servers.sh). Run as root, on Linux.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
failures=0
note() { printf '\n=== %s\n' "$*"; }
ok()   { printf 'ok   - %s\n' "$*"; }
fail() { printf 'FAIL - %s\n' "$*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/maia-steps-test.XXXXXX) || exit 1
chmod 755 "$work"
. "$top/tests/import/servers.sh"
mkdir "$work/in"
for d in frontend linux upgrade files php maia_scripts maia_templates maia-export; do ln -s "$top/$d" "$work/in/$d"; done
cd "$work/in" || exit 1
MAIA_IMPORT_HOME=$work/import MAIA_DUMP_DIR=$work/dumps
export MAIA_IMPORT_HOME MAIA_DUMP_DIR
mkdir stub
tab=$(printf '\t')

# db KIND [LAYOUT]: the database "maia", with the old layout, or with none, made
# by its own account; and installer.tmpl and maia.conf for it
db() {
    if [ "$1" = mysql ]; then
        my -e "DROP DATABASE IF EXISTS maia; CREATE DATABASE maia CHARACTER SET latin1; CREATE OR REPLACE USER maia@127.0.0.1 IDENTIFIED BY 'pw'; GRANT ALL ON maia.* TO maia@127.0.0.1"
        [ -z "${2:-}" ] || perl "$top/tests/import/old-database.pl" mysql "$2" | mariadb --no-defaults -h 127.0.0.1 -P "$myport" -umaia -ppw --default-character-set=latin1 --init-command="SET SESSION sql_mode=''" maia
        port=$myport dsn="DBI:mysql:database=maia;host=127.0.0.1;port=$myport"
    else
        pg -c 'DROP DATABASE IF EXISTS maia' -c 'DROP ROLE IF EXISTS maia' -c "CREATE ROLE maia LOGIN PASSWORD 'pw'" >/dev/null 2>&1
        pg -c 'CREATE DATABASE maia OWNER maia'
        [ -z "${2:-}" ] || perl "$top/tests/import/old-database.pl" pgsql "$2" | PGPASSWORD=pw psql -X -q -h 127.0.0.1 -p "$pgport" -U maia maia >/dev/null 2>&1
        port=$pgport dsn="DBI:Pg:dbname=maia;host=127.0.0.1;port=$pgport"
    fi
    printf '$dsn = "%s";\n$username = "maia";\n$password = "pw";\n1;\n' "$dsn" >maia.conf
    printf 'DBSERVER=127.0.0.1\nDBTYPE=%s\nDBPORT=%s\nDBNAME=maia\nDBUSER=maia\nMAIAPASS=pw\nPARTS=mx scan cron\n' "$1" "$port" >installer.tmpl
}
# run ANSWERS FUNCTION [LINES]: a step of the install, with LINES in
# installer.tmpl; what it says in said, its status in status
run() {
    [ -z "${3:-}" ] || printf '%b' "$3" >>installer.tmpl
    printf '%b' "$1" | env PATH="$work/in/stub:$PATH" MAIA_INSTALL_UNATTENDED="${unattended:-0}" bash -c '
        . ./linux/scripts/installer-lib.sh; . ./frontend/import.sh; . ./frontend/import-db.sh; cron_values; cron_sa='"$work/in"'; import_in=$import_home
        "$1"' run "$2" >said 2>&1
    status=$?
}
said() { tr '\n' ' ' <said | tr -s ' ' | grep -F -e "$1" >/dev/null; }
# layout: what maiadbtool.pl says of it: 0 current, 2 old
layout() {
    sed "s|\"/etc/maia/maia.conf\"|\"$work/in/maia.conf\"|" maia_scripts/maiadbtool.pl >tool.pl
    perl tool.pl --check-layout >/dev/null 2>&1
    echo $?
}
mails() { case "$1" in mysql) my -N maia -e 'SELECT COUNT(*) FROM maia_mail' ;; *) pg maia -At -c 'SELECT COUNT(*) FROM maia_mail' ;; esac; }

for kind in mysql pgsql; do
    note "a $kind database of the old layout, for a new host"
    db $kind 1.0.2a
    run 's\n' db_layout_ready
    if [ "$status" = 1 ] && [ "$(layout)" = 2 ] && said "Old hosts cannot work with it any more after that" && said "The database has" && said "nothing was changed in the database" && [ ! -e "$MAIA_DUMP_DIR"/maia-database-* ]; then
        ok "stopping leaves it as it is"
    else fail "stopping (status $status):"; cat said; fi
    run 'd\n' db_layout_ready
    dump=$(ls "$MAIA_DUMP_DIR"/maia-database-* 2>/dev/null | head -n 1)
    if [ "$status" = 0 ] && [ "$(layout)" = 0 ] && [ "$(mails $kind)" = 3 ] && [ -s "$dump" ] && [ "$(stat -c %a "$dump")" = 600 ] && ! grep -w pw said >/dev/null; then
        ok "with a yes: a dump, and it is brought up to date"
    else fail "bringing it up to date (status $status):"; cat said; ls -l "$MAIA_DUMP_DIR"; fi
    back=$(grep -e '^  pg_restore ' -e '^  gunzip ' said | sed 's/ -p maia$/ -ppw maia/')
    if [ -n "$back" ] && PGPASSWORD=pw sh -c "$back" >back.said 2>&1 && [ "$(layout)" = 2 ] && [ "$(mails $kind)" = 3 ]; then
        ok "the command that it names puts the dump back"
    else fail "putting it back with: $back"; cat back.said; layout; fi
    rm -rf "${MAIA_DUMP_DIR:?}"

    unattended=1
    run '' db_layout_ready
    if [ "$status" = 1 ] && [ "$(layout)" = 2 ] && said "no line UPGRADE_DB"; then ok "unattended, it wants a line UPGRADE_DB"; else fail "unattended (status $status):"; cat said; fi
    run '' db_layout_ready 'UPGRADE_DB\n'
    if [ "$status" = 0 ] && [ "$(layout)" = 0 ] && ls "$MAIA_DUMP_DIR"/maia-database-* >/dev/null 2>&1; then ok "and with it makes the dump too"; else fail "unattended with UPGRADE_DB (status $status):"; cat said; fi
    run '' db_layout_ready
    if [ "$status" = 0 ] && said "its layout is the current one"; then ok "one that is up to date is left alone"; else fail "a current layout (status $status):"; cat said; fi
    unattended=0
    rm -rf "${MAIA_DUMP_DIR:?}"
done

note "where no dump can be made"
db pgsql 1.0.2a
printf '#!/bin/sh\necho "pg_dump: error: aborting because of server version mismatch" >&2\nexit 1\n' >stub/pg_dump; chmod 755 stub/pg_dump
run 'd\ns\n' db_layout_ready
if [ "$status" = 1 ] && [ "$(layout)" = 2 ] && said "server version mismatch" && said "You can make one on the database server itself, now, while this waits: pg_dump -Fc maia >maia.pgdump"; then
    ok "it says why, and how to make one on the server, and waits"
else fail "a dump that fails (status $status):"; cat said; fi
run 'd\nu\nno\nu\nupgrade\n' db_layout_ready
if [ "$status" = 0 ] && [ "$(layout)" = 0 ] && ! said "The way back, should you need it"; then ok "it can be upgraded all the same, once that is typed out"; else fail "without a dump (status $status):"; cat said; fi
rm stub/pg_dump
db mysql 1.0.2a
printf '#!/bin/sh\necho "Filesystem 1024-blocks Used Available Capacity Mounted"\necho "/dev/x 10 10 0 100%% /"\n' >stub/df; chmod 755 stub/df
unattended=1
run '' db_layout_ready 'UPGRADE_DB\n'
if [ "$status" = 1 ] && [ "$(layout)" = 2 ] && said "there may not be room for the dump"; then ok "with too little room it stops, unattended"; else fail "too little room (status $status):"; cat said; fi
sed -i 's/^UPGRADE_DB$/UPGRADE_DB=nodump/' installer.tmpl
run '' db_layout_ready
if [ "$status" = 0 ] && [ "$(layout)" = 0 ]; then ok "UPGRADE_DB=nodump goes on without one"; else fail "UPGRADE_DB=nodump (status $status):"; cat said; fi
unattended=0
rm stub/df

note "one that is gone on with names the old host's mail server and templates"
for kind in mysql pgsql; do
    db $kind 1.0.2a
    rm -rf "${MAIA_IMPORT_HOME:?}"; mkdir -p "$MAIA_IMPORT_HOME"
    printf 'UPGRADE_DB=nodump\nIMPORT_DB=keep\n' >>installer.tmpl
    unattended=1; run '' db_layout_ready; unattended=0
    run '' import_db_settings
    q="SELECT smtp_server, smtp_port, reminder_template_file, newuser_template_file, admin_email, size_limit FROM maia_config"
    case "$kind" in mysql) got=$(my -N maia -e "$q" | tr '\t' ' ') ;; *) got=$(pg maia -At -F ' ' -c "$q") ;; esac
    if [ "$status" = 0 ] && [ "$got" = "localhost 10025 /var/lib/maia/templates/reminder.tpl /var/lib/maia/templates/newuser.tpl postmaster@example.org 26214400" ] && grep 'old.example.org:10025, which does not answer' "$MAIA_IMPORT_HOME/report.txt" >/dev/null; then
        ok "$kind: they are this host's then, and the report says what they were"
    else fail "$kind: the system settings (status $status): $got"; cat said "$MAIA_IMPORT_HOME/report.txt"; fi
done

note "an old database, copied by the install"
# the old one is PostgreSQL's "old"; the new one MariaDB's "maia"
pg -c 'DROP DATABASE IF EXISTS old' -c 'DROP ROLE IF EXISTS old' -c "CREATE ROLE old LOGIN PASSWORD 'oldpw'" >/dev/null 2>&1
pg -c 'CREATE DATABASE old'
perl "$top/tests/import/old-database.pl" pgsql 1.0.2a | pg old >/dev/null
pg old -c 'GRANT SELECT ON ALL TABLES IN SCHEMA public TO old'
db mysql
mariadb --no-defaults -h 127.0.0.1 -P "$myport" -umaia -ppw --default-character-set=utf8mb4 maia <files/maia-mysql-linux.sql
imported() {
    rm -rf "${MAIA_IMPORT_HOME:?}"; mkdir -p "$MAIA_IMPORT_HOME/web1"
    printf 'format\t1\nhost\tweb1\n' >"$MAIA_IMPORT_HOME/web1/manifest"; printf 'database\tweb1\n' >"$MAIA_IMPORT_HOME/used"
    printf 'type\tpgsql\nhost\t127.0.0.1\nport\t%s\nname\told\nuser\told\npassword\t%s\n' "$pgport" "$1" >"$MAIA_IMPORT_HOME/old-database"
    printf 'To let the new host read it: listen_addresses\n' >"$MAIA_IMPORT_HOME/web1/database-access.txt"
    mkdir -p d/maia-export-web1; "$pgbin/pg_dump" -h "$work/run" -p "$pgport" -U postgres -O -x old | gzip >d/maia-export-web1/database.sql.gz
    echo x >d/maia-export-web1/manifest; ( cd d && tar cf - maia-export-web1 ) | gzip >"$work/export.tar.gz"
    echo "$work/export.tar.gz" >"$MAIA_IMPORT_HOME/web1/archive"
}
imported wrong
cp installer.tmpl tmpl.plain
unattended=1
run '' import_db_look "IMPORT=$MAIA_IMPORT_HOME\nIMPORT_DB=copy\n"
if [ "$status" = 1 ] && said "it cannot be copied: the old database old@127.0.0.1:$pgport/old does not answer" && said "listen_addresses" && ! said wrong; then ok "unattended, one that lets nobody in stops the install, before anything is set up"; else fail "an old database that does not answer (status $status):"; cat said; fi
unattended=0
run 't\nl\n' import_db_look
if [ "$status" = 0 ] && grep -x 'IMPORT_DB=later' installer.tmpl >/dev/null; then ok "it can be left for later"; else fail "leaving it for later (status $status):"; cat said installer.tmpl; fi
cp tmpl.plain installer.tmpl
run 'd\n' import_db_look "IMPORT=$MAIA_IMPORT_HOME\nIMPORT_DB=copy\n"
if [ "$status" = 0 ] && grep -x 'IMPORT_DB_FROM=dump' installer.tmpl >/dev/null && said "it can be read: PostgreSQL" && said "(a dump)" && said "2 accounts, 3 messages"; then ok "or the dump that was exported is taken"; else fail "the dump instead (status $status):"; cat said installer.tmpl; fi
imported oldpw
cp tmpl.plain installer.tmpl
run '' import_db_look "IMPORT=$MAIA_IMPORT_HOME\nIMPORT_DB=copy\n"
if [ "$status" = 0 ] && said "it can be read: PostgreSQL" && said "2 accounts, 3 messages"; then ok "one that answers is looked at"; else fail "looking at the old one (status $status):"; cat said; fi
printf 'bayes_sql_override_username maia\n' >10_maia_bayes.cf
run '' import_db_install
if [ "$status" = 0 ] && said "copied: " && said "3 messages" && [ "$(mails mysql)" = 3 ] && [ "$(layout)" = 0 ] && [ "$(my -N maia -e 'SELECT username FROM bayes_vars')" = maia ] && [ -s "$MAIA_IMPORT_HOME/db-copied" ]; then
    ok "it is copied, and SpamAssassin's data go by this host's name"
else fail "the copy (status $status):"; cat said; fi
run '' import_db_install
if [ "$status" = 0 ] && said "has accounts already" && [ "$(mails mysql)" = 3 ]; then ok "a second new host leaves it as it is"; else fail "a second time (status $status):"; cat said; fi
db mysql
mariadb --no-defaults -h 127.0.0.1 -P "$myport" -umaia -ppw --default-character-set=utf8mb4 maia <files/maia-mysql-linux.sql
imported wrong
run '' import_db_install "IMPORT=$MAIA_IMPORT_HOME\nIMPORT_DB=copy\n"
if [ "$status" = 0 ] && said "it was not copied, and the new database is empty" && said "./install --import-db" && [ "$(mails mysql)" = 0 ] && [ -s "$MAIA_IMPORT_HOME/db-failed" ]; then ok "a copy that fails is said, and the install goes on"; else fail "a copy that fails (status $status):"; cat said; fi

if [ "${MAIA_TEST_THROWAWAY:-0}" = 1 ]; then
    note "an old database whose server does not let this host in: through ssh"
    # (its host is another address of this one, where nothing listens; it reaches
    # the server itself at 127.0.0.1)
    ip addr add 192.0.2.77/32 dev lo 2>/dev/null
    os=linux
    . "$top/tests/import/ssh-server.sh"
    trap 'stop_sshd; stop_all' 0
    grep mail.example.org /etc/hosts >/dev/null || echo '192.0.2.77 mail.example.org' >>/etc/hosts
    sed -i -e "s/DBI:mysql:maia:localhost/DBI:Pg:dbname=old;host=localhost;port=$pgport/" -e "s/'amavis', *'it.*\"old\"'/'old', 'oldpw'/" -e "s/^\$username *=.*/\$username = 'old';/" -e "s/^\$password *=.*/\$password = 'oldpw';/" "$work/all/etc/maia.conf" "$work/all/etc/amavisd.conf"
    export SUDO_USER=new-admin
    # new_db: the new one, empty, and what installer.tmpl says
    new_db() {
        db mysql
        mariadb --no-defaults -h 127.0.0.1 -P "$myport" -umaia -ppw --default-character-set=utf8mb4 maia <files/maia-mysql-linux.sql
        rm -rf "${MAIA_IMPORT_HOME:?}"
    }
    old() { sed -n "s/^$1$tab//p" "$MAIA_IMPORT_HOME/old-database"; }
    for how in shut refused; do
        new_db
        if [ "$how" = refused ]; then
            # (it listens there too, and lets 127.0.0.1 in alone)
            as_nobody "$pgbin/pg_ctl" -D "$work/pg" -l "$work/run/pg.log" -m fast -w -o "-p $pgport -k $work/run -c listen_addresses=127.0.0.1,192.0.2.77" restart >/dev/null 2>&1
        fi
        unattended=1
        run '' import_unattended "IMPORT=old-key@127.0.0.1:$sshport\nIMPORT_DB=copy\n"
        if [ "$status" = 0 ] && [ "$(old host) $(old there) $(old port) $(old name)" = "mail.example.org 127.0.0.1 $pgport old" ] && [ "$(sed -n 's/^IMPORT=//p' installer.tmpl)" = "$MAIA_IMPORT_HOME" ]; then
            ok "$how: IMPORT= takes a login on the old host"
        else fail "$how: IMPORT= with a login (status $status):"; cat said installer.tmpl "$MAIA_IMPORT_HOME/old-database"; fi
        run '' import_db_look
        if [ "$status" = 0 ] && said "it cannot be read straight from mail.example.org" && said "it is read through ssh to old-key@127.0.0.1:$sshport" && said "2 accounts, 3 messages" && [ "$(old through)" = mail.example.org ] && ! said oldpw; then
            ok "$how: it is read through the old host's ssh"
        else fail "$how: through ssh (status $status):"; cat said; fi
        # (one connection for all of it)
        logins=$(grep -c 'Accepted publickey for old-key' "$work/sshd.log")
        run '' import_db_install
        if [ "$status" = 0 ] && said "copied: " && [ "$(mails mysql)" = 3 ] && [ "$(grep -c 'Accepted publickey for old-key' "$work/sshd.log")" = "$logins" ] && ! ls -d /tmp/maia-ssh.?????? >/dev/null 2>&1; then
            ok "$how: and copied, over the same connection, which is closed then"
        else fail "$how: the copy through ssh (status $status):"; cat said; ls -d /tmp/maia-ssh.*; fi
    done
    new_db
    run '' import_unattended "IMPORT=old-key@127.0.0.1:$sshport\nIMPORT_DB=copy\n"
    sed -i "s/old-key@/old-su@/; s,$tab/tmp/maia-ssh.*,$tab," "$MAIA_IMPORT_HOME/ssh-logins"
    rm -rf /tmp/maia-ssh.??????
    run '' import_db_look
    if [ "$status" = 1 ] && said "does not forward ports (AllowTcpForwarding" && said "no pg_hba.conf entry" && [ -z "$(old through)" ]; then ok "a server that forwards no ports: it says so, and why the straight way did not work"; else fail "no ports forwarded (status $status):"; cat said; fi
    [ -z "${MAIA_TEST_SHOW:-}" ] || cat said
    sed -i "s/old-su@/old-key@/; s,$tab/tmp/maia-ssh.*,$tab," "$MAIA_IMPORT_HOME/ssh-logins"
    sed -i "s/^port$tab.*/port${tab}1/" "$MAIA_IMPORT_HOME/old-database"
    run '' import_db_look
    if [ "$status" = 1 ] && said "nothing answers on 127.0.0.1:1 either (Connection refused)"; then ok "nor one where nothing answers there either"; else fail "nothing there (status $status):"; cat said; fi
    sed -i -e "s/^port$tab.*/port$tab$pgport/" -e "s/^password$tab.*/password${tab}wrong/" "$MAIA_IMPORT_HOME/old-database"
    run '' import_db_look
    if [ "$status" = 1 ] && said "old@127.0.0.1:$pgport/old does not answer" && said "password authentication failed" && [ -z "$(old through)" ]; then ok "a wrong password is said as what it is"; else fail "a wrong password through ssh (status $status):"; cat said; fi
    unattended=0
    if [ -n "${MAIA_TEST_SHOW:-}" ]; then cat said; fi
else
    note "an old database through ssh: only on a host that is thrown away (MAIA_TEST_THROWAWAY=1)"
fi

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; else echo "$failures checks failed"; [ ! -f "$work/sshd.log" ] || tail -n 40 "$work/sshd.log"; exit 1; fi
