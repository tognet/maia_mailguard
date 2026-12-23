#!/bin/sh
# run.sh: the front-end tests on this system, and how Perl ends after Curses::UI
PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
uname -sr
echo "=== tests/front-end.sh"
MAIA_TEST_MENUS_INSTALL=1 sh tests/front-end.sh; echo "front-end.sh: status $?"
echo "=== how Perl ends after Curses::UI"
for how in plain clear stay undef; do
    rm -f /tmp/st /tmp/said
    "$python" tests/on-terminal.py "" "sh -c 'perl scratch/destroy.pl $how 2>/tmp/said; echo \"perl status \$?\" >/tmp/st; echo after-perl'; echo \"inner sh status \$?\" >>/tmp/st; echo after-sh" >/tmp/out 2>&1
    echo "--- $how: on-terminal status $?"
    cat /tmp/st 2>&1; cat /tmp/said 2>&1; tail -c 300 /tmp/out | cat -v; echo
    ls -l ./*.core /tmp/*.core 2>/dev/null
done
dmesg | tail -n 8
