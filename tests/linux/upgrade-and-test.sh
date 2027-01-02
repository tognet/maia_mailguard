#!/bin/bash
# Installs an earlier Maia with its own installer, changes a few of its files
# as a site would, and upgrades it with this tree's installer, unattended (see
# docs/upgrade.txt). Then it checks what the upgrade did, tests the upgraded
# install as install-and-test.sh tests a new one, and upgrades once more to
# see that nothing more changes, and lastly puts the earlier version back
# with the rollback.sh the upgrade wrote. It checks the roles the upgrade
# finds (scan, web, cron, mx), and a ROLES line in installer.tmpl that
# corrects them, or that names a role the host can not have.
#
# The first half keeps the system's package of SpamAssassin
# (SPAMASSASSIN=package); then, on the host as rollback.sh left it, the
# upgrade puts Maia's patched SpamAssassin in its place, as it does without
# that line (docs/spamassassin-source.txt), moves an earlier one on, and has
# rollback.sh put the package back.
#
# For a fresh system that is thrown away afterwards, such as the container of
# the "linux-installers" workflow. Run as root, from the top of the source
# tree, naming the earlier version's source tree and the installer:
#
#   bash tests/linux/upgrade-and-test.sh OLD-TREE [debian-12]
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
installer=${2:-debian-12}
case "$installer" in
    rocky-*|almalinux-*|centos-*|rhel-*|fedora*) web_group=apache ;;
    arch) web_group=http ;;
    *)    web_group=www-data ;;
esac
[ -f "$old/installers/$installer.sh" ] || { echo "$old has no installers/$installer.sh" >&2; exit 2; }
new=$(pwd)

host=mx
domain=maia.test
fqdn=$host.$domain
password=test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
backups() { ls -d /var/backups/maia-upgrade-* 2>/dev/null | wc -l; }

note "the earlier version: installers/$installer.sh from $old"
cd "$old" || exit 2
if grep -q MAIA_INSTALL_UNATTENDED linux/scripts/get-info.sh; then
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
    MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/old-install.log 2>&1
else
    # Its answers, in the order it asks: Enter to start; a local database
    # server, its name, account and password; no relay host; Continue;
    # Enter to proceed; and Enter for anything else.
    printf '\ny\n\n\n%s\n\n\n\n\n\n\n\n' "$password" \
        | bash "installers/$installer.sh" >/tmp/old-install.log 2>&1
fi
status=$?
cd "$new" || exit 2
tail -n 30 /tmp/old-install.log | cut -c1-200
if [ "$status" = 0 ] && [ -f /etc/maia/maiad.conf ] && [ -f /var/www/html/maia/config.php ]; then
    ok "the earlier version is installed"
else
    fail "the earlier version's installer stopped with status $status"
    exit 1
fi
systemctl is-active -q maiad && ok "its maiad runs" || fail "its maiad does not run"

note "changes a site would make"
echo "<!-- this site's own change -->" >>/var/lib/maia/templates/digest.tpl
# (one of the few files of the theme that the redesign still has)
theme_file=themes/ocean_surf/name
echo "<!-- this site's own change -->" >>"/var/www/html/maia/$theme_file"
echo "# this site's own setting" >>/etc/maia/maia.conf
echo "changed digest.tpl, $theme_file and maia.conf"
# a theme of the site's own, which this version does not have either
mkdir -p /var/www/html/maia/themes/site_theme/templates
cp "/var/www/html/maia/themes/ocean_surf/templates/login.tpl" /var/www/html/maia/themes/site_theme/templates/login.tpl
echo "Site theme" >/var/www/html/maia/themes/site_theme/name
echo "added a theme of its own, site_theme"
echo '<?php // a page of the site' >"/var/www/html/maia/site-page.php"
echo "added a page of its own, site-page.php"
# files an earlier version had and this one has not (upgrade/old-files.sh): an
# old page; and the old domain settings page, with its template in each theme
echo '<?php // an old page' >"/var/www/html/maia/admin/dblib.php"
old_tpl=templates/domainsettings.tpl
echo "<!-- this site's own change -->" >>"/var/www/html/maia/themes/ocean_surf/$old_tpl"
echo "added admin/dblib.php, and changed ocean_surf's $old_tpl, which this version does not have"
# a template that this version has in the theme with the old pages only
# (upgrade/legacy-themes.sh)
login_tpl=templates/login.tpl
echo "<!-- this site's own change -->" >>"/var/www/html/maia/themes/ocean_surf/$login_tpl"
echo "changed ocean_surf's $login_tpl"
# the dgm theme, which the earlier version has and this one does not: the
# upgrade moves it to the backup folder, as no one has changed or used it
had_dgm=0
[ -d /var/www/html/maia/themes/dgm ] && [ ! -d php/themes/dgm ] && had_dgm=1
# the configuration files' owner and mode as the earlier version left them,
# for rollback.sh to put back
modes() { stat -c '%U:%G %a %n' /etc/maia/maiad.conf /etc/maia/maia.conf /var/www/html/maia/config.php; }
modes >/tmp/modes.before
mkdir -p /tmp/conf.before && cp /etc/maia/maiad.conf /etc/maia/maia.conf /var/www/html/maia/config.php /tmp/conf.before/
sed 's/^/  /' /tmp/modes.before

note "without UPGRADE in installer.tmpl, the upgrade stops and changes nothing"
cp /usr/local/sbin/maiad /tmp/maiad.before 2>/dev/null || cp /var/lib/maia/maiad /tmp/maiad.before
: >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/no-upgrade.log 2>&1; then
    fail "the installer ran to its end"
else
    ok "the installer stopped (status $?)"
fi
grep -e 'error:' /tmp/no-upgrade.log
if [ "$(backups)" = 0 ] && cmp -s "$(readlink -f /var/lib/maia/maiad)" /tmp/maiad.before; then
    ok "nothing was changed"
else
    fail "something was changed"
fi


note "the installer at a terminal: it shows what is here, and leaving changes nothing"
sh tests/found-screen.sh "installers/$installer.sh" && ok "what is here is shown, and can be left" \
    || fail "the installer's first screen on a host with Maia is not right, above"

note "a ROLES line naming a role this host can not have stops the upgrade"
printf 'UPGRADE\nUPGRADE_DB\nROLES=scan mail\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/bad-roles.log 2>&1; then
    fail "the installer ran to its end"
else
    ok "the installer stopped (status $?)"
fi
grep -e 'error:' /tmp/bad-roles.log
grep -q 'ROLES=scan mail: mail is not a role' /tmp/bad-roles.log && ok "it says why" || fail "it does not say why"
if [ "$(backups)" = 0 ] && cmp -s "$(readlink -f /var/lib/maia/maiad)" /tmp/maiad.before; then
    ok "nothing was changed"
else
    fail "something was changed"
fi

