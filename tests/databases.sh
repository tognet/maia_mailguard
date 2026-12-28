# databases.sh: a database of a test's own, with Maia's tables, on the MySQL or
# MariaDB server and on the PostgreSQL server of this host. For the tests that
# need both; read with ".", from the top of the source tree, as root:
#
#   db_open KIND      makes it anew (KIND: mysql or pgsql): db_dsn (Perl's),
#                     db_pdo (PHP's), and db_user and db_pass to log in with
#   db_do SQL         does that, or what is on standard input
#   db_get SQL        prints what it answers: columns with "|" between them
#   db_close          drops it, and its account
#
# They touch nothing else on the servers, whose names all begin with maiatest.
# MAIA_TEST_ROOTPASS: the password of MySQL's root, where it has one.
[ "${MAIA_DB_TEST:-0}" = 1 ] || { echo "this test makes and drops databases on this host's servers: set MAIA_DB_TEST=1" >&2; exit 2; }
db_name=maiatest
db_user=maiatest
db_pass=maiatest-pw

db_mysql() {
    if [ -n "${MAIA_TEST_ROOTPASS:-}" ]; then
        MYSQL_PWD=$MAIA_TEST_ROOTPASS mysql -uroot --default-character-set=utf8mb4 "$@"
    else
        mysql -uroot --default-character-set=utf8mb4 "$@"
    fi
}
# (psql as the server's own user, which cannot read this folder: what it does
# comes on standard input)
db_psql() { (cd / && su postgres -s /bin/sh -c "psql -X -q -v ON_ERROR_STOP=1 $*"); }

db_close() {
    case "$db_kind" in
    mysql) db_mysql -e "DROP DATABASE IF EXISTS $db_name; DROP USER IF EXISTS '$db_user'@'localhost'" ;;
    pgsql) printf 'DROP DATABASE IF EXISTS %s;\nDROP ROLE IF EXISTS %s;\n' "$db_name" "$db_user" | db_psql 2>&1 | grep -v 'NOTICE' ;;
    esac
    return 0
}
db_open() {
    db_kind=$1
    db_close
    case "$db_kind" in
    mysql)
        db_mysql -e "CREATE DATABASE $db_name CHARACTER SET utf8mb4;
            CREATE USER '$db_user'@'localhost' IDENTIFIED BY '$db_pass';
            GRANT ALL ON $db_name.* TO '$db_user'@'localhost'" &&
            db_mysql "$db_name" <files/maia-mysql.sql || return 1
        db_sock=$(db_mysql -N -B -e 'SELECT @@socket')
        db_dsn="DBI:mysql:database=$db_name;mysql_socket=$db_sock"
        db_pdo="mysql:unix_socket=$db_sock;dbname=$db_name;charset=utf8mb4" ;;
    pgsql)
        printf "CREATE ROLE %s LOGIN PASSWORD '%s';\nCREATE DATABASE %s OWNER %s ENCODING 'UTF8' TEMPLATE template0;\n" \
            "$db_user" "$db_pass" "$db_name" "$db_user" | db_psql &&
            PGPASSWORD=$db_pass psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -U "$db_user" "$db_name" <files/maia-pgsql.sql >/dev/null || return 1
        db_dsn="DBI:Pg:dbname=$db_name;host=127.0.0.1"
        db_pdo="pgsql:host=127.0.0.1;dbname=$db_name" ;;
    esac
}
db_do() {
    if [ $# -gt 0 ]; then printf '%s\n' "$1"; else cat; fi |
        case "$db_kind" in
        mysql) db_mysql "$db_name" ;;
        pgsql) PGPASSWORD=$db_pass psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -U "$db_user" "$db_name" >/dev/null ;;
        esac
}
db_get() {
    case "$db_kind" in
    mysql) db_mysql -N -B "$db_name" -e "$1" | tr '\t' '|' ;;
    pgsql) PGPASSWORD=$db_pass psql -X -q -At -h 127.0.0.1 -U "$db_user" "$db_name" -c "$1" ;;
    esac
}
