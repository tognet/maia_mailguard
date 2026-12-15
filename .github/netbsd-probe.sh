#!/bin/sh
# netbsd-probe.sh: what a NetBSD release and its pkgsrc binary packages
# offer, for installers/netbsd.sh being written. Prints everything to the
# log. Temporary: goes once the installer is written.
#
# Third round: the two ways to a database driver that pkgsrc's packages
# allow. A: MariaDB 11.8 with DBD::mysql 4.052 built from CPAN against its
# client. B: PostgreSQL 16 with DBD::Pg and DBD::mysql from packages.

PATH=/usr/pkg/sbin:/usr/pkg/bin:/sbin:/bin:/usr/sbin:/usr/bin
export PATH

section() { echo; echo "=================== $*"; }

rel=$(uname -r | sed 's/_.*//')
repo="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -m)/$rel/All"
PKG_PATH=$repo pkg_add pkgin
echo "$repo" > /usr/pkg/etc/pkgin/repositories.conf
pkgin -y update >/dev/null 2>&1

section "A: MariaDB 11.8, and DBD::mysql 4.052 from CPAN"
pkgin -y install mariadb-server p5-DBI p5-Devel-CheckLib p5-App-cpanminus 2>&1 | tail -2
pkg_info | grep -E '^(mariadb|mysql|p5-DBI|p5-Devel)'
command -v mariadb_config mysql_config
mariadb_config --version --cflags --libs 2>&1
start=$(date +%s)
cpanm --notest DBD::mysql@4.052 2>&1 | tail -6
echo "the build took $(( $(date +%s) - start )) seconds"
perl -MDBD::mysql -e 'print "DBD::mysql $DBD::mysql::VERSION\n"' 2>&1
grep -i -E 'error|cannot|failed' /root/.cpanm/latest-build/build.log 2>/dev/null | head -10
cp /usr/pkg/share/examples/rc.d/mariadb /etc/rc.d/
echo mariadb=YES >> /etc/rc.conf
/etc/rc.d/mariadb start >/dev/null 2>&1
n=0; until mariadb-admin ping >/dev/null 2>&1 || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
mariadb -u root -e 'SELECT VERSION(); SHOW VARIABLES LIKE "socket"; SHOW VARIABLES LIKE "datadir";' 2>&1
mariadb -u root -e "CREATE DATABASE t; CREATE USER 'u'@'localhost' IDENTIFIED BY 'p'; GRANT ALL ON t.* TO 'u'@'localhost';" 2>&1
perl -MDBI -e '
  my $d = DBI->connect("DBI:mysql:t:localhost", "u", "p") or die "connect: $DBI::errstr\n";
  print "driver ", $d->{Driver}->{Name}, ", server ", ($d->selectrow_array("SELECT VERSION()"))[0], "\n";
  $d->do("CREATE TABLE b (x LONGBLOB, s VARCHAR(50) CHARACTER SET utf8mb4)");
  my $bin = join("", map { chr($_) } 0..255);
  $d->do("INSERT INTO b VALUES (?, ?)", undef, $bin, "caf\xc3\xa9");
  my ($x, $s) = $d->selectrow_array("SELECT x, s FROM b");
  print "blob round trip: ", ($x eq $bin ? "same" : "DIFFERENT"), "; text bytes: ", length($s), "\n";
' 2>&1
perl -MDBI -e 'DBI->connect("DBI:mysql:t:127.0.0.1:3306", "u", "p") ? print "TCP connects\n" : print "TCP: $DBI::errstr\n"' 2>&1
echo "--- the PHP side"
pkgin -y install php83 php83-mysqli php83-pdo_mysql 2>&1 | tail -1
php83 -r '$p = new PDO("mysql:host=localhost;dbname=t", "u", "p"); echo "PDO over the socket: ", $p->query("SELECT VERSION()")->fetchColumn(), "\n";' 2>&1
php83 -r '$p = new PDO("mysql:host=127.0.0.1;dbname=t", "u", "p"); echo "PDO over TCP: ", $p->query("SELECT VERSION()")->fetchColumn(), "\n";' 2>&1
php83 -i 2>/dev/null | grep -i -E 'default_socket'
/etc/rc.d/mariadb stop >/dev/null 2>&1

section "B: PostgreSQL 16 with both Perl drivers and PHP's"
gzip -dc /var/db/pkgin/pkg_summary.* 2>/dev/null | head -0
pkgin -y install postgresql16-server p5-DBD-postgresql 2>&1 | tail -2
pkgin -y install p5-DBD-mysql 2>&1 | tail -2
pkg_info | grep -E '^(postgresql|mysql|mariadb|p5-DBD)'
ls /usr/pkg/share/examples/rc.d | tr '\n' ' '; echo
cat /usr/pkg/share/examples/rc.d/pgsql 2>/dev/null | grep -E '^(name|pgsql_|: \$\{|command|pgsql_user|.*PGDATA)' | head
id pgsql 2>&1
echo "--- done"
