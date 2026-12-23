#!/bin/sh
# run.sh: reading one key at a time from a terminal, on this system
PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
uname -sr
cat >/tmp/k1.sh <<'K'
old=$(stty -g)
stty -echo -icanon min 1 time 0; echo "stty status $?"
stty -a >/tmp/modes 2>&1
echo ready
dd bs=1 count=1 2>/tmp/dderr >/tmp/byte; echo "dd status $?"
stty "$old"
od -An -tu1 /tmp/byte | cat -v; echo "od status $?"
od -An -tu1 /tmp/byte | tr -c -d 0-9; echo " <- through tr"
cat /tmp/dderr
grep -e 'min' -e lflags /tmp/modes
K
cat >/tmp/k2.sh <<'K'
old=$(stty -g)
stty -echo -icanon min 1 time 0
echo ready
n=$(dd bs=1 count=1 2>/dev/null | od -An -tu1 | tr -c -d 0-9)
m=$(dd bs=1 count=1 2>/dev/null | od -An -tu1 | tr -c -d 0-9)
stty "$old"
echo "in a command substitution: [$n] [$m]"
K
cat >/tmp/k3.sh <<'K'
f() { x=$(g) || { echo "g failed"; return 1; }; echo "g gave [$x]"; }
g() {
old=$(stty -g)
stty -echo -icanon min 1 time 0
echo ready >&2
n=$(dd bs=1 count=1 2>/dev/null | od -An -tu1 | tr -c -d 0-9)
stty "$old"
printf %s "$n"
}
f
K
for k in k1 k2 k3; do
    echo "=== $k"
    "$python" tests/on-terminal.py 'keys:p|q' "sh /tmp/$k.sh" | cat -v
done
echo "=== the question itself, traced"
cat >/tmp/ask.sh <<'K'
MAIA_INSTALL_PLAIN=1; export MAIA_INSTALL_PLAIN
. ./frontend/ui.sh
set -x
read_secret; echo "status $? answer [$_answer]"
K
"$python" tests/on-terminal.py 'keys:p|q|\r' "sh /tmp/ask.sh 2>&1" | cat -v
