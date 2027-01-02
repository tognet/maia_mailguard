#!/bin/sh
# Installs Maia Mailguard on this NetBSD system (tests/netbsd/install-and-
# test.sh), changes it as a site would, and runs the installer again: it
# has to upgrade the install it finds (upgrade/maia-upgrade.sh), keep what
# the site changed, put back what is missing, and leave an install that
# works; then rollback.sh has to put the install back as it was.
#
# There is no earlier Maia for NetBSD to upgrade from: the upgrade here is
# of this version, as a host would get one from a newer source tree.
#
# For a fresh system that is thrown away afterwards, as root, from the top
# of the source tree:
#
#   sh tests/netbsd/upgrade-and-test.sh
set -u
PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
export PATH

failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
note() { echo; echo "=== $*"; }
backups() { ls -d /var/backups/maia-upgrade-* 2>/dev/null | wc -l | tr -d ' '; }
installer=installers/netbsd.sh
maiad_runs() { /etc/rc.d/maiad status >/dev/null 2>&1; }
templates=/var/lib/maia/templates
scripts=/var/lib/maia/scripts
web=/var/www/maia
# (one of the few files of the theme that the redesign still has)
theme_file=themes/ocean_surf/name

[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ -f "$installer" ] || { echo "run this from the top of the source tree" >&2; exit 2; }

# The PEAR modules must come from Composer, not files/pear: a system where
# Composer does not work shows here (composer_fallback, in installer-lib.sh).
export MAIA_COMPOSER_REQUIRED=1
release=$(uname -r)

note "a fresh install, tested"
if sh tests/netbsd/install-and-test.sh >/tmp/first-install.log 2>&1; then
    ok "the install and its tests passed"
else
    fail "the install or its tests failed"
    grep -E '^(FAIL|=> |      \|)' /tmp/first-install.log
    echo "--- its last lines"
    tail -n 60 /tmp/first-install.log
fi

note "changes a site would make"
echo "<!-- this site's own change -->" >>"$templates/digest.tpl"
# as maiad.conf was before 1.0.6: maiad keeps the _maia group alone, not
# ClamAV's, which clamd's socket is in
perl -pi -e 's/^\$daemon_group\s*=.*/\$daemon_group = \x27_maia\x27;/' /etc/maia/maiad.conf
echo "# this site's own setting" >>/etc/maia/maiad.conf
cp /etc/maia/maiad.conf /tmp/maiad.conf.before
[ -f "$web/$theme_file" ] && echo "/* this site's own style */" >>"$web/$theme_file"
rm -f "$scripts/configtest.pl"
# as clamd.conf was in 1.0.6's first OpenBSD and NetBSD installers: the
# socket given to the _maia group, which clamd cannot do (clamd is not
# restarted, so its socket stays in ClamAV's group, as it would)
perl -pi -e 's/^LocalSocketGroup.*/LocalSocketGroup _maia/' /usr/pkg/etc/clamd.conf
echo "changed digest.tpl, maiad.conf and $theme_file; removed configtest.pl;"
echo "maiad.conf's \$daemon_group is _maia alone, and clamd.conf's LocalSocketGroup _maia"
# Postfix as an install from before 1.0.6 had it: NetBSD's own, in
# /etc/postfix, with Maia's settings. pkgsrc's stays installed, not in use
# and without Maia's content_filter: pkgsrc's postconf comes first in PATH,
# and the upgrade must look at the Postfix /etc/mailer.conf names.
pkg_pf=/usr/pkg/etc/postfix
/usr/pkg/sbin/postfix stop >/dev/null 2>&1
for k in inet_interfaces myhostname mydomain content_filter always_add_missing_headers; do
    /usr/sbin/postconf -e "$k=$(/usr/pkg/sbin/postconf -c $pkg_pf -h $k)"
done
{ echo "#"; sed -n '/^# begin_maia_config/,/^# end_maia_config/p' $pkg_pf/master.cf; } >>/etc/postfix/master.cf
awk '!done && /^#smtp[ \t]+inet[ \t]/ { sub(/^#/, ""); done = 1 } { print }' /etc/postfix/master.cf >/tmp/master.cf
cat /tmp/master.cf >/etc/postfix/master.cf
/usr/pkg/sbin/postconf -c $pkg_pf -X content_filter
rm -f /etc/rc.conf.d/postfix
cat "$(ls /etc/mailer.conf-save-* | head -n 1)" >/etc/mailer.conf
/etc/rc.d/postfix start >/dev/null 2>&1
if ps -ax -o command | grep -q '^/usr/libexec/postfix/master'; then
    echo "Postfix is NetBSD's own again, with Maia's settings in /etc/postfix; pkgsrc's has none"
