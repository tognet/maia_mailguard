#!/bin/sh
# conf-update.sh: a site's own maiad.conf, maia.conf and config.php, brought up
# to date by an upgrade (upgrade/conf-update.sh and .pl), without an install:
# made from this version's templates, as an earlier version had them.
#
#   sh tests/conf-update.sh
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/conf-update.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' EXIT
cfg_tpl=linux/cfg_tpl
c=upgrade/conf-update.pl

# the digest's headings and the order of its lists, as Maia shipped them before
cat >"$work/was" <<'EOT'
$titles = { 'spam'        =>  "Spam Quarantine",
            'virus'       =>  "Virus Quarantine",
            'attachment' =>  "Banned File Attachments",
            'header'  =>  "Invalid Email Headers",
            'ham'         =>  "Delivered Email"
};
EOT
# an earlier version's: a maiad.conf without $sevenzip and with the settings that
# do nothing now, a maia.conf with the digest as it was, a config.php with
# Exchange's; and what the site set
earlier() {
    awk '/^# 7-Zip \(/ { skip = 1 } !skip { print } skip && /^\$sevenzip/ { skip = 0 }' "$cfg_tpl/maiad.conf.tmpl" \
        | sed -e 's/__[A-Z]*__/x/g' -e 's/Maia Mailguard 1[^"]*"/Maia Mailguard 1.0.5"/' -e 's/^\$max_servers = .*/$max_servers = 7;  # this site/' >"$work/maiad.conf"
    printf '%s\n' '$enable_db = 1;' '$enable_global_cache = 1;' | sed '/^1;/d' >"$work/idle"
    awk -v f="$work/idle" '{ print } /^@lookup_sql_dsn/ { while ((getline l < f) > 0) print l }' "$work/maiad.conf" >"$work/m" && mv "$work/m" "$work/maiad.conf"
    awk -v f="$work/was" '/^\$titles = / { skip = 1; while ((getline l < f) > 0) print l }
        /^@report_order = / { print "@report_order = (\047spam\047,\047ham\047,\047virus\047,\047attachment\047,\047header\047);"; next }
        !skip { print } skip && /;$/ { skip = 0 }' "$cfg_tpl/maia.conf.tmpl" | sed 's/__[A-Z]*__/x/g' >"$work/maia.conf"
    sed -e 's/__[A-Z]*__/x/g' -e '/\$enable_public_stats = /d' -e 's/\$enable_public_stats/that setting/g' "$cfg_tpl/config.php.tmpl" >"$work/config.php"
    sed -i.bak 's/^\( *\)\$auth_method = "internal";/&\
\1$auth_exchange_params = "{host}INBOX";/' "$work/config.php" && rm -f "$work/config.php.bak"
}
list() { perl "$c" list "$1" "$cfg_tpl/$1.tmpl" "$work/$1"; }
make() { perl "$c" make "$1" "$cfg_tpl/$1.tmpl" "$work/$1" 2026-12-27 >"$work/new"; }
names() { list "$1" | cut -f 1,2 | tr '\t\n' '  '; }

earlier
got=$(names maiad.conf)
[ "$got" = 'add $sevenzip out $enable_db out $enable_global_cache set $X_HEADER_LINE ' ] && ok "maiad.conf: what is new, what does nothing any more, and the version's name" || fail "maiad.conf: $got"
[ "$(names maia.conf)" = 'set $titles set @report_order ' ] && ok "maia.conf: the digest's headings and order, which are as Maia shipped them" || fail "maia.conf: $(names maia.conf)"
got=$(names config.php)
[ "$got" = 'add $enable_public_stats out $auth_exchange_params ' ] && ok "config.php: the same" || fail "config.php: $got"

make maiad.conf
diff "$work/maiad.conf" "$work/new" | sed -n 's/^< //p' >"$work/gone"
[ "$(sed 's/ = .*//' "$work/gone" | tr '\n' ' ')" = '$X_HEADER_LINE $enable_db $enable_global_cache ' ] && grep -q '^#\$enable_db = 1;$' "$work/new" && grep -q '^\$max_servers = 7;  # this site$' "$work/new" \
    && ok "nothing else in it changes" || { fail "what is gone from maiad.conf:"; cat "$work/gone"; }
sed -n '/^\$ripole/,/^\$sevenzip/p' "$work/new" | grep -c '^#' | grep -q -x 8 && ok "\$sevenzip is where this version has it, with its text" || { fail "\$sevenzip:"; grep -n -B12 '^\$sevenzip' "$work/new"; }
cp "$work/new" "$work/maiad.conf"
[ -z "$(names maiad.conf)" ] && ok "and nothing is left to do then" || fail "left to do: $(names maiad.conf)"
[ "$(perl "$c" differs maiad.conf "$cfg_tpl/maiad.conf.tmpl" "$work/maiad.conf" | tr '\n' ' ')" = '$max_servers $mydomain $myhostname @lookup_sql_dsn ' ] \
    && ok "what the site has otherwise is named" || fail "otherwise than this version: $(perl "$c" differs maiad.conf "$cfg_tpl/maiad.conf.tmpl" "$work/maiad.conf" | tr '\n' ' ')"

# a version between releases has a name with a hyphen (1.1.0-dev)
sed 's/Maia Mailguard 1[^"]*"/Maia Mailguard 1.0.9-dev"/' "$work/new" >"$work/maiad.conf"
[ "$(names maiad.conf)" = 'set $X_HEADER_LINE ' ] && ok "the name of a version in the making is Maia's own too" || fail "with 1.0.9-dev: $(names maiad.conf)"

