#!/bin/sh
# netbsd-probe.sh: what a NetBSD release and its pkgsrc binary packages
# offer, for installers/netbsd.sh being written. Prints everything to the
# log. Temporary: goes once the installer is written.

PATH=/usr/pkg/sbin:/usr/pkg/bin:/sbin:/bin:/usr/sbin:/usr/bin
export PATH

section() { echo; echo "=================== $*"; }

section "the system"
uname -a
uname -m; uname -r; uname -p
head -3 /etc/release 2>/dev/null
echo "shell: $(readlink /bin/sh 2>/dev/null) $SHELL"
for c in pkgin pkg_add perl php curl ftp sysctl service; do
  printf '%-8s %s\n' "$c" "$(command -v $c || echo -)"
done
df -h / /var /usr 2>/dev/null

section "package tools"
cat /usr/pkg/etc/pkgin/repositories.conf 2>/dev/null | grep -v '^#'
cat /etc/pkg_install.conf 2>/dev/null
cat /usr/pkg/etc/pkg_install.conf 2>/dev/null
echo "PKG_PATH=${PKG_PATH:-}"
pkg_info 2>/dev/null | head -40
echo "installed: $(pkg_info 2>/dev/null | wc -l)"

section "mail: base Postfix"
grep -v '^#' /etc/mailer.conf
postconf mail_version
postconf -n
grep -n -E '^(postfix|sendmail|smtpd|sshd|clamd|freshclamd|mysqld|apache|php_fpm|cron)=' /etc/rc.conf /etc/defaults/rc.conf
ls /etc/postfix
grep -E '^(smtp|pickup|cleanup)' /etc/postfix/master.cf

section "rc.d and accounts"
ls /etc/rc.d | tr '\n' ' '; echo
cat /etc/rc.conf | grep -v '^#'
for u in postfix clamav mysql www _maia nobody; do id $u 2>&1; done
grep -E '^(www|clamav|mysql|postfix)' /etc/group
ls /usr/local 2>&1; ls /usr/local/sbin 2>&1

section "the binary package repository"
rel=$(uname -r | sed 's/_.*//')
major=${rel%%.*}
arch=$(uname -m)
summary=
for d in "$rel" "$major.0" "${major}.0_2026Q3" "${major}.0_2026Q4"; do
  url="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$arch/$d/All"
  if ftp -V -o /tmp/pkg_summary.gz "$url/pkg_summary.gz" 2>/dev/null; then
    echo "found: $url"
    summary=/tmp/pkg_summary.gz
    repo=$url
    break
  else
    echo "none at: $url"
  fi
done
if [ -n "$summary" ]; then
  gzip -dc "$summary" | sed -n 's/^PKGNAME=//p' | sort > /tmp/pkgnames
  echo "$(wc -l < /tmp/pkgnames) packages"
  # name without its version
  sed -E 's/-[0-9][^-]*(nb[0-9]+)?$//' /tmp/pkgnames | sort -u > /tmp/pkgbases
  show() {
    printf '%s:' "$1"
    grep -E "$2" /tmp/pkgnames | tr '\n' ' '
    echo
  }
  show "perl" '^perl-[0-9]'
  show "spamassassin" '^(spamassassin|p5-Mail-SpamAssassin)-[0-9]'
  show "razor" '^(razor|p5-Razor)'
  show "clamav" '^clamav'
  show "archivers" '^(arc|arj|unarj|lha|lzop|nomarch|rar|unrar|zoo|unzoo|cabextract|ripole|rpm2cpio|7-zip|p7zip|7zip|unar|lzip|zstd|xz|bzip2|cpio)-[0-9]'
  show "mariadb" '^mariadb'
  show "mysql" '^mysql-(server|client)'
  show "postgresql clients" '^postgresql[0-9]*-client'
  show "apache" '^(apache|ap24-|ap2-)'
  show "php" '^php-?[0-9]*-[0-9]'
  show "php-fpm" 'php[0-9]*-fpm'
  for v in 83 84 85; do
    show "php$v extensions" "^php$v-(gd|imap|mysqli|pdo_mysql|pdo_pgsql|pgsql|mcrypt|mbstring|bcmath|iconv|intl|zlib|xml|sockets|posix|session|tokenizer|ctype|simplexml|sqlite3|json|pdo|zip|fpm|pear|smarty)"
    show "php$v pear" "^php$v-pear"
  done
  show "pear" '^(pear|php-pear)'
  show "smarty" '[Ss]marty'
  show "htmlpurifier" '[Hh][Tt][Mm][Ll][Pp]urifier'
  show "pkgin" '^pkgin-'
  echo
  echo "--- Perl modules (want: name, then what pkgsrc has)"
  for m in Archive-Zip BerkeleyDB Convert-TNEF Convert-UUlib Crypt-Blowfish \
      Crypt-OpenSSL-RSA DBI DBD-mysql DBD-postgresql DBD-Pg Data-Dumper-Concise \
      Data-UUID DateTime Digest-SHA1 GeoIP2 HTML-Parser IO-Multiplex \
      IO-Socket-INET6 IO-Socket-SSL IO-stringy IP-Country LWP-Protocol-https \
      gettext Locale-gettext MIME-tools MIME-Tools Mail-DKIM Mail-SPF MailTools \
      Mail-Tools Net-CIDR-Lite Net-DNS Net-SSLeay Net-Server NetAddr-IP \
      Template-Toolkit Text-CSV Unix-Syslog forks perl-ldap ldap Net-LDAP \
      MIME-Base64 Encode-Detect Net-LibIDN2 Mail-DMARC App-cpanminus; do
    printf '%-22s %s\n' "$m" "$(grep -E "^p5-$m-[0-9]" /tmp/pkgnames | tr '\n' ' ')"
  done