note "the upgrade"
# (freshclam's service as the RHEL family's installers before 1.0.6 left it:
# set to start at boot, and not started)
fresh=clamav-freshclam
systemctl enable "$fresh" >/dev/null 2>&1; systemctl stop "$fresh"
systemctl -q is-enabled "$fresh" && ! systemctl -q is-active "$fresh" && echo "$fresh is set to start at boot, and does not run" || fail "$fresh could not be stopped, or is not set to start at boot"
# (and clamd, as Debian's and Ubuntu's left it, which had started it before its
# signatures were there; a socket of systemd's would start it again)
clamd=clamav-daemon
systemctl stop clamav-daemon.socket >/dev/null 2>&1; systemctl stop "$clamd"
systemctl -q is-enabled "$clamd" && ! systemctl -q is-active "$clamd" && echo "$clamd is set to start at boot, and does not run" || fail "$clamd could not be stopped, or is not set to start at boot"
# (what the upgrade is to bring: tests/dmarc.sh)
had_dmarc=0
perl -MMail::DMARC::PurePerl -e 1 2>/dev/null && had_dmarc=1
printf 'UPGRADE\nUPGRADE_DB\nSPAMASSASSIN=package\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
cat /tmp/upgrade.log
if [ "$had_dmarc" = 1 ]; then
    echo "Mail::DMARC was here before the upgrade"
elif grep -q '^SpamAssassin then checks mail against the DMARC policy' /tmp/upgrade.log && perl -MMail::DMARC::PurePerl -e 1 2>/dev/null; then
    ok "it said that mail that fails DMARC scores higher from now on, and installed Mail::DMARC"
else
    fail "it did not say so, or Mail::DMARC is not here after it"
fi
# what it warned about, checked against tests/expected-warnings.txt
if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi
backup=$(ls -d /var/backups/maia-upgrade-* 2>/dev/null | head -n 1)

note "the roles it found"
role_shown /tmp/upgrade.log scan 'in use' 'maiad, /etc/maia/maiad.conf: set to start at boot'
role_shown /tmp/upgrade.log web 'in use' '/var/www/html/maia: apache2 serves it'
role_shown /tmp/upgrade.log cron dormant '/var/lib/maia/scripts: cron does not run them'
role_shown /tmp/upgrade.log mx yes 'Postfix hands mail to maiad at 127.0.0.1:10024'
grep -q '^The database is MySQL or MariaDB on localhost, as /etc/maia/maia.conf says' /tmp/upgrade.log \
    && ok "the database is named" || fail "the database is not named"

note "what the upgrade did"
cmp -s linux/maiad /usr/local/sbin/maiad && ok "/usr/local/sbin/maiad is this version's" \
    || fail "/usr/local/sbin/maiad is not this version's"
[ "$(readlink /var/lib/maia/maiad)" = /usr/local/sbin/maiad ] && ok "/var/lib/maia/maiad is a link to it" \
    || fail "/var/lib/maia/maiad is not a link to /usr/local/sbin/maiad: $(ls -l /var/lib/maia/maiad)"
cmp -s linux/extras/maiad.service /etc/systemd/system/maiad.service \
    && ok "maiad.service, as shipped before, is this version's now" || fail "maiad.service was not replaced"
differ=0
for f in linux/maia_scripts/*; do cmp -s "$f" "/var/lib/maia/scripts/$(basename "$f")" || differ=$((differ + 1)); done
[ "$differ" = 0 ] && ok "every script is this version's" || fail "$differ scripts are not this version's"
for f in maia_templates/*.tpl; do
    t=/var/lib/maia/templates/$(basename "$f")
    [ "$t" = /var/lib/maia/templates/digest.tpl ] && continue
    cmp -s "$f" "$t" && ok "$t is this version's" || fail "$t is not this version's"
done
grep -q "this site's own change" /var/lib/maia/templates/digest.tpl \
    && cmp -s maia_templates/digest.tpl /var/lib/maia/templates/digest.tpl.pkgnew \
    && ok "the changed digest.tpl is kept, with this version beside it as .pkgnew" \
    || fail "the changed digest.tpl is not kept with a .pkgnew"
grep -q "this site's own change" "/var/www/html/maia/$theme_file" \
    && cmp -s "php/$theme_file" "/var/www/html/maia/$theme_file.pkgnew" \
    && ok "the changed $theme_file is kept, with a .pkgnew" || fail "the changed $theme_file is not kept with a .pkgnew"
[ -s "$backup/diffs/var/lib/maia/templates/digest.tpl.diff" ] && ok "the difference for digest.tpl is saved" \
    || fail "no difference saved for digest.tpl"
cmp -s php/login.php /var/www/html/maia/login.php && ok "the web interface's code is this version's" \
    || fail "login.php is not this version's"
grep -q "this site's own setting" /etc/maia/maia.conf && ok "maia.conf has the site's own setting" || fail "maia.conf has lost the site's own setting"
# the configuration files, brought up to date (upgrade/conf-update.sh)
grep -q '^\$sevenzip' /etc/maia/maiad.conf && ! grep -q '^\$enable_\(db\|global_cache\)' /etc/maia/maiad.conf && grep -q '^#\$enable_db = 1;' /etc/maia/maiad.conf \
    && grep -q '^ *\$enable_public_stats = false' /var/www/html/maia/config.php && grep -q '^ *//\$auth_exchange_params' /var/www/html/maia/config.php \
    && ok "maiad.conf and config.php have what is new, and what does nothing any more is commented out" \
    || { fail "maiad.conf or config.php is not brought up to date:"; grep -n -e sevenzip -e enable_ /etc/maia/maiad.conf; grep -n -e public_stats -e auth_exchange /var/www/html/maia/config.php; }
grep -q "^@report_order = ('spam','virus','attachment','header','ham');" /etc/maia/maia.conf && grep -q '"Held as spam"' /etc/maia/maia.conf && ! grep -q '"Spam Quarantine"' /etc/maia/maia.conf \
    && ok "maia.conf has the digest's new headings and order, which were as Maia shipped them" || { fail "maia.conf's digest:"; grep -n -A 6 -e '^\$titles' -e '^@report_order' /etc/maia/maia.conf; }
