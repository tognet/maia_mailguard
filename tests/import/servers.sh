# tests/import/servers.sh: a MariaDB and a PostgreSQL server of the test's own,
# in $work, for tests/import/database.sh and tests/import/database-steps.sh,
# which read it. They listen on 127.0.0.1, ports $myport and $pgport; my and pg
# are their administrators' clients. They stop when the test ends, and $work
# goes. It needs note, ok and fail, and root (the servers run as nobody).
container=maia-db-test-$$
stop_all() {
    [ ! -s "$work/run/my.pid" ] || kill "$(cat "$work/run/my.pid")" 2>/dev/null
    [ ! -d "$work/pg" ] || as_nobody "$pgbin/pg_ctl" -D "$work/pg" -m immediate stop >/dev/null 2>&1
    [ ! -f "$work/docker" ] || docker rm -f "$container" >/dev/null 2>&1
    n=0; while [ -s "$work/run/my.pid" ] && [ $n -lt 20 ]; do sleep 1; n=$((n + 1)); done
    rm -rf "${work:?}"
}
trap stop_all 0
trap 'exit 1' 1 2 15
as_nobody() { setpriv --reuid=65534 --regid=65534 --clear-groups env HOME="$work" "$@"; }
within() { n=0; until "$@" >/dev/null 2>&1; do n=$((n + 1)); [ $n -lt 90 ] || return 1; sleep 1; done; }

note "the servers"
myport=${MAIA_TEST_MYPORT:-33306} pgport=${MAIA_TEST_PGPORT:-55432}
pgbin=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -n 1)
mkdir "$work/my" "$work/run"
chown nobody "$work/my" "$work/run"
mariadb-install-db --no-defaults --user=nobody --datadir="$work/my" --skip-test-db --auth-root-authentication-method=normal >"$work/install.log" 2>&1 \
    || { fail "mariadb-install-db"; tail "$work/install.log"; exit 1; }
mariadbd=$(command -v mariadbd || ls /usr/sbin/mariadbd /usr/libexec/mariadbd 2>/dev/null | head -n 1)
as_nobody "$mariadbd" --no-defaults --datadir="$work/my" --socket="$work/run/my.sock" --port="$myport" --bind-address=127.0.0.1 --pid-file="$work/run/my.pid" \
    --max-allowed-packet=64M >"$work/my.log" 2>&1 &
mkdir "$work/pg"; chown nobody "$work/pg"
as_nobody "$pgbin/initdb" -D "$work/pg" -U postgres -A trust -E UTF8 --locale=C >"$work/pg.log" 2>&1 || { fail "initdb"; tail "$work/pg.log"; exit 1; }
printf 'host all postgres 127.0.0.1/32 trust\nhost all all 127.0.0.1/32 scram-sha-256\nlocal all all trust\n' >"$work/pg/pg_hba.conf"
as_nobody "$pgbin/pg_ctl" -D "$work/pg" -l "$work/run/pg.log" -o "-p $pgport -k $work/run -c listen_addresses=127.0.0.1" start >/dev/null 2>&1
my() { mariadb --no-defaults -S "$work/run/my.sock" -uroot "$@"; }
pg() { psql -X -q -v ON_ERROR_STOP=1 -h "$work/run" -p "$pgport" -U postgres "$@"; }
within my -e 'SELECT 1' || { fail "MariaDB did not start"; tail "$work/my.log"; exit 1; }
within pg -c 'SELECT 1' || { fail "PostgreSQL did not start"; tail "$work/run/pg.log"; exit 1; }
ok "MariaDB $(my -N -e 'SELECT VERSION()') and PostgreSQL $(pg -At -c 'SHOW server_version')"
