#!/bin/sh
# tests/import/new-host.sh: a new host takes an old one's place, installed for
# real, with ./install --import.
#
#   sh tests/import/new-host.sh copy    a Debian 13 that fetches the old host's
#       settings over ssh (--import admin@old-host), and copies its database, on
#       a MySQL 5.6 that lets that host alone in, into its own through ssh too;
#       and once more with --import-db
#   sh tests/import/new-host.sh keep    a Debian 13 that goes on with the old
#       database, on PostgreSQL 13: its layout is an old one
#   sh tests/import/new-host.sh export  what maia-export wrote on an old host,
#       with a dump of its database, in the folder "exports" of the source tree:
#       for the BSDs' virtual machines, which run
#   sh tests/import/new-host.sh --inside dump
#
# From the top of the source tree, on a host with Docker that is thrown away
# afterwards. The old hosts are folders (old-host.sh), or a container for the
# one that is reached over ssh, and their database servers containers.
set -u
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
done_with() { echo; if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi; echo "$failures checks failed"; exit 1; }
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
tab=$(printf '\t')
[ -f maia-export ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# --------------------------------------------------------------------------
# On the host with Docker
# --------------------------------------------------------------------------
old_mysql() { docker exec -i -e MYSQL_PWD=root maia-old mysql -uroot "$@"; }
old_pgsql() { docker exec -i maia-old psql -X -q -v ON_ERROR_STOP=1 -U postgres "$@"; }
# export_of KIND HOST NAME: the old host, and what maia-export wrote there
export_of() {
    rm -rf exports old-host-files
    mkdir exports
    sh tests/import/old-host.sh "$PWD/old-host-files" "$1" || { fail "the old host's files"; done_with; }
    mkdir old-host-stubs
    printf '#!/bin/sh\nmain=$(ls "$MAIA_EXPORT_ROOT"/usr/local/etc/postfix/main.cf "$MAIA_EXPORT_ROOT"/etc/postfix/main.cf 2>/dev/null | head -n 1)\ncase "$1 ${2:-}" in\n"-h config_directory") printf "%%s\\n" "${main#"$MAIA_EXPORT_ROOT"}" | sed "s,/main.cf$,," ;;\n"-h "*) sed -n "s/^$2 = //p" "$main" ;;\n"-n ") cat "$main" ;;\nesac\n' >old-host-stubs/postconf
    chmod 755 old-host-stubs/postconf
    PATH=$PWD/old-host-stubs:$PATH MAIA_EXPORT_HOST=$2 MAIA_EXPORT_ROOT=$PWD/old-host-files MAIA_EXPORT_PS=$PWD/old-host-files/ps \
        sh maia-export --yes --out "$PWD/exports" >export.said 2>&1 || { fail "maia-export:"; cat export.said; done_with; }
    rm -rf old-host-stubs old-host-files
    ok "maia-export packed $(cd exports && ls)"
}
# host_old: the old host "copy" takes the place of, with an ssh server, beside its
# database's server: they have one address, and one 127.0.0.1. It sent digests.
host_old() {
    docker run -d --name maia-old-host --network container:maia-old -v "$PWD:/repo:ro" debian:13 sleep 7200 >/dev/null || { fail "the old host"; done_with; }
    docker exec -i maia-old-host sh -s >old-host.said 2>&1 <<'X' || { fail "the old host:"; tail -n 20 old-host.said; done_with; }
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends openssh-server sudo tcsh procps
mkdir -p /etc/postfix
printf 'myhostname = mail.example.org\nmydestination = localhost\nrelay_domains = example.org\ntransport_maps = hash:/etc/postfix/transport\n' >/etc/postfix/main.cf
sh /repo/tests/import/old-host.sh / debian-all
printf '7 6 * * * maia /usr/local/maia/scripts/send-quarantine-digests.pl\n' >>/etc/crontab
printf '#!/bin/sh\ncase "$1 ${2:-}" in\n"-h config_directory") echo /etc/postfix ;;\n"-h "*) sed -n "s/^$2 = //p" /etc/postfix/main.cf ;;\n"-n ") cat /etc/postfix/main.cf ;;\nesac\n' >/usr/local/sbin/postconf
chmod 755 /usr/local/sbin/postconf
useradd -m -s /bin/tcsh admin
echo 'admin ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/admin
ssh-keygen -q -t ed25519 -N '' -f /root/key
mkdir -p /home/admin/.ssh /run/sshd
cp /root/key.pub /home/admin/.ssh/authorized_keys
chown -R admin /home/admin/.ssh
/usr/sbin/sshd
bash -c 'exec -a "amavisd (master)" sleep 7200' >/dev/null 2>&1 &
bash -c 'exec -a "/usr/sbin/apache2 -k start" sleep 7200' >/dev/null 2>&1 &
sleep 1
find / -xdev -type f -not -path '/proc/*' -not -path '/sys/*' -not -path '/var/log/*' -not -path '/tmp/*' -not -path '/run/*' -not -name .sudo_as_admin_successful | sort | xargs -d '\n' cksum >/tmp/before
X
    ok "the old host, Debian $(docker exec maia-old-host cat /etc/debian_version), has an ssh server"
}
# mysql_old: the old database of $1 on MySQL 5.6, for an account that only reads,
# from the addresses $2
mysql_old() {
    docker run -d --name maia-old --hostname mail.example.org --network maia-old --network-alias mail.example.org -e MYSQL_ROOT_PASSWORD=root mysql:5.6 --max-allowed-packet=64M >/dev/null || { fail "MySQL 5.6"; done_with; }
    # (the image starts it once without the network, to set it up)
    wait_until 120 docker exec -e MYSQL_PWD=root maia-old mysql -uroot -h 127.0.0.1 -e 'SELECT 1' || { fail "MySQL 5.6 did not start"; docker logs maia-old | tail; done_with; }
    old_mysql -e "SET GLOBAL sql_mode = ''; CREATE DATABASE maia CHARACTER SET latin1; GRANT SELECT ON maia.* TO 'amavis'@'${1:-%}' IDENTIFIED BY 'it''s \"old\"'"
    perl tests/import/old-database.pl mysql 1.0.2a | old_mysql --default-character-set=latin1 --max-allowed-packet=64M maia || { fail "the old database"; done_with; }
    ok "the old database is on MySQL $(old_mysql -N -e 'SELECT VERSION()')"
}
old_sum() { docker exec -e MYSQL_PWD=root maia-old mysqldump -uroot --skip-dump-date --hex-blob maia 2>/dev/null | cksum; }
inside() { docker exec -w /root/maia maia-test sh tests/import/new-host.sh --inside "$@" || failures=$((failures + 1)); }

mode=${1:-}
case "$mode" in
copy | keep | export)
    trap 'docker rm -f maia-old-host maia-old >/dev/null 2>&1; docker network rm maia-old >/dev/null 2>&1' 0
    docker network create maia-old >/dev/null || { fail "a network"; done_with; }
    note "the old host, and its database's server"
    ;;
