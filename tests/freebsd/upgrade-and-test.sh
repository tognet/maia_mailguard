#!/bin/sh
# Installs an earlier Maia with its own installer, changes a few of its files
# as a site would, and upgrades it with this tree's installer, unattended (see
# docs/upgrade.txt). Then it checks what the upgrade did, tests the upgraded
# install as install-and-test.sh tests a new one, and upgrades once more to
# see that nothing more changes, and lastly puts the earlier version back
# with the rollback.sh the upgrade wrote. It checks the roles the upgrade
# finds (scan, web, cron, mx), and a ROLES line in installer.tmpl that
# corrects them.
#
# For a fresh system that is thrown away afterwards, such as the virtual
# machine of the "freebsd" workflow. Run as root, from the top of the source
# tree, naming the earlier version's source tree:
#
#   sh tests/freebsd/upgrade-and-test.sh OLD-TREE
#
# The workflow unpacks OLD-TREE from git, at the commit it names.
set -u

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
# role_shown LOG ROLE STATE TEXT: the upgrade showed ROLE as STATE, saying TEXT
role_shown() {
    if grep -q -E "^  $2 +$3 +.*$4" "$1"; then
        ok "$(grep -E "^  $2 +$3 +.*$4" "$1" | head -n 1 | sed 's/^ *//')"
    else
        fail "$2 is not shown as $3 ($4): $(grep -E "^  $2 " "$1" | head -n 1)"
    fi
}

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f upgrade/maia-upgrade.sh ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The PEAR modules must come from Composer, not files/pear: a system where
# Composer does not work shows here (composer_fallback, in installer-lib.sh).
export MAIA_COMPOSER_REQUIRED=1
old=${1:?"name the earlier version's source tree"}
major=$(freebsd-version -u | cut -d . -f 1)
installer=installers/freebsd-$major.sh
[ -f "$old/$installer" ] || { echo "$old has no $installer" >&2; exit 2; }
new=$(pwd)

conf=/usr/local/etc/maia-mailguard
templates=$conf/templates
scripts=/usr/local/share/maia-mailguard/scripts
web=/usr/local/www/maia-mailguard
host=mx
domain=maia.test
fqdn=$host.$domain
password=test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
backups() { ls -d /var/backups/maia-upgrade-* 2>/dev/null | wc -l | tr -d ' '; }

note "the earlier version: $installer from $old"
cd "$old" || exit 2
cat >installer.tmpl <<TMPL
HOST=$host
FQDN=$fqdn
DOMAIN=$domain
DBSERVER=localhost
DBUSER=maia
DBNAME=maia
MAIAPASS=$password
WEBSRV=$fqdn
DB_INSTALL
TMPL
MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/old-install.log 2>&1
status=$?
cd "$new" || exit 2
tail -n 30 /tmp/old-install.log | cut -c1-200
if [ "$status" = 0 ] && [ -f "$conf/maiad.conf" ] && [ -f "$web/config.php" ]; then
    ok "the earlier version is installed"
else
    fail "the earlier version's installer stopped with status $status"
    exit 1
fi
service maiad onestatus >/dev/null 2>&1 && ok "its maiad runs" || fail "its maiad does not run"

