#!/bin/sh
# web-pages.sh: what the web interface shows and allows, on MySQL or MariaDB
# and on PostgreSQL alike:
#   - names, addresses, messages and their headers are shown as text, whatever
#     is in them, on every page and in both themes: none of it becomes part of
#     the page. Whoever writes a message, or chooses a login name, must not be
#     able to put a script into another's browser;
#   - a domain administrator changes the accounts and the addresses of the
#     domains that are his, and no others, whatever is sent to the pages.
#
# It makes databases that begin with maiatest, and drops them again. Run as
# root, from the top of the source tree, on a machine whose database servers may
# be used for it, with Python and what tests/web-server.sh needs:
#
#   MAIA_DB_TEST=1 sh tests/web-pages.sh
cd "$(dirname "$0")/.." || exit 2
. tests/web-server.sh
pw="'$(printf %s one | md5sum | cut -d' ' -f1)'"

for kind in mysql pgsql; do
    db_open "$kind" || { fail "$kind: no database to test with"; continue; }
    config auth_method internal

    # Marks in everything that others choose. mark WHAT: for SQL, between
    # quotes (see tests/web-marks.py)
    mark() { printf "%s<i7tag>\"i7dq''i7sq" "$1"; }
    account 31 "$(mark adminname)" "$(mark adminaddress)@a.example" "$pw"
    account 33 boss boss@c.example "$pw"
    account 34 "$(mark name)" "$(mark address)@a.example" "$pw"
    account 40 "@$(mark domain).example" "@$(mark domain).example"
    account 41 "$(mark othername)" "$(mark otheraddress)@$(mark domain).example" "$pw"
    account 42 "@a.example" "@a.example"
    db_do "UPDATE maia_config SET enable_charts = 'Y', enable_stats_tracking = 'Y', enable_username_changes = 'Y', enable_address_linking = 'Y',
               enable_false_negative_management = 'Y', enable_privacy_invasion = 'Y';
           INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES (35, 7, 1, '$(mark linked)@a.example', 34, 0);
           INSERT INTO maia_domains (id, domain) VALUES (77, '@a.example'), (78, '@$(mark domain).example');
           INSERT INTO maia_domain_admins (domain_id, admin_id) VALUES (77, 31), (78, 31);
           UPDATE maia_users SET user_level = 'A' WHERE id = 31;
           UPDATE maia_users SET user_level = 'S' WHERE id = 33;
           INSERT INTO mailaddr (id, email) VALUES (601, '$(mark listed)@x.example');
           INSERT INTO wblist (rid, sid, wb) SELECT id, 601, 'W' FROM maia_users WHERE id IN (34, 40, 42) OR user_name = '@.';
           INSERT INTO maia_viruses (id, virus_name, count) VALUES (611, '$(mark virus)', 3);
           INSERT INTO maia_virus_aliases (virus_id, virus_alias) VALUES (611, '$(mark alias)');
           INSERT INTO maia_sa_rules (id, rule_name, rule_description, rule_count) VALUES (621, '$(mark rule)', '$(mark description)', 3)"
    id=700
    for type in H S V F B; do
        id=$((id + 1))
        db_do "INSERT INTO maia_mail (id, received_date, size, sender_email, envelope_to, subject, contents, score) VALUES ($id, '2026-12-01 00:00:00', 10,
                   '$(mark sender)@x.example', '$(mark address)@a.example', '$(mark subject)', 'From: $(mark from)
To: $(mark to)
Subject: $(mark subject)
X-$(mark headername): 1
X-Two: $(mark header)
X-Two: $(mark header2)
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary=\"b\"

--b
Content-Type: text/plain

$(mark text)
--b
Content-Type: text/html

<p>html<i7tag>\"i7dq''i7sq <a href=\"http://x.example/$(mark link)\">link</a></p>
--b
Content-Type: $(mark application)/$(mark type)

