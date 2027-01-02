#!/bin/sh
# digest.sh: the quarantine digest that send-quarantine-digests.pl mails with
# the templates in maia_templates, from a quarantine in databases of the test's
# own on this host's MySQL or MariaDB server and on its PostgreSQL server
# (tests/databases.sh), to a mail server of the test's (tests/smtp-sink.py).
#
#   MAIA_DB_TEST=1 sh tests/digest.sh
#
# What is in each mail is checked by tests/digest-mail.py. Run as root (the
# script itself runs as nobody), from anywhere; needs Python, and Perl with
# DBD::mysql, DBD::Pg, Template and Data::UUID. MAIA_TEST_KEEP=FOLDER keeps the
# mails there, to look at. It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
. tests/databases.sh
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/digest.XXXXXX) || exit 2
db_kind=mysql; sink=""
trap 'db_close; [ -z "$sink" ] || kill "$sink"; rm -rf "${work:?}"' EXIT
mkdir -p "$work/run" "$work/mail"
port=${MAIA_TEST_SINK_PORT:-10925}
python3 tests/smtp-sink.py "$port" "$work/mail" & sink=$!
sed "s#/etc/maia/maia.conf#$work/maia.conf#" linux/maia_scripts/send-quarantine-digests.pl >"$work/send-quarantine-digests.pl"

