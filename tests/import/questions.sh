#!/bin/sh
# tests/import/questions.sh
#
# ./install --import up to the summary, without installing anything: old hosts
# laid out in folders (tests/import/old-host.sh), exported with maia-export,
# and the installer's questions with what was exported: which answers are
# proposed, what installer.tmpl gets, and what is kept for the install. Files
# that maia-export did not write are refused. And the unattended way.
#
# Run as root, from anywhere.
top=$(cd "$(dirname "$0")/../.." && pwd)
cd "$top" || exit 2
failed=0
note() { printf '\n=== %s\n' "$*"; }
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
case "$(uname -s)" in
FreeBSD) os=freebsd ;;
OpenBSD) os=openbsd ;;
NetBSD) os=netbsd ;;
*) os=linux ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/maia-import-test.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
tab=$(printf '\t')
for d in frontend linux freebsd openbsd netbsd upgrade; do ln -s "$top/$d" "$work/$d"; done
cd "$work" || exit 2
mkdir tmp stub home
MAIA_IMPORT_HOME=$work/home/maia-import
TMPDIR=$work/tmp
export MAIA_IMPORT_HOME TMPDIR

# --- the exports
cat >stub/postconf <<'X'
#!/bin/sh
main=$(ls "$MAIA_EXPORT_ROOT"/usr/local/etc/postfix/main.cf "$MAIA_EXPORT_ROOT"/etc/postfix/main.cf 2>/dev/null | head -n 1)
[ -n "$main" ] || exit 1
case "$1 ${2:-}" in
    "-h config_directory") printf '%s\n' "${main#"$MAIA_EXPORT_ROOT"}" | sed 's,/main.cf$,,' ;;
    "-h "*) sed -n "s/^$2 = //p" "$main" ;;
    "-n ") cat "$main" ;;
