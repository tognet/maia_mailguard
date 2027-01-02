#!/bin/sh
# front-end.sh: the installers' questions (frontend/questions.sh, through
# each platform's get-info.sh), asked as plain text with the answers on
# standard input, without installing anything: what installer.tmpl gets for
# each way a host can begin, that nothing is written before the summary is
# answered with yes, and that answers which cannot be used are asked again.
# And tmpl_check's reading of PARTS (installer-lib.sh).
#
# Runs anywhere, as any user, from the top of the source tree:
#
#   sh tests/front-end.sh
cd "$(dirname "$0")/.." || exit 2
tree=$(pwd)
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
case "$(uname -s)" in
FreeBSD) os=freebsd ;;
OpenBSD) os=openbsd ;;
NetBSD) os=netbsd ;;
*) os=linux ;;
esac

# a folder to work in, with the tree's folders: installer.tmpl is written
# where the installer runs, and the tree's own stays as it is
work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
for d in frontend linux freebsd openbsd netbsd upgrade; do ln -s "$tree/$d" "$work/$d"; done
cd "$work" || exit 2

# answers ANSWERS [VAR=VALUE]: the questions, through the platform's
# get-info.sh, with ANSWERS (printf's %b) on standard input; what it shows
# in out and err, its status in status
answers() {
    rm -f installer.tmpl
    printf '%b' "$1" | env MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 "MAIA_RESCUE_RECORD=$work/none" ${2:-} \
        sh "./$os/scripts/get-info.sh" >out 2>err
    status=$?
}
has() { grep -q -x -e "$1" installer.tmpl 2>/dev/null; }
shown() { grep -q -F -e "$1" err; }

# 1. A new Maia Mailguard, everything on this host: the defaults, a password
#    typed twice, the host's name
answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nyes\n'
[ "$status" = 0 ] && has 'PARTS=database mx scan web cron' && has DB_INSTALL && has 'DBSERVER=localhost' \
    && has 'HOST=mx' && has 'FQDN=mx.example.com' && has 'DOMAIN=example.com' && has 'WEBSRV=mx.example.com' \
    && has 'DBNAME=maia' && has 'DBUSER=maia' && has 'MAIAPASS=s3cret' && has 'DBTYPE=mysql' \
    && has 'MAILDOMAIN=example.com' && has 'DELIVERY=local' && has 'FILTER_LEVEL=medium' && shown "Stopped in it: viruses, and spam" \
    && ok "everything on this host: installer.tmpl has all five parts, DB_INSTALL, and the answers" \
    || { fail "everything on this host: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
case "$(ls -l installer.tmpl 2>/dev/null)" in
-rw-------*) ok "installer.tmpl, which holds the password, is the owner's alone to read" ;;
*) fail "installer.tmpl is not mode 600: $(ls -l installer.tmpl 2>&1)" ;;
esac
shown "Install Maia Mailguard on this host now?" && shown "the maintenance jobs" && ! grep -q s3cret out err \
    && ok "the summary names the parts, and the password is shown nowhere" \
    || fail "the summary is not as expected, or the password is shown"

