#!/bin/sh
# Tests upgrade/legacy-themes.sh: what a site changed in a theme whose pages
# were redesigned goes on in the legacy theme, which has the old pages; and
# the rollback.sh an upgrade writes leaves the web folder as it was. It uses
# a small tree and web folder of its own, and the functions as they are in
# upgrade/maia-upgrade.sh. Run it from the top of the source tree, on Linux:
#
#   sh tests/upgrade/legacy-themes-test.sh
#
# The upgrade tests (tests/linux/upgrade-and-test.sh and FreeBSD's) test the
# same in a whole upgrade.
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
warn() { echo "warning: $*"; }
top=$(pwd)
[ -f upgrade/legacy-themes.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The source tree's own legacy themes: each has the theme it came from beside
# it, and a name
for l in php/themes/*_legacy; do
    t=${l%_legacy}
    [ -f "$t/css/theme.css" ] && [ -s "$l/name" ] && [ -f "$l/templates/login.tpl" ] \
        && ok "$(basename "$l") has the old pages of $(basename "$t"), which has new ones" \
        || fail "$l is not the legacy theme of a redesigned one"
done

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
tmp=$work/tmp; web_path=$work/www/maia; backup=$work/backup
mkdir -p "$tmp" "$web_path"

# shellcheck disable=SC2034
OS=linux; backup_made=0; has_scanner=0; was_running=0; enable_change=; count_pkgnew=0
owner_of() { stat -c '%u:%g' "$1"; }
mode_of()  { stat -c '%a' "$1"; }
for f in sha256_of make_backup keep_copy make_dirs put pkgnew rollback_start write_rollback; do
    sed -n "/^$f() {/,/^}/p" upgrade/maia-upgrade.sh
done >"$tmp/functions"
# shellcheck disable=SC1091
. "$tmp/functions"
# shellcheck disable=SC1091
. ./upgrade/old-files.sh
# shellcheck disable=SC1091
. ./upgrade/legacy-themes.sh

# This version's tree: the theme sea has new pages and its old ones in
# sea_legacy; the theme hill is as it was
tree=$work/tree
mkdir -p "$tree/upgrade" && cd "$tree" || exit 2
while IFS='|' read -r f content; do
    mkdir -p "$(dirname "php/$f")"; echo "$content" >"php/$f"
done <<'FILES'
themes/sea/name|Sea
themes/sea/css/theme.css|new style
themes/sea/images/logo.gif|logo
themes/sea_legacy/name|Sea Legacy
themes/sea_legacy/templates/login.tpl|login page, newer
themes/sea_legacy/templates/stats.tpl|stats page
themes/sea_legacy/templates/help.tpl|help page
themes/sea_legacy/css/style.css|old style
themes/sea_legacy/images/logo.gif|logo
themes/hill/name|Hill
themes/hill/templates/login.tpl|login page
FILES
( cd php && find . -type f ) | sed 's|^\./||' | sort >"$tmp/web"

# The web folder of an earlier version: FILE CONTENT SHIPPED, where SHIPPED is
# the content Maia had in that file, or - where it had none
while IFS='|' read -r f content shipped; do
    mkdir -p "$web_path/$(dirname "$f")"
    echo "$content" >"$web_path/$f"
    [ "$shipped" = - ] || { echo "$shipped" >"$tmp/shipped"; echo "$(sha256_of "$tmp/shipped") php/$f"; }
done >upgrade/shipped-checksums.txt <<'FILES'
themes/sea/name|Our Sea|Sea
themes/sea/templates/login.tpl|login page, changed here|login page
themes/sea/templates/stats.tpl|stats page|stats page
themes/sea/templates/help.tpl|help page|an older help page
themes/sea/templates/gone.tpl|a page no version has now, changed here|a page no version has now
themes/sea/css/style.css|old style, changed here|old style
themes/sea/images/logo.gif|our logo|logo
themes/sea/images/ours/house.png|the site's own picture|-
themes/sea/compiled/login.tpl.php|compiled|-
themes/hill/name|Hill|Hill
themes/hill/templates/login.tpl|login page, changed here|login page
FILES
echo 'login page, new once' >"$web_path/themes/sea/templates/login.tpl.pkgnew"
chmod 640 "$web_path/themes/sea/templates/login.tpl"
state() { ( cd "$web_path" && find . ! -name . -exec stat -c '%n %A %u:%g %Y %s' {} \; | sed 's/^\(.*\) d\(.*\) [0-9]* [0-9]*$/\1 d\2/' | sort ); }
state >"$tmp/before"

legacy_themes_new "$web_path" >"$tmp/legacy-new"
[ "$(cat "$tmp/legacy-new")" = sea ] && ok "the theme whose legacy theme is new here is found" \
    || fail "found: $(cat "$tmp/legacy-new")"
# (this version's files, as maia-upgrade.sh puts them there)
make_backup
while read -r f; do
    [ -e "$web_path/$f" ] || { put "php/$f" "$web_path/$f"; echo "$web_path/$f" >>"$backup/new.txt"; }
done <"$tmp/web"
legacy_themes_carry "$web_path"
old_web_files "$web_path"

t=$web_path/themes/sea_legacy
has() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
has "$t/templates/login.tpl" 'login page, changed here' && has "$t/templates/login.tpl.pkgnew" 'login page, newer' \
    && [ -s "$backup/diffs$t/templates/login.tpl.diff" ] \
    && ok "a changed template goes on in the legacy theme, with this version's beside it and the difference saved" \
    || fail "the changed login.tpl is not in the legacy theme with a .pkgnew"
has "$t/css/style.css" 'old style, changed here' && ok "so does a changed stylesheet" || fail "the changed style.css is not in the legacy theme"
has "$t/images/logo.gif" 'our logo' && has "$web_path/themes/sea/images/logo.gif" 'our logo' \
    && ok "a changed logo is in both, as both use it" || fail "the changed logo is not in both themes"
has "$t/images/ours/house.png" "the site's own picture" && has "$web_path/themes/sea/images/ours/house.png" "the site's own picture" \
    && ok "a file the site added is copied, and stays" || fail "the site's own picture is not in both themes"
has "$t/templates/stats.tpl" 'stats page' && [ ! -e "$t/templates/stats.tpl.pkgnew" ] && ok "a file that was not changed is this version's" \
    || fail "stats.tpl in the legacy theme is not this version's"
has "$t/templates/help.tpl" 'help page' && [ ! -e "$t/templates/help.tpl.pkgnew" ] \
    && ok "so is one that is this version's already" || fail "help.tpl in the legacy theme has a .pkgnew"
has "$t/name" 'Sea Legacy' && ok "the legacy theme keeps its name" || fail "the legacy theme is called $(cat "$t/name")"
[ ! -e "$t/compiled" ] && ok "what Smarty compiled is not copied" || fail "compiled files were copied"
[ ! -e "$web_path/themes/sea/templates/login.tpl" ] && [ -f "$backup/moved$web_path/themes/sea/templates/login.tpl" ] \
    && [ ! -e "$web_path/themes/sea/templates/login.tpl.pkgnew" ] \
    && ok "the old file, which nothing uses there now, is in the backup folder, with its .pkgnew" \
    || fail "the old login.tpl is still in the theme with new pages"
[ "$(cat "$tmp/web-old-kept")" = themes/sea/templates/gone.tpl ] \
    && ok "a changed file that the legacy theme does not have stays, and is named" \
    || fail "named as left: $(cat "$tmp/web-old-kept")"
has "$web_path/themes/hill/templates/login.tpl" 'login page, changed here' && [ ! -e "$web_path/themes/hill_legacy" ] \
    && ok "a theme without a legacy theme is left alone" || fail "the theme hill was touched"

legacy_themes_say "$web_path" >"$tmp/said"
grep -q '^  themes/sea_legacy/templates/login.tpl$' "$tmp/said" && grep -q '^  themes/sea_legacy/css/style.css$' "$tmp/said" \
    && grep -q 'Sea Legacy, with the changes' "$tmp/said" && grep -q 'install the legacy theme' "$tmp/said" \
    && ok "the end of the upgrade names the changes, and says how to turn the old pages on" \
    || { fail "the end of the upgrade does not say it:"; cat "$tmp/said"; }
grep -q 'logo.gif' "$tmp/said" && fail "it says that the logo does not show, which it does" || ok "it leaves out the logo, which shows as it is"

state >"$tmp/after"
legacy_themes_new "$web_path" >"$tmp/legacy-new"
legacy_themes_carry "$web_path"
[ ! -s "$tmp/legacy-new" ] && state | cmp -s - "$tmp/after" && [ -z "$(legacy_themes_say "$web_path")" ] \
    && ok "the next upgrade carries nothing over again" || fail "the next upgrade carries something over again"

write_rollback
sh "$backup/rollback.sh" >"$tmp/rollback.log" 2>&1 || fail "rollback.sh stopped: $(cat "$tmp/rollback.log")"
if state | diff "$tmp/before" - >"$tmp/differ"; then
    ok "rollback.sh leaves the web folder exactly as it was"
else
    fail "after rollback.sh the web folder is not as it was:"
    sed 's/^/  /' "$tmp/differ"
fi

cd "$top" || exit 2
echo
[ "$failures" = 0 ] && echo "all checks passed" || { echo "$failures check(s) failed"; exit 1; }