esac
X
printf '#!/bin/sh\ncase "$*" in *filter-pri*) printf "filter-pri.example.net mail is handled by 10 mx1.example.net.\\nfilter-pri.example.net mail is handled by 10 mx2.example.net.\\n" ;; esac\n' >stub/host
printf '#!/bin/sh\nexit 2\n' >stub/getent
chmod 755 stub/*
# export_host KIND HOST FOLDER
export_host() {
    [ -d "old/$1" ] || sh "$top/tests/import/old-host.sh" "$work/old/$1" "$1"
    mkdir -p "$3"
    PATH=$work/stub:$PATH MAIA_EXPORT_HOST=$2 MAIA_EXPORT_ROOT=$work/old/$1 MAIA_EXPORT_PS=$work/old/$1/ps \
        sh "$top/maia-export" --yes --out "$work/$3" >said 2>&1 || { fail "maia-export of $1:"; cat said; }
}
export_host freebsd-mxscan mx2.example.net site
export_host debian-webcron web1.example.com site
export_host freebsd-port mx1.example.net pool
export_host freebsd-mxscan mx2.example.net pool
export_host debian-all mail.example.org one
# one whose Postfix asks a database for its domains: once with an answer, once
# without
mkdir client
cat >client/psql <<X
#!/bin/sh
# (a stand-in for one of 8.3: what it was asked, and with which password)
case " \$* " in *" --help "*) echo "  -W  force password prompt"; exit 0 ;; *" -w "*) echo "psql: invalid option -- w" >&2; exit 1 ;; esac
{ echo "args: \$*"; echo "password: \$PGPASSWORD"; sed 's/^/sql: /'; } >>"$work/client/log"
[ ! -e "$work/client/away" ] || { echo "psql: could not connect to server: Connection refused" >&2; exit 2; }
if grep 'SELECT domain, transport' "$work/client/log" >/dev/null; then printf 'example.net\tsmtp:[mail.example.net]\nexample.com\tsmtp:[10.0.0.20]:2525\nplain.example\t\n'
else printf 'example.net\t1\nexample.com\t1\nplain.example\t1\n'; fi
X
chmod 755 client/psql
_path=$PATH
PATH=$work/client:$PATH MAIA_EXPORT_ASK=1
export PATH MAIA_EXPORT_ASK
export_host freebsd-sqlmx mx5.example.net sqlmx
touch client/away
export_host freebsd-sqlmx mx5.example.net sqlaway
PATH=$_path
unset MAIA_EXPORT_ASK

# answers ANSWERS [VAR=VALUE]: the questions, with the answers on standard input
answers() {
    rm -rf installer.tmpl "$MAIA_IMPORT_HOME"
    printf '%b' "$1" | env MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 "MAIA_RESCUE_RECORD=$work/none" "${2:-X=}" \
        sh "./$os/scripts/get-info.sh" >out 2>err
    status=$?
}
has() { grep -x -e "$1" installer.tmpl >/dev/null 2>&1; }
shown() { tr '\n' ' ' <err | tr -s ' ' | grep -F -e "$1" >/dev/null; }
# role ROLE HOST: which host's that part is
role() { grep -x -e "$1$tab$2" "$MAIA_IMPORT_HOME/used" >/dev/null 2>&1; }
tell() { cat installer.tmpl 2>&1; tail -n 25 err; }

note "one new host for an old site of two"
# (first host; it goes on with the old database; everything else is here; the
# server, by the name it had; the names; the
# mail domain and where it goes; the domains)
answers '1\n2\n\n\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'PARTS=mx scan web cron' && has 'IMPORT=.*maia-import' && has 'DBSERVER=10.9.8.7' && has 'DBTYPE=mysql' \
    && has 'MAILDOMAIN=example.net' && has 'DELIVERY=server' && has 'NEXTHOP=mail.example.net' && has 'FQDN=mx.example.org' \
    && has 'IMPORT_DOMAINS=yes' && has 'IMPORT_DB=keep' && ! has 'DB_LOAD_TABLES=yes' && shown "- example.com: to smtp:[10.0.0.20]:2525" \
    && shown "Database: the old Maia Mailguard's, maia on 10.9.8.7 (MariaDB or MySQL), account maia. Its layout is brought up to date"; then
    ok "the old hosts' answers are proposed, and Enter takes them"
else fail "one new host for two old ones: (status $status)"; tell; fi
if shown "mx2.example.net: scanner, mail server" && shown "web1.example.com: web interface, maintenance jobs (Debian GNU/Linux 11" \
    && shown "web1.example.com used the database maia on 10.9.8.7, and others another one: mx2.example.net (maia on sql1.example.net)" \
    && shown "The old mail server was mx2.example.net." && shown "took mail for 2: example.net, example.com." && shown "sent it on to mail.example.net" \
    && shown "It takes over the settings of an earlier one, from mx2.example.net, web1.example.com."; then
    ok "it says which hosts they are, and what each was"
else fail "what is said of the old hosts:"; cat err; fi
_pw=$(sed -n "s/^password$tab//p" "$MAIA_IMPORT_HOME/web1.example.com/database")
if [ -n "$_pw" ] && has "MAIAPASS=$_pw" && ! grep -F -e "$_pw" out err >/dev/null; then ok "the database's password is the old one's, and is not shown"; else fail "the password:"; tell; fi
if role filter mx2.example.net && role postfix mx2.example.net && role spamassassin mx2.example.net && role maia web1.example.com && role web web1.example.com \
    && role templates web1.example.com && role cron web1.example.com && role database web1.example.com; then
    ok "each part's settings are those of the host that had it"
else fail "which host each part is of:"; cat "$MAIA_IMPORT_HOME/used"; fi
if [ -f "$MAIA_IMPORT_HOME/mx2.example.net/maiad.conf" ] && [ "$(cut -f 1,2 "$MAIA_IMPORT_HOME/domains" | tr '\t\n' '= ')" = "example.net=smtp:[mail.example.net] example.com=smtp:[10.0.0.20]:2525 " ] \
    && [ -z "$(find "$MAIA_IMPORT_HOME" -perm -040 -o -perm -004 -o -perm -010)" ]; then
    ok "they are kept for the install, for root alone, with the domains and where each one's mail went"
else fail "what is kept:"; ls -lR "$MAIA_IMPORT_HOME"; cat "$MAIA_IMPORT_HOME/domains"; fi
if [ -z "$(ls -A tmp)" ]; then ok "nothing is left in the temporary folder"; else fail "left behind: $(ls -A tmp)"; fi
if grep 'blocklists that were asked.*zen.spamhaus.org' "$MAIA_IMPORT_HOME/text" >/dev/null && grep 'message_size_limit' "$MAIA_IMPORT_HOME/text" >/dev/null; then
    ok "what else Postfix had there is listed"
else fail "the list of Postfix's settings:"; cat "$MAIA_IMPORT_HOME/text"; fi

note "other ways"
answers '1\n2\n\n\nmx.example.org\n\n\n\n\n\nno\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" != 0 ] && [ ! -e "$MAIA_IMPORT_HOME" ] && [ ! -e installer.tmpl ] && [ -z "$(ls -A tmp)" ]; then
    ok "no at the summary: nothing is kept of it"
else fail "no at the summary (status $status):"; ls -A tmp home; fi
# the choice in the menu, a folder that is not there, one without exports, and
# then the right one
mkdir -p none
answers "3\n$work/nowhere\n$work/none\n$work/site\n1\n2\n\n\nmx.example.org\n\n\n\n\n\nyes\n"
if [ "$status" = 0 ] && has 'IMPORT=.*maia-import' && has 'NEXTHOP=mail.example.net' && shown "There is no $work/nowhere" && shown "There is no file of maia-export's in $work/none"; then
    ok "it can be chosen in the menu too, and a folder without exports is asked for again"
else fail "chosen in the menu (status $status):"; tell; fi
# (the first host; its database, copied, from a server that does not answer, so
# later; everything on this one, with its own database)
answers '\n1\n127.0.0.1\n4\n\n\n\n\npw1\npw1\nmx.example.org\n\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/one"
if [ "$status" = 0 ] && has 'PARTS=database mx scan web cron' && has 'IMPORT_DB=later' && has DB_INSTALL && has 'DBNAME=maia' && has 'MAILDOMAIN=example.org' && has 'NEXTHOP=10.0.0.9'; then
    ok "one old host with everything: everything on the new one, too"
else fail "one host with everything (status $status):"; tell; fi
# (joining, as the web interface; nothing is asked about mail)
answers '2\n2\n\nnewdb.example.org\n\n\n\n\npw2\nweb.example.org\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'PARTS=web' && has 'DBSERVER=newdb.example.org' && has 'DBNAME=maia' && has 'MAIAPASS=pw2' && has 'IMPORT=.*' && ! has 'DB_LOAD_TABLES=yes'; then
    ok "one more new host of that site, with the new one's database"
else fail "joining with the old settings (status $status):"; tell; fi

note "the old database"
# (copied: the server is asked for, and one that does not answer can be gone on
# with; the new one's server, kind, port, name, account and password)
answers '1\n1\n127.0.0.1\n3\n2\n\nnewdb.example.org\n2\n\n\n\npw3\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'IMPORT_DB=copy' && ! has 'IMPORT_DB_FROM=.*' && has 'DBSERVER=newdb.example.org' && has 'DBTYPE=pgsql' && has 'MAIAPASS=pw3' && has 'DB_LOAD_TABLES=yes' \
    && shown "Nothing on 127.0.0.1 takes this host's connection" && shown "Copied into it: the old one, maia on 127.0.0.1" \
    && [ "$(sed "s/^password$tab.*/password/" "$MAIA_IMPORT_HOME/old-database" | tr '\t\n' '= ')" = "type=mysql host=127.0.0.1 port=3306 name=maia user=maia password there=10.9.8.7 " ]; then
    ok "it is copied into one of the other kind, on another server"
