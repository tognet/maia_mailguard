#!/bin/sh
# sa-channels-test.sh: channels of rules for SpamAssassin (files/maia-sa-update,
# frontend/sa-channels.sh, docs/sa-channels.txt):
#
#   sh tests/sa-channels-test.sh [real] [present]
#
# What maia-sa-update does is tested with a stand-in for sa-update, in folders
# of the test's own; and what root's crontab gets, with a stand-in for
# crontab. With "real", KAM's channel is added to this host, which has Maia,
# with ./install --sa-add-channel=kam, and taken out again: its rules come
# from KAM's own servers. When those do not answer, that part is left out,
# and it says so. "present": the install was to have it already (SA_CHANNELS
# in installer.tmpl).
#
# For the install tests of every system: run as root, from the top of the
# source tree, once Maia is installed. It exits with the number of failures.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
os=$(uname | tr '[:upper:]' '[:lower:]')
[ "$os" = netbsd ] && PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
[ -d /usr/bin/vendor_perl ] && PATH=$PATH:/usr/bin/vendor_perl
export PATH

t=$(mktemp -d /tmp/sa-channels-test.XXXXXX) || exit 2
trap 'rm -rf "${t:?}"' EXIT

# ------------------------------------------------- with a stand-in
mkdir "$t/bin" "$t/conf" "$t/conf/maia-channels" "$t/rules"
version=$(perl -MMail::SpamAssassin -e 'print $Mail::SpamAssassin::VERSION')
cat >"$t/bin/sa-update" <<STUB
#!/bin/sh
# (t/own and t/kam: the status each channel's run is to have)
echo "\$*" >>"$t/calls"
channel=updates.spamassassin.org; which=own
while [ \$# -gt 0 ]; do case "\$1" in --channel) channel=\$2; which=kam; shift ;; esac; shift; done
st=\$(cat "$t/\$which")
name=\$(printf '%s' "\$channel" | tr -c 'A-Za-z0-9-' '_')
case "\$st" in
0) mkdir -p "$t/rules/$version/\$name"; : >"$t/rules/$version/\$name/rules.cf"; echo include >"$t/rules/$version/\$name.cf" ;;
4) mkdir -p "$t/rules/$version/\$name"; echo "channel '\$channel': no 'mirrors.\$channel' record found, channel failed" >&2 ;;
esac
exit "\$st"
STUB
chmod 755 "$t/bin/sa-update"
kam=kam_sa-channels_mcgrail_com
own=updates_spamassassin_org
run() {
    : >"$t/calls"
    MAIA_SA_CONF=$t/conf MAIA_SA_RULES=$t/rules MAIA_SA_PATH=$t/bin sh files/maia-sa-update "$@" >"$t/out" 2>"$t/err"
    status=$?
}
rule() { [ -f "$t/rules/$version/$1.cf" ] && [ -d "$t/rules/$version/$1" ]; }
said() { sed 's/^/  /' "$t/out" "$t/err"; }

if ! command -v gpg >/dev/null 2>&1 && ! command -v gpg2 >/dev/null 2>&1; then
    fail "gpg is not on this host: no channel's rules can be checked"
fi
sh files/maia-sa-update --check files/sa-channels/kam.conf | grep -q '^kam.sa-channels.mcgrail.com, signed with the key 21D97142272C9066FCAA792B4A156DA524C063D8$' \
    && ok "KAM's channel file has the key KAM signs with" || fail "KAM's channel file cannot be used"

echo 0 >"$t/own"; echo 0 >"$t/kam"
run
[ "$status" = 0 ] && rule "$own" && ! rule "$kam" && [ "$(wc -l <"$t/calls" | tr -d ' ')" = 1 ] && [ ! -s "$t/err" ] \
    && ok "with no channel added, SpamAssassin's own rules alone are updated" || { fail "with no channel (status $status):"; said; }
