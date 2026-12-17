#!/bin/sh
# Scratch: messages around maiad's effective size limit (max_allowed_packet
# less 1 KB), with Postfix and maiad allowing 50 MB
cd "$(dirname "$0")/../.." || exit 1
python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
# pkgsrc's Postfix, which the installer switched to (the base system's
# postconf comes first on the PATH)
sysctl -w kern.logsigexit=1
/usr/pkg/sbin/postconf -e message_size_limit=52428800 && /usr/pkg/sbin/postfix reload
/usr/pkg/sbin/postconf message_size_limit
mariadb maia -e "UPDATE maia_config SET size_limit = 50000000; SELECT size_limit, oversize_policy FROM maia_config;"
mariadb --batch -e "SHOW VARIABLES LIKE 'max_allowed_packet';"
/etc/rc.d/maiad stop; sleep 3; /etc/rc.d/maiad start; sleep 10
start=$(($(wc -l </var/log/maillog | tr -d ' ') + 1))
echo "=== root's login PATH, and the postconf it finds"
env -i HOME=/root USER=root sh -l -c 'echo "$PATH"; command -v postconf postqueue postfix'
grep -n PATH /root/.profile /etc/profile 2>/dev/null
"$python" tests/netbsd/lmtp-repro.py virus tester@mx.maia.test boundary
echo "=== quarantined: subject, size stored"
mariadb --batch maia -e "SELECT subject, size, LENGTH(contents) FROM maia_mail ORDER BY id DESC LIMIT 8;"
echo "=== maiad's processes"; ps -axo pid,ppid,rss,vsz,command | grep -e '[m]aiad'
echo "=== lost connections: $(tail -n +"$start" /var/log/maillog | grep -c 'lost connection with 127.0.0.1\[127.0.0.1\] while')"
echo "=== signals"; grep -i 'exited on signal' /var/log/messages | tail -n 10
echo "=== maiad's lines for these messages"
tail -n +"$start" /var/log/maillog | grep -E 'maiad\[' | grep -i -E 'TROUBLE|error|fail|gone away|Lost connection|packet|oversize|larger than|skipping|Passed|Blocked|Bounced|SPAM|CLEAN|INFECTED|WARNING|quarantin|insert' \
    | grep -v -e 'Size limit (50000000) > max_allowed_packet' -e 'extra modules loaded' | cut -c1-320 | tail -n 60
echo "=== the warning about the size limit appeared $(tail -n +"$start" /var/log/maillog | grep -c 'Size limit (50000000) > max_allowed_packet') times"
echo "=== MariaDB's error log"
for f in /var/mariadb/*.err /var/mysql/*.err /var/log/mysql*.log; do [ -f "$f" ] && tail -n 15 "$f"; done
exit 0