[ -z "$(ls /etc/maia/*.pkgnew /var/www/html/maia/config.php.pkgnew 2>/dev/null)" ] && ok "there is no .pkgnew of them to merge" || fail "a .pkgnew is beside a configuration file"
grep -q '^Configuration files brought up to date' /tmp/upgrade.log && ok "the upgrade's last words say so" || fail "the upgrade's last words do not say what became of the configuration files"
# every account could read them; now only the group that needs them can
for spec in "/etc/maia/maiad.conf maia" "/etc/maia/maia.conf maia" "/var/www/html/maia/config.php $web_group"; do
    f=${spec% *}; g=${spec#* }
    got=$(stat -c '%U:%G %a' "$f")
    [ "$got" = "root:$g 640" ] && ok "$f is root:$g, mode 640 now" || fail "$f is '$got', not 'root:$g 640'"
done
if [ "$had_dgm" = 1 ]; then
    [ ! -e /var/www/html/maia/themes/dgm ] && [ -f "$backup/moved/var/www/html/maia/themes/dgm/name" ] \
        && grep -q -x /var/www/html/maia/themes/dgm "$backup/moved.txt" \
        && ok "themes/dgm, which this version no longer has, is in the backup folder now, for rollback.sh" \
        || fail "themes/dgm is not moved to the backup folder"
else
    echo "skip - the earlier version has no dgm theme"
fi
[ -f /var/www/html/maia/themes/site_theme/templates/login.tpl ] && [ ! -e "$backup/moved/var/www/html/maia/themes/site_theme" ] \
    && ok "the site's own theme, site_theme, stays where it is" || fail "the site's own theme, site_theme, was moved"
[ ! -e "/var/www/html/maia/admin/dblib.php" ] && [ -f "$backup/moved/var/www/html/maia/admin/dblib.php" ] \
    && grep -q -x "/var/www/html/maia/admin/dblib.php" "$backup/moved.txt" \
    && ok "admin/dblib.php, a page this version no longer has, is in the backup folder now, for rollback.sh" \
    || fail "admin/dblib.php is not moved to the backup folder"
[ ! -e "/var/www/html/maia/domainsettings.php" ] && [ ! -e "/var/www/html/maia/xdomainsettings.php" ] && [ -f "$backup/moved/var/www/html/maia/xdomainsettings.php" ] \
    && ok "so is the old domain settings page, which took any domain administrator's changes for any address" \
    || fail "domainsettings.php or xdomainsettings.php is not moved to the backup folder"
[ ! -e "/var/www/html/maia/admin/phpinfo.php" ] && [ -f "$backup/moved/var/www/html/maia/admin/phpinfo.php" ] \
    && ok "and admin/phpinfo.php, which showed the server's PHP to anyone" \
    || fail "admin/phpinfo.php is not moved to the backup folder"
[ ! -e "/var/www/html/maia/themes/desert_sand/$old_tpl" ] && [ -f "$backup/moved/var/www/html/maia/themes/desert_sand/$old_tpl" ] \
    && ok "so is desert_sand's $old_tpl, which was as Maia shipped it" \
    || fail "desert_sand's $old_tpl is not moved to the backup folder"
# listed_after TEXT: the files the end of the upgrade lists under TEXT
listed_after() { sed -n "/$1/,\$p" /tmp/upgrade.log | sed 1d | sed '/^  /!q' | sed -n 's/^  //p' | tr '\n' ' '; }
grep -q "this site's own change" "/var/www/html/maia/themes/ocean_surf/$old_tpl" \
    && [ "$(listed_after 'this version no longer has them:')" = "themes/ocean_surf/$old_tpl " ] \
    && ok "ocean_surf's, which was changed, stays where it is, and is named" \
    || fail "ocean_surf's changed $old_tpl is gone, or not named: $(listed_after 'this version no longer has them:')"
grep -q "this site's own change" "/var/www/html/maia/themes/ocean_surf_legacy/$login_tpl" \
    && cmp -s "php/themes/ocean_surf_legacy/$login_tpl" "/var/www/html/maia/themes/ocean_surf_legacy/$login_tpl.pkgnew" \
    && [ ! -e "/var/www/html/maia/themes/ocean_surf/$login_tpl" ] && [ -f "$backup/moved/var/www/html/maia/themes/ocean_surf/$login_tpl" ] \
    && ok "ocean_surf's changed $login_tpl is in ocean_surf_legacy now, with a .pkgnew" \
    || fail "ocean_surf's changed $login_tpl is not in ocean_surf_legacy with a .pkgnew"
[ "$(listed_after 'do not show until the old pages are turned on:')" = "themes/ocean_surf_legacy/$login_tpl " ] \
    && ok "the upgrade says how to turn the old pages on, for that one file" \
    || fail "the upgrade does not name that one file: $(listed_after 'do not show until the old pages are turned on:')"
[ -f "/var/www/html/maia/site-page.php" ] && [ "$(listed_after 'are not part of this version')" = "site-page.php " ] \
    && ok "the site's own page stays, and is the one file named as not part of this version" \
    || fail "the site's own page is gone, or is not the one file named as not part of this version: $(listed_after 'are not part of this version')"
[ -x "$backup/rollback.sh" ] && ok "$backup/rollback.sh is there" || fail "no rollback.sh"
systemctl is-active -q maiad && ok "maiad runs" || fail "maiad does not run"
grep -q "^  - $fresh, which fetches ClamAV's new signatures, is started" /tmp/upgrade.log && systemctl -q is-active "$fresh" \
    && ok "$fresh runs, which the upgrade said that it would start" || { fail "$fresh does not run, or the upgrade did not say that it starts it:"; systemctl status "$fresh" --no-pager | head -n 15; }
grep -q "^  - $clamd, the virus scanner's daemon, is started" /tmp/upgrade.log && systemctl -q is-active "$clamd" \
    && ok "$clamd runs, which the upgrade said that it would start" || { fail "$clamd does not run, or the upgrade did not say that it starts it:"; systemctl status "$clamd" --no-pager | head -n 15; }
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

note "the upgraded install, tested as a new one is"
MAIA_TEST_INSTALLED=1 MAIA_TEST_SA=package bash tests/linux/install-and-test.sh "$installer" || fail "install-and-test.sh found problems, above"

note "upgrading again changes nothing, with the roles corrected by ROLES=scan cron"
# (and freshclam's service is off: that may be on purpose)
systemctl disable --now "$fresh" >/dev/null 2>&1
printf 'UPGRADE\nUPGRADE_DB\nROLES=scan cron\nSPAMASSASSIN=package\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-again.log 2>&1; then
    ok "the second upgrade ran to its end"
else
    fail "the second upgrade stopped with status $?"
fi
sed -n '/What this host does/,/A dormant part/p' /tmp/upgrade-again.log
role_shown /tmp/upgrade-again.log scan 'in use' 'maiad'
role_shown /tmp/upgrade-again.log web 'dormant\*' 'apache2 serves it'
role_shown /tmp/upgrade-again.log cron 'in use\*' 'cron does not run them'
sed -n '/The upgrade is done/,$p' /tmp/upgrade-again.log
grep -q 'nothing needed changing' /tmp/upgrade-again.log && [ "$(backups)" = 1 ] \
    && ok "nothing was changed" || fail "the second upgrade changed something"
grep -q "Nothing on this host fetches ClamAV's new signatures: $fresh" /tmp/upgrade-again.log && ! systemctl -q is-active "$fresh" && ! systemctl -q is-enabled "$fresh" \
    && ok "$fresh, which is off, is left so, and said" || fail "$fresh, which was off, runs now, or is not said to be off"
_line=$(sed -n "s/^  \(systemctl enable --now $fresh\)\$/\1/p" /tmp/upgrade-again.log)
[ -n "$_line" ] && sh -c "$_line" >/dev/null 2>&1; systemctl -q is-active "$fresh" && systemctl -q is-enabled "$fresh" \
    && ok "with the command that turns it on" || fail "the command that turns it on is not said, or does not: $_line"

sa_pkg_here() { dpkg-query -W -f '${Status}\n' spamassassin 2>/dev/null | grep -c '^[a-z]* ok installed'; }
sa_perl() { perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}' 2>/dev/null; }
# sa_check WHAT [LOG]: which SpamAssassin is here (tests/sa-release-test.sh)
sa_check() { sh tests/sa-release-test.sh "$@"; failures=$((failures + $?)); }
note "SpamAssassin is still the system's package, which SPAMASSASSIN=package keeps"
sa_check package

note "with the database server stopped, the upgrade says why it can not reach it"
db_unit=
for u in mariadb mysql mysqld; do systemctl is-active -q "$u" 2>/dev/null && { db_unit=$u; break; }; done
if [ -z "$db_unit" ]; then
    echo "skip - no database server unit runs here"
else
    systemctl stop "$db_unit"
    if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-nodb.log 2>&1; then
        fail "the upgrade ran to its end without the database"
    else
        ok "without the database, the upgrade stops"
    fi
    sed -n '/Checking the database/,$p' /tmp/upgrade-nodb.log | head -n 30
    grep -q "Nothing answers on this host's local socket" /tmp/upgrade-nodb.log \
        && ok "it says nothing answers on the local socket, and what to check" \
        || fail "it does not say why it can not reach the database"
    grep -q 'parameter not set\|unbound variable' /tmp/upgrade-nodb.log \
        && fail "the shell stopped it: $(grep -m 1 -e 'parameter not set' -e 'unbound variable' /tmp/upgrade-nodb.log)" \
        || ok "the upgrade itself stops it, not the shell"
    [ "$(backups)" = 1 ] && ok "nothing was changed" || fail "the upgrade without the database changed something"
    systemctl start "$db_unit"
fi

note "TxRep kept in SQL, as an administrator set it up, with records that are wrong"
# (docs/bayes-txrep-sql.txt. frontend/sa-sql.sh makes the table and the
# settings; the ones that make SpamAssassin count right are taken out again)
sa_set=/etc/mail/spamassassin
db_maia() { mariadb -N maia -e "$1" 2>/dev/null || mysql -N maia -e "$1"; }
sh frontend/sa-sql.sh >/tmp/sa-sql-old.log 2>&1 || { fail "frontend/sa-sql.sh stopped with status $?"; cat /tmp/sa-sql-old.log; }
if [ -f "$sa_set/10_maia_txrep.cf" ]; then
    sed -i '/^# Every SpamAssassin/,$d' "$sa_set/10_maia_txrep.cf"
    for i in 1 2 3 4 5 6; do
        db_maia "INSERT INTO txrep (username, email, ip, signedby, msgcount, totscore) VALUES ('maia', 'wrong$i.example', 'none', 'wrong$i.example', 2, -600)"
    done
    db_maia "INSERT INTO txrep (username, email, ip, signedby, msgcount, totscore) VALUES ('maia', 'learned.example', '1.2', '', 7, 363)"
    txrep_look() { perl frontend/sa-sql.pl look --dir "$sa_set" --account maia >/tmp/txrep-look 2>&1; grep -q "^$1\$" /tmp/txrep-look; }
    txrep_look wrong=6 && ! grep -q '^counts=right$' /tmp/txrep-look \
        && ok "six records are wrong, and one of learned spam is not; SpamAssassin counts wrong, as it comes" \
        || { fail "what is wrong in TxRep is not seen as it is:"; cat /tmp/txrep-look; }
    printf 'UPGRADE\nSPAMASSASSIN=package\n' >installer.tmpl
    MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-txrep.log 2>&1 \
        && ok "the upgrade ran to its end" || fail "the upgrade stopped with status $?"
    sed -n '/The upgrade is done/,$p' /tmp/upgrade-txrep.log
    grep -q "TxRep, SpamAssassin's record of senders, is not right" /tmp/upgrade-txrep.log \
        && grep -q 'TXREP=repair' /tmp/upgrade-txrep.log && txrep_look rows=7 && [ "$(backups)" = 1 ] \
        && ok "unattended, the upgrade says so, names TXREP=repair, and changes nothing" \
        || { fail "the upgrade does not say what is wrong with TxRep, or changed something:"; cat /tmp/txrep-look; }
    printf 'UPGRADE\nTXREP=repair\nSPAMASSASSIN=package\n' >installer.tmpl
    MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-txrep-repair.log 2>&1 \
        && ok "with TXREP=repair, the upgrade ran to its end" || fail "with TXREP=repair, the upgrade stopped with status $?"
    grep -i -A3 'txrep' /tmp/upgrade-txrep-repair.log | cut -c1-200 | head -n 30
    txrep_copy=$(db_maia "SHOW TABLES LIKE 'txrep\\_before\\_%'")
    txrep_look rows=0 && grep -q '^counts=right$' /tmp/txrep-look && [ -n "$txrep_copy" ] \
        && [ "$(db_maia "SELECT count(*) FROM $txrep_copy")" = 7 ] \
        && ok "SpamAssassin counts right now, TxRep starts over, and its 7 records are in the table $txrep_copy" \
        || { fail "TxRep was not set right (copy: $txrep_copy):"; cat /tmp/txrep-look; }
    for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
    systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"
    # (as it was before this, for what follows)
    db_maia "DROP TABLE txrep; DROP TABLE $txrep_copy"
    rm -f "$sa_set"/10_maia_*.cf "$sa_set/zz_maia.pre"
    _repair=$(ls -d /var/backups/maia-upgrade-* | tail -n 1)
    [ "$_repair" != "$backup" ] && rm -rf "${_repair:?}"
    printf 'UPGRADE\nSPAMASSASSIN=package\n' >installer.tmpl
else
    fail "TxRep was not set up in SQL here:"; cat /tmp/sa-sql-old.log
fi

note "accounts named with their whole addresses, with MIGRATE_ACCOUNT_NAMES=yes"
# (logins by IMAP, as a site has them that asks a mail server: the setting that
# goes with the names is changed too)
_kept=/tmp/names-kept; mkdir -p "$_kept"
cp -p /etc/maia/maia.conf /var/www/html/maia/config.php "$_kept/"
sed -i "s/^\\( *\\\$auth_method = \\).*;/\\1'imap';/" /etc/maia/maia.conf /var/www/html/maia/config.php
db_maia "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES (9001, 7, 1, 'names-test@example.com', 9001, 0)"
db_maia "INSERT INTO maia_users (id, user_name, primary_email_id) VALUES (9001, 'names-test', 9001)"
names_now() { echo "$(db_maia "SELECT user_name FROM maia_users WHERE id = 9001") $(grep -h '^ *\$address_rewriting_type = ' /etc/maia/maia.conf /var/www/html/maia/config.php | tr -dc '0-9')"; }
MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-names-no.log 2>&1 \
    && [ "$(names_now)" = "names-test 00" ] && ok "without that line, no name changes" || { fail "without that line: $(names_now)"; tail -n 20 /tmp/upgrade-names-no.log; }
printf 'UPGRADE\nMIGRATE_ACCOUNT_NAMES=yes\nSPAMASSASSIN=package\n' >installer.tmpl
MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-names.log 2>&1 \
    && ok "with it, the upgrade ran to its end" || { fail "with it, the upgrade stopped with status $?"; tail -n 20 /tmp/upgrade-names.log; }
grep -i -e 'account' /tmp/upgrade-names.log | head -n 12
[ "$(names_now)" = "names-test@example.com 44" ] && ok "the account has its address for a name, and maia.conf and config.php go by it" || fail "the account, and the two files: $(names_now)"
_named=$(ls -d /var/backups/maia-upgrade-* | tail -n 1)
if [ "$_named" != "$backup" ] && sh "$_named/rollback.sh" >/tmp/rollback-names.log 2>&1 && [ "$(names_now)" = "names-test 00" ]; then
    ok "its rollback.sh gives the old name back, and the files"
    rm -rf "${_named:?}"
else
    fail "after its rollback.sh: $(names_now)"; cat /tmp/rollback-names.log
fi
db_maia "DELETE FROM users WHERE id = 9001; DELETE FROM maia_users WHERE id = 9001"
cat "$_kept/maia.conf" >/etc/maia/maia.conf; cat "$_kept/config.php" >/var/www/html/maia/config.php
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
printf 'UPGRADE\nSPAMASSASSIN=package\n' >installer.tmpl

note "rollback.sh puts the earlier version back"
sh "$backup/rollback.sh" && ok "rollback.sh ran to its end" || fail "rollback.sh stopped with status $?"
modes | cmp -s - /tmp/modes.before && ok "the configuration files have their owner and mode from before again" \
    || { fail "the configuration files' owner and mode are not as before:"; modes | sed 's/^/  /'; }
cmp -s /tmp/conf.before/maiad.conf /etc/maia/maiad.conf && cmp -s /tmp/conf.before/maia.conf /etc/maia/maia.conf && cmp -s /tmp/conf.before/config.php /var/www/html/maia/config.php \
    && ok "and what they said before" || fail "the configuration files are not as they were before the upgrade"
[ -f /var/lib/maia/maiad ] && [ ! -L /var/lib/maia/maiad ] && cmp -s /var/lib/maia/maiad /tmp/maiad.before \
    && ok "/var/lib/maia/maiad is the earlier version's again" || fail "/var/lib/maia/maiad is not the earlier version's"
[ ! -e /usr/local/sbin/maiad ] && ok "/usr/local/sbin/maiad, new in the upgrade, is gone" \
    || fail "/usr/local/sbin/maiad is still there"
[ ! -e /var/lib/maia/templates/digest.tpl.pkgnew ] && grep -q "this site's own change" /var/lib/maia/templates/digest.tpl \
    && ok "digest.tpl is as the site left it, without the .pkgnew" || fail "digest.tpl is not as the site left it"
cmp -s "$old/linux/extras/maiad.service" /etc/systemd/system/maiad.service \
    && ok "maiad.service is the earlier version's again" || fail "maiad.service is not the earlier version's"
[ "$(cat "/var/www/html/maia/admin/dblib.php" 2>/dev/null)" = '<?php // an old page' ] \
    && cmp -s "$old/php/themes/desert_sand/$old_tpl" "/var/www/html/maia/themes/desert_sand/$old_tpl" \
    && grep -q "this site's own change" "/var/www/html/maia/themes/ocean_surf/$old_tpl" && [ -f "/var/www/html/maia/site-page.php" ] \
    && ok "admin/dblib.php and desert_sand's $old_tpl are back, and the files that stayed are still there" \
    || fail "admin/dblib.php or a $old_tpl is not back as it was"
grep -q "this site's own change" "/var/www/html/maia/themes/ocean_surf/$login_tpl" && [ ! -e "/var/www/html/maia/themes/ocean_surf_legacy" ] \
    && ok "ocean_surf's changed $login_tpl is back, and ocean_surf_legacy is gone" \
    || fail "ocean_surf's $login_tpl is not back, or ocean_surf_legacy is still there: $(find "/var/www/html/maia/themes/ocean_surf_legacy" 2>/dev/null | head -n 5 | tr '\n' ' ')"
if [ "$had_dgm" = 1 ]; then
    cmp -s "$old/php/themes/dgm/code/smarty.php" /var/www/html/maia/themes/dgm/code/smarty.php \
        && [ -d /var/www/html/maia/themes/dgm/compiled ] \
        && ok "themes/dgm is back, with its compiled folder" || fail "themes/dgm is not back as it was"
fi
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"

# Maia's patched SpamAssassin (docs/spamassassin-source.txt). The
# earlier version is back, with the system's package: the upgrade is run
# once more, without a SPAMASSASSIN line, and with an earlier release as its
# pin (tests/spamassassin-older.pin, from Apache's archive), then again with
# this version's pin, which has to move the host on to its release.
sa_release=$(sed -n 's/^VERSION=//p' files/spamassassin.pin)
sa_pinned=$sa_release-$(sed -n 's/^PATCH_TAG=//p' files/spamassassin.pin)
sa_older=$(sed -n 's/^VERSION=//p' tests/spamassassin-older.pin)
# a nightly sa-update as an earlier installer set it up, by its path
# (the earlier version's install may have left the host without cron)
command -v crontab >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y cron >/dev/null 2>&1
if command -v crontab >/dev/null 2>&1 && ! crontab -u root -l 2>/dev/null | grep -q sa-update; then
    { crontab -u root -l 2>/dev/null; echo "3 3 * * *	/usr/bin/sa-update > /dev/null"; } | crontab -u root -
fi

note "a SPAMASSASSIN line that is neither source nor package stops the upgrade"
_before=$(backups)
printf 'UPGRADE\nUPGRADE_DB\nSPAMASSASSIN=newest\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-bad.log 2>&1; then
    fail "the upgrade ran to its end with SPAMASSASSIN=newest"
else
    ok "the upgrade stops"
fi
grep 'SPAMASSASSIN' /tmp/upgrade-sa-bad.log | head -n 3
grep -q 'SPAMASSASSIN=newest, where it can be source or package' /tmp/upgrade-sa-bad.log \
    && [ "$(backups)" = "$_before" ] && [ "$(sa_pkg_here)" = 1 ] \
    && ok "it says what the line can be, and nothing was changed" || fail "it does not say so, or something was changed"

note "a package of SpamAssassin that is on hold stays, without UPGRADE_UNLOCK, and the rest is upgraded"
SA_LOCKED="spamassassin sa-compile"
export SA_LOCKED
# shellcheck disable=SC2086
apt-mark hold $SA_LOCKED
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-held.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -A2 -e 'spamassassin' /tmp/upgrade-sa-held.log | cut -c1-220 | head -n 40
[ "$(sa_pkg_here)" = 1 ] && [ ! -e /etc/maia/spamassassin-source ] && [ "$(apt-mark showhold | grep -c -x -e spamassassin -e sa-compile)" = 2 ] \
    && ok "SpamAssassin is the system's package still, and on hold" || fail "the package on hold was changed: $(apt-mark showhold)"
grep -q "SpamAssassin stays the system's unpatched" /tmp/upgrade-sa-held.log \
    && grep -q "warning: SpamAssassin is still the system's unpatched .*: its package is on hold (apt-mark hold)" /tmp/upgrade-sa-held.log \
    && ! grep -q 'Installing SpamAssassin' /tmp/upgrade-sa-held.log \
    && ok "it said so beforehand, warned of it at the end, and built nothing" || fail "it did not say so, or built SpamAssassin all the same"
cmp -s linux/maiad /usr/local/sbin/maiad \
    && ok "maiad is this version's" || fail "maiad was not upgraded"

note "with UPGRADE_UNLOCK, the upgrade installs Maia's patched SpamAssassin, unasked ($sa_older here, for the next upgrade to move on from)"
printf 'UPGRADE\nUPGRADE_DB\nUPGRADE_UNLOCK\n' >installer.tmpl
if MAIA_SPAMASSASSIN_PIN=$new/tests/spamassassin-older.pin MAIA_INSTALL_UNATTENDED=1 \
        bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -e 'spamassassin' -e 'sa-update' -e 'sa_learn' /tmp/upgrade-sa.log | cut -c1-220 | head -n 40
grep -q "SpamAssassin $sa_older, patched (1 fix), replaces the system's" /tmp/upgrade-sa.log \
    && ok "it said beforehand that it would" || fail "it did not say beforehand what it would do with SpamAssassin"
grep -q "The package is on hold (apt-mark hold): it is unlocked for that" /tmp/upgrade-sa.log \
    && grep -q '^LOCKED=spamassassin sa-compile$' /etc/maia/spamassassin-source \
    && ok "and that the package is on hold; the record has that, for the way back" || fail "it did not say that the package is on hold, or the record does not"
grep -q "downloaded Mail-SpamAssassin-$sa_older.tar.gz from https://archive.apache.org/.*its checksum is the pinned one" /tmp/upgrade-sa.log \
    && ok "the release came from Apache's archive, with the pin's checksum" \
    || fail "the log does not show the release downloaded from Apache's archive"
echo "SpamAssassin $(sa_perl); the system's package installed: $(sa_pkg_here)"
case "$(sa_perl)" in
"$sa_older /usr/local/"*) ok "SpamAssassin is $sa_older, under /usr/local" ;;
*) fail "SpamAssassin is not $sa_older under /usr/local" ;;
esac
[ "$(sa_pkg_here)" = 0 ] && [ ! -e /usr/bin/sa-update ] && ok "the system's package of SpamAssassin is removed" \
    || fail "the system's package of SpamAssassin is still here"