else
    fail "NetBSD's own Postfix does not run: $(/usr/sbin/postfix status 2>&1)"
fi

note "without UPGRADE in installer.tmpl, the installer stops and changes nothing"
grep -v -e '^UPGRADE' installer.tmpl >/tmp/installer.tmpl && cp /tmp/installer.tmpl installer.tmpl
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/no-upgrade.log 2>&1; then
    fail "the installer ran to its end"
else
    ok "the installer stopped (status $?)"
fi
grep -e 'error:' /tmp/no-upgrade.log
grep -q 'installed on this host already' /tmp/no-upgrade.log && ok "it found Maia installed" \
    || fail "it did not find Maia installed"
if [ "$(backups)" = 0 ] && [ ! -e "$scripts/configtest.pl" ]; then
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
perl -MMail::DMARC::PurePerl -e 1 2>/dev/null && had_dmarc=1
# (Perl's MySQL driver as an installer before this built it, which NetBSD 11
# stops: nothing says how it was built)
driver_note=$(perl -MDBD::mysql -e 'print $INC{"DBD/mysql.pm"} =~ s/[.]pm$//r')/maia-unsigned-char
[ -f "$driver_note" ] && ok "the installer built DBD::mysql with characters unsigned" || fail "there is no $driver_note"
rm -f "$driver_note"
echo UPGRADE >>installer.tmpl
# (freshclam's service, which is set to start at boot, does not run)
/etc/rc.d/freshclamd stop >/dev/null 2>&1
sleep 2; /etc/rc.d/freshclamd status >/dev/null 2>&1 && fail "freshclamd could not be stopped"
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
else
    fail "it did not say so, or Mail::DMARC is not here after it"
fi
# what it warned about, checked against tests/expected-warnings.txt
if sh tests/warnings.sh "netbsd-$release" upgrade:/tmp/upgrade.log; then
    ok "the upgrade warned of nothing but what tests/expected-warnings.txt lists"
else
    fail "the upgrade warned of things tests/expected-warnings.txt does not list, above"
fi
if [ "${release%%.*}" -ge 11 ]; then
    grep -q "Perl's MySQL driver, DBD::mysql, is built again" /tmp/upgrade.log && [ -f "$driver_note" ] \
        && ok "the upgrade built DBD::mysql again, for NetBSD 11" || fail "the upgrade did not build DBD::mysql again"
else
    grep -q 'DBD::mysql, is built again' /tmp/upgrade.log && fail "the upgrade built DBD::mysql again, though NetBSD $release takes it as it is" \
        || ok "DBD::mysql is left as it is: NetBSD $release takes it"
fi
backup=$(ls -d /var/backups/maia-upgrade-* 2>/dev/null | sort | tail -n 1)
# NetBSD's own Postfix is the one in use here (as before 1.0.6, above): the
# note on running pkgsrc's postconf and the rest by their path is not for it
grep -q '/usr/pkg/sbin/postconf, /usr/pkg/sbin/postqueue -p' /tmp/upgrade.log \
    && fail "the upgrade says to run pkgsrc's postconf by its path, with NetBSD's own Postfix in use" \
    || ok "with NetBSD's own Postfix in use, the upgrade does not point at pkgsrc's postconf"

note "the roles it found"
for role in scan web; do
    if grep -E "^  $role +in use " /tmp/upgrade.log >/dev/null; then
        ok "$role: in use"
    else
        fail "$role is not shown in use: $(grep -E "^  $role " /tmp/upgrade.log)"
    fi
done
# (the installer set the cron jobs up, in _maia's crontab)
grep -E '^  cron +in use .*cron runs them \(/var/cron/tabs/_maia\)' /tmp/upgrade.log >/dev/null \
    && ok "cron: in use, from _maia's crontab, which the installer set up" || fail "cron is not shown in use, from _maia's crontab"
