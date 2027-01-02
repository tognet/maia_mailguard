#!/bin/sh
# tests/import/old-hosts.sh RELEASE [FOLDER]
#
# maia-export on real hosts of about 2010: Debian lenny (2009), squeeze (2011)
# or wheezy (2013), from Debian's own images of its retired releases, with the
# shell, tools, Perl, Postfix, MySQL and PostgreSQL of that time. Then
# maia-db-import.pl, in a Debian of today, from its two database servers, with
# the grants that maia-export says, and from the dumps. And what ./install
# --import USER@HOST does with the ssh server of that time (frontend/
# import-ssh.sh). FOLDER keeps the release's packages between runs. Needs Docker and the network; the packages
# come from archive.debian.org.
#
# lenny has no Docker image that a kernel of today cannot run: these need the
# "vsyscall" page, which the runners of GitHub's have.
set -u
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
ok() { echo "ok   - $*"; }
failures=0

case "${1:-}" in
--inside) ;;
--today)
    # In a Debian of today: a MariaDB with Maia's tables, and the old host by
    # the name old-host.
    release=$2
    export DEBIAN_FRONTEND=noninteractive LC_ALL=C
    { apt-get update && apt-get install -y --no-install-recommends perl libdbi-perl libdbd-mysql-perl libdbd-pg-perl libtext-csv-perl libnet-ldap-perl mariadb-server gzip openssh-client; } >/tmp/apt.log 2>&1 \
        || { tail -n 20 /tmp/apt.log; fail "today's packages"; exit 1; }
    service mariadb start >/dev/null 2>&1
    n=0; until mariadb-admin ping >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
    export MAIA_DB_TYPE=mysql MAIA_DB_HOST=127.0.0.1 MAIA_DB_PORT=3306 MAIA_DB_NAME=maia MAIA_DB_USER=maia MAIA_DB_PASSWORD=pw
    printf '$dsn = "DBI:mysql:maia:127.0.0.1";\n$username = "maia";\n$password = "pw";\n1;\n' >/tmp/maia.conf
    mariadb -e "SET GLOBAL max_allowed_packet = 67108864; CREATE USER 'maia'@'127.0.0.1' IDENTIFIED BY 'pw'; GRANT ALL ON maia.* TO 'maia'@'127.0.0.1'"
    import() { perl /repo/maia_scripts/maia-db-import.pl --config /tmp/maia.conf "$@"; }
    for db in mysql pgsql; do
        for how in server dump; do
            mariadb -e "DROP DATABASE IF EXISTS maia; CREATE DATABASE maia CHARACTER SET utf8mb4"
            mariadb maia </repo/files/maia-mysql-linux.sql || { fail "today's layout"; exit 1; }
            set --
            [ $how = server ] || { set -- --dump /tmp/dump.gz; tar -xzOf /files/$db/maia-export-*.tar.gz maia-export-mail.example.org/database.sql.gz >/tmp/dump.gz; }
            # What maia-export wrote of it, with the old host's name
            tar -xzOf /files/$db/maia-export-*.tar.gz maia-export-mail.example.org/database | sed 's/^host	localhost$/host	old-host/' >/tmp/source
            if import --report "$@" </tmp/source >/tmp/report 2>&1 && grep '^report status=ok' /tmp/report >/dev/null \
                    && grep '^report source_mails=3' /tmp/report >/dev/null && grep '^report source_accounts=2' /tmp/report >/dev/null; then
                ok "[$release, $db, $how] $(sed -n 's/^report source_version=//p' /tmp/report) can be read"
            else
                fail "[$release, $db, $how] the old database:"; cat /tmp/report; continue
            fi
            if import --copy "$@" </tmp/source >/tmp/copied 2>&1; then
                ok "[$release, $db, $how] maia-db-import.pl copies it"
            else
                fail "[$release, $db, $how] maia-db-import.pl:"; cat /tmp/copied; continue
            fi
            MAIA_TEST_RULES=no perl /repo/tests/import/old-database.pl --check $db 1.0.2a >/tmp/checked 2>&1 || failures=$((failures + 1))
            if grep '^FAIL' /tmp/checked >/dev/null; then grep -v '^ok' /tmp/checked; else ok "[$release, $db, $how] all of it arrived: $(grep -c '^ok' /tmp/checked) checks"; fi
        done
    done
    # Going on with the old database, on its old server: what this version's
    # maiadbtool.pl says of it. It needs MySQL 5.5.3, which wheezy has, or
    # PostgreSQL 9.4, which none of them has.
    for db in mysql pgsql; do
        case $db in
        mysql) printf '$dsn = "DBI:mysql:maia:old-host";\n$username = "keep";\n$password = "keep-pw";\n1;\n' >/tmp/keep.conf ;;
        pgsql) printf '$dsn = "DBI:Pg:dbname=maia;host=old-host";\n$username = "amavis";\n$password = "it\x27s \\"old\\"";\n1;\n' >/tmp/keep.conf ;;
        esac
        sed 's|"/etc/maia/maia.conf"|"/tmp/keep.conf"|' /repo/maia_scripts/maiadbtool.pl >/tmp/tool.pl
        st=0; perl /tmp/tool.pl --check-layout >/tmp/layout 2>&1 || st=$?
        case "$release:$db:$st" in
        lenny:mysql:1 | squeeze:mysql:1)
            if grep 'too old for this Maia' /tmp/layout >/dev/null; then ok "[$release, $db] going on with it is refused: $(sed -n 's/.*server version \([^,]*\),.*/MySQL \1/p' /tmp/layout) is too old"; else fail "[$release, $db] --check-layout:"; cat /tmp/layout; fi ;;
        *:pgsql:1)
            if grep 'PostgreSQL 9.4 or later is needed' /tmp/layout >/dev/null; then ok "[$release, $db] going on with it is refused: $(sed -n 's/.*needed; this is /PostgreSQL /p' /tmp/layout) is too old"; else fail "[$release, $db] --check-layout:"; cat /tmp/layout; fi ;;
        *:2)
            if perl /tmp/tool.pl --upgrade-layout >/tmp/layout 2>&1 && perl /tmp/tool.pl --check-layout >/tmp/layout2 2>&1; then ok "[$release, $db] its layout can be brought up to date where it is"; else fail "[$release, $db] --upgrade-layout:"; cat /tmp/layout /tmp/layout2; fi ;;
        *) fail "[$release, $db] --check-layout, status $st:"; cat /tmp/layout ;;
        esac
    done
    # Over ssh: the login's shell is csh, sudo wants no password, and the key is
    # an RSA one. The last of the old host's configurations has PostgreSQL's
    # database, on "localhost", which is another host here: so through ssh.
    mkdir -p /root/.ssh
    cp /files/ssh-key /root/.ssh/id_rsa
    chmod -R go-rwx /root/.ssh
    printf 'StrictHostKeyChecking accept-new\n' >/root/.ssh/config
    cat >/tmp/over-ssh.sh <<'X'
