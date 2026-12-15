#!/bin/sh
# netbsd-probe.sh: what a NetBSD release and its pkgsrc binary packages
# offer, for installers/netbsd.sh being written. Prints everything to the
# log. Temporary: goes once the installer is written.
#
# Second round: the MySQL driver's dependencies, building DBD::mysql 4
# against MariaDB's client, and the paths the installer needs.

PATH=/usr/pkg/sbin:/usr/pkg/bin:/sbin:/bin:/usr/sbin:/usr/bin
export PATH

section() { echo; echo "=================== $*"; }

rel=$(uname -r | sed 's/_.*//')
repo="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -m)/$rel/All"
ftp -V -o /tmp/pkg_summary.gz "$repo/pkg_summary.gz"

section "what the MySQL and MariaDB packages depend on and conflict with"
gzip -dc /tmp/pkg_summary.gz | awk '
  /^PKGNAME=/ { name = substr($0, 9); keep = (name ~ /^(p5-DBD-mysql|p5-DBD-MariaDB|mariadb-client-11\.8|mariadb-server-11\.8|mysql-client|mysql-server|php83-pdo_mysql|php83-mysqli|p5-DBD-postgresql|postgresql18-server|postgresql18-client)-[0-9]/) }
  keep && /^(PKGNAME|DEPENDS|CONFLICTS)=/ { print }
  /^$/ { if (keep) print "--"; keep = 0 }'
gzip -dc /tmp/pkg_summary.gz | sed -n 's/^PKGNAME=//p' | grep -E '^(p5-DBD-MariaDB|postgresql1[78]-server|mariadb-connector|mysql-server|p5-Devel-CheckLib)' | tr '\n' ' '; echo

section "a compiler"
command -v cc gcc clang make
cc --version 2>&1 | head -1
ls /usr/include/stdio.h 2>&1

section "pkgin"
PKG_PATH=$repo pkg_add pkgin
echo "$repo" > /usr/pkg/etc/pkgin/repositories.conf
pkgin -y update >/dev/null 2>&1

section "MariaDB, then the Perl MySQL driver from packages"
pkgin -y install mariadb-server 2>&1 | tail -3
pkgin -y install p5-DBD-mysql 2>&1 | tail -15
cat /var/db/pkgin/pkg_install-err.log 2>/dev/null | tail -20
pkg_info | grep -E '^(mariadb|mysql|p5-DBD)'
command -v mariadb_config mysql_config
mariadb_config --version --include --libs 2>&1

section "DBD::mysql 4.052 from CPAN, against MariaDB's client"
pkgin -y install p5-App-cpanminus p5-DBI 2>&1 | tail -2
start=$(date +%s)
cpanm --notest DBD::mysql@4.052 2>&1 | tail -15
echo "took $(( $(date +%s) - start )) seconds"
perl -MDBD::mysql -e 'print "DBD::mysql $DBD::mysql::VERSION\n"' 2>&1
tail -30 /root/.cpanm/build.log 2>/dev/null | grep -i -E 'error|fail|mysql_config|mariadb' | head -10

section "MariaDB's rc.d script, accounts and paths"
cat /usr/pkg/share/examples/rc.d/mariadb
id mysql 2>&1; id mariadb 2>&1
ls -d /var/mysql /var/mariadb /usr/pkg/var/mysql 2>&1
cp /usr/pkg/share/examples/rc.d/mariadb /etc/rc.d/
echo mariadb=YES >> /etc/rc.conf
/etc/rc.d/mariadb start 2>&1 | tail -5
sleep 5
mariadb -u root -e 'SELECT VERSION(); SHOW VARIABLES LIKE "socket"; SHOW VARIABLES LIKE "datadir";' 2>&1
mariadb-admin ping 2>&1
if perl -MDBD::mysql -e 1 2>/dev/null; then
  perl -MDBI -e 'my $d = DBI->connect("DBI:mysql:mysql:localhost", "root", "") or die $DBI::errstr; print "DBI connects: ", $d->{Driver}->{Name}, " ", join(",", $d->selectrow_array("SELECT VERSION()")), "\n"' 2>&1
fi

section "ClamAV: rc.d scripts and account"
pkgin -y install clamav 2>&1 | tail -1
cat /usr/pkg/share/examples/rc.d/clamd
cat /usr/pkg/share/examples/rc.d/freshclamd
id clamav 2>&1
ls -ld /var/clamav 2>&1
grep -E '^#?(Example|DatabaseDirectory|User|LocalSocket|LogSyslog)' /usr/pkg/etc/clamd.conf
grep -E '^#?(Example|DatabaseDirectory|DatabaseOwner|NotifyClamd)' /usr/pkg/etc/freshclam.conf

section "SpamAssassin's folders"
pkgin -y install spamassassin 2>&1 | tail -1
grep -n -E "^\s*(my\s+)?\\\$?(LOCAL_STATE_DIR|DEF_RULES_DIR|LOCAL_RULES_DIR|PREFIX)\s*=" $(perl -MMail::SpamAssassin -e 'print $INC{"Mail/SpamAssassin.pm"}') 2>/dev/null | head
sa-update -D --checkonly 2>&1 | grep -i -E 'updatedir|dir:' | head -5
command -v sa-update sa-learn spamassassin

section "PHP 8.3: its binary, php.ini and extensions"
pkgin -y install php83 php83-fpm php83-gd php83-mysqli php83-pdo_mysql php83-mbstring php83-imap 2>&1 | tail -3
ls /usr/pkg/bin | grep -i php | tr '\n' ' '; echo
ls -R /usr/pkg/etc/php 2>&1 | head -20
pkg_info -L php83-gd | grep -v '/include/'
pkg_info -D php83-gd 2>/dev/null | tail -8
php83 --ini 2>&1 || php --ini 2>&1
php83 -m 2>&1 | tr '\n' ' ' || php -m 2>&1 | tr '\n' ' '
echo
cat /usr/pkg/share/examples/rc.d/php_fpm83
grep -E '^(listen|user|group|listen\.(owner|group|mode))' /usr/pkg/etc/php/8.3/php-fpm.d/www.conf /usr/pkg/share/examples/php/8.3/php-fpm.d/www.conf 2>/dev/null
grep -n -E '^;?(include_path|extension_dir|extension=|pdo_mysql.default_socket|mysqli.default_socket)' /usr/pkg/etc/php/8.3/php.ini 2>/dev/null | head

section "Apache: rc.d script, modules for PHP-FPM"
pkgin -y install apache 2>&1 | tail -1
cat /usr/pkg/share/examples/rc.d/apache
grep -n -E '^#?LoadModule (proxy_module|proxy_fcgi_module|rewrite_module|mpm_|alias_module|dir_module)|^#?Include|DirectoryIndex' /usr/pkg/etc/httpd/httpd.conf
id www 2>&1
echo "--- done"