grep -q "^VERSION=$sa_older\$" /etc/maia/spamassassin-source 2>/dev/null \
    && ok "/etc/maia/spamassassin-source says which release it is" || fail "/etc/maia/spamassassin-source is missing or wrong"
grep -q "^\$sa_learn = '/usr/local/bin/sa-learn';" /etc/maia/maia.conf \
    && ok "maia.conf's \$sa_learn is /usr/local/bin/sa-learn" || fail "maia.conf's \$sa_learn: $(grep sa_learn /etc/maia/maia.conf)"
_kept=$(ls -d /var/backups/maia-upgrade-* | tail -n 1)/maia.conf.before-spamassassin
[ -f "$_kept" ] && grep -q "^\$sa_learn = '/usr/bin/sa-learn';" "$_kept" \
    && ok "a copy of maia.conf as it was is in the backup folder" || fail "no copy of maia.conf as it was: $_kept"
if ! command -v crontab >/dev/null 2>&1; then
    fail "no crontab here to check the nightly sa-update with"
else
    crontab -u root -l 2>/dev/null | grep 'sa-update'
    crontab -u root -l 2>/dev/null | grep -q '^[^#]*/usr/local/bin/sa-update' \
        && ! crontab -u root -l 2>/dev/null | grep -q '^[^#]*/usr/bin/sa-update' \
        && ok "root's nightly sa-update is /usr/local/bin's now" || fail "root's crontab does not run /usr/local/bin/sa-update"