cd /repo || exit 1
. ./linux/scripts/installer-lib.sh
. ./frontend/import.sh
. ./frontend/import-db.sh
trap import_done EXIT
if ! import_open ssh://admin@old-host; then echo "PROBLEM: $problem"; exit 1; fi
import_use "$import_hosts"
import_old_facts nowhere.invalid
import_keep "$(import_ssh_for_db)"
import_db_report "looking" none --report --source-only
sed 's/^report /server: /' "$import_home/.look"
import_old_value through
if import_ssh_dump "$import_hosts"; then
    import_from=dump
    import_db_report "looking" none --report --source-only
    sed 's/^report /dump: /' "$import_home/.look"
else echo "PROBLEM: $problem"; fi
import_ssh_close
X
    export MAIA_INSTALL_UNATTENDED=1 MAIA_IMPORT_HOME=/tmp/imported/maia-import
    if [ "$release" != wheezy ]; then
        sh /tmp/over-ssh.sh >/tmp/said 2>&1 </dev/null
        if grep 'MAIA_IMPORT_OLD_SSH=1 allows such old methods' /tmp/said >/dev/null; then ok "[$release] its ssh server is too old to be talked to without a word"; else fail "[$release] an old ssh server:"; cat /tmp/said; fi
        export MAIA_IMPORT_OLD_SSH=1
    fi
    sh /tmp/over-ssh.sh >/tmp/said 2>&1 </dev/null
    echo "--- over ssh"; cat /tmp/said; echo "---"
    if grep 'fetched what mail.example.org is set up with' /tmp/said >/dev/null && grep "Debian" /tmp/imported/maia-import/mail.example.org/manifest >/dev/null; then ok "[$release] maia-export is run there over ssh"; else fail "[$release] over ssh"; fi
    if grep 'server: status=ok' /tmp/said >/dev/null && grep 'server: source_mails=3' /tmp/said >/dev/null && grep -x mail.example.org /tmp/said >/dev/null; then ok "[$release] and its database read through it"; else fail "[$release] the database through ssh"; fi
    if grep 'dump: status=ok' /tmp/said >/dev/null && grep 'dump: source_mails=3' /tmp/said >/dev/null && ls /tmp/imported/maia-export-mail.example.org-*.tar.gz >/dev/null; then ok "[$release] and a dump made and fetched"; else fail "[$release] a dump through ssh"; fi
    if ssh -o PubkeyAcceptedKeyTypes=+ssh-rsa -o HostKeyAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group-exchange-sha1 admin@old-host 'ls /tmp /var/tmp' 2>/dev/null | grep maia-export; then fail "[$release] something is left there"; else ok "[$release] nothing is left there"; fi
    [ "$failures" = 0 ]
    exit
    ;;