note "changes a site would make"
echo "<!-- this site's own change -->" >>"$templates/digest.tpl"
# (one of the few files of the theme that the redesign still has)
theme_file=themes/ocean_surf/name
echo "<!-- this site's own change -->" >>"$web/$theme_file"
echo "# this site's own setting" >>"$conf/maia.conf"
echo "changed digest.tpl, $theme_file and maia.conf"
# a theme of the site's own, which this version does not have either
mkdir -p "$web/themes/site_theme/templates"
cp "$web/themes/ocean_surf/templates/login.tpl" "$web/themes/site_theme/templates/login.tpl"
echo "Site theme" >"$web/themes/site_theme/name"
echo "added a theme of its own, site_theme"
echo '<?php // a page of the site' >"$web/site-page.php"
echo "added a page of its own, site-page.php"
# files an earlier version had and this one has not (upgrade/old-files.sh): an
# old page; and the old domain settings page, with its template in each theme
echo '<?php // an old page' >"$web/admin/dblib.php"
old_tpl=templates/domainsettings.tpl
echo "<!-- this site's own change -->" >>"$web/themes/ocean_surf/$old_tpl"
echo "added admin/dblib.php, and changed ocean_surf's $old_tpl, which this version does not have"
# a template that this version has in the theme with the old pages only
# (upgrade/legacy-themes.sh)
login_tpl=templates/login.tpl
echo "<!-- this site's own change -->" >>"$web/themes/ocean_surf/$login_tpl"
echo "changed ocean_surf's $login_tpl"
# the dgm theme, which the earlier version has and this one does not: the
# upgrade moves it to the backup folder, as no one has changed or used it
had_dgm=0
[ -d "$web/themes/dgm" ] && [ ! -d php/themes/dgm ] && had_dgm=1
# the configuration files' owner and mode as the earlier version left them,
# for rollback.sh to put back
modes() { stat -f '%Su:%Sg %Lp %N' "$conf/maiad.conf" "$conf/maia.conf" "$web/config.php" /var/maiad/tmp; }
modes >/tmp/modes.before
sed 's/^/  /' /tmp/modes.before

note "without UPGRADE in installer.tmpl, the upgrade stops and changes nothing"
cp /usr/local/sbin/maiad /tmp/maiad.before
: >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/no-upgrade.log 2>&1; then
    fail "the installer ran to its end"
else
    ok "the installer stopped (status $?)"
fi
grep -e 'error:' /tmp/no-upgrade.log
if [ "$(backups)" = 0 ] && cmp -s /usr/local/sbin/maiad /tmp/maiad.before; then
    ok "nothing was changed"
else
    fail "something was changed"
fi

note "the installer at a terminal: it shows what is here, and leaving changes nothing"
sh tests/found-screen.sh "$installer" && ok "what is here is shown, and can be left" \
    || fail "the installer's first screen on a host with Maia is not right, above"

note "the upgrade"
# (what the upgrade is to bring: tests/dmarc.sh)
had_dmarc=0
perl -MMail::DMARC::PurePerl -e 1 2>/dev/null && grep -q '^loadplugin Mail::SpamAssassin::Plugin::DMARC' /usr/local/etc/mail/spamassassin/v400.pre && had_dmarc=1
sa_v310=/usr/local/etc/mail/spamassassin/v310.pre
had_razor=0
grep -q '^loadplugin Mail::SpamAssassin::Plugin::Razor2$' "$sa_v310" && had_razor=1
# the link the earlier installers made in Apache's document root, and the
# address with it, http://HOST/maia-mailguard/; and their Includes/php.conf
data=/usr/local/www/apache24/data
inc=/usr/local/etc/apache24/Includes
had_link=0
[ -L "$data/maia-mailguard" ] && had_link=1
cp "$inc/php.conf" /tmp/php.conf.before
inc_names_link=0
grep -q 'apache24/data/maia-mailguard"' "$inc/php.conf" && inc_names_link=1
# (SpamAssassin's package is locked, as a host's can be that keeps a version
# of it: pkg would not remove it, and UPGRADE_UNLOCK lets the upgrade)
SA_LOCKED=spamassassin
export SA_LOCKED
pkg lock -y spamassassin
# (freshclam's service, which is set to start at boot, does not run)
fresh=clamav_freshclam
[ -f /usr/local/etc/rc.d/clamav_freshclam ] || fresh=clamav-freshclam
service "$fresh" stop >/dev/null 2>&1
sleep 2; service "$fresh" onestatus >/dev/null 2>&1 && fail "$fresh could not be stopped"
# (nor does clamd)
clamd=clamav_clamd
[ -f /usr/local/etc/rc.d/clamav_clamd ] || clamd=clamav-clamd
service "$clamd" stop >/dev/null 2>&1
sleep 2; service "$clamd" onestatus >/dev/null 2>&1 && fail "$clamd could not be stopped"
printf 'UPGRADE\nUPGRADE_DB\nUPGRADE_UNLOCK\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
cat /tmp/upgrade.log
if [ "$had_dmarc" = 1 ]; then
    echo "Mail::DMARC was here before the upgrade"