rm -rf "${t:?}/rules/$version"; cp files/sa-channels/kam.conf "$t/conf/maia-channels/"
echo 4 >"$t/own"
run
[ "$status" = 4 ] && [ ! -e "$t/rules/$version" ] && [ "$(wc -l <"$t/calls" | tr -d ' ')" = 1 ] && grep -q "wait until SpamAssassin's own rules" "$t/err" \
    && ok "without SpamAssassin's own rules, the channel waits, and no folder without rules is left" \
    || { fail "without SpamAssassin's own rules (status $status):"; said; ls -R "$t/rules"; }
echo 0 >"$t/own"
run
[ "$status" = 0 ] && rule "$own" && rule "$kam" && grep -q -- '--gpgkey 21D97142272C9066FCAA792B4A156DA524C063D8 --channel kam.sa-channels.mcgrail.com' "$t/calls" \
    && grep -q '/maia-channels/kam.conf kam.sa-channels.mcgrail.com$' "$t/rules/.maia-channels" && [ ! -s "$t/err" ] \
    && ok "then both have their rules, the channel's checked against its own key" || { fail "with KAM's channel (status $status):"; said; cat "$t/calls"; }
echo 1 >"$t/own"; echo 1 >"$t/kam"
run
[ "$status" = 1 ] && [ ! -s "$t/err" ] && ok "nothing new: status 1, and nothing for cron to mail" || { fail "with nothing new (status $status):"; said; }
echo 4 >"$t/kam"
run
[ "$status" = 4 ] && rule "$kam" && grep -q 'rules of kam.sa-channels.mcgrail.com could not be updated' "$t/err" && grep -q 'channel failed' "$t/err" \
    && ok "a channel that fails keeps its rules, and says why" || { fail "a channel that fails (status $status):"; said; }
echo 0 >"$t/own"
run
[ "$status" = 0 ] && ok "new rules beside one that fails: status 0, so that maiad is restarted" || { fail "new rules beside one that fails (status $status):"; said; }
echo 1 >"$t/own"; echo 1 >"$t/kam"
sed 's/^KEYID=.*/KEYID=DEADBEEF/' files/sa-channels/kam.conf >"$t/conf/maia-channels/kam.conf"
run
[ "$status" = 4 ] && rule "$kam" && [ "$(wc -l <"$t/calls" | tr -d ' ')" = 1 ] && grep -q 'not the one KEYID names' "$t/err" \
    && ok "a file whose key is not the one it names is not used" || { fail "a file with another key's ID (status $status):"; said; }
printf 'CHANNELURL=updates.spamassassin.org\nKEYID=24C063D8\n' >"$t/own.conf"
sh files/maia-sa-update --check "$t/own.conf" >"$t/out" 2>&1 && fail "SpamAssassin's own channel was taken as one to add" \
    || ok "SpamAssassin's own channel is refused as one to add"
printf 'CHANNELURL=../etc\nKEYID=24C063D8\n' >"$t/own.conf"
sh files/maia-sa-update --check "$t/own.conf" >"$t/out" 2>&1 && fail "a CHANNELURL that is no host's name was taken" \
    || ok "a CHANNELURL that is no host's name is refused"
rm -f "$t/conf/maia-channels/kam.conf"
run
[ "$status" = 0 ] && rule "$own" && ! rule "$kam" && [ ! -e "$t/rules/$version/$kam" ] && [ ! -e "$t/rules/.maia-channels" ] \
    && ok "a channel whose file is gone has its rules removed; SpamAssassin's own stay" || { fail "a channel whose file is gone (status $status):"; said; ls -R "$t/rules"; }