fi

section "installing pkgin and some packages, to see their paths"
if ! command -v pkgin >/dev/null && [ -n "$summary" ]; then
  PKG_PATH=$repo pkg_add pkgin && echo "pkgin added"
  if [ -f /usr/pkg/etc/pkgin/repositories.conf ]; then
    grep -v '^#' /usr/pkg/etc/pkgin/repositories.conf
  fi
fi
if command -v pkgin >/dev/null; then
  pkgin -y update >/dev/null 2>&1
  for p in clamav spamassassin mariadb-server apache php83-fpm php83 \
      p5-DBD-mysql; do
    echo "--- pkgin install $p"
    pkgin -y install "$p" 2>&1 | tail -4
  done
  pkg_info | grep -E '^(clamav|spamassassin|mariadb|apache|php|perl|p5-DBD)'
fi

section "where they put things"
for p in clamav spamassassin mariadb-server apache php83-fpm php; do
  echo "--- $p: rc.d scripts, examples and configuration"
  pkg_info -L "$p" 2>/dev/null | grep -E '/rc\.d/|/examples/|\.conf$|\.cnf$|bin/(clam|fresh|sa-|spamassassin|mysqld|mariadbd|mariadb-install-db|mysql_install_db|apachectl|httpd|php-fpm|php)$' | head -40
done
echo "--- PKG_RCD_SCRIPTS"
grep -r PKG_RCD_SCRIPTS /etc/mk.conf /usr/pkg/etc/pkg_install.conf /etc/pkg_install.conf 2>/dev/null
ls /etc/rc.d | tr '\n' ' '; echo
echo "--- clamd.conf and freshclam.conf"
for f in /usr/pkg/etc/clamd.conf /usr/pkg/share/examples/clamav/clamd.conf \
    /usr/pkg/etc/freshclam.conf /usr/pkg/share/examples/clamav/freshclam.conf; do
  [ -f "$f" ] && { echo "$f:"; grep -E '^#?(Example|LocalSocket|LocalSocketGroup|LocalSocketMode|User|DatabaseDirectory|DatabaseOwner|PidFile|LogFile|TCPSocket)' "$f"; }
done
echo "--- spamassassin"
spamassassin --version 2>&1 | head -2
perl -MMail::SpamAssassin -e 'my $sa = Mail::SpamAssassin->new; print "rules: $Mail::SpamAssassin::DEF_RULES_DIR local: $Mail::SpamAssassin::LOCAL_RULES_DIR state: $Mail::SpamAssassin::LOCAL_STATE_DIR\n"' 2>&1
ls /usr/pkg/etc/spamassassin 2>&1 | tr '\n' ' '; echo
echo "--- perl"
command -v perl; perl -e 'print "perl $^V\n"'; perl -V:installsitelib -V:installvendorlib 2>&1
echo "--- mariadb"
ls /usr/pkg/etc/my.cnf* /usr/pkg/etc/mysql 2>&1
grep -E '^(datadir|socket|user)' /usr/pkg/etc/my.cnf 2>/dev/null
ls /usr/pkg/share/examples/rc.d 2>&1 | tr '\n' ' '; echo
echo "--- apache"
ls /usr/pkg/etc/httpd 2>&1 | tr '\n' ' '; echo
grep -E '^(User|Group|Listen|DocumentRoot|ServerRoot|Include|LoadModule (proxy|proxy_fcgi|mpm|rewrite|php))' /usr/pkg/etc/httpd/httpd.conf 2>/dev/null
ls /usr/pkg/lib/httpd 2>&1 | head -60 | tr '\n' ' '; echo
echo "--- php"
php -v 2>&1 | head -1
php --ini 2>&1
ls /usr/pkg/etc/php* 2>&1
grep -E '^(listen|user|group|listen\.(owner|group|mode))' /usr/pkg/etc/php-fpm.d/www.conf /usr/pkg/etc/php-fpm.conf 2>/dev/null
grep -E '^(extension_dir|include_path)' /usr/pkg/etc/php.ini 2>/dev/null
ls /usr/pkg/etc/php.d 2>&1 | tr '\n' ' '; echo
echo "--- file(1)"
file --version 2>&1 | head -2; file -v 2>&1 | head -2
echo "--- done"