x
--b--
', 9);
               INSERT INTO maia_mail_recipients (mail_id, recipient_id, type, token) VALUES ($id, 34, '$type', 'token-$id');
               INSERT INTO maia_sa_rules_triggered (mail_id, rule_id, rule_score) VALUES ($id, 621, 1);
               INSERT INTO maia_viruses_detected (mail_id, virus_id) VALUES ($id, 611);
               INSERT INTO maia_banned_attachments_found (mail_id, file_name, file_type) VALUES ($id, '$(mark file)', '<i7tag>')"
    done
    # clean WHAT: whether no page had any since
    clean() {
        if [ -s "$work/marks" ]; then fail "$db_kind: $1: $(wc -l <"$work/marks") times it is not:"; sort -u "$work/marks" | head -n 40; else ok "$db_kind: $1"; fi
        : >"$work/marks"
    }
    # look WHO PAGE...: the pages, as that account sees them; what they show
    # is in $work/marks if any of it is not text, and the page in $work/shown
    looked=0
    look() {
        _who=$1; shift
        for _page; do
            page "$_page" >"$work/shown"
            seen "$_who, theme $theme: $_page"
        done
    }
    seen() {
        looked=$((looked + 1))
        python3 tests/web-marks.py "$1" <"$work/shown" >>"$work/marks"
        grep -q -i '</html>' "$work/shown" || echo "$1: not a whole page: $(head -c 150 "$work/shown")" >>"$work/marks"
        cat "$work/shown" >>"$work/all"
    }
    : >"$work/marks"; : >"$work/all"; : >"$work/php.log"
    for theme in 1 2; do
        db_do "UPDATE maia_users SET theme_id = $theme"
        login username "name<i7tag>\"i7dq'i7sq" one >"$work/who"
        [ "$(cat "$work/who")" = "in 34" ] || fail "$db_kind: the login: $(cat "$work/who")"
        look "a user" welcome.php stats.php rulestats.php virusstats.php settings.php "settings.php?addid=34" "settings.php?addid=35" wblist.php help.php
        id=700
        for type in ham spam virus attachment header; do
            id=$((id + 1))
            look "a user" "list-cache.php?cache_type=$type" "view.php?mail_id=$id&cache_type=$type" "view.php?mail_id=$id&cache_type=$type&raw=y" \
                "rescue.php?token=token-$id&id=34&euid=34&type=$type"
        done
        look "a user" "confirm.php?token=x&id=34&euid=34&ts=2027-01-01&report_spam=1"
        login username "adminname<i7tag>\"i7dq'i7sq" one >"$work/who"
        [ "$(cat "$work/who")" = "in 31" ] || fail "$db_kind: the login: $(cat "$work/who")"
        look "a domain administrator" admindex.php adminusers.php admindomains.php adminhelp.php "stats.php?id=34"
        post xadminusers.php -d "lookup=*" -d button_find=1 >"$work/shown"; seen "a domain administrator, theme $theme: finding users"
        login username boss one >/dev/null
        look "the superadministrator" adminusers.php admindomains.php adminviruses.php adminlanguages.php adminthemes.php adminsystem.php adminstats.php "stats.php?id=34"
        post xadminusers.php -d "lookup=*" -d button_find=1 >"$work/shown"; seen "the superadministrator, theme $theme: finding users"
        for id in 34 40 42; do
            page "ximpersonate.php?id=$id" >/dev/null
            look "the superadministrator as $id" settings.php "settings.php?addid=$id" wblist.php stats.php welcome.php
        done
    done
    # is every kind of mark there, as text? (or the pages do not show what
    # this test believes they do)
    missing=
    for word in adminname adminaddress name address domain othername otheraddress linked listed virus alias rule description \
        sender subject from to headername header header2 text html link file; do
        grep -q "$word\(<\|&lt;\)i7tag" "$work/all" || missing="$missing $word"
    done
    [ -z "$missing" ] || fail "$db_kind: on none of the pages:$missing"
    clean "$looked pages, both themes: names, addresses, messages and their headers, viruses and rules are text"

    # The same in the address line of a page, and in a form
    theme=2
    odd=x%3Ci7tag%3E%22i7dq%27i7sq
    db_do "UPDATE maia_users SET items_per_page = 1;
           INSERT INTO maia_mail_recipients (mail_id, recipient_id, type, token) VALUES (702, 33, 'H', 'a'), (703, 33, 'H', 'b'), (704, 33, 'H', 'c')"
    login username boss one >/dev/null
    for theme in 1 2; do
        db_do "UPDATE maia_users SET theme_id = $theme"
        look "an odd address" "list-cache.php?cache_type=ham&pageID=2&odd=$odd&$odd=1" "list-cache.php?cache_type=ham&offset=$odd&sort=$odd" "list-cache.php?cache_type=ham&pageID=$odd" \
            "view.php?mail_id=702&cache_type=ham&type=$odd&raw=$odd" "welcome.php?id=33&odd=$odd" "settings.php?tab=$odd" "login.php?lang=$odd&super=$odd&prevlang=$odd" \
            "xlogin.php?token=$odd&id=$odd&euid=33&action=$odd" "adminhelp.php?$odd=$odd" "help.php?topic=$odd" \
            "rescue.php?token=$odd&id=33&euid=33&type=$odd&user_token=$odd" "confirm.php?token=$odd&id=33&euid=33&ts=2027-01-01&report_spam=$odd" \
            "wblist.php?action=$odd&id=$odd" "stats.php?id=0&odd=$odd"
        sent() { _what=$1; shift; post "$@" -L >"$work/shown"; seen "a form, theme $theme: $_what"; }
        sent "adding an address" xadminusers.php -d "new_email=$odd@a.example" -d button_add=1
        sent "an address without a domain" xadminusers.php -d "new_email=$odd" -d button_add=1
        sent "linking an address" xadminusers.php -d "email[]=41" -d user=33 -d button_link=1
        sent "looking for a user" xadminusers.php -d "lookup=$odd" -d button_find=1
        sent "a login that is not right" xsettings.php -d "login=$odd" -d authpass=no -d add_email_address=1
        sent "an address of one's own" xsettings.php -d "login=othername" -d authpass=no -d add_email_address=1
        sent "a primary address" xsettings.php -d user_id=33 -d make_primary_41=1
        db_do "UPDATE maia_users SET primary_email_id = 33 WHERE id = 33; UPDATE users SET maia_user_id = 41 WHERE id = 41;
               INSERT INTO maia_users (id, user_name, primary_email_id, theme_id) VALUES (41, '$(mark othername)', 41, $theme)"
        curl -s -d "username=$odd" -d "address=$odd" -d pwd=no -d "super=$odd" -d "language=$odd" -d "offset=$odd" "http://127.0.0.1:$port/xlogin.php" >"$work/shown"
        seen "a form, theme $theme: logging in"
    done
    clean "nor does what is in a page's address or in a form"
    php_quiet

    # A domain administrator, and what is not his to change
    db_open "$kind" || { fail "$kind: no database to test with"; continue; }
    config auth_method internal
    account 33 boss boss@a.example "$pw"          # the superadministrator, in his domain
    account 42 @a.example @a.example              # the domain's default account
    account 51 adm adm@a.example "$pw"
    account 52 anna anna@a.example "$pw"
    account 53 bert bert@b.example "$pw"          # another domain's
    account 54 cleo cleo@a.example "$pw"          # hers: one in each domain
    account 56 dirk dirk@a.example "$pw"          # another administrator
    account 57 emil emil@xa.example "$pw"         # (ends alike, all but the "@")
    account 58 fred fred@a.example "$pw"
    account 59 gina gina@a.example "$pw"
    db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES (55, 7, 1, 'cleo@b.example', 54, 0);
           INSERT INTO maia_domains (id, domain) VALUES (77, '@a.example'), (78, '@b.example');
           INSERT INTO maia_domain_admins (domain_id, admin_id) VALUES (77, 51), (78, 56);
           UPDATE maia_users SET user_level = 'A' WHERE id IN (51, 56);
           UPDATE maia_users SET user_level = 'S' WHERE id = 33"
    # there: the accounts, and whose the addresses are
    there() { echo $(db_get "SELECT id FROM maia_users WHERE id > 30 AND id < 60 ORDER BY id"; echo /; db_get "SELECT id, maia_user_id FROM users WHERE id > 30 AND id < 60 AND id <> maia_user_id ORDER BY id"; echo /; db_get "SELECT COUNT(*) FROM users WHERE id > 30 AND id < 60"); }
    # offered FIELD: what the users page has to choose from there
    offered() { echo $(page adminusers.php | perl -0777 -ne 'print join " ", $1 =~ /<option value="(\d+)"/g if /<select [^>]*name="\Q'"$1"'\E"(.*?)<\/select>/s'); }
    # refused WHAT THE-LOG'S-WORDS FIELD=VALUE...: sent by hand, and nothing changes
    refused() {
        _what=$1 _log=$2; shift 2
        for _f; do set -- "$@" -d "$_f"; shift; done
        : >"$work/php.log"
        _before=$(there)
        post xadminusers.php "$@" >"$work/shown"
        is "$_before" "$(there)" "$_what: nothing changes"
        grep -q -F "administrator 'adm' (id 51) asked to $_log: refused" "$work/php.log" && ok "$db_kind: the log has it" || fail "$db_kind: $_what: the log: $(cat "$work/php.log")"
        grep -q "could NOT be deleted\|Unable to link" "$work/shown" && ok "$db_kind: and the page says that it was not done" || fail "$db_kind: $_what: the page: $(sed 's/<[^>]*>//g' "$work/shown" | grep -v '^ *$' | tail -n 5)"
    }
    login username adm one >"$work/who"
    is "in 51" "$(cat "$work/who")" "a domain administrator"
    is "51 52 54 58 59" "$(offered 'email[]')" "he is offered the addresses of his domain's users, and his own, to link"
    is "51 52 54 58 59" "$(offered user)" "to their accounts, or to his own"
    is "52 54 58 59" "$(offered 'delete_email[]')" "their addresses, to delete"
    is "52 58 59" "$(offered 'del_user[]')" "and their accounts, but not one that has an address in another domain"
    refused "deleting another domain's address" "delete address 53" "delete_email[]=53" button_delete_email=1
    refused "the address in another domain of a user of his" "delete address 55" "delete_email[]=55" button_delete_email=1
    refused "the superadministrator's address" "delete address 33" "delete_email[]=33" button_delete_email=1
    refused "another administrator's" "delete address 56" "delete_email[]=56" button_delete_email=1
    refused "deleting another domain's account" "delete account 53" "del_user[]=53" button_delete_user=1
    refused "the superadministrator's account" "delete account 33" "del_user[]=33" button_delete_user=1
    refused "another administrator's account" "delete account 56" "del_user[]=56" button_delete_user=1
    refused "one that has an address in another domain" "delete account 54" "del_user[]=54" button_delete_user=1
    refused "the domain's default account" "delete account 42" "del_user[]=42" button_delete_user=1
    refused "something that is no number" "delete account 0" "del_user[][x]=52" button_delete_user=1
    refused "linking another domain's address to himself" "link address 53" "email[]=53" user=51 button_link=1
    refused "the superadministrator's address to himself" "link address 33" "email[]=33" user=51 button_link=1
    refused "an address of his to another domain's account" "link addresses to account 53" "email[]=52" user=53 button_link=1
    refused "or to the superadministrator's" "link addresses to account 33" "email[]=52" user=33 button_link=1
    refused "or to a domain's default account" "link addresses to account 42" "email[]=52" user=42 button_link=1
    post xadminusers.php -d "del_user[]=52" -d "del_user[]=53" -d button_delete_user=1 >/dev/null
    is "0 1" "$(db_get "SELECT COUNT(*) FROM maia_users WHERE id = 52") $(db_get "SELECT COUNT(*) FROM maia_users WHERE id = 53")" "of two that are asked for, his own is deleted, and the other is not"
    post xadminusers.php -d "delete_email[]=58" -d button_delete_email=1 >"$work/shown"
    is 0 "$(db_get "SELECT COUNT(*) FROM maia_users WHERE id = 58")" "an address of his domain is deleted, and its account with it"
    post xadminusers.php -d "email[]=59" -d user=54 -d button_link=1 >"$work/shown"
    is "54 0" "$(db_get "SELECT maia_user_id FROM users WHERE id = 59") $(db_get "SELECT COUNT(*) FROM maia_users WHERE id = 59")" "one is linked to another account of his domain"
    grep -q "Linked gina@a.example to user cleo\." "$work/shown" && ok "$db_kind: and the page says so" || fail "$db_kind: linking: $(cat "$work/shown")"

    login username boss one >/dev/null
    is "33 51 53 54 55 56 57 59" "$(offered 'delete_email[]' | tr ' ' '\n' | sort -n | tr '\n' ' ' | sed 's/ $//')" "the superadministrator is offered every address"
    is "51 53 54 56 57" "$(offered 'del_user[]' | tr ' ' '\n' | sort -n | tr '\n' ' ' | sed 's/ $//')" "and every account but his own"
    post xadminusers.php -d "del_user[]=53" -d "del_user[]=33" -d button_delete_user=1 >/dev/null
    is "33 42 51 54 56 57" "$(echo $(db_get "SELECT id FROM maia_users WHERE id > 30 AND id < 60 ORDER BY id"))" "he deletes another's, and not his own"
    php_quiet
    db_close
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