fi
[ -f /etc/mail/spamassassin/local.cf ] && [ -f /etc/mail/spamassassin/clamav.cf ] \
    && ok "the settings folder is where it was, with Maia's files in it" \
    || { fail "the settings folder is not as expected:"; ls -la /etc/mail/spamassassin/ 2>&1 | head -n 20; }
sa_backup=$(ls -d /var/backups/maia-upgrade-* | tail -n 1)
[ -f "$sa_backup/sa-package-back.sh" ] && [ -f "$sa_backup/sa-system.sh" ] && ok "the backup folder has what rollback.sh needs for the way back" \
    || fail "$sa_backup has no sa-package-back.sh, or no sa-system.sh"
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"
if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade-sa.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi

note "the next upgrade moves it to this version's release, $sa_pinned, without a SPAMASSASSIN line"
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-move.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -e 'spamassassin' /tmp/upgrade-sa-move.log | cut -c1-220 | head -n 30
grep -q "Maia's SpamAssassin moves from $sa_older to $sa_pinned, patched" /tmp/upgrade-sa-move.log \
    && grep -q "moved from $sa_older to $sa_pinned" /tmp/upgrade-sa-move.log \
    && ok "it said it would move from $sa_older to $sa_pinned, and that it did" \
    || fail "it did not say it moved SpamAssassin from $sa_older to $sa_pinned"
