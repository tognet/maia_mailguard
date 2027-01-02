#!/bin/sh
# learning.sh: what process-quarantine.pl learns, and as what: mail that
# someone confirmed as they said, mail nobody has confirmed by its score, and
# nothing else; with a quarantine in databases of the test's own on this host's
# MySQL or MariaDB server and on its PostgreSQL server (tests/databases.sh).
#
#   MAIA_DB_TEST=1 sh tests/learning.sh
#
# SpamAssassin is a stand-in of the test's, which writes down what it is told
# to learn or report. Run as root (the script itself runs as nobody), from
# anywhere; needs Perl with DBD::mysql and DBD::Pg, and forks or threads. It
# exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
. tests/databases.sh
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/learning.XXXXXX) || exit 2
db_kind=mysql
trap 'db_close; rm -rf "$work"' EXIT
mkdir -p "$work/lib/Mail/SpamAssassin" "$work/run"

cat >"$work/lib/Mail/SpamAssassin.pm" <<'PM'
package Mail::SpamAssassin;
use strict; use warnings;
our $VERSION = '4.000003';
sub new { return bless { conf => {} }, shift }
sub told { open(my $f, '>>', "$ENV{LEARNING_TEST}/told") or die; print $f "$_[0]\n"; close $f }
sub subject { my ($mail) = @_; return $mail->{text} =~ /^Subject: (.*)$/m ? $1 : '?' }
sub learn { my ($self, $mail, $id, $isspam, $forget) = @_; told(subject($mail) . ' ' . ($isspam ? 'spam' : 'ham')); return bless {}, 'Mail::SpamAssassin::PerMsgLearner' }
sub report_as_spam { my ($self, $mail) = @_; told(subject($mail) . ' reported'); return 1 }
sub init_learner { } sub finish_learner { } sub rebuild_learner_caches { } sub finish { }
1;
PM
cat >"$work/lib/Mail/SpamAssassin/Message.pm" <<'PM'
package Mail::SpamAssassin::Message;
use strict; use warnings;
sub new { my ($class, $o) = @_; return bless { text => join('', @{$o->{message}}) }, $class }
sub finish { }
1;
PM
cat >"$work/lib/Mail/SpamAssassin/PerMsgLearner.pm" <<'PM'
package Mail::SpamAssassin::PerMsgLearner;
sub did_learn { return 1 } sub finish { }
1;
PM
for m in PerMsgStatus Reporter; do echo "package Mail::SpamAssassin::$m; 1;" >"$work/lib/Mail/SpamAssassin/$m.pm"; done
sed "s#/etc/maia/maia.conf#$work/maia.conf#" linux/maia_scripts/process-quarantine.pl >"$work/process-quarantine.pl"

