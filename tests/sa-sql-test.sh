#!/bin/sh
# sa-sql-test.sh: a new install keeps SpamAssassin's Bayes data and its
# record of senders (TxRep) in Maia's database (frontend/sa-sql.sh,
# docs/bayes-txrep-sql.txt):
#
#   sh tests/sa-sql-test.sh INSTALL-LOG [scanned] [cron]
#
#   scanned  mail has gone through maiad here since the install: TxRep has
#            records of its senders
#   cron     this host runs the maintenance jobs: the one that removes what
#            is old is among them, and runs
#
# INSTALL-LOG is the installer's output, or "-" for none. For the install
# tests of every system, which run it as root, from the top of the source
# tree, once Maia is installed. It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }

log=${1:?usage: sh tests/sa-sql-test.sh INSTALL-LOG [scanned] [cron]}
shift
case " $* " in *" scanned "*) scanned=1 ;; *) scanned=0 ;; esac
case " $* " in *" cron "*) cron=1 ;; *) cron=0 ;; esac

os=$(uname | tr '[:upper:]' '[:lower:]')
(
    . "./$os/scripts/installer-lib.sh"
    cron_values
    echo "acct=$cron_account; scripts=$cron_scripts; path=$cron_path; sa_dir=$cron_sa"
) >/tmp/sa-sql-values
. /tmp/sa-sql-values
PATH=$path:$PATH; export PATH
conf=/etc/maia/maia.conf
[ "$os" = freebsd ] && conf=/usr/local/etc/maia-mailguard/maia.conf

# db SQL: one value, or the rows, from the database in maia.conf
db() {
    perl -MDBI -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my $dbh = DBI->connect($dsn, $username, $password, {RaiseError => 1, PrintError => 0});
        if ($ARGV[1] =~ /^\s*select/i) { print join("|", map { defined $_ ? $_ : "" } @$_), "\n" for @{$dbh->selectall_arrayref($ARGV[1])} }
        else { $dbh->do($ARGV[1]) }' "$conf" "$1" 2>&1
}
# (with the account's own home, as cron and maiad have it: su -m keeps root's)
home=$(perl -e 'print +(getpwnam($ARGV[0]))[7]' "$acct")
as_acct() {
    case "$os" in
    freebsd | netbsd) su -m "$acct" -c "HOME=$home; export HOME; $1" ;;
    *) su -s /bin/sh "$acct" -c "HOME=$home; export HOME; $1" ;;
    esac
}

echo "SpamAssassin $(perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version()')"
version=$(perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version()')
pg=$(perl -e 'our $dsn; do $ARGV[0]; print $dsn =~ /^dbi:pg:/i ? 1 : 0' "$conf")
# (4.0.0 saves nothing in PostgreSQL: the installer leaves TxRep off there)
txrep=1
[ "$version" = 4.0.0 ] && [ "$pg" = 1 ] && txrep=0

if [ "$log" != - ]; then
    grep -q "SpamAssassin keeps its Bayes data in Maia's database, under the name maia" "$log" \
        && ok "the installer set Bayes up in Maia's database, and tried it" \
        || { fail "the installer does not say that Bayes is in Maia's database:"; grep -i -A3 'bayes' "$log" | head -n 12; }
    if [ "$txrep" = 1 ]; then
        grep -q "SpamAssassin keeps its record of senders (TxRep) in Maia's database, under the name maia, and counts right" "$log" \
            && ok "and TxRep, which counts right with this SpamAssassin" \
            || { fail "the installer does not say that TxRep is in Maia's database and counts right:"; grep -i -A3 'txrep' "$log" | head -n 12; }
    fi
fi

group=$(id -gn "$acct")
files=10_maia_bayes.cf
[ "$txrep" = 1 ] && files="$files 10_maia_txrep.cf"
for f in $files; do
    got=$(ls -lL "$sa_dir/$f" 2>&1 | awk '{ print $1, $3 ":" $4 }' | sed 's/^\(..........\)[^ ]*/\1/')
    [ "$got" = "-rw-r----- root:$group" ] && ok "$sa_dir/$f, with the database's password, is for root and $acct alone" \
        || fail "$sa_dir/$f is '$got', not '-rw-r----- root:$group'"
done

# The test's own names are gone again
left=$(db "SELECT count(*) FROM bayes_vars WHERE username LIKE 'maia-installer-test%'")
[ "$txrep" = 1 ] && left=$left$(db "SELECT count(*) FROM txrep WHERE username LIKE 'maia-installer-test%'")
case "$left" in 0 | 00) ok "the installer's own tests left nothing in the database" ;; *) fail "the installer's tests left records in the database: $left" ;; esac