# 1b. The database server's own database and account are not Maia's: asked
#     again, where the installer makes them
answers '\n\nmysql\nmaia_mail\nroot\nmaia_app\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nyes\n'
[ "$status" = 0 ] && has 'DBNAME=maia_mail' && has 'DBUSER=maia_app' && shown "is the database server's own" \
    && ok "the server's own names, mysql and root, are asked for again" \
    || { fail "a database named mysql, or the account root (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }

# 2. "no" at the summary: nothing is written
answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nno\n'
[ "$status" != 0 ] && [ ! -e installer.tmpl ] && shown "nothing was installed, and nothing changed" \
    && ok "no at the summary: the installer is left, and installer.tmpl is not written" \
    || fail "no at the summary did not leave with nothing written (status $status)"

# 3. Enter alone is not a yes there, nor is anything else: it asks again,
#    and the end of the answers leaves
answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\n\nmaybe\n'
[ "$status" != 0 ] && [ ! -e installer.tmpl ] \
    && [ "$(grep -o 'yes or no:' err | wc -l)" -ge 3 ] \
    && ok "Enter, or another word, at the summary is not a yes: it asks again, and nothing is written" \
    || fail "Enter or another word at the summary was taken for an answer (status $status)"

# 3b. The database that rescue mode kept on this host, or left empty
#     (upgrade/rescue-db.sh): used with its login, and nothing is asked of
#     it. One whose login does not work any more is not. (DBI is a stand-in,
#     which lets one password in.)
mkdir -p dbi
cat >dbi/DBI.pm <<'PM'
package DBI;
our $errstr = 'Access denied';
sub import { }
sub connect { my ($class, $dsn, $user, $pass) = @_;
    return $dsn eq 'DBI:mysql:database=maia2;host=localhost;port=3307' && $user eq 'mu' && $pass eq q(o'k\\1) ? bless({}, $class) : undef }
sub disconnect { 1 }
# (Maia's table of domains, of one line: "@example.com local:")
sub err { return $ENV{DBI_BROKEN} ? 1 : 0 }
sub errstr { return $ENV{DBI_BROKEN} ? 'gone' : '' }
sub selectrow_arrayref { my ($d, $sql, $o, $domain) = @_;
    return undef if $ENV{DBI_BROKEN} || !open(my $f, '<', $ENV{DBI_ROUTE} // '/dev/null');
    my ($n, $t) = split ' ', (<$f> // ''); return defined $n && $n eq $domain ? [$t] : undef }
sub do { my ($d, $sql, $o, $t, $domain) = @_;
    open(my $f, '>', $ENV{DBI_ROUTE}) or return undef; print $f "$domain $t\n"; return 1 }
1;
PM
kept() { printf 'STATE=%s\nDBSERVER=localhost\nDBTYPE=mysql\nDBPORT=3307\nDBNAME=maia2\nDBUSER=mu\nMAIAPASS=%s\n' "$1" "$2" >record; }
with_kept="MAIA_RESCUE_RECORD=$work/record PERL5LIB=$work/dbi"
kept kept "o'k\\1"
answers '\n\nmx.example.com\n\n\n\nyes\n' "$with_kept"
[ "$status" = 0 ] && has 'PARTS=mx scan web cron' && ! has DB_INSTALL && has 'DB_KEPT=yes' && ! has 'DB_LOAD_TABLES=yes' \
    && has 'DBPORT=3307' && has 'DBNAME=maia2' && has 'DBUSER=mu' && grep -q -x -F "MAIAPASS=o'k\\1" installer.tmpl && has 'DELIVERY=local' \
    && shown "database is still on this host, as rescue mode left" && shown "Database: the one on this host, kept as it is" && ! shown "with the database elsewhere" \
    && ! grep -q FILTER_LEVEL installer.tmpl && ! shown "How mail is filtered" \
    && ok "the database that rescue mode kept is used, with the login it has, and nothing is asked of it" \
    || { fail "the database that rescue mode kept (status $status):"; grep -v MAIAPASS installer.tmpl 2>&1; tail -n 5 err; }
# (what that database has for the mail domain is offered first. It is asked
# with Perl, which a FreeBSD host before its first install has not: then it
# is as with one that cannot be read)
if command -v perl >/dev/null 2>&1; then
echo '@example.com smtp:[mail.example.org]:2525' >route
with_route="$with_kept DBI_ROUTE=$work/route"
answers '\n\nmx.example.com\n\n\n\n\nyes\n' "$with_route"
[ "$status" = 0 ] && has 'DELIVERY=server' && has 'NEXTHOP=mail.example.org:2525' && ! has 'DB_ROUTE=keep' && shown "it goes on to mail.example.org:2525 now" \
    && ok "where its mail goes by that database is offered first" || { fail "the kept database's way for the mail (status $status):"; grep -v MAIAPASS installer.tmpl 2>&1; tail -n 12 err; }
answers '\n\nmx.example.com\n\n\n1\nyes\n' "$with_route"
[ "$status" = 0 ] && has 'DELIVERY=local' && ! has 'DB_ROUTE=keep' && ok "and another answer can be given" || { fail "another answer than the kept database's (status $status):"; tail -n 5 err; }
answers '\n\nmx.example.com\n\n\n\nyes\n' "$with_route DBI_BROKEN=1"
[ "$status" = 0 ] && has 'DELIVERY=local' && has 'DB_ROUTE=keep' && ok "one that cannot be read keeps what it has" || { fail "a kept database that cannot be read (status $status):"; tail -n 5 err; }
# the installer's step after that (maia_domain_route, installer-lib.sh)
route() { # INSTALLER.TMPL'S LINES, WHAT THE TABLE HAS: what it says, and has then
    printf 'MAILDOMAIN=example.com\n%b' "$1" >installer.tmpl
    printf '%s\n' "$2" >route
    printf '$dsn = "DBI:mysql:database=maia2;host=localhost;port=3307"; $username = "mu"; $password = q(%s); 1;\n' "o'k\\1" >maia.conf
    ( UNATTENDED=1; . "./$os/scripts/installer-lib.sh"
      PERL5LIB=$work/dbi; DBI_ROUTE=$work/route; export PERL5LIB DBI_ROUTE
      maia_domain_route false ) >said 2>&1
    cat route
}
n='DELIVERY=server\nNEXTHOP=10.0.0.1:2525\n'
got="$(route "${n}DB_KEPT=yes\n" '@example.com local:')|$(route "${n}DB_KEPT=yes\nDB_ROUTE=keep\n" '@example.com local:')|$(route "$n" '@example.com local:')"
[ "$got" = "@example.com smtp:[10.0.0.1]:2525|@example.com local:|@example.com local:" ] && grep -q 'goes there, and not by smtp:\[10.0.0.1\]:2525' said \
    && ok "a database kept for this install gets the answer; one that other hosts use does not, and it is said" || { fail "the domain's way is '$got':"; cat said; }
got=$(route 'DELIVERY=server\nNEXTHOP=mail.example.org\n' '@example.com smtp:mail.example.org')
[ "$got" = "@example.com smtp:mail.example.org" ] && ! grep -q 'left as it is' said && ok "one that is the same but for its writing is as it was" || { fail "the same way, written otherwise: $got"; cat said; }
else
    answers '\n\nmx.example.com\n\n\n\nyes\n' "$with_kept"
    [ "$status" = 0 ] && has 'DELIVERY=local' && has 'DB_ROUTE=keep' && ! grep -q perl err && ok "without Perl, where its mail goes stays as it is" || { fail "a kept database without Perl (status $status):"; tail -n 5 err; }
fi
rm -f installer.tmpl route maia.conf
rm -f record
printf 'DB_KEPT=yes\nDBSERVER=localhost\nDBTYPE=mysql\nDBPORT=3307\nDBNAME=maia2\nDBUSER=mu\nMAIAPASS=%s\n' "o'k\\1" >kept.tmpl
( answers() { cp kept.tmpl installer.tmpl
      printf '%b' "$1" | env MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 $2 sh "./$os/scripts/get-info.sh" >out 2>err; status=$?; }
  answers '\n\nmx.example.com\n\n\n\nyes\n' "$with_kept"
  [ "$status" = 0 ] && has 'DB_KEPT=yes' && has 'DBNAME=maia2' ) \
    && ok "an install that stopped after that finds it in installer.tmpl" || fail "installer.tmpl's DB_KEPT is not taken up again"
kept empty "o'k\\1"
answers '\n\nmx.example.com\n\n\n\n\nyes\n' "$with_kept"
[ "$status" = 0 ] && has 'DB_KEPT=yes' && has 'DB_LOAD_TABLES=yes' && ! has DB_INSTALL && shown "Rescue mode left an empty database" \
    && ok "one that it left empty gets Maia's tables" || { fail "an empty database of rescue mode's (status $status):"; tail -n 5 err; }
kept kept another
# (without Perl it cannot be tried, and is taken as rescue mode left it: a
# FreeBSD host before its first install has none)
if ! command -v perl >/dev/null 2>&1; then
    answers '\n\nmx.example.com\n\n\n\nyes\n' "$with_kept"
    [ "$status" = 0 ] && has 'DB_KEPT=yes' && ! grep -q 'perl' err \
        && ok "without Perl, its login is not tried: the install finds out" || { fail "a kept database without Perl (status $status):"; tail -n 5 err; }
else
answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nyes\n' "$with_kept"
[ "$status" = 0 ] && has DB_INSTALL && has 'DBNAME=maia' && ! has 'DB_KEPT=yes' \
    && ok "one whose login does not work any more is not used: the questions are asked" || { fail "a kept database whose login fails (status $status):"; tail -n 5 err; }
fi

# 4. A new Maia Mailguard on a database server there is already:
#    PostgreSQL, on a port of its own, mail on to another server. (OpenBSD's
#    Postfix package cannot use PostgreSQL, up to 3.11.8v0: that is said
#    first, and Enter leaves; not where there is a newer one. A pkg_info of
#    the test's says which there is.)
mkdir -p "$work/pkgs"
cat >"$work/pkgs/pkg_info" <<'PKG'
#!/bin/sh
[ "$1 $2" = "-Q postfix" ] && cat "$(dirname "$0")/list"
exit 0
PKG
chmod 755 "$work/pkgs/pkg_info"
packages() { for _v in "$@"; do printf 'postfix-%s\npostfix-%s-ldap\npostfix-%s-mysql\npostfix-%s-pgsql\npostfix-%s-sasl2-pgsql\n' "$_v" "$_v" "$_v" "$_v" "$_v"; done >"$work/pkgs/list"; }
_path=$PATH
PATH=$work/pkgs:$PATH
packages 3.11.7p0v0 3.11.8v0 3.5.29
if [ "$os" = openbsd ]; then _on='2\n'; else _on=; fi
answers "1\\n2\\ndb.example.com\\n2\\n5433\\nmaiadb\\nmaiauser\\npw1\\nmx.example.com\\nwww.example.com\\n${_on}example.org\\n2\\nmail.example.org:2525\\n4\\nyes\\n"
[ "$status" = 0 ] && has 'PARTS=mx scan web cron' && ! has DB_INSTALL && has 'DB_LOAD_TABLES=yes' \
    && has 'DBSERVER=db.example.com' && has 'DBTYPE=pgsql' && has 'DBPORT=5433' && has 'DBNAME=maiadb' \
    && has 'DBUSER=maiauser' && has 'WEBSRV=www.example.com' && has 'MAILDOMAIN=example.org' \
    && has 'DELIVERY=server' && has 'NEXTHOP=mail.example.org:2525' && has 'FILTER_LEVEL=high' \
    && ok "everything but the database: no DB_INSTALL, its tables loaded if empty, the server as answered" \
    || { fail "everything but the database: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
if [ "$os" = openbsd ]; then
    answers '1\n2\ndb.example.com\n2\n5433\nmaiadb\nmaiauser\npw1\nmx.example.com\nwww.example.com\n\n'
    [ "$status" != 0 ] && [ ! -e installer.tmpl ] && shown "PostgreSQL does not work for a mail server on OpenBSD" \
        && ok "a mail server with PostgreSQL on OpenBSD: it is said, and Enter leaves" || { fail "a mail server with PostgreSQL on OpenBSD (status $status):"; tail -n 8 err; }
    packages 3.11.7p0v0 3.11.8p0v0 3.5.29
    answers "1\\n2\\ndb.example.com\\n2\\n5433\\nmaiadb\\nmaiauser\\npw1\\nmx.example.com\\nwww.example.com\\nexample.org\\n2\\nmail.example.org:2525\\n4\\nyes\\n"
    [ "$status" = 0 ] && has 'DBTYPE=pgsql' && has 'MAILDOMAIN=example.org' && ! shown "PostgreSQL does not work" \
        && ok "with a Postfix package that is mended, nothing is said of it" || { fail "PostgreSQL on OpenBSD with a mended package (status $status):"; tail -n 8 err; }
else
    ! shown "PostgreSQL does not work" && ok "PostgreSQL is not warned of here" || fail "PostgreSQL is warned of here"
fi
# (which of OpenBSD's packages is mended, by its version: the newest that has
# the lookups in PostgreSQL and no more; no answer is a no)
got=
for _l in "3.11.8v0" "3.11.7p0v0 3.11.8v0 3.5.29" "3.11.8v0 3.11.8p0v0" "3.11.8p1v0" "3.11.9v0 3.11.8v0" "3.11.10v0" "3.12.0v0" "4.0v0" "3.5.29" ""; do
    # shellcheck disable=SC2086
    packages $_l
    if ( cd "$tree" && . "./$os/scripts/installer-lib.sh" && [ ! -f /usr/local/libexec/postfix/proxymap ] && postfix_pgsql_ok ) >/dev/null 2>&1; then got="${got}1"; else got="${got}0"; fi
done
if [ -f /usr/local/libexec/postfix/proxymap ] && [ "$os" = openbsd ]; then echo "skip - which Postfix package is mended: one is installed here"
else [ "$got" = 0011111100 ] && ok "OpenBSD's Postfix package can use PostgreSQL from 3.11.8p0 on" || fail "OpenBSD's Postfix packages, by version: $got, not 0011111100"; fi
PATH=$_path

# 5. Joining, with the mail server, the scanner and the web interface: the
#    database is the other hosts', and has its tables; no database and no
#    maintenance jobs here. Mailboxes here with the database elsewhere are
#    warned of, refused, and the question comes again.
answers '2\n3\n\ndb.example.com\n\n\n\n\npw1\nmx2.example.com\n\n\n1\nn\n3\nyes\n'
[ "$status" = 0 ] && has 'PARTS=mx scan web' && ! has DB_INSTALL && ! has 'DB_LOAD_TABLES=yes' \
    && has 'DBSERVER=db.example.com' && ! grep -q '^DBPORT=' installer.tmpl && has 'DELIVERY=none' \
    && shown "every Maia host that uses this database" && shown "Maintenance jobs: not on this host" \
    && shown "A Maia Mailguard that works already has that host" \
    && ok "joining: mx, scan and web alone, the database left as it is, and the warning about mailboxes here" \
    || { fail "joining: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }

# 6. Joining as one more mail server (the first choice), and with the web
#    interface alone; a new Maia Mailguard on several hosts: the mail server
#    and scanner, whose web interface is another host's and has to be named,
#    and the web interface, with the maintenance jobs
answers '2\n\n\ndb.example.com\n\n\n\n\npw1\nmx2.example.com\n\nwww.example.com\n\n2\nmail.example.com\nyes\n'
[ "$status" = 0 ] && has 'PARTS=mx scan' && ! has DB_INSTALL && ! has 'DB_LOAD_TABLES=yes' \
    && has 'WEBSRV=www.example.com' && has 'DELIVERY=server' && shown "The web interface is on another host" \
    && shown "Web interface: on another host, http://www.example.com/maia/" \
    && ok "joining as one more mail server: mx and scan, and the web interface's name is asked for" \
    || { fail "joining as a mail server: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '2\n2\n\ndb.example.com\n\n\n\n\npw1\nweb.example.com\n\nyes\n'
[ "$status" = 0 ] && has 'PARTS=web' && ! has DB_INSTALL && ! grep -q -e '^DELIVERY=' -e '^MAILDOMAIN=' installer.tmpl \
    && has 'WEBSRV=web.example.com' && ! has 'DB_LOAD_TABLES=yes' \
    && ok "joining with the web interface alone: PARTS=web, and nothing is asked about mail" \
    || { fail "the web interface alone: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '1\n3\n\ndb.example.com\n\n\n\n\npw1\nmx.example.com\nwww.example.com\n\n3\nyes\n'
[ "$status" = 0 ] && has 'PARTS=mx scan' && has 'DB_LOAD_TABLES=yes' && ! has DB_INSTALL \
    && ok "a new Maia Mailguard's mail server and scanner: mx and scan, and an empty database gets its tables" \
    || { fail "a new mail server and scanner: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '1\n4\n\ndb.example.com\n\n\n\n\npw1\nweb.example.com\n\nyes\n'
[ "$status" = 0 ] && has 'PARTS=web cron' && has 'DB_LOAD_TABLES=yes' && ! has DB_INSTALL \
    && shown "Maintenance jobs: this host runs them, from cron" \
    && ok "a new Maia Mailguard's web interface: web, with the maintenance jobs unless answered no" \
    || { fail "a new web interface: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }

# 6b. The maintenance jobs, which one host only runs: asked for a host of
#     several, not where everything is on this host. A new web interface
#     without them does not load Maia's tables; a host that joins takes
#     them over only when answered yes; a new mail server can have them.
answers '1\n4\nn\ndb.example.com\n\n\n\n\npw1\nweb.example.com\n\nyes\n'
[ "$status" = 0 ] && has 'PARTS=web' && ! has 'DB_LOAD_TABLES=yes' \
    && shown "tables are loaded by the first host with the mail server or the" \
    && ok "a new web interface, answered no: PARTS=web, and the tables are another host's to load" \
    || { fail "a new web interface without the jobs: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '2\n2\ny\ndb.example.com\n\n\n\n\npw1\nweb.example.com\n\nyes\n'
[ "$status" = 0 ] && has 'PARTS=web cron' && ! has 'DB_LOAD_TABLES=yes' \
    && ok "joining with the web interface, the jobs moved here: PARTS=web cron" \
    || { fail "joining with the jobs: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '1\n3\ny\ndb.example.com\n\n\n\n\npw1\nmx.example.com\nwww.example.com\n\n3\nyes\n'
[ "$status" = 0 ] && has 'PARTS=mx scan cron' \
    && ok "a new mail server and scanner, answered yes: PARTS=mx scan cron" \
    || { fail "a new mail server with the jobs: installer.tmpl is not as answered (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nyes\n'
[ "$status" = 0 ] && ! grep -q '^The maintenance jobs$' err && has 'PARTS=database mx scan web cron' \
    && ok "with everything on this host, the maintenance jobs are its own, unasked" \
    || fail "with everything on this host, the maintenance jobs are asked about, or not its own"

# 7. Answers that cannot be used are asked again: two passwords that
#    differ, a host's name with a space, one without a domain
answers '\n\n\n\npw1\npw2\npw3\npw3\nbad name\nmx\nmx.example.com\n\n\n\n\nyes\n'
[ "$status" = 0 ] && has 'MAIAPASS=pw3' && has 'FQDN=mx.example.com' \
    && shown "The two passwords differ" && shown "is not a host's name or address" && shown "has no domain" \
    && ok "passwords that differ and names that cannot be used are said, and asked again" \
    || { fail "answers that cannot be used were not asked again (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }

# 8. No program for menus is named with its package only when the terminal
#    could show them: answers on standard input are plain text without a word
shown "No program for menus" && fail "with answers on standard input, it speaks of menus" \
    || ok "with answers on standard input, the questions are plain text, and menus are not spoken of"

# 9. tmpl_check, for an installer.tmpl written by hand: what PARTS can be
check() {
    printf '%b' "$1" >installer.tmpl
    (MAIA_INSTALL_UNATTENDED=1; . "./$os/scripts/installer-lib.sh"; tmpl_check) >out 2>&1
}
check 'DBSERVER=localhost\nDB_INSTALL\n' && ok "no PARTS line: as before" || fail "an installer.tmpl without PARTS is refused"
check 'PARTS=database mx scan web cron\nDB_INSTALL\n' && ok "PARTS with all five parts, and DB_INSTALL" \
    || fail "PARTS with all five parts is refused: $(cat out)"
check 'PARTS=mx scan web\n' && ok "PARTS without the database, and no DB_INSTALL" || fail "PARTS=mx scan web is refused: $(cat out)"
check 'PARTS=web\n' && ok "PARTS=web, the web interface alone" || fail "PARTS=web is refused: $(cat out)"
check 'PARTS=mx scan\n' && ok "PARTS=mx scan, the mail server and its scanner alone" || fail "PARTS=mx scan is refused: $(cat out)"
check 'PARTS=web cron\n' && ok "PARTS=web cron" || fail "PARTS=web cron is refused: $(cat out)"
check 'PARTS=mx scan web dns\n' && fail "a part that is none is taken" || ok "a part that is none is refused"
check 'PARTS=mx web\n' && fail "mx without scan is taken" || ok "mx without scan is refused: they go together"
check 'PARTS=cron\n' && fail "cron alone is taken" || ok "cron alone is refused: neither the mail server nor the web interface"
check 'PARTS=database mx scan web\n' && fail "PARTS with database and no DB_INSTALL is taken" \
    || ok "PARTS with database and no DB_INSTALL is refused"
check 'PARTS=database mx scan\nDB_INSTALL\n' && fail "the database on a host without the web interface is taken" \
    || ok "the database on a host without every part is refused"
check 'FILTER_LEVEL=low\n' && ! check 'FILTER_LEVEL=strict\n' && grep -q 'it can be off, low, medium or high' out && ok "FILTER_LEVEL is one of the four levels" \
    || fail "FILTER_LEVEL: $(cat out)"
check 'PARTS=mx scan web\nDB_INSTALL\n' && fail "DB_INSTALL with no database in PARTS is taken" \
    || ok "DB_INSTALL with no database in PARTS is refused"

# 10. has_part, without a PARTS line: the host the installers always set up,
#     with the database and the maintenance jobs when it has DB_INSTALL
parts_of() {
    printf '%b' "$1" >installer.tmpl
    (MAIA_INSTALL_UNATTENDED=1; . "./$os/scripts/installer-lib.sh"
     for part in database mx scan web cron; do has_part "$part" && printf '%s ' "$part"; done
     wants_scripts && printf 'scripts')
}
[ "$(parts_of 'DBSERVER=localhost\nDB_INSTALL\n')" = "database mx scan web cron scripts" ] \
    && ok "no PARTS line, with DB_INSTALL: every part, the maintenance jobs too" \
    || fail "no PARTS line, with DB_INSTALL: $(parts_of 'DBSERVER=localhost\nDB_INSTALL\n')"
[ "$(parts_of 'DBSERVER=db.example.com\n')" = "mx scan web scripts" ] \
    && ok "no PARTS line, the database elsewhere: mx, scan and web, and no maintenance jobs" \
    || fail "no PARTS line, the database elsewhere: $(parts_of 'DBSERVER=db.example.com\n')"
[ "$(parts_of 'PARTS=web cron\n')" = "web cron scripts" ] && [ "$(parts_of 'PARTS=web\n')" = "web " ] \
    && ok "PARTS=web cron has Maia's scripts; PARTS=web has not" \
    || fail "PARTS=web cron: $(parts_of 'PARTS=web cron\n'); PARTS=web: $(parts_of 'PARTS=web\n')"

# 11. to 13. need python3, for a terminal of the test's own.
#
# 11. On a terminal that could show menus, with no program for them
#     (MAIA_INSTALL_MENUS=none: as if there were none), frontend/menus.sh
#     says so between lines of stars, in colour unless NO_COLOR is set, and
#     offers to install the package. Its status says how the questions come
#     from there on. Needs python3, for a terminal of the test's own.
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
esc=$(printf '\033')
if [ -z "$python" ]; then
    echo "skip - the offer of menus on a terminal: python3 is not here"
else
    cd "$tree" || exit 2
    typed() { "$python" tests/on-terminal.py "$1" "$2" >"$work/out" 2>&1; status=$?; }
    case "$os" in
    freebsd)
        # (bsddialog is the base system's: no package to offer)
        typed "" "MAIA_INSTALL_MENUS=none sh frontend/menus.sh"
        [ "$status" = 3 ] && grep -q "part of FreeBSD's base system" "$work/out" && grep -q -F '***' "$work/out" \
            && ok "FreeBSD without bsddialog: said between stars, and the questions come as plain text" \
            || { fail "FreeBSD without bsddialog (status $status):"; cat "$work/out"; }
        ;;
    *)
        typed "2" "MAIA_INSTALL_MENUS=none sh frontend/menus.sh"
        [ "$status" = 3 ] && grep -q -F '************' "$work/out" && grep -q 'For menus:' "$work/out" \
            && grep -q 'Install .* now, and go on with menus' "$work/out" && grep -q "$esc\[1;33m" "$work/out" \
            && ok "no program for menus: said between stars and in colour, with the offer; plain text is status 3" \
            || { fail "the offer of menus, answered plain text (status $status):"; cat -v "$work/out"; }
        typed "2" "NO_COLOR=1 MAIA_INSTALL_MENUS=none sh frontend/menus.sh"
        [ "$status" = 3 ] && grep -q -F '************' "$work/out" && ! grep -q "$esc" "$work/out" \
            && ok "with NO_COLOR, the stars and no colour" || { fail "NO_COLOR (status $status):"; cat -v "$work/out"; }
        typed "3" "MAIA_INSTALL_MENUS=none sh frontend/menus.sh"
        [ "$status" = 1 ] && grep -q 'nothing was installed, and nothing changed' "$work/out" \
            && ok "answered leave: the installer is left, status 1" \
            || { fail "the offer of menus, answered leave (status $status):"; cat -v "$work/out"; }
        typed "x|2" "MAIA_INSTALL_MENUS=none sh frontend/menus.sh"
        [ "$status" = 3 ] && grep -q 'Please give one of the numbers' "$work/out" \
            && ok "another answer is asked again" || { fail "another answer (status $status):"; cat -v "$work/out"; }
        # the installer's side of it (menus_offer): plain text from there on
        typed "2" "MAIA_INSTALL_UNATTENDED=0 MAIA_INSTALL_MENUS=none sh -c '. ./$os/scripts/installer-lib.sh; menus_offer; echo plain=\${MAIA_INSTALL_PLAIN:-0}'"
        grep -q '^plain=1' "$work/out" && ok "answered plain text: the installer asks as plain text from there on" \
            || { fail "menus_offer, answered plain text:"; cat -v "$work/out"; }
        typed "" "MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_MENUS=none sh -c '. ./$os/scripts/installer-lib.sh; menus_offer; echo done'"
        grep -q '^done' "$work/out" && ! grep -q -F '***' "$work/out" && ok "an unattended install is not offered menus" \
            || { fail "menus_offer, unattended:"; cat -v "$work/out"; }
        ;;
    esac
    # answered install, on Debian and Ubuntu, with an apt-get of the test's
    # that brings a whiptail: status 4, and the package's name for the
    # installer's last word if it is left
    if [ "$os" = linux ] && grep -q -i -e debian -e ubuntu /etc/os-release 2>/dev/null; then
        mkdir -p "$work/bin"
        printf '#!/bin/sh\necho "apt-get $*" >"%s/apt-get.ran"\nprintf "#!/bin/sh\\nexit 0\\n" >"%s/bin/whiptail"\nchmod 755 "%s/bin/whiptail"\n' \
            "$work" "$work" "$work" >"$work/bin/apt-get"
        chmod 755 "$work/bin/apt-get"
        typed "1" "PATH=$work/bin:\$PATH MAIA_INSTALL_UNATTENDED=0 MAIA_INSTALL_MENUS=none sh -c '. ./$os/scripts/installer-lib.sh; menus_offer; echo added=\${MAIA_INSTALL_MENUS_ADDED:-} plain=\${MAIA_INSTALL_PLAIN:-0} menus=\${MAIA_INSTALL_MENUS:-any}'"
        grep -q '^added=whiptail plain=0 menus=any' "$work/out" && grep -q 'install -y whiptail' "$work/apt-get.ran" 2>/dev/null \
            && grep -q 'the questions come as menus' "$work/out" \
            && ok "answered install: the package is installed, and the questions come as menus" \
            || { fail "the offer of menus, answered install:"; cat -v "$work/out"; cat "$work/apt-get.ran" 2>&1; }
        rm -f "$work/bin/whiptail"
        printf '#!/bin/sh\nexit 1\n' >"$work/bin/apt-get"
        typed "1" "PATH=$work/bin:\$PATH MAIA_INSTALL_UNATTENDED=0 MAIA_INSTALL_MENUS=none sh -c '. ./$os/scripts/installer-lib.sh; menus_offer; echo added=\${MAIA_INSTALL_MENUS_ADDED:-} plain=\${MAIA_INSTALL_PLAIN:-0}'"
        grep -q '^added= plain=1' "$work/out" && grep -q 'could not be installed' "$work/out" \
            && ok "a package that cannot be installed: said, and the questions come as plain text" \
            || { fail "the offer of menus, the install failing:"; cat -v "$work/out"; }
    fi
    # with the answers on standard input, nothing is offered
    MAIA_INSTALL_MENUS=none sh frontend/menus.sh </dev/null >"$work/out" 2>&1
    [ "$?" = 0 ] && [ ! -s "$work/out" ] && ok "with the answers on standard input, menus are not offered" \
        || { fail "frontend/menus.sh without a terminal:"; cat "$work/out"; }

    # 11b. NetBSD, where the workflow asks for it (MAIA_TEST_MENUS_INSTALL=1,
    #      as root, on a host to throw away): the offer answered with
    #      install, for real. pkgin installs p5-Curses-UI, and the questions
    #      come as menus, which 13. then tests.
    if [ "$os" = netbsd ] && [ "${MAIA_TEST_MENUS_INSTALL:-0}" = 1 ]; then
        if perl -MCurses::UI -e 1 2>/dev/null || /usr/pkg/bin/perl -MCurses::UI -e 1 2>/dev/null \
            || command -v dialog >/dev/null 2>&1; then
            echo "skip - the offer answered with install: this host has a program for menus already"
        else
            ON_TERMINAL_SECONDS=1200 "$python" tests/on-terminal.py "1" \
                "MAIA_INSTALL_UNATTENDED=0 sh -c '. ./$os/scripts/installer-lib.sh; menus_offer; echo added=\${MAIA_INSTALL_MENUS_ADDED:-} plain=\${MAIA_INSTALL_PLAIN:-0}'" \
                >"$work/out" 2>&1
            grep -q '^added=p5-Curses-UI plain=0' "$work/out" && grep -q 'pkgin install p5-Curses-UI' "$work/out" \
                && grep -q 'the questions come as menus' "$work/out" && /usr/pkg/bin/perl -MCurses::UI -e 1 \
                && ok "NetBSD: the offer installs p5-Curses-UI with pkgin, and the questions come as menus" \
                || { fail "NetBSD, the offer answered with install:"; cat -v "$work/out"; }
        fi
    fi

    # 12. A password is shown as stars while it is typed, and nowhere as
    #     itself: as plain text, a star for each character, of which
    #     Backspace takes one back, and the letters an arrow key sends are no
    #     part of it; and with every program for menus that is here.
    #     keyed KEYS COMMAND types single keys ("|" between what is typed
    #     together); ask-secret.sh is the question, whose answer goes to a
    #     file.
    keyed() { "$python" tests/on-terminal.py "keys:$1" "$2" >"$work/out" 2>&1; status=$?; }
    cat >"$work/ask-secret.sh" <<ASK
. ./frontend/ui.sh
p=\$(ui_input 'The account' 'Its secret word.' '' secret) || { echo status=1; stty -a; exit 1; }
printf %s "\$p" >'$work/typed'
ASK
    stars_in() { tr -c -d '*' <"$1" | wc -c | tr -d ' '; }
    rm -f "$work/typed"
    keyed 'pa|ss|x|\x7f|\e[A|!|\r' "MAIA_INSTALL_PLAIN=1 sh '$work/ask-secret.sh'"
    [ "$(cat "$work/typed" 2>/dev/null)" = 'pass!' ] && [ "$(stars_in "$work/out")" = 6 ] \
        && grep -q "$(printf '\b \b')" "$work/out" && ! grep -q -e pass -e 'ss' "$work/out" \
        && ok "as plain text, a password is typed as stars: Backspace takes one back, an arrow key is no part of it" \
        || { fail "a password as plain text (status $status, typed '$(cat "$work/typed" 2>&1)', $(stars_in "$work/out") stars):"; cat -v "$work/out"; }
    keyed '\x04' "MAIA_INSTALL_PLAIN=1 sh '$work/ask-secret.sh'"
    grep -q '^status=1' "$work/out" && grep -q -w 'icanon' "$work/out" && ! grep -q -e '-icanon' -e '-echo ' "$work/out" \
        && ok "Ctrl-D leaves the question, and the terminal is as it was" \
        || { fail "a password as plain text, left with Ctrl-D:"; cat -v "$work/out"; }
    cui_perl=
    for perl in perl /usr/pkg/bin/perl; do
        "$perl" -MCurses::UI -e 1 2>/dev/null && { cui_perl=$perl; break; }
    done
    for prog in bsddialog whiptail dialog cui; do
        case "$os:$prog" in
        linux:bsddialog) continue ;;
        *:cui) [ -n "$cui_perl" ] || continue ;;
        *) command -v "$prog" >/dev/null 2>&1 || continue ;;
        esac
        rm -f "$work/typed"
        keyed 'pa|ss|x|\x7f|\r' "MAIA_INSTALL_MENUS=$prog sh '$work/ask-secret.sh'"
        [ "$(cat "$work/typed" 2>/dev/null)" = pass ] && [ "$(stars_in "$work/out")" -ge 5 ] && ! grep -q pass "$work/out" \
            && ok "$prog shows a password as stars, and gives what was typed" \
            || { fail "a password with $prog (status $status, typed '$(cat "$work/typed" 2>&1)', $(stars_in "$work/out") stars):"; cat -v "$work/out"; }
    done

    # 13. frontend/cui.pl, the boxes drawn with Curses::UI (NetBSD's program
    #     for menus), where that Perl module is here: the answers and the
    #     status of each box, the keys, and the whole of the questions.
    if [ -z "$cui_perl" ]; then
        echo "skip - frontend/cui.pl: the Perl module Curses::UI is not here"
    else
        # box KEYS ARGS: one box; its answer in $answer, its status in $status
        box() {
            _keys=$1
            shift
            rm -f "$work/answer"
            "$python" tests/on-terminal.py "keys:$_keys" "$cui_perl frontend/cui.pl --backtitle Test $* 3>'$work/answer' 2>>'$work/perl-said'" >"$work/out" 2>&1
            status=$?
            answer=$(cat "$work/answer" 2>/dev/null)
        }
        : >"$work/perl-said"
        menu="--title Pick --default-item two --menu 'One of three.' 12 74 3 one 'The first' two 'The second' three 'The third'"
        box '\r' "$menu"
        [ "$status:$answer" = 0:two ] && grep -q 'The second' "$work/out" && ! grep -q -w two "$work/out" \
            && ok "cui.pl, a menu: Enter takes the line it opens on, and the tags are not shown" \
            || { fail "cui.pl, a menu answered with Enter (status $status, answer '$answer'):"; cat -v "$work/out"; }
        box 'j|\r' "$menu"; _a=$answer
        box 'k|\r' "$menu"; _b=$answer
        box '\e[B|\r' "$menu"; _c=$answer
        box '\t|\r' "$menu"
        [ "$_a:$_b:$_c:$status:$answer" = three:one:three:0:two ] \
            && ok "cui.pl, a menu: down and up move the choice, also as an arrow key's letters; OK takes it" \
            || fail "cui.pl, a menu's keys: down '$_a', up '$_b', the down arrow's letters '$_c', OK '$answer' (status $status)"
        box '\t|\t|\r' "$menu"; _s=$status
        box '\e' "$menu"
        [ "$_s:$status:$answer" = 1:255: ] && ok "cui.pl, a menu: Cancel is status 1 and Esc 255, with no answer" \
            || fail "cui.pl, a menu left: Cancel gave status $_s, Esc $status, answer '$answer'"
        box '\r' "--title Name --inputbox 'A name.' 8 74 maia"; _a=$answer
        box '_db|\r' "--title Name --inputbox 'A name.' 8 74 maia"; _b=$answer
        box '\x15|other\r' "--title Name --inputbox 'A name.' 8 74 maia"
        [ "$_a:$_b:$status:$answer" = maia:maia_db:0:other ] \
            && ok "cui.pl, a field: Enter keeps what is offered, typing adds to it, Ctrl-U clears it; text that comes with its Enter is taken" \
            || fail "cui.pl, a field: Enter '$_a', typed '$_b', cleared and pasted '$answer' (status $status)"
        box '\r' "--title Sure --yesno 'Yes or no?' 8 74"; _a=$status
        box '\r' "--title Sure --defaultno --yesno 'Yes or no?' 8 74"; _b=$status
        box '\t|\r' "--title Sure --defaultno --yesno 'Yes or no?' 8 74"; _c=$status
        box '\r' "--title Note --msgbox 'Read this.' 8 74"
        [ "$_a:$_b:$_c:$status" = 0:1:0:0 ] && ok "cui.pl, yes or no: status 0 and 1, and --defaultno opens on No; a note is status 0" \
            || fail "cui.pl, yes or no: yes gave $_a, --defaultno $_b, and moved to Yes $_c; a note $status"
        # a text taller than the terminal scrolls, and says so
        _long=$(i=0; while [ "$i" -lt 40 ]; do i=$((i + 1)); echo "Line $i of a long text."; done)
        box '\e[6~|\e[6~|\r' "--title Long --msgbox '$_long' 21 74"
        [ "$status" = 0 ] && grep -q 'more: Page Down' "$work/out" && grep -q 'Line 40 of' "$work/out" && grep -q 'the end' "$work/out" \
            && ok "cui.pl, a text taller than the terminal: Page Down goes through it to its end" \
            || { fail "cui.pl, a tall text (status $status):"; cat -v "$work/out"; }
        [ ! -s "$work/perl-said" ] && ok "cui.pl, through all of these: Perl had nothing to say (no warnings)" \
            || { fail "cui.pl: Perl said, on standard error:"; cat "$work/perl-said"; }
        "$cui_perl" frontend/cui.pl --title x --nosuchbox y 8 74 >"$work/out" 2>&1 3>&1
        [ "$?" = 2 ] && grep -q 'unknown argument' "$work/out" && ok "cui.pl, arguments it cannot use: said, status 2" \
            || { fail "cui.pl with an unknown argument:"; cat "$work/out"; }
        # the questions themselves, with these boxes: a new Maia Mailguard,
        # everything on this host, as in 1.
        ( cd "$work" && rm -f installer.tmpl && "$python" "$tree/tests/on-terminal.py" \
            'keys:\r|\r|\r|\r|\r|\r|s3cret|\r|s3cret|\r|\x15|mx.example.com|\r|\r|\r|\r|\r|\t|\r' \
            "MAIA_INSTALL_MENUS=cui MAIA_INSTALL_UNATTENDED=0 sh ./$os/scripts/get-info.sh" >out 2>&1 )
        ( cd "$work" && has 'PARTS=database mx scan web cron' && has DB_INSTALL && has 'FQDN=mx.example.com' \
            && has 'MAIAPASS=s3cret' && has 'MAILDOMAIN=example.com' && ! grep -q s3cret out ) \
            && ok "the questions, asked with cui.pl: installer.tmpl is as answered, and the password is shown nowhere" \
            || { fail "the questions with cui.pl:"; cat "$work/installer.tmpl" 2>&1; tail -c 1500 "$work/out" | cat -v; }
    fi
    cd "$work" || exit 2
fi

# 15. is below, after 14.: it needs no terminal of its own for most of it.

# 14. The options, of ./install and of an installer run by itself
#     (frontend/options.sh): the help, which shows nothing else and changes
#     nothing; an option that cannot be used stops before anything is done;
#     and the options that are settings set what their environment variables
#     do.
cd "$tree" || exit 2
this=$(sh ./install -n 2>/dev/null | sed -n 's/^  sh \(installers\/.*\)$/\1/p')
sh ./install --help >"$work/help" 2>&1
status=$?
# (one page, which has what there is to do, and the topics)
_missing=
for o in "--check " --mail= --rescue "--import you" --import-save --import-db --cron --sa-add-channel= --show-roles; do
    grep -q -e "./install.* $o" "$work/help" || _missing="$_missing $o"
done
[ "$status" = 0 ] && head -n 1 "$work/help" | grep -q '^usage: ./install' && [ -z "$_missing" ] && [ "$(grep -c '' "$work/help")" -le 45 ] \
    && ok "./install --help is one page, with all there is to do" \
    || { fail "./install --help (status $status, without$_missing):"; cat "$work/help"; }
topics=$(sed -n 's/^= //p' frontend/help.txt | grep -v -x main)
[ "$(sed -n '/--help TOPIC/,$p' "$work/help" | sed -n 's/^  \([a-z]*\) .*/\1/p' | sort)" = "$(echo "$topics all" | tr ' ' '\n' | sort)" ] \
    && ok "and it names each topic there is" || { fail "the topics, $topics, and what --help names:"; cat "$work/help"; }
sh ./install --help all >"$work/help-all" 2>&1
_missing=
for o in $(sed -n '/^options_read()/,/^}/p' frontend/options.sh | sed -n 's/^        \(-.*\))\( .*\)*$/\1/p' | sed 's/[=*?|]/ /g'); do
    case "$o" in --no-colour | --showroles) continue ;; esac
    grep -q -e "$o" "$work/help-all" || _missing="$_missing $o"
done
[ -z "$_missing" ] && ok "--help all has every option that can be used" || fail "--help all does not have$_missing"
_long=$(awk 'length($0) > 79' "$work/help-all")
[ -z "$_long" ] && ok "in lines that fit on 80 columns" || fail "too long in the help: $_long"
sh ./install --help rescue >"$work/help-rescue" 2>&1
sh ./install --help cron >"$work/help-cron" 2>&1
grep -q 'the word "rescue" is typed' "$work/help-rescue" && ! grep -q -e '--cron' "$work/help-rescue" && grep -q 'ONE host' "$work/help-cron" \
    && ok "--help rescue and --help cron say what those do, and no more" || { fail "the topics:"; cat "$work/help-rescue" "$work/help-cron"; }
_other=
for o in --help=rescue "--help --rescue" "-h rescue" "--rescue --help" "--unattended --rescue -h" "--text --help rescue --check"; do
    sh ./install $o >"$work/out" 2>&1
    cmp -s "$work/help-rescue" "$work/out" || _other="$_other '$o'"
done
[ -z "$_other" ] && ok "a topic can be named as its option is, before --help or after it" || fail "not the topic rescue:$_other"
sh ./install --help --import >"$work/out" 2>&1
[ $? = 0 ] && grep -q '^--import-save FOLDER' "$work/out" && ok "--help --import asks for no old host" || { fail "--help --import:"; cat "$work/out"; }
sh ./install --help resque >"$work/out" 2>&1
[ $? = 2 ] && grep -q "no topic 'resque'. It has: options check rescue import cron rules all\$" "$work/out" && ok "a topic there is not: it says which there are" \
    || { fail "--help resque:"; cat "$work/out"; }
sh ./install --check --mail=joe >"$work/out" 2>&1
[ $? = 2 ] && grep -q './install --help check$' "$work/out" && ok "an option used wrongly names its topic" || { fail "--mail=joe:"; cat "$work/out"; }
sh ./install -h >"$work/help-h" 2>&1
cmp -s "$work/help" "$work/help-h" && ok "-h is --help" || fail "./install -h does not show what --help shows"
if [ -n "$this" ]; then
    case "$(head -n 1 "$this")" in *bash*) run=bash ;; *) run=sh ;; esac
    $run "$this" --help >"$work/help-installer" 2>&1
    cmp -s "$work/help" "$work/help-installer" && ok "$this --help shows the same, and nothing else" \
        || { fail "$this --help differs from ./install --help:"; head -n 5 "$work/help-installer"; }
    $run "$this" --help rescue >"$work/help-installer" 2>&1
    cmp -s "$work/help-rescue" "$work/help-installer" && ok "and its topics" || { fail "$this --help rescue:"; head -n 5 "$work/help-installer"; }
    $run "$this" --no-such-option >"$work/out" 2>&1
    status=$?
    [ "$status" = 2 ] && grep -q 'unknown option: --no-such-option' "$work/out" && ! grep -q '==>' "$work/out" \
        && ok "$this with an option it does not know stops at once, status 2" \
        || { fail "$this --no-such-option (status $status):"; cat "$work/out"; }
    $run "$this" -n >"$work/out" 2>&1
    [ "$?" = 2 ] && grep -q "is ./install's" "$work/out" && ok "-n is ./install's alone: an installer says so" \
        || { fail "$this -n:"; cat "$work/out"; }
else
    echo "skip - an installer's own options: there is no installer here for this system"
fi
sh ./install --no-such-option >"$work/out" 2>&1
status=$?
[ "$status" = 2 ] && grep -q 'unknown option: --no-such-option' "$work/out" && grep -q -e '--help lists them' "$work/out" \
    && ok "./install with an option it does not know stops at once, status 2, and names --help" \
    || { fail "./install --no-such-option (status $status):"; cat "$work/out"; }
sh ./install --menus=vim >"$work/out" 2>&1
[ "$?" = 2 ] && grep -q 'takes whiptail, dialog, bsddialog or cui' "$work/out" \
    && ok "--menus takes the four programs' names only" || { fail "./install --menus=vim:"; cat "$work/out"; }
got=$(sh -c 'unset MAIA_INSTALL_PLAIN MAIA_INSTALL_MENUS NO_COLOR MAIA_INSTALL_UNATTENDED MAIA_INSTALL_RESCUE MAIA_INSTALL_VERBOSE
           MAIA_COLOR=1; export MAIA_COLOR
           . ./frontend/options.sh; options_read --text --menus=dialog --no-color --unattended --rescue --verbose || exit 9
           sh -c "echo \$MAIA_INSTALL_PLAIN \$MAIA_INSTALL_MENUS \$NO_COLOR \$MAIA_INSTALL_UNATTENDED \$MAIA_INSTALL_RESCUE \$MAIA_INSTALL_VERBOSE \${MAIA_COLOR:-none}"; echo "$opt_do"' 2>&1)
[ "$got" = "1 dialog 1 1 1 1 none
install" ] && ok "--text, --menus=, --no-color, --unattended, --rescue and --verbose set what their environment variables do, for what the installer runs too" \
    || fail "the options that are settings gave: $got"
got=$(sh -c '. ./frontend/options.sh
    for o in --show-roles --showroles --cron "--cron --show-roles" "--rescue --cron -h" "-n --cron" --check "--cron --check --parts=scan,mx" ""; do
        options_read $o >/dev/null 2>&1; printf "%s " "$opt_do"
    done')
[ "$got" = "show-roles show-roles cron show-roles help which check check install " ] \
    && ok "--show-roles (and --showroles), --check, --cron, -n and the help are one thing to do each, the one that changes least first" \
    || fail "what the options ask to be done: $got"
got=$(TERM=xterm MAIA_COLOR=1 sh -c ". ./$os/scripts/installer-lib.sh; installer_options --unattended --no-color; echo \"\$UNATTENDED/\$c_stage/\"" 2>&1)
[ "$got" = "1//" ] && ok "an installer has them before it shows anything: unattended, and without colour" \
    || fail "installer_options --unattended --no-color gave: $got"
got=$(sh -c '. ./frontend/options.sh
    options_read --check --parts=scan,web --url=https://mail.example.com/maia/ --mail=joe.x+y@mail.example.com && echo "$MAIA_CHECK_PARTS $MAIA_CHECK_URL $MAIA_CHECK_MAIL"
    for o in "--mail=joe@example.com" "--check --mail=joe" "--check --mail=a@b@c.d" "--check --mail=a;b@c.d" "--check --mail=" \ "--check --parts=scan,dog" "--check --url=mail.example.com" "--parts=scan" "--url=http://x/"; do options_read $o || echo "$?"; done' 2>&1 | grep -v -e '^usage' -e '^More about it')
[ "$got" = "scan,web https://mail.example.com/maia/ joe.x+y@mail.example.com
--mail goes with --check
2
--mail takes one address, NAME@DOMAIN: not 'joe'
2
--mail takes one address, NAME@DOMAIN: not 'a@b@c.d'
2
--mail takes one address, NAME@DOMAIN: not 'a;b@c.d'
2
--mail takes one address, NAME@DOMAIN: not ''
2
--parts takes scan, web, cron and mx, with a comma between, or none: not 'dog'
2
--url takes the web interface's address, http://... or https://...: not 'mail.example.com'
2
--parts goes with --check
2
--url goes with --check
2" ] && ok "--parts, --url and --mail go with --check, and what they cannot be is said" || fail "--parts, --url and --mail gave: $got"
if sh upgrade/maia-upgrade.sh --installed >/dev/null 2>&1; then
    echo "skip - ./install --show-roles on a host without Maia Mailguard: this one has it (tests/found-screen.sh)"
else
    sh ./install --show-roles >"$work/out" 2>&1
    [ "$?" = 0 ] && grep -q 'No Maia Mailguard was found on this host' "$work/out" && [ "$(wc -l <"$work/out")" -eq 1 ] \
        && ok "./install --show-roles on a host without Maia Mailguard says so, and no more" \
        || { fail "./install --show-roles without Maia Mailguard:"; cat "$work/out"; }
fi

# 14a. ./install --check: on a host without Maia, that there is nothing to
#      check, with a status of its own; and the parts of it in Perl
#      (upgrade/check.pl), against servers and files made up here. The whole
#      of it: tests/check-and-test.sh, on a host that has Maia.
if ! sh upgrade/maia-upgrade.sh --installed >/dev/null 2>&1; then
    sh ./install --check >"$work/out" 2>&1
    status=$?
    [ "$status" = 3 ] && grep -q 'nothing to check' "$work/out" && [ "$(wc -l <"$work/out")" -eq 1 ] \
        && ok "./install --check on a host without Maia Mailguard says so, with status 3" \
        || { fail "./install --check without Maia Mailguard (status $status):"; cat "$work/out"; }
fi
if command -v perl >/dev/null 2>&1; then
    cat >"$work/servers.pl" <<'PL'
# a mail server, one that says nothing, clamd, and a web server, each on a port
# of its own, which it writes down; for 60 seconds. clamd's signatures are 9
# days old, or as many as the file "days" says
use strict; use IO::Socket::INET; use POSIX ();
my ($dir) = @ARGV; my @s; my %port;
sub ago { my $n = 9; if (open(my $f, '<', "$dir/days")) { $n = <$f> } return scalar(localtime(time() - 86400 * $n - 600)) =~ s/  +/ /gr }
for my $n (qw(mail mute clamd quiet web)) {
    my $s = IO::Socket::INET->new(LocalAddr => '127.0.0.1', Listen => 5, ReuseAddr => 1) or die "$!";
    $port{$n} = $s->sockport; push @s, [ $n, $s ];
}
open(my $f, '>', "$dir/ports.new"); print $f "$_=$port{$_}\n" for keys %port; close $f; rename("$dir/ports.new", "$dir/ports");
$SIG{CHLD} = 'IGNORE';
for my $x (@s) {
    next if fork();
    alarm(60);
    while (my $c = $x->[1]->accept) {
        if ($x->[0] eq 'mail') { print $c "220 mx ESMTP\r\n"; <$c> }
        elsif ($x->[0] eq 'mute') { sleep 60 }
        elsif ($x->[0] eq 'clamd') { <$c>; print $c "ClamAV 1.4.3/27800/", ago(), "\n" }
        elsif ($x->[0] eq 'quiet') { <$c>; print $c "COMMAND UNAVAILABLE\n" }
        else {
            my $ask = <$c>; while (my $l = <$c>) { last if $l =~ /^\r?$/ }
            my ($path) = $ask =~ /^GET (\S+)/;
            my %page = ('/maia/login.php' => '<form method="post" id="loginform" action="xlogin.php">',
                        '/maia/admin/configtest.php' => '<table><tr><td>PHP</td><td><b>OK</b></td></tr><tr><td>gd graphics library</td><td><b>FAILED</b>: Not installed.</td></tr></table>',
                        '/text/login.php' => '<?php echo 1;', '/broken/login.php' => 'SQL error');
            my $b = $page{$path}; my $st = !defined $b ? '404 Not Found' : $path =~ /broken/ ? '500 Error' : '200 OK'; $b //= 'nothing here';
            print $c "HTTP/1.0 $st\r\nContent-Type: text/html\r\nContent-Length: ", length($b), "\r\n\r\n$b";
        }
        close $c;
    }
    POSIX::_exit(0);
}
PL
    rm -f "$work/ports"
    perl "$work/servers.pl" "$work" 2>"$work/perl-said"
    _n=0; while [ ! -f "$work/ports" ] && [ "$_n" -lt 10 ]; do sleep 1; _n=$((_n + 1)); done
    port() { sed -n "s/^$1=//p" "$work/ports"; }
    ck() { perl upgrade/check.pl "$@" 2>&1; }
    closed=$(perl -MIO::Socket::INET -e 'my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", Listen => 1); print $s->sockport')
    got="$(ck greet 127.0.0.1 "$(port mail)" 5 '^220')/$(ck greet 127.0.0.1 "$(port mute)" 2 '^220')/$(ck greet 127.0.0.1 "$closed" 5 '^220')"
    [ "$got" = "220 mx ESMTP/it takes the connection, and says nothing within 2 seconds/nothing listens there" ] \
        && ok "check.pl: a server that greets, one that says nothing, and none" || fail "check.pl greet gave: $got"
    printf '%s\n' '# \&ask_daemon, ["CONTSCAN {}\n", "/nowhere"],' '@av_scanners = ([ "x", \&ask_daemon, ["CONTSCAN {}\n", "127.0.0.1:PORT"],' \
        '@av_scanners_backup = (["y", "clamscan"]);' "@lookup_sql_dsn = ( ['DBI:nosuch:maia:localhost:3306', 'maia', 'a\\'b\\\\c'],  ['DBI:mysql:database=m2;host=db2', \"u\", \"p\"] );" \
        '$sevenzip = 1; # $sa_timeout' >"$work/maiad.conf"
    sed "s/PORT/$(port clamd)/" "$work/maiad.conf" >"$work/maiad1.conf"; sed "s/PORT/$closed/" "$work/maiad.conf" >"$work/maiad2.conf"
    ck clamd "$work/maiad1.conf" | grep -q '^warn clamd (ClamAV 1.4.3, at .*) has signatures of 9 days ago (27800)' \
        && ck clamd "$work/maiad2.conf" | grep -q '^warn maiad cannot reach clamd at .*: nothing listens there: it does not run\. Every message is scanned by the backup' \
        && sed "s/PORT/$(port quiet)/" "$work/maiad.conf" >"$work/maiad3.conf" && ck clamd "$work/maiad3.conf" | grep -q -v 'cannot reach' \
        && ok "check.pl: clamd's old signatures, one that does not say its version, and one that does not run" || { fail "check.pl clamd:"; ck clamd "$work/maiad1.conf"; ck clamd "$work/maiad2.conf"; }
    # (the files of ClamAV's folder: none, the same as clamd has, and newer ones)
    MAIA_CHECK_CLAMDB=$work/clamdb; export MAIA_CHECK_CLAMDB; mkdir -p "$work/clamdb"
    got=
    for d in 0 1 2 3; do
        echo "$d" >"$work/days"
        got="$got$(ck clamd "$work/maiad1.conf" | sed -n -E 's/^(ok|warn) .* signatures of (.*)$/\1 \2/p' | sed 's/ (27800).*//')/"
    done
    [ "$got" = "ok today/ok yesterday/ok 2 days ago/warn 3 days ago/" ] && ok "check.pl: signatures of 3 days ago are a warning" || fail "check.pl clamd, by the age of its signatures: $got"
    echo "ClamAV-VDB:26 Dec 2026 09-47 +0000:27800:1:90:x:y:z:1" >"$work/clamdb/daily.cvd"
    ck clamd "$work/maiad1.conf" | grep -q '^do freshclam brings new ones' \
        && echo "ClamAV-VDB:29 Dec 2026 09-47 +0000:27803:1:90:x:y:z:1" >"$work/clamdb/daily.cld" \
        && ck clamd "$work/maiad1.conf" | grep -q '^do newer ones (27803) are on this host already: clamd reads them by itself' \
        && ok "check.pl: whether freshclam has fetched newer ones, which clamd has not read yet" || { fail "check.pl clamd, with files in ClamAV's folder:"; ck clamd "$work/maiad1.conf"; }
    unset MAIA_CHECK_CLAMDB
    if perl -MHTTP::Tiny -e 1 2>/dev/null; then
        w=http://127.0.0.1:$(port web)
        ck web "http://127.0.0.1:$closed/maia/login.php" "$w/maia/login.php" >"$work/out"
        grep -q "^ok $w/maia/login.php shows Maia's login page" "$work/out" && grep -q "^url $w/maia/\$" "$work/out" \
            && grep -q '^bad the web interface needs gd graphics library: Not installed\.' "$work/out" && [ "$(grep -c '^bad' "$work/out")" = 1 ] \
            && ck web "$w/none/login.php" | grep -q "^warn Maia's login page is not at .*HTTP 404" \
            && ck web "$w/text/login.php" | grep -q "^bad .* does not show Maia's login page" \
            && ck web "$w/none/login.php" "$w/broken/login.php" | grep -q '^bad .*/broken/login.php does not work: HTTP 500: SQL error' \
            && ck web "http://127.0.0.1:$closed/maia/login.php" | grep -q '^bad no web server answers at ' \
            && ok "check.pl: the login page and what configtest.php there says, a wrong address, a page that fails, and no web server" \
            || { fail "check.pl web:"; cat "$work/out"; }
    fi
    # the three messages: a mail server that takes them, and writes the log as
    # Postfix and maiad do, as MODE says it goes
    if perl -MNet::SMTP -MMIME::Base64 -e 1 2>/dev/null; then
        cat >"$work/smtp.pl" <<'PL'
use strict; use IO::Socket::INET; use MIME::Base64;
my ($dir, $mode) = @ARGV;
my $s = IO::Socket::INET->new(LocalAddr => '127.0.0.1', Listen => 5, ReuseAddr => 1) or die "$!";
open(my $f, '>', "$dir/smtp.new"); print $f $s->sockport, "\n"; close $f; rename("$dir/smtp.new", "$dir/smtp-port");
alarm(60); my $n = 0;
while (my $c = $s->accept) {
    $c->autoflush(1); print $c "220 mx ESMTP\r\n";
    while (my $l = <$c>) {
        if ($l =~ /^RCPT/i && $mode eq 'refuse') { print $c "554 5.7.1 <x\@y.z>: Relay access denied\r\n" }
        elsif ($l =~ /^DATA/i) {
            print $c "354 go\r\n"; my $t = '';
            while (my $d = <$c>) { last if $d =~ /^\.\r?$/; $t .= $d }
            $n++; print $c "250 2.0.0 Ok: queued as AAA$n\r\n";
            my ($id) = $t =~ /^Message-ID: <(.*?)>/m; my ($from) = $t =~ /^From: .*<(.*?)>/m;
            my $b64 = $t =~ /base64.*?\r?\n\r?\n(.*?)\r?\n\r?\n/s ? decode_base64($1) : '';
            my $is = $t =~ /^XJS\*C4JDBQADN1.*C\.34X\r?$/m ? 'spam' : length($b64) == 68 && $b64 =~ /EICAR/ ? 'virus' : 'clean';
            open(my $log, '>>', "$dir/maillog"); my $at = 'Dec 27 08:00:01 mx';
            if ($mode ne 'silent' || $is ne 'virus') {
                my %say = (clean => 'Passed CLEAN', spam => 'Blocked SPAM', virus => 'Blocked INFECTED (Eicar-Test-Signature)');
                %say = (%say, spam => 'Passed CLEAN') if $mode eq 'silent';
                print $log "$at maiad[7]: (00007-0$n) $say{$is}, <> -> <joe\@example.com>, Queue-ID: AAA$n, Message-ID: <$id>, Hits: ", ($is eq 'spam' && $mode ne 'silent' ? '1000.1' : '0.2'), ", 2310 ms\n";
                if ($is eq 'clean') {
                    print $log "$at postfix/smtp[8]: AAA$n: to=<joe\@example.com>, relay=127.0.0.1[127.0.0.1]:10024, delay=2, dsn=2.6.0, status=sent (250 2.6.0 Ok, id=00007-0$n, from MTA([127.0.0.1]:10025): 250 2.0.0 Ok: queued as BBB$n)\n";
                    print $log "$at postfix/local[9]: BBB$n: to=<joe\@example.com>, relay=local, delay=0.1, dsn=2.0.0, status=", ($mode eq 'silent' ? 'deferred (connect to mail.example.com[10.0.0.1]:25: Connection refused)' : 'sent (delivered to maildir)'), "\n";
                }
            }
            close $log;
        }
        elsif ($l =~ /^QUIT/i) { print $c "221 bye\r\n"; last }
        else { print $c "250 ok\r\n" }
    }
    close $c;
}
PL
        # sample MODE SECONDS: check.pl's answer, with that server
        sample() {
            rm -f "$work/smtp-port"; : >"$work/maillog"
            perl "$work/smtp.pl" "$work" "$1" 2>>"$work/perl-said" &
            _sp=$!
            _n=0; while [ ! -f "$work/smtp-port" ] && [ "$_n" -lt 10 ]; do sleep 1; _n=$((_n + 1)); done
            ck mail joe@example.com "$(cat "$work/smtp-port")" "$2" '' "$work/maillog" >"$work/out"
            kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
        }
        sample fine 30
        [ "$(sed 's/ .*//' "$work/out" | tr '\n' ' ')" = "ok ok ok " ] \
            && grep -q '^ok the clean message was scanned in 2.3 seconds, with a score of 0.2, and delivered (local: delivered to maildir)' "$work/out" \
            && grep -q '^ok the sample of spam (GTUBE) was found in 2.3 seconds, with a score of 1000.1, and is in the quarantine' "$work/out" \
            && grep -q '^ok the sample of a virus (EICAR) was found in 2.3 seconds (Eicar-Test-Signature), and is in the quarantine' "$work/out" \
            && ok "check.pl: the three messages, and what became of each, from the log" || { fail "check.pl mail:"; cat "$work/out"; cat "$work/maillog"; }
        sample silent 4
        grep -q '^warn the clean message was scanned .* is not delivered: deferred (connect to mail.example.com' "$work/out" \
            && grep -q '^bad the sample of spam (GTUBE) was not found: it was taken for CLEAN, with a score of 0.2, and passed on' "$work/out" \
            && grep -q '^bad the sample of a virus (EICAR): nothing came of it in ' "$work/out" \
            && ok "check.pl: one that waits, spam that is not found, and one of which nothing is heard" || { fail "check.pl mail, where it goes wrong:"; cat "$work/out"; }
        sample refuse 4
        [ "$(grep -c '^bad' "$work/out")" = 1 ] && grep -q '^bad the clean message was not taken at port .*Relay access denied' "$work/out" && grep -q '^do this host has to take mail for that address' "$work/out" \
            && ok "check.pl: an address that this host takes no mail for" || { fail "check.pl mail, refused:"; cat "$work/out"; }
    fi
    got=$(ck settings "$work/maiad.conf" "$work/maiad.conf"; printf '%s\n' '$sevenzip = 1;' '#$sa_timeout = 2;' '$new_one = 3;' >"$work/tmpl"; ck settings "$work/tmpl" "$work/maiad.conf")
    [ "$got" = '$new_one' ] && ok "check.pl: the settings that a configuration does not name, in a comment either" || fail "check.pl settings gave: $got"
    if perl -MDBI -e 1 2>/dev/null; then
        ck conf-db maiad.conf "$work/maiad1.conf" >"$work/out"
        grep -q '^where maia on localhost (mysql or mariadb)$' "$work/out" && grep -q '^where m2 on db2 (mysql or mariadb)$' "$work/out" \
            && [ "$(grep -c '^bad .*: it cannot be used: ' "$work/out")" = 2 ] && ! grep -q "a'b" "$work/out" \
            && ok "check.pl: each database that maiad.conf names is tried, and no password is shown" || { fail "check.pl conf-db:"; cat "$work/out"; }
    fi
    {
        perl -MPOSIX -e 'setlocale(LC_TIME, "C"); for my $a (30 * 3600, 7200, 3600) { print strftime("%b %e %H:%M:%S", localtime(time() - $a)), " mx maiad[1]: (00001-0", int($a / 3600), ") TROUBLE in check_mail: sql FAILED at line 9\n" }
                      print strftime("%Y-%m-%dT%H:%M:%S+00:00", localtime(time() - 60)), " mx maiad[1]: (1-1) Passed CLEAN\n"'
        echo "garbage"
    } >"$work/maillog"
    if [ -d /run/systemd/system ]; then
        echo "skip - check.pl's reading of a mail log's file: this host has systemd's journal"
    else
        ck log "$work/none" "$work/maillog" >"$work/out"
        grep -q '^warn maiad logged trouble in the last day, 2 times' "$work/out" && grep -q '^do 2 times, last at .*: TROUBLE in check_mail' "$work/out" \
            && ok "check.pl: maiad's trouble of the last day, and not what is older" || { fail "check.pl log:"; cat "$work/out"; }
    fi
    got=$(perl -MPOSIX -e 'setlocale(LC_TIME, "C"); print strftime("notAfter=%b %e %H:%M:%S %Y GMT\n", gmtime(time() + 86400 * 20 + 600))' | ck days)/$(echo 'notAfter=Jan  1 00:00:00 2020 GMT' | ck days | cut -c 1)
    [ "$got" = "20/-" ] && ok "check.pl: the days a certificate is good for" || fail "check.pl days gave: $got"
fi

# 14b. The release this host runs (frontend/releases.sh): which are too old,
#      and which are not, among them every one that has an installer; what
#      ./install says on one that is too old; and what an installer does there
#      (release_check, installer-lib.sh). MAIA_OS_RELEASE names the system.
cd "$tree" || exit 2
system() { printf 'ID=%s\nVERSION_ID="%s"\nPRETTY_NAME="%s"\n' "$1" "$2" "${3:-$1 $2}" >"$work/os-release"; }
wrong=
for want in past:debian:8 past:debian:9 past:debian:10 past:debian:11 :debian:12 :debian:13 :debian:14 :debian: \
    past:ubuntu:16.04 past:ubuntu:18.04 past:ubuntu:20.04 past:ubuntu:20.10 :ubuntu:22.04 past:ubuntu:23.10 \
    :ubuntu:24.04 past:ubuntu:24.10 past:ubuntu:25.10 :ubuntu:26.04 :ubuntu:26.10 \
    past:centos:6 past:centos:7 past:centos:8 :centos:9 :centos:10 past:rhel:7.9 old:rhel:8.10 :rhel:9.6 :rhel:10.1 \
    old:rocky:8.10 :rocky:9.6 :rocky:10.1 old:almalinux:8.10 :almalinux:9.6 :almalinux:10.1 past:ol:7.9 old:ol:8.10 \
    past:fedora:32 past:fedora:43 :fedora:44 :fedora:45 :fedora:46 :arch: past:opensuse-leap:15.6 :opensuse-leap:16.0 \
    past:freebsd:12.4 past:freebsd:13.5 :freebsd:14.4 :freebsd:15.2 past:openbsd:6.9 past:openbsd:7.8 :openbsd:7.9 \
    :openbsd:8.0 :openbsd:8.1 past:netbsd:8.3 past:netbsd:9.5 :netbsd:10.2 :netbsd:11.1 :netbsd:12.0; do
    _rest=${want#*:}
    system "${_rest%%:*}" "${_rest#*:}"
    got=$(MAIA_OS_RELEASE=$work/os-release sh -c '. ./frontend/releases.sh; release_here; echo "$rel_state"')
    [ "$got" = "${want%%:*}" ] || wrong="$wrong $_rest(${got:-none})"
done
[ -z "$wrong" ] && ok "the releases that are too old are told from the others" \
    || fail "releases taken for what they are not:$wrong"
wrong=
for f in installers/*-[0-9]*.sh; do
    _n=$(basename "$f" .sh)
    _v=${_n##*-}
    case "$_n" in ubuntu-*) _v=$_v.04 ;; esac
    system "${_n%-*}" "$_v"
    MAIA_OS_RELEASE=$work/os-release sh ./install -n >"$work/out" 2>&1
    [ "$?" = 0 ] && grep -q "^  sh $f\$" "$work/out" || wrong="$wrong $_n"
    grep -q -e 'support' -e 'too old' "$work/out" && wrong="$wrong $_n"
done
[ -z "$wrong" ] && ok "every release with an installer gets it, and none of them is called too old" \
    || fail "./install -n is wrong for:$wrong"
wrong=
for want in "debian=11=Debian GNU/Linux 11 (bullseye)=Debian 12 or 13" "centos=7=CentOS Linux 7 (Core)=Rocky Linux" \
    "ubuntu=20.04=Ubuntu 20.04.6 LTS=Ubuntu 24.04 or 26.04" "rocky=8.10=Rocky Linux 8.10=Rocky Linux 9 or 10" \
    "freebsd=13.5=FreeBSD 13.5-RELEASE=FreeBSD 14 or 15"; do
    _id=${want%%=*}; _r=${want#*=}; _v=${_r%%=*}; _r=${_r#*=}
    system "$_id" "$_v" "${_r%%=*}"
    MAIA_OS_RELEASE=$work/os-release sh ./install >"$work/out" 2>&1 </dev/null
    [ "$?" = 1 ] && grep -q -F "${_r%%=*} is too old" "$work/out" && tr '\n' ' ' <"$work/out" | grep -q -F "${_r##*=}" \
        && grep -q 'Nothing was installed, and nothing changed' "$work/out" && ! grep -q 'by hand' "$work/out" \
        || wrong="$wrong $_id-$_v"
done
[ -z "$wrong" ] && ok "./install on a release that is too old says so, says what to move to, and changes nothing" \
    || { fail "./install on a release that is too old:$wrong"; cat "$work/out"; }
echo 'CentOS release 6.10 (Final)' >"$work/redhat-release"
MAIA_OS_RELEASE=$work/none MAIA_REDHAT_RELEASE=$work/redhat-release sh ./install >"$work/out" 2>&1 </dev/null
[ "$?" = 1 ] && grep -q 'CentOS release 6.10 (Final) is too old' "$work/out" \
    && ok "nor is CentOS 6 missed, which has no /etc/os-release" \
    || { fail "./install on CentOS 6:"; cat "$work/out"; }
system ubuntu 22.04
MAIA_OS_RELEASE=$work/os-release sh ./install >"$work/out" 2>&1 </dev/null
[ "$?" = 1 ] && grep -q 'There is no installer here' "$work/out" && ! grep -q 'too old' "$work/out" \
    && ok "a supported release without an installer is not called too old" \
    || { fail "./install on Ubuntu 22.04:"; cat "$work/out"; }
# an installer there: upgrade_if_installed, with the answers in $1
starts() {
    printf '%b' "$1" | env MAIA_OS_RELEASE="$work/os-release" MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED="$2" \
        sh -c ". ./$os/scripts/installer-lib.sh; upgrade_if_installed; echo 'it goes on'" >"$work/out" 2>&1
    status=$?
}
if sh upgrade/maia-upgrade.sh --installed >/dev/null 2>&1; then
    echo "skip - an installer on a release that is too old: this host has Maia Mailguard"
else
    system fedora 43 "Fedora Linux 43"
    starts '' 0
    [ "$status" = 1 ] && grep -q 'Fedora Linux 43 is too old' "$work/out" && ! grep -q 'it goes on' "$work/out" \
        && ok "an installer for every release stops on one that is too old, before it asks anything" \
        || { fail "an installer on Fedora 43 (status $status):"; cat "$work/out"; }
    starts '' 1
    [ "$status" = 1 ] && grep -q 'Fedora Linux 43 is too old' "$work/out" && ! grep -q 'it goes on' "$work/out" \
        && ok "and unattended, too" \
        || { fail "an unattended installer on Fedora 43 (status $status):"; cat "$work/out"; }
    env MAIA_OS_RELEASE="$work/os-release" MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_RESCUE=1 MAIA_INSTALL_UNATTENDED=1 \
        sh -c ". ./$os/scripts/installer-lib.sh; upgrade_if_installed; echo 'it goes on'" >"$work/out" 2>&1
    [ "$?" = 1 ] && grep -q 'is too old' "$work/out" && ! grep -q -i -e 'it goes on' -e 'moved' "$work/out" \
        && ok "--rescue stops on one that is too old too, before it moves anything aside" \
        || { fail "--rescue on Fedora 43:"; cat "$work/out"; }
    system debian 13 "Debian GNU/Linux 13 (trixie)"
    starts '' 0
    [ "$status" = 0 ] && ! grep -q -i -e 'support' -e 'too old' "$work/out" && ok "a supported release hears nothing of it" \
        || { fail "an installer on Debian 13 (status $status):"; cat "$work/out"; }
fi
# (a host that has Maia Mailguard: the upgrade is not refused, and is warned of)
wrong=
for want in "fedora 43" "openbsd 7.8"; do
    system ${want% *} ${want#* }
    for un in 0 1; do
        env MAIA_OS_RELEASE="$work/os-release" MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=$un \
            sh -c ". ./$os/scripts/installer-lib.sh; release_check upgrade; echo 'it goes on'" >"$work/out" 2>&1 </dev/null
        [ "$?" = 0 ] && grep -q 'it goes on' "$work/out" && tr '\n' ' ' <"$work/out" | tr -s ' ' | grep -q 'can be upgraded' \
            && ! grep -q 'all the same' "$work/out" || wrong="$wrong $want ($un);"
    done
done
[ -z "$wrong" ] && ok "a Maia Mailguard that is on such a host already is upgraded still, with a warning" \
    || { fail "an upgrade on:$wrong"; cat "$work/out"; }

# 15. Long steps (quietly, cpan_modules and step_wait, in installer-lib.sh).
#     With ./install at a terminal, a step shows one line of progress, and
#     what it says goes to the log; its last lines are shown when it fails.
#     Otherwise (no terminal, --verbose, unattended) it says what it says,
#     as before. The steps here are a cpanm of the test's, and sh.
mkdir -p "$work/steps"
cat >"$work/steps/cpanm" <<'STUB'
#!/bin/sh
echo "--> Working on $1"
sleep 2
[ "$1" = Bad::One ] && { echo "! Installing $1 failed"; exit 1; }
echo "Successfully installed $1"
STUB
chmod 755 "$work/steps/cpanm"
cat >"$work/steps.sh" <<STEPS
. ./$os/scripts/installer-lib.sh
cpan_modules Good::One Bad::One Another::Good
quietly_fine="0 1" quietly "Rules of the test" sh -c 'echo fetching; sleep 2; exit 1'
echo "rules status \$?"
quietly "A step that fails" sh -c 'echo its-first-line; echo its-last-line; sleep 2; exit 3' || echo "failing status \$?"
echo "after: quietly_ok=\$quietly_ok quietly_fine=\$quietly_fine"
behind "A quiet check of the test's" sh -c 'sleep 2; echo its-answer; exit 4' >"$work/answer"
echo "quiet check status \$?, answer \$(cat "$work/answer")"
STEPS
# as they are: no terminal
: >"$work/steps.log"
PATH=$work/steps:$PATH MAIA_INSTALL_TTY=1 MAIA_INSTALL_LOG=$work/steps.log MAIA_INSTALL_VERBOSE=1 \
    sh "$work/steps.sh" >"$work/out" 2>&1
grep -q 'Successfully installed Good::One' "$work/out" && grep -q 'Installing Bad::One failed' "$work/out" \
    && grep -q '^rules status 1' "$work/out" && grep -q '^failing status 3' "$work/out" && grep -q 'its-last-line' "$work/out" \
    && ! grep -q 'what it said' "$work/out" "$work/steps.log" && ! grep -q ' of 3 ' "$work/out" \
    && grep -q '^quiet check status 4, answer its-answer$' "$work/out" && ! grep -q "A quiet check of the test's" "$work/out" \
    && ok "with --verbose (MAIA_INSTALL_VERBOSE=1), the long steps say what they say, and nothing is added" \
    || { fail "the long steps, with MAIA_INSTALL_VERBOSE=1:"; cat "$work/out"; }
PATH=$work/steps:$PATH MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_TTY=1 MAIA_INSTALL_LOG=$work/steps.log \
    sh "$work/steps.sh" >"$work/out" 2>&1
grep -q 'Successfully installed Good::One' "$work/out" && ! grep -q 'what it said' "$work/out" "$work/steps.log" \
    && ok "unattended, the same" || { fail "the long steps, unattended:"; cat "$work/out"; }
# a step that runs behind the shell is stopped with it, and what the shell
# did on a signal before is what it does after
cat >"$work/behind.sh" <<BEHIND
. ./$os/scripts/installer-lib.sh
trap 'echo was-here' USR1
sleep 1 &
step_wait "A short one" \$!
trap >"$work/traps"
sleep 300 &
echo \$! >"$work/behind.pid"
step_wait "A long one" \$!
BEHIND
sh "$work/behind.sh" >"$work/out" 2>&1 &
shell=$!
i=0
while [ ! -s "$work/behind.pid" ] && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
sleep 1
behind=$(cat "$work/behind.pid" 2>/dev/null)
kill -TERM "$shell" 2>/dev/null
wait "$shell"
status=$?
sleep 1
[ "$status" = 130 ] && [ -n "$behind" ] && ! kill -0 "$behind" 2>/dev/null && grep -q 'was-here' "$work/traps" \
    && ok "a step that runs behind the installer is stopped with it (status 130); the shell's own traps are kept" \
    || { fail "step_wait, stopped (status $status, the step ${behind:-unknown} $(kill -0 "$behind" 2>/dev/null && echo still runs || echo is gone)):"; cat "$work/out" "$work/traps" 2>&1; kill "$behind" 2>/dev/null; }
if [ -z "$python" ]; then
    echo "skip - the line of progress on a terminal: python3 is not here"
else
    : >"$work/steps.log"
    "$python" tests/on-terminal.py "" \
        "PATH=$work/steps:\$PATH MAIA_INSTALL_TTY=1 MAIA_INSTALL_LOG=$work/steps.log; export PATH MAIA_INSTALL_TTY MAIA_INSTALL_LOG; { sh '$work/steps.sh' 2>&1; } | tee -a '$work/steps.log'" \
        >"$work/out" 2>&1
    grep -q 'Perl modules from CPAN: 1 of 3 (Good::One)  [-|/\\]  0:0' "$work/out" \
        && grep -q 'Perl modules from CPAN: 3 of 3 (Another::Good)  [-|/\\]  0:0' "$work/out" \
        && grep -q 'Rules of the test  [-|/\\]  0:0' "$work/out" \
        && ok "at a terminal with ./install: a line of progress, counted, with a mark that turns and the time" \
        || { fail "the line of progress:"; cat -v "$work/out"; }
    ! grep -q 'Successfully installed' "$work/out" && ! grep -q 'fetching' "$work/out" \
        && grep -q 'what it said ---' "$work/steps.log" && grep -q 'Successfully installed Another::Good' "$work/steps.log" \
        && grep -q '^fetching' "$work/steps.log" && grep -q -- '--- (status 1, 0:0' "$work/steps.log" \
        && ! grep -q '  [-|/\\]  0:0' "$work/steps.log" \
        && ok "what the steps say is in the log, under a line that names each, and not on the terminal; the line of progress is not in the log" \
        || { fail "the steps' output and the log:"; cat -v "$work/out"; cat "$work/steps.log"; }
    grep -q 'Bad::One): status 1' "$work/out" && grep -q '| ! Installing Bad::One failed' "$work/out" \
        && grep -q 'cpanm could not build Bad::One' "$work/out" \
        && grep -q 'A step that fails: status 3' "$work/out" && grep -q '| its-last-line' "$work/out" && grep -q 'failing status 3' "$work/out" \
        && ok "a step that fails shows the last of what it said, and its status is the command's" \
        || { fail "a failing step:"; cat -v "$work/out"; }
    grep -q "A quiet check of the test's  [-|/\\\\]  0:0" "$work/out" && grep -q 'quiet check status 4, answer its-answer' "$work/out" \
        && ok "a check that says nothing shows the line too, and its answer and status are its caller's" \
        || { fail "a quiet check:"; cat -v "$work/out"; }
    grep -q "ok:.* Rules of the test (0:0" "$work/out" && grep -q '^rules status 1' "$work/out" \
        && grep -q 'after: quietly_ok=1 quietly_fine=0' "$work/out" \
        && ok "a status that is no failure for a command (sa-update's 1) is said as ok, for that step alone" \
        || { fail "quietly_fine:"; cat -v "$work/out"; }
    # a step in a shell of its own, "( ... )" or "$( ... )", does not do there
    # what the shell above it does when it ends (bash is sh on many a Linux)
    cat >"$work/own-shell.sh" <<OWN
. ./$os/scripts/installer-lib.sh
MAIA_INSTALL_TTY=1; MAIA_INSTALL_LOG=$work/steps.log
trap 'echo at-its-end' EXIT
( cd / && behind "One in a shell of its own" sleep 1 )
answer=\$(behind "Another one" echo its-answer)
echo "between: \$answer"
OWN
    for s in sh dash bash mksh ksh; do
        [ "$s" = sh ] || { [ "$os" = linux ] && command -v "$s" >/dev/null 2>&1; } || continue
        "$python" tests/on-terminal.py "" "$s '$work/own-shell.sh'" >"$work/out" 2>&1
        [ "$(grep -c 'at-its-end' "$work/out")" = 1 ] && grep -q 'between: its-answer' "$work/out" && grep -q 'One in a shell of its own  [-|/\\]  0:0' "$work/out" \
            && ok "$s: a step in a shell of its own leaves what the installer does at its end to the installer" \
            || { fail "$s: a step in a shell of its own:"; cat -v "$work/out"; }
    done
    # ./install itself, with an installer of the test's for this system in
    # a tree of the test's: it is ./install that says a terminal shows the
    # installer, and where the log is
    if [ -n "$this" ]; then
        mkdir -p "$work/tree/installers"
        cp install "$work/tree/install"
        for d in frontend linux freebsd openbsd netbsd upgrade; do ln -s "$tree/$d" "$work/tree/$d"; done
        cat >"$work/tree/$this" <<INSTALLER
. ./$os/scripts/installer-lib.sh
installer_options "\$@"
stage "An installer of the test's"
quietly "A long step of the test's" sh -c 'echo said-by-the-step; sleep 2'
echo "the installer ends"
INSTALLER
        "$python" tests/on-terminal.py "" "cd '$work/tree' && sh ./install" >"$work/out" 2>&1
        status=$?
        [ "$status" = 0 ] && grep -q "A long step of the test's  [-|/\\\\]  0:0" "$work/out" && ! grep -q 'said-by-the-step' "$work/out" \
            && grep -q "ok:.* A long step of the test's (0:0" "$work/out" \
            && grep -q '^said-by-the-step' "$work/tree/install.log" && grep -q "^--- A long step of the test's: what it said ---" "$work/tree/install.log" \
            && grep -q '^the installer ends' "$work/tree/install.log" && ! grep -q "$esc" "$work/tree/install.log" \
            && ok "./install at a terminal: the step's line of progress on the terminal, what it said in install.log" \
            || { fail "./install with a long step (status $status):"; cat -v "$work/out"; cat -v "$work/tree/install.log" 2>&1; }
        "$python" tests/on-terminal.py "" "cd '$work/tree' && sh ./install --verbose" >"$work/out" 2>&1
        grep -q 'said-by-the-step' "$work/out" && ! grep -q "A long step of the test's  [-|/\\\\]  0:0" "$work/out" \
            && grep -q '^said-by-the-step' "$work/tree/install.log" \
            && ok "./install --verbose: the step says what it says, on the terminal and in install.log" \
            || { fail "./install --verbose with a long step:"; cat -v "$work/out"; }
    fi
fi

# 15a. Composer and what it installs come from GitHub, which has moments when it
#      answers with an error: tried again (composer_fetch and composer_run, in
#      installer-lib.sh), with a download, a PHP and a clock of the test's
cat >"$work/again.sh" <<AGAIN
. ./$os/scripts/installer-lib.sh
tries=0 clock=0
date() { [ "\$1" = +%s ] && echo "\$clock" || command date "\$@"; }
sleep() { echo "slept \$1"; clock=\$((clock + \$1)); }
step_wait() { wait "\$2"; }
# fails GOOD SECONDS: whether this try fails, before the try number GOOD; each
# takes that many seconds
fails() { tries=\$((tries + 1)); clock=\$((clock + \$2)); [ "\$tries" -lt "\$1" ]; }
fetch_url() { fails "\$good" "\$takes" && return 22; echo composer >"\$2"; }
mkdir -p "$work/again/project"
for case in "1 1" "3 1" "9 1" "9 75"; do
    good=\${case% *} takes=\${case#* } tries=0
    echo "== \$case"
    composer_fetch "$work/again/composer.phar"
    echo "status \$? after \$tries"
done
for good in 1 2 9; do
    : >"$work/again/tries"
    echo "== run \$good"
    export good
    composer_run "$work/again/php" "$work/again"
    echo "status \$? after \$(grep -c . "$work/again/tries")"
done
AGAIN
mkdir -p "$work/again"
cat >"$work/again/php" <<PHP
#!/bin/sh
echo "\$*" >>"$work/again/tries"
[ "\$(grep -c . "$work/again/tries")" -ge "\$good" ] || { echo "fatal: unable to access: 502"; exit 1; }
PHP
chmod 755 "$work/again/php"
sh "$work/again.sh" >"$work/out" 2>&1
again=$(grep -v 'trying again' "$work/out" | tr '\n' ' ')
case "$again" in
"== 1 1 status 0 after 1 == 3 1 slept 5 slept 15 status 0 after 3 == 9 1 slept 5 slept 15 slept 30 status 1 after 4 == 9 75 status 1 after 1 "*)
    ok "Composer's download: tried again after 5, 15 and 30 seconds, and not where the try itself took long" ;;
*) fail "Composer's download, tried again:"; cat "$work/out" ;;
esac
case "$again" in
*"== run 1 status 0 after 1 == run 2 slept 15 status 0 after 2 == run 9 slept 15 status 1 after 2 ")
    ok "and the modules that it installs: once more after 15 seconds" ;;
*) fail "the modules that Composer installs, tried again:"; cat "$work/out" ;;
esac
grep -q '^github.com did not hand over Composer: trying again in 5 seconds$' "$work/out" && ! grep -q -i 'warning\|error' "$work/out" \
    && ok "each is said, and is no warning when it works then" || { fail "what is said of it:"; cat "$work/out"; }

# 16. A list to tick (ui_checklist, through frontend/choose.sh, which
#     --rescue asks with): as plain text a yes or no for each line, Enter
#     for how the line comes, and a line under another goes with it when
#     that one is yes; with each program for menus that is here, the space
#     bar ticks. The tags that are ticked are printed, one a line.
list="sh frontend/choose.sh 'What to clear' 'Tick them.' one 'The first' on two 'The second' off under '   Under the second' on four 'The fourth' on five 'The fifth' off"
got=$(printf '\n\n\n\n\n' | MAIA_INSTALL_PLAIN=1 sh -c "$list" 2>"$work/err" | tr '\n' ' ')
[ "$got" = "one under four " ] && grep -q 'The second \[y/N\]' "$work/err" && grep -q 'The first \[Y/n\]' "$work/err" \
    && ok "a list to tick, as plain text: Enter takes each line as it comes" \
    || { fail "the list as it comes gave '$got':"; cat "$work/err"; }
got=$(printf 'n\ny\n\ny\n' | MAIA_INSTALL_PLAIN=1 sh -c "$list" 2>"$work/err" | tr '\n' ' ')
[ "$got" = "two under four five " ] && grep -q 'Under the second: with the line above' "$work/err" \
    && ok "a line under another is not asked when that one is yes, and is ticked with it" \
    || { fail "the list with the second line answered yes gave '$got':"; cat "$work/err"; }
printf 'y\n' | MAIA_INSTALL_PLAIN=1 sh -c "$list" >"$work/out" 2>/dev/null
[ "$?" = 1 ] && [ ! -s "$work/out" ] && ok "the end of the answers leaves the list: status 1, and nothing ticked" \
    || { fail "the list, left half way:"; cat "$work/out"; }
if [ -n "$python" ]; then
    cd "$tree" || exit 2
    for prog in bsddialog whiptail dialog cui; do
        case "$os:$prog" in
        linux:bsddialog) continue ;;
        *:cui) [ -n "$cui_perl" ] || continue ;;
        *) command -v "$prog" >/dev/null 2>&1 || continue ;;
        esac
        # the down arrow to the second line, the space bar, Enter
        rm -f "$work/ticked"
        "$python" tests/on-terminal.py 'keys:\eOB| |\r' "MAIA_INSTALL_MENUS=$prog $list >'$work/ticked'" >"$work/out" 2>&1
        status=$?
        got=$(tr '\n' ' ' <"$work/ticked" 2>/dev/null)
        [ "$status" = 0 ] && [ "$got" = "one two under four " ] \
            && ok "$prog: a list to tick, and the space bar ticks a line" \
            || { fail "the list with $prog (status $status) gave '$got':"; cat -v "$work/out" | tail -c 1500; }
    done
fi
cd "$work" || exit 2

# 16a. The boxes' width follows the terminal's: 74 columns of 80, up to 110
if [ -n "$python" ]; then
    got=
    for _size in 25x80 40x100 50x200; do
        _w=$(cd "$tree" && ON_TERMINAL_SIZE=$_size "$python" tests/on-terminal.py "" ". ./frontend/ui.sh; echo wide:\$(box_cols)" 2>/dev/null | tr -d '\r' | sed -n 's/^wide://p')
        got="$got $_w"
    done
    [ "$got" = " 74 94 110" ] && ok "a box is 74 columns wide on a terminal of 80, 94 on one of 100, and 110 on one of 200" \
        || fail "the boxes' widths on terminals of 80, 100 and 200 columns:$got"
    if command -v whiptail >/dev/null 2>&1; then
        ( cd "$tree" && ON_TERMINAL_SIZE=40x100 MAIA_INSTALL_MENUS=whiptail "$python" tests/on-terminal.py 'keys:\r' "$list" ) >"$work/out" 2>&1
        [ "$(tr '\r' '\n' <"$work/out" | grep -c 'What to clear')" -ge 1 ] && ok "whiptail draws one on a terminal of 100 columns" \
            || { fail "whiptail on a terminal of 100 columns:"; cat -v "$work/out" | tail -c 800; }
    fi
    # an account and its password (frontend/ask-login.sh)
    got=$(printf 'root\ns3 cret\n' | ( cd "$tree" && MAIA_INSTALL_PLAIN=1 sh frontend/ask-login.sh 'An administrator' 'Which?' 2>/dev/null ) | tr '\n' '|')
    [ "$got" = "root|s3 cret|" ] && ok "an administrator's login is asked for, and printed for the script that asks" || fail "ask-login.sh gave '$got'"
    printf '\n' | ( cd "$tree" && MAIA_INSTALL_PLAIN=1 sh frontend/ask-login.sh 'An administrator' 'Which?' >"$work/out" 2>/dev/null )
    [ "$?" = 1 ] && [ ! -s "$work/out" ] && ok "Enter alone gives none" || fail "Enter alone at the administrator's account is taken for one"
fi

# 16aa. The upgrade's questions (frontend/ask.sh, upgrade/ask.sh): text whose
#      lines are broken for 80 columns is put together again for the box; a
#      yes or no, one of several, and parts to tick; and on a terminal with a
#      second screen, what was there before the box is not cleared
cat >"$work/finding" <<'TEXT'
This is a sentence that goes on for as long as it takes to be broken at the
end of a line of the text, and then ends.

- one thing, which is said in a line that has to be broken as well, as it is
  long, and goes on for a few words more than that
  - and another
        kept as it is
TEXT
if [ -n "$python" ]; then
    cd "$tree" || exit 2
    for prog in bsddialog whiptail dialog cui; do
        case "$os:$prog" in
        linux:bsddialog) continue ;;
        *:cui) [ -n "$cui_perl" ] || continue ;;
        *) command -v "$prog" >/dev/null 2>&1 || continue ;;
        esac
        boxed() { # KEYS ARGS...: ask.sh with them; its status, and answer
            _k=$1
            shift
            rm -f "$work/asked"
            ON_TERMINAL_SIZE=${size:-24x80} "$python" tests/on-terminal.py "keys:$_k" "echo before-it; MAIA_INSTALL_MENUS=$prog sh frontend/ask.sh $* >'$work/asked'" >"$work/out" 2>&1
            status=$?
        }
        got=
        boxed '\r' "menus"; got="$got$status"
        boxed '\r' "yesno Sure $work/finding 'Is it so?' yes"; got="$got$status"
        boxed '\r' "yesno Sure $work/finding 'Is it so?' no"; got="$got$status"
        boxed '\t|\r' "yesno Sure $work/finding 'Is it so?' no 'Go ahead' Leave"; got="$got$status"
        _named=$(tr -d '\033' <"$work/out" | grep -c 'o ahead')
        boxed '\e' "yesno Sure $work/finding 'Is it so?' yes"; got="$got$status"
        [ "$got" = 00102 ] && [ "$_named" -ge 1 ] && ok "$prog: a yes or no under a text: Enter takes the answer as it comes, the buttons have their names, and Esc leaves" \
            || { fail "$prog: a yes or no gave $got, not 00102:"; cat -v "$work/out" | tail -c 1200; }
        # (the first box of an install only says something: Esc leaves there too)
        rm -f "$work/installer.tmpl"
        ( cd "$work" && "$python" "$tree/tests/on-terminal.py" 'keys:\e' "MAIA_INSTALL_MENUS=$prog MAIA_INSTALL_UNATTENDED=0 MAIA_RESCUE_RECORD=$work/none sh ./$os/scripts/get-info.sh" ) >"$work/out" 2>&1
        status=$?
        [ "$status" = 1 ] && grep -q 'nothing was installed, and nothing changed' "$work/out" && [ ! -e "$work/installer.tmpl" ] \
            && ok "$prog: Esc at the first box leaves" || { fail "$prog: Esc at the first box (status $status):"; cat -v "$work/out" | tail -c 1200; }
        boxed '\eOB|\r' "menu Which $work/finding 'What now?' one one 'The first' two 'The second'"
        [ "$status:$(cat "$work/asked" 2>/dev/null)" = 0:two ] && ok "$prog: one of several" || { fail "$prog: one of several (status $status):"; cat -v "$work/out" | tail -c 1200; }
        boxed ' |\r' "parts Which $work/finding scan 'scan  a reason that is much longer than there is room for in a box on a terminal of 80 columns' on web 'web' on"
        [ "$status:$(cat "$work/asked" 2>/dev/null)" = 0:web ] && grep -q '\.\.\.' "$work/out" && ok "$prog: parts to tick, a reason too long for the box cut" \
            || { fail "$prog: parts to tick (status $status):"; cat -v "$work/out" | tail -c 1200; }
        # (the second screen entered and left, and the first not cleared after)
        _last=$(tr '\r\n' '  ' <"$work/out" | sed "s/.*$(printf '\033')\[?1049l//" | cat -v)
        grep -q "$(printf '\033')\[?1049h" "$work/out" && case "$_last" in *'[2J'* | *'[3J'*) false ;; esac \
            && ok "$prog: the box is on the terminal's second screen, and what was on the first is there after it" \
            || { fail "$prog: the first screen is cleared, or the second not used: $_last"; cat -v "$work/out" | tail -c 600; }
    done
    # a text that is taller than the terminal: whiptail and dialog show it in
    # pages, with Enter for the next, a list or a menu under the last one; in a
    # terminal with the room for it, it is one box
    { for i in 1 2 3 4 5; do echo "Paragraph $i goes on for a while, so that it has two lines in a box on a terminal that has eighty columns, and no more than that."; echo; done
      echo "It comes to this:"; echo "  - one thing"; echo "  - and another, which is the last."; } >"$work/tall"
    for prog in bsddialog whiptail dialog cui; do
        case "$os:$prog" in
        linux:bsddialog) continue ;;
        *:cui) [ -n "$cui_perl" ] || continue ;;
        *) command -v "$prog" >/dev/null 2>&1 || continue ;;
        esac
        for what in "yesno Tall $work/tall 'Is it so?' yes" "yesno Tall $work/tall 'Is it so?' no" "parts Tall $work/tall scan 'scan' on web 'web' off cron 'cron' on" "menu Tall $work/tall 'What now?' two one 'The first' two 'The second'"; do
            case "$what" in *yes) want=0: ;; *no) want=1: ;; parts*) want="0:scan cron " ;; *) want="0:two " ;; esac
            # (Enter for each page: a yes or no scrolls in the box of any but
            # whiptail, and one Enter answers it. More of them would go to what
            # comes after the box.)
            boxed '\r|\r|\r' "$what"
            got="$status:$(tr '\n' ' ' <"$work/asked" 2>/dev/null)"
            [ "$got" = "$want" ] && ok "$prog: a text that is too tall is answered with Enter (${what%% *}, $want)" \
                || { fail "$prog: a text that is too tall, ${what%% *}: $got, not $want"; cat -v "$work/out" | tail -c 1500; }
            case "$prog" in whiptail | dialog)
                case "$prog:$what" in dialog:yesno*) continue ;; esac
                grep -q 'Tall (1 of 2)' "$work/out" && grep -q 'Tall (2 of 2)' "$work/out" && grep -q 'Paragraph 1' "$work/out" && grep -q 'which is the last' "$work/out" \
                    && ok "$prog: it is in two pages, with all of the text" || { fail "$prog: the pages of it:"; cat -v "$work/out" | tail -c 2500; }
                ;;
            esac
        done
        size=40x100
        boxed '\r' "yesno Tall $work/tall 'Is it so?' yes"
        size=
        [ "$status" = 0 ] && ! grep -q ' of 2)' "$work/out" && ok "$prog: in one box, where the terminal has the room" \
            || { fail "$prog: the same on a terminal of 40 rows (status $status):"; cat -v "$work/out" | tail -c 1200; }
    done
    # how it is divided: every line of it once, in its order, and a page ends
    # with a paragraph, or before a line of a list
    pages() { # EXTRA: the pages of what is on standard input, one line for each
        MAIA_INSTALL_MENUS=none sh -c '. ./frontend/ui.sh; menu_prog=whiptail; stty() { return 1; }
            wt() { shift 5; printf "%s\n==\n" "$1" >&3; }
            ui_pages T "$(cat)" '"$1"' 3>&1; printf "%s\n" "$ui_text"' 2>/dev/null
    }
    pages 7 <"$work/tall" >"$work/paged"
    grep -v -e '^==$' -e '^$' "$work/paged" | tr '\n' ' ' | tr -s ' ' >"$work/paged1"
    grep -v '^$' "$work/tall" | tr '\n' ' ' | tr -s ' ' >"$work/tall1"
    [ "$(grep -c '^==$' "$work/paged")" = 1 ] && cmp -s "$work/paged1" "$work/tall1" && [ "$(sed -n '/^==$/,$p' "$work/paged" | sed -n 2p | cut -c1-9)" = Paragraph ] \
        && ok "the pages have every line once, in order, and divide at a paragraph" || { fail "the pages:"; cat "$work/paged"; }
    # one paragraph and a question: the question is not on a page by itself
    # where the text can be divided at a line of a list
    { echo "What is here:"; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do echo "  - thing $i"; done; echo; echo "Go on?"; } | pages 7 >"$work/paged"
    [ "$(sed -n '/^==$/,$p' "$work/paged" | grep -c 'thing')" -ge 1 ] && grep -q 'Go on' "$work/paged" && ok "a question keeps the end of its list above it" \
        || { fail "a list and a question:"; cat "$work/paged"; }
    # (as the box has it, on a terminal of 100 columns)
    got=$(ON_TERMINAL_SIZE=30x100 "$python" tests/on-terminal.py "" "sed -n '/^fit()/,/^}/p' frontend/ask.sh >'$work/fit.sh'; . ./frontend/ui.sh; . '$work/fit.sh'; fit '$work/finding' >'$work/fitted'" 2>&1)
    [ "$(sed -n 1p "$work/fitted" 2>/dev/null)" = "This is a sentence that goes on for as long as it takes to be broken at the end of a" ] \
        && [ "$(sed -n 5p "$work/fitted")" = "  goes on for a few words more than that" ] && grep -q -x '  - and another' "$work/fitted" && grep -q -x '        kept as it is' "$work/fitted" \
        && ok "a text broken for 80 columns is broken again for the box, a list's lines set in" \
        || { fail "the text for the box is not as expected: $got"; cat "$work/fitted"; }
fi
cd "$work" || exit 2
printf 'a finding\n' >finding
( tmp=$work UNATTENDED=0 up_menus=0 nothing=
  . "$tree/upgrade/ask.sh"
  ask() { printf '%s ' "$*"; }
  q() { echo "a finding" >"$tmp/finding"; printf '%b' "$1" | question "$2" T "So?" >>"$work/said"; echo "$?"; }
  : >"$work/said"
  got=$(q '\n' yes)$(q 'n\n' yes)$(q '\n' no)$(q 'y\n' no)$(q '' yes)
  [ "$got" = 01100 ] && [ "$(sed -n 1,2p "$work/said" | tr '\n' '|')" = "a finding|So? (Y/n) a finding|" ] ) \
    && ok "as plain text, the upgrade's questions are asked as they were" || { fail "the upgrade's questions as plain text:"; cat "$work/said"; }

# 16b. --sa-add-channel and --sa-remove-channel (frontend/options.sh)
(
    cd "$tree" || exit 9
    . ./frontend/options.sh
    options_read --sa-add-channel=kam && [ "$opt_do:$opt_channels_add" = "sa-channels: kam" ] || exit 1
    options_read --sa-remove-channel=kam && [ "$opt_do:$opt_channels_remove" = "sa-channels: kam" ] || exit 2
    options_read --sa-add-channel="$tree/files/sa-channels/kam.conf" && [ "$opt_do" = sa-channels ] || exit 3
    options_read --sa-add-channel=nosuch 2>"$work/err" && exit 4
    grep -q "takes kam, or a publisher's channel file" "$work/err" || exit 5
    options_read --sa-add-channel= 2>/dev/null && exit 6
    options_read --sa-add-channel=/no/such/file.conf 2>/dev/null && exit 7
    options_read --sa-add-channel=kam --help && [ "$opt_do" = help ] || exit 8
)
status=$?
[ "$status" = 0 ] && ok "--sa-add-channel takes a channel there is, or a file by its path, and no other; --sa-remove-channel takes a name" \
    || fail "--sa-add-channel or --sa-remove-channel is not read as it should be (step $status)"
options_channels=$(cd "$tree" && . ./frontend/options.sh && opt_topic=rules && options_help | grep -c -e '--sa-add-channel=NAME' -e '--sa-remove-channel=NAME')
[ "$options_channels" -ge 2 ] && ok "--help rules has both" || fail "--help rules does not have --sa-add-channel and --sa-remove-channel"

# 17. Maia's patched SpamAssassin (frontend/sa-pin.sh, the question in
#     questions.sh, and sa_tmpl_check in frontend/sa-source.sh). The pin is
#     copied into the test's folder: without one, as in the tests above,
#     nothing is asked.
cp_pin() { mkdir -p files && cp "$tree/files/spamassassin.pin" files/; }
pinned=$(sed -n 's/^VERSION=//p' "$tree/files/spamassassin.pin")
case "$(sed -n 's/^SHA256=//p' "$tree/files/spamassassin.pin"):$(sed -n 's/^RULES_SHA256=//p' "$tree/files/spamassassin.pin")" in
????????????????????????????????????????????????????????????????:????????????????????????????????????????????????????????????????)
    [ -n "$pinned" ] && ok "files/spamassassin.pin names a release ($pinned) and two SHA-256 checksums" \
        || fail "files/spamassassin.pin names no release" ;;
*) fail "files/spamassassin.pin does not have two SHA-256 checksums" ;;
esac
cp_pin
# (the tag of its fixes: the pin's, and the one that the patch gives the version)
_tag=$(sed -n 's/^PATCH_TAG=//p' "$tree/files/spamassassin.pin")
_patch=$(sed -n 's/^PATCH=//p' "$tree/files/spamassassin.pin")
if [ -n "$_patch" ]; then
    grep -q "^+our @EXTRA_VERSION = qw($_tag);\$" "$tree/files/$_patch" && echo "$_tag" | grep -q '^maia20[0-9]\{6\}$' \
        && ok "the patch gives SpamAssassin's version the pin's tag: $pinned-$_tag" || fail "the pin's PATCH_TAG, $_tag, is not what files/$_patch sets"
fi
# (which of two releases is the older one)
( . ./frontend/sa-pin.sh
  sa_older 4.0.1 4.0.3 && sa_older 3.4.6 4.0.3 && sa_older 4.0.3 4.0.10 && sa_older "" 4.0.3 \
      && ! sa_older 4.0.3 4.0.3 && ! sa_older 4.0.10 4.0.3 && ! sa_older 4.1.0 4.0.3 ) \
    && ok "sa_older: 4.0.1 and 3.4.6 are older than 4.0.3, 4.0.3 than 4.0.10, and an unknown one than any" \
    || fail "sa_older does not tell which release is the older"
# (when there is something to install over a release that is here: one that
# is older, or the same without the pin's fix)
(
    . ./frontend/sa-pin.sh
    sa_marker=$work/sa-marker
    printf 'VERSION=4.0.3\nPATCH=one.patch\nREASON=x\n' >files/spamassassin.pin
    sa_perl_version() { echo "$has /usr/local/share/perl/Mail/SpamAssassin.pm"; }
    current() { has=$1; if [ -n "$2" ]; then echo "PATCH=$2"; else echo "VERSION=$1"; fi >"$sa_marker"; sa_source_current; }
    current 4.0.3 one.patch && ! current 4.0.3 "" && ! current 4.0.3 other.patch \
        && ! current 4.0.2 one.patch && current 4.0.4 "" || exit 1
    sed -i.bak '/^PATCH=/d' files/spamassassin.pin
    current 4.0.3 "" && current 4.0.3 one.patch && ! current 4.0.2 "" || exit 2
    # (with a tag for the fixes, which the version has: 4.0.3-maia20261227)
    printf 'VERSION=4.0.3\nPATCH=one.patch\nPATCH_TAG=maia20261227\nREASON=x\n' >files/spamassassin.pin
    behind() { current "$1" "$2"; [ "$(sa_source_behind)" = "$3" ]; }
    behind 4.0.3-maia20261227 one.patch "" && behind 4.0.3-maia20270101 two.patch "" && behind 4.0.3-maia20261130 one.patch fixes \
        && behind 4.0.3 one.patch tag && behind 4.0.3 other.patch fixes && behind 4.0.3 "" fixes && behind 4.0.2 one.patch release \
        && behind 4.0.4 "" "" && behind 4.0.2-maia20261130 one.patch release && behind 4.0.10-maia20270301 x "" || exit 3
    [ "$(sa_full):$(sa_patched)" = "4.0.3-maia20261227:4.0.3-maia20261227, patched" ] || exit 4
    ! sa_older 4.0.3-maia20261227 4.0.3 && sa_older 4.0.1 4.0.3-maia20261227 && sa_older 4.0.3-maia20261227 4.0.4
) && ok "a release that is here is installed again when it is older than the pin's, or the same without the pin's fix" \
    || fail "sa_source_current does not tell when a release is to be installed again"
rm -f "$work/sa-marker" files/spamassassin.pin.bak
# (when the lists of packages leave the system's package out: a release is
# here, or the upgrade is about to install it again for a newer Perl)
(
    . ./frontend/sa-pin.sh
    sa_source_here() { [ "$here" = 1 ]; }
    here=1; sa_no_package || exit 1
    here=0; ! sa_no_package || exit 1
    sa_do=move; ! sa_no_package || exit 1
    sa_do=switch; sa_no_package || exit 1
    sa_do=again; sa_no_package || exit 1
    sa_do=; sa_lock_stays=1; sa_no_package
) && ok "the system's package is left out where a release is here or about to be installed, and where the package is locked" \
    || fail "sa_no_package does not tell when the system's package is to be left out"
# (when the system's package is the one to have: it is newer than the pin's
# release, or the same where the pin adds nothing to it)
(
    . ./frontend/sa-pin.sh
    printf 'VERSION=4.0.3\nPATCH=one.patch\n' >files/spamassassin.pin
    sa_package_ahead 4.0.4 && ! sa_package_ahead 4.0.3 && ! sa_package_ahead 4.0.2 && ! sa_package_ahead "" || exit 1
    echo 'VERSION=4.0.3' >files/spamassassin.pin
    sa_package_ahead 4.0.4 && sa_package_ahead 4.0.3 && ! sa_package_ahead 4.0.2
) && ok "the system's package is what is used when it is newer than the pin's release, or the same without fixes to add" \
    || fail "sa_package_ahead does not tell when the system's package is the one to have"
# (this system is one that frontend/sa-system.sh knows, with a folder for
# Perl's modules that Perl looks in. FreeBSD and NetBSD have no Perl before
# the installer's packages)
if ! command -v perl >/dev/null 2>&1; then
    echo "skip - the folder SpamAssassin's release goes to: there is no Perl here yet"
elif ( . ./frontend/sa-pin.sh
       [ -n "$sa_pm" ] && _l=$(sa_lib) && [ -n "$_l" ] && perl -e 'my $l = shift; exit !grep { $_ eq $l } @INC' "$_l" ); then
    ok "this system's package manager is known, and Perl looks in the folder the release goes to ($(. ./frontend/sa-pin.sh; echo "$sa_pm, $(sa_lib)"))"
else
    fail "frontend/sa-system.sh does not know this system, or Perl does not look in the folder the release goes to"
fi
sa_fix=$(sed -n 's/^PATCH=//p' "$tree/files/spamassassin.pin")
fixes=$(sed -n 's/^PATCH_FIXES=//p' "$tree/files/spamassassin.pin")
if [ -n "$sa_fix" ]; then
    [ -f "$tree/files/$sa_fix" ] && [ -n "$(sed -n 's/^PATCH_REASON=//p' "$tree/files/spamassassin.pin")" ] \
        && ok "the fix the pin names is in files/ ($sa_fix), and the pin says what it is for" \
        || fail "the pin names a fix, $sa_fix, that is not in files/, or does not say what it is for"
    # (its first lines list them, each with its revision)
    [ "$(sed -n '/^--- /q; s/^ *r[0-9][0-9]* *bug .*/fix/p' "$tree/files/$sa_fix" | wc -l | tr -d ' ')" = "$fixes" ] \
        && ok "and has as many fixes as the pin says, $fixes" || fail "the patch does not list the $fixes fixes the pin says it has"
fi
# (what it is called, against a system's package of the same number, of an
# earlier one, of a newer one, and with a pin that adds nothing)
said() {
    ( . ./frontend/sa-pin.sh
      sa_offer "This host has the system's SpamAssassin" "$1"; echo; sa_offer_ask
      echo "SpamAssassin $(sa_patched_fixes ,) replaces $(sa_theirs "$1")"; sa_ours )
}
printf 'VERSION=4.0.3\nPATCH=x\nPATCH_FIXES=11\nPATCH_REASON=bugs\nREASON=fixes 60 security issues\n' >files/spamassassin.pin
said 4.0.3 >out
grep -q "the system's SpamAssassin 4.0.3, without these fixes. Maia's is 4.0.3 patched with 11 fixes" out && ! grep -q 'security issues' out \
    && grep -q '^Install the patched SpamAssassin 4.0.3?$' out \
    && grep -q "^SpamAssassin 4.0.3, patched (11 fixes), replaces the system's unpatched 4.0.3\$" out \
    && grep -q "^Maia's patched SpamAssassin 4.0.3\$" out && said 4.0.1 | grep -q 'And 4.0.3 itself fixes 60 security issues' \
    && ok "the question tells the patched 4.0.3 from the system's own 4.0.3" || { fail "the question does not tell the patched 4.0.3 from the system's:"; cat out; }
( . ./frontend/sa-pin.sh; [ "$(sa_theirs 4.0.4)" = "the system's 4.0.4" ] ) || fail "a newer package is called unpatched"
sed -i.bak '/^PATCH/d' files/spamassassin.pin
said 4.0.2 >out
! grep -q -i patch out && grep -q "^Install Maia's SpamAssassin 4.0.3?\$" out && grep -q "^SpamAssassin 4.0.3 replaces the system's 4.0.2\$" out \
    && ok "and says nothing of a patch when the pin has none" || { fail "with a pin that has no patch:"; cat out; }
rm -f files/spamassassin.pin.bak
# (a package that is locked: found, unlocked and locked, with pkg and with
# apt, each played by a script here)
mkdir -p stubs
cat >stubs/pkg <<'STUB'
#!/bin/sh
case "$1" in
query) grep -c -x "$3" locks ;;
lock) echo "$3" >>locks ;;
unlock) grep -v -x "$3" locks >locks.new; mv locks.new locks ;;
esac
STUB
cat >stubs/apt-mark <<'STUB'
#!/bin/sh
case "$1" in
showhold) cat locks ;;
hold) echo "$2" >>locks ;;
unhold) grep -v -x "$2" locks >locks.new; mv locks.new locks ;;
esac
STUB
# (dpkg's word for a package that is on hold is not "install")
cat >stubs/dpkg-query <<'STUB'
#!/bin/sh
for p in "$@"; do :; done
case "$p" in
held) echo "hold ok installed" ;;
here) echo "install ok installed" ;;
gone) echo "deinstall ok config-files" ;;
*) exit 1 ;;
esac
STUB
chmod +x stubs/pkg stubs/apt-mark stubs/dpkg-query
(
    . ./frontend/sa-pin.sh
    PATH=$PWD/stubs:$PATH
    sa_packages_here() { echo "spamassassin sa-compile"; }
    for sa_pm in pkg apt; do
        echo other >locks
        [ -z "$(sa_packages_locked)" ] || exit 1
        sa_packages_lock on spamassassin && [ "$(sa_packages_locked)" = spamassassin ] || exit 1
        sa_packages_lock on sa-compile && [ "$(sa_packages_locked)" = "spamassassin sa-compile" ] || exit 1
        sa_packages_lock off spamassassin sa-compile && [ -z "$(sa_packages_locked)" ] && [ "$(cat locks)" = other ] || exit 1
    done
    sa_pm=apt; sa_pkg_here held && sa_pkg_here here && ! sa_pkg_here gone && ! sa_pkg_here never || exit 1
    sa_pm=dnf; [ -z "$(sa_packages_locked)" ]
) >out 2>&1 && ok "a package of SpamAssassin that is locked (pkg lock) or on hold (apt-mark hold) is found, unlocked and locked again" \
    || { fail "locked packages of SpamAssassin are not found, or not unlocked and locked:"; cat out; }
rm -rf locks locks.new stubs
# (which may be unlocked: with questions, which say so; unattended, with the
# line UPGRADE_UNLOCK)
(
    . "./$(uname | tr '[:upper:]' '[:lower:]')/scripts/installer-lib.sh"; . ./frontend/sa-source.sh
    rm -f installer.tmpl
    UNATTENDED=0; sa_unlock_ok || exit 1
    UNATTENDED=1; ! sa_unlock_ok || exit 1
    echo UPGRADE_UNLOCK >installer.tmpl; sa_unlock_ok
) >out 2>&1 && ok "unattended, that takes a line UPGRADE_UNLOCK" || { fail "sa_unlock_ok does not tell when a package may be unlocked:"; cat out; }
rm -f installer.tmpl
( . ./frontend/sa-pin.sh; sa_needed_way "sa-utils"; echo; sa_needed_way "sa-utils other-one"; echo; sa_needed_way "other-one" ) >out 2>&1
[ "$(grep -c '^  pkg delete sa-utils$' out)" = 2 ] && [ "$(grep -c '^  ./install --help rules$' out)" = 2 ] \
    && [ "$(grep -c 'other-one' out)" = 2 ] && [ "$(grep -c 'run ./install again' out)" = 3 ] \
    && ok "a package that needs the system's SpamAssassin: what to do about it, and that sa-utils can go" \
    || { fail "what is said of packages that need the system's SpamAssassin:"; cat out; }
cp_pin
if [ -n "$(. ./frontend/sa-pin.sh; sa_package_needed_by)" ]; then
    echo "skip - the question about SpamAssassin: another package here needs the system's package"
elif ( . ./frontend/sa-pin.sh; sa_source_here ); then
    echo "skip - the question about SpamAssassin: this host has a release from the installer already"
    # (it stays one, unasked)
    answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nyes\n'
    [ "$status" = 0 ] && has 'SPAMASSASSIN=source' && ! shown "Install the patched SpamAssassin" \
        && shown "SpamAssassin: Maia's" && shown ", as now" \
        && ok "a host that has a release from the installer: not asked, and it stays one (SPAMASSASSIN=source)" \
        || { fail "a host that has a release from the installer (status $status):"; cat installer.tmpl 2>&1; tail -n 8 err; }
elif ( . ./frontend/sa-pin.sh; sa_package_ahead "$(sa_package_version)" ); then
    fail "the system's package of SpamAssassin here is newer than the pin's release: the pin is to be moved on"
else
    # (yes as it comes)
    answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\n\nyes\n'
    [ "$status" = 0 ] && has 'SPAMASSASSIN=source' && shown "Install the patched SpamAssassin $pinned-$_tag?" \
        && shown "SpamAssassin: $pinned-$_tag, patched ($fixes fixes); it replaces the" && shown "no longer cover SpamAssassin" \
        && shown "Maia recommends it" \
        && ok "the question is asked, and Enter is yes (SPAMASSASSIN=source)" \
        || { fail "the question about SpamAssassin, answered with Enter (status $status):"; cat installer.tmpl 2>&1; tail -n 8 err; }
    answers '\n\n\n\ns3cret\ns3cret\nmx.example.com\n\n\n\n\nn\nyes\n'
    [ "$status" = 0 ] && has 'SPAMASSASSIN=package' && shown "SpamAssassin: the system's package" \
        && ok "answered with no: SPAMASSASSIN=package" \
        || { fail "the question about SpamAssassin, answered with no (status $status):"; cat installer.tmpl 2>&1; tail -n 8 err; }
    # (the web interface alone, without the maintenance jobs: no SpamAssassin
    # goes on that host)
    answers '2\n2\n\ndb.example.com\n\n\n\n\npw1\nweb.example.com\n\nyes\n'
    [ "$status" = 0 ] && has 'PARTS=web' && ! grep -q '^SPAMASSASSIN=' installer.tmpl && ! shown "patched" \
        && ok "the web interface alone: SpamAssassin is not asked about" \
        || { fail "SpamAssassin was asked about for the web interface alone (status $status):"; cat installer.tmpl 2>&1; tail -n 5 err; }
fi
# installer.tmpl's line, as an unattended install has it: source, package, or
# none, which is source; and what each leads to
check() {
    ( UNATTENDED=1; . "./$(uname | tr '[:upper:]' '[:lower:]')/scripts/installer-lib.sh"; . ./frontend/sa-source.sh
      sa_tmpl_check || exit 9; if sa_source_wanted; then echo wanted; else echo kept; fi ) >out 2>&1
}
for _l in source:wanted none:wanted package:kept; do
    if [ "${_l%%:*}" = none ]; then : >installer.tmpl; else echo "SPAMASSASSIN=${_l%%:*}" >installer.tmpl; fi
    check && [ "$(tail -n 1 out)" = "${_l#*:}" ] \
        && ok "SPAMASSASSIN=${_l%%:*}: $( [ "${_l#*:}" = wanted ] && echo "Maia's patched SpamAssassin" || echo "the system's package" )" \
        || { fail "SPAMASSASSIN=${_l%%:*} is not taken for what it is:"; cat out; }
done
echo "SPAMASSASSIN=sauce" >installer.tmpl
check && fail "SPAMASSASSIN=sauce was taken" || ok "SPAMASSASSIN=sauce is refused"
rm -rf files installer.tmpl

# 17b. FreeBSD's locked packages in the way of the installer's "pkg install"
#      lines (freebsd/scripts/pkg-locks.sh), with a pkg played by a script:
#      it refuses a line with a locked package, as pkg does
mkdir -p stubs
cat >stubs/pkg <<'STUB'
#!/bin/sh
echo "pkg $*" >>calls
case "$1" in
-N) exit 0 ;;
query) sed 's/^/1 /' locks ;;
lock) echo "$3" >>locks ;;
unlock) grep -v -x "$3" locks >locks.new; mv locks.new locks ;;
info) exit 0 ;;
install)
    shift
    for p in "$@"; do
        if grep -q -x -e "$p" locks; then echo "pkg: $p-1.2_3 is locked and may not be modified"; exit 1; fi
    done
    case " $* " in *" fails "*) exit 3 ;; esac
    ;;