# root's crontab
(
    . "./$os/scripts/installer-lib.sh"
    . ./frontend/sa-channels.sh
    cron_values
    crontab() { case "$*" in "-u root -l") cat "$t/crontab" ;; *) cat "$3" >"$t/crontab" ;; esac; }
    same() { [ "$(cat "$t/crontab")" = "$1" ]; }
    here=$(PATH=$cron_path:$PATH command -v sa-update)
    printf '# sa-update, each night\n3 3 * * *	%s > /dev/null && restart\n5 5 * * * other\n' "$here" >"$t/crontab"
    was=$(cat "$t/crontab")
    sa_channels_cron on || exit 1
    same "$(printf '# sa-update, each night\n3 3 * * *	/usr/local/sbin/maia-sa-update > /dev/null && restart\n5 5 * * * other\n')" || exit 2
    sa_channels_cron on && sa_channels_cron off && same "$was" || exit 3
    printf '3 3 * * * sa-update && restart\n' >"$t/crontab"
    sa_channels_cron on && same '3 3 * * * /usr/local/sbin/maia-sa-update && restart' || exit 4
    printf '3 3 * * * sa-update --nogpg --channel own.example\n' >"$t/crontab"
    sa_channels_cron on && exit 5
    same '3 3 * * * sa-update --nogpg --channel own.example' || exit 6
)
status=$?
[ "$status" = 0 ] && ok "root's crontab runs maia-sa-update in place of sa-update, and sa-update again after; a line of the site's own with options is left" \
    || { fail "root's crontab is not changed as it should be (step $status):"; cat "$t/crontab"; }

# what updates the rules each night (frontend/sa-nightly.sh), looked for in a
# folder that stands for /, with a systemctl of the test's
mkdir -p "$t/root/etc/cron.d" "$t/root/etc/cron.daily" "$t/root/usr/bin" "$t/root/usr/local/etc/periodic/daily" "$t/root/usr/local/sbin"
for f in usr/bin/sa-update usr/local/sbin/maia-sa-update; do echo '#!/bin/sh' >"$t/root/$f"; chmod 755 "$t/root/$f"; done
cat >"$t/bin/systemctl" <<STUB
#!/bin/sh
case "\$*" in
"list-unit-files --type=timer"*) cat "$t/timers" ;;
"show -p Unit "*) echo "Unit=\${4%.timer}.service" ;;
"cat "*) cat "$t/\$2" ;;
esac
STUB
chmod 755 "$t/bin/systemctl"
: >"$t/timers"; : >"$t/crontab"
nightly() {
    (
        . "./$os/scripts/installer-lib.sh"
        PATH=$t/bin:$PATH MAIA_NIGHTLY_ROOT=$t/root
        . ./frontend/sa-nightly.sh
        crontab() { # -u root -l, or -u root FILE
            if [ "$3" = -l ]; then cat "$t/crontab"; else cat "$3" >"$t/crontab.new" && mv "$t/crontab.new" "$t/crontab"; fi
        }
        cron_values
        cron_path=$t/bin
        cron_restart="echo again >>'$t/restarts'"
        sa_package_has() { [ "$1" = "${theirs:-}" ]; }
        case "$1" in sa_*) "$@" ;; *) sa_nightly_by "$@" ;; esac
    )
}
by() { # by WHAT KIND WHERE...: that is what it has to say
    _what=$1 _kind=$2
    shift 2
    _is=$(nightly "$_kind" ${leaving:-})
    [ "$_is" = "$*" ] && ok "$_what: ${_is:-nothing}" || fail "$_what: '$_is', not '$*'"
}
by "nothing updates the rules" any
echo '#3 3 * * * /usr/bin/sa-update' >"$t/crontab"
by "a line that is commented out is none" any
echo '3 3 * * * /usr/bin/sa-update --channel own.example' >"$t/crontab"
by "a line in root's crontab" own "root's crontab"
echo '3 3 * * * /usr/local/sbin/maia-sa-update > /dev/null' >"$t/crontab"
by "Maia's own" maia "root's crontab"
by "which is not sa-update by itself" own
: >"$t/crontab"
printf '# sa-update\n10 4 * * * root /usr/bin/sa-update\n' >"$t/root/etc/cron.d/rules"
by "a file in /etc/cron.d" any "/etc/cron.d/rules"
printf '10 4 * * * root /usr/share/spamassassin/sa-update.cron\n' >"$t/root/etc/cron.d/rules"
by "one whose program is gone" any
rm -f "$t/root/etc/cron.d/rules"
printf '#!/bin/sh\nCRON=0\n[ -x /usr/bin/sa-update ] || exit 0\n' >"$t/root/etc/cron.daily/spamassassin"
chmod 755 "$t/root/etc/cron.daily/spamassassin"
by "Debian's daily script, which is off as it comes" any
mkdir -p "$t/root/etc/default"; echo CRON=1 >"$t/root/etc/default/spamassassin"
by "and with CRON=1" any "/etc/cron.daily/spamassassin"
leaving=leaving theirs=/etc/cron.daily/spamassassin
by "but not when it goes with its package" any
leaving='' theirs=''
rm -rf "$t/root/etc/cron.daily" "$t/root/etc/default"
printf '#!/bin/sh\n# daily_sa_enable="YES"\ncase "$daily_sa_enable" in [Yy]*) sa-update ;; esac\n' >"$t/root/usr/local/etc/periodic/daily/sa-utils"
chmod 755 "$t/root/usr/local/etc/periodic/daily/sa-utils"
by "FreeBSD's sa-utils" any "/usr/local/etc/periodic/daily/sa-utils"
echo 'daily_sa_enable="NO"' >"$t/root/etc/periodic.conf"
by "and with daily_sa_enable=NO" any
rm -f "$t/root/usr/local/etc/periodic/daily/sa-utils"
printf 'rules.timer enabled enabled\nother.timer enabled enabled\nthird.timer disabled enabled\n' >"$t/timers"
echo 'ExecStart=/usr/bin/sa-update' >"$t/third.service"
echo 'ExecStart=/usr/bin/true' >"$t/other.service"
echo 'ExecStart=-/usr/bin/sa-update -v' >"$t/rules.service"
by "a systemd timer that is on" any "the timer rules.timer"
printf '#!/bin/sh\nset -e\n/usr/local/sbin/maia-sa-update\n' >"$t/root/usr/bin/rules"
echo 'ExecStart=/usr/bin/rules now' >"$t/rules.service"
by "one that runs a script, which runs Maia's" maia "the timer rules.timer"
echo 'ExecStart=/usr/sbin/spamassassin-maint' >"$t/rules.service"
by "one whose program is gone" any
# (Fedora's and the RHEL family's: on as it comes, and it does not know maiad)
mkdir -p "$t/root/usr/share/spamassassin" "$t/root/etc/sysconfig"
cat >"$t/root/usr/share/spamassassin/sa-update.cron" <<'STUB'
#!/bin/bash
unset SAUPDATE
[ -f /etc/sysconfig/sa-update ] && . /etc/sysconfig/sa-update
for daemon in mimedefang spamd amavisd spampd; do
    /usr/bin/pgrep -f $daemon >& /dev/null
    [ $? -eq 0 ] && SAUPDATE=yes
