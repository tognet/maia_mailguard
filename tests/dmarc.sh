#!/bin/sh
# dmarc.sh: SpamAssassin on this host, as the installer or the upgrade left
# it, checks mail against what the domain in its From: line says of mail that
# is not from there (DMARC):
#
#   sh tests/dmarc.sh ACCOUNT
#
# ACCOUNT is the one maiad runs as. SpamAssassin needs Perl's Mail::DMARC for
# it (frontend/mail-dmarc.sh), and without it leaves the check out and says
# so only when it is debugged: neither "spamassassin --lint" nor the mail log
# shows it. So four messages are scanned with the host's own settings and
# rules, each with a forged or a true sender, and the rule that has to match
# each is looked for. The domains are example.com and the like, and the name
# server that knows their DMARC and SPF records is one of the test's, on
# 127.0.0.1: nothing goes out to the Internet. Run as root, from anywhere. It
# exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
account=${1:?"usage: sh tests/dmarc.sh ACCOUNT"}
port=${DMARC_TEST_PORT:-10053}
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
PATH=/usr/local/bin:/usr/local/sbin:$PATH:/usr/pkg/bin:/usr/bin/vendor_perl
export PATH
work=$(mktemp -d /tmp/dmarc-test.XXXXXX) || exit 2
dns=
trap '[ -z "$dns" ] || kill "$dns" 2>/dev/null; rm -rf "$work"' EXIT
chmod 755 "$work"

# as COMMAND: run as maiad's account
as() {
    case "$(uname)" in
    FreeBSD | NetBSD) su -m "$account" -c "$1" ;;
    *) su -s /bin/sh "$account" -c "$1" ;;
    esac
}

has=$(cd / && as "PATH='$PATH' perl -MMail::DMARC::PurePerl -e 'print Mail::DMARC::PurePerl->VERSION'" 2>"$work/err")
if [ -n "$has" ]; then
    ok "$account's Perl loads Mail::DMARC $has"
else
    fail "$account's Perl does not load Mail::DMARC::PurePerl: $(head -n 1 "$work/err")"
fi

# (before 4.0.3 the plugin asks the system's name servers, whatever
# SpamAssassin is told to ask: the test's cannot stand in for them)
plugin=$(perl -MMail::SpamAssassin -e '($_ = $INC{"Mail/SpamAssassin.pm"}) =~ s/\.pm$/\/Plugin\/DMARC.pm/; print' 2>/dev/null)
if ! grep -q dmarc_timeout "$plugin" 2>/dev/null; then
    echo "skip - this SpamAssassin's DMARC check does not ask the name server it is told to: no mail is scanned"
    exit "$failures"
fi

# where SpamAssassin's settings are on this system
conf=
for _d in "${DMARC_TEST_CONF:-}" /usr/local/etc/mail/spamassassin /usr/pkg/etc/spamassassin /etc/mail/spamassassin /etc/spamassassin; do
    if [ -n "$_d" ] && [ -f "$_d/init.pre" ]; then conf=$_d; break; fi
done

# the name server: whose domain says what of mail that is not from there.
# Mail for all of them comes from 203.0.113.5, which only example.org's own
# SPF record names
cat >"$work/dns.pl" <<'PERL'
use strict; use warnings;
use IO::Socket::INET; use Net::DNS;
my %txt = (
  '_dmarc.example.com' => 'v=DMARC1; p=reject',     'example.com' => 'v=spf1 -all',
  '_dmarc.example.net' => 'v=DMARC1; p=quarantine', 'example.net' => 'v=spf1 -all',
  '_dmarc.example.edu' => 'v=DMARC1; p=none',       'example.edu' => 'v=spf1 -all',
  '_dmarc.example.org' => 'v=DMARC1; p=reject',     'example.org' => 'v=spf1 ip4:203.0.113.5 -all',
);
my $socket = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $ARGV[0], Proto => 'udp')
  or die "no name server on 127.0.0.1:$ARGV[0]: $@\n";
while (1) {
  my $peer = $socket->recv(my $data, 4096);
  next unless defined $peer;
  my $query = Net::DNS::Packet->new(\$data) or next;
  my ($question) = $query->question or next;
  my ($name, $type) = (lc $question->qname, $question->qtype);
  my $reply = $query->reply;
  $reply->header->aa(1);
  $reply->header->rcode($txt{$name} ? 'NOERROR' : 'NXDOMAIN');
  $reply->push(answer => Net::DNS::RR->new(name => $name, ttl => 60, type => 'TXT', txtdata => $txt{$name})) if $type eq 'TXT' && $txt{$name};
  $reply->push(answer => Net::DNS::RR->new("$name 60 A 203.0.113.80")) if $type eq 'A' && $txt{$name} && $name !~ /^_/;
  $socket->send($reply->data, 0, $peer);
}
PERL
perl "$work/dns.pl" "$port" >"$work/dns.log" 2>&1 &
dns=$!
_n=0
until perl -MNet::DNS -e 'exit !Net::DNS::Resolver->new(nameservers => ["127.0.0.1"], port => shift, udp_timeout => 1, retry => 1)->send("_dmarc.example.com", "TXT")' "$port" 2>/dev/null; do
    _n=$((_n + 1))
    if [ "$_n" -ge 20 ] || ! kill -0 "$dns" 2>/dev/null; then
        fail "the test's own name server does not answer: $(head -n 2 "$work/dns.log")"
        exit "$failures"
    fi
    sleep 1
done