esac
STUB
chmod +x stubs/pkg
locks_try() {
    ( . "./$(uname | tr '[:upper:]' '[:lower:]')/scripts/installer-lib.sh"
      UNATTENDED=$1; shift; PATH=$PWD/stubs:$PATH
      . "$tree/freebsd/scripts/pkg-locks.sh"
      pkg "$@" ) >out 2>&1
}
: >locks; : >calls
locks_try 0 install -y git && ! grep -q -e ' -n' -e lock calls \
    && ok "nothing is locked: pkg install runs as it is" || { fail "with nothing locked:"; cat calls out; }
printf 'p5-one\np5-two\nother\n' >locks; : >calls
locks_try 0 install -y p5-one git p5-two && [ "$(sort locks | tr '\n' ' ')" = "other p5-one p5-two " ] \
    && grep -q '^pkg install -y p5-one git p5-two$' calls && ! grep -q 'unlock -y other' calls \
    && grep -q 'unlocked for this: p5-one p5-two' out && grep -q 'locked again: p5-one p5-two' out \
    && ok "what is in the way is unlocked for the line and locked again, and nothing else is" \
    || { fail "locked packages in the way:"; cat locks calls out; }
printf 'p5-one\n' >locks
locks_try 0 install -y p5-one fails
[ $? = 3 ] && [ "$(cat locks)" = p5-one ] && ok "also when pkg fails, whose status is kept" || { fail "when pkg fails:"; cat locks out; }
: >installer.tmpl
locks_try 1 install -y p5-one && fail "unattended, it went on without UPGRADE_UNLOCK" \
    || { [ "$(cat locks)" = p5-one ] && grep -q 'UPGRADE_UNLOCK' out && ok "unattended, without UPGRADE_UNLOCK: pkg refuses, and why is said" \
        || { fail "unattended, without UPGRADE_UNLOCK:"; cat locks out; }; }
