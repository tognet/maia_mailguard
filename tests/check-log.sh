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
            # (no trouble, for all their words)
            print $at->($t), " mx maiad[7]: (00007-02) extra modules loaded: B/Hooks/EndOfScope.pm, Config/Tiny.pm, Fatal.pm, autodie/exception.pm\n",
                $at->($t), " mx maiad[7]: (00007-02) Passed CLEAN, <a\@example.com> -> <b\@example.net>, Subject: \"TROUBLE: your order FAILED\", 12 ms\n",
                $at->($t), " mx maiad[7]: (00007-02) SPAM-TAG, <fatal\@example.com> -> <b\@example.net>, No, score=1.2 tagged_above=-999\n" if $i % 100 == 0;
            print $at->($t), " mx maiad[7]: (00007-02) (!!)TROUBLE in check_mail: parts_decode FAILED: no space\n" if $bad && $i % int($n / $bad) == 0;
        }' "$1" "$2" >"$work/maillog"
}
says() { if grep -q -e "$1" "$work/out"; then ok "$2"; else fail "$2: $(cat "$work/out")"; fi; }

log 500 0; perl upgrade/check.pl log "$work/none" "$work/maillog" >"$work/out"
says "^ok maiad logged no trouble in the last day (515 lines, in $work/maillog)" "a day without trouble: the day before is not counted, nor the words of a subject, an address or a module's name"
log 500 3; perl upgrade/check.pl log "$work/maillog" >"$work/out"
says '^warn maiad logged trouble in the last day, 3 times, the last of them [0-9]* minutes ago (in ' "trouble is counted, with how long ago the last of it was"
says '^do 3 times, last at .*TROUBLE in check_mail: parts_decode FAILED: no space' "and shown once, with its last time"
# what maiad says of trouble, as syslogd -vv writes it on FreeBSD
for l in 'TROUBLE in check_mail: Take Action! FAILED: timed out' 'TROUBLE in process_request: Error writing a SMTP response to the socket: Broken pipe at (eval 131) line 835, <GEN38> line 699.' \
    'virus_scan TIMED OUT, deferring the message' 'WARN: all primary virus scanners failed, considering backups' "connect_to_sql: unable to connect to DSN 'DBI:mysql:maia': gone" \
    "Maia: [record_tests] Couldn't execute query: gone" 'SMTP shutdown: tempdir is to be PRESERVED: /var/amavisd/tmp' 'FAILED to notify recipients: 451'; do
    echo "$(date '+%b %e %H:%M:%S') <local3.err> mx3 maiad[50366]: (50366-08) $l" >"$work/maillog"
    perl upgrade/check.pl log "$work/maillog" >"$work/out"
    grep -q '^warn maiad logged trouble in the last day, once, 0 minutes ago' "$work/out" || { fail "not taken for trouble: $l"; cat "$work/out"; bad=1; }
done
[ -n "${bad:-}" ] || ok "maiad's words for trouble are known, of the message, its scanners and its database"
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