esac
case "$mode" in
export)
    export_of debian-all mail.example.org
    mysql_old
    file=$(ls "$PWD"/exports/maia-export-*.tar.gz)
    mkdir with-dump && ( cd with-dump && gzip -dc "$file" | tar xf - \
        && docker exec -e MYSQL_PWD=root maia-old mysqldump -uroot --skip-lock-tables --skip-add-locks --single-transaction --quick --hex-blob --complete-insert --default-character-set=binary maia | gzip -c >"$(echo maia-export-*)/database.sql.gz" \
        && tar cf - maia-export-* | gzip >"$file" ) || fail "the dump could not be added"
    rm -rf with-dump
    ok "and a dump of it is in the file: $(gzip -dc "$file" | tar tf - | grep database.sql.gz)"
    done_with
    ;;
copy)
    mysql_old 127.0.0.1
    host_old
    before=$(old_sum)
    bash tests/linux/start-system.sh debian:13 || exit 1
    docker network connect maia-old maia-test
    docker exec maia-old-host cat /root/key | docker exec -i maia-test sh -c 'umask 077; mkdir -p /root/.ssh; cat >/root/.ssh/id_ed25519; echo "StrictHostKeyChecking accept-new" >/root/.ssh/config'
    inside copy
    note "the old host, after the copy"
    if [ "$(old_sum)" = "$before" ]; then ok "its database is as it was"; else fail "its database was changed"; fi
    docker exec maia-old-host sh -c "find / -xdev -type f -not -path '/proc/*' -not -path '/sys/*' -not -path '/var/log/*' -not -path '/tmp/*' -not -path '/run/*' -not -name .sudo_as_admin_successful | sort | xargs -d '\\n' cksum" >after.sum
    docker exec maia-old-host cat /tmp/before >before.sum
    if cmp -s before.sum after.sum; then ok "and so are its files"; else fail "its files were changed:"; diff before.sum after.sum | head -n 10; fi
    # what comes in there until the switch: one more message, for alice
    old_mysql maia -e "INSERT INTO maia_mail (id, received_date, size, sender_email, envelope_to, subject, contents, score) VALUES (13, NOW(), 5, 'late@example.com', 'alice@example.org', 'late', 'late\n', 1);
        INSERT INTO maia_mail_recipients (mail_id, recipient_id, type, token) VALUES (13, 3, 'S', 'late-token')" || fail "one more message in the old database"
    inside again
    done_with
    ;;