echo UPGRADE_UNLOCK >installer.tmpl
locks_try 1 install -y p5-one && [ "$(cat locks)" = p5-one ] && ok "with it, it goes on, and locks it again" || { fail "unattended, with UPGRADE_UNLOCK:"; cat locks out; }
: >calls
locks_try 0 delete -y p5-one && [ "$(cat calls)" = "pkg delete -y p5-one" ] && ok "any other use of pkg is as it was" || { fail "pkg delete:"; cat calls; }
rm -rf stubs locks locks.new calls installer.tmpl

# SpamAssassin's plugins that FreeBSD's package has off (frontend/
# sa-plugins.sh)
mkdir confdir
plugin_try() {
    ( ok() { echo "ok: $*"; }; warn() { echo "warning: $*"; }
      . "$tree/frontend/sa-plugins.sh"
      sa_confdir() { echo "$PWD/confdir"; }
      # shellcheck disable=SC2034
      sa_pm=$1; shift
      "$@" ) >out 2>&1
}
as_shipped() { printf '# Pyzor\n# loadplugin Mail::SpamAssassin::Plugin::Pyzor\n# Razor2\n# loadplugin Mail::SpamAssassin::Plugin::Razor2\n' >confdir/v310.pre; }
as_shipped
if plugin_try pkg sa_plugin_off Razor2 v310.pre && ! plugin_try apt sa_plugin_off Razor2 v310.pre \
        && plugin_try pkg sa_plugin_on Razor2 v310.pre Razor && grep -q '^ok: ' out \
        && [ "$(grep -c '^loadplugin' confdir/v310.pre)" = 1 ] && grep -q '^loadplugin .*::Razor2$' confdir/v310.pre \
        && ! plugin_try pkg sa_plugin_off Razor2 v310.pre && plugin_try pkg sa_plugin_off Pyzor v310.pre; then
    ok "a plugin that FreeBSD's package has off is put on, and no other one"
else
    fail "a plugin that FreeBSD's package has off is not put on as it should be:"; cat out confdir/v310.pre
fi
sed 's/^loadplugin/# loadplugin/' confdir/v310.pre >confdir/new && mv confdir/new confdir/v310.pre
plugin_try pkg sa_plugin_off Razor2 v310.pre && fail "one that was turned off again would be put on again" \
    || ok "one that was turned off again after that is left off"
as_shipped; echo 'loadplugin Mail::SpamAssassin::Plugin::Razor2' >confdir/own.pre
plugin_try pkg sa_plugin_off Razor2 v310.pre && fail "one that a file of the host's own loads is taken for off" \
    || ok "one that a file of the host's own loads is on"
rm -rf confdir out

exit $failed