*)
    release=${1:?lenny, squeeze or wheezy}
    root=$(cd "$(dirname "$0")/../.." && pwd)
    work=$(mktemp -d)
    debs=${2:-$work/debs}
    mkdir -p "$debs" "$work/files"
    debs=$(cd "$debs" && pwd)
    name=maia-old-$release
    trap 'docker rm -f "$name" >/dev/null 2>&1; docker network rm "$name" >/dev/null 2>&1; rm -rf "$work"' 0
    docker network create "$name" >/dev/null || { fail "a network"; exit 1; }
    echo "=== [$release] an old host with everything"
    n=0
    until docker pull -q "debian/eol:$release" >/dev/null; do
        n=$((n + 1))
        [ "$n" -lt 4 ] || { fail "the image debian/eol:$release"; exit 1; }
        sleep $((n * 10))
    done
    docker run -d --name "$name" --hostname mail.example.org --network "$name" --network-alias old-host -v "$root:/repo:ro" -v "$debs:/debs" -v "$work/files:/files" \
        "debian/eol:$release" sleep 7200 >/dev/null || { fail "the container"; exit 1; }
    docker exec "$name" sh /repo/tests/import/old-hosts.sh --inside "$release" || failures=$((failures + 1))
    docker exec "$name" sh -c "chown -R $(id -u):$(id -g) /files /debs"

    echo "=== [$release] maia-db-import.pl from its servers and dumps"
    docker run --rm --network "$name" -v "$root:/repo:ro" -v "$work/files:/files:ro" debian:trixie-slim \
        sh /repo/tests/import/old-hosts.sh --today "$release" || failures=$((failures + 1))
    echo
    if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi
    echo "failed"
    exit 1
    ;;
esac

# --------------------------------------------------------------------------
# Inside the old host
# --------------------------------------------------------------------------
release=$2
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
case "$release" in
    lenny) my=mysql-server-5.0 pg=postgresql-8.3 pgv=8.3 ;;
    squeeze) my=mysql-server-5.1 pg=postgresql-8.4 pgv=8.4 ;;
    wheezy) my=mysql-server-5.5 pg=postgresql-9.1 pgv=9.1 ;;
