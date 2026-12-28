#!/bin/sh
# login-names.sh: whose account a login is for, with the web interface's own
# pages, on MySQL or MariaDB and on PostgreSQL alike: names and addresses typed
# in capitals, the internal login with the account's name or its primary
# address, what the page says when an address is another account's, or lacks its
# domain, and $auth_internal_login. And that the settings page changes nothing
# that the administrator has not left to users, and nobody else's account.
#
# It makes databases that begin with maiatest, and drops them again. Run as
# root, from the top of the source tree, on a machine whose database servers may
# be used for it, with PHP (PDO's drivers for both, PEAR's Log, Net_SMTP,
# Net_Socket and Auth_SASL, and Smarty), curl and Python:
#
#   MAIA_DB_TEST=1 sh tests/login-names.sh
#
# MAIA_TEST_SMARTY: the folder of Smarty.class.php (/usr/share/php/smarty4).
cd "$(dirname "$0")/.." || exit 2
. tests/databases.sh
tree=$(pwd)
smarty=${MAIA_TEST_SMARTY:-/usr/share/php/smarty4}
[ -f "$smarty/Smarty.class.php" ] || { echo "no Smarty.class.php in $smarty: set MAIA_TEST_SMARTY" >&2; exit 2; }
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }

work=$(mktemp -d) || exit 2
web= imap=
trap 'kill $web $imap 2>/dev/null; db_close; rm -rf "$work"' EXIT
port=8178
cp -R php "$work/web" && mkdir "$work/sessions" || exit 2
for t in "$work"/web/themes/*/; do mkdir -p "$t/compiled" "$t/cached"; done
# (a page of the test's: whose the session is)
cat >"$work/web/who.php" <<'WHO'
<?php require_once "constants.php"; session_name(MAIA_SESSION); session_start(); echo isset($_SESSION["uid"]) ? $_SESSION["uid"] : "nobody";
WHO
python3 tests/imap-stand-in.py 11143 imap-pw "$work/imap.log" testuser testuser@terranova.net new new@terranova.net other other@terranova.net \
    alias@terranova.net gone@terranova.net free free@terranova.net fifteen 2>"$work/imap.err" &
imap=$!
php -d include_path=".:$tree/files/composer/net-imap:/usr/share/php" -d display_errors=0 -d log_errors=1 -d error_log="$work/php.log" \
    -d session.save_path="$work/sessions" -d error_reporting=-1 -d opcache.enable=0 -d xdebug.mode=off -S "127.0.0.1:$port" -t "$work/web" >"$work/web.log" 2>&1 &
web=$!

# config KEY VALUE...: config.php, from the template that Linux gets
config() {
    MAIA_SQL_DSN=$db_pdo perl -e '
        my ($tmpl, $smarty, %set) = @ARGV;
        open(my $f, "<", $tmpl) or die "$tmpl: $!\n"; local $/; my $c = <$f>;
        %set = (maia_sql_dsn => $ENV{MAIA_SQL_DSN}, maia_dbuser => "maiatest", maia_dbuser_pass => "maiatest-pw",
                auth_imap_host => "127.0.0.1", auth_imap_port => 11143, %set);
        for (sort keys %set) { $c =~ s/^(\s*\$$_ = )(?:\x27[^\x27]*\x27|"[^"]*"|\w+);/$1\x27$set{$_}\x27;/m or die "no \$$_ in $tmpl\n" }
        $c =~ s/\?>\s*\z/\$smarty_path = \x27$smarty\x27;\n?>\n/;
        print $c' "$tree/linux/cfg_tpl/config.php.tmpl" "$smarty" "$@" >"$work/web/config.php"
}
# login FIELD NAME PASSWORD: "in ID", or what the page says of it
login() {
    rm -f "$work/jar"
    curl -s -c "$work/jar" -b "$work/jar" -o "$work/page" -w '%{redirect_url}' --data-urlencode "$1=$2" --data-urlencode "pwd=$3" \
        -d super= -d offset=0 -d language="${lang:-en}" "http://127.0.0.1:$port/xlogin.php?t=1" >"$work/to"
    case "$(cat "$work/to")" in
    *index.php*) echo "in $(curl -s -b "$work/jar" "http://127.0.0.1:$port/who.php")" ;;
    # (what is before the link to the login page, without its tags; one
    # theme has the reason in brackets, the other on a line of its own)
    *) perl -0777 -ne 's/<head.*?<\/head>|<script.*?<\/script>//gs; s/<a href="login\.php\?.*//s; s/<[^>]*>/ /g; s/\s+/ /g; s/ \( (.*?) ?\) *$/ $1/; s/^.*?(?=Login for user |Anmeldung )//; s/ +$//; print "$_\n"' "$work/page" ;;
    esac
}
# is WANTED TEXT WHAT
is() { if [ "$1" = "$2" ]; then ok "$db_kind: $3"; else fail "$db_kind: $3: '$2', not '$1'"; fi; }
accounts() { db_get "SELECT COUNT(*) FROM maia_users WHERE user_name NOT LIKE '@%'"; }
# account ID NAME ADDRESS [PASSWORD]: one, with its primary address (id the same)
account() {
    db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES ($1, 7, 1, '$3', $1, 0);
           INSERT INTO maia_users (id, user_name, primary_email_id, password) VALUES ($1, '$2', $1, ${4:-NULL});"
}
n=0; until curl -s -o /dev/null "http://127.0.0.1:$port/who.php" || [ "$n" -ge 20 ]; do n=$((n + 1)); sleep 1; done