if [ "$txrep" = 1 ]; then
    if [ "$scanned" = 1 ]; then
        got=$(db "SELECT count(*), min(username), max(username), max(signedby), min(msgcount) FROM txrep WHERE ip <> 'signer'")
        case "$got" in
        "0|"* | *[!0-9a-z\|]*) fail "TxRep has no records of the mail that was scanned: $got" ;;
        *"|maia|maia||"[1-9]*) ok "TxRep has records of the senders of the mail that was scanned, all under one name, none kept by signer ($got)" ;;
        *) fail "TxRep's records are not as they should be: $got"; db "SELECT username, email, ip, signedby, msgcount, totscore FROM txrep" | head -n 20 ;;
        esac
    fi
    perl frontend/sa-sql.pl look --dir "$sa_dir" --account "$acct" >/tmp/sa-sql-look 2>&1
    grep -q '^counts=right$' /tmp/sa-sql-look && ok "as this host is set, TxRep counts right" \
        || { fail "TxRep does not count right as this host is set:"; cat /tmp/sa-sql-look; }
    perl frontend/sa-sql.pl look --dir "$sa_dir" --account "$acct" --no-count >/tmp/sa-sql-look 2>&1
    grep -q '^counts=not tried$' /tmp/sa-sql-look && grep -q '^rows=[0-9]' /tmp/sa-sql-look && grep -q '^wrong=0$' /tmp/sa-sql-look \
        && ok "with --no-count its records are looked at, and no more" || { fail "with --no-count:"; cat /tmp/sa-sql-look; }
    # (another session that holds the table: the test would wait for it. Once
    # more where it took longer: a virtual machine can stand still, and its
    # clock can be set, for half a minute meanwhile.)
    for try in 1 2; do
    perl -MDBI -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my $dbh = DBI->connect($dsn, $username, $password, {RaiseError => 1, PrintError => 0});
        # (MySQL and MariaDB: every row and the room between them, as Maia has
        # no right to lock a table there)
        $dbh->begin_work;
        if ($dsn =~ /^dbi:pg:/i) { $dbh->do("LOCK TABLE txrep IN ACCESS EXCLUSIVE MODE") }
        else { $dbh->selectall_arrayref("SELECT username FROM txrep FOR UPDATE") }
        open(my $f, ">", "/tmp/sa-sql-locked"); close($f); sleep 60' "$conf" >/tmp/sa-sql-holder 2>&1 &
    holder=$!
    n=0
    until [ -f /tmp/sa-sql-locked ] || [ "$n" -ge 20 ]; do sleep 1; n=$((n + 1)); done
    [ -f /tmp/sa-sql-locked ] || { fail "the table could not be locked for the test:"; head -n 3 /tmp/sa-sql-holder; }
    began=$(date +%s)
    perl frontend/sa-sql.pl look --dir "$sa_dir" --account "$acct" --limit 15 >/tmp/sa-sql-look 2>&1
    took=$(($(date +%s) - began))
    kill "$holder" 2>/dev/null
    wait "$holder" 2>/dev/null
    rm -f /tmp/sa-sql-locked
    [ "$took" -gt 25 ] && [ "$try" = 1 ] || break
    echo "it took $took seconds, by this machine's clock: once more"
    done
    grep -q '^late=15$' /tmp/sa-sql-look && grep -q '^txrep=unknown$' /tmp/sa-sql-look && [ "$took" -le 25 ] \
        && ok "with the table held by another session, it stops at its limit ($took seconds), and says so" \
        || { fail "with the table held by another session ($took seconds):"; cat /tmp/sa-sql-look; }