make maia.conf
sed 's/__[A-Z]*__/x/g' "$cfg_tpl/maia.conf.tmpl" | cmp -s - "$work/new" && ok "maia.conf is this version's then, and the same everywhere else" \
    || { fail "maia.conf brought up to date:"; sed 's/__[A-Z]*__/x/g' "$cfg_tpl/maia.conf.tmpl" | diff - "$work/new"; }
cp "$work/maia.conf" "$work/m"
sed -e 's/"Spam Quarantine"/"Junk mail"/' -e "s/^@report_order = .*/@report_order = ('spam','ham');/" "$work/m" >"$work/maia.conf"
[ -z "$(names maia.conf)" ] && make maia.conf && cmp -s "$work/maia.conf" "$work/new" && ok "a site's own headings and order stay" || fail "with the site's own: $(names maia.conf)"

# a site's way to do without one; a setting that others go by; a name of its own
earlier
{ sed '/^1;/d' "$work/maiad.conf"; printf '%s\n' '#$sevenzip = 0;' '$db_home = "$MYHOME/db";' '$x = "$db_home/x";' '1;'; } | sed 's/Maia Mailguard 1.0.5/Joe'"'"'s filter/' >"$work/m"
mv "$work/m" "$work/maiad.conf"
[ "$(names maiad.conf)" = 'out $enable_db out $enable_global_cache ' ] && ok "one that is commented out is not added, one in use not taken out, and the site's own name stays" || fail "with the site's own ways: $(names maiad.conf)"
sed -i.bak 's/\$auth_method = "internal"/$auth_method = "exchange"/' "$work/config.php"
[ "$(names config.php)" = 'add $enable_public_stats ' ] && ok "Exchange's settings stay while config.php logs users in with them" || fail "with exchange: $(names config.php)"
# none of the settings before it are there: it goes before the end
printf '%s\n' 'use strict;' '$max_servers = 2;' '1;' >"$work/maiad.conf"
make maiad.conf
[ "$(tail -n 1 "$work/new")" = "1;" ] && grep -q '^\$sevenzip' "$work/new" && ok "a short file gets it before its end" || { fail "a short file:"; cat "$work/new"; }

# the upgrade's step (upgrade/conf-update.sh)
earlier
rm -f "$work"/*.bak
tmp=$work/tmp; backup=$work/backup; mkdir -p "$tmp" "$backup/files"
: >"$backup/replaced.txt"
warn() { echo "warning: $*"; }
php_bin=true; php_cli() { return 0; }
keep_copy() { mkdir -p "$backup/files$(dirname "$1")"; cp -p "$1" "$backup/files$1"; }
program() { keep_copy "$2"; cat "$1" >"$2"; }
pkgnew() { cp "$1" "$2.pkgnew"; }
. ./upgrade/conf-update.sh
echo old >"$work/maiad.conf.pkgnew"
conf_look "$work/maiad.conf" "$work/maia.conf" "$work/config.php"
conf_say >"$work/said"
grep -q '^  - adds \$sevenzip: 7-Zip' "$work/said" && grep -q '^  - comments out \$enable_db: ' "$work/said" && ! awk 'length($0) > 80 { l = 1 } END { exit !l }' "$work/said" \
    && ok "it is said, for the question" || { fail "the question's text:"; cat "$work/said"; }
for f in maiad.conf maia.conf config.php; do config "$cfg_tpl/$f.tmpl" "$work/$f"; done
grep -q '^\$sevenzip' "$work/maiad.conf" && grep -q '^ *\$enable_public_stats = false' "$work/config.php" && [ -z "$(find "$work" -maxdepth 1 -name '*.pkgnew')" ] \
    && ok "each file is brought up to date, and the .pkgnew of an earlier upgrade is gone" || { fail "after the upgrade's step:"; ls "$work"; }
conf_left | tr '\n' ' ' | tr -s ' ' >"$work/said"
grep -q ' maiad.conf: \$sevenzip added; \$enable_db and \$enable_global_cache commented out; \$X_HEADER_LINE set to this version maia.conf: \$titles and @report_order set to this version config.php: \$enable_public_stats added; ' "$work/said" \
    && grep -q "$work/maiad.conf: \$max_servers \$" "$work/said" && [ -s "$backup/diffs$work/maiad.conf.diff" ] \
    && ok "the last words say what was done, and what this host has otherwise" || { fail "the last words:"; cat "$work/said"; }
earlier; conf_do=0; rm -f "$tmp"/conf-*
for f in maiad.conf maia.conf config.php; do config "$cfg_tpl/$f.tmpl" "$work/$f"; done
[ -f "$work/maiad.conf.pkgnew" ] && ! grep -q '^\$sevenzip' "$work/maiad.conf" && ok "with no as the answer, this version's goes beside it" || fail "with no as the answer: $(ls "$work")"
rm -f "$work"/*.pkgnew; conf_do=1
{ echo 'this is ( no Perl'; cat "$work/maiad.conf"; } >"$work/m" && mv "$work/m" "$work/maiad.conf"; cp "$work/maiad.conf" "$work/before"
config "$cfg_tpl/maiad.conf.tmpl" "$work/maiad.conf" >"$work/said"
cmp -s "$work/before" "$work/maiad.conf" && [ -f "$work/maiad.conf.pkgnew" ] && grep -q 'could not be brought up to date' "$work/said" && ok "a file that cannot be read then is left, and it is said" || { fail "a file that cannot be read:"; cat "$work/said"; }
[ "$failures" = 0 ] && echo "all checks passed"
exit "$failures"
