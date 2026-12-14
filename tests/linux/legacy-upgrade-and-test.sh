#!/bin/bash
# Upgrades a Linux install of Maia laid out as before 1.05 with this tree's
# installer, unattended (see docs/upgrade.txt), and checks the result: what
# moved, the links left behind, what was kept, maiad.service in place of the
# old service, maiad running as the account its configuration names, mail
# going through. Then it upgrades again to see that nothing more changes,
# and puts the old install back with rollback.sh.
#
# There is no such install to start from, so the test makes one. It installs
# an earlier Maia with that version's installer, for a host that works, then
# lays it out as the Maia 1.0.x documentation did (docs/Maia-manual-install-
# procedure.txt): the daemon as /usr/local/sbin/amavisd-maia, its
# configuration as /etc/amavisd.conf, maia.conf as /etc/maia.conf, the
# scripts and templates in /var/amavisd/maia, the amavis account with its
# home /var/amavisd and the pid file there, an amavisd.service that starts
# it, and a web interface whose config.php is from before 1.05. It also
# checks that the upgrade's own search finds these paths, and the roles it
# finds. installer.tmpl corrects them with ROLES=scan, so that the web
# interface is not in use, and OLD_WEB=move has it moved to the backup
# folder.
#
# For a fresh system that is thrown away afterwards, such as the container of
# the "linux-installers" workflow. Run as root, from the top of the source
# tree, naming the earlier version's source tree and the installer:
#
#   bash tests/linux/legacy-upgrade-and-test.sh OLD-TREE [debian-12]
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
old=${1:?"name the earlier version's source tree"}
installer=${2:-debian-12}
[ -f "$old/installers/$installer.sh" ] || { echo "$old has no installers/$installer.sh" >&2; exit 2; }
new=$(pwd)

password=test-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
backups() { ls -d /var/backups/maia-upgrade-* 2>/dev/null | wc -l; }
clamd_group=clamav

note "a host that works: the earlier version, with its own installer"
cd "$old" || exit 2
printf '\ny\n\n\n%s\n\n\n\n\n\n\n\n' "$password" | bash "installers/$installer.sh" >/tmp/old-install.log 2>&1
status=$?
cd "$new" || exit 2
if [ "$status" = 0 ] && [ -f /etc/maia/maiad.conf ]; then
    ok "the earlier version is installed"
else
    tail -n 30 /tmp/old-install.log
    fail "the earlier version's installer stopped with status $status"
    exit 1
fi