done
[ -z "$SAUPDATE" ] && exit 0
/usr/bin/sa-update
STUB
echo '#SAUPDATE=yes' >"$t/root/etc/sysconfig/sa-update"
echo 'ExecStart=/usr/share/spamassassin/sa-update.cron' >"$t/rules.service"
by "the timer of Fedora and the RHEL family, whose script does nothing for maiad" any
printf '10 4 * * * root /usr/share/spamassassin/sa-update.cron\n' >"$t/root/etc/cron.d/rules"
by "nor when cron runs that script" any
rm -f "$t/root/etc/cron.d/rules"
echo 'SAUPDATE=yes' >"$t/root/etc/sysconfig/sa-update"
by "and with SAUPDATE=yes" own "the timer rules.timer"

# whether maiad is restarted for them there
by "which does not restart maiad" unread "the timer rules.timer"
printf 'ExecStart=/usr/bin/sa-update\nExecStartPost=/usr/bin/systemctl try-restart maiad\n' >"$t/rules.service"
by "but one whose service does" unread
: >"$t/timers"
echo '3 3 * * * /usr/bin/sa-update > /dev/null && service maiad restart' >"$t/crontab"
by "a line in root's crontab that restarts it" unread
printf '3 3 * * * /usr/bin/sa-update > /dev/null\n5 5 * * 0 service maiad restart\n' >"$t/crontab"
by "and one that does not" unread "root's crontab"
mkdir -p "$t/root/etc/cron.daily" "$t/root/etc/spamassassin/sa-update-hooks.d" "$t/root/usr/sbin"
: >"$t/crontab"
printf '#!/bin/sh\nexec /usr/sbin/spamassassin-maint\n' >"$t/root/etc/cron.daily/spamassassin"
printf '#!/bin/sh\nservice maiad restart\n' >"$t/root/etc/spamassassin/sa-update-hooks.d/maiad"
: >"$t/root/usr/sbin/spamassassin-maint"
chmod 755 "$t/root/etc/cron.daily/spamassassin" "$t/root/etc/spamassassin/sa-update-hooks.d/maiad"
by "Debian's, with a hook that does" unread
rm -f "$t/root/etc/spamassassin/sa-update-hooks.d/maiad"
by "and without one" unread "/etc/cron.daily/spamassassin"