keep)
    export_of freebsd-mxscan mx2.example.net
    docker run -d --name maia-old --network maia-old --network-alias sql1.example.net -e POSTGRES_PASSWORD=root postgres:13 >/dev/null || { fail "PostgreSQL 13"; done_with; }
    wait_until 120 docker exec maia-old psql -U postgres -h 127.0.0.1 -c 'SELECT 1' || { fail "PostgreSQL 13 did not start"; docker logs maia-old | tail; done_with; }
    old_pgsql -c "CREATE ROLE maia LOGIN PASSWORD 'S3cret!pw'" -c "CREATE DATABASE maia OWNER maia ENCODING 'UTF8' TEMPLATE template0"
    { echo "SET SESSION AUTHORIZATION maia;"; perl tests/import/old-database.pl pgsql 1.0.2a; } | old_pgsql maia >/dev/null || { fail "the old database"; done_with; }
    ok "the old database is on PostgreSQL $(old_pgsql -At -c 'SHOW server_version')"
    bash tests/linux/start-system.sh debian:13 || exit 1
    docker network connect maia-old maia-test
    inside keep
    done_with
    ;;
--inside) ;;
*) sed -n '2,/^set -u/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 2 ;;
esac

# --------------------------------------------------------------------------
# On the new host
# --------------------------------------------------------------------------
what=${2:?copy, again, keep or dump}
# (each system's folders and account: cron_values, installer-lib.sh)
case "$(uname -s)" in
FreeBSD) conf=/usr/local/etc/maia-mailguard scripts=/usr/local/share/maia-mailguard/scripts account=vscan ;;
OpenBSD) conf=/etc/maia scripts=/var/lib/maia/scripts account=_maia ;;
NetBSD) conf=/etc/maia scripts=/var/lib/maia/scripts account=_maia PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH ;;
*) conf=/etc/maia scripts=/var/lib/maia/scripts account=maia ;;
esac
export PATH
home=/var/backups/maia-import
said() { tr '\n' ' ' <install.said | tr -s ' ' | grep -F -e "$1" >/dev/null; }
# sql: a query on this host's Maia's database; its rows, separated by spaces
sql() { perl -MDBI -e 'our ($dsn, $username, $password); do $ARGV[0]; my $d = DBI->connect($dsn, $username, $password, {RaiseError => 1}); my $s = $d->prepare($ARGV[1]); $s->execute; if ($s->{NUM_OF_FIELDS}) { while (my @r = $s->fetchrow_array) { print join("|", map { $_ // "" } @r), " " } }' "$conf/maia.conf" "$1"; }
# arrived: the old database's content, in this host's (old-database.pl). The
# domains' transports and the name of SpamAssassin's data are looked at apart.
arrived() {
    eval "$(perl -e 'our ($dsn, $username, $password); do $ARGV[0]; my %v = (MAIA_DB_TYPE => $dsn =~ /^DBI:Pg/i ? "pgsql" : "mysql", MAIA_DB_HOST => $dsn =~ /host=([^;]+)/ ? "$1" : "localhost",
        MAIA_DB_PORT => $dsn =~ /port=(\d+)/ ? "$1" : $dsn =~ /^DBI:Pg/i ? 5432 : 3306, MAIA_DB_NAME => $dsn =~ /(?:database|dbname)=([^;]+)/ ? "$1" : $dsn =~ /^DBI:mysql:([^:;]+)/ ? "$1" : "maia", MAIA_DB_USER => $username, MAIA_DB_PASSWORD => $password);
        for (keys %v) { (my $x = $v{$_}) =~ s/\x27/\x27\\\x27\x27/g; print "export $_=\x27$x\x27\n" }' "$conf/maia.conf")"
    MAIA_TEST_RULES=no perl tests/import/old-database.pl --check "$1" 1.0.2a >checked 2>&1
    _bad=$(grep '^FAIL' checked | grep -v -E "domains, with the routing|schema${2:+|$2}")
    if [ -z "$_bad" ] && [ "$(grep -c '^ok' checked)" -gt 10 ]; then ok "what the old database held is in it ($(grep -c '^ok' checked) checks)"; else fail "what the old database held:"; grep -v '^ok' checked; fi
}
# install [OPTION...]: the installer, unattended
run_install() {
    MAIA_INSTALL_UNATTENDED=1 sh ./install "$@" >install.said 2>&1 </dev/null
    status=$?
}
installed() {
    if [ "$status" = 0 ]; then ok "the install came to its end"; else fail "the install stopped, with status $status:"; tail -n 60 install.said; echo "--- what maiad says"; { journalctl -u maiad --no-pager -n 30 || grep maiad /var/log/maillog | tail -n 30; } 2>/dev/null | cut -c1-240; done_with; fi
    echo "--- its warnings and errors"
    grep -E '^(warning|error): ' install.said | cut -c1-200
    echo "--- what it says at the end"
    sed -n '/^==> The install is done/,$p' install.said | cut -c1-200
    echo "---"
    if said "The accounts are those of the old Maia Mailguard, and its administrators are administrators here: alice Log in at" && ! said "super=register"; then ok "its administrator is one here, and none is to register"; else fail "what is said of the first administrator"; fi
}
# caught SUBJECT USER-ID: that message is in that account's spam quarantine
caught() { [ "$(sql "SELECT COUNT(*) FROM maia_mail m JOIN maia_mail_recipients r ON r.mail_id = m.id WHERE m.subject = '$1' AND r.recipient_id = $2 AND r.type IN ('S', 'P')")" = "1 " ]; }
gtube() {
    # (the old policy of hers lets everything through unchecked)
    sql "UPDATE policy SET bypass_spam_checks = 'N', spam_lover = 'N', spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5 WHERE id = 3" >/dev/null
    _py=$(command -v python3 || ls /usr/local/bin/python3* /usr/pkg/bin/python3* 2>/dev/null | head -n 1)
    "$_py" tests/freebsd/send-mail.py --to alice@example.org --kind spam --subject "$1" >sent 2>&1 || { fail "$1 was not taken: $(tail -n 2 sent)"; return; }
    if wait_until 300 caught "$1" 3; then ok "spam for alice@example.org is in the quarantine of the account that she had"
    else fail "$1 is not in her quarantine: $(sql "SELECT m.id, m.subject, r.recipient_id, r.type FROM maia_mail m LEFT JOIN maia_mail_recipients r ON r.mail_id = m.id")"; tail -n 20 /var/log/mail.log /var/log/maillog 2>/dev/null; journalctl -n 40 --no-pager 2>/dev/null | cut -c1-200; fi
}
# the data, looked over as an administrator would
data_ok() {
    "$scripts/maiadbtool.pl" --check-layout >layout.said 2>&1 && ok "its layout is the current one" || { fail "the layout:"; cat layout.said; }
    "$scripts/maiadbtool.pl" --check-data >data.said 2>&1 && ok "its rows fit together" || { fail "maiadbtool.pl --check-data:"; cat data.said; }
}
report() { echo "--- $home/report.txt"; cat "$home/report.txt"; echo "---"; }