address() { db_do "INSERT INTO users (id, priority, policy_id, email, maia_user_id, maia_domain_id) VALUES ($1, 7, 1, '$2', $1, 0)"; }
account() { address "$1" "$2"; db_do "INSERT INTO maia_users (id, user_name, primary_email_id, quarantine_digest_interval) VALUES ($1, '$2', $1, $3)"; }
# mail ID SCORE TIME SENDER SUBJECT USER TYPE: a message for that user (its
# token is as long as maiad's: PostgreSQL fills up a shorter one with spaces)
mail() {
    db_do "INSERT INTO maia_mail (id, received_date, size, sender_email, envelope_to, subject, contents, score) VALUES ($1, '$3', 200, '$4', 'x@example.org', '$5', 'x', $2);
        INSERT INTO maia_mail_recipients (mail_id, recipient_id, type, token) VALUES ($1, $6, '$7', '$(printf 'token%059d' "$1")')"
}
# digests [LINES]: every digest that is due, with these lines in maia.conf
digests() {
    db_do "UPDATE maia_users SET last_digest_sent = NULL"
    rm -f "$work/mail"/*
    cat >"$work/maia.conf" <<CONF
\$dsn = '$db_dsn'; \$username = '$db_user'; \$password = '$db_pass';
\$pid_dir = '$work/run'; \$template_dir = '$work/templates'; \$base_url = 'https://mail.example.org/maia';
${1:-}
1;
CONF
    chmod -R a+rX "$work"; chmod 1777 "$work" "$work/run"
    su -s /bin/sh nobody -c "cd '$work' && perl -w send-quarantine-digests.pl" >"$work/out" 2>&1
    status=$?
    # (what Perl warns of in the script itself was there before, and is no matter
    # of this test; an undefined value is)
    if [ "$status" != 0 ] || grep -i 'uninitialized\|error' "$work/out"; then
        fail "$db_kind: the script ended with $status:"; cut -c1-200 "$work/out" | sed 's/^/    /'
    fi
}
# look WHAT TO KEY=VALUE...: the one digest for TO, by digest-mail.py
look() {
    _what=$1 _to=$2
    shift 2
    _f=$(grep -l "^X-Sink-Rcpt: $_to" "$work/mail"/*.eml 2>/dev/null)
    if [ "$(printf '%s\n' "$_f" | grep -c .)" != 1 ]; then fail "$db_kind: $_what: not one mail for $_to: $_f"; cut -c1-200 "$work/out"; return; fi
    [ -z "${MAIA_TEST_KEEP:-}" ] || { mkdir -p "$MAIA_TEST_KEEP"; cp "$_f" "$MAIA_TEST_KEEP/$db_kind-$(echo "$_what" | tr -c 'a-z0-9\n' '-').eml"; }
    if python3 tests/digest-mail.py "$_f" "$@" >"$work/said" 2>&1; then ok "$db_kind: $_what"; else fail "$db_kind: $_what:"; sed 's/^/    /' "$work/said"; fi
}

for kind in mysql pgsql; do
    db_open "$kind" || { fail "$kind: no database for the test"; continue; }
    db_do "UPDATE maia_config SET admin_email = 'postmaster@example.org', smtp_server = '127.0.0.1', smtp_port = $port, expiry_period = 30 WHERE id = 0"
    account 11 anna@example.org 60
    account 12 ben@example.org 60
    account 13 cleo@example.org 60
    account 14 dora@example.org 0
    account 15 @example.net 60
    mail 101 12 "2027-01-01 16:12:09" billing@pay-fast.example "Act <b>now</b> & win \"more\"" 11 S
    mail 102 6.3 "2027-01-01 11:40:00" deals@watches.example "Café für dich" 11 S
    mail 103 NULL "2027-01-01 09:02:11" scanner@office.example "Scanned document" 11 V
    mail 104 1 "2026-12-31 22:10:00" bob@example.com "Holiday photos" 11 F
    mail 105 1 "2026-12-31 20:10:00" "" "" 11 B
    mail 106 -1.9 "2027-01-01 15:30:22" carla@example.com "Minutes of the meeting" 11 H
    mail 107 0.3 "2027-01-01 12:05:43" dan@example.com "Re: Lunch?" 11 H
    mail 108 2.1 "2027-01-01 08:15:10" tracking@parcels.example "Your parcel" 12 H
    mail 109 NULL "2027-01-01 08:16:10" scanner@office.example "Another document" 15 V
    mail 110 9 "2027-01-01 08:17:10" deals@watches.example "For Dora" 14 S
    db_do "INSERT INTO maia_domains (id, domain) VALUES (9, '@example.net'); INSERT INTO maia_domain_admins (domain_id, admin_id) VALUES (9, 13)"
    rm -rf "$work/templates"; cp -R maia_templates "$work/templates"

    digests
    look "a digest with mail of every kind: what was held first, and its links" anna@example.org user=11 summary="5 messages held, 2 delivered" \
        list="spam|Held as spam" item="102|Café für dich|deals@watches.example|2027-01-01 11:40|6.3" item="101|Act <b>now</b> & win \"more\"|billing@pay-fast.example|2027-01-01 16:12|12.0" \
        list="virus|Held for a virus" item="103|Scanned document|scanner@office.example|2027-01-01 09:02|" \
        list="attachment|Held for a banned attachment" item="104|Holiday photos|bob@example.com|2026-12-31 22:10|" \
        list="header|Held for invalid headers" item="105|(no subject)|(no sender)|2026-12-31 20:10|" \
        list="ham|Delivered to you" item="107|Re: Lunch?|dan@example.com|2027-01-01 12:05|0.3" item="106|Minutes of the meeting|carla@example.com|2027-01-01 15:30|-1.9"
    look "one with a single delivered message" ben@example.org user=12 summary="1 message delivered" \
        list="ham|Delivered to you" item="108|Your parcel|tracking@parcels.example|2027-01-01 08:15|2.1"
    look "a domain's, to its administrator" cleo@example.org user=13 euid=15 for="Domain Account <@example.net>" summary="1 message held" \
        list="virus|Held for a virus" item="109|Another document|scanner@office.example|2027-01-01 08:16|"
    [ "$(ls "$work/mail" | wc -l)" -eq 3 ] && ok "$kind: and none for who wants none" || fail "$kind: $(grep -h '^X-Sink-Rcpt' "$work/mail"/* | tr '\n' ' ')"

    # a site's own headings and order, and no plain-text template
    rm -f "$work/templates/digest-text.tpl"
    # shellcheck disable=SC2016
    digests '$titles = { ham => "Delivered & done", spam => "Junk <mail>" }; @report_order = ("ham", "spam");'
    look "a site's own headings and order, in HTML alone" anna@example.org html=only user=11 summary="2 messages held, 2 delivered" \
        list="ham|Delivered & done" item="107|Re: Lunch?|dan@example.com|2027-01-01 12:05|0.3" item="106|Minutes of the meeting|carla@example.com|2027-01-01 15:30|-1.9" \
        list="spam|Junk <mail>" item="102|Café für dich|deals@watches.example|2027-01-01 11:40|6.3" item="101|Act <b>now</b> & win \"more\"|billing@pay-fast.example|2027-01-01 16:12|12.0"
    db_close
done
[ "$failures" = 0 ] && echo "all checks passed"
exit "$failures"
