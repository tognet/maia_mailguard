#!/bin/sh
# A quick test of upgrade/convert-config.php, which makes the web
# interface's config.php for this version from one written before 1.05 (see
# docs/upgrade.txt): the PEAR DB connection strings it converts, the
# settings it carries over, and its --check. Needs PHP's command line, with
# PDO and its SQLite driver. Run from the top of the source tree:
#
#   sh tests/upgrade/convert-config-test.sh
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }

[ -f upgrade/convert-config.php ] || { echo "run this from the top of the source tree" >&2; exit 2; }
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

# settings TEMPLATE OLD: what the converted file sets, one per line
settings() {
    php upgrade/convert-config.php "$1" "$2" >"$tmp/new.php" 2>"$tmp/said" || return 1
    php -r 'error_reporting(E_ALL); include $argv[1];
        printf("%s|%s|%s\n", $maia_sql_dsn, $maia_dbuser, $maia_dbuser_pass);' "$tmp/new.php" 2>&1
}

for tpl in linux/cfg_tpl/config.php.tmpl freebsd/cfg_template/config.php.tmpl; do
    note "the connection strings, with $tpl"
    # the old string, and what the new file must set: the PDO string, the
    # account and the password
    while IFS='	' read -r old want; do
        printf '<?php\n    $maia_sql_dsn = %s;\n?>\n' "$old" >"$tmp/old.php"
        got=$(settings "$tpl" "$tmp/old.php")
        if [ "$got" = "$want" ]; then
            ok "$old -> $got"
        else
            fail "$old -> $got (not $want)"
            cat "$tmp/said"
        fi
    done <<'FORMS'
"mysqli://maia:passwd@tcp(localhost:3306)/maia"	mysql:host=localhost;port=3306;dbname=maia|maia|passwd
"mysql://amavis:p%40ss%3Aw0rd@tcp(db.example.net:3307)/maia"	mysql:host=db.example.net;port=3307;dbname=maia|amavis|p@ss:w0rd
'mysql://maia:pa@ss@tcp(localhost)/maia'	mysql:host=localhost;dbname=maia|maia|pa@ss
"mysqli://maia:passwd@unix(/var/run/mysqld/mysqld.sock)/maia"	mysql:unix_socket=/var/run/mysqld/mysqld.sock;dbname=maia|maia|passwd
"mysql://maia:pw@localhost/maia"	mysql:host=localhost;dbname=maia|maia|pw
"mysql://maia:pw@db:3306/maia"	mysql:host=db;port=3306;dbname=maia|maia|pw
"mysqli://maia:pw@tcp(localhost:3306)/maia?ssl=true"	mysql:host=localhost;port=3306;dbname=maia|maia|pw
"pgsql://maia:pw@tcp(pg.example:5432)/maia"	pgsql:host=pg.example;port=5432;dbname=maia|maia|pw
"pgsql://maia:pw@unix(/tmp/.s.PGSQL.5432)/maia"	pgsql:host=/tmp;port=5432;dbname=maia|maia|pw
"pgsql://maia:pw@unix(/var/run/postgresql)/maia"	pgsql:host=/var/run/postgresql;dbname=maia|maia|pw
"pgsql://maia@localhost/maia"	pgsql:host=localhost;dbname=maia|maia|
FORMS

    note "what it does not convert, with $tpl"
    for old in '"oci8://maia:pw@tcp(db:1521)/maia"' "'mysql:host=localhost;dbname=maia'" '$dsn' ; do
        printf '<?php\n    $maia_sql_dsn = %s;\n?>\n' "$old" >"$tmp/old.php"
        if php upgrade/convert-config.php "$tpl" "$tmp/old.php" >"$tmp/new.php" 2>"$tmp/said"; then
            fail "$old was converted"
        elif [ -s "$tmp/new.php" ]; then
            fail "$old: it failed, but printed a file"
        else
            ok "$old: $(cat "$tmp/said")"
        fi
    done
    printf '<?php\n    $loglevel = LOG_ERR;\n?>\n' >"$tmp/old.php"
    php upgrade/convert-config.php "$tpl" "$tmp/old.php" >/dev/null 2>"$tmp/said" \
        && fail "a config.php without \$maia_sql_dsn was converted" || ok "no \$maia_sql_dsn: $(cat "$tmp/said")"
