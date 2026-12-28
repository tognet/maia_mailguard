#!/bin/sh
# own-files.sh: files of the site's own in the folders of an earlier Maia that
# the upgrade moves, and folders that are not Maia's alone, which it leaves
# (upgrade/own-files.sh, upgrade/linux-legacy.sh, upgrade/freebsd-package.sh).
# In a folder of its own, with the upgrade's own functions: no Maia Mailguard
# is needed, and none is touched. The whole upgrade is tested with some of them
# in tests/linux/legacy-upgrade-and-test.sh and
# tests/freebsd/package-upgrade-and-test.sh.
#
#   sh tests/own-files.sh
set -u
cd "$(dirname "$0")/.." || exit 2
top=$PWD
failures=0
t_ok()   { echo "ok   - $*"; }
t_fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/own-files-test.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' EXIT
says() { if tr '\n' ' ' <"$work/out" | sed 's/ \*\*\*  */ /g; s/  */ /g' | grep -q -F -e "$1"; then t_ok "$2"; else t_fail "$2: it does not say \"$1\""; sed 's/^/  /' "$work/out" | head -n 60; fi; }
says_not() { if grep -q -F -e "$1" "$work/out"; then t_fail "$2: it says \"$1\""; else t_ok "$2"; fi; }
is() { if [ "$1" = "$2" ]; then t_ok "$3"; else t_fail "$3: got \"$1\", not \"$2\""; fi; }

# the upgrade's functions, and what it has found by then
sed -n '/^make_backup() {/,/^}/p;/^keep_copy() {/,/^}/p;/^keep_all() {/,/^}/p;/^make_dirs() {/,/^}/p;/^room() {/,/^}/p;/^room_says() {/,/^}/p;/^setting() {/,/^}/p;/^legacy_web_config() {/,/^}/p' upgrade/maia-upgrade.sh >"$work/functions.sh"
cat >"$work/try.sh" <<'TRY'
. ./linux/scripts/installer-lib.sh
. "$W/functions.sh"
owner_of() { stat -c '%u:%g' "$1" 2>/dev/null || stat -f '%u:%g' "$1"; }
mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
# (the crontabs of this host, in $W/jobs: WHERE|FILE)
job_files() { cat "$W/jobs" 2>/dev/null; }
systemctl() { return 0; }
pkg() { return 1; }

OS=linux
backup=$W/backup; backup_made=0; tmp=$W/tmp; mkdir -p "$tmp"
. ./upgrade/own-files.sh
. ./upgrade/linux-legacy.sh
scripts_dir=$W/new/scripts; templates_dir=$W/new/templates; conf_dir=$W/new/etc; maiad_bin=$W/new/maiad
lg_maiad=; lg_maiad_conf=; lg_maia_conf=$W/old/maia.conf; lg_scripts=$W/old/maia/scripts; lg_templates=$W/old/maia/templates; lg_service=; lg_web=
daemon_user=amavis
eval "$TRY"
TRY
# try COMMANDS [ANSWERS]
try() { printf "${2:-}" | W=$work TRY=$1 "${SHELL_UNDER_TEST:-sh}" "$work/try.sh" >"$work/out" 2>&1; st=$?; }
# old: an install laid out as before 1.05, with files of the site's own
old() {
    rm -rf "${work:?}/old" "${work:?}/new" "${work:?}/backup" "${work:?}/tmp"; : >"$work/jobs"
    mkdir -p "$work/old/maia/scripts/lib" "$work/old/maia/templates"
    for f in process-quarantine.pl expire-quarantine-cache.pl configtest.pl load-sa-rules.pl stats-snapshot.pl; do echo "# $f" >"$work/old/maia/scripts/$f"; done
    for f in digest.tpl reminder.tpl newuser.tpl; do echo "$f" >"$work/old/maia/templates/$f"; done
    printf '$script_dir = "%s";\n$template_dir = "%s";\n1;\n' "$work/old/maia/scripts" "$work/old/maia/templates" >"$work/old/maia.conf"
    echo "an old copy" >"$work/old/maia/scripts/configtest.pl.bak"
    printf '#!/bin/sh\necho mine\n' >"$work/old/maia/scripts/my-report.sh"; chmod 750 "$work/old/maia/scripts/my-report.sh"
    echo "part of it" >"$work/old/maia/scripts/lib/report.inc"
    echo "logo" >"$work/old/maia/templates/logo.png"
    echo "a template of the site's" >"$work/old/maia/templates/mine.tpl"
}