grep -q "^VERSION=$sa_release\$" /etc/maia/spamassassin-source 2>/dev/null \
    && ok "/etc/maia/spamassassin-source says $sa_release" || fail "/etc/maia/spamassassin-source does not say $sa_release"
if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade-sa-move.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi

note "once more: SpamAssassin is left as it is"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-again.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -q 'nothing needed changing' /tmp/upgrade-sa-again.log && ! grep -q -i 'Installing SpamAssassin' /tmp/upgrade-sa-again.log \
    && ok "nothing was changed" || { fail "the upgrade changed something:"; sed -n '/The upgrade is done/,$p' /tmp/upgrade-sa-again.log | head -n 20; }

# a host that has the same release, from an installer that did not add the
# pin's fix yet: its record names none
sa_patch=$(sed -n 's/^PATCH=//p' files/spamassassin.pin)
if [ -n "$sa_patch" ]; then
    note "the same release without the pin's fixes is installed again, with them"
    sa_site=$(perl -MMail::SpamAssassin -e 'print $INC{"Mail/SpamAssassin.pm"} =~ s{/Mail/SpamAssassin\.pm$}{}r')
    sa_module=$sa_site/Mail/SpamAssassin/SQLBasedAddrList.pm
    patch -R -s -d "$sa_site" -p2 <"files/$sa_patch" && sed -i '/^PATCH=/d' /etc/maia/spamassassin-source \
        || fail "the fixes could not be taken out of $sa_module"
    grep -q stored_msgcount "$sa_module" && fail "$sa_module still has the fix"
    if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-fix.log 2>&1; then
        ok "the upgrade ran to its end"
    else
        fail "the upgrade stopped with status $?"
    fi
    grep -n -i -A2 -e 'spamassassin' /tmp/upgrade-sa-fix.log | cut -c1-220 | head -n 40
    grep -q "Maia's SpamAssassin $sa_release is built and installed again, patched with fixes" /tmp/upgrade-sa-fix.log \
        && grep -q "SpamAssassin is now $sa_pinned, patched (.*): $sa_patch" /tmp/upgrade-sa-fix.log \
        && ok "it said it would install it again, and that it did" || fail "it did not say it installed SpamAssassin again"
    grep -q stored_msgcount "$sa_module" && grep -q "^PATCH=$sa_patch\$" /etc/maia/spamassassin-source \
        && ok "SpamAssassin $sa_pinned has the fix now, and its record says so" || fail "SpamAssassin $sa_pinned is still without the fix"
    if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade-sa-fix.log; then
        ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
    else
        fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
    fi
    cp /tmp/upgrade-sa-fix.log /tmp/upgrade-sa-move.log

    note "one with the fixes, built before its version said so: the upgrade offers to build it again"
    sed -i 's/^our @EXTRA_VERSION = qw(maia[0-9]*);/our @EXTRA_VERSION = qw();/' "$sa_site/Mail/SpamAssassin.pm"
    [ "$(sa_perl | cut -d ' ' -f 1)" = "$sa_release" ] || fail "its version still has the tag: $(sa_perl)"
    mv installer.tmpl /tmp/installer.tmpl.kept
    printf '\nn\nn\nn\nn\nn\n' | MAIA_INSTALLER=$installer sh upgrade/maia-upgrade.sh >/tmp/upgrade-sa-tag-no.log 2>&1
    grep -q "Build it again, as $sa_pinned? (Y/n)" /tmp/upgrade-sa-tag-no.log && grep -q 'nothing was changed' /tmp/upgrade-sa-tag-no.log \
        && ! grep -q 'is built and installed again' /tmp/upgrade-sa-tag-no.log \
        && ok "it asks, and with no it leaves it out of what it does" || { fail "it does not ask as expected:"; tail -n 40 /tmp/upgrade-sa-tag-no.log; }
    mv /tmp/installer.tmpl.kept installer.tmpl
    if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-tag.log 2>&1; then
        ok "the unattended upgrade ran to its end"
    else
        fail "the unattended upgrade stopped with status $?"
    fi
    grep -A 1 "Maia's SpamAssassin $sa_release is built and installed again" /tmp/upgrade-sa-tag.log
    grep -q "Maia's SpamAssassin $sa_release is built and installed again, with the fixes it" /tmp/upgrade-sa-tag.log \
        && [ "$(sa_perl | cut -d ' ' -f 1)" = "$sa_pinned" ] \
        && ok "it is $sa_pinned now" || fail "it is not $sa_pinned: $(sa_perl)"
    if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade-sa-tag.log; then
        ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
    else
        fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
    fi