# the line that restarts it then: added once, run, and taken out again
cat >"$t/bin/sa-update" <<STUB
#!/usr/bin/perl
my \$LOCAL_STATE_DIR = '$t/state';
STUB
chmod 755 "$t/bin/sa-update"
echo '1 1 * * * /usr/bin/true' >"$t/crontab"
nightly sa_reads_add >"$t/reads.log" 2>&1 && [ "$(grep -c '/\.maia-read' "$t/crontab")" = 1 ] && grep -q '^1 1 \* \* \* /usr/bin/true$' "$t/crontab" \
    && [ -z "$(nightly sa_reads_unread)" ] && ok "a line that restarts maiad for such a job's rules goes into root's crontab, and none is missed then" \
    || { fail "the line that restarts maiad:"; cat "$t/reads.log" "$t/crontab"; nightly sa_reads_unread; }
hourly() { # the line, run as cron does; then how often maiad was restarted
    sh -c "$(sed -n 's/^23 \* \* \* \*[[:space:]]*//p' "$t/crontab")" >"$t/hourly" 2>&1
    [ ! -s "$t/hourly" ] || { echo "it said:"; cat "$t/hourly"; }
    grep -c again "$t/restarts" 2>/dev/null
}
: >"$t/restarts"
a=$(hourly); mkdir -p "$t/state/4.000003"; b=$(hourly)
echo rules >"$t/state/4.000003/updates_spamassassin_org.cf"; c=$(hourly); d=$(hourly)
sleep 2; echo rules >"$t/state/4.000003/updates_spamassassin_org.cf"; e=$(hourly); g=$(hourly)
[ "$a $b $c $d $e $g" = "0 0 1 1 2 2" ] && ok "it restarts maiad when new rules came, once, and says nothing" \
    || fail "it restarted maiad $a, $b, then $c, $d, then $e, $g times, not 0, 0, 1, 1, 2, 2"
rm -f "$t/root/etc/cron.daily/spamassassin"
nightly sa_reads_off >/dev/null 2>&1
[ "$(cat "$t/crontab")" = '1 1 * * * /usr/bin/true' ] && ok "taken out again, the crontab is as it was" || { fail "the line taken out again:"; cat "$t/crontab"; }
rm -f "$t/bin/systemctl"

case " $* " in *" real "*) ;; *) exit "$failures" ;; esac

# maiad is restarted for new rules, and has to answer again: with stand-ins for
# maiad and for what restarts it
cat >"$t/maiad.pl" <<'STUB'
use strict; use warnings; use IO::Socket::INET;
my ($file, $port) = @ARGV;
my $l = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => $port || 0, Proto => 'tcp', ReuseAddr => 1) or die "$!\n";
open(my $f, '>', "$file.new") or die "$!\n"; print $f $l->sockport, " $$\n"; close $f; rename("$file.new", $file);
while (my $s = $l->accept) { print $s "220 a stand-in for maiad\r\n"; close $s }
STUB
cat >"$t/bin/fake-maiad" <<STUB
#!/bin/sh
case "\$1" in
status) [ -f "$t/maiad.runs" ] ;;
start) perl "$t/maiad.pl" "$t/maiad.runs" "\$(sed 's/ .*//' "$t/maiad.was" 2>/dev/null)" >/dev/null 2>&1 </dev/null &
    n=0; until [ -s "$t/maiad.runs" ] || [ "\$n" -ge 20 ]; do sleep 1; n=\$((n + 1)); done
    sed 's/^\([0-9]*\) .*/\\\$inet_socket_port = \1;/' "$t/maiad.runs" >"$t/maiad.conf" ;;