# ------------------------------------------------ all the paths, at once
old
try 'legacy_confirm; echo "goes on: $lg_scripts"' '\n'
is "$st" 0 "the paths it found: Enter takes them all"
says "the scripts' folder: $work/old/maia/scripts" "they are shown"
says "Is this right?" "with one question"
is "$(grep -c -- '->' "$work/out")" 0 "and no more"
says "goes on: $work/old/maia/scripts" "and the upgrade goes on"
try 'legacy_confirm; echo "templates: $lg_templates."' "n\n\n\n\n\n-\n\n\n"
says "templates: ." "no: each one is asked for, and - is none"

# ----------------------------------------------- files of the site's own
cp "$work/old/maia.conf" "$work/maia.conf.was"
echo "*/5 * * * * $work/old/maia/scripts/my-report.sh >/dev/null" >"$work/crontab"
echo "/var/spool/cron/crontabs/amavis|$work/crontab" >"$work/jobs"
try 'legacy_confirm >/dev/null; own_announce scripts "$lg_scripts" "$scripts_dir"; legacy_move; own_says' '\n'
is "$st" 0 "the move runs to its end"
says "files of your own in $work/old/maia/scripts, carried over to $work/new/scripts" "they are named before anything changes"
is "$(cat "$work/new/scripts/my-report.sh" 2>&1 | tail -n 1)" "echo mine" "a script of the site's own is at the new place"
[ -x "$work/new/scripts/my-report.sh" ] && t_ok "with its mode" || t_fail "it is not executable any more"
is "$(cat "$work/old/maia/scripts/my-report.sh" 2>&1 | tail -n 1)" "echo mine" "and its old path leads there"
is "$(cat "$work/new/scripts/lib/report.inc" 2>&1)" "part of it" "a file in a folder below, too"
is "$(cat "$work/new/templates/logo.png" 2>&1)" "logo" "and one beside the templates"
is "$(cat "$work/new/templates/mine.tpl" 2>&1)" "a template of the site's" "and a template of its own"
[ ! -e "$work/new/scripts/configtest.pl.bak" ] && [ -f "$work/backup/files$work/old/maia/scripts/configtest.pl.bak" ] \
    && t_ok "an old copy of one of Maia's scripts stays in the backup folder" || t_fail "an old copy of one of Maia's scripts was carried over"
[ ! -e "$work/new/scripts/process-quarantine.pl" ] && t_ok "Maia's own old scripts are not carried over" || t_fail "one of Maia's old scripts was carried over"
says "YOUR OWN FILES WERE FOUND: TRY EACH ONE BY HAND, AND WATCH IT" "the last words are about them"
says "run by /var/spool/cron/crontabs/amavis: */5 * * * * $work/old/maia/scripts/my-report.sh" "with the job that runs it"
says "try it: su -s /bin/sh amavis -c '$work/new/scripts/my-report.sh'" "and how to try it, as that account"
is "$(grep -c "new/scripts/my-report.sh$" "$work/backup/new.txt")" 1 "rollback.sh knows of it"
# (nothing of the site's own: nothing is said)
old; rm -rf "$work/old/maia/scripts/lib" "$work/old/maia/scripts/my-report.sh" "$work/old/maia/templates/logo.png"
try 'legacy_confirm >/dev/null; own_announce scripts "$lg_scripts" "$scripts_dir"; legacy_move; own_says' '\n'
says_not "OWN FILES" "where there are none, nothing is said of them"

