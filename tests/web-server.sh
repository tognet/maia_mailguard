# web-server.sh: the web interface's own pages on a web server of the test's
# own, PHP's, with a database of the test's own (databases.sh). For the tests of
# the pages; read with ".", from the top of the source tree, as root. It needs
# PHP (PDO's drivers for MySQL and PostgreSQL, PEAR's Log, Net_SMTP, Net_Socket
# and Auth_SASL, and Smarty) and curl.
#
# MAIA_TEST_SMARTY: the folder of Smarty.class.php (/usr/share/php/smarty4).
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
# (HTML Purifier, which the page with a message needs, from Maia's own archive)
mkdir "$work/purifier" && tar -xzf "$(ls "$tree"/files/htmlpurifier-*.tar.gz | sort -V | tail -n 1)" -C "$work/purifier" --strip-components=1 &&
    sed "s|/var/htmlpurifier/|$work/purifier/|" php/mime.php >"$work/web/mime.php" && grep -q -F "$work/purifier/library" "$work/web/mime.php" || exit 2
# (and what is in Maia's own archives of the PEAR modules that the lists of
# messages and the messages need: Ubuntu has no packages of them)
mkdir "$work/pear" && tar -xzf "$(ls "$tree"/files/pear/Pager-*.tgz | sort -V | tail -n 1)" -C "$work/pear" --strip-components=1 || exit 2
# (a page of the test's: whose the session is)
cat >"$work/web/who.php" <<'WHO'
<?php require_once "constants.php"; session_name(MAIA_SESSION); session_start(); echo isset($_SESSION["uid"]) ? $_SESSION["uid"] : "nobody";
WHO
php -d include_path=".:$tree/files/composer/net-imap:$tree/files/composer/mail-mimedecode:$work/pear:/usr/share/php" -d display_errors=0 -d log_errors=1 -d error_log="$work/php.log" \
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
# account ID NAME ADDRESS [PASSWORD]: one, with its primary address (id the same)
account() {
    db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES ($1, 7, 1, '$3', $1, 0);
           INSERT INTO maia_users (id, user_name, primary_email_id, password) VALUES ($1, '$2', $1, ${4:-NULL});"
}
n=0; until curl -s -o /dev/null "http://127.0.0.1:$port/who.php" || [ "$n" -ge 20 ]; do n=$((n + 1)); sleep 1; done
# With the session of the last login: page URL, what it shows; post URL
# [curl's options], a form that is sent to it, with the session's token
page() { curl -s -b "$work/jar" "http://127.0.0.1:$port/$1"; }
post() {
    _to=$1; shift
    _ufid=$(page settings.php | sed -n 's/.*name="ufid" value="\([^"]*\)".*/\1/p' | head -n 1)
    curl -s -b "$work/jar" -d ufid="$_ufid" "$@" "http://127.0.0.1:$port/$_to"
}
# php_quiet: that PHP had nothing to say. (Of Maia's own files: the system's
# PEAR modules and Smarty can be older than its PHP.)
php_quiet() {
    _trouble=$(grep -E "PHP (Warning|Notice|Deprecated|Fatal|Parse)" "$work/php.log" | grep -F -e " in $work/web/" -e "Fatal" | sort | uniq -c | head -5)
    [ -z "$_trouble" ] && ok "$db_kind: PHP has nothing to say" || fail "$db_kind: PHP says: $_trouble"
}