else fail "a copy (status $status):"; cat "$MAIA_IMPORT_HOME/old-database"; tell; fi
if grep -F -e "$_pw" out err installer.tmpl >/dev/null; then fail "the old password is shown, or in installer.tmpl"; else ok "the old one's password is only in the file that the copy reads"; fi
# (the same name on the same server is refused)
answers '1\n1\n127.0.0.1\n3\n2\n\n127.0.0.1\n1\n\nmaia\nmaia_new\n\npw3\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'DBNAME=maia_new' && has 'IMPORT_DB=copy' && shown "is the old Maia Mailguard's database itself"; then ok "the old one is not taken for the new one"; else fail "the old one as the new one (status $status):"; tell; fi
answers '1\n3\n2\n\nnewdb.example.org\n\n\n\n\npw3\nmx.example.org\n\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'IMPORT_DB=later' && [ -s "$MAIA_IMPORT_HOME/old-database" ] && shown "It begins empty: the old one can be copied later, with ./install --import-db"; then ok "or left for later, with how to reach it kept"; else fail "an empty one (status $status):"; ls "$MAIA_IMPORT_HOME"; tell; fi
# (a web interface alone, as the first host, has not got the scripts for it)
answers '1\n1\n127.0.0.1\n3\n4\nno\nnewdb.example.org\n\n\n\n\npw3\nweb.example.org\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
if [ "$status" = 0 ] && has 'PARTS=web' && ! has 'IMPORT_DB=.*' && shown "The old one is copied into it by the first host with the mail server or the maintenance jobs"; then ok "a host without Maia's scripts leaves it to the next one"; else fail "a web interface alone (status $status):"; tell; fi
# (where the server answers, nothing is said of it; and a dump can be chosen)
cat >listen.pl <<'X'
use IO::Socket::INET;
my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 3306, Listen => 5, ReuseAddr => 1) or exit 1;
print "ready\n"; close STDOUT; while (my $c = $s->accept) { close $c }
X
listener=
if perl -MIO::Socket::INET -e 1 2>/dev/null; then
    perl listen.pl >listening 2>/dev/null &
    listener=$!
    sleep 2