elif grep -q '^SpamAssassin then checks mail against the DMARC policy' /tmp/upgrade.log && perl -MMail::DMARC::PurePerl -e 1 2>/dev/null; then
    ok "it said that mail that fails DMARC scores higher from now on, and installed Mail::DMARC"
    grep -q '^loadplugin Mail::SpamAssassin::Plugin::DMARC' /usr/local/etc/mail/spamassassin/v400.pre \
        && ok "and put SpamAssassin's DMARC plugin on, which FreeBSD's package has off" || fail "SpamAssassin's DMARC plugin is off in v400.pre"
else
    fail "it did not say so, or Mail::DMARC is not here after it"
fi
if [ "$had_razor" = 1 ]; then
    echo "SpamAssassin's Razor plugin was on before the upgrade"
elif grep -q "^SpamAssassin's Razor plugin is off here" /tmp/upgrade.log && grep -q '^loadplugin Mail::SpamAssassin::Plugin::Razor2$' "$sa_v310"; then
    ok "it said that Razor is asked about mail from now on, and put SpamAssassin's Razor plugin on"
else
    fail "it did not say so, or SpamAssassin's Razor plugin is off in $sa_v310"
fi
# what it warned about, checked against tests/expected-warnings.txt
if sh tests/warnings.sh "freebsd-$(freebsd-version -u | sed 's/-.*//')" upgrade:/tmp/upgrade.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi
backup=$(ls -d /var/backups/maia-upgrade-* 2>/dev/null | head -n 1)

note "the roles it found"
role_shown /tmp/upgrade.log scan 'in use' "maiad, $conf/maiad.conf: set to start at boot"
role_shown /tmp/upgrade.log web 'in use' "$web: apache24 serves it, through the link /usr/local/www/apache24/data/maia-mailguard"
role_shown /tmp/upgrade.log cron dormant "$scripts: cron does not run them"
role_shown /tmp/upgrade.log mx yes 'Postfix hands mail to maiad at 127.0.0.1:10024'
grep -q "^The database is MySQL or MariaDB on localhost, as $conf/maia.conf says" /tmp/upgrade.log \
    && ok "the database is named" || fail "the database is not named"

note "what the upgrade did"
cmp -s freebsd/etc/maia.conf "$inc/maia.conf" && [ ! -e "$data/maia-mailguard" ] && [ ! -L "$data/maia-mailguard" ] \
    && grep -q 'the web interface is at http://HOST/maia/ now' /tmp/upgrade.log \
    && ok "the web interface is at /maia/ now: Includes/maia.conf has the Alias, and the link maia-mailguard is gone (it was there: $had_link)" \
    || fail "Includes/maia.conf is not there, or the link maia-mailguard still is: $(ls -l "$data" "$inc" | tr '\n' ' ')"
if [ "$inc_names_link" = 1 ]; then
    cmp -s freebsd/etc/php.conf "$inc/php.conf" && ok "Includes/php.conf, which named the link, is this version's" \
        || fail "Includes/php.conf, which named the link, is not this version's"
else
    cmp -s /tmp/php.conf.before "$inc/php.conf" && ok "Includes/php.conf, which does not name the link, is as it was" \
        || fail "Includes/php.conf, which does not name the link, was changed"
fi
grep -q "^  - $fresh, which fetches ClamAV's new signatures, is started" /tmp/upgrade.log && service "$fresh" onestatus >/dev/null 2>&1 \
    && ok "$fresh runs, which the upgrade said that it would start" || fail "$fresh does not run, or the upgrade did not say that it starts it"
grep -q "^  - $clamd, the virus scanner's daemon, is started" /tmp/upgrade.log && service "$clamd" onestatus >/dev/null 2>&1 \
    && ok "$clamd runs, which the upgrade said that it would start" || fail "$clamd does not run, or the upgrade did not say that it starts it"
