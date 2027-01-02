#!/bin/sh
# no-nightly.sh: keeps the system's own nightly, weekly and monthly jobs from
# running while a test runs: /etc/daily and its like on NetBSD and OpenBSD,
# periodic on FreeBSD. They mail what they have to say to root. A test that
# runs at that hour (04:15 UTC on NetBSD) found that mail in Postfix's queue,
# put off while the test had maiad stopped, and took it for a fault of Maia's.
#
# For a system that is thrown away afterwards, such as the virtual machines of
# the workflows. Run as root, first of all.
set -u
jobs='/etc/(daily|weekly|monthly)|periodic[[:space:]]+(daily|weekly|monthly)'
tmp=$(mktemp /tmp/no-nightly.XXXXXX) || exit 1
trap 'rm -f "$tmp"' EXIT

out() { sed -E "s;^([^#].*($jobs).*);# for the test: \\1;"; }
if [ -f /etc/crontab ] && grep -v '^#' /etc/crontab | grep -q -E "$jobs"; then
    out </etc/crontab >"$tmp" && cat "$tmp" >/etc/crontab || exit 1
    grep '^# for the test' /etc/crontab
fi
if crontab -l 2>/dev/null | grep -v '^#' | grep -q -E "$jobs"; then
    crontab -l | out >"$tmp" && crontab "$tmp" || exit 1
    crontab -l | grep '^# for the test'
fi
# one that has begun: NetBSD's cron makes up for one that the system was down
# for, within two hours
pkill -f "$jobs" && echo "stopped one that was running"
if grep -v '^#' /etc/crontab 2>/dev/null | grep -q -E "$jobs" || crontab -l 2>/dev/null | grep -v '^#' | grep -q -E "$jobs"; then
    echo "a nightly job of the system's is still set to run" >&2
    exit 1
fi
exit 0