for kind in mysql pgsql; do
    db_open "$kind" || { fail "$kind: no database to test with"; continue; }
    account 11 testuser@terranova.net testuser@terranova.net "'$(printf %s one | md5sum | cut -d' ' -f1)'"
    account 12 short short@terranova.net "'$(printf %s two | md5sum | cut -d' ' -f1)'"
    # named after an address that is another account's
    account 13 other@terranova.net thirteen@terranova.net "'$(printf %s three | md5sum | cut -d' ' -f1)'"
    account 14 fourteen other@terranova.net "'$(printf %s four | md5sum | cut -d' ' -f1)'"
    account 15 nopassword nopassword@terranova.net
    db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES (16, 7, 1, 'alias@terranova.net', 11, 0)"
    before=$(accounts)

    # IMAP, with the whole address for the name
    config auth_method imap address_rewriting_type 4
    is "in 11" "$(login address testuser@terranova.net imap-pw)" "IMAP, whole addresses: the account of that name"
    is "in 11" "$(login address Testuser@Terranova.net imap-pw)" "typed with capitals, it is the same account"
    is "$before" "$(accounts)" "and no other account is made"
    is "Login for user testuser failed. Please enter your whole e-mail address, such as name@example.com." \
        "$(login address testuser imap-pw)" "without its domain it is refused, and the page asks for all of it"
    is "Login for user testuser@terranova.net failed. incorrect e-mail address or password" "$(login address testuser@terranova.net wrong)" "a wrong password is refused, and nothing is given away"
    is "Login for user alias@terranova.net failed. Attempted login by linked account rejected: (alias@terranova.net). Please use the primary account." \
        "$(login address alias@terranova.net imap-pw)" "an address that is linked to an account does not log in"
    : >"$work/php.log"
    is "Login for user Other@Terranova.net failed. Your password is right, but Maia has this address under another account. Please ask your administrator to look into it." \
        "$(login address Other@Terranova.net imap-pw)" "an address that is another account's is refused, and the page says why"
    if grep -q -F "login refused, though the password is right: the address 'other@terranova.net' belongs to the account 'fourteen' (id 14), and the login is for the account 'other@terranova.net' (id 13). maiadbtool.pl --check-data shows" "$work/php.log"; then
        ok "$db_kind: the log has both accounts"
    else
        fail "$db_kind: the log: $(cat "$work/php.log")"
    fi
    id=$(login address New@Terranova.net imap-pw)
    is "${id#in }|new@terranova.net|new@terranova.net" \
        "$(db_get "SELECT m.id, m.user_name, $([ "$kind" = pgsql ] && echo "convert_from(u.email, 'UTF8')" || echo u.email) FROM maia_users m JOIN users u ON u.id = m.primary_email_id WHERE m.user_name LIKE '%ew@%'")" \
        "a first login typed with capitals makes an account in lower case"
    is "$id" "$(login address new@terranova.net imap-pw)" "which the next login finds"

    is "Anmeldung für Benutzer other@terranova.net fehlgeschlagen. Ihr Passwort ist richtig, aber Maia führt diese Adresse unter einem anderen Konto. Bitte wenden Sie sich an Ihren Administrator." \
        "$(lang=de login address other@terranova.net imap-pw)" "the page says it in the language that was chosen"

    # an account that still has the part before the @ for its name
    db_do "UPDATE maia_users SET user_name = 'testuser' WHERE id = 11"
    before=$(accounts)
    is "in 11" "$(login address Testuser@terranova.net imap-pw)" "whole addresses, and the account has the short name: the address says whose login it is"
    is "testuser $before" "$(db_get "SELECT user_name FROM maia_users WHERE id = 11") $(accounts)" "its name stays, and no other account is made"
    is "Login for user alias@terranova.net failed. Attempted login by linked account rejected: (alias@terranova.net). Please use the primary account." \
        "$(login address alias@terranova.net imap-pw)" "an address that is linked to it does not log in, there either"

    # IMAP, with the part before the @ for the name
    config auth_method imap address_rewriting_type 0
    is "in 11" "$(login address Testuser@Terranova.net imap-pw)" "IMAP, short names, typed with capitals"
    is testuser "$(db_get "SELECT user_name FROM maia_users WHERE id = 11")" "the account keeps its name"
    is testuser "$(tail -n 1 "$work/imap.log" | tr A-Z a-z)" "the IMAP server is asked for the short name"
    is "Login for user testuser failed. Please enter your whole e-mail address, such as name@example.com." \
        "$(login address testuser imap-pw)" "without its domain it is refused here too"
    db_do "UPDATE maia_users SET user_name = 'testuser@terranova.net' WHERE id = 11"
    is "in 11" "$(login address TESTUSER@terranova.net imap-pw)" "an account that mail has made, with the address for its name"
    is testuser "$(db_get "SELECT user_name FROM maia_users WHERE id = 11")" "gets the short one, in lower case"
    db_do "UPDATE maia_users SET user_name = 'testuser@terranova.net' WHERE id = 11"

    # two people of the same name, in two domains
    account 21 fifteen fifteen@terranova.net; account 22 fifteen@example.org fifteen@example.org
    : >"$work/php.log"
    login address fifteen@example.org imap-pw >"$work/out"
    if grep -q "Your password is right, but" "$work/out" && grep -q -F "belongs to the account 'fifteen@example.org' (id 22), and the login is for the account 'fifteen' (id 21). With \$address_rewriting_type = 0 in config.php, people of the same name in two domains" "$work/php.log"; then
        ok "$db_kind: short names, and the same one in two domains: the second is refused, and the log says why"
    else
        fail "$db_kind: the same name in two domains: $(cat "$work/out" "$work/php.log")"
    fi

    # an address of one's own, on the settings page. link ADDRESS: who has it
    # then, and what the page says
    link() {
        _ufid=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php" | sed -n 's/.*name="ufid" value="\([^"]*\)".*/\1/p' | head -n 1)
        curl -s -o /dev/null -b "$work/jar" -d ufid="$_ufid" --data-urlencode "login=$1" -d authpass=imap-pw -d add_email_address=1 "http://127.0.0.1:$port/xsettings.php"
        _said=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php" | sed 's/<[^>]*>/ /g' | grep -o -e 'Address [^ ]* .*\.' | sed 's/ *$//')
        echo "$(db_get "SELECT maia_user_id FROM users WHERE email = '$(echo "$1" | tr A-Z a-z)'") $_said"
    }
    login address fifteen@terranova.net imap-pw >/dev/null
    : >"$work/php.log"
    is "22 Address fifteen@example.org belongs to another account. Please ask your administrator to link it to yours." "$(link Fifteen@example.org)" \
        "short names: another account's address is not linked, as the password is good for the part before the @ alone"
    grep -q -F "account 'fifteen' (id 21) asked for the address 'fifteen@example.org', which belongs to account 'fifteen@example.org' (id 22): not linked" "$work/php.log" &&
        ok "$db_kind: the log has it" || fail "$db_kind: the log: $(cat "$work/php.log")"
    is "21 Address free@terranova.net has been linked to your account." "$(link free@terranova.net)" "one that nobody has is"
    is "21 Address free@terranova.net has been linked to your account." "$(link free@terranova.net)" "and one's own stays one's own"
    config auth_method imap address_rewriting_type 4
    login address free@terranova.net imap-pw >"$work/out"
    login address testuser@terranova.net imap-pw >/dev/null
    is "11 Address new@terranova.net has been linked to your account." "$(link New@terranova.net)" "whole addresses: another account's is, as its own password was given"

    # an account deleted by hand: its address is left
    db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES (917, 7, 1, 'gone@terranova.net', 9917, 0);
           INSERT INTO maia_users (id, user_name, primary_email_id) VALUES (917, 'gone@terranova.net', 917)"
    config auth_method imap address_rewriting_type 4
    : >"$work/php.log"
    login address gone@terranova.net imap-pw >"$work/out"
    if grep -q "Your password is right, but" "$work/out" && grep -q -F "belongs to an account that is no longer there (id 9917). maiadbtool.pl --check-data" "$work/php.log"; then
        ok "$db_kind: the address of an account that is gone: the log names what lists it"
    else
        fail "$db_kind: the address of an account that is gone: $(cat "$work/out" "$work/php.log")"
    fi

    # the internal login
    config auth_method internal
    is "in 11" "$(login username testuser@terranova.net one)" "internal: the account's name"
    is "in 11" "$(login username Testuser@Terranova.NET one)" "typed with capitals"
    is "in 12" "$(login username short two)" "a short name"
    is "in 12" "$(login username Short@terranova.net two)" "or the primary address of that account"
    is "in 13" "$(login username other@terranova.net three)" "an address that names one account and is the primary one of another: the password says whose login it is"
    is "in 14" "$(login username other@terranova.net four)" "either way"
    is "Login for user other@terranova.net failed." "$(login username other@terranova.net two)" "and no third one does"
    is "Login for user alias@terranova.net failed." "$(login username alias@terranova.net one)" "a linked address does not log in"
    is "Login for user nopassword failed." "$(login username nopassword one)" "an account without a password lets nobody in"
    is "Login for user @. failed." "$(login username @. one)" "nor does a domain's default account"

    # the label
    for want in username email; do
        config auth_method internal auth_internal_login "$want"
        [ "$want" = email ] && label="E-mail Address:" || label="Username:"
        for theme in 1 2; do
            db_do "UPDATE maia_users SET theme_id = $theme"
            page=$(curl -s "http://127.0.0.1:$port/login.php")
            case "$page" in *"<td width=\"30%\" align=\"right\">$label</td>"*'name="username"'*) ok "$db_kind: \$auth_internal_login = \"$want\" asks for \"$label\" (theme $theme)" ;;
            *) fail "$db_kind: \$auth_internal_login = \"$want\", theme $theme: $(printf '%s' "$page" | grep -B 1 'name="username"')" ;; esac
            login username short two >/dev/null
            page=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php")
            [ "$want" = email ] && other="E-mail address:" || other="Username:"
            case "$page" in *">$other</"*'name="login"'*) ok "$db_kind: and so does the settings page" ;;
            *) fail "$db_kind: the settings page, \"$want\", theme $theme: $(printf '%s' "$page" | grep -i -B 3 'name="login"')" ;; esac
        done
    done
    # a config.php that does not have the setting yet
    config auth_method internal
    sed '/\$auth_internal_login/d' "$work/web/config.php" >"$work/c" && cat "$work/c" >"$work/web/config.php"
    case "$(curl -s "http://127.0.0.1:$port/login.php")" in *'">Username:</td>'*) ok "$db_kind: without the setting it is \"Username:\"" ;;
    *) fail "$db_kind: the login page without the setting" ;; esac

    # the settings page: an address of one's own, and another name
    login username short two >/dev/null
    page=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php")
    ufid=$(printf '%s' "$page" | sed -n 's/.*name="ufid" value="\([^"]*\)".*/\1/p' | head -n 1)
    set_login() {
        curl -s -o /dev/null -b "$work/jar" -d ufid="$ufid" -d user_id=12 --data-urlencode "new_login_name=$1" -d new_password="${2:-two}" -d confirm_new_password="${2:-two}" \
            -d change_login_info=1 "http://127.0.0.1:$port/xsettings.php"
        db_get "SELECT user_name FROM maia_users WHERE id = 12"
    }
    said() { curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php" | sed 's/<[^>]*>/ /g' | grep -F -c -e "$1"; }
    # both turned off in the system configuration: the page does not have the
    # forms, and what is sent all the same changes nothing
    db_do "UPDATE maia_config SET enable_username_changes = 'N', enable_address_linking = 'N'"
    page=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php")
    case "$page" in *'name="add_email_address"'* | *'type="text" name="new_login_name"'*) fail "$db_kind: linking addresses and changing names turned off: the page has the forms" ;;
    *) ok "$db_kind: linking addresses and changing names turned off: the page has no form for them" ;; esac
    : >"$work/php.log"
    curl -s -o /dev/null -b "$work/jar" -d ufid="$ufid" --data-urlencode "login=thirteen@terranova.net" -d authpass=three -d add_email_address=1 "http://127.0.0.1:$port/xsettings.php"
    is "13 1" "$(db_get "SELECT maia_user_id FROM users WHERE id = 13") $(said "Linking addresses is turned off here. Please ask your administrator to link an address to your account.")" \
        "an address that is sent all the same is not linked, and the page says so"
    grep -q -F "account 'short' (id 12) asked to link an address: refused" "$work/php.log" && ok "$db_kind: the log has it" || fail "$db_kind: the log: $(cat "$work/php.log")"
    is "short 1" "$(set_login sneaky new-two) $(said "Your password has been changed.")" "a name that is sent all the same is not taken: the form is for the password"
    is "in 12" "$(login username short new-two)" "which is the new one"
    db_do "UPDATE maia_users SET user_level = 'S' WHERE id = 12"
    ufid=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php" | sed -n 's/.*name="ufid" value="\([^"]*\)".*/\1/p' | head -n 1)
    is renamed "$(set_login renamed)" "the superadministrator's form has the name, and takes it"
    db_do "UPDATE maia_users SET user_level = 'U', user_name = 'short' WHERE id = 12"
    login username short two >/dev/null
    ufid=$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php" | sed -n 's/.*name="ufid" value="\([^"]*\)".*/\1/p' | head -n 1)
    # and turned on
    db_do "UPDATE maia_config SET enable_username_changes = 'Y', enable_address_linking = 'Y'"
    is short "$(set_login FOURTEEN)" "another account's name is not free, in capitals either"
    is twelve "$(set_login twelve)" "one that is free is taken"
    curl -s -o /dev/null -b "$work/jar" -d ufid="$ufid" --data-urlencode "login=Thirteen@Terranova.net" -d authpass=three -d add_email_address=1 "http://127.0.0.1:$port/xsettings.php"
    is 12 "$(db_get "SELECT maia_user_id FROM users WHERE id = 13")" "another account's login, typed as its address, brings its address over"

    # what the system configuration leaves to users, and what not: whether
    # their mail is checked at all. filter ADDRESS-ID FIELD=VALUE...: sent by
    # hand; checks: of 12's two addresses, virus, spam, attachments, headers
    db_do "INSERT INTO policy (id, policy_name, bypass_virus_checks, bypass_spam_checks, bypass_banned_checks, bypass_header_checks, discard_spam) VALUES (912, 'a', 'N', 'N', 'N', 'N', 'N');
           INSERT INTO policy (id, policy_name, bypass_virus_checks, bypass_spam_checks, bypass_banned_checks, bypass_header_checks, discard_spam) VALUES (913, 'b', 'Y', 'N', 'N', 'Y', 'N');
           UPDATE users SET policy_id = 912 WHERE id = 12; UPDATE users SET policy_id = 913 WHERE id = 13"
    filter() {
        _id=$1; shift
        for _f; do set -- "$@" -d "$_f"; shift; done
        curl -s -o /dev/null -b "$work/jar" -d ufid="$ufid" -d address_id="$_id" "$@" "http://127.0.0.1:$port/xsettings.php"
    }
    checks() { echo $(db_get "SELECT bypass_virus_checks, bypass_spam_checks, bypass_banned_checks, bypass_header_checks, discard_spam FROM policy WHERE id IN (912, 913) ORDER BY id"); }
    before=$(checks)
    db_do "UPDATE maia_config SET user_virus_scanning = 'N', user_spam_filtering = 'N', user_banned_files_checking = 'N', user_bad_header_checking = 'N'"
    case "$(curl -s -b "$work/jar" "http://127.0.0.1:$port/settings.php?addid=12")" in
    *'name="viruses"'* | *'name="spam"'* | *'name="banned"'* | *'name="headers"'*) fail "$db_kind: the four checks, not left to users: the page has the choice" ;;
    *'name="virus_destiny"'*) ok "$db_kind: the four checks, not left to users: the page has no choice of them" ;;
    *) fail "$db_kind: no form with the settings of an address" ;; esac
    filter 12 viruses=no spam=no banned=no headers=no upone=1
    is "$before" "$(checks)" "and what is sent all the same turns none of them off"
    filter 12 spam_destiny=discard upall=1
    is "$(echo "$before" | sed 's/N$/Y/; s/\(|N\) /|Y /')" "$(checks)" "all addresses at once: what users may choose is set, and each keeps the checks that it had"
    db_do "UPDATE maia_config SET user_spam_filtering = 'Y'"
    filter 12 viruses=no spam=no upone=1
    is "N Y N N" "$(db_get "SELECT bypass_virus_checks, bypass_spam_checks, bypass_banned_checks, bypass_header_checks FROM policy WHERE id = 912" | tr '|' ' ')" "one that is left to users is turned off, and only that one"
    db_do "UPDATE maia_config SET user_spam_filtering = 'N'; UPDATE maia_users SET user_level = 'S' WHERE id = 12"
    filter 12 viruses=no spam=yes upone=1
    is "Y N N N" "$(db_get "SELECT bypass_virus_checks, bypass_spam_checks, bypass_banned_checks, bypass_header_checks FROM policy WHERE id = 912" | tr '|' ' ')" "an administrator has the choice of all"
    db_do "UPDATE maia_config SET user_virus_scanning = 'Y', user_spam_filtering = 'Y', user_banned_files_checking = 'Y', user_bad_header_checking = 'Y'; UPDATE maia_users SET user_level = 'U' WHERE id = 12"

    # the primary address: of one's own account (12, which has 13's address
    # now), and of nobody else's (11, which has 16 linked to it)
    primary() { curl -s -o /dev/null -b "$work/jar" -d ufid="$ufid" -d user_id="$1" -d "make_primary_$2=1" "http://127.0.0.1:$port/xsettings.php"; db_get "SELECT primary_email_id FROM maia_users WHERE id = $1"; }
    : >"$work/php.log"
    is 11 "$(primary 11 16)" "another account's primary address is not changed"
    grep -q -F "user_id doesn't match.  Expected 12 but got 11" "$work/php.log" && ok "$db_kind: the log has it" || fail "$db_kind: the log: $(cat "$work/php.log")"
    is 13 "$(primary 12 13)" "one's own is"

    # (of Maia's own files: the system's PEAR modules and Smarty can be older
    # than its PHP)
    trouble=$(grep -E "PHP (Warning|Notice|Deprecated|Fatal|Parse)" "$work/php.log" | grep -F -e " in $work/web/" -e "Fatal" | sort | uniq -c | head -5)
    [ -z "$trouble" ] && ok "$db_kind: PHP has nothing to say" || fail "$db_kind: PHP says: $trouble"
    db_close
done
[ ! -s "$work/imap.err" ] || fail "the IMAP stand-in: $(cat "$work/imap.err")"
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
