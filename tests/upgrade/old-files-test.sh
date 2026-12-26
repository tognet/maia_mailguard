#!/bin/sh
# Tests upgrade/old-files.sh, which moves the web interface's files that an
# earlier version had, and this one has not, to the backup folder; and that
# the rollback.sh an upgrade writes puts them back as they were. It uses a
# small tree and web folder of its own, and the functions as they are in
# upgrade/maia-upgrade.sh. Run it from the top of the source tree, on Linux:
#
#   sh tests/upgrade/old-files-test.sh
#
# The upgrade tests (tests/linux/upgrade-and-test.sh and FreeBSD's) test the
# same in a whole upgrade.
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
warn() { echo "warning: $*" >&2; }
top=$(pwd)
[ -f upgrade/old-files.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The list itself. A host's config.php is its own, though the first commits
# of the source tree had one: it must never be on the list.
if grep -q ' php/config\.php$' upgrade/shipped-checksums.txt; then
    fail "upgrade/shipped-checksums.txt names config.php, so an upgrade would move the site's own"
else
    ok "config.php is not in upgrade/shipped-checksums.txt"
fi
here=$(sed -n 's/^[0-9a-f]* \(php\/.*\)/\1/p' upgrade/shipped-checksums.txt | grep -v '^php/themes/' | sort -u \
    | while read -r f; do [ -e "$f" ] && echo "$f"; done)
[ -z "$here" ] && ok "but for the themes, it names no file of the web interface that this version has" \
    || fail "it names files that this version has: $here"

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
tmp=$work/tmp; web_path=$work/www/maia; backup=$work/backup
mkdir -p "$tmp" "$web_path"

# What old-files.sh uses of maia-upgrade.sh, and what writes rollback.sh
# shellcheck disable=SC2034
OS=linux; backup_made=0; has_scanner=0; was_running=0; enable_change=
owner_of() { stat -c '%u:%g' "$1"; }
mode_of()  { stat -c '%a' "$1"; }
for f in sha256_of make_backup rollback_start write_rollback; do
    sed -n "/^$f() {/,/^}/p" upgrade/maia-upgrade.sh
done >"$tmp/functions"
# shellcheck disable=SC1091
. "$tmp/functions"
# shellcheck disable=SC1091
. ./upgrade/old-files.sh

# This version's tree: one page, a theme with one template, and the list
tree=$work/tree
mkdir -p "$tree/php/admin" "$tree/php/themes/sea/templates" "$tree/upgrade"
echo 'page' >"$tree/php/stats.php"
echo 'page' >"$tree/php/admin/configtest.php"
echo 'template' >"$tree/php/themes/sea/templates/stats.tpl"
cd "$tree" || exit 2
( cd php && find . -type f ) | sed 's|^\./||' | sort >"$tmp/web"

# The web folder: this version's files, and beside them FILE CONTENT SHIPPED,
# where SHIPPED is the content Maia had in that file, or - where it had none
cp -R php/. "$web_path/"
echo 'config' >"$web_path/config.php"
while IFS='|' read -r f content shipped; do
    mkdir -p "$web_path/$(dirname "$f")"
    echo "$content" >"$web_path/$f"
    [ "$shipped" = - ] || { echo "$shipped" >"$tmp/shipped"; echo "$(sha256_of "$tmp/shipped") php/$f"; }
done >upgrade/shipped-checksums.txt <<'FILES'
admin/dblib.php|old page|old page
admin/schema.php|old page, changed here|old page
stats.php.orig|old copy|old copy
settings.php.orig|the site's own copy|old copy
index-old.php|the site's own page|-
themes/sea/templates/old.tpl|old template|old template
themes/sea/templates/old-changed.tpl|old template, changed here|old template
themes/sea/templates/site.tpl|the site's own template|-
themes/sea/templates/welcome/more/box.tpl|old template|old template
themes/sea/templates/settings/tab.tpl|old template|old template
themes/sea/templates/settings/site.tpl|the site's own template|-
themes/sea/compiled/old.tpl.php|compiled|compiled
themes/hill/templates/old.tpl|old template|old template
themes/hill/templates/old-changed.tpl|old template, changed here|old template
config.php|config|an old config.php
FILES
# a new version of a file, left beside it by an earlier upgrade
echo 'newer template' >"$web_path/themes/sea/templates/old.tpl.pkgnew"
chmod 750 "$web_path/themes/sea/templates/welcome"
chmod 640 "$web_path/admin/dblib.php"
state() { ( cd "$web_path" && find . ! -name . -exec stat -c '%n %A %u:%g %Y %s' {} \; | sed 's/^\(.*\) d\(.*\) [0-9]* [0-9]*$/\1 d\2/' | sort ); }
state >"$tmp/before"

old_web_files "$web_path" || fail "old_web_files stopped with status $?"

# moved FILE...: these are in the backup folder now, and not in the web folder
moved() {
    for f in "$@"; do
        [ ! -e "$web_path/$f" ] && [ -f "$backup/moved$web_path/$f" ] && grep -q -x -F "$web_path/$f" "$backup/moved.txt" \
            || { fail "$f was not moved to the backup folder"; return 1; }
    done
}
stays() {
    for f in "$@"; do [ -f "$web_path/$f" ] || { fail "$f is gone"; return 1; }; done
}
moved admin/dblib.php admin/schema.php && ok "old PHP files are moved, one changed here among them"
moved stats.php.orig && ok "an old file that is not PHP, as Maia shipped it, is moved"
stays settings.php.orig && ok "one that is not as Maia shipped it stays"
moved themes/sea/templates/old.tpl themes/sea/templates/old.tpl.pkgnew \
    && ok "a theme's old file, as Maia shipped it, is moved, and the .pkgnew beside it"
stays themes/sea/templates/old-changed.tpl \
    && [ "$(cat "$tmp/web-old-kept")" = themes/sea/templates/old-changed.tpl ] \
    && ok "a theme's old file that was changed here stays, and is named" \
    || fail "the theme's changed file is not named: $(cat "$tmp/web-old-kept")"
stays index-old.php themes/sea/templates/site.tpl themes/sea/templates/settings/site.tpl \
    && ok "the site's own files stay"
stays config.php && ok "config.php stays, whatever the list says"
stays themes/hill/templates/old.tpl themes/hill/templates/old-changed.tpl && ! grep -q hill "$tmp/web-old-kept" \
    && ok "a theme this version does not have is not looked into"
stays themes/sea/compiled/old.tpl.php && ok "nor is what Smarty compiled"
stays stats.php admin/configtest.php themes/sea/templates/stats.tpl && ok "this version's files stay"
[ ! -e "$web_path/themes/sea/templates/welcome" ] && ok "a folder this version does not have goes when it is empty" \
    || fail "themes/sea/templates/welcome is still there"
[ -d "$web_path/themes/sea/templates/settings" ] && ok "and stays when a file is left in it" \
    || fail "themes/sea/templates/settings is gone"
[ "$count_old" = 6 ] && ok "the count is right" || fail "it counts $count_old files, not 6"

state >"$tmp/after"
old_web_files "$web_path"
state | cmp -s - "$tmp/after" && [ "$count_old" = 6 ] && ok "a second time, nothing changes" \
    || fail "a second time, it changes something"

write_rollback
sh "$backup/rollback.sh" >"$tmp/rollback.log" 2>&1 || fail "rollback.sh stopped: $(cat "$tmp/rollback.log")"
if state | diff "$tmp/before" - >"$tmp/differ"; then
    ok "rollback.sh puts everything back, with the owner, mode and time it had"
else
    fail "after rollback.sh the web folder is not as it was:"
    sed 's/^/  /' "$tmp/differ"
fi

cd "$top" || exit 2
echo
[ "$failures" = 0 ] && echo "all checks passed" || { echo "$failures check(s) failed"; exit 1; }