# scan DOMAIN RULE WHAT [KAM-RULE SCORE]: a message that says it is from DOMAIN gets RULE, and
# no other of DMARC's results; and this one of the KAM rules, with that score
scan() {
    cat >"$work/mail" <<MAIL
Return-Path: <billing@$1>
Received: from mail.$1 (mail.$1 [203.0.113.5])
	by mx.maia.test (Postfix) with ESMTP id 4DmarcTest
	for <someone@maia.test>; $(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')
From: Billing <billing@$1>
To: someone@maia.test
Subject: Your invoice
Date: $(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')
Message-ID: <dmarc-test@$1>

The invoice for this month is in your account.
MAIL
    chmod 644 "$work/mail"
    # (nothing is learned from it, and no one else is asked about it)
    ( cd / && as "PATH='$PATH' spamassassin -D DMARC -t -x \
        --cf='dns_server 127.0.0.1:$port' --cf='dns_available yes' \
        --cf='use_bayes 0' --cf='use_razor2 0' --cf='use_pyzor 0' \
        --cf='ifplugin Mail::SpamAssassin::Plugin::TxRep' --cf='use_txrep 0' --cf='endif' \
        --cf='add_header all Rules _TESTSSCORES(,)_' <'$work/mail'" ) >"$work/out" 2>"$work/err"
    # (the header is folded: its lines are put together again)
    _rules=$(awk '/^X-Spam-Rules:/ { on = 1; print; next } on && /^[ \t]/ { print; next } { on = 0 }' "$work/out" | tr -d ' \t\n')
    _all=${_rules#*:}
    _dmarc=$(echo "$_all" | tr ',' '\n' | grep '^DMARC_' | tr '\n' ' ' | sed 's/ $//')
    _kam=$(echo "$_all" | tr ',' '\n' | grep -E '^KAM_DMARC_(REJECT|QUARANTINE)=' | tr '\n' ' ' | sed 's/ $//')
    if [ "${_dmarc%%=*}" = "$2" ] && [ "${_dmarc% *}" = "$_dmarc" ] && { [ -z "${4:-}" ] || [ "$_kam" = "$4=$5" ]; }; then
        ok "$3: $_dmarc${_kam:+ $_kam}"
    else
        fail "$3: $2${4:+ $4=$5} was expected, and it got ${_dmarc:-no DMARC rule}${_kam:+ $_kam} (all: ${_all:-none})"
        grep -v ' dbg: DMARC: using' "$work/err" | head -n 5
    fi
}
scan example.com DMARC_REJECT "forged mail of a domain that wants it rejected"
scan example.net DMARC_QUAR "forged mail of a domain that wants it quarantined"
scan example.edu DMARC_NONE "forged mail of a domain that asks for nothing"
scan example.org DMARC_PASS "mail that is from its domain"

# With the KAM rules: KAM's own, where this host has their channel; or else
# rules of those names, with KAM's scores, in a KAM.cf in the settings folder,
# as someone may have put one there. What counts are the scores in
# kam_maia_scores.cf, and those of the host's own in local.cf.
if [ -z "$conf" ]; then
    fail "SpamAssassin's settings folder was not found"
elif [ ! -f "$conf/kam_maia_scores.cf" ]; then
    fail "there is no kam_maia_scores.cf in $conf"
elif [ -e "$conf/KAM.cf" ]; then
    echo "skip - $conf has a KAM.cf of its own: the KAM rules' scores are not tried"
else
    put_back() { rm -f "$conf/KAM.cf"; if [ -f "$work/local.cf" ]; then cp -p "$work/local.cf" "$conf/local.cf"; else rm -f "$conf/local.cf"; fi; }
    [ ! -f "$conf/local.cf" ] || cp -p "$conf/local.cf" "$work/local.cf"
    trap 'put_back; [ -z "$dns" ] || kill "$dns" 2>/dev/null; rm -rf "$work"' EXIT
    if echo "$_all" | grep -q KAM_DMARC_STATUS; then
        echo "this host has KAM's own rules, from their channel"
    else
        cat >"$conf/KAM.cf" <<'KAM'
header KAM_DMARC_REJECT eval:check_dmarc_reject()
tflags KAM_DMARC_REJECT net
score  KAM_DMARC_REJECT 7.0
header KAM_DMARC_QUARANTINE eval:check_dmarc_quarantine()
tflags KAM_DMARC_QUARANTINE net
score  KAM_DMARC_QUARANTINE 4.0
KAM
        chmod 644 "$conf/KAM.cf"
    fi
    scan example.com DMARC_REJECT "with the KAM rules, mail to be rejected gets 2 points from them, not 7" KAM_DMARC_REJECT 2
    scan example.net DMARC_QUAR "and mail to be quarantined 1.5, not 4" KAM_DMARC_QUARANTINE 1.5
    echo 'score KAM_DMARC_REJECT 6.0' >>"$conf/local.cf"
    chmod 644 "$conf/local.cf"
    scan example.com DMARC_REJECT "a score in local.cf counts before Maia's" KAM_DMARC_REJECT 6
    put_back
fi
# (from 2.x on, Mail::DMARC warns of a missing settings file each time:
# mail_dmarc_settings)
if grep -q 'mail-dmarc.ini' "$work/err"; then
    fail "Mail::DMARC complains: $(grep -m 1 'mail-dmarc.ini' "$work/err")"
else
    ok "Mail::DMARC does not complain of its settings file"
fi
if grep -v ' dbg: ' "$work/err" >"$work/said"; then
    echo "SpamAssassin had this to say meanwhile:"
    sed 's/^/  /' "$work/said" | cut -c1-200 | sort -u | head -n 5
fi
exit "$failures"
