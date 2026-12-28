#!/bin/sh
# db-server.sh mysql|pgsql NAME USER: a database server on this host that
# stands for one elsewhere, reached as db.maia.test (127.0.0.1), with an empty
# database NAME for USER, whose password is in DBPW. For the trials.
set -u
kind=$1 name=$2 user=$3
pw=$DBPW
grep -q ' db\.maia\.test' /etc/hosts || echo "127.0.0.1 db.maia.test" >>/etc/hosts
os=$(uname -s)
has() { command -v "$1" >/dev/null 2>&1; }
if [ "$kind" = mysql ]; then
    case "$os" in
    FreeBSD) pkg install -y mysql84-server && sysrc mysql_enable=YES && service mysql-server start ;;
    OpenBSD) pkg_add -I mariadb-server && { [ -d /var/mysql/mysql ] || mariadb-install-db >/dev/null; } && rcctl enable mysqld && rcctl start mysqld ;;
    NetBSD)
        ( . ./netbsd/scripts/installer-lib.sh; . ./netbsd/scripts/packages-lib.sh; pkgin_mariadb mariadb-server ) \
            && install -o root -g wheel -m 555 /usr/pkg/share/examples/rc.d/mariadb /etc/rc.d/mariadb \
            && echo mariadb=YES >>/etc/rc.conf && /etc/rc.d/mariadb start ;;
    *)
        if has apt-get; then
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -q && apt-get install -y -q mariadb-server && systemctl enable --now mariadb
        elif has pacman; then
            pacman -Sy --noconfirm --needed mariadb && mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql && systemctl enable --now mariadb
        else yum install -y mariadb-server && systemctl enable --now mariadb; fi ;;
    esac || exit 1
    c=$(command -v mariadb || command -v mysql || echo /usr/pkg/bin/mariadb)
    n=0; until "$c" -u root -e 'SELECT 1' >/dev/null 2>&1 || [ $n -ge 90 ]; do sleep 1; n=$((n + 1)); done
    q=$(printf '%s' "$pw" | sed "s/\\\\/\\\\\\\\/g; s/'/''/g")
    { echo "CREATE DATABASE IF NOT EXISTS $name CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
      for h in localhost 127.0.0.1 db.maia.test; do
        printf "CREATE USER IF NOT EXISTS '%s'@'%s' IDENTIFIED BY '%s';\n" "$user" "$h" "$q"
        echo "GRANT CREATE, DROP, ALTER, INDEX, SELECT, INSERT, UPDATE, DELETE ON $name.* TO '$user'@'$h';"
      done
      echo "SET GLOBAL max_allowed_packet = 67108864;"; } | "$c" -u root || exit 1
else
    case "$os" in
    FreeBSD)
        cl=$(pkg rquery '%dn' p5-DBD-Pg | grep -E '^postgresql[0-9]+-client$' | head -n 1)
        pkg install -y "${cl%-client}-server" && sysrc postgresql_enable=YES \
            && sysrc postgresql_initdb_flags="--encoding=utf-8 --lc-collate=C --auth-local=trust --auth-host=scram-sha-256" \
            && service postgresql initdb && service postgresql start; me=postgres ;;
    OpenBSD)
        sysctl kern.seminfo.semmni=60 kern.seminfo.semmns=1024 >/dev/null
        pkg_add -I postgresql-server && mkdir -p /var/postgresql/data && chown _postgresql /var/postgresql/data \
            && su -l _postgresql -c "initdb -D /var/postgresql/data -U postgres --auth-local=trust --auth-host=scram-sha-256 -E UTF8 --locale=C" \
            && rcctl enable postgresql && rcctl start postgresql; me=_postgresql ;;
    NetBSD)
        # (the version whose client Perl's driver uses)
        ( . ./netbsd/scripts/installer-lib.sh; . ./netbsd/scripts/packages-lib.sh; pkgin_all p5-DBD-postgresql )
        v=$(pkg_info -e 'postgresql*-client' 2>/dev/null | sed -n 's/^postgresql\([0-9]*\)-client.*/\1/p' | head -n 1)
        pkgin -y install "postgresql$v-server" && install -m 555 /usr/pkg/share/examples/rc.d/pgsql /etc/rc.d/pgsql && echo pgsql=YES >>/etc/rc.conf \
            && echo 'pgsql_init_flags="--encoding=UTF8 --locale=C --auth-local=trust --auth-host=scram-sha-256"' >>/etc/rc.conf \
            && env -u LANG LC_ALL=C /etc/rc.d/pgsql initdb && env -u LANG LC_ALL=C /etc/rc.d/pgsql start; me=pgsql ;;
    *)
        me=postgres
        if has apt-get; then DEBIAN_FRONTEND=noninteractive apt-get install -y -q postgresql && systemctl start postgresql
        elif has pacman; then
            pacman -Sy --noconfirm --needed postgresql \
                && su postgres -s /bin/sh -c "initdb -D /var/lib/postgres/data -E UTF8 --locale=C --auth-local=trust --auth-host=scram-sha-256" \
                && systemctl enable --now postgresql
        else
            yum install -y postgresql-server postgresql-contrib && PGSETUP_INITDB_OPTIONS="--auth-local=peer --auth-host=scram-sha-256 -E UTF8 --locale=C" postgresql-setup --initdb \
                && systemctl enable --now postgresql
        fi ;;
    esac || exit 1
    n=0
    u=postgres; [ "$os" != NetBSD ] || u=pgsql
    as() { if [ "$os" = Linux ]; then su "$me" -s /bin/sh -c "$1"; else su -m "$me" -c "$1"; fi; }
    cd /tmp || exit 1
    until as "psql -U $u -q -d postgres -c 'SELECT 1'" >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
    q=$(printf '%s' "$pw" | sed "s/'/''/g")
    printf "CREATE ROLE %s LOGIN PASSWORD '%s';\nCREATE DATABASE %s OWNER %s ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C';\n" "$user" "$q" "$name" "$user" \
        | as "psql -U $u -q -d postgres -v ON_ERROR_STOP=1" || exit 1
fi
echo "database server: $kind, $name for $user, at db.maia.test"
