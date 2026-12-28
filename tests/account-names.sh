#!/bin/sh
# account-names.sh: maiadbtool.pl's --check-account-names,
# --migrate-account-names and --restore-account-names, on MySQL or MariaDB and
# on PostgreSQL alike: what they say to a person and to a program, what they
# change, what they leave, and when they refuse.
#
# It makes databases that begin with maiatest, and drops them again. Run as
# root, from the top of the source tree, on a machine whose database servers
# may be used for it:
#
#   MAIA_DB_TEST=1 sh tests/account-names.sh
cd "$(dirname "$0")/.." || exit 2
. tests/databases.sh
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
work=$(mktemp -d) || exit 2
trap 'db_close; rm -rf "$work"' EXIT
sed "s|/etc/maia/maia\.conf|$work/maia.conf|" linux/maia_scripts/maiadbtool.pl >"$work/maiadbtool.pl"

# conf METHOD TYPE [ROUTING]: maia.conf
conf() {
    cat >"$work/maia.conf" <<CONF
\$dsn = "$db_dsn"; \$username = "$db_user"; \$password = "$db_pass";
\$auth_method = "$1"; \$address_rewriting_type = $2; \$routing_domain = "${3:-}";
1;
CONF
}
# tool ARGUMENT...: maiadbtool.pl; what it says in out, its status in status
tool() { perl "$work/maiadbtool.pl" "$@" >"$work/out" 2>&1; status=$?; }
# (without the time and the program's name in front of each line)
said() { sed 's/^[-0-9]* [:0-9]* Maia: \[maiadbtool\] //' "$work/out"; }
# says STATUS WHAT TEXT...: each of the texts, as a part of one line
says() {
    _st=$1 _what=$2; shift 2
    _miss=
    for _t; do said | grep -q -F -- "$_t" || _miss="$_miss
     not there: $_t"; done
    if [ "$status" = "$_st" ] && [ -z "$_miss" ]; then ok "$db_kind: $_what"
    else fail "$db_kind: $_what: exit $status, not $_st$_miss
$(said | sed 's/^/     | /')"; fi
}
# lines STATUS WHAT, with the lines wanted on standard input (~ for a tab)
lines() {
    tr '~' '\t' >"$work/want"
    if [ "$status" = "$1" ] && cmp -s "$work/want" "$work/out"; then ok "$db_kind: $2"
    else fail "$db_kind: $2: exit $status, not $1
$(diff "$work/want" "$work/out")"; fi
}
is() { if [ "$1" = "$2" ]; then ok "$db_kind: $3"; else fail "$db_kind: $3: '$2', not '$1'"; fi; }
names() { db_get "SELECT id, user_name FROM maia_users WHERE id > 10 ORDER BY id" | tr '\n' ' '; }
# address ID ADDRESS ACCOUNT, account ID NAME PRIMARY
address() { db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES ($1, 7, 1, '$2', $3, 0)"; }
account() { db_do "INSERT INTO maia_users (id, user_name, primary_email_id) VALUES ($1, '$2', $3)"; }

for kind in mysql pgsql; do
    db_open "$kind" || { fail "$kind: no database to test with"; continue; }
    conf internal 0
    account 10 @example.com 10; address 10 @example.com 10
    tool --check-account-names
    says 0 "no accounts but the default ones" "There are 0 accounts: 0 with a short name" "There is nothing to migrate."

    address 11 joe@example.com 11; account 11 joe 11
    address 12 ann@example.com 12; account 12 ann@example.com 12
    # a login that is not the part before the @, and one that is but for capitals
    address 13 robert.jones@example.net 13; account 13 bob 13
    address 14 mary@example.com 14; account 14 Mary 14
    # characters beyond ASCII
    address 15 jürgen@example.com 15; account 15 jürgen 15
    # a second address
    address 16 joe@example.net 11
    before=$(names)
    tool --check-account-names
    says 2 "the check says how many there are, and what the migration would do" \
        "There are 5 accounts: 4 with a short name, 1 named with a whole address." \
        "--migrate-account-names would name these after their primary addresses:" \
        "  - 'joe' (id 11): 'joe@example.com'" "  - 'Mary' (id 14): 'mary@example.com'" "  - 'jürgen' (id 15): 'jürgen@example.com'" \
        "The new name of this one is not the old one with a domain added" "  - 'bob' (id 13): 'robert.jones@example.net'"
    said | grep -q "need a person" && fail "$db_kind: it asks for a person, for nothing"
    tool --check-account-names --for-scripts
    lines 2 "and the same for a program" <<WANT
accounts~5
short~4
full~1
kept~0
migrate~11~joe~joe@example.com
migrate~13~bob~robert.jones@example.net
migrate~14~Mary~mary@example.com
migrate~15~jürgen~jürgen@example.com
differs~13~bob~robert.jones@example.net
WANT
    is "$before" "$(names)" "the check changes nothing"

    # what the web interface looks up at a login
    conf imap 0
    tool --check-account-names
    says 2 "IMAP and \$address_rewriting_type 0: the check says what is in the way" "It would not start yet. \$address_rewriting_type is 0 in maia.conf"
    tool --check-account-names --for-scripts
    grep -q "^blocked	rewriting-type	0\$" "$work/out" && ok "$db_kind: for a program too" || fail "$db_kind: for a program: $(cat "$work/out")"
    tool --migrate-account-names
    says 1 "and the migration refuses" "Not migrated: \$address_rewriting_type is 0 in maia.conf" "Nothing was changed."
    is "$before" "$(names)" "and changes nothing"
    for m in ldap external; do
        conf $m 0
        tool --check-account-names
        says 0 "\$auth_method $m: short names are right" "There is nothing to migrate: \$auth_method is '$m' in maia.conf"
        tool --migrate-account-names
        says 1 "$m: and the migration refuses" "Not migrated: \$auth_method is '$m'"
    done
    conf pop3 4 example.com
    tool --migrate-account-names
    says 1 "POP3 with a \$routing_domain asks for user names: it refuses" "\$auth_method is 'pop3' in maia.conf, with a \$routing_domain"
    is "$before" "$(names)" "nothing has changed by then"

    # accounts that cannot be renamed
    account 21 lost 999
    address 22 kim@example.com 22; account 22 kim 22
    account 23 KIM@example.com 23; address 23 other@example.com 23
    # (its primary address is another account's)
    account 24 stray 24; address 24 stray@example.com 12
    conf internal 0
    tool --check-account-names
    says 1 "accounts that need a person: which, and why" "These would keep their short names, and need a person first:" \
        "  - account 'lost' (id 21): it has no primary address of its own" "  - account 'stray' (id 24): it has no primary address of its own" \
        "  - account 'kim' (id 22): its primary address, 'kim@example.com', is already the name of account 'KIM@example.com' (id 23)"
    conf imap 4
    tool --check-account-names --for-scripts
    lines 1 "and for a program" <<WANT
accounts~9
short~7
full~2
kept~0
migrate~11~joe~joe@example.com
migrate~13~bob~robert.jones@example.net
migrate~14~Mary~mary@example.com
migrate~15~jürgen~jürgen@example.com
differs~13~bob~robert.jones@example.net
cannot~21~lost~~no-address
cannot~22~kim~kim@example.com~name-taken
cannot~24~stray~~no-address
WANT

    # the migration
    before=$(names)
    tool --migrate-account-names
    says 0 "the migration renames the others, and names those that it leaves" "Renamed: account id 11, 'joe', is 'joe@example.com' now" \
        "Renamed: account id 15, 'jürgen', is 'jürgen@example.com' now" "These keep their short names, and need a person:" "  - account 'lost' (id 21)" \
        "Done: 4 accounts renamed." "\$address_rewriting_type = 4"
    is "11|joe@example.com 12|ann@example.com 13|robert.jones@example.net 14|mary@example.com 15|jürgen@example.com 21|lost 22|kim 23|KIM@example.com 24|stray " \
        "$(names)" "and that is what the database has"
    is "11|joe|joe@example.com 13|bob|robert.jones@example.net 14|Mary|mary@example.com 15|jürgen|jürgen@example.com " \
        "$(db_get "SELECT maia_user_id, old_name, new_name FROM maia_account_names ORDER BY 1" | tr '\n' ' ')" "the old names are kept"
    tool --migrate-account-names --for-scripts
    lines 0 "again: nothing is left to do but those that need a person" <<WANT
cannot~21~lost~~no-address
cannot~22~kim~kim@example.com~name-taken
cannot~24~stray~~no-address
WANT
    tool --check-account-names
    says 1 "the check knows of the old names" "The old names of 4 accounts are kept: --restore-account-names gives them back."
    # (ids that were given by hand)
    [ "$kind" = mysql ] || db_do "SELECT setval('users_id_seq', 24), setval('maia_users_id_seq', 24)"
    tool --check-layout
    says 0 "the layout is the current one with that table as well" "The database has the current layout"

    # the way back
    tool --restore-account-names
    says 1 "with \$address_rewriting_type 4, the way back refuses" "Not restored: \$address_rewriting_type is 4 in maia.conf"
    db_do "UPDATE maia_users SET user_name = 'robert' WHERE id = 13; UPDATE maia_users SET user_name = 'mary' WHERE id = 24"
    tool --restore-account-names --address-rewriting-type 0
    says 0 "the way back gives the old names again, but where things have changed since" "Renamed: account id 11, 'joe@example.com', is 'joe' again" \
        "Renamed: account id 15, 'jürgen@example.com', is 'jürgen' again" "  - account 'robert' (id 13), which was 'bob': it got another name after the migration" \
        "  - account 'mary@example.com' (id 14), which was 'Mary': that is account id 24 now" "Done: 2 accounts renamed."
    is "11|joe 12|ann@example.com 13|robert 14|mary@example.com 15|jürgen 21|lost 22|kim 23|KIM@example.com 24|mary " "$(names)" "and that is what the database has"
    db_do "UPDATE maia_users SET user_name = 'stray' WHERE id = 24; DELETE FROM maia_users WHERE id = 13"
    tool --restore-account-names --address-rewriting-type 0 --for-scripts
    lines 0 "what was in the way is gone: the rest, for a program" <<WANT
restored~14~mary@example.com~Mary
WANT
    is 0 "$(db_get "SELECT COUNT(*) FROM information_schema.tables WHERE table_name = 'maia_account_names' AND table_schema IN ('public', '$db_name')")" \
        "with no old name left, their table is gone"
    tool --restore-account-names
    says 0 "and there is nothing to restore" "There are no old names to restore."

    # all or nothing: the last one of them cannot be changed
    before=$(names)
    case "$kind" in
    mysql) db_do "CREATE TRIGGER no BEFORE UPDATE ON maia_users FOR EACH ROW IF NEW.id = 15 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'not this one'; END IF" 2>/dev/null ||
        printf 'DELIMITER //\nCREATE TRIGGER no BEFORE UPDATE ON maia_users FOR EACH ROW BEGIN IF NEW.id = 15 THEN SIGNAL SQLSTATE "45000" SET MESSAGE_TEXT = "not this one"; END IF; END//\n' | db_do ;;
    pgsql) db_do "CREATE FUNCTION no() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN IF NEW.id = 15 THEN RAISE EXCEPTION ''not this one''; END IF; RETURN NEW; END';
                  CREATE TRIGGER no BEFORE UPDATE ON maia_users FOR EACH ROW EXECUTE FUNCTION no()" ;;
    esac
    tool --migrate-account-names
    says 1 "one that fails stops all of it" "The migration stopped: " "not this one" "Nothing was changed."
    is "$before" "$(names)" "and no name has changed"
    is 0 "$(db_get "SELECT COUNT(*) FROM information_schema.tables WHERE table_name = 'maia_account_names' AND table_schema IN ('public', '$db_name')")" "nor is a table left"
    if [ "$kind" = mysql ]; then db_do "DROP TRIGGER no"; else db_do "DROP TRIGGER no ON maia_users"; fi

    # many: the report shows some of them, the lines all
    db_do "DELETE FROM users WHERE id > 10; DELETE FROM maia_users WHERE id > 10"
    awk -v u="INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES" -v m="INSERT INTO maia_users (id, user_name, primary_email_id) VALUES" 'BEGIN {
        for (i = 1; i <= 3000; i++) { s = i < 3000 ? "," : ";"; a = a "(" i + 100 ",7,1,\047u" i "@example.com\047," i + 100 ",0)" s; b = b "(" i + 100 ",\047u" i "\047," i + 100 ")" s }
        print u a; print m b }' | db_do
    tool --check-account-names
    says 2 "3000 accounts" "There are 3000 accounts: 3000 with a short name" "  - 'u20' (id 120): 'u20@example.com'" "  and 2980 more (--for-scripts lists all of them)"
    is 3000 "$(perl "$work/maiadbtool.pl" --check-account-names --for-scripts | grep -c '^migrate')" "a program gets them all"
    start=$(date +%s)
    tool --migrate-account-names --for-scripts
    is "0 3000" "$status $(grep -c '^migrated' "$work/out")" "all of them are migrated ($(($(date +%s) - start)) s)"
    tool --restore-account-names --address-rewriting-type 0 --for-scripts
    is "0 3000" "$status $(grep -c '^restored' "$work/out")" "and back"

    # no database, no lines
    conf internal 0; sed -i.bak "s/$db_pass/wrong/" "$work/maia.conf"
    tool --check-account-names --for-scripts
    [ "$status" = 1 ] && ! grep -q "^accounts" "$work/out" && ok "$db_kind: a check that cannot be made ends with 1, and has no \"accounts\" line" || fail "$db_kind: no database: $status $(cat "$work/out")"
    db_close
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