# ------------------------------------------- folders that are not Maia's alone
# (the file system as it is before and after)
all() { ( cd "$work/old" && find . | sort; find . -type f -exec cat {} + ) | cksum; }
refused() { # WHY
    is "$st" 1 "$1: the upgrade stops"
    says "THE UPGRADE STOPPED ITSELF: " "$1: it says so"
    says "Nothing was changed." "$1: and that nothing was changed"
    is "$(all)" "$before" "$1: nothing was"
    says_not "goes on" "$1: and it goes no further"
}
old; mkdir -p "$work/old/bin"; cp "$work/old/maia/scripts/"*.pl "$work/old/bin/"; echo x >"$work/old/bin/tool"
before=$(all)
try 'PATH=$PATH:$W/old/bin; lg_scripts=$W/old/bin/; legacy_confirm; echo "goes on"' '\n'
refused "a folder where programs are looked for"
says "one where programs are looked for" "and why"
says "In it, and not Maia's: tool" "with what is in it"
says "mv configtest.pl" "and how Maia's scripts get a folder of their own"
old; before=$(all)
try 'lg_scripts=$W/old/maia/templates; lg_templates=; legacy_confirm; echo "goes on"' '\n'
refused "a folder with none of Maia's scripts"
says "It has none of Maia's files in it." "and why"
old; for i in 1 2 3 4 5 6 7 8 9; do echo x >"$work/old/maia/scripts/other-$i"; done; before=$(all)
try 'legacy_confirm; echo "goes on"' '\n'
refused "a folder with more of others' files than of Maia's"
says "It has 11 files that are not Maia's, and 6 that are." "and why"
says "and 5 more" "without naming them all"
# unattended, by installer.tmpl
old; before=$(all); mkdir -p "$work/tree"
for d in linux upgrade maia_scripts maia_templates php frontend; do [ -e "$work/tree/$d" ] || ln -s "$top/$d" "$work/tree/$d"; done
printf 'UPGRADE\nLEGACY_SCRIPTS=/usr/local/bin\nLEGACY_MAIA_CONF=%s\n' "$work/old/maia.conf" >"$work/tree/installer.tmpl"
( cd "$work/tree" && W=$work TRY='legacy_confirm; echo "goes on"' MAIA_INSTALL_UNATTENDED=1 sh "$work/try.sh" ) >"$work/out" 2>&1 </dev/null; st=$?
refused "unattended, the system's own folder"
says "as installer.tmpl says" "and who named it"
# the system's folders, by name
TMPDIR=/tmp
wrong=
for d in /usr/local/bin /etc /etc/cron.d /var/www/html /home/joe /usr/local/share /; do ( tmp=$work; . ./upgrade/own-files.sh; own_system "$d" ) || wrong="$wrong $d"; done
for d in /var/amavisd/maia/scripts /home/joe/maia/scripts /etc/maia /var/www/html/maia /opt/maia/scripts /usr/local/share/maia; do ( tmp=$work; . ./upgrade/own-files.sh; own_system "$d" ) && wrong="$wrong $d"; done
is "$wrong" "" "which folders are the system's"
# a job that runs the site's own script does not make this the host with the
# maintenance jobs (upgrade/roles.sh)
old; sed -n '/^real_dir() {/,/^}/p;/^cron_runs() {/,/^}/p' upgrade/roles.sh >"$work/roles.sh"
echo "5 * * * * $work/old/maia/scripts/my-report.sh" >"$work/crontab"; echo "a crontab|$work/crontab" >"$work/jobs"
try '. "$W/roles.sh"; cron_runs "$lg_scripts" || echo "runs none"'
is "$(cat "$work/out")" "runs none" "a job that runs the site's own script is none of Maia's"
echo "5 * * * * cd /; $work/old/maia/scripts/process-quarantine.pl >/dev/null" >>"$work/crontab"
try '. "$W/roles.sh"; cron_runs "$lg_scripts" || echo "runs none"'
is "$(cat "$work/out")" "a crontab" "and one that runs one of Maia's is"
# a link to one: the link goes, and what it leads to stays
old; mv "$work/old/maia/scripts" "$work/old/real"; for i in 1 2 3 4 5 6 7 8 9; do echo x >"$work/old/real/other-$i"; done; ln -s "$work/old/real" "$work/old/maia/scripts"
try 'legacy_confirm >/dev/null; legacy_move; own_says' '\n'
is "$st" 0 "a link to a shared folder can be moved"
[ -f "$work/old/real/process-quarantine.pl" ] && [ -f "$work/old/real/other-3" ] && t_ok "what it leads to stays" || t_fail "what it leads to is gone"
[ -f "$work/new/scripts/my-report.sh" ] && t_ok "and the site's own files in it are carried over" || t_fail "the site's own files in it are not carried over"

