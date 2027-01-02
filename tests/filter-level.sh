#!/bin/sh
# tests/filter-level.sh
#
# How mail is filtered for the mail domain of a new install (FILTER_LEVEL;
# maia_filter and maia_domain_filter, installer-lib.sh): the domain gets one of
# the web interface's protection levels, and nothing else in the database
# changes; above all not the system default, by which mail to other people's
# domains is judged. Needs Perl's DBD::SQLite, for a database of its own.
set -u
cd "$(dirname "$0")/.." || exit 2
tree=$PWD
failures=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/maia-filter-test.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' 0
perl -MDBD::SQLite -e 1 2>/dev/null || { echo "Perl's DBD::SQLite is needed"; exit 2; }
set="virus_lover spam_lover banned_files_lover bad_header_lover bypass_virus_checks bypass_spam_checks bypass_banned_checks bypass_header_checks discard_viruses discard_spam discard_banned_files discard_bad_headers spam_modifies_subj spam_tag_level spam_tag2_level spam_kill_level"
printf '$dsn = "dbi:SQLite:dbname=%s/db"; $username = ""; $password = ""; 1;\n' "$work" >"$work/maia.conf"
sql() { perl -MDBI -e 'my $d = DBI->connect("dbi:SQLite:dbname=$ARGV[0]/db", "", "", { RaiseError => 1 }); for (split /;/, $ARGV[1]) { next unless /\S/; my $s = $d->prepare($_); $s->execute; if ($s->{NUM_OF_FIELDS}) { while (my @r = $s->fetchrow_array) { print join(" ", map { $_ // "-" } @r), "\n" } } }' "$work" "$1"; }
# database: as files/maia-mysql.sql leaves it, and the domain, added as Maia adds
# one: with a policy of its own, like the default one
database() {
    rm -f "$work/db"
    sql "CREATE TABLE policy (id INTEGER PRIMARY KEY, policy_name TEXT, $(echo "$set" | sed 's/ /, /g'));
         CREATE TABLE users (id INTEGER PRIMARY KEY, email TEXT, policy_id INT)"
    for d in Default @example.com @old.example; do
        sql "INSERT INTO policy (policy_name, $(echo "$set" | sed 's/ /, /g')) VALUES ('$d', ${1:-'Y', 'Y', 'Y', 'Y', 'Y', 'Y', 'Y', 'Y', 'N', 'N', 'N', 'N', 'N', 999, 999, 999})"
    done
    sql "INSERT INTO users VALUES (1, '@.', 1); INSERT INTO users VALUES (2, '@example.com', 2); INSERT INTO users VALUES (3, '@old.example', 3)"
}
of() { sql "SELECT $(echo "$set" | sed 's/ /, /g') FROM policy WHERE policy_name = '$1'"; }
# lib TMPL COMMAND...: with such an installer.tmpl
lib() {
    printf '%b' "$1" >"$work/installer.tmpl"
    shift
    ( cd "$work" || exit 2; for d in linux frontend upgrade files; do [ -e "$d" ] || ln -s "$tree/$d" "$d"; done
      MAIA_INSTALL_UNATTENDED=1; export MAIA_INSTALL_UNATTENDED
      . ./linux/scripts/installer-lib.sh; "$@" ) >"$work/said" 2>&1
    status=$?
}
off="Y Y Y Y Y Y Y Y N N N N N 999 999 999"

# the levels, as config.php has them
for l in off low medium high; do
    want=$(sed -n "s/^ *'$l' *=> *array *(\(.*\)).*/\1/p" linux/cfg_tpl/config.php.tmpl | tr -d "' " | tr ',' ' ')
    database
    lib '' maia_filter maia.conf example.com "$l"
    if [ "$status" = 0 ] && [ -n "$want" ] && [ "$(of @example.com)" = "$want" ]; then ok "$l is the web interface's $l"; else fail "$l (status $status): $(of @example.com), where config.php has $want; $(cat "$work/said")"; fi
    if [ "$(of Default)" = "$off" ] && [ "$(of @old.example)" = "$off" ]; then ok "and nobody else's settings change"; else fail "other settings changed: $(of Default); $(of @old.example)"; fi
    lib '' maia_filter maia.conf example.com
    if [ "$(cat "$work/said")" = "$l" ]; then ok "and it is read as that"; else fail "it is read as $(cat "$work/said")"; fi