fi
if grep ready listening >/dev/null 2>&1; then
    answers '1\n1\n127.0.0.1\n2\n\nnewdb.example.org\n2\n\n\n\npw3\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/site"
    if [ "$status" = 0 ] && has 'IMPORT_DB=copy' && ! shown "does not answer"; then ok "a server that answers"; else fail "a server that answers (status $status):"; tell; fi
fi

note "old hosts that differ, and one of several filters"
answers '1\n1\n2\n2\n\nsql1.example.net\nmx1.example.org\nweb.example.org\n\n\nmail.example.org\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/pool"
if [ "$status" = 0 ] && shown "Which old host counts?" && role filter mx1.example.net && role postfix mx1.example.net && role spamassassin mx2.example.net \
    && has 'PARTS=mx scan' && has 'DBSERVER=sql1.example.net' && has 'DBTYPE=pgsql' && has 'MAILDOMAIN=example.net'; then
    ok "two mail servers that are set up differently: it asks which one counts"
else fail "two hosts that differ (status $status):"; cat "$MAIA_IMPORT_HOME/used"; tell; fi
if shown "mx1.example.net handed mail to mx2.example.net. Here, each mail server has its own scanner"; then
    ok "a filter that was several hosts: it says that each mail server has its own here"
else fail "what is said of the filter:"; cat err; fi

note "an old Postfix that asked a database for its domains"
answers '1\n2\n\n\n\nmx5.example.org\nweb.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/sqlmx"
if [ "$status" = 0 ] && has 'MAILDOMAIN=example.net' && has 'NEXTHOP=mail.example.net' && [ "$(cut -f 1,2 "$MAIA_IMPORT_HOME/domains" | tr '\t\n' '= ')" = "example.net=smtp:[mail.example.net] example.com=smtp:[10.0.0.20]:2525 plain.example= " ] \
    && tr '\n' ' ' <"$MAIA_IMPORT_HOME/text" | tr -s ' ' | grep "were in a database that it asked (pgsql:/usr/local/etc/postfix/relaydomains.cf, pgsql:/usr/local/etc/postfix/routes.cf).*not among its maps: /usr/local/etc/postfix/canonical (canonical_maps: only its table is there" >/dev/null; then
    ok "they are taken like those from files"