fi

# Learning, as process-quarantine.pl and the administrator do it
learn=$(perl -e 'our $sa_learn; do $ARGV[0]; print $sa_learn // "sa-learn"' "$conf")
msg=/tmp/sa-sql-message
{
    echo "Received: from mail.learn.example (mail.learn.example [192.0.2.9]) by here.example; $(date '+%a, %d %b %Y %H:%M:%S +0000')"
    echo "From: Test <test@learn.example>"
    echo "To: someone@example.net"
    echo "Subject: a message to learn"
    echo "Message-ID: <sa-sql-test-$$@learn.example>"
    echo "Date: $(date '+%a, %d %b %Y %H:%M:%S +0000')"
    echo
    echo "Remarkable wholesale carpets, delivered tomorrow, without any obligation."
} >"$msg"
chmod 644 "$msg"
before=$(db "SELECT sum(spam_count) FROM bayes_vars WHERE username = 'maia'"); before=${before:-0}
as_acct "PATH=$path; $learn --spam $msg" >/tmp/sa-sql-learn 2>&1
after=$(db "SELECT sum(spam_count) FROM bayes_vars WHERE username = 'maia'")
[ "${after:-0}" = $((before + 1)) ] && grep -q 'Learned tokens from 1 message' /tmp/sa-sql-learn \
    && ok "what $acct learns is in Maia's database ($before, then $after messages of spam)" \
    || { fail "a message learned as spam is not in the database ($before, then ${after:-nothing}):"; head -n 5 /tmp/sa-sql-learn; }
as_acct "PATH=$path; $learn --dump magic" 2>&1 | grep -q "[[:space:]]$after[[:space:]].*nspam" \
    && ok "sa-learn --dump magic reads it there" || { fail "sa-learn --dump magic:"; as_acct "PATH=$path; $learn --dump magic" 2>&1 | head -n 5; }
if [ "$txrep" = 1 ]; then
    got=$(db "SELECT msgcount, totscore FROM txrep WHERE email = 'test@learn.example' AND ip = 'none'")
    [ "$got" = "1|20" ] && ok "and TxRep knows its sender: 20 points for one message of spam" || fail "TxRep has '$got' for the sender of the message, not '1|20'"