fi

note "a newer Perl, which looks in a folder of its own and does not find the release: the upgrade installs it again"
sa_site=$(perl -MConfig -e 'print $Config{installsitelib}')
mkdir -p "$sa_site.old/Mail" && mv "$sa_site/Mail/SpamAssassin.pm" "$sa_site/Mail/SpamAssassin" "$sa_site.old/Mail/" \
    && sed -i "s|^$sa_site/Mail/|$sa_site.old/Mail/|" /etc/maia/spamassassin-files || fail "the release could not be put out of Perl's sight"
[ -z "$(sa_perl)" ] || fail "Perl still finds a SpamAssassin: $(sa_perl)"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-perl.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -A1 -e 'spamassassin' /tmp/upgrade-sa-perl.log | cut -c1-220 | head -n 40
grep -q "SpamAssassin $sa_pinned, patched (.*), is installed again, for this system's Perl" /tmp/upgrade-sa-perl.log \
    && ok "it said so" || fail "it did not say that it installed SpamAssassin again for this Perl"
grep -q -e '^Setting up spamassassin' -e "Removing the system's package of SpamAssassin" -e 'Mail::SpamAssassin .*NOT INSTALLED' /tmp/upgrade-sa-perl.log \
    && fail "it installed the system's package of SpamAssassin on the way" || ok "the system's package of SpamAssassin was not installed on the way"
if sh tests/warnings.sh "$installer" upgrade:/tmp/upgrade-sa-perl.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi
[ ! -e "$sa_site.old/Mail/SpamAssassin.pm" ] && [ ! -e "$sa_site.old/Mail/SpamAssassin" ] \
    && ok "nothing is left of the one for the earlier Perl" || fail "the one for the earlier Perl is still in $sa_site.old"
rm -rf "${sa_site:?}.old"
sa_check release
sh tests/dmarc.sh maia
failures=$((failures + $?))

note "the same, where the release cannot be downloaded: the upgrade installs the system's package instead"
mkdir -p "$sa_site.old/Mail" && mv "$sa_site/Mail/SpamAssassin.pm" "$sa_site/Mail/SpamAssassin" "$sa_site.old/Mail/" \
    && sed -i "s|^$sa_site/Mail/|$sa_site.old/Mail/|" /etc/maia/spamassassin-files || fail "the release could not be put out of Perl's sight"
# (a pin whose checksums fit nothing)
sa_none=$(printf '%064d' 0)
sed -e "s/^SHA256=.*/SHA256=$sa_none/" -e "s/^RULES_SHA256=.*/RULES_SHA256=$sa_none/" files/spamassassin.pin >/tmp/pin-none
if MAIA_SPAMASSASSIN_PIN=/tmp/pin-none MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-none.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -A1 -e 'spamassassin' /tmp/upgrade-sa-none.log | cut -c1-220 | head -n 40
[ "$(sa_pkg_here)" = 1 ] && case "$(sa_perl)" in *" /usr/share/perl5/"*) true ;; *) false ;; esac \
    && ok "SpamAssassin is the system's package: $(sa_perl)" || fail "SpamAssassin is not the system's package: $(sa_perl)"
grep -q "warning: Maia's patched SpamAssassin $sa_pinned could not be installed again" /tmp/upgrade-sa-none.log \
    && ok "it warned of it" || fail "it did not warn of it"
systemctl -q is-enabled spamd 2>/dev/null && fail "spamd is set to start at boot" || ok "spamd, which Maia does not use, is not set to start at boot"
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"
note "and the next upgrade puts the release back"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-back.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
[ ! -e "$sa_site.old/Mail/SpamAssassin.pm" ] && [ ! -e "$sa_site.old/Mail/SpamAssassin" ] \
    && ok "nothing is left of the one for the earlier Perl" || fail "the one for the earlier Perl is still in $sa_site.old"
rm -rf "${sa_site:?}.old"
sa_check release

note "no SpamAssassin at all, neither the release nor the package: the upgrade installs the release"
# (that the package was on hold, above, goes back into the record afterwards:
# the way back, at the end, is tested with it)
sa_held=$(grep '^LOCKED=' /etc/maia/spamassassin-source)
sed 's/^/"/; s/$/"/' /etc/maia/spamassassin-files | xargs rm -f
rm -f /etc/maia/spamassassin-files /etc/maia/spamassassin-source
[ -z "$(sa_perl)" ] && [ "$(sa_pkg_here)" != 1 ] && ok "there is none here now" || fail "there is still one: $(sa_perl)"
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-sa-missing.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
grep -n -i -A1 -e 'spamassassin' /tmp/upgrade-sa-missing.log | cut -c1-220 | head -n 40
grep -q "SpamAssassin $sa_pinned, patched (.*), is installed: this host had none" /tmp/upgrade-sa-missing.log \
    && ok "it said so" || fail "it did not say that it installed SpamAssassin where there was none"