else fail "domains from a database (status $status):"; cat "$MAIA_IMPORT_HOME/domains" "$MAIA_IMPORT_HOME/text"; tell; fi
answers '1\n2\n\n\n\nmx5.example.org\nweb.example.org\nexample.net\n\nmail.example.net\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/sqlaway"
if [ "$status" = 0 ] && [ ! -s "$MAIA_IMPORT_HOME/domains" ] && tr '\n' ' ' <"$MAIA_IMPORT_HOME/text" | tr -s ' ' | grep "relay_domains asks a database (pgsql:/usr/local/etc/postfix/relaydomains.cf): its domains could not be listed. db5.example.net:5433 did not answer it: .* Look them up there" >/dev/null; then
    ok "where that database did not answer, it is said, with what to do"
else fail "a database that was away (status $status):"; cat "$MAIA_IMPORT_HOME/text"; tell; fi

note "an export with a dump of the database"
mkdir dumped
( cd old && rm -rf with && mkdir with && cd with && gzip -dc "$work/one/"maia-export-*.tar.gz | tar xf - && echo "-- a dump" | gzip >maia-export-mail.example.org/database.sql.gz \
    && tar cf - maia-export-mail.example.org | gzip >"$work/dumped/maia-export-mail.example.org-20270101.tar.gz" )
answers '\n1\n127.0.0.1\n2\n\n\n\n\npw1\npw1\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/dumped"
if [ "$status" = 0 ] && has 'IMPORT_DB=copy' && has 'IMPORT_DB_FROM=dump' && shown "Copied into it: the dump of the old one, maia, exported with mail.example.org" && [ "$(cat "$MAIA_IMPORT_HOME/mail.example.org/archive")" = "$work/dumped/maia-export-mail.example.org-20270101.tar.gz" ] \
    && [ ! -e "$MAIA_IMPORT_HOME/mail.example.org/database.sql.gz" ] && [ -f "$MAIA_IMPORT_HOME/mail.example.org/maia.conf" ]; then
    ok "the dump stays where it is until it is needed, and its file is remembered"
else fail "an export with a dump (status $status):"; ls -R "$MAIA_IMPORT_HOME" | head -20; tell; fi

if grep ready listening >/dev/null 2>&1; then
    answers '\n1\n127.0.0.1\n2\n\n\n\n\npw1\npw1\nmx.example.org\n\n\n\n\n\nyes\n' "MAIA_INSTALL_IMPORT=$work/dumped"
    if [ "$status" = 0 ] && has 'IMPORT_DB_FROM=dump' && shown "The server has what came since"; then ok "where both are there, it asks which"; else fail "a server and a dump (status $status):"; tell; fi
    kill "$listener" 2>/dev/null
fi

note "files that maia-export did not write"
# bad WHAT: an export made of the folder "bad", as FOLDER/maia-export-...
bad() {
    rm -rf refused; mkdir refused
    ( cd bad && tar cf - ${2:-*} ) | gzip >refused/maia-export-bad.example.net-20260101.tar.gz
    answers '' "MAIA_INSTALL_IMPORT=$work/refused"
    if [ "$status" != 0 ] && grep -E -e "$3" out err >/dev/null && [ ! -e installer.tmpl ] && [ -z "$(ls -A tmp)" ]; then ok "$1"; else fail "$1 (status $status):"; cat out err; ls -A tmp; fi
}
fresh() { rm -rf bad; mkdir -p "bad/maia-export-bad.example.net"; printf 'format\t%s\nhost\tbad.example.net\nparts\tscan\n' "${1:-1}" >bad/maia-export-bad.example.net/manifest; }
fresh; ln -s /etc/passwd bad/maia-export-bad.example.net/maiad.conf; bad "a link in it is refused" '*' "holds something else"
fresh; echo x >bad/other; bad "something beside its folder is refused" '*' "holds something else"
fresh; mkdir bad/maia-export-bad.example.net/a; bad "a way out of its folder is refused" 'maia-export-bad.example.net/a/../manifest maia-export-bad.example.net' "holds something else|cannot be unpacked"
fresh 2; bad "one in a newer format is refused" '*' "newer maia-export"
mkdir -p refused; echo nonsense >refused/maia-export-bad.example.net-20260101.tar.gz
answers '' "MAIA_INSTALL_IMPORT=$work/refused"
if [ "$status" != 0 ] && grep 'cannot be unpacked' out err >/dev/null; then ok "a file that is no archive is refused"; else fail "a file that is no archive (status $status):"; cat out err; fi