fi
grep -v 'Learned tokens' /tmp/sa-sql-learn | grep -q . && { fail "sa-learn had more to say:"; grep -v 'Learned tokens' /tmp/sa-sql-learn | head -n 5; }
as_acct "PATH=$path; $learn --forget $msg" >/dev/null 2>&1
[ "$txrep" = 1 ] && db "DELETE FROM txrep WHERE email LIKE '%learn.example' OR email = '192.0.2.9'"
# Spam that came through two relays, and is learned as spam and then as ham:
# all of it is for the relay that its scan chose (one of the pin's fixes, which
# the system's package has not)
if [ "$txrep" = 1 ] && as_acct "PATH=$path; spamassassin -V" 2>/dev/null | grep -q 'version .*-maia'; then
    {
        echo "Received: from relay.learn.example (relay.learn.example [198.51.100.7]) by here.example; $(date '+%a, %d %b %Y %H:%M:%S +0000')"
        echo "Received: from origin.learn.example (origin.learn.example [203.0.113.9]) by relay.learn.example; $(date '+%a, %d %b %Y %H:%M:%S +0000')"
        sed -e 1d -e 's/test@learn/two@learn/' -e 's/sa-sql-test/sa-sql-two/' -e 's/carpets/rugs/' "$msg"
    } >"$msg-two"
    chmod 644 "$msg-two"
    as_acct "PATH=$path; spamassassin -L --cf='body MAIA_TWO /wholesale rugs/' --cf='score MAIA_TWO 12' <$msg-two" >/tmp/sa-sql-two 2>&1
    as_acct "PATH=$path; $learn --spam $msg-two; $learn --ham $msg-two" >>/tmp/sa-sql-two 2>&1
    got=$(db "SELECT ip, msgcount, round(totscore) FROM txrep WHERE email = 'two@learn.example' ORDER BY ip" | tr '\n' ' ')
    other=$(db "SELECT count(*) FROM txrep WHERE email = '203.0.113.9' OR ip LIKE '203.0%'")
    grep -q 'MAIA_TWO' /tmp/sa-sql-two && [ "$got" = "198.51|2|-20 none|2|-20 " ] && [ "$other" = 0 ] \
        && ok "spam of two relays, learned as spam and then as ham, is all for the relay that the scan chose" \
        || { fail "spam of two relays, learned as spam and then as ham: '$got', and $other records of the other relay"; tail -n 20 /tmp/sa-sql-two; db "SELECT email, ip, msgcount, totscore FROM txrep WHERE email LIKE '%learn.example' OR email LIKE '203.0%' OR email LIKE '198.51%'"; }
    as_acct "PATH=$path; $learn --forget $msg-two" >/dev/null 2>&1
    db "DELETE FROM txrep WHERE email LIKE '%learn.example' OR email IN ('198.51.100.7', '203.0.113.9')"
fi

# The nightly job
job="$scripts/maiadbtool.pl --expire-bayes --expire-txrep 120"
if [ "$cron" = 1 ]; then
    crontab -u "$acct" -l 2>/dev/null | grep -q "^13 4 \* \* \*[[:space:]]$job > /dev/null\$" \
        && ok "the crontab of $acct removes old Bayes data and senders each night" \
        || { fail "the crontab of $acct does not have $job:"; crontab -u "$acct" -l 2>&1 | head -n 20; }
    [ "$txrep" = 1 ] && db "INSERT INTO txrep (username, email, ip, signedby, msgcount, totscore, last_hit) VALUES ('maia', 'old.example', 'none', '', 1, 1, '2026-01-01 00:00:00')"
    if as_acct "PATH=$path; $job" >/tmp/sa-sql-expire 2>/tmp/sa-sql-expire.err && [ ! -s /tmp/sa-sql-expire.err ]; then
        ok "the job runs as $acct, as cron runs it, and has nothing to complain of"
    else
        fail "the nightly job:"; head -n 8 /tmp/sa-sql-expire /tmp/sa-sql-expire.err
    fi
    sed 's/^/  /' /tmp/sa-sql-expire | head -n 10
    [ "$txrep" = 0 ] || { [ "$(db "SELECT count(*) FROM txrep WHERE email = 'old.example'")" = 0 ] \
        && ok "a sender not seen for 120 days is gone" || fail "a sender not seen for 120 days is still there"; }
fi

# Set up once more (sh frontend/sa-sql.sh, by itself): the same files, under
# the same names, and what was there stays
rows=$(db "SELECT count(*) FROM bayes_token")
cat "$sa_dir"/10_maia_*.cf >/tmp/sa-sql-files
sh frontend/sa-sql.sh >/tmp/sa-sql-again 2>&1
status=$?
[ "$status" = 0 ] && ! grep -q -i -e '^warning' -e '^error' /tmp/sa-sql-again && cat "$sa_dir"/10_maia_*.cf | cmp -s - /tmp/sa-sql-files \
    && [ "$(db "SELECT count(*) FROM bayes_token")" = "$rows" ] \
    && ok "run by itself, frontend/sa-sql.sh does the same again, and loses nothing" \
    || { fail "frontend/sa-sql.sh, run by itself (status $status):"; cat /tmp/sa-sql-again; }
rm -f /tmp/sa-sql-files

exit $failures