note "laid out as Maia 1.0.x was"
systemctl disable --now maiad >/dev/null 2>&1
useradd -r -U -d /var/amavisd -s /usr/sbin/nologin amavis
mkdir -p /var/amavisd/tmp /var/amavisd/db /var/amavisd/var /var/amavisd/maia
mv /var/lib/maia/scripts /var/amavisd/maia/scripts
mv /var/lib/maia/templates /var/amavisd/maia/templates
chown -R amavis:amavis /var/amavisd
chown amavis:$clamd_group /var/amavisd/tmp
chmod 2775 /var/amavisd/tmp
chmod 640 /var/amavisd/maia/templates/*.tpl
mv /var/lib/maia/maiad /usr/local/sbin/amavisd-maia
ln -s /usr/local/sbin/amavisd-maia /usr/local/sbin/amavisd
mv /etc/maia/maiad.conf /etc/amavisd.conf
mv /etc/maia/maia.conf /etc/maia.conf
rm -rf /etc/maia /etc/systemd/system/maiad.service
# the account, its home and the pid file, as amavisd.conf had them
sed -i -e "s|^\$daemon_user .*|\$daemon_user  = 'amavis';|" \
    -e "s|^\$daemon_group .*|\$daemon_group = 'amavis';|" \
    -e "s|^\$MYHOME = .*|\$MYHOME = '/var/amavisd';|" /etc/amavisd.conf
printf '%s\n' '$pid_file = "$MYHOME/var/amavisd.pid";' '$lock_file = "$MYHOME/var/amavisd.lock";' '1;' >>/etc/amavisd.conf
sed -i -e 's|/var/lib/maia/scripts|/var/amavisd/maia/scripts|g' \
    -e 's|/var/lib/maia/templates|/var/amavisd/maia/templates|g' /etc/maia.conf
sed -i -e 's|/etc/maia/maia.conf|/etc/maia.conf|g' /var/amavisd/maia/scripts/*
sed -i -e 's|/etc/maia/maiad.conf|/etc/amavisd.conf|g' /usr/local/sbin/amavisd-maia
cat >/etc/systemd/system/amavisd.service <<'UNIT'
[Unit]
Description=amavisd-maia, the Maia Mailguard filter
After=network.target

[Service]
Type=forking
ExecStart=/usr/local/sbin/amavisd-maia -c /etc/amavisd.conf
PIDFile=/var/amavisd/var/amavisd.pid
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now amavisd.service >/dev/null 2>&1
# a web interface whose config.php is from before 1.05
sed -i -e "s|^\( *\)\$maia_sql_dsn = .*|\1\$maia_sql_dsn = \"mysql://maia:$password@tcp(localhost:3306)/maia\";|" \
    /var/www/html/maia/config.php
cp /var/www/html/maia/config.php /tmp/config.php.before
cp /var/www/html/maia/login.php /tmp/login.php.before
for _ in $(seq 1 90); do systemctl -q is-active amavisd.service && break; sleep 1; done
if systemctl -q is-active amavisd.service && ps -o user= -C maiad,amavisd-maia 2>/dev/null | grep -q amavis \
        || pgrep -u amavis >/dev/null; then
    ok "amavisd.service runs /usr/local/sbin/amavisd-maia as amavis"
else
    fail "amavisd.service does not run"
    systemctl status amavisd.service --no-pager | tail -n 20
fi

note "changes a site would make"
echo "<!-- this site's own change -->" >>/var/amavisd/maia/templates/digest.tpl
sed -i '$ d' /etc/amavisd.conf
printf '%s\n' "# this site's own setting" '1;' >>/etc/amavisd.conf
cp /etc/amavisd.conf /tmp/amavisd.conf.before
cp /usr/local/sbin/amavisd-maia /tmp/maiad.before
echo "changed digest.tpl and amavisd.conf"

note "what the upgrade finds by itself"
sh upgrade/maia-upgrade.sh --find >/tmp/found.txt 2>&1
cat /tmp/found.txt
cat >/tmp/expected.txt <<'EXPECTED'
maiad=/usr/local/sbin/amavisd-maia
maiad_conf=/etc/amavisd.conf
maia_conf=/etc/maia.conf
scripts=/var/amavisd/maia/scripts
templates=/var/amavisd/maia/templates
service=amavisd.service
web=/var/www/html/maia
EXPECTED
cmp -s /tmp/expected.txt /tmp/found.txt && ok "it finds every path" || fail "it does not find every path"

note "without UPGRADE in installer.tmpl, the upgrade stops and changes nothing"
: >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/no-upgrade.log 2>&1; then
    fail "the installer ran to its end"
else
    ok "the installer stopped (status $?)"
fi
grep -e 'error:' /tmp/no-upgrade.log
[ "$(backups)" = 0 ] && cmp -s /usr/local/sbin/amavisd-maia /tmp/maiad.before && ok "nothing was changed" \
    || fail "something was changed"

note "the upgrade"
{
    echo UPGRADE
    echo UPGRADE_DB
    echo ROLES=scan
    echo OLD_WEB=move
    sed 's/^\([a-z_]*\)=/LEGACY_\1=/' /tmp/expected.txt | awk -F= '{ printf "%s=%s\n", toupper($1), $2 }'
} >installer.tmpl
cat installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade.log 2>&1; then
    ok "the upgrade ran to its end"
else
    fail "the upgrade stopped with status $?"
fi
cat /tmp/upgrade.log
backup=$(ls -d /var/backups/maia-upgrade-* 2>/dev/null | head -n 1)

note "the roles it found, and ROLES=scan"
role_shown /tmp/upgrade.log scan 'in use' 'amavisd-maia [(]amavisd.service[)], /etc/amavisd.conf: set to start at boot, and running'
role_shown /tmp/upgrade.log web 'in use' '/var/www/html/maia [(]from before 1.05[)]: apache2 serves it'
role_shown /tmp/upgrade.log cron dormant '/var/amavisd/maia/scripts: cron does not run them'
role_shown /tmp/upgrade.log mx yes 'Postfix hands mail to maiad at 127.0.0.1:10024'
role_shown /tmp/upgrade.log web 'dormant[*]' 'apache2 serves it'
grep -q '^The database is MySQL or MariaDB on localhost, as /etc/maia.conf says' /tmp/upgrade.log \
    && ok "the database is named" || fail "the database is not named"

note "what the upgrade did"
cmp -s linux/maiad /usr/local/sbin/maiad && ok "/usr/local/sbin/maiad is this version's" || fail "/usr/local/sbin/maiad is not this version's"
for pair in "/usr/local/sbin/amavisd-maia /usr/local/sbin/maiad" "/var/lib/maia/maiad /usr/local/sbin/maiad" \
        "/etc/amavisd.conf /etc/maia/maiad.conf" "/etc/maia.conf /etc/maia/maia.conf" \
        "/var/amavisd/maia/scripts /var/lib/maia/scripts" "/var/amavisd/maia/templates /var/lib/maia/templates"; do
    set -- $pair
    [ "$(readlink "$1")" = "$2" ] && ok "$1 is a link to $2" || fail "$1 is not a link to $2: $(ls -ld "$1" 2>&1)"
done
cmp -s /tmp/amavisd.conf.before /etc/maia/maiad.conf && ok "amavisd.conf moved as it was" || fail "amavisd.conf did not move as it was"
[ -f /etc/maia/maiad.conf.pkgnew ] && ok "this version's maiad.conf is beside it as .pkgnew" || fail "no maiad.conf.pkgnew"
grep -q "this site's own change" /var/lib/maia/templates/digest.tpl \
    && cmp -s maia_templates/digest.tpl /var/lib/maia/templates/digest.tpl.pkgnew \
    && ok "the changed digest.tpl is kept, with this version beside it as .pkgnew" || fail "the changed digest.tpl is not kept with a .pkgnew"
for t in newuser.tpl reminder.tpl digest-text.tpl; do
    cmp -s "maia_templates/$t" "/var/lib/maia/templates/$t" && ok "$t is this version's" || fail "$t is not this version's"
done
differ=0
for f in linux/maia_scripts/*; do cmp -s "$f" "/var/lib/maia/scripts/$(basename "$f")" || differ=$((differ + 1)); done
[ "$differ" = 0 ] && ok "every script is this version's" || fail "$differ scripts are not this version's"
cmp -s linux/extras/maiad.service /etc/systemd/system/maiad.service && ok "maiad.service is this version's" || fail "no maiad.service"
dropin=/etc/systemd/system/maiad.service.d/from-earlier-maia.conf
grep -q 'chown -R amavis:amavis /var/run/maia' "$dropin" 2>/dev/null && grep -q 'PIDFile=/var/amavisd/var/amavisd.pid' "$dropin" \
    && ok "its drop-in has the amavis account and the pid file" || fail "no drop-in with the account and pid file: $(cat "$dropin" 2>&1)"
[ "$(systemctl is-enabled amavisd.service 2>&1)" = disabled ] && ok "amavisd.service is disabled" || fail "amavisd.service is $(systemctl is-enabled amavisd.service 2>&1)"
systemctl -q is-enabled maiad.service && ok "maiad.service is enabled" || fail "maiad.service is not enabled"
systemctl -q is-active maiad.service && ok "maiad.service runs" || fail "maiad.service does not run"
pgrep -u amavis >/dev/null && ok "maiad runs as amavis" || fail "maiad does not run as amavis"
[ ! -e /var/www/html/maia ] && cmp -s /tmp/config.php.before "$backup/moved/var/www/html/maia/config.php" \
    && cmp -s /tmp/login.php.before "$backup/moved/var/www/html/maia/login.php" \
    && ok "the unused web interface from before 1.05 is in $backup/moved, as it was" \
    || fail "the web interface from before 1.05 was not moved to $backup/moved as it was"

note "the upgraded host, tested as a new one is, without the web interface"
MAIA_TEST_INSTALLED=1 MAIA_TEST_NO_WEB=1 MAIA_TEST_USER=amavis MAIA_TEST_TMP=/var/amavisd/tmp \
    bash tests/linux/install-and-test.sh "$installer" || fail "install-and-test.sh found problems, above"

note "upgrading again changes nothing"
printf 'UPGRADE\nUPGRADE_DB\n' >installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 bash "installers/$installer.sh" </dev/null >/tmp/upgrade-again.log 2>&1; then
    ok "the second upgrade ran to its end"
else
    fail "the second upgrade stopped with status $?"
fi
sed -n '/The upgrade is done/,$p' /tmp/upgrade-again.log
grep -q 'nothing needed changing' /tmp/upgrade-again.log && [ "$(backups)" = 1 ] \
    && ok "nothing was changed" || fail "the second upgrade changed something"

note "rollback.sh puts the earlier install back"
sh "$backup/rollback.sh" && ok "rollback.sh ran to its end" || fail "rollback.sh stopped with status $?"
[ -f /usr/local/sbin/amavisd-maia ] && [ ! -L /usr/local/sbin/amavisd-maia ] && cmp -s /usr/local/sbin/amavisd-maia /tmp/maiad.before \
    && ok "/usr/local/sbin/amavisd-maia is the earlier program again" || fail "/usr/local/sbin/amavisd-maia is not the earlier program"
[ -f /etc/amavisd.conf ] && [ ! -L /etc/amavisd.conf ] && cmp -s /etc/amavisd.conf /tmp/amavisd.conf.before \
    && ok "/etc/amavisd.conf is as it was" || fail "/etc/amavisd.conf is not as it was"
[ -d /var/amavisd/maia/templates ] && [ ! -L /var/amavisd/maia/templates ] && ok "the templates are in /var/amavisd/maia again" \
    || fail "the templates are not in /var/amavisd/maia"
cmp -s /tmp/config.php.before /var/www/html/maia/config.php && cmp -s /tmp/login.php.before /var/www/html/maia/login.php \
    && ok "the web interface from before 1.05 is in /var/www/html/maia again" || fail "the web interface is not back in /var/www/html/maia"
[ ! -e /etc/maia ] && [ ! -e /usr/local/sbin/maiad ] && ok "/etc/maia and /usr/local/sbin/maiad are gone" \
    || fail "/etc/maia or /usr/local/sbin/maiad is still there"
for _ in $(seq 1 90); do systemctl -q is-active amavisd.service && break; sleep 1; done
systemctl -q is-active amavisd.service && ok "amavisd.service runs again" || fail "amavisd.service does not run"
systemctl -q is-enabled maiad.service 2>/dev/null && fail "maiad.service is still enabled" || ok "maiad.service is not enabled"

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed upgrading the earlier layout"
    exit 1
fi
echo "all checks passed upgrading the earlier layout"