esac
echo "Debian $(cat /etc/debian_version), $(perl -e 'printf "Perl %vd", $^V'), /bin/sh is $(ls -l /bin/sh | sed 's/.*-> //')"
cp /debs/*.deb /var/cache/apt/archives/ 2>/dev/null
n=0
until apt-get -o Acquire::Check-Valid-Until=false update >/tmp/apt.log 2>&1 \
        && apt-get install -y --force-yes --no-install-recommends "$my" "$pg" postfix cron net-tools openssh-server sudo csh >>/tmp/apt.log 2>&1; do
    n=$((n + 1))
    [ "$n" -lt 4 ] || { tail -n 20 /tmp/apt.log; fail "the packages"; exit 1; }
    sleep $((n * 10))
done
cp /var/cache/apt/archives/*.deb /debs/ 2>/dev/null
# (for ./install --import admin@old-host)
useradd -m -s /bin/csh admin
echo 'admin ALL=(ALL) NOPASSWD: ALL' >>/etc/sudoers
ssh-keygen -q -t rsa -b 2048 -N '' -f /files/ssh-key
mkdir -p /home/admin/.ssh /var/run/sshd
cp /files/ssh-key.pub /home/admin/.ssh/authorized_keys
chown -R admin /home/admin/.ssh
chmod 700 /home/admin/.ssh

# --- the databases: one of Maia 1.0.2a's in each, with bytes that are no text
/etc/init.d/mysql restart >/tmp/mysql.log 2>&1 || /etc/init.d/mysql start >>/tmp/mysql.log 2>&1
n=0; until mysqladmin ping >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
mysql -uroot <<'SQL' || { cat /tmp/mysql.log; fail "MySQL"; exit 1; }
CREATE DATABASE maia;
GRANT ALL ON maia.* TO 'amavis'@'localhost' IDENTIFIED BY 'it\'s "old"';
SET PASSWORD FOR 'amavis'@'localhost' = OLD_PASSWORD('it\'s "old"');
SET GLOBAL max_allowed_packet = 16777216;
CREATE DATABASE postfix;
CREATE TABLE postfix.transport (domain varchar(80) PRIMARY KEY, transport varchar(80), active int);
INSERT INTO postfix.transport VALUES ('example.org', 'smtp:[10.0.0.9]', 1), ('Example.com', 'smtp:[10.0.0.20]:2525', 1), ('off.example', 'x', 0), ('plain.example', NULL, 1);
GRANT SELECT ON postfix.* TO 'postfix'@'localhost' IDENTIFIED BY 'sword "fish\' 2';
SQL
perl /repo/tests/import/old-database.pl mysql 1.0.2a | mysql -uroot --max_allowed_packet=16777216 maia || { fail "MySQL's tables"; exit 1; }
conf=/etc/postgresql/$pgv/main
[ -d "$conf" ] || pg_createcluster "$pgv" main
{ /etc/init.d/postgresql restart || /etc/init.d/postgresql-"$pgv" restart; } >/tmp/pg.log 2>&1
n=0; until su postgres -c "psql -c 'SELECT 1'" >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
cat >/tmp/pg.sql <<'SQL'
CREATE USER amavis PASSWORD 'it''s "old"';
CREATE DATABASE maia OWNER amavis ENCODING 'UTF8' TEMPLATE template0;
CREATE USER postfix PASSWORD 'sword "fish'' 2';
CREATE DATABASE postfix TEMPLATE template0;
\c postfix
CREATE TABLE transport (domain varchar(80) PRIMARY KEY, transport varchar(80), active boolean);
INSERT INTO transport VALUES ('example.org', 'smtp:[10.0.0.9]', true), ('Example.com', 'smtp:[10.0.0.20]:2525', true), ('off.example', 'x', false), ('plain.example', NULL, true);
GRANT SELECT ON transport TO postfix;
SQL
chmod 644 /tmp/pg.sql
su postgres -c "psql -q -f /tmp/pg.sql" || { cat /tmp/pg.log; fail "PostgreSQL"; exit 1; }
perl /repo/tests/import/old-database.pl pgsql 1.0.2a | PGPASSWORD='it'"'"'s "old"' psql -q -v ON_ERROR_STOP=1 -h localhost -U amavis maia 2>&1 | grep -v NOTICE

# --- Maia's files, and programs under the names of those that would run
sh /repo/tests/import/old-host.sh / debian-all
chmod 600 /var/spool/cron/crontabs/amavis
postconf -e 'transport_maps = hash:/etc/postfix/transport' 'relay_domains = example.org' 'myhostname = mail.example.org'
/etc/init.d/postfix start >/dev/null 2>&1
bash -c 'exec -a "amavisd (master)" sleep 7200' &
bash -c 'exec -a "/usr/sbin/apache2 -k start" sleep 7200' &
sleep 1

for db in mysql pgsql; do
    mkdir -p "/files/$db"
    if [ "$db" = pgsql ]; then
        sed -i 's/DBI:mysql:maia:localhost/DBI:Pg:dbname=maia;host=localhost/' /etc/maia.conf /etc/amavisd.conf
        sed -i 's,mysql://,pgsql://,' /var/www/maia/config.php
    fi
    # Postfix asks that server for domains and routes, too (one map in the form
    # that Postfix had before 2.2)
    printf 'hosts = localhost\nuser = postfix\npassword = sword "fish'"'"' 2\ndbname = postfix\nquery = SELECT transport FROM transport WHERE lower(domain) = lower('"'%%s'"')\n  AND active LIMIT 1\n' >/etc/postfix/routes.cf
    printf 'hosts = localhost\nuser = postfix\npassword = sword "fish'"'"' 2\ndbname = postfix\ntable = transport\nselect_field = domain\nwhere_field = domain\nadditional_conditions = AND active\n' >/etc/postfix/domains.cf
    postconf -e "transport_maps = $db:/etc/postfix/routes.cf, hash:/etc/postfix/transport" "relay_domains = example.org, proxy:$db:/etc/postfix/domains.cf"
    find / -xdev -type f -not -path '/proc/*' -not -path '/var/lib/*' -not -path '/var/log/*' -not -path '/var/spool/postfix/*' -not -path '/tmp/*' \
        -not -path '/files/*' -not -path '/var/run/*' -not -path '/sys/*' | sort | xargs cksum >/tmp/before 2>/dev/null
    if ( cd /files/$db && sh /repo/maia-export --yes --dump ) >/tmp/said 2>&1 && file=$(ls /files/$db/maia-export-mail.example.org-*.tar.gz); then
        ok "maia-export runs on Debian $release with $db"
    else
        fail "maia-export on Debian $release with $db:"; cat /tmp/said; continue
    fi
    find / -xdev -type f -not -path '/proc/*' -not -path '/var/lib/*' -not -path '/var/log/*' -not -path '/var/spool/postfix/*' -not -path '/tmp/*' \
        -not -path '/files/*' -not -path '/var/run/*' -not -path '/sys/*' | sort | xargs cksum >/tmp/after 2>/dev/null
    if cmp -s /tmp/before /tmp/after; then ok "it changes nothing on the host"; else fail "it changed files:"; diff /tmp/before /tmp/after | head -n 10; fi
    rm -rf /tmp/un; mkdir /tmp/un; tar -xzf "$file" -C /tmp/un; in=/tmp/un/maia-export-mail.example.org
    value() { sed -n "s/^$1	//p" "$in/$2"; }
    if [ "$(value parts manifest)" = scan,mx,web,cron,database ] && [ -f $in/postfix/files/etc/postfix/transport ] && [ -f $in/templates/digest.tpl ] \
            && [ -f $in/blowfish.key ] && [ "$(grep -c "^on" $in/cron)" = 4 ] && grep '^myhostname = mail.example.org' $in/postfix/postconf-n >/dev/null; then
        ok "all five parts are found, with their files"
    else
        fail "the parts:"; cat /tmp/said; cat $in/manifest
    fi
    if [ "$(sort $in/postfix/files/etc/postfix/routes.cf.list | tr '\t\n' ' |')" = 'Example.com smtp:[10.0.0.20]:2525|example.org smtp:[10.0.0.9]|' ] \
            && [ "$(cut -f 1 $in/postfix/files/etc/postfix/domains.cf.list | sort | tr '\n' ' ')" = 'Example.com example.org plain.example ' ] && ! grep -r 'sword "fish' $in /tmp/said >/dev/null; then
        ok "the domains and routes that Postfix asks $db for are listed, without its password"
    else
        fail "the lists from Postfix's database:"; cat /tmp/said; cat $in/postfix/files/etc/postfix/*.list
    fi
    if [ "$(value type database)" = $db ] && [ "$(value schema database)" = 9 ] && [ "$(value mails database)" = 3 ] && [ -n "$(value version database)" ] \
            && [ -n "$(value size_mb database)" ] && [ -n "$(value listens database)" ]; then
        ok "the database answers: $(value version database | cut -c1-40), listening on $(value listens database)"
    else
        fail "the database's facts:"; grep -v '^password' $in/database; cat /tmp/said
    fi
    if [ $db = mysql ]; then
        if [ $release = wheezy ]; then
            [ "$(value old_password database)" != yes ] || ok "a password hash of MySQL 4.0's kind is noticed (MySQL 5.5 does not say as a rule)"
        elif [ "$(value old_password database)" = yes ] && grep "in the form of MySQL 4.0" $in/database-access.txt >/dev/null; then ok "a password hash of MySQL 4.0's kind is noticed"; else fail "the old password hash"; grep -v '^password' $in/database; fi
    fi
    # (What is in it is looked at when it is copied into a new database.)
    if gzip -dc $in/database.sql.gz | grep -e 'INSERT INTO `maia_sa_rules`' -e '^COPY maia_sa_rules ' >/dev/null; then ok "a dump is in the file"; else fail "the dump:"; gzip -dc $in/database.sql.gz | head -n 20; fi
    if [ -f $in/database-access.txt ] && ! grep '"old"' /tmp/said $in/database-access.txt >/dev/null; then ok "it says what would let the new host in, without the password"; else fail "the way in:"; cat /tmp/said; fi
    [ $db = pgsql ] || { echo "--- what it said"; cat /tmp/said; echo "---"; }
done

# --- let the new host in, as maia-export says it
# (after the exports, which are of the host as it was)
sed -i 's/^bind-address.*/bind-address = 0.0.0.0/' /etc/mysql/my.cnf
/etc/init.d/mysql restart >/dev/null 2>&1
n=0; until mysqladmin ping >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
access=/tmp/un-mysql/maia-export-mail.example.org/database-access.txt
mkdir /tmp/un-mysql; tar -xzf /files/mysql/maia-export-*.tar.gz -C /tmp/un-mysql
sed -n -e '/^ *SET SESSION old_passwords/p' -e '/^ *GRANT SELECT/p' -e '/^ *IDENTIFIED BY/p' $access | sed -e 's/NEW-HOST/%/' -e "s/'its password'/'it''s \"old\"'/" >/tmp/grant.sql
# (and one that may change it: --today goes on with it at the end)
echo "GRANT ALL ON maia.* TO 'keep'@'%' IDENTIFIED BY 'keep-pw';" >>/tmp/grant.sql
if grep 'GRANT SELECT' /tmp/grant.sql >/dev/null && grep 'bind-address = 0.0.0.0' $access >/dev/null && mysql -uroot </tmp/grant.sql; then
    ok "MySQL lets the new host in with the lines that maia-export says"
else
    fail "the grant:"; cat $access /tmp/grant.sql
fi
access=/tmp/un-pgsql/maia-export-mail.example.org/database-access.txt
mkdir /tmp/un-pgsql; tar -xzf /files/pgsql/maia-export-*.tar.gz -C /tmp/un-pgsql
sed -n 's,^ *\(host  maia .*\)NEW-HOST/32\(.*\)$,\10.0.0.0/0\2,p' $access >/tmp/hba
if [ -s /tmp/hba ] && grep "listen_addresses = '\*'" $access >/dev/null; then ok "maia-export says what PostgreSQL needs"; else fail "what PostgreSQL needs:"; cat $access; fi
cat /tmp/hba >>"$conf/pg_hba.conf"
echo "listen_addresses = '*'" >>"$conf/postgresql.conf"
{ /etc/init.d/postgresql restart || /etc/init.d/postgresql-"$pgv" restart; } >/dev/null 2>&1
n=0; until su postgres -c "psql -c 'SELECT 1'" >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
/usr/sbin/sshd || fail "sshd"
[ "$failures" = 0 ]