case "$what" in
copy | dump)
    note "a new host, with the old one's database copied into its own"
    host=$(hostname | sed 's/\..*//')
    cat >installer.tmpl <<X
HOST=$host
FQDN=$host.maia.test
DOMAIN=maia.test
DBSERVER=localhost
DBUSER=maia
DBNAME=maia
MAIAPASS=n3w-pass
WEBSRV=$host.maia.test
MAILDOMAIN=example.net
DELIVERY=server
NEXTHOP=127.0.0.1:2525
PARTS=database mx scan web cron
DB_INSTALL
IMPORT_DOMAINS=yes
IMPORT_DB=copy
X
    if [ "$what" = copy ]; then
        # (as somebody would who has not logged in from here before)
        command -v ssh >/dev/null 2>&1 || { apt-get update -q; apt-get install -y -q --no-install-recommends openssh-client; } >apt.said 2>&1 || { fail "openssh-client"; tail apt.said; }
        run_install --import admin@mail.example.org
    else
        echo "IMPORT_DB_FROM=dump" >>installer.tmpl
        run_install --import exports
    fi
    installed
    if [ "$what" = copy ]; then
        if said "fetched what mail.example.org is set up with. Nothing was changed there" && said "it cannot be read straight from mail.example.org" && said "it is read through ssh to admin@mail.example.org"; then ok "the old host was read over ssh, and its database through it"; else fail "over ssh:"; sed -n '1,60p' install.said; fi
        if ls -d /tmp/maia-ssh.* /tmp/maia-import.* >/dev/null 2>&1 || pgrep -x ssh >/dev/null; then fail "a connection is left:"; ls -d /tmp/maia-*; pgrep -a ssh; else ok "the connection is closed"; fi
    fi
    if said "it can be read: MySQL 5.6" || { [ "$what" = dump ] && said "it can be read: MySQL"; }; then ok "the old database was looked at first"; else fail "the look at the old database: $(grep 'it can' install.said)"; fi
    if said "copied: " && said "3 messages" && [ -s "$home/db-copied" ]; then ok "and copied"; else fail "the copy:"; cat "$home/database-copy.txt"; fi
    report
    arrived mysql "SpamAssassin's data|senders"
    data_ok
    got=$(sql "SELECT DISTINCT username FROM bayes_vars")
    if [ "$got" = "maia " ]; then ok "SpamAssassin's data go by the name that it looks for here"; else fail "SpamAssassin's data are filed under: $got"; fi
    got=$(sql "SELECT transport FROM maia_domains WHERE domain = '@example.org'")$(sql "SELECT transport FROM maia_domains WHERE domain = '@example.net'")
    if [ "$got" = "smtp:[10.0.0.9] smtp:[127.0.0.1]:2525 " ]; then ok "example.org's mail goes where the old mail server sent it, example.net's where this install says"; else fail "the transports: $got"; fi
    jobs=$(crontab -u "$account" -l 2>/dev/null)
    if echo "$jobs" | grep '^[0-9].*process-quarantine.pl' >/dev/null && ! echo "$jobs" | grep '^[0-9].*send-quarantine' >/dev/null; then ok "no digests and reminders go out from here"; else fail "the maintenance jobs:"; echo "$jobs"; fi
    if [ "$what" = copy ]; then
        if echo "$jobs" | grep '^#held: 5 11,17 .*send-quarantine-digests' >/dev/null && said "Digests and reminders of the quarantine are not sent from here until this host takes the old ones' place"; then ok "the digests that the old host sent wait for the switch, and it says so"; else fail "the digests:"; echo "$jobs"; fi
    elif echo "$jobs" | grep '^#held' >/dev/null; then fail "something waits that the old host did not send:"; echo "$jobs"; else ok "and none wait, as the old host sent none"; fi
    note "mail for an account of the old one"
    gtube "Maia import GTUBE"
    note "./install --check"
    sh ./install --check >check.said 2>&1 </dev/null; echo "status $?"; cut -c1-200 check.said | tail -n 70
    if [ "$what" = dump ]; then
        if tr '\n' ' ' <check.said | tr -s ' ' | grep "no digests of the quarantine are sent: their line is commented out" >/dev/null && ! grep "nothing runs" check.said >/dev/null && said "commented out, as the old hosts sent none" && ! said "send users the digest"; then ok "it says that digests are off, and does not miss them"; else fail "what is said of digests that are off:"; grep -i digest check.said install.said; fi
    fi
    if [ "$what" = copy ]; then
        if tr '\n' ' ' <check.said | tr -s ' ' | grep "digests and reminders of the quarantine wait until this host takes the old ones' place" >/dev/null && ! grep "nothing runs" check.said >/dev/null; then ok "it says that the digests wait, and does not miss them"; else fail "what --check says of the digests"; fi
        note "the new host, tested as any new one is"
        # (the IMAP server that the old web interface asked is not there: its
        # container is the database's)
        sed -i 's/^\( *\$auth_method *= *\).*/\1"internal";/' /var/www/html/maia/config.php
        MAIA_TEST_INSTALLED=1 bash tests/linux/install-and-test.sh debian-13 || fail "install-and-test.sh found problems, above"
    fi
    ;;
