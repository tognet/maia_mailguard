#!/bin/sh
# check-log.sh: what ./install --check reads out of the mail log
# (upgrade/check.pl log): the trouble of the last day, however busy the day
# was. With logs that it makes itself: no Maia Mailguard is needed.
#
#   sh tests/check-log.sh
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/check-log.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' EXIT
# (a machine with systemd is asked for its journal first: this has none of
# maiad's lines, on a machine without Maia)
if [ -d /run/systemd/system ] && journalctl --no-pager -q --since '24 hours ago' 2>/dev/null | grep -q ' maiad\['; then
    echo "skip - maiad logs to this machine's journal"
    exit 0
fi
# log LINES TROUBLE: a day's log, after some lines of the day before
log() {
    perl -MPOSIX -e '
        my ($n, $bad) = @ARGV; my $now = time;
        my $at = sub { strftime("%b %e %H:%M:%S", localtime($_[0])) };
        print $at->($now - 100000), " mx maiad[7]: (00007-01) (!!)TROUBLE of the day before\n";
        for my $i (1 .. $n) {
            my $t = $now - 80000 + int($i * 79000 / $n);
            print $at->($t), " mx postfix/smtpd[9]: connect from unknown\n" if $i % 10 == 0;
            print $at->($t), " mx maiad[7]: (00007-", $i % 20, ") Passed CLEAN, <a\@example.com> -> <b\@example.net>, Message-ID: <$i\@example.com>, Hits: 0.1, 2310 ms\n";
            print $at->($t), " mx maiad[7]: (00007-02) (!!)TROUBLE in check_mail: parts_decode FAILED: no space\n" if $bad && $i % int($n / $bad) == 0;
        }' "$1" "$2" >"$work/maillog"
}
says() { if grep -q -e "$1" "$work/out"; then ok "$2"; else fail "$2: $(cat "$work/out")"; fi; }

log 500 0; perl upgrade/check.pl log "$work/none" "$work/maillog" >"$work/out"
says "^ok maiad logged no trouble in the last day (500 lines, in $work/maillog)" "a day without trouble, and the day before is not counted"
log 500 3; perl upgrade/check.pl log "$work/maillog" >"$work/out"
says '^warn maiad logged trouble in the last day, 3 times' "trouble is counted"
says '^do 3 times, last at .*TROUBLE in check_mail: parts_decode FAILED: no space' "and shown once, with its last time"
: >"$work/maillog"; perl upgrade/check.pl log "$work/maillog" >"$work/out"
says '^note maiad logged nothing in the last day' "a log with nothing of maiad's"
# a busy server's: with 150 MB of memory at most
log 300000 5
if ( ulimit -v 150000 2>/dev/null || ulimit -d 150000 2>/dev/null; perl upgrade/check.pl log "$work/maillog" ) >"$work/out" 2>&1; then
    says '^warn maiad logged trouble in the last day, 5 times' "a day of 300,000 lines takes little memory"
else
    fail "a day of 300,000 lines takes more than 150 MB of memory: $(head -n 2 "$work/out")"
fi
exit "$failures"