# mail ID SCORE STATUS TYPE...: a message with that score (or NULL) and
# SpamAssassin's own learning at the scan (ham, spam or no), one recipient for
# each type; its subject names it
mail() {
    _id=$1 _score=$2 _st=$3
    shift 3
    _names=$(echo "$*" | tr -d ' ')
    db_do "INSERT INTO maia_mail (id, received_date, size, sender_email, envelope_to, subject, contents, score, autolearn_status)
        VALUES ($_id, '2026-12-27 21:29:49', 200, 'someone@example.net', 'someone@example.org', 'mail $_names $_score',
        'From: someone@example.net
Subject: $_names $_score

Hello
', $_score, '$_st')" || return 1
    _r=0
    for _t in "$@"; do
        _r=$((_r + 1))
        db_do "INSERT INTO maia_mail_recipients (mail_id, recipient_id, type, token) VALUES ($_id, $_r, '$_t', 'token-$_id-$_r')" || return 1
    done
}
# job SETTINGS [OPTION...]: the script, with these lines in its maia.conf;
# what SpamAssassin was told, in told
job() {
    cat >"$work/maia.conf" <<CONF
\$dsn = '$db_dsn'; \$username = '$db_user'; \$password = '$db_pass';
\$key_file = undef; \$pid_dir = '$work/run'; \$log_dir = 'console'; \$default_workers = 2;
$1
1;
CONF
    shift
    rm -f "$work/told"
    chmod -R a+rX "$work"; chmod 1777 "$work" "$work/run"
    su -s /bin/sh nobody -c "cd '$work' && LEARNING_TEST='$work' PERL5LIB='$work/lib' perl process-quarantine.pl $*" >"$work/out" 2>&1
    status=$?
    told=$(sort "$work/told" 2>/dev/null)
}
# expect WHAT LINE...: that, and no more, was learned and reported
expect() {
    _what=$1
    shift
    _want=$(if [ "$#" -gt 0 ]; then printf '%s\n' "$@"; fi | sort)
    if [ "$status" = 0 ] && [ "$told" = "$_want" ] && ! grep -q -i 'uninitialized\|error' "$work/out"; then ok "$db_kind: $_what"; else
        fail "$db_kind: $_what (status $status):"
        echo "$told" | sed 's/^/    told: /'; echo "$_want" | sed 's/^/    want: /'; cut -c1-200 "$work/out" | sed 's/^/    /'
    fi
}
# left: which messages still have a recipient, and as what
left() { db_get "SELECT mail_id, type FROM maia_mail_recipients ORDER BY mail_id, recipient_id" | tr -d '|' | tr '\n' ' '; }

# a quarantine with mail of every kind that scored 31.7, and that scored -8
quarantine() {
    db_do "DELETE FROM maia_mail_recipients; DELETE FROM maia_mail;"
    _i=0
    for _t in S H W L B F V; do
        _i=$((_i + 1)); mail "$_i" 31.7 no "$_t"
        _i=$((_i + 1)); mail "$_i" -8 no "$_t"
    done
    mail 20 31.7 no C; mail 21 31.7 no G; mail 22 -8 no C; mail 23 2.5 no G
    mail 24 2.5 no H; mail 25 9 no S; mail 26 NULL no V
    # one message, delivered to one recipient and held for another
    mail 30 20 no H S
    # and one that two of them confirmed, each as something else
    mail 31 20 no H G C
}

for kind in mysql pgsql; do
    db_open "$kind" || { fail "$kind: no database for the test"; continue; }

    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 1; $autolearn_ham_threshold = -3; $autolearn_spam_threshold = 15;'
    expect "above the threshold is spam and below the other ham, delivered or held, and nothing else goes by its score" \
        "S 31.7 spam" "H 31.7 spam" "S -8 ham" "H -8 ham" "C 31.7 spam" "G 31.7 ham" "C -8 spam" "G 2.5 ham" \
        "HS 20 spam" "HS 20 spam" "HGC 20 spam" "HGC 20 ham" "HGC 20 spam"
    [ "$(left)" = "5W 6W 7L 8L 9B 10B 11F 12F 13V 14V 24H 25S 26V " ] \
        && ok "$kind: whitelisted, blacklisted, banned, bad-header and virus mail stays where it is, and what is between the thresholds" \
        || fail "$kind: left in the quarantine: $(left)"
    [ "$(grep '^HGC' "$work/told" | tail -n 1)" = "HGC 20 spam" ] && ok "$kind: a confirmation is learned after what the score says, and that of spam last" \
        || fail "$kind: the last word on the message with two confirmations: $(grep '^HGC' "$work/told" | tr '\n' ',')"

    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 1; $autolearn_ham_threshold = undef; $autolearn_spam_threshold = undef;'
    expect "without thresholds, what was confirmed alone" \
        "C 31.7 spam" "G 31.7 ham" "C -8 spam" "G 2.5 ham" "HGC 20 ham" "HGC 20 spam"

    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 1; $autolearn_ham_threshold = -3; $autolearn_spam_threshold = 15;' --spam-only
    expect "--spam-only: spam, and no ham" "S 31.7 spam" "H 31.7 spam" "C 31.7 spam" "C -8 spam" "HS 20 spam" "HS 20 spam" "HGC 20 spam" "HGC 20 spam"

    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 1; $autolearn_ham_threshold = -3; $autolearn_spam_threshold = 15;' --ham-only
    expect "--ham-only: ham, and no spam" "S -8 ham" "H -8 ham" "G 31.7 ham" "G 2.5 ham" "HGC 20 ham"

    # reporting: spam that was held, above its own threshold; what was
    # delivered is learned, and not reported without a confirmation
    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 1; $report_options = 1; $autolearn_spam_threshold = 15; $autoreport_spam_threshold = 25;'
    expect "reports what was confirmed and what was held above that threshold, and nothing that was delivered" \
        "S 31.7 spam" "S 31.7 reported" "H 31.7 spam" "C 31.7 spam" "C 31.7 reported" "C -8 spam" "C -8 reported" "G 31.7 ham" "G 2.5 ham" \
        "HS 20 spam" "HS 20 spam" "HGC 20 spam" "HGC 20 ham" "HGC 20 spam" "HGC 20 reported"
    quarantine
    # shellcheck disable=SC2016
    job '$learning_options = 0; $report_options = 1; $autoreport_spam_threshold = 25;'
    expect "reporting alone" "S 31.7 reported" "C 31.7 reported" "C -8 reported" "HGC 20 reported"
    case " $(left)" in *" 3H "*) ok "$kind: and what was delivered stays" ;; *) fail "$kind: reporting alone took delivered mail away: $(left)" ;; esac

    # what SpamAssassin learned at the scan already is not learned twice
    db_do "DELETE FROM maia_mail_recipients; DELETE FROM maia_mail;"
    mail 1 31.7 spam H; mail 2 31.7 spam S; mail 3 -8 ham H; mail 4 31.7 spam G
    # shellcheck disable=SC2016
    job '$learning_options = 1; $autolearn_ham_threshold = -3; $autolearn_spam_threshold = 15;'
    expect "what the scan learned already is left as it is, delivered spam too, and only a confirmation changes it" "G 31.7 ham"
    db_close
done

echo
[ "$failures" = 0 ] && echo "all checks passed" || echo "$failures check(s) failed"
exit "$failures"