stop) kill "\$(sed 's/.* //' "$t/maiad.runs")"; mv "$t/maiad.runs" "$t/maiad.was" ;;
restart) sh "$t/bin/fake-maiad" stop; echo restart >>"$t/maiad.restarts"; [ -f "$t/maiad.breaks" ] && { : >"$t/maiad.runs"; exit 0; }; sh "$t/bin/fake-maiad" start ;;
esac
STUB
restarted() {
    (
        . "./$os/scripts/installer-lib.sh"
        . ./frontend/sa-channels.sh
        cron_restart="sh $t/bin/fake-maiad status > /dev/null 2>&1 && sh $t/bin/fake-maiad restart > /dev/null"
        maia_conf_dir() { echo "$t"; }
        MAIAD_WAIT=3
        sa_channels_restart
        echo "status $? down $sa_maiad_down"
    ) >"$t/restarted" 2>&1
}
printf '$inet_socket_port = [1, 2];\n$inet_socket_bind = "0.0.0.0"; # all\n' >"$t/maiad.conf"
[ "$(. ./frontend/maiad-answers.sh; maiad_address "$t/maiad.conf"; printf '# $inet_socket_port = 5;\n$inet_socket_bind = '"'10.0.0.7'"';\n' >"$t/maiad.conf"; maiad_address "$t/maiad.conf")" = "127.0.0.1 1
10.0.0.7 10024" ] && ok "maiad's address is taken from maiad.conf" || fail "maiad's address"
restarted
grep -q 'maiad does not run on this host now' "$t/restarted" && grep -q '^status 0 down 0$' "$t/restarted" && [ ! -e "$t/maiad.restarts" ] \
    && ok "a maiad that does not run is not started for new rules" || { fail "with no maiad:"; cat "$t/restarted"; }
sh "$t/bin/fake-maiad" start
restarted
grep -q 'maiad was restarted for the new rules, and answers' "$t/restarted" && grep -q '^status 0 down 0$' "$t/restarted" && [ "$(grep -c . "$t/maiad.restarts")" = 1 ] \
    && ok "one that runs is restarted, and said to answer once it does" || { fail "with maiad:"; cat "$t/restarted"; }
: >"$t/maiad.breaks"
restarted
grep -q 'does not answer at 127.0.0.1:[0-9]' "$t/restarted" && grep -q -E 'Start it: (service maiad start|(rcctl|systemctl) start maiad)$' "$t/restarted" && grep -q '^status 1 down 1$' "$t/restarted" \
    && ! grep -q 'and answers' "$t/restarted" && ok "one that does not come back is said to be down, with the command that starts it" || { fail "a maiad that does not come back:"; cat "$t/restarted"; }

# ------------------------------------------------- KAM's own, on this host
(
    . "./$os/scripts/installer-lib.sh"
    cron_values
    echo "sa_dir=$cron_sa"
) >"$t/values"
. "$t/values"
sa_update=$(PATH=/usr/local/bin:/usr/pkg/bin:$PATH command -v sa-update)
rules=$(sed -n "s/^my \$LOCAL_STATE_DIR *= *'\([^']*\)'.*/\1/p" "$sa_update" | head -n 1)/$version
maiad_runs() {
    _n=0
    while [ "$_n" -lt 60 ]; do
        "$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config | head -n 1)" \
            -c 'import socket; socket.create_connection(("127.0.0.1", 10024), 5).close()' 2>/dev/null && return 0
        sleep 2; _n=$((_n + 1))
    done
    return 1
}
have_kam() {
    [ -f "$rules/$kam.cf" ] && [ -f "$sa_dir/maia-channels/kam.conf" ] && [ -x /usr/local/sbin/maia-sa-update ] \
        && crontab -u root -l 2>/dev/null | grep -q '^3 3 \* \* \*[[:space:]]/usr/local/sbin/maia-sa-update > /dev/null'
}
no_answer() { grep -q -e 'could not be updated' -e 'did not answer' "$1"; }
add_kam() {
    sh ./install --sa-add-channel=kam </dev/null >"$t/add.log" 2>&1
    status=$?
    sed 's/^/  /' "$t/add.log"
}
echo "KAM's channel, on this host:"
case " $* " in
*" present "*)
    if have_kam; then ok "the install has KAM's rules, as installer.tmpl's SA_CHANNELS asks"
    elif [ -f "$sa_dir/maia-channels/kam.conf" ]; then echo "skip - KAM's servers did not answer during the install"
    else fail "the install has no KAM channel, though installer.tmpl has SA_CHANNELS=kam"; fi
    ;;