systemctl -q is-enabled spamd 2>/dev/null && fail "spamd is set to start at boot" || ok "spamd, which Maia does not use, is not set to start at boot"
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"
sa_check release
sed -i '/^LOCKED=/d' /etc/maia/spamassassin-source
[ -z "$sa_held" ] || echo "$sa_held" >>/etc/maia/spamassassin-source

note "the upgraded install, with Maia's patched SpamAssassin $sa_pinned, tested as a new one is"
MAIA_TEST_INSTALLED=1 bash tests/linux/install-and-test.sh "$installer" \
    || fail "install-and-test.sh found problems, above"

note "the system's package of SpamAssassin installed again beside the release"
DEBIAN_FRONTEND=noninteractive apt-get install -y spamassassin >/tmp/sa-second.log 2>&1 \
    || { fail "the package could not be installed:"; tail -n 10 /tmp/sa-second.log; }
echo "SpamAssassin $(sa_perl); the system's package installed: $(sa_pkg_here)"
# (on hold, which the upgrade's question has to say)
apt-mark hold spamassassin
# (as the account maiad runs as, which can read maia.conf)
su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl </dev/null >/tmp/configtest-second.log 2>&1
grep '^SpamAssassin ' /tmp/configtest-second.log
grep -q "^SpamAssassin .*WARNING : installed more than once: maiad uses $sa_pinned (/usr/local/.*(/usr/share/perl5) too" /tmp/configtest-second.log \
    && ok "configtest.pl warns of it" || fail "configtest.pl does not warn that SpamAssassin is installed twice"
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-second.log 2>&1 \
    && ok "an unattended upgrade ran to its end" || fail "an unattended upgrade stopped with status $?"
sed -n '/SpamAssassin is installed twice/,/package-back/p' /tmp/upgrade-second.log
grep -q "warning: SpamAssassin is installed twice here: Maia's patched SpamAssassin $sa_pinned" /tmp/upgrade-second.log \
    && [ "$(sa_pkg_here)" = 1 ] && ok "it warns of it too, and leaves both" || fail "it does not warn of it, or removed the package unasked"
# with menus: the same questions as boxes, and Enter at each, which at the
# last is "Leave"; what was asked, and answered, is printed too
rm -f installer.tmpl
DEBIAN_FRONTEND=noninteractive apt-get install -y whiptail python3 >/dev/null 2>&1
MAIA_INSTALLER=$installer MAIA_INSTALL_MENUS=whiptail ON_TERMINAL_SECONDS=400 ON_TERMINAL_SIZE=40x100 \
    python3 tests/on-terminal.py 'keys:\r|\r|\r|\r|\r|\r|\r|\r|\r|\r' "sh upgrade/maia-upgrade.sh" >/tmp/upgrade-menus.log 2>&1
status=$?
# (without the colours, and what moves the cursor)
tr -d '\r' </tmp/upgrade-menus.log | sed "s/$(printf '\033')\\[[0-9;?]*[A-Za-z]//g" >/tmp/upgrade-menus.txt
grep -a -e "This host's roles:" -e '? yes$' -e '? no$' -e 'nothing was changed' /tmp/upgrade-menus.txt
[ "$status" = 1 ] && grep -a -q "This host's roles: scan web" /tmp/upgrade-menus.txt \
    && grep -a -q "Remove the system's package, and keep SpamAssassin's settings and rules? yes" /tmp/upgrade-menus.txt \
    && grep -a -q "Upgrade now? no" /tmp/upgrade-menus.txt && [ "$(sa_pkg_here)" = 1 ] \
    && ok "with menus, the upgrade asks with boxes, prints the answers, and leaves with nothing changed" \
    || { fail "the upgrade with menus (status $status):"; cat -v /tmp/upgrade-menus.log | tail -c 3000; }
# (its questions: the roles, Enter; the package, Enter, which is yes;
# maiad restarted for the rules that root's crontab fetches, as an earlier
# installer had it do, Enter; and whether to go ahead, y)
rm -f installer.tmpl
printf '\n\n\ny\n' | MAIA_INSTALLER=$installer sh upgrade/maia-upgrade.sh >/tmp/upgrade-second-ask.log 2>&1 \
    && ok "the upgrade with its questions ran to its end" \
    || { fail "the upgrade with its questions stopped with status $?:"; tail -n 20 /tmp/upgrade-second-ask.log; }
grep -i -e "system's package" -e 'installed twice' -e 'on hold' /tmp/upgrade-second-ask.log
[ "$(sa_pkg_here)" = 0 ] && [ ! -e /usr/bin/sa-update ] && grep -q "Remove the system's package" /tmp/upgrade-second-ask.log \
    && grep -q 'It is on hold (apt-mark hold): with yes, it is unlocked' /tmp/upgrade-second-ask.log \
    && ok "it asked, and removed the package" || fail "it did not ask, or did not remove the package"
grep -q "are fetched here by root's crontab" /tmp/upgrade-second-ask.log \
    && [ "$(crontab -u root -l | grep -c '^23 .*/\.maia-read .*try-restart maiad$')" = 1 ] \
    && ok "it asked about new rules and maiad, and root's crontab restarts it for them" \
    || { fail "it did not ask about new rules and maiad, or root's crontab has no line for it:"; crontab -u root -l; }
ls -d /var/lib/spamassassin/4.*/updates_spamassassin_org >/dev/null 2>&1 && [ -f /etc/mail/spamassassin/clamav.cf ] \
    && [ -f /etc/spamassassin/v403.pre ] && /usr/local/bin/spamassassin --lint >/tmp/sa-second-lint.log 2>&1 \
    && ok "the release has its rules and settings still" \
    || { fail "the release's rules or settings went with the package:"; ls -la /var/lib/spamassassin /etc/mail/ 2>&1; head -n 10 /tmp/sa-second-lint.log; }
case "$(sa_perl)" in
"$sa_pinned /usr/local/"*) ok "SpamAssassin is $sa_pinned, under /usr/local, alone" ;;
*) fail "SpamAssassin is $(sa_perl)" ;;
esac

# (of the upgrade that put the release in the package's place; the one
# after it only moved it on to a newer release)
note "rollback.sh puts the system's package of SpamAssassin back"
if sh "$sa_backup/rollback.sh" >/tmp/rollback-sa.log 2>&1; then
    ok "rollback.sh ran to its end"
else
    fail "rollback.sh stopped with status $?"
fi
sed 's/^/  /' /tmp/rollback-sa.log
sa_check is-back /tmp/rollback-sa.log
for _ in $(seq 1 90); do systemctl -q is-active maiad && break; sleep 1; done
systemctl -q is-active maiad && ok "maiad runs" || fail "maiad does not run"

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed upgrading with installers/$installer.sh"
    exit 1
fi
echo "all checks passed upgrading with installers/$installer.sh"