again)
    note "./install --import-db, when the new host takes over"
    "$scripts/maiadbtool.pl" --add-domain only-new.example >/dev/null 2>&1
    sql "UPDATE maia_domains SET transport = 'smtp:[10.0.0.55]' WHERE domain = '@only-new.example'" >/dev/null
    sql "UPDATE maia_domains SET transport = 'smtp:[10.0.0.56]' WHERE domain = '@example.org'" >/dev/null
    before=$(sql "SELECT COUNT(*) FROM maia_mail")
    run_install --import-db
    if [ "$status" = 1 ] && said "MAIA_IMPORT_REPLACE=1" && [ "$(sql "SELECT COUNT(*) FROM maia_mail")" = "$before" ]; then ok "unattended, it does not replace what is there unasked"; else fail "without MAIA_IMPORT_REPLACE (status $status):"; cat install.said; fi
    MAIA_IMPORT_REPLACE=1; export MAIA_IMPORT_REPLACE
    run_install --import-db
    if [ "$status" = 0 ] && said "go on waiting until the new hosts take over" && crontab -u "$account" -l | grep '^#held: ' >/dev/null; then ok "a rehearsal leaves the digests waiting"; else fail "a rehearsal (status $status):"; cat install.said; crontab -u "$account" -l; fi
    MAIA_IMPORT_SWITCH=1; export MAIA_IMPORT_SWITCH
    run_install --import-db
    cat install.said
    if said "sent from here from now on: digests (" && crontab -u "$account" -l | grep '^5 11,17 .*send-quarantine-digests' >/dev/null && ! crontab -u "$account" -l | grep -i held >/dev/null; then ok "the switch turns the digests on"; else fail "the digests after the switch:"; crontab -u "$account" -l; fi
    if [ "$status" = 0 ] && said "copied: " && said "4 messages" && [ "$(sql "SELECT COUNT(*) FROM maia_mail")" = "4 " ]; then ok "all of the old one is there again, with what came since"; else fail "--import-db (status $status)"; fi
    for s in maiad apache2 cron mariadb postfix; do if systemctl -q is-active "$s"; then ok "$s runs again"; else fail "$s does not run"; fi; done
    got=$(sql "SELECT domain, transport FROM maia_domains WHERE domain IN ('@only-new.example', '@example.org', '@example.net') ORDER BY domain")
    if [ "$got" = "@example.net|smtp:[127.0.0.1]:2525 @example.org|smtp:[10.0.0.56] @only-new.example|smtp:[10.0.0.55] " ]; then ok "where mail goes is as it was on the new host, and its own domain is there"; else fail "the domains: $got"; fi
    if said "it is read through ssh" || said "through ssh to admin@mail.example.org"; then ok "it came through ssh"; else fail "how it came"; fi
    data_ok
    gtube "Maia import GTUBE again"
    ;;