*)
    add_kam
    if [ "$status" = 0 ] && have_kam; then ok "./install --sa-add-channel=kam adds KAM's rules, and does no more"
    elif no_answer "$t/add.log"; then echo "skip - KAM's servers do not answer now"
    else fail "./install --sa-add-channel=kam (status $status)"; fi
    ;;
esac
if have_kam; then
    [ -f "$rules/$own.cf" ] && ok "SpamAssassin's own rules are there beside them" || fail "SpamAssassin's own rules are gone"
    if spamassassin --lint >"$t/lint" 2>&1 && [ ! -s "$t/lint" ]; then ok "spamassassin --lint has nothing to say"
    else fail "spamassassin --lint:"; head -n 10 "$t/lint"; fi
    maiad_runs && ok "maiad runs with them" || fail "maiad does not answer"
    case " $* " in *" present "*) ;; *)
        grep -q 'maiad was restarted for the new rules, and answers' "$t/add.log" && ok "and it was waited for" || fail "nothing says that maiad answers with them" ;;
    esac
fi
if have_kam; then
    # a host whose root's crontab has no line for the rules, and with a KAM.cf
    # of its own: added again, with no one to answer, and then with answers
    crontab -u root -l 2>/dev/null | grep -v -e 'sa-update' >"$t/without"
    crontab -u root "$t/without"
    echo "# a KAM.cf of the test's, fetched by hand once" >"$sa_dir/KAM.cf"
    printf 'n\n' | sh ./install --sa-add-channel=kam >"$t/again.log" 2>&1
    sed 's/^/  /' "$t/again.log"
    grep -q "Nothing on this host fetches new rules yet" "$t/again.log" && grep -q "Update SpamAssassin's rules each night" "$t/again.log" \
        && ! crontab -u root -l 2>/dev/null | grep -q 'sa-update' \
        && ok "without a line in root's crontab, it says so and asks; with no, none is added" \
        || { fail "without a line in root's crontab, answered with no:"; crontab -u root -l; }
    [ -f "$sa_dir/KAM.cf" ] && grep -q "KAM.cf is a file of this host's own" "$t/again.log" && ok "with no one to answer, the host's own KAM.cf stays, and is named" \
        || fail "the host's own KAM.cf was moved unasked, or is not named"
    printf '\n\n' | sh ./install --sa-add-channel=kam >"$t/again.log" 2>&1
    sed 's/^/  /' "$t/again.log"
    have_kam && ok "with Enter, which is yes, maia-sa-update has its line" || { fail "answered with Enter, there is no line:"; crontab -u root -l; }
    [ ! -e "$sa_dir/KAM.cf" ] && grep -q "of the test's" /var/backups/KAM.cf-* 2>/dev/null \
        && ok "and the host's own KAM.cf is moved to /var/backups" || fail "the host's own KAM.cf is not in /var/backups"
    rm -f /var/backups/KAM.cf-* "$sa_dir/KAM.cf"
    sh frontend/sa-nightly.sh >"$t/nightly.log" 2>&1 && grep -q "are updated already, by root's crontab" "$t/nightly.log" \
        && ok "frontend/sa-nightly.sh finds that line, and changes nothing" || { fail "frontend/sa-nightly.sh:"; cat "$t/nightly.log"; }

    # another job of this host's fetches them too, and does not know maiad
    mkdir -p /etc/cron.d
    echo "17 5 * * * root $sa_update" >/etc/cron.d/maia-test-rules
    crontab -u root -l >"$t/before"
    printf 'n\n' | sh ./install --sa-add-channel=kam >"$t/again.log" 2>&1
    sed 's/^/  /' "$t/again.log"
    crontab -u root -l >"$t/after"
    grep -q "are fetched here by /etc/cron.d/maia-test-rules" "$t/again.log" && cmp -s "$t/before" "$t/after" \
        && ok "another job that does not restart maiad is named; with no, nothing is added" || { fail "another job, answered with no:"; diff "$t/before" "$t/after"; }
    sh frontend/sa-nightly.sh >"$t/nightly.log" 2>&1
    line=$(crontab -u root -l | sed -n '/\.maia-read/s/^23 \* \* \* \*[[:space:]]*//p')
    [ -n "$line" ] && ok "frontend/sa-nightly.sh adds the line that restarts maiad then" || { fail "frontend/sa-nightly.sh, with another job:"; cat "$t/nightly.log"; }
    maiad_runs
    pid=$(cat /var/run/maia/maiad.pid 2>/dev/null)
    sh -c "$line" >"$t/hourly" 2>&1; maiad_runs; first=$(cat /var/run/maia/maiad.pid 2>/dev/null)
    sh -c "$line" >>"$t/hourly" 2>&1; maiad_runs; second=$(cat /var/run/maia/maiad.pid 2>/dev/null)
    [ -n "$pid" ] && [ -n "$first" ] && [ "$pid" != "$first" ] && [ "$first" = "$second" ] && [ ! -s "$t/hourly" ] \
        && ok "run as cron does, it restarts maiad for the rules that are here, and not again after that" \
        || { fail "that line: maiad was $pid, then $first, then $second"; cat "$t/hourly"; }
    rm -f /etc/cron.d/maia-test-rules
    crontab -u root "$t/before"
    maiad_runs && ok "maiad runs" || fail "maiad does not answer"