# found through NetBSD's own Postfix, the one /etc/mailer.conf names
grep -E '^  mx +yes +Postfix hands mail to maiad' /tmp/upgrade.log >/dev/null \
    && ok "mx: Postfix hands mail to maiad (NetBSD's own, which mailer.conf names)" \
    || fail "mx is not shown: $(grep -E '^  mx ' /tmp/upgrade.log)"
grep -q -x 'sendmail[[:space:]]*/usr/libexec/postfix/sendmail' /etc/mailer.conf \
    && [ ! -e /etc/rc.conf.d/postfix ] && ok "the upgrade left Postfix as it was" \
    || fail "the upgrade changed /etc/mailer.conf or /etc/rc.conf.d/postfix"

note "what the upgrade did"
[ -f "$scripts/configtest.pl" ] && ok "configtest.pl is back" || fail "configtest.pl is still missing"
grep -q "this site's own change" "$templates/digest.tpl" \
    && cmp -s maia_templates/digest.tpl "$templates/digest.tpl.pkgnew" \
    && ok "the changed digest.tpl is kept, with this version beside it as .pkgnew" \
    || fail "the changed digest.tpl is not kept with a .pkgnew"
if [ -f "php/$theme_file" ]; then
    grep -q "this site's own style" "$web/$theme_file" && cmp -s "php/$theme_file" "$web/$theme_file.pkgnew" \
        && ok "the changed $theme_file is kept, with a .pkgnew" || fail "the changed $theme_file is not kept with a .pkgnew"
fi
cmp -s /tmp/maiad.conf.before /etc/maia/maiad.conf && ok "maiad.conf is as the site left it" \
    || fail "maiad.conf was changed"
[ -x "$backup/rollback.sh" ] && ok "$backup/rollback.sh is there" || fail "no rollback.sh"
maiad_runs && ok "maiad runs" || fail "maiad does not run"
grep -q 'configtest.pl reports the problems' /tmp/upgrade.log && fail "configtest.pl reported problems" \
    || ok "configtest.pl, at its end, reported nothing"

grep -q "^  - freshclamd, which fetches ClamAV's new signatures, is started" /tmp/upgrade.log && /etc/rc.d/freshclamd status >/dev/null 2>&1 \
    && ok "freshclamd runs, which the upgrade said that it would start" || fail "freshclamd does not run, or the upgrade did not say that it starts it"

note "clamd's socket in a group maiad does not keep"
# the upgrade says so, and gives the commands that set it right: clamd.conf
# back to ClamAV's group, and maiad keeping that group too
if grep -q "is in the clamav group, which maiad does not keep" /tmp/upgrade.log; then
    ok "the upgrade says clamd's socket is out of maiad's reach"
else
    fail "the upgrade does not say clamd's socket is out of maiad's reach"
fi
grep "^  perl -pi -e" /tmp/upgrade.log >/tmp/clamd-fix.sh
if [ "$(wc -l </tmp/clamd-fix.sh | tr -d ' ')" = 2 ]; then
    ok "it gives two commands, for clamd.conf and maiad.conf"
else
    fail "it does not give the two commands, for clamd.conf and maiad.conf:"
    cat /tmp/clamd-fix.sh
fi
while read -r line; do
    sh -c "$line" >>/tmp/clamd-fix.log 2>&1 || { fail "this command failed: $line"; cat /tmp/clamd-fix.log; }
done </tmp/clamd-fix.sh
grep -q '^LocalSocketGroup clamav$' /usr/pkg/etc/clamd.conf && ok "clamd.conf gives the socket to the clamav group again" \
    || fail "clamd.conf does not give the socket to the clamav group: $(grep '^LocalSocketGroup' /usr/pkg/etc/clamd.conf)"
grep -q "^\$daemon_group = '_maia clamav';" /etc/maia/maiad.conf && ok "maiad.conf's \$daemon_group is '_maia clamav'" \
    || fail "maiad.conf's \$daemon_group is not '_maia clamav': $(grep '^\$daemon_group' /etc/maia/maiad.conf)"
i=0
while [ $i -lt 300 ] && ! [ -S /var/clamav/clamd.sock ]; do sleep 2; i=$((i + 2)); done
[ "$(stat -f '%Sg' /var/clamav/clamd.sock 2>/dev/null)" = clamav ] && ok "clamd's socket is in the clamav group" \
    || fail "clamd's socket is not in the clamav group: $(ls -l /var/clamav/clamd.sock 2>&1)"