keep)
    note "a new host that goes on with the old database"
    cat >installer.tmpl <<X
HOST=mx
FQDN=mx.maia.test
DOMAIN=maia.test
DBSERVER=sql1.example.net
DBTYPE=pgsql
DBUSER=maia
DBNAME=maia
MAIAPASS=S3cret!pw
WEBSRV=mx.maia.test
MAILDOMAIN=example.net
DELIVERY=server
NEXTHOP=127.0.0.1:2525
PARTS=mx scan web cron
IMPORT_DOMAINS=yes
IMPORT_DB=keep
X
    old_sql() { PGPASSWORD='S3cret!pw' psql -X -At -h sql1.example.net -U maia maia -c "$1"; }
    run_install --import exports
    if [ "$status" != 0 ] && said "installer.tmpl has no line UPGRADE_DB" && [ ! -e "$conf/maia.conf" ] && ! ls /var/backups/maia-database-* >/dev/null 2>&1; then ok "without a line UPGRADE_DB it stops before anything of Maia's is there"; else fail "without UPGRADE_DB (status $status):"; tail -n 40 install.said; fi
    if [ "$(old_sql 'SELECT version FROM schema_info')" = 9 ]; then ok "the database is as it was"; else fail "the database's version is $(old_sql 'SELECT version FROM schema_info')"; fi
    echo UPGRADE_DB >>installer.tmpl
    run_install --import exports
    installed
    dump=$(ls /var/backups/maia-database-*.pgdump 2>/dev/null)
    back=$(sed -n 's/^  \(pg_restore .*\)$/\1/p' install.said | head -n 1)
    if [ -s "$dump" ] && [ "$(stat -c %a "$dump")" = 600 ] && [ "$(pg_restore -l "$dump" | grep -c 'TABLE DATA')" -gt 20 ]; then ok "a dump was made first: $dump"; else fail "the dump: $(ls -l /var/backups)"; fi
    if said "the database has the current layout" && [ -n "$back" ] && [ "$(old_sql 'SELECT version FROM schema_info')" = 15 ]; then ok "the layout is up to date, and it says the way back"; else fail "the layout:"; grep -n -A12 -i 'layout' install.said | head -60; fi
    report
    # (the check is made for a copy, which puts more right on its way: names of
    # themes, subjects of two encodings. Here it is the mail, the lists, the
    # statistics and SpamAssassin's data that count; the domain example.com was
    # added.)
    arrived pgsql "its sender, subject|addresses:|accounts, with a theme|policies:|the rules a message met|a date of zero"
    data_ok
    got=$(sql "SELECT domain, transport FROM maia_domains WHERE domain IN ('@example.net', '@example.com', '@example.org') ORDER BY domain")
    if [ "$got" = "@example.com|smtp:[10.0.0.20]:2525 @example.net|smtp:[127.0.0.1]:2525 @example.org|: " ]; then ok "the old mail server's domains, with where their mail goes"; else fail "the domains: $got"; fi
    for s in maiad apache2 cron postfix; do if systemctl -q is-active "$s"; then ok "$s runs"; else fail "$s does not run"; fi; done
    if said "The old hosts work on the same database as this one. Stop Maia on them" && crontab -u "$account" -l | grep '^5 11,17 .*send-quarantine-digests' >/dev/null; then ok "digests go out from here, and it says to stop the old hosts' jobs"; else fail "the digests:"; crontab -u "$account" -l; fi
    if [ "$(sql "SELECT COUNT(*) FROM bayes_vars")" = "1 " ]; then ok "SpamAssassin's data are the old ones"; else fail "SpamAssassin's data: $(sql "SELECT username, token_count FROM bayes_vars")"; fi
    note "mail for an account of the old one"
    # (example.org has no transport in this one's old Postfix)
    sql "UPDATE maia_domains SET transport = 'smtp:[127.0.0.1]:2525' WHERE domain = '@example.org'" >/dev/null
    gtube "Maia import GTUBE"
    if curl -s -S --max-time 30 http://127.0.0.1/maia/login.php | grep 'id="loginform"' >/dev/null; then ok "the web interface shows its login page"; else fail "no login page"; fi
    note "./install --check"
    sh ./install --check >check.said 2>&1 </dev/null; echo "status $?"; cut -c1-200 check.said | tail -n 70
    note "the way back"
    systemctl stop maiad cron apache2
    echo "$back"
    if PGPASSWORD='S3cret!pw' sh -c "$back" >back.said 2>&1 && ! grep -i error back.said && [ "$(old_sql 'SELECT version FROM schema_info')" = 9 ] && [ "$(old_sql 'SELECT COUNT(*) FROM maia_mail')" = 3 ]; then ok "the dump puts the old layout back"; else fail "putting the dump back:"; cat back.said; fi
    ;;
esac
done_with
