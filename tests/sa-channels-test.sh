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

case " $* " in *" real "*) ;; *) exit "$failures" ;; esac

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
fi
sh ./install --sa-remove-channel=kam </dev/null >"$t/remove.log" 2>&1
status=$?
sed 's/^/  /' "$t/remove.log"
[ "$status" = 0 ] || no_answer "$t/remove.log" || fail "./install --sa-remove-channel=kam stopped with status $status"
[ ! -e "$rules/$kam.cf" ] && [ ! -e "$sa_dir/maia-channels" ] && [ ! -e /usr/local/sbin/maia-sa-update ] \
    && crontab -u root -l 2>/dev/null | grep -q '^3 3 \* \* \*[[:space:]][^ ]*/sa-update > /dev/null' \
    && ! crontab -u root -l 2>/dev/null | grep -q maia-sa-update \
    && ok "--sa-remove-channel=kam takes all of it out again" \
    || { fail "something of KAM's channel is left:"; ls -l "$sa_dir" "$rules" /usr/local/sbin; crontab -u root -l; }
sh ./install --sa-remove-channel=kam </dev/null >"$t/remove.log" 2>&1 && fail "a channel that is not here was removed" \
    || ok "a channel that is not here cannot be removed, and it says so"
maiad_runs || fail "maiad does not answer afterwards"

exit "$failures"
