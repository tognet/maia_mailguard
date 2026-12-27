#!/bin/sh
# What a system's own SpamAssassin package updates its rules by, and whether
# that does anything on a host whose scanner is maiad.
if command -v dnf >/dev/null; then dnf -y -q install spamassassin procps-ng >/dev/null 2>&1; list="rpm -ql spamassassin"
elif command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get -qq update >/dev/null; apt-get -y -qq install spamassassin procps >/dev/null 2>&1; list="dpkg -L spamassassin"
else pacman -Syu --noconfirm spamassassin procps-ng >/dev/null 2>&1; list="pacman -Qlq spamassassin"; fi
echo "## the package's jobs"
files=$($list | grep -E 'timer|cron|maint|sysconfig|preset|sa-update' | grep -v -E 'man/|/doc/')
for f in $files; do
    [ -f "$f" ] || continue
    ls -l "$f"
    case "$f" in */bin/sa-update | */sbin/sa-update | *vendor_perl/sa-update) continue ;; esac
    if head -n 1 "$f" | grep -q perl; then continue; fi
    sed 's/^/    | /' "$f"
done
echo "## switched on by itself?"
find /etc/systemd/system -name '*.timer' | grep -iE 'sa-|spam'
grep -rhiE 'sa-update|spamass' /usr/lib/systemd/system-preset /etc/systemd/system-preset 2>/dev/null
[ -d /usr/share/spamassassin ] || exit 0
script=$(for f in /usr/share/spamassassin/sa-update.cron /usr/sbin/spamassassin-maint; do [ -f "$f" ] && echo "$f"; done | head -n 1)
[ -n "$script" ] || exit 0
echo "## $script, with a sa-update that only says that it ran"
su=$(command -v sa-update); mv "$su" "$su.real"
printf '#!/bin/sh\necho "sa-update ran: $*" >>/tmp/ran\nexit 1\n' >"$su"; chmod 755 "$su"; chmod 1777 /tmp
printf '#!/usr/bin/perl\n$0 = $ARGV[0]; sleep 900;\n' >/tmp/pretend; 
for name in none "maiad (master)" "amavisd (master)"; do
    rm -f /tmp/ran; pid=
    if [ "$name" != none ]; then perl /tmp/pretend "$name" & pid=$!; sleep 1; ps -eo args | grep -E '^(maiad|amavisd)'; fi
    # (it may wait a random time first: sleep does nothing here)
    mkdir -p /tmp/bin; printf '#!/bin/sh\nexit 0\n' >/tmp/bin/sleep; chmod 755 /tmp/bin/sleep
    PATH=/tmp/bin:$PATH timeout 60 sh -x "$script" >/tmp/out 2>&1; echo "with $name running: status $?; $(cat /tmp/ran 2>/dev/null || echo 'sa-update did not run')"
    tail -n 12 /tmp/out | sed 's/^/    > /'
    [ -n "$pid" ] && kill "$pid"
done