cmp -s freebsd/sbin/maiad /usr/local/sbin/maiad && ok "/usr/local/sbin/maiad is this version's" \
    || fail "/usr/local/sbin/maiad is not this version's"
cmp -s freebsd/etc/maiad.rc /usr/local/etc/rc.d/maiad && ok "the rc script is this version's" \
    || fail "the rc script is not this version's"
differ=0
for f in freebsd/maia_scripts/*; do cmp -s "$f" "$scripts/$(basename "$f")" || differ=$((differ + 1)); done
[ "$differ" = 0 ] && ok "every script is this version's" || fail "$differ scripts are not this version's"
for f in maia_templates/*.tpl; do
    t=$templates/$(basename "$f")
    [ "$t" = "$templates/digest.tpl" ] && continue
    cmp -s "$f" "$t" && ok "$t is this version's" || fail "$t is not this version's"
done
grep -q "this site's own change" "$templates/digest.tpl" \
    && cmp -s maia_templates/digest.tpl "$templates/digest.tpl.pkgnew" \
    && ok "the changed digest.tpl is kept, with this version beside it as .pkgnew" \
    || fail "the changed digest.tpl is not kept with a .pkgnew"
grep -q "this site's own change" "$web/$theme_file" \
    && cmp -s "php/$theme_file" "$web/$theme_file.pkgnew" \
    && ok "the changed $theme_file is kept, with a .pkgnew" || fail "the changed $theme_file is not kept with a .pkgnew"
[ -s "$backup/diffs$templates/digest.tpl.diff" ] && ok "the difference for digest.tpl is saved" \
    || fail "no difference saved for digest.tpl"
cmp -s php/login.php "$web/login.php" && ok "the web interface's code is this version's" \
    || fail "login.php is not this version's"
grep -q "this site's own setting" "$conf/maia.conf" && ok "maia.conf is unchanged" || fail "maia.conf was changed"
# every account could read them; now only the group that needs them can
for spec in "$conf/maiad.conf vscan" "$conf/maia.conf vscan" "$web/config.php www"; do
    f=${spec% *}; g=${spec#* }
    got=$(stat -f '%Su:%Sg %Lp' "$f")
    [ "$got" = "root:$g 640" ] && ok "$f is root:$g, mode 640 now" || fail "$f is '$got', not 'root:$g 640'"
done
# maiad's work folder, in vscan's group before 1.0.6: clamd could not read
# what maiad unpacked there
[ "$(stat -f '%Sg' /var/maiad/tmp)" = clamav ] && ok "/var/maiad/tmp is in the clamav group now" \
    || fail "/var/maiad/tmp is not in the clamav group: $(stat -f '%Su:%Sg %Lp' /var/maiad/tmp)"
if [ "$had_dgm" = 1 ]; then
    [ ! -e "$web/themes/dgm" ] && [ -f "$backup/moved$web/themes/dgm/name" ] \
        && grep -q -x "$web/themes/dgm" "$backup/moved.txt" \
        && ok "themes/dgm, which this version no longer has, is in the backup folder now, for rollback.sh" \
        || fail "themes/dgm is not moved to the backup folder"
else
    echo "skip - the earlier version has no dgm theme"
fi
[ -f "$web/themes/site_theme/templates/login.tpl" ] && [ ! -e "$backup/moved$web/themes/site_theme" ] \
    && ok "the site's own theme, site_theme, stays where it is" || fail "the site's own theme, site_theme, was moved"
[ ! -e "$web/admin/dblib.php" ] && [ -f "$backup/moved$web/admin/dblib.php" ] \
    && grep -q -x "$web/admin/dblib.php" "$backup/moved.txt" \
    && ok "admin/dblib.php, a page this version no longer has, is in the backup folder now, for rollback.sh" \
    || fail "admin/dblib.php is not moved to the backup folder"
[ ! -e "$web/domainsettings.php" ] && [ ! -e "$web/xdomainsettings.php" ] && [ -f "$backup/moved$web/xdomainsettings.php" ] \
    && ok "so is the old domain settings page, which took any domain administrator's changes for any address" \
    || fail "domainsettings.php or xdomainsettings.php is not moved to the backup folder"
[ ! -e "$web/admin/phpinfo.php" ] && [ -f "$backup/moved$web/admin/phpinfo.php" ] \
    && ok "and admin/phpinfo.php, which showed the server's PHP to anyone" \
    || fail "admin/phpinfo.php is not moved to the backup folder"
[ ! -e "$web/themes/desert_sand/$old_tpl" ] && [ -f "$backup/moved$web/themes/desert_sand/$old_tpl" ] \
    && ok "so is desert_sand's $old_tpl, which was as Maia shipped it" \
    || fail "desert_sand's $old_tpl is not moved to the backup folder"
# listed_after TEXT: the files the end of the upgrade lists under TEXT
listed_after() { sed -n "/$1/,\$p" /tmp/upgrade.log | sed 1d | sed '/^  /!q' | sed -n 's/^  //p' | tr '\n' ' '; }
grep -q "this site's own change" "$web/themes/ocean_surf/$old_tpl" \
    && [ "$(listed_after 'this version no longer has them:')" = "themes/ocean_surf/$old_tpl " ] \
    && ok "ocean_surf's, which was changed, stays where it is, and is named" \
    || fail "ocean_surf's changed $old_tpl is gone, or not named: $(listed_after 'this version no longer has them:')"
grep -q "this site's own change" "$web/themes/ocean_surf_legacy/$login_tpl" \
    && cmp -s "php/themes/ocean_surf_legacy/$login_tpl" "$web/themes/ocean_surf_legacy/$login_tpl.pkgnew" \
    && [ ! -e "$web/themes/ocean_surf/$login_tpl" ] && [ -f "$backup/moved$web/themes/ocean_surf/$login_tpl" ] \
    && ok "ocean_surf's changed $login_tpl is in ocean_surf_legacy now, with a .pkgnew" \
    || fail "ocean_surf's changed $login_tpl is not in ocean_surf_legacy with a .pkgnew"
[ "$(listed_after 'do not show until the old pages are turned on:')" = "themes/ocean_surf_legacy/$login_tpl " ] \
    && ok "the upgrade says how to turn the old pages on, for that one file" \
    || fail "the upgrade does not name that one file: $(listed_after 'do not show until the old pages are turned on:')"
[ -f "$web/site-page.php" ] && [ "$(listed_after 'are not part of this version')" = "site-page.php " ] \
    && ok "the site's own page stays, and is the one file named as not part of this version" \
    || fail "the site's own page is gone, or is not the one file named as not part of this version: $(listed_after 'are not part of this version')"
[ -x "$backup/rollback.sh" ] && ok "$backup/rollback.sh is there" || fail "no rollback.sh"
service maiad onestatus >/dev/null 2>&1 && ok "maiad runs" || fail "maiad does not run"
# maiad's size limit, 1 MB on an install from before 1.0.6, is below
# Postfix's own, 10 MB: said at the end of the upgrade, and left as it is,
# as is Postfix's
grep -q 'maiad up to 1000000: those in between are bounced' /tmp/upgrade.log \
    && ok "the upgrade says maiad's size limit, 1 MB, is below Postfix's" \
    || fail "the upgrade does not say maiad's size limit, 1 MB, is below Postfix's"
size=$(echo "SELECT size_limit FROM maia_config WHERE id = 0;" | mysql --batch --skip-column-names maia | tr -d '[:space:]')
[ "$size" = 1000000 ] && ok "maia_config.size_limit is left at 1000000" \
    || fail "maia_config.size_limit is $size, not 1000000 as before"
[ -z "$(postconf -n message_size_limit)" ] && ok "Postfix's message_size_limit is left as it was, unset" \
    || fail "the upgrade set Postfix's message_size_limit: $(postconf -n message_size_limit)"

grep -q "SpamAssassin [0-9.]*-maia[0-9]*, patched ([0-9]* fix.*), replaces the system's" /tmp/upgrade.log \
    && ok "it said it would put Maia's patched SpamAssassin in the package's place" \
    || fail "it did not say what it would do with SpamAssassin"
grep -q 'The package is locked (pkg lock): it is unlocked for that' /tmp/upgrade.log \
    && grep -q "^LOCKED=spamassassin\$" "$conf/spamassassin-source" \
    && ok "and that the package is locked; the record has that, for the way back" \
    || fail "it did not say that SpamAssassin's package is locked, or the record does not"

note "the upgraded install, tested as a new one is"
MAIA_TEST_INSTALLED=1 sh tests/freebsd/install-and-test.sh || fail "install-and-test.sh found problems, above"

note "upgrading again changes nothing, with the roles corrected by ROLES=scan cron"
printf 'UPGRADE\nUPGRADE_DB\nROLES=scan cron\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade-again.log 2>&1; then
    ok "the second upgrade ran to its end"
else
    fail "the second upgrade stopped with status $?"
fi
sed -n '/What this host does/,/A dormant part/p' /tmp/upgrade-again.log
role_shown /tmp/upgrade-again.log scan 'in use' 'maiad'
role_shown /tmp/upgrade-again.log web 'dormant[*]' 'apache24 serves it'
role_shown /tmp/upgrade-again.log cron 'in use[*]' 'cron does not run them'
sed -n '/The upgrade is done/,$p' /tmp/upgrade-again.log
grep -q 'nothing needed changing' /tmp/upgrade-again.log && [ "$(backups)" = 1 ] \
    && ok "nothing was changed" || fail "the second upgrade changed something"

note "rollback.sh puts the earlier version back"
sh "$backup/rollback.sh" >/tmp/rollback.log 2>&1 && ok "rollback.sh ran to its end" || fail "rollback.sh stopped with status $?"
sed 's/^/  /' /tmp/rollback.log
modes | cmp -s - /tmp/modes.before && ok "the configuration files and /var/maiad/tmp have their owner and mode from before again" \
    || { fail "the configuration files' or /var/maiad/tmp's owner and mode are not as before:"; modes | sed 's/^/  /'; }
cmp -s /usr/local/sbin/maiad /tmp/maiad.before && ok "/usr/local/sbin/maiad is the earlier version's again" \
    || fail "/usr/local/sbin/maiad is not the earlier version's"
[ ! -e "$templates/digest.tpl.pkgnew" ] && grep -q "this site's own change" "$templates/digest.tpl" \
    && ok "digest.tpl is as the site left it, without the .pkgnew" || fail "digest.tpl is not as the site left it"
[ ! -e "$inc/maia.conf" ] && cmp -s /tmp/php.conf.before "$inc/php.conf" \
    && { [ "$had_link" = 0 ] || [ -L "$data/maia-mailguard" ]; } \
    && ok "Apache's Includes and the link in its document root are as before: no maia.conf, the earlier php.conf" \
    || fail "Apache's Includes, or the link in its document root, is not as before: $(ls -l "$data" "$inc" | tr '\n' ' ')"
cmp -s "$old/php/stats.php" "$web/stats.php" && ok "stats.php is the earlier version's again" \
    || fail "stats.php is not the earlier version's"
[ "$(cat "$web/admin/dblib.php" 2>/dev/null)" = '<?php // an old page' ] \
    && cmp -s "$old/php/themes/desert_sand/$old_tpl" "$web/themes/desert_sand/$old_tpl" \
    && grep -q "this site's own change" "$web/themes/ocean_surf/$old_tpl" && [ -f "$web/site-page.php" ] \
    && ok "admin/dblib.php and desert_sand's $old_tpl are back, and the files that stayed are still there" \
    || fail "admin/dblib.php or a $old_tpl is not back as it was"
grep -q "this site's own change" "$web/themes/ocean_surf/$login_tpl" && [ ! -e "$web/themes/ocean_surf_legacy" ] \
    && ok "ocean_surf's changed $login_tpl is back, and ocean_surf_legacy is gone" \
    || fail "ocean_surf's $login_tpl is not back, or ocean_surf_legacy is still there: $(find "$web/themes/ocean_surf_legacy" 2>/dev/null | head -n 5 | tr '\n' ' ')"
if [ "$had_dgm" = 1 ]; then
    cmp -s "$old/php/themes/dgm/code/smarty.php" "$web/themes/dgm/code/smarty.php" \
        && [ -d "$web/themes/dgm/compiled" ] \
        && ok "themes/dgm is back, with its compiled folder" || fail "themes/dgm is not back as it was"
fi
for _ in $(seq 1 90); do service maiad onestatus >/dev/null 2>&1 && break; sleep 1; done
service maiad onestatus >/dev/null 2>&1 && ok "maiad runs" || fail "maiad does not run"

note "and SpamAssassin's package, in place of the release the upgrade put there"
sh tests/sa-release-test.sh is-back /tmp/rollback.log
failures=$((failures + $?))

sa_has() { perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version()' 2>/dev/null; }
sa_was=$(sa_has)
note "the package is locked: an unattended upgrade without UPGRADE_UNLOCK leaves SpamAssassin, and upgrades the rest"
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade-locked.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -A2 -e 'spamassassin' /tmp/upgrade-locked.log | cut -c1-200 | head -n 40
[ "$(pkg query '%k' spamassassin)" = 1 ] && [ "$(sa_has)" = "$sa_was" ] && [ ! -e "$conf/spamassassin-source" ] \
    && ok "SpamAssassin is the system's package still, $sa_was, and locked" || fail "the locked package was changed"
grep -q "^warning: Nothing on this host updates SpamAssassin's rules" /tmp/upgrade-locked.log && ! crontab -u root -l 2>/dev/null | grep -q sa-update \
    && ok "it warned that nothing updates the rules, and added nothing unasked" || fail "it did not warn that nothing updates the rules"
grep -q "warning: SpamAssassin is still the system's unpatched .*: its package is locked (pkg lock)" /tmp/upgrade-locked.log \
    && ! grep -q -e 'Installing SpamAssassin' -e 'may not be removed' /tmp/upgrade-locked.log \
    && ok "it warned of it, and built nothing" || fail "it did not warn of it, or built SpamAssassin all the same"
cmp -s freebsd/sbin/maiad /usr/local/sbin/maiad && ok "maiad is this version's" || fail "maiad was not upgraded"

note "with questions: it says that the package is locked, and yes puts Maia's patched SpamAssassin in its place"
rm -f installer.tmpl
# (the roles, Enter; SpamAssassin, Enter, which is yes; the nightly job for
# its rules, which this install from before 1.0.6 has not, Enter; and go
# ahead, y)
printf '\n\n\ny\n' | MAIA_INSTALLER=$(basename "$installer" .sh) sh upgrade/maia-upgrade.sh >/tmp/upgrade-ask.log 2>&1 \
    && ok "the upgrade ran to its end" || { fail "the upgrade stopped with status $?:"; tail -n 20 /tmp/upgrade-ask.log; }
sed -n '/^==> SpamAssassin/,$p' /tmp/upgrade-ask.log
grep -q "This host has the system's" /tmp/upgrade-ask.log && grep -q 'Install the patched SpamAssassin [0-9.]*-maia[0-9]*? (Y/n)' /tmp/upgrade-ask.log \
    && grep -q 'that package is locked (pkg lock): with yes, the upgrade unlocks' /tmp/upgrade-ask.log \
    && ok "the question says what is offered, and that the package is locked" || fail "the question is not as expected"
grep -q "nothing on this host fetches them" /tmp/upgrade-ask.log && grep -q "Update SpamAssassin's rules each night" /tmp/upgrade-ask.log \
    && crontab -u root -l 2>/dev/null | grep -q '^3 3 \* \* \*[[:space:]]/usr/local/bin/sa-update > /dev/null && .*maiad restart' \
    && ok "it asked about the nightly job for the rules, and root's crontab has it" || { fail "it did not ask about the nightly job, or root's crontab has none:"; crontab -u root -l; }
pkg info -e spamassassin && fail "the system's package of SpamAssassin is still here" || ok "the system's package of SpamAssassin is removed"
sh tests/sa-release-test.sh release /tmp/upgrade-ask.log
failures=$((failures + $?))

# a host without any SpamAssassin: removed with the system's packages, or
# lost with them in an upgrade of FreeBSD
sa_none() {
    [ ! -f "$conf/spamassassin-files" ] || sed 's/^/"/; s/$/"/' "$conf/spamassassin-files" | xargs rm -f
    rm -f "$conf/spamassassin-files" "$conf/spamassassin-source"
    pkg info -e spamassassin && pkg delete -y spamassassin >/dev/null 2>&1
    [ -z "$(sa_has)" ] && ! pkg info -e spamassassin && ok "there is no SpamAssassin here now" || fail "there is still one: $(sa_has)"
}
note "no SpamAssassin at all: the upgrade asks, and with no it installs the system's package"
sa_none
# (the roles, Enter; SpamAssassin, n; and go ahead, y)
printf '\nn\ny\n' | MAIA_INSTALLER=$(basename "$installer" .sh) sh upgrade/maia-upgrade.sh >/tmp/upgrade-none-no.log 2>&1 \
    && ok "the upgrade ran to its end" || { fail "the upgrade stopped with status $?:"; tail -n 20 /tmp/upgrade-none-no.log; }
sed -n '/^==> SpamAssassin/,/(Y\/n)/p' /tmp/upgrade-none-no.log
grep -q "SpamAssassin is not on this host, and maiad does not start without it" /tmp/upgrade-none-no.log \
    && ok "it said that there is none" || fail "it did not say that there is none"
sh tests/sa-release-test.sh package
failures=$((failures + $?))
note "sa-utils needs the system's package: that stays, and the upgrade and --check say what to do"
pkg install -y sa-utils >/dev/null 2>&1
pkg query '%rn' spamassassin | grep -q -x sa-utils && ok "sa-utils is installed, and needs SpamAssassin's package" || fail "sa-utils was not installed"
sa_was=$(sa_has)
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade-needed.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
rm -f installer.tmpl
grep -n -A7 -e "SpamAssassin stays the system's" -e "SpamAssassin is still the system's" /tmp/upgrade-needed.log
[ "$(sa_has)" = "$sa_was" ] && pkg info -e spamassassin sa-utils && ok "both packages are as they were" || fail "the packages were changed"
[ "$(grep -c "Don't worry about removing sa-utils" /tmp/upgrade-needed.log)" = 2 ] \
    && grep -q "^warning: SpamAssassin is still the system's unpatched .*: other packages need it (sa-utils)" /tmp/upgrade-needed.log \
    && ok "its plan and its last words name sa-utils, and say that it can go" || fail "it does not say what to do about sa-utils, or not twice"
sh ./install --check </dev/null >/tmp/check-needed.log 2>&1
sed -n '/^==> SpamAssassin/,/^$/p' /tmp/check-needed.log
grep -q "other packages need it (sa-utils)" /tmp/check-needed.log && grep -q ' pkg delete sa-utils$' /tmp/check-needed.log \
    && ok "and so does --check" || fail "--check does not say what to do about sa-utils"
pkg delete -y sa-utils >/dev/null 2>&1

note "and unattended, it installs Maia's patched SpamAssassin"
sa_none
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade-none.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
rm -f installer.tmpl
grep -n -i -A1 'spamassassin' /tmp/upgrade-none.log | cut -c1-200 | head -n 40
grep -q "SpamAssassin [0-9.]*-maia[0-9]*, patched (.*), is installed: this host had none" /tmp/upgrade-none.log \
    && ok "it said so" || fail "it did not say that it installed SpamAssassin where there was none"
sh tests/sa-release-test.sh release /tmp/upgrade-none.log
failures=$((failures + $?))
service maiad onestatus >/dev/null 2>&1 && ok "maiad runs" || fail "maiad does not run"

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed upgrading with $installer"
    exit 1
fi
echo "all checks passed upgrading with $installer"