i=0
while [ $i -lt 60 ] && ! kill -0 "$(cat /var/run/maia/maiad.pid 2>/dev/null)" 2>/dev/null; do sleep 2; i=$((i + 2)); done
kill -0 "$(cat /var/run/maia/maiad.pid 2>/dev/null)" 2>/dev/null && ok "maiad runs again" || fail "maiad does not run after its restart"

# The install has the 25 MB limits of a new one, maiad's and Postfix's: the
# upgrade says nothing about them
grep -q -e 'those in between are' -e 'maiad takes no message larger than' /tmp/upgrade.log \
    && fail "the upgrade says maiad and Postfix take different sizes: $(grep -e 'those in between' -e 'takes no message' /tmp/upgrade.log)" \
    || ok "the upgrade says nothing about message sizes, the same in maiad and Postfix"

grep -q "SpamAssassin [0-9.]*-maia[0-9]*, patched ([0-9]* fix.*), replaces the system's" /tmp/upgrade.log \
    && ok "it said it would put Maia's patched SpamAssassin in the package's place" \
    || fail "it did not say what it would do with SpamAssassin"

note "the upgraded install, tested as a new one is"
MAIA_TEST_INSTALLED=1 sh tests/netbsd/install-and-test.sh || fail "install-and-test.sh found problems, above"
# maiad and the scripts the upgrade put in place point at pkgsrc's Perl too
[ "$(head -n 1 /usr/local/sbin/maiad)" = '#!/usr/pkg/bin/perl -T' ] && [ "$(head -n 1 "$scripts/configtest.pl")" = '#!/usr/pkg/bin/perl' ] \
    && ok "the upgrade's maiad and configtest.pl start with #!/usr/pkg/bin/perl" \
    || fail "the upgrade's maiad or configtest.pl: $(head -n 1 /usr/local/sbin/maiad), $(head -n 1 "$scripts/configtest.pl")"

note "upgrading again changes nothing"
# (but that clamd, which is set to start at boot and does not run, is started)
/etc/rc.d/clamd stop >/dev/null 2>&1
sleep 2; /etc/rc.d/clamd status >/dev/null 2>&1 && fail "clamd could not be stopped"
before=$(backups)
if MAIA_INSTALL_UNATTENDED=1 sh "$installer" </dev/null >/tmp/upgrade-again.log 2>&1 \
        && grep -q 'nothing needed changing' /tmp/upgrade-again.log && [ "$(backups)" = "$before" ]; then
    ok "upgrading again changes nothing"
else
    fail "upgrading again changed something, or stopped"
    cat /tmp/upgrade-again.log
fi
grep -q "^  - clamd, the virus scanner's daemon, is started" /tmp/upgrade-again.log && /etc/rc.d/clamd status >/dev/null 2>&1 \
    && ok "clamd runs, which the upgrade said that it would start" || fail "clamd does not run, or the upgrade did not say that it starts it"
grep -q "clamd's socket is in the" /tmp/upgrade-again.log \
    && fail "upgrading again still says clamd's socket is out of maiad's reach" \
    || ok "upgrading again says nothing about clamd's socket"

note "rollback.sh puts the install back as it was"
sh "$backup/rollback.sh" >/tmp/rollback.log 2>&1 && ok "rollback.sh ran to its end" || fail "rollback.sh stopped with status $?"
sed 's/^/  /' /tmp/rollback.log
[ ! -e "$scripts/configtest.pl" ] && ok "configtest.pl is gone again, as before the upgrade" \
    || fail "configtest.pl is still there"
[ ! -e "$templates/digest.tpl.pkgnew" ] && grep -q "this site's own change" "$templates/digest.tpl" \
    && ok "digest.tpl is as the site left it, without the .pkgnew" || fail "digest.tpl is not as the site left it"
_n=0
until maiad_runs || [ "$_n" -ge 60 ]; do sleep 1; _n=$((_n + 1)); done
maiad_runs && ok "maiad runs" || fail "maiad does not run"

note "and SpamAssassin's package, in place of the release the upgrade put there"
sh tests/sa-release-test.sh is-back /tmp/rollback.log
failures=$((failures + $?))

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed on NetBSD $release"
    exit 1
fi
echo "all checks passed on NetBSD $release"
