#!/bin/sh
# from-today.sh OLD-TREE INSTALLER: a host that OLD-TREE's own installer sets
# up, with mailboxes; what ./install --check says of it; this tree's upgrade
# with nothing but UPGRADE; what --check says then, and mail through it.
set -u
old=$1; installer=$2; new=$(pwd); failures=0
ok() { echo "ok   - $*"; }; fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
case "$(uname -s)" in NetBSD) PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH ;; esac
bash=sh; case "$(uname -s)" in Linux) bash=bash ;; esac
echo "=== einheit's installer as it is today: $installer"
cd "$old" || exit 2
cat >installer.tmpl <<TMPL
HOST=mx
FQDN=mx.maia.test
DOMAIN=maia.test
DBSERVER=localhost
DBUSER=maia
DBNAME=maia
MAIAPASS=test-0123456789
WEBSRV=mx.maia.test
DB_INSTALL
MAILDOMAIN=maia.test
DELIVERY=local
TMPL
MAIA_INSTALL_UNATTENDED=1 $bash "installers/$installer.sh" </dev/null >/tmp/old-install.log 2>&1; status=$?
grep -i -e 'warning:' -e 'error:' /tmp/old-install.log | sort | uniq -c | head -20
[ "$status" = 0 ] && ok "it ran to its end" || { fail "it stopped with status $status"; tail -n 40 /tmp/old-install.log; exit 1; }
cd "$new" || exit 2
case "$(uname -s)" in
Linux) useradd -m tester ;;
FreeBSD) pw useradd tester -m ;;
*) useradd -m tester ;;
esac 2>&1
echo "=== --check on it, before the upgrade"
sh ./install --check --unattended </dev/null >/tmp/check-before.log 2>&1; echo "status $?"
sed -n '/^==> What wants/,$p' /tmp/check-before.log
echo "=== the upgrade"
echo UPGRADE >installer.tmpl
MAIA_INSTALL_UNATTENDED=1 sh ./install </dev/null >/tmp/upgrade.log 2>&1; status=$?
sed -n '/^What the upgrade does/,/^$/p; /^What will be done/,/^$/p' /tmp/upgrade.log | head -60
echo "--- its warnings"; grep -n -A3 -i -e 'warning:' -e 'error:' /tmp/upgrade.log | cut -c1-160 | head -60
echo "--- its end"; sed -n '/The upgrade is done/,$p' /tmp/upgrade.log | cut -c1-160
[ "$status" = 0 ] && ok "the upgrade ran to its end" || { fail "the upgrade stopped with status $status"; tail -n 60 /tmp/upgrade.log; }
conf=/etc/maia; [ ! -d /usr/local/etc/maia-mailguard ] || conf=/usr/local/etc/maia-mailguard
perl -MDBI -e 'our ($dsn, $username, $password); do $ARGV[0]; my $d = DBI->connect($dsn, $username, $password, { RaiseError => 1 });
    $d->do("UPDATE policy SET virus_lover = \x27N\x27, spam_lover = \x27N\x27, bypass_virus_checks = \x27N\x27, bypass_spam_checks = \x27N\x27, discard_viruses = \x27N\x27, discard_spam = \x27N\x27, spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5");' "$conf/maia.conf" && echo "filtering is on, as an administrator sets it"
echo "=== --check after it, with three messages"
sh ./install --check --unattended --mail=tester@maia.test </dev/null >/tmp/check-after.log 2>&1; status=$?
sed -n '/^==> Three messages/,/^$/p; /^==> What wants/,$p' /tmp/check-after.log
[ "$status" -le 1 ] && ok "--check finds no problem (status $status)" || { fail "--check has status $status"; cat /tmp/check-after.log; }
grep -q 'ok .*the clean message was scanned' /tmp/check-after.log && ok "the clean message went through" || fail "the clean message did not go through"
echo "=== upgrading again"
MAIA_INSTALL_UNATTENDED=1 sh ./install </dev/null >/tmp/upgrade2.log 2>&1; status=$?
grep -q 'nothing needed changing' /tmp/upgrade2.log && [ "$status" = 0 ] && ok "nothing needed changing" || { fail "the second upgrade (status $status):"; sed -n '/The upgrade is done/,$p' /tmp/upgrade2.log; }
echo "$failures check(s) failed"; exit "$failures"