fi
if have_kam; then had_kam=1; else had_kam=0; fi
sh ./install --sa-remove-channel=kam </dev/null >"$t/remove.log" 2>&1
status=$?
cp "$t/remove.log" "$t/removed.log"
sed 's/^/  /' "$t/remove.log"
[ "$status" = 0 ] || no_answer "$t/remove.log" || fail "./install --sa-remove-channel=kam stopped with status $status"
[ ! -e "$rules/$kam.cf" ] && [ ! -e "$sa_dir/maia-channels" ] && [ ! -e /usr/local/sbin/maia-sa-update ] \
    && crontab -u root -l 2>/dev/null | grep -q '^3 3 \* \* \*[[:space:]][^ ]*/sa-update > /dev/null' \
    && ! crontab -u root -l 2>/dev/null | grep -q maia-sa-update \
    && ok "--sa-remove-channel=kam takes all of it out again" \
    || { fail "something of KAM's channel is left:"; ls -l "$sa_dir" "$rules" /usr/local/sbin; crontab -u root -l; }
sh ./install --sa-remove-channel=kam </dev/null >"$t/remove.log" 2>&1 && fail "a channel that is not here was removed" \
    || ok "a channel that is not here cannot be removed, and it says so"
[ "$had_kam" = 0 ] || grep -q 'maiad was restarted for the new rules, and answers' "$t/removed.log" \
    && ok "maiad was restarted without them, and answers" || fail "nothing says that maiad answers without them"
maiad_runs || fail "maiad does not answer afterwards"

exit "$failures"
