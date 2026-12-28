#!/bin/sh
# names-upgrade.sh: what an upgrade does about accounts with short names
# (upgrade/account-names.sh), without an install: when it offers to name them
# with their whole addresses and with what words, what it sets in config.php
# and maia.conf, the way back, and what --check says; on MySQL or MariaDB and
# on PostgreSQL.
#
# It makes databases that begin with maiatest, and drops them again. Run as
# root, from the top of the source tree, on a machine whose database servers
# may be used for it:
#
#   MAIA_DB_TEST=1 sh tests/names-upgrade.sh
cd "$(dirname "$0")/.." || exit 2
. tests/databases.sh
failed=0
t_ok() { echo "ok   - $db_kind: $*"; }
t_fail() { echo "FAIL - $db_kind: $*"; failed=1; }
work=$(mktemp -d) || exit 2
trap 'db_close; rm -rf "$work"' EXIT
web=$work/web/config.php maia=$work/etc/maia.conf
mkdir -p "$work/web" "$work/etc"
sed "s|/etc/maia/maia\.conf|$maia|" linux/maia_scripts/maiadbtool.pl >"$work/maiadbtool.pl"

# what the upgrade has: its own functions, or stand-ins
tmp=$work/tmp nothing="nothing was changed" UNATTENDED=0 dbtool=$work/maiadbtool.pl
mkdir -p "$tmp"
eval "$(sed -n '/^setting() {/,/^}/p' upgrade/maia-upgrade.sh)"
warn() { echo "warning: $*"; }
fail() { echo "error: $*"; }
ok() { echo "ok: $*"; }
stage() { echo "== $*"; }
tmpl() { sed -n "s/^$1=//p" "$work/installer.tmpl"; }
make_backup() { mkdir -p "$backup/files"; }
keep_copy() { [ -e "$backup/files$1" ] || { mkdir -p "$backup/files$(dirname "$1")"; cp -p "$1" "$backup/files$1"; }; }
put() { cat "$1" >"$2"; }
program() { keep_copy "$2"; put "$1" "$2"; }
# (the question: its text is in asked, and the answer is as it was set)
question() { cp "$tmp/finding" "$work/asked"; echo "$1" >"$work/default"; [ "$answer" = yes ]; }
. ./upgrade/account-names.sh

