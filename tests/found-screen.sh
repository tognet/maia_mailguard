#!/bin/sh
# found-screen.sh: on a host that has Maia Mailguard, what the installer
# shows someone at a terminal before it does anything (frontend/found.sh):
# the five parts as upgrade/maia-upgrade.sh --show-roles finds them, and the four
# answers. Asked as plain text, with the answers on standard input. It
# changes nothing: the answer given to the installer itself is "leave".
#
# As root, from the top of the source tree, on a host where the scanner and
# the web interface are in use and the database is local (the upgrade tests'):
#
#   sh tests/found-screen.sh installers/NAME.sh
installer=${1:?usage: sh tests/found-screen.sh installers/NAME.sh}
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
backups() { ls -d /var/backups/maia-upgrade-* 2>/dev/null | wc -l | tr -d ' '; }
case "$(head -n 1 "$installer")" in *bash*) run=bash ;; *) run=sh ;; esac
before=$(backups)
cp installer.tmpl /tmp/found-installer.tmpl 2>/dev/null || : >/tmp/found-installer.tmpl

# 1. the parts, as found
sh upgrade/maia-upgrade.sh --show-roles >/tmp/what.out 2>/tmp/what.err
status=$?
cat /tmp/what.out
rows=$(grep -c -e '^  mail server (mx)  *[a-z]' -e '^  scanner (scan)  *[a-z]' -e '^  web interface  *[a-z]' \
    -e '^  database  *[a-z]' -e '^  maintenance (cron)  *[a-z]' /tmp/what.out)
if [ "$status" = 0 ] && [ "$rows" = 5 ]; then
    ok "maia-upgrade.sh --show-roles lists the five parts, and nothing else is asked or said"
else
    fail "maia-upgrade.sh --show-roles (status $status) lists $rows of the five parts"
    cat /tmp/what.err
fi
grep -q '^  scanner (scan)  *in use' /tmp/what.out && grep -q '^  web interface  *in use' /tmp/what.out \
    && ok "the scanner and the web interface are in use" || fail "the scanner and the web interface are not shown in use"
grep -q '^  database  *here: ' /tmp/what.out && ok "the database is here" || fail "the database is not shown here"
if grep -q dormant /tmp/what.out; then
    grep -q '^  (dormant: ' /tmp/what.out && ok "a dormant part is explained" || fail "a dormant part is not explained"
fi
# (./install --show-roles is the same list, under a line that says what it
# is; --showroles too, and an installer run by itself)
for how in "sh ./install --show-roles" "sh ./install --showroles" "$run $installer --show-roles"; do
    $how >/tmp/roles.out 2>&1
    status=$?
    [ "$status" = 0 ] && grep -q '^The roles found on this host:' /tmp/roles.out \
        && [ "$(grep -c -f /tmp/what.out -x -F /tmp/roles.out)" -ge 5 ] && ! grep -q '==>' /tmp/roles.out \
        && ok "$how shows them, and no more" \
        || { fail "$how (status $status):"; cat /tmp/roles.out; }
done

# 2. the four answers; Enter alone is the first; another word is asked
#    again, and the end of the answers leaves
answer_is() {
    got=$(printf '%s\n' "$1" | MAIA_INSTALL_PLAIN=1 sh frontend/found.sh 2>/tmp/found.err)
    status=$?
    if [ "$got" = "$2" ] && [ "$status" = "$3" ]; then
        ok "answer '$1': '$got', status $status"
    else
        fail "answer '$1': '$got', status $status; '$2', status $3 was expected"
        cat /tmp/found.err
    fi
}
answer_is 1 upgrade 0
answer_is 2 check 0
answer_is 3 rescue 0
answer_is "" upgrade 0
answer_is nonsense "" 1
answer_is 4 "" 1
grep -q 'This is what was found here' /tmp/found.err && grep -q 'scanner (scan)' /tmp/found.err \
    && ok "the question shows what was found" || fail "the question does not show what was found"

# 3. the installer itself, answered with "leave"
printf '4\n' | MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 "$run" "$installer" >/tmp/found-leave.log 2>&1
status=$?
grep -e 'Looking at' -e 'on this host already' -e 'was left' -e 'error:' -e 'warning:' /tmp/found-leave.log
if [ "$status" != 0 ] && grep -q 'nothing was installed, and nothing changed' /tmp/found-leave.log \
    && ! grep -q -e 'What this host does' -e 'Installing' /tmp/found-leave.log; then
    ok "the installer, answered with leave, stops before the upgrade (status $status)"
else
    fail "the installer, answered with leave, did not stop there (status $status)"
    tail -n 20 /tmp/found-leave.log
fi
grep -q 'Looking at what is on this host already' /tmp/found-leave.log \
    && ok "it says what it is doing before it looks" || fail "it does not say what it is doing before it looks"
cmp -s installer.tmpl /tmp/found-installer.tmpl 2>/dev/null || [ ! -e installer.tmpl ] && same=1 || same=0
if [ "$(backups)" = "$before" ] && [ "$same" = 1 ]; then
    ok "nothing was changed: no backup folder was made, and installer.tmpl is as it was"
else
    fail "something was changed"
fi

# 4. answered with "check": the report (upgrade/check.sh), and no more
printf '2\n\n' | MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 "$run" "$installer" >/tmp/found-check.log 2>&1
status=$?
if [ "$status" -le 2 ] && grep -q '^Maia Mailguard on .* looked over on ' /tmp/found-check.log && grep -q "^==> Maia's files" /tmp/found-check.log \
    && ! grep -q -e 'What the upgrade does' -e 'Installing' /tmp/found-check.log && [ "$(backups)" = "$before" ]; then
    ok "answered with check, it looks over what is here, and changes nothing (status $status)"
else
    fail "answered with check (status $status):"
    tail -n 30 /tmp/found-check.log
fi
exit $failed