note "the option"
opts() { ( cd "$top" && MAIA_INSTALL_FROM=$work && export MAIA_INSTALL_FROM && . ./frontend/options.sh && options_read "$@" && echo "$opt_do:$MAIA_INSTALL_IMPORT" | tr '\n' '|' ) 2>opts.err; }
if [ "$(opts --import site --text)" = "install:$work/site|" ] && [ "$(opts --import site one "$work/pool" --verbose)" = "install:$work/site|$work/one|$work/pool|" ] \
    && [ "$(opts --import=site --import=one)" = "install:$work/site|$work/one|" ]; then ok "--import takes a folder or several paths, from where ./install was called"; else fail "--import: $(opts --import site --text) $(opts --import site one "$work/pool" --verbose)"; cat opts.err; fi
if ! opts --import >/dev/null && ! opts --import --text >/dev/null && ! opts --import nowhere >/dev/null && grep "there is no 'nowhere'" opts.err >/dev/null; then ok "without a path, or with one that is not there, it is refused"; else fail "--import with nothing:"; cat opts.err; fi

if [ "$(opts --import-db)" = "import-db:|" ] && [ "$(opts --import-db --import site --unattended)" = "import-db:$work/site|" ]; then ok "--import-db is another one, alone or with a path"; else fail "--import-db: $(opts --import-db) $(opts --import-db --import site)"; cat opts.err; fi

note "an unattended install"
unattended() {
    rm -rf "$MAIA_IMPORT_HOME"
    printf 'HOST=mx\nFQDN=mx.example.org\nDOMAIN=example.org\nDBSERVER=db\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=pw\nWEBSRV=mx.example.org\nPARTS=mx scan\n%b' "$1" >installer.tmpl
    env MAIA_INSTALL_UNATTENDED=1 "${2:-X=}" "$shell" "./$os/scripts/get-info.sh" >out 2>&1 </dev/null
    status=$?
}
# (on Linux it is a script of bash)
if [ "$os" = linux ]; then shell=bash; else shell=sh; fi
if command -v "$shell" >/dev/null 2>&1; then
    unattended "IMPORT=$work/site\n"
    if [ "$status" = 0 ] && role filter mx2.example.net && role web web1.example.com; then ok "IMPORT in installer.tmpl"; else fail "IMPORT in installer.tmpl (status $status):"; cat out; fi
    unattended "" "MAIA_INSTALL_IMPORT=$work/site"
    if [ "$status" = 0 ] && role filter mx2.example.net && has "IMPORT=$MAIA_IMPORT_HOME"; then ok "the option --import"; else fail "--import, unattended (status $status):"; cat out installer.tmpl; fi
    unattended "IMPORT=$work/pool\n"
    if [ "$status" != 0 ] && grep 'IMPORT_FIRST=' out >/dev/null; then ok "hosts that differ: it stops, and says how to name one"; else fail "hosts that differ, unattended (status $status):"; cat out; fi
    unattended "IMPORT=$work/pool\nIMPORT_FIRST=mx2.example.net\n"
    if [ "$status" = 0 ] && role filter mx2.example.net; then ok "IMPORT_FIRST names it"; else fail "IMPORT_FIRST (status $status):"; cat out; fi
    unattended "IMPORT=$work/nowhere\n"
    if [ "$status" != 0 ] && grep 'is not there' out >/dev/null; then ok "a path that is not there is refused"; else fail "a path that is not there (status $status):"; cat out; fi
fi

echo
if [ "$failed" = 0 ]; then echo "All of it passed."; else echo "Something failed."; exit 1; fi