# conf METHOD TYPE [TYPE OF MAIA.CONF]: the two files, from the templates
conf() {
    sed -e "s/^\\( *\\\$auth_method = \\).*;/\\1\"$1\";/" -e "s/^\\( *\\\$address_rewriting_type = \\).*;/\\1$2;/" linux/cfg_tpl/config.php.tmpl >"$web"
    sed -e "s|^\\\$dsn = .*|\\\$dsn = \"$db_dsn\";|" -e "s/^\\\$username = .*/\\\$username = \"$db_user\";/" -e "s/^\\\$password = .*/\\\$password = \"$db_pass\";/" \
        -e "s/^\\\$auth_method = .*;/\\\$auth_method = '$1';/" -e "s/^\\\$address_rewriting_type = .*;/\\\$address_rewriting_type = ${3:-$2};/" linux/cfg_tpl/maia.conf.tmpl >"$maia"
    cp "$web" "$work/web.before"; cp "$maia" "$work/maia.before"
}
accounts() {
    db_do "DELETE FROM users WHERE id > 10; DELETE FROM maia_users WHERE id > 10; DROP TABLE IF EXISTS maia_account_names" 2>/dev/null
    for _a in "$@"; do
        _i=${_a%%:*} _r=${_a#*:}
        db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES ($_i, 7, 1, '${_r#*=}', $_i, 0);
               INSERT INTO maia_users (id, user_name, primary_email_id) VALUES ($_i, '${_r%%=*}', $_i)"
    done
}
names() { db_get "SELECT user_name FROM maia_users WHERE id > 10 ORDER BY id" | tr '\n' ' '; }
# start: a new run of the upgrade
n=0
start() { n=$((n + 1)); backup=$work/backup$n; names_do=0; names_done=; answer=${1:-yes}; rm -f "$work/asked" "$work/default"; : >"$work/installer.tmpl"; }
ask_it() { names_ask "$web" >"$work/said" 2>&1; }
do_it() { names_migrate "$work/maiadbtool.pl" "$web" "$maia" >"$work/said" 2>&1; }
asked() { [ -f "$work/asked" ] && [ "$(cat "$work/default")" = "$1" ]; }
# short_lines FILE: none of its lines is wider than a terminal
short_lines() { [ -z "$(awk 'length($0) > 80' "$1")" ]; }
type_of() { setting "$1" address_rewriting_type; }

for kind in mysql pgsql; do
    db_open "$kind" || { t_fail "no database to test with"; continue; }

    # IMAP logins by the part before the @
    accounts 11:joe=joe@example.com 12:bob=robert.jones@example.net 13:ann@example.com=ann@example.com
    conf imap 0; start yes; ask_it
    if asked no && [ "$names_do" = 1 ] && short_lines "$work/asked" && tr '\n' ' ' <"$work/asked" | grep -q '^2 of the 3 accounts here are named after the part of the address before the @: joe, for joe@example.com\. ' &&
        grep -q 'it has to take that' "$work/asked" && grep -q '^  bob: robert.jones@example.net$' "$work/asked"; then
        t_ok "short names, IMAP: it is offered, with what goes with it, and no is the answer as it comes"
    else t_fail "short names, IMAP: $(cat "$work/default" "$work/asked" "$work/said")"; fi
    names_plan >"$work/said"
    short_lines "$work/said" && grep -q 'accounts get their whole address for a name, .*: 2$' "$work/said" && grep -q 'becomes 4 in config.php and maia.conf' "$work/said" && t_ok "the upgrade's plan has it" || t_fail "the plan: $(cat "$work/said")"
    do_it
    if [ "$(names)" = "joe@example.com robert.jones@example.net ann@example.com " ] && [ "$(type_of "$web") $(type_of "$maia")" = "4 4" ] && [ "$names_done" = 2 ]; then
        t_ok "the accounts are named with their addresses, and both files go by them"
    else t_fail "after it: $(names), $(type_of "$web") $(type_of "$maia"); $(cat "$work/said")"; fi
    [ "$(diff "$work/web.before" "$web" | grep -c '^[<>]')$(diff "$work/maia.before" "$maia" | grep -c '^[<>]')" = 22 ] && t_ok "nothing else in the files changes" || t_fail "the files: $(diff "$work/web.before" "$web"; diff "$work/maia.before" "$maia")"
    ( cd "$backup" && sh ./account-names.sh ) >"$work/said" 2>&1
    [ "$(names)" = "joe bob ann@example.com " ] && t_ok "rollback.sh's part gives the old names back" || t_fail "the way back: $(names); $(cat "$work/said")"
    conf imap 0; start no; ask_it
    [ "$names_do" = 0 ] && [ -f "$work/asked" ] && t_ok "with no as the answer nothing is done" || t_fail "with no as the answer: names_do $names_do"

    # unattended
    UNATTENDED=1
    start; ask_it; [ "$names_do" = 0 ] && t_ok "unattended, it is not done by itself" || t_fail "unattended, without a line in installer.tmpl: names_do $names_do"
    start; echo MIGRATE_ACCOUNT_NAMES=yes >"$work/installer.tmpl"; ask_it
    [ "$names_do" = 1 ] && [ ! -f "$work/asked" ] && t_ok "and with MIGRATE_ACCOUNT_NAMES=yes it is" || t_fail "unattended, with the line: names_do $names_do"
    start; echo MIGRATE_ACCOUNT_NAMES=maybe >"$work/installer.tmpl"
    ( ask_it ); [ $? = 1 ] && grep -q 'where it can be yes or no' "$work/said" && t_ok "another word there stops it" || t_fail "another word: $(cat "$work/said")"
    UNATTENDED=0

    # the files are not as they were shipped, or the database refuses
    conf imap 0; sed 's/\$address_rewriting_type = 0;/$address_rewriting_type = (0);/' "$maia" >"$work/m" && cat "$work/m" >"$maia"; cp "$maia" "$work/maia.before"
    start; ask_it; do_it
    [ "$(names)" = "joe bob ann@example.com " ] && cmp -s "$web" "$work/web.before" && cmp -s "$maia" "$work/maia.before" && grep -q 'the accounts keep their names' "$work/said" &&
        t_ok "where the setting is written in another way, all of it stays as it was, and it is said" || t_fail "a setting written in another way: $(names); $(cat "$work/said")"
    conf imap 0; start; ask_it; sed "s/$db_pass/wrong/" "$maia" >"$work/m" && cat "$work/m" >"$maia"; cp "$maia" "$work/maia.before"; do_it
    [ "$(names)" = "joe bob ann@example.com " ] && cmp -s "$web" "$work/web.before" && cmp -s "$maia" "$work/maia.before" && grep -q 'the accounts keep their names' "$work/said" && [ ! -f "$backup/account-names.sh" ] &&
        t_ok "where the database cannot do it, too" || t_fail "the database refuses: $(names); $(cat "$work/said")"

    # logins by the whole address, and short names
    names_with=$work/maiadbtool.pl names_conf=$web names_maia=$maia
    conf imap 4 0; start; ask_it
    if asked yes && tr '\n' ' ' <"$work/asked" | grep -q 'Logins here go by the whole address .* and find these accounts by it' && grep -q 'nothing changes for the people' "$work/asked" && short_lines "$work/asked"; then
        t_ok "logins by the whole address, and short names: it is offered, with yes as the answer as it comes"
    else t_fail "logins by the whole address, and short names: $(cat "$work/default" "$work/asked")"; fi
    names_left >"$work/said"; names_noted >>"$work/said"
    [ "$(grep -c '^2 of the 3 accounts here are named after .* ./install offers to name them with it' "$work/said")$(wc -l <"$work/said" | tr -d ' ')" = 11 ] && t_ok "--check notes it, and warns of nothing" || t_fail "--check: $(cat "$work/said")"
    names_differ | grep -q 'is 4 in config.php and 0 in maia.conf' && t_ok "and that the two files do not agree" || t_fail "the two files: $(names_differ)"
    do_it
    [ "$(names)" = "joe@example.com robert.jones@example.net ann@example.com " ] && [ "$(type_of "$maia")" = 4 ] && [ ! -f "$backup/account-names.sh" ] && t_ok "it is done, maia.conf agrees, and rollback.sh does not undo it" || t_fail "after it: $(names), $(type_of "$maia"); $(cat "$work/said")"
    names_left >"$work/said"; names_differ >>"$work/said"; names_noted >>"$work/said"
    [ ! -s "$work/said" ] && t_ok "then --check has nothing to say" || t_fail "--check after it: $(cat "$work/said")"
    start; ask_it; [ ! -f "$work/asked" ] && t_ok "and there is no question any more" || t_fail "asked again: $(cat "$work/asked")"

    # done, and config.php back at 0
    conf imap 0; names_left >"$work/said"
    tr '\n' ' ' <"$work/said" | grep -q 'each login gives the account its short name again Set it to 4' && t_ok "a config.php that would undo it: --check says so" || t_fail "a config.php that would undo it: $(cat "$work/said")"
    # accounts that mail has made, and that nobody has logged in to
    accounts 11:ann@example.com=ann@example.com; names_left >"$work/said"
    [ ! -s "$work/said" ] && t_ok "accounts that mail has made are no fault" || t_fail "accounts that mail has made: $(cat "$work/said")"

    # the internal login, another method, and one that needs a person
    accounts 11:joe=joe@example.com 12:lost=lost@example.com
    db_do "UPDATE maia_users SET primary_email_id = 99 WHERE id = 12"
    conf internal 0; start; ask_it
    asked no && short_lines "$work/asked" && grep -q 'Tell them first' "$work/asked" && grep -q '^  lost$' "$work/asked" && t_ok "the internal login: what changes for people, and who is left out" || t_fail "the internal login: $(cat "$work/default" "$work/asked")"
    do_it
    [ "$(names)" = "joe@example.com lost " ] && cmp -s "$web" "$work/web.before" && t_ok "the accounts are renamed, and the files stay" || t_fail "after it: $(names); $(cat "$work/said")"
    start; ask_it; [ ! -f "$work/asked" ] && t_ok "with none left that can be renamed there is no question" || t_fail "asked for nothing: $(cat "$work/asked")"
    accounts 11:joe=joe@example.com; conf ldap 0; start; ask_it
    [ ! -f "$work/asked" ] && [ -z "$(names_left)" ] && t_ok "LDAP: short names are right" || t_fail "LDAP: $(cat "$work/asked")"

    # a new host with mailboxes (names_as_database, in installer-lib.sh): the
    # whole address, but where the database that it joins has short names
    new_host() {
        conf internal 0
        ( cd "$work/new" && cp "$web" config.php && cp "$maia" maia.conf && echo "$1" >delivery &&
            maia_auth_imap config.php && maia_auth_imap maia.conf && names_as_database >said 2>&1
          echo "$(setting config.php auth_method) $(setting config.php address_rewriting_type) $(setting maia.conf auth_method) $(setting maia.conf address_rewriting_type)" )
    }
    mkdir -p "$work/new"
    eval "$(for _f in maia_auth_imap maia_names_type maia_short_names names_as_database; do sed -n "/^$_f() {/,/^}/p" linux/scripts/installer-lib.sh; done)"
    delivery() { cat delivery; }
    accounts 11:joe@example.com=joe@example.com
    got=$(new_host local); [ "$got" = "imap 4 imap 4" ] && [ ! -s "$work/new/said" ] && t_ok "a new host with mailboxes goes by the whole address" || t_fail "a new host with mailboxes: $got; $(cat "$work/new/said")"
    accounts 11:joe=joe@example.com
    got=$(new_host local); [ "$got" = "imap 0 imap 0" ] && grep -q '(1 of them), and so they are here' "$work/new/said" && t_ok "and by the short names, where the database it joins has them" || t_fail "joining a database with short names: $got; $(cat "$work/new/said")"
    db_close
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
