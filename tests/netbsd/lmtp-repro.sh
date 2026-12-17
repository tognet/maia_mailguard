#!/bin/sh
# Scratch, not for merging: after tests/netbsd/install-and-test.sh, try to
# reproduce Postfix's LMTP client losing the connection to maiad, first with
# the database as installed, then over TCP to this host's network address,
# as a separate database server would be reached.
cd "$(dirname "$0")/../.." || exit 1
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
to=tester@mx.maia.test
conf=/etc/maia/maiad.conf
sysctl -w kern.logsigexit=1

echo "=== versions"
uname -srm
perl -e 'printf "perl %vd\n", $^V'
perl -MDBI -e 'print "DBI $DBI::VERSION\n"'
perl -MDBD::mysql -e 'print "DBD::mysql $DBD::mysql::VERSION\n"'
mariadb --version
pkg_info | cut -d ' ' -f 1 | grep -E '^(mariadb|spamassassin|clamav|p5-Net-Server|p5-MIME-tools|p5-Mail-DKIM|p5-Net-DNS|p5-IO-Socket-SSL)-[0-9]'
grep -n -E '^\$max_servers|^\$max_requests|^\$child_timeout|^\$sa_timeout|^\$log_level|lookup_sql_dsn' "$conf"

echo "=== maiad's processes and limits"
pid=$(cat /var/run/maia/maiad.pid)
ps -axo pid,ppid,user,rss,vsz,command | grep -e '[m]aiad'
sysctl proc.$pid.rlimit
for c in $(pgrep -P "$pid"); do sysctl proc.$c.rlimit.datasize.soft proc.$c.rlimit.stacksize.soft; break; done

report() {
    echo "=== maiad's processes after round $1"
    ps -axo pid,ppid,rss,vsz,command | grep -e '[m]aiad'
    echo "=== lost connections in maillog so far: $(grep -c 'lost connection with 127.0.0.1\[127.0.0.1\] while' /var/log/maillog)"
    grep 'lost connection with 127.0.0.1\[127.0.0.1\] while' /var/log/maillog | tail -n 5 | cut -c1-300
    echo "=== processes that died on a signal"
    grep -i 'exited on signal' /var/log/messages | tail -n 10
    echo "=== maiad in maillog: what looks like trouble"
    grep -E 'maiad|perl' /var/log/maillog | grep -i -E 'die[ds]? |panic|out of memory|error|fail|abort|signal|TROUBLE|exit|warn|child' \
        | grep -v -e 'bounce_killed' | tail -n 60 | cut -c1-300
}

echo "=== maiad's size limit raised to 20 MB, so big messages are scanned"
mariadb maia -e "UPDATE maia_config SET size_limit = 20000000;"
/etc/rc.d/maiad stop; sleep 3; /etc/rc.d/maiad start; sleep 10
echo "=== round 1: the database as installed"
"$python" tests/netbsd/lmtp-repro.py db-local "$to"
report db-local

echo "=== round 2: the database over TCP, to this host's network address"
ip=$(ifconfig -a | awk '/inet / && $2 !~ /^127\./ { sub("/.*", "", $2); print $2; exit }')
user=$(perl -ne "print \$1 if /lookup_sql_dsn.*?\['[^']*',\s*'([^']*)'/" "$conf")
pw=$(perl -ne "print \$1 if /lookup_sql_dsn.*?\['[^']*',\s*'[^']*',\s*'([^']*)'/" "$conf")
echo "network address $ip, database user $user"
mariadb --batch -e "SHOW VARIABLES WHERE Variable_name IN ('bind_address','skip_networking','have_ssl','version','require_secure_transport');"
if mariadb --batch --skip-column-names -e "SELECT @@skip_networking" | grep -q 1 \
    || mariadb --batch --skip-column-names -e "SELECT @@bind_address" | grep -q -e '^127' -e '^localhost'; then
    for f in /usr/pkg/etc/my.cnf /usr/pkg/etc/mysql/my.cnf; do [ -f "$f" ] && { printf '\n[mysqld]\nskip-networking=0\nbind-address=0.0.0.0\n' >>"$f"; echo "network on in $f"; break; }; done
    /etc/rc.d/mysqld restart 2>&1 | tail -n 2
    sleep 5
fi
mariadb -e "CREATE USER IF NOT EXISTS '$user'@'%' IDENTIFIED BY '$pw'; GRANT ALL ON maia.* TO '$user'@'%'; FLUSH PRIVILEGES;"
perl -MDBI -e '
    my $d = DBI->connect("DBI:mysql:maia:$ARGV[0]:3306", $ARGV[1], $ARGV[2], { RaiseError => 0, PrintError => 1 })
        or die "connect to $ARGV[0] failed: $DBI::errstr\n";
    my (undef, $c) = $d->selectrow_array("SHOW STATUS LIKE \"Ssl_cipher\"");
    print "Perl connects to $ARGV[0]: ", ($c ? "TLS, $c" : "no TLS"), "\n";' "$ip" "$user" "$pw"
sed -i.repro "s|\(lookup_sql_dsn = ( \['DBI:mysql:[^:]*:\)[^:']*|\1$ip|" "$conf"
grep -n lookup_sql_dsn "$conf" | sed "s/$pw/PASSWORD/"
/etc/rc.d/maiad stop; sleep 3; /etc/rc.d/maiad start; sleep 10
"$python" tests/netbsd/lmtp-repro.py db-tcp "$to"
report db-tcp
exit 0