# ----------------------------- the FreeBSD package's folders (pkg_gone: what
# pkg left there)
rm -rf "${work:?}/pkg" "${work:?}/tmp" "${work:?}/backup"
mkdir -p "$work/pkg/etc/maia/templates" "$work/pkg/share/maia/scripts" "$work/tmp"
for f in maia.conf maiad.conf maia.conf.dist templates/digest.tpl; do echo "$f" >"$work/pkg/etc/maia/$f"; done
echo 'read_hash("'"$work"'/pkg/etc/maia/whitelist_sender");' >>"$work/pkg/etc/maia/maiad.conf"
echo "friend@example.com" >"$work/pkg/etc/maia/whitelist_sender"
printf '#!/bin/sh\n' >"$work/pkg/share/maia/scripts/nightly.sh"; chmod 755 "$work/pkg/share/maia/scripts/nightly.sh"
sed "s#/usr/local/share/maia-mailguard#$work/pkg/share/maia-mailguard#g; s#^pkg_old_conf=.*#pkg_old_conf=$work/pkg/etc/maia#; s#^pkg_old_share=.*#pkg_old_share=$work/pkg/share/maia#; s#^pkg_old_web=.*#pkg_old_web=$work/pkg/www/maia#" upgrade/freebsd-package.sh >"$work/package.sh"
try 'OS=freebsd; . "$W/package.sh"; pkg_gone=1; conf_dir=$W/pkg/etc/maia-mailguard; templates_dir=$conf_dir/templates; daemon_user=vscan; role_scan=1; role_web=0; package_find; package_announce; package_save; package_remove; own_says'
is "$st" 0 "the package's folders move"
is "$(cat "$work/pkg/etc/maia-mailguard/whitelist_sender" 2>&1)" "friend@example.com" "a list of the site's own is beside maiad.conf at its new place"
is "$(cat "$work/pkg/etc/maia/whitelist_sender" 2>&1)" "friend@example.com" "and where maiad.conf names it"
[ -x "$work/pkg/share/maia-mailguard/scripts/nightly.sh" ] && t_ok "a script of its own, too" || t_fail "a script of its own is gone"
[ ! -e "$work/pkg/etc/maia-mailguard/maia.conf.dist" ] && t_ok "the package's .dist files stay in the backup folder" || t_fail "a .dist file was carried over"
says "files of your own in $work/pkg/etc/maia, carried over" "they are named before anything changes"
says "named in $work/pkg/etc/maia-mailguard/maiad.conf" "the last words say that maiad.conf names the list"
says "try it: su -m vscan -c '$work/pkg/share/maia-mailguard/scripts/nightly.sh'" "and how to try the script"
awkward=$(awk 'length($0) > 200' "$work/out"); is "$awkward" "" "no line runs away"

[ "$failures" = 0 ] && echo "all checks passed" || echo "$failures check(s) failed"
[ "$failures" = 0 ]