done

note "the settings of a config.php from Maia 1.0"
tpl=linux/cfg_tpl/config.php.tmpl
if php upgrade/convert-config.php "$tpl" tests/upgrade/config-1.0.php >"$tmp/new.php" 2>"$tmp/said"; then
    ok "it was converted"
else
    fail "it was not converted"
fi
cat "$tmp/said"
php -l "$tmp/new.php" >/dev/null 2>&1 && ok "the result is PHP" || fail "the result is not PHP: $(php -l "$tmp/new.php" 2>&1)"
out=$(php -r 'error_reporting(E_ALL); include $argv[1];
    echo date_default_timezone_get(), "|", $default_display_language, "|", $loglevel, "|", $default_session_timeout, "|",
         $protection["high"][15], "|", $routing_domain, "|", $auth_pop3_port, "|", $base_url, "|",
         ini_get("memory_limit"), "|", !empty($enable_public_stats) ? "true" : "false", "|", $purifier_cache, "|",
         isset($smarty_path) ? $smarty_path : "(unset)", "|", count($maia_sql_connect_options), "\n";' "$tmp/new.php" 2>&1)
want="Europe/Berlin|de|$(php -r 'echo LOG_WARNING;')|30|4|mail.example.net|995|http://maia.example.net/|128M|false|/var/www/cache|(unset)|3"
if [ "$out" = "$want" ]; then
    ok "it sets what the old file set, and this version's new settings: $out"
else
    fail "it sets $out, not $want"
fi
for line in '$enable_stats_tracking = true;' '$banner_title = "Example Spam Filter";' "ini_set('memory_limit', '128M');" \
        '        $base_url = "https://maia.example.net/";' '        );'; do
    grep -q -F -x -e "    $line" -e "$line" "$tmp/new.php" && ok "it has, as written: $line" || fail "it does not have: $line"
done
grep -q -F "// \$smarty_path = \"/usr/share/php/smarty/libs\";" "$tmp/new.php" \
    && ok "the \$smarty_path without a Smarty 3 is left out, commented" || fail "the old \$smarty_path is not commented out"
[ "$(grep -c 'maia_sql_dsn = ' "$tmp/new.php")" = 1 ] && ok "\$maia_sql_dsn is set once" || fail "\$maia_sql_dsn is set more than once"
grep -q '__[A-Z]*__' "$tmp/new.php" && fail "a placeholder is left: $(grep '__[A-Z]*__' "$tmp/new.php")" || ok "no placeholder is left"

note "--check"
db=$tmp/maia.db
php -r '$d = new PDO("sqlite:" . $argv[1]); $d->exec("CREATE TABLE maia_users (id INTEGER)"); $d->exec("INSERT INTO maia_users VALUES (1)");' "$db"
printf '<?php\n$maia_sql_dsn = "sqlite:%s";\n$maia_dbuser = "";\n$maia_dbuser_pass = "";\n' "$db" >"$tmp/good.php"
php upgrade/convert-config.php --check "$tmp/good.php" 2>"$tmp/said" && ok "it connects: $(cat "$tmp/said")" \
    || fail "it does not connect: $(cat "$tmp/said")"
printf '<?php\n$maia_sql_dsn = "sqlite:%s/none/maia.db";\n$maia_dbuser = "";\n$maia_dbuser_pass = "";\n' "$tmp" >"$tmp/bad.php"
php upgrade/convert-config.php --check "$tmp/bad.php" 2>"$tmp/said" && fail "it connects where there is no database" \
    || ok "no database: $(cat "$tmp/said")"

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all checks passed"
