#!/bin/sh
# spamassassin-package-back-test.sh LOG: after linux/scripts/
# spamassassin-package-back.sh has run (its output in LOG), the system's
# package of SpamAssassin is what this host has, and nothing is left of the
# release that was in its place. Run by upgrade-and-test.sh, after
# rollback.sh, and by install-and-test.sh with MAIA_TEST_SA=source.
log=$1
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }

if command -v dpkg-query >/dev/null 2>&1; then
    here=$(dpkg-query -W -f '${Status}\n' spamassassin 2>/dev/null | grep -c '^install ok installed')
    conf=/etc/spamassassin
else
    here=$(rpm -q spamassassin 2>/dev/null | grep -c '^spamassassin-[0-9]')
    conf=/etc/mail/spamassassin
fi
has=$(perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}' 2>/dev/null)
echo "SpamAssassin $has; the system's package installed: $here"
case "$has" in
'' | *" /usr/local/"*) fail "Perl does not find the package's SpamAssassin: $has" ;;
*) [ "$here" = 1 ] && [ -x /usr/bin/sa-update ] && [ -x /usr/bin/sa-learn ] \
    && ok "SpamAssassin is the system's package again" || fail "the system's package of SpamAssassin is not installed" ;;
esac
left=$(find /usr/local \( -ipath '*spamassassin*' -o -name 'sa-*' -o -name 'spam[cd]*' \) 2>/dev/null)
[ -z "$left" ] && ok "nothing of the release is left under /usr/local" || { fail "left under /usr/local:"; echo "$left" | head -n 15; }
[ ! -e /etc/maia/spamassassin-source ] && ok "its record, /etc/maia/spamassassin-source, is gone" || fail "/etc/maia/spamassassin-source is still there"
[ -f "$conf/local.cf" ] && [ -f "$conf/init.pre" ] && [ -f /etc/mail/spamassassin/clamav.cf ] && [ ! -e "$conf/v403.pre" ] \
    && ok "the settings folder is as the package has it, with Maia's files" \
    || { fail "the settings folder is not as expected:"; ls -la "$conf" /etc/mail 2>&1 | head -n 30; }
for f in /etc/maia/maia.conf /etc/maia.conf; do
    [ -f "$f" ] && [ ! -h "$f" ] || continue
    grep -q '/usr/local/bin/sa-learn' "$f" && fail "$f: $(grep sa_learn "$f")" || ok "$f does not name /usr/local/bin/sa-learn"
done
if crontab -u root -l 2>/dev/null | grep -q 'sa-update'; then
    crontab -u root -l | grep 'sa-update' | grep -v '^#'
    crontab -u root -l | grep -v '^#' | grep -q '/usr/local/bin/sa-update' \
        && fail "root's crontab still runs /usr/local/bin/sa-update" || ok "root's nightly sa-update is the package's"
fi
if /usr/bin/spamassassin --lint >/tmp/sa-back-lint.log 2>&1; then
    ok "spamassassin --lint has nothing to say, with the package's program"
else
    fail "spamassassin --lint, with the package's program:"; head -n 15 /tmp/sa-back-lint.log
fi
grep -q "SpamAssassin is the system's package again, ${has%% *};" "$log" && ok "it said so" || fail "it did not say so"
grep '^warning: \|^error: ' "$log" && fail "it warned, above" || ok "it warned of nothing"
[ "$failures" = 0 ]