done
sql "UPDATE policy SET spam_kill_level = 6 WHERE id = 2"
lib '' maia_filter maia.conf example.com
[ "$(cat "$work/said")" = other ] && ok "one that somebody set otherwise is none of them" || fail "a level of one's own: $(cat "$work/said")"
lib '' maia_filter maia.conf nowhere.example medium
[ "$status" = 1 ] && grep "no settings of its own" "$work/said" >/dev/null && ok "a domain that is not there: it says so" || fail "no such domain (status $status): $(cat "$work/said")"

# which level a new domain gets: installer.tmpl, what Maia has for all, the level
gets() {
    database "$2"
    lib "$1" maia_domain_filter maia.conf example.com
    _now=$(lib "$1" maia_filter maia.conf example.com; cat "$work/said")
    if [ "$_now" = "$3" ]; then ok "$4: $3"; else fail "$4: $_now, where it is to be $3"; fi
}
gets 'DB_INSTALL\n' "" medium "a new database, and no answer"
gets 'DB_LOAD_TABLES=yes\n' "" medium "a new database on another server, and no answer"
gets 'DB_INSTALL\nFILTER_LEVEL=off\n' "" off "a new database, and off"
gets 'DB_INSTALL\nFILTER_LEVEL=high\n' "" high "a new database, and high"
gets 'DBSERVER=db.example.com\n' "" off "a host that joins, and no answer"
gets 'DBSERVER=db.example.com\nFILTER_LEVEL=low\n' "" low "a host that joins, and low"
gets 'DB_INSTALL\nIMPORT_DB=copy\n' "" off "an old database that was copied"
gets 'DB_KEPT=yes\n' "" off "one that rescue mode kept"
gets 'DB_LOAD_TABLES=yes\nDB_KEPT=yes\n' "" medium "one that rescue mode left empty"
gets 'DB_LOAD_TABLES=yes\n' "'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', 'N', -999, 5, 5" high "where Maia has more for all, and no answer"

# what --check goes by (filtered, upgrade/check.pl)
filtered() {
    perl -MDBI -e '
        open(my $f, "<", "upgrade/check.pl") or die; local $/; my $c = <$f>;
        my ($sub) = $c =~ /^(sub filtered \{.*?^\})/ms or die "no sub filtered";
        eval "$sub; 1" or die $@;
        my $on = filtered(DBI->connect("dbi:SQLite:dbname=$ARGV[0]/db", "", "", { RaiseError => 1 }), $ARGV[1]);
        print "spam $on->{spam}, viruses $on->{virus}\n"' "$work" "$1" 2>&1
}
database
lib '' maia_filter maia.conf example.com low
sql "INSERT INTO policy (id, policy_name, bypass_virus_checks, bypass_spam_checks) VALUES (9, 'joe', 'N', 'N'); INSERT INTO users VALUES (9, 'joe@example.com', 9)"
for c in "joe@example.com=spam 1, viruses 1=an address's own settings" "ann@Example.com=spam 0, viruses 1=its domain's" "ann@other.example=spam 0, viruses 0=those for all"; do
    w=${c#*=}
    if [ "$(filtered "${c%%=*}")" = "${w%%=*}" ]; then ok "--check goes by ${w#*=}"; else fail "--check, ${w#*=}: $(filtered "${c%%=*}")"; fi
done

echo
if [ "$failures" = 0 ]; then echo "all checks passed"; exit 0; fi
echo "$failures checks failed"
exit 1
