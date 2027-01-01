#!/bin/sh
# check-and-test.sh: ./install --check (upgrade/check.sh, docs/check.txt) on a
# host that has Maia Mailguard. The install tests of every system run it, as
# root, from the top of the source tree, on a host with all of Maia's parts.
#
#   sh tests/check-and-test.sh whole [REGEXP...]
#        nothing is wrong here: the report has no problem, and no warning but
#        those listed below, and those that match a REGEXP ("GROUP: TEXT", as
#        in the report's short list); and it changes nothing
#   sh tests/check-and-test.sh broken [REGEXP...]
#        one thing after another is broken, and the report names each; all is
#        put back, and then the first again
#   sh tests/check-and-test.sh mail ADDRESS
#        --mail=ADDRESS: the clean message, the sample of spam and that of a
#        virus go through, and the report says of each what it is; to an
#        address of a domain that this host takes no mail for, that too
#   sh tests/check-and-test.sh upgrade
#        an unattended upgrade of this host, whose freshclam and clamd do not
#        run, though they are set to start at boot, and whose firewall, where
#        firewalld runs, keeps the port for mail closed: the upgrade starts
#        those, and names this. All is put back
#   sh tests/check-and-test.sh asked "ROLE..."
#        ./install and ./install --check on a terminal, as someone at the
#        keyboard has them, with Enter at every question: with menus, which
#        the installer brings where there is no program for them, both have
#        those roles ticked in the list of what this host does; and ./install,
#        left at its last question, has changed nothing. Needs python3
#
# CHECK_PROBLEM: a problem that this host has all the same (a REGEXP, too).
# CHECK_SECTIONS: how many parts the report has at least (14, on a host that has
# all of Maia).
#
# It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
what=${1:?usage: sh tests/check-and-test.sh whole|broken [REGEXP...], mail ADDRESS, upgrade, or asked ROLES}
shift

conf=/etc/maia; scripts=/var/lib/maia/scripts; web=/var/www/html/maia; sa=/etc/mail/spamassassin
account=maia; clamd=clamd; apache=
case "$(uname -s)" in
FreeBSD)
    conf=/usr/local/etc/maia-mailguard; scripts=/usr/local/share/maia-mailguard/scripts
    web=/usr/local/www/maia-mailguard; sa=/usr/local/etc/mail/spamassassin
    account=vscan; clamd=clamav_clamd; apache=apache24
    [ -f /usr/local/etc/rc.d/clamav_clamd ] || clamd=clamav-clamd
    svc() { service "$1" "one$2"; }
    ;;
OpenBSD)
    web=/var/www/maia; account=_maia; apache=httpd
    svc() { rcctl "$2" "$1"; }
    ;;
NetBSD)
    web=/var/www/maia; sa=/usr/pkg/etc/spamassassin; account=_maia; apache=apache
    PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH; export PATH
    svc() { "/etc/rc.d/$1" "one$2"; }
    ;;
*)
    for s in clamav-daemon clamd@scan clamd; do systemctl cat "$s" >/dev/null 2>&1 && { clamd=$s; break; }; done
    for s in apache2 httpd; do systemctl cat "$s" >/dev/null 2>&1 && { apache=$s; break; }; done
    svc() { systemctl "$2" "$1"; }
    ;;
esac
work=$(mktemp -d /tmp/check-test.XXXXXX) || exit 2
trap 'rm -rf "$work"' EXIT

# What a host that was just installed, in a test's machine, is warned of
cat >"$work/expected" <<'LIST'
^Database: Maia has no administrator yet
^Names: blocklists that (refuse this host's questions|do not answer as they should)
^Log: maiad logged trouble in the last day
LIST
for r in "$@"; do echo "$r" >>"$work/expected"; done

# check FILE [OPTION...]: the check, unattended, its report in FILE; status
check() {
    _out=$1
    shift
    sh ./install --check --unattended "$@" >"$_out" 2>&1
    status=$?
}
# short FILE: its short list, one line each, "problem GROUP: TEXT"; the texts
# are cut there, so they are read from the report itself
short() {
    awk '/^==> What wants a look/ { on = 1; next } on && /^  (problem|warning) / { $1 = $1; print }' "$1"
}

# whole: as above
whole() {
    : >"$work/stamp"
    sleep 1
    crontab -u "$account" -l >"$work/ct1" 2>/dev/null; crontab -u root -l >>"$work/ct1" 2>/dev/null
    check /tmp/check-whole.log
    cat /tmp/check-whole.log
    short /tmp/check-whole.log | sed -n 's/^problem //p' | grep -v -E -e "${CHECK_PROBLEM:-^no such problem}" >"$work/more"
    if [ -s "$work/more" ]; then fail "the check finds a problem on a host that has none:"; sed 's/^/  /' "$work/more"; else ok "the check finds no problem"; fi
    short /tmp/check-whole.log | sed -n 's/^warning //p' | grep -v -E -f "$work/expected" >"$work/more"
    if [ -s "$work/more" ]; then fail "it warns of what is not expected here:"; sed 's/^/  /' "$work/more"; else ok "it warns of nothing but what is expected of a test's machine"; fi
    if short /tmp/check-whole.log | grep -q '^problem'; then _want=2; elif short /tmp/check-whole.log | grep -q .; then _want=1; else _want=0; fi
    [ "$status" = "$_want" ] && ok "its status is $status" || fail "its status is $status, where $_want was expected"
    [ "$(grep -c '^==> ' /tmp/check-whole.log)" -ge "${CHECK_SECTIONS:-14}" ] && ! grep -q -i -e 'syntax error' -e 'not found$' -e ': line [0-9]' -e 'unbound variable' -e 'parameter not set' /tmp/check-whole.log \
        && ok "it ran to its end, through all of its parts" || fail "it did not run through all of its parts"
    # nothing is changed: no file of Maia's or SpamAssassin's settings (what
    # the login page's visit has PHP make of the templates is no change)
    find "$conf" "$scripts" "$web" "$sa" /usr/local/sbin/maiad -newer "$work/stamp" -type f ! -path '*/compiled/*' ! -name 'bayes*' 2>/dev/null >"$work/new"
    crontab -u "$account" -l >"$work/ct2" 2>/dev/null; crontab -u root -l >>"$work/ct2" 2>/dev/null
    if [ ! -s "$work/new" ] && cmp -s "$work/ct1" "$work/ct2"; then ok "it changed nothing"; else fail "it changed something: $(tr '\n' ' ' <"$work/new")"; fi
}

# reports FILE KIND WORDS WHAT: the report has a line of that kind with these
# words (its lines are put together again first)
reports() {
    awk '/^  (ok|warning|problem|--) / { if (l != "") print l; l = $0; next } /^            [^-]/ { sub(/^ +/, ""); l = l " " $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' "$1" \
        | sed 's/^  \([a-z-]*\)  */\1 /' >"$work/lines"
    if grep "^$2 " "$work/lines" | grep -q -F -e "$3"; then ok "it reports $4"; else fail "it does not report $4: no $2 with \"$3\""; fi
}
# listens PORT: something does
listens() { perl -MIO::Socket::INET -e 'exit(IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => $ARGV[0], Timeout => 5) ? 0 : 1)' "$1"; }
answers() {
    _n=0
    while [ "$_n" -lt 60 ]; do
        perl upgrade/check.pl greet 127.0.0.1 10024 10 '^220' >/dev/null 2>&1 && return 0
        sleep 2; _n=$((_n + 1))
    done
    return 1
}
# boots SERVICE on|off: it is set to start at boot, or not
boots() {
    case "$(uname -s)" in
    FreeBSD) if [ "$2" = on ]; then sysrc "$1_enable=YES"; else sysrc "$1_enable=NO"; fi ;;
    OpenBSD) if [ "$2" = on ]; then rcctl enable "$1"; else rcctl disable "$1"; fi ;;
    # (the installer writes Postfix's own file there)
    NetBSD) if [ "$2" = on ]; then cp -p "$work/kept-rc" "/etc/rc.conf.d/$1"; else cp -p "/etc/rc.conf.d/$1" "$work/kept-rc"; echo "$1=NO" >>"/etc/rc.conf.d/$1"; fi ;;
    *) if [ "$2" = on ]; then systemctl enable "$1"; else systemctl disable "$1"; fi ;;
    esac >/dev/null 2>&1
}
# mail_templates REMINDER NEWUSER INTERNAL_AUTH: sets these three in the database,
# and prints what they were
mail_templates() {
    perl -MDBI -e '
        our ($dsn, $username, $password);
        do(shift(@ARGV)) or die $@ || $!;
        my $dbh = DBI->connect($dsn, $username, $password, { RaiseError => 1, PrintError => 0 });
        print join(" ", $dbh->selectrow_array("SELECT reminder_template_file, newuser_template_file, internal_auth FROM maia_config WHERE id = 0")), "\n";
        $dbh->do("UPDATE maia_config SET reminder_template_file = ?, newuser_template_file = ?, internal_auth = ? WHERE id = 0", undef, @ARGV);' "$conf/maia.conf" "$@"
}
# older_mail DAYS: the oldest mail of the quarantine, that much older (or, with
# a number below 0, as it was again)
older_mail() {
    DAYS=$1 perl -MDBI -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my $dbh = DBI->connect($dsn, $username, $password, { RaiseError => 1 });
        my ($id) = $dbh->selectrow_array("SELECT MIN(mail_id) FROM maia_mail_recipients WHERE type IN (\x27S\x27, \x27P\x27, \x27V\x27, \x27B\x27, \x27F\x27)");
        defined $id or exit 1;
        my $by = $dsn =~ /^dbi:pg/i ? "INTERVAL \x27$ENV{DAYS} DAY\x27" : "INTERVAL $ENV{DAYS} DAY";
        $dbh->do("UPDATE maia_mail SET received_date = received_date - $by WHERE id = $id");' "$conf/maia.conf"
}

# (the tests before this ran frontend/sa-sql.sh again, which writes some of
# SpamAssassin's settings anew: the check would say, and rightly, that maiad
# has not read them)
if [ -f "$conf/maiad.conf" ] && perl upgrade/check.pl greet 127.0.0.1 10024 10 '^220' >/dev/null 2>&1; then
    svc maiad restart >/dev/null 2>&1
    answers || fail "maiad does not answer after a restart"
fi

# (clamd reads its signatures before it answers, for a minute or more after an
# install)
clamd_up() {
    _n=0
    while [ "$_n" -lt 60 ] && ! perl upgrade/check.pl clamd "$conf/maiad.conf" | grep -q '^ok '; do sleep 3; _n=$((_n + 1)); done
}
[ ! -f "$conf/maiad.conf" ] || clamd_up

# (the test machine for NetBSD comes without cron running)
if [ "$(uname -s)" = NetBSD ] && ! /etc/rc.d/cron onestatus; then
    echo "cron does not run on this machine: it is started for the test"
    /etc/rc.d/cron onestart
fi

case "$what" in
whole) whole ;;
broken)
    for f in "$conf/maia.conf" "$conf/maiad.conf" "$web/config.php" "$web/adminhelp.php"; do
        mkdir -p "$work/kept$(dirname "$f")" && cp -p "$f" "$work/kept$f"
    done
    crontab -u "$account" -l >"$work/crontab" 2>/dev/null

    # 1. files, the jobs, and what the jobs leave undone
    echo >>"$web/adminhelp.php"
    mv "$scripts/send-quarantine-reminders.pl" "$work/"
    echo '<?php phpinfo();' >"$web/zz-stray.php"
    old=$(sed -n 's|^[0-9a-f]* php/\([a-z-]*\.php\)$|\1|p' upgrade/shipped-checksums.txt | sort -u | while read -r f; do [ -e "$web/$f" ] || echo "$f"; done | head -n 1)
    [ -n "$old" ] && echo '<?php' >"$web/$old"
    chmod 644 "$conf/maia.conf"
    cp "$conf/maia.conf" "$conf/maia.conf.pkgnew"
    { grep -v process-quarantine "$work/crontab"; grep '^[^#]*stats-snapshot' "$work/crontab"; } | crontab -u "$account" -
    older_mail 90 && aged=1 || aged=0
    # the mail templates that the database names: as a database made from the
    # files alone had them, and one that is gone
    kept_tpl=$(mail_templates reminder.tpl /nowhere/newuser.tpl Y)
    crontab -u "$account" -l | sed 's/^#\([0-9].*send-quarantine-reminders\)/\1/' >"$work/crontab.reminders"
    crontab -u "$account" "$work/crontab.reminders"
    # (what Debian 13's installer added until December 2026)
    sury=/etc/apt/sources.list.d/php.list
    if grep -q '^VERSION_CODENAME=trixie' /etc/os-release 2>/dev/null && [ ! -e "$sury" ]; then
        echo 'deb [signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ trixie main' >"$sury"
    else sury=; fi
    sleep 6; touch "$sa/local.cf"
    # (as an update of SpamAssassin does: its time stays, its inode's does not)
    pm=$(perl -e 'for (@INC) { if (-f "$_/Mail/SpamAssassin.pm") { print "$_/Mail/SpamAssassin.pm"; last } }' 2>/dev/null)
    [ ! -f "$pm" ] || touch -r "$pm" "$pm"
    # a module that a plugin of SpamAssassin's needs, and does not miss aloud
    dmarc=$(perl -MMail::DMARC::PurePerl -e 'print $INC{"Mail/DMARC/PurePerl.pm"}' 2>/dev/null)
    if [ -f "$dmarc" ]; then mv "$dmarc" "$work/PurePerl.pm"; else fail "Perl does not find Mail::DMARC::PurePerl"; fi
    # a plugin that is off as in FreeBSD's package (frontend/sa-plugins.sh)
    pre=$sa/v310.pre; razor_off=0
    if [ "$(uname)" = FreeBSD ]; then
        cp -p "$pre" "$work/v310.pre"
        sed -e '/put on by Maia Mailguard/d' -e 's/^loadplugin \(.*::Razor2\)$/# loadplugin \1/' "$work/v310.pre" >"$pre"
        touch -r "$work/v310.pre" "$pre"
        razor_off=1
    fi
    check /tmp/check-broken1.log
    [ ! -f "$work/PurePerl.pm" ] || mv "$work/PurePerl.pm" "$dmarc"
    [ "$razor_off" = 0 ] || cp -p "$work/v310.pre" "$pre"
    sed -n '/^==> What wants/,$p' /tmp/check-broken1.log
    [ "$status" = 2 ] && ok "its status is 2, with a problem" || fail "its status is $status, where 2 was expected"
    reports /tmp/check-broken1.log problem "files are missing: send-quarantine-reminders.pl" "a script that is gone"
    reports /tmp/check-broken1.log warning "or changed here: adminhelp.php" "a page that is not this version's"
    reports /tmp/check-broken1.log warning "that no version of Maia had: zz-stray.php" "a PHP file that is not Maia's"
    [ -z "$old" ] || reports /tmp/check-broken1.log warning "files of an earlier version are left in $web: $old" "a page of an earlier version"
    reports /tmp/check-broken1.log warning "every account on this host can read the database password in $conf/maia.conf" "a password that is open to all"
    reports /tmp/check-broken1.log warning "to be merged: $conf/maia.conf.pkgnew" "a .pkgnew that waits"
    reports /tmp/check-broken1.log warning "nothing runs process-quarantine.pl here" "a job that is not there"
    reports /tmp/check-broken1.log warning "stats-snapshot.pl is run by more than one job" "a job that is there twice"
    [ "$aged" = 0 ] || reports /tmp/check-broken1.log warning "is kept for 30: Maia's maintenance jobs do not run as they should (expire-quarantine-cache.pl)" "mail that is kept past its days"
    reports /tmp/check-broken1.log warning "the reminders of the quarantine cannot be sent: Maia's configuration names reminder.tpl for them, without the folder it is in" "a mail template without its folder"
    reports /tmp/check-broken1.log warning "new users are not mailed their password: Maia's configuration names /nowhere/newuser.tpl for them, which is not there" "a mail template that is not there"
    reports /tmp/check-broken1.log warning "maiad was started before these were last changed, and reads them only then: $sa/local.cf" "settings that maiad has not read"
    reports /tmp/check-broken1.log warning "SpamAssassin was installed or updated after maiad was started" "a SpamAssassin that maiad does not run yet"
    reports /tmp/check-broken1.log warning "its DMARC plugin is loaded and checks nothing: Perl does not find Mail::DMARC::PurePerl" "a plugin of SpamAssassin's without its module"
    [ "$razor_off" = 0 ] || reports /tmp/check-broken1.log warning "its Razor plugin is off, as FreeBSD's package has it" "Razor's plugin, off"
    [ -z "$sury" ] || reports /tmp/check-broken1.log warning "once added the packages.sury.org repository" "the repository that Debian 13's installer added before"
    # put back
    [ -z "$sury" ] || rm -f "$sury"
    [ "$aged" = 0 ] || older_mail -90
    # shellcheck disable=SC2086
    mail_templates $kept_tpl >/dev/null
    crontab -u "$account" "$work/crontab"
    rm -f "$web/zz-stray.php" "$conf/maia.conf.pkgnew" ${old:+"$web/$old"}
    mv "$work/send-quarantine-reminders.pl" "$scripts/"
    cp -p "$work/kept$web/adminhelp.php" "$web/adminhelp.php"; cp -p "$work/kept$conf/maia.conf" "$conf/maia.conf"

    # 2. the daemons, and two settings files
    svc maiad stop >/dev/null 2>&1; svc "$clamd" stop >/dev/null 2>&1; svc "$apache" stop >/dev/null 2>&1
    # (Debian's, which an earlier installer's "apachectl restart" started in
    # a container that starts no service by itself: it is not systemd's)
    if listens 80; then apachectl stop >/dev/null 2>&1; fi
    _n=0; while listens 80 && [ "$_n" -lt 30 ]; do sleep 1; _n=$((_n + 1)); done
    listens 80 && fail "the web server could not be stopped for the test"
    # (a socket of systemd's starts clamd again)
    systemctl stop clamav-daemon.socket >/dev/null 2>&1
    # Postfix runs, and not after the next boot; and a firewall, where one runs
    boots postfix off
    if firewall-cmd -q --state 2>/dev/null; then firewall-cmd -q --remove-service=http; walled=1; else walled=0; fi
    echo '$oops = = 1;' >>"$conf/maiad.conf"
    perl -pi -e 's/^(\s*\$maia_dbuser_pass\s*=\s*).*/$1"not this one";/' "$web/config.php"
    check /tmp/check-broken2.log
    sed -n '/^==> What wants/,$p' /tmp/check-broken2.log
    [ "$status" = 2 ] && ok "its status is 2" || fail "its status is $status, where 2 was expected"
    reports /tmp/check-broken2.log problem "set to start at boot, not running now" "a maiad that does not run"
    reports /tmp/check-broken2.log problem "maiad does not answer at 127.0.0.1:10024" "that nothing answers on its port"
    reports /tmp/check-broken2.log problem "maiad.conf cannot be read: syntax error at $conf/maiad.conf line" "a maiad.conf with an error, and its line"
    reports /tmp/check-broken2.log problem "it cannot be used" "a config.php with a wrong password"
    reports /tmp/check-broken2.log warning "maiad cannot reach clamd at" "a clamd that does not run"
    reports /tmp/check-broken2.log problem "no web server answers at http://localhost/maia/login.php" "a web server that does not run"
    reports /tmp/check-broken2.log warning "postfix runs, and is not set to start at boot" "a service that does not come back after a reboot"
    [ "$walled" = 0 ] || reports /tmp/check-broken2.log warning "firewalld does not let these ports in, as far as its rules by name and number say: 80 (the web interface)" "a port that the firewall keeps closed"
    boots postfix on
    [ "$walled" = 0 ] || firewall-cmd -q --add-service=http
    cp -p "$work/kept$conf/maiad.conf" "$conf/maiad.conf"; cp -p "$work/kept$web/config.php" "$web/config.php"
    svc "$clamd" start >/dev/null 2>&1; systemctl start clamav-daemon.socket >/dev/null 2>&1
    svc "$apache" start >/dev/null 2>&1; svc maiad start >/dev/null 2>&1
    answers && ok "maiad answers again" || fail "maiad does not answer again"
    _n=0; until listens 80 || [ "$_n" -ge 30 ]; do sleep 1; _n=$((_n + 1)); done
    listens 80 && ok "and the web server" || fail "the web server does not answer again"
    clamd_up

    # 3. all is as it was
    whole
    ;;
mail)
    to=${1:?usage: sh tests/check-and-test.sh mail ADDRESS}
    # an address for which nothing is filtered, as with a new Maia's default
    # settings: one warning for both samples
    policies() {
        perl -MDBI -e '
            our ($dsn, $username, $password); do $ARGV[0];
            my $dbh = DBI->connect($dsn, $username, $password, { RaiseError => 1, PrintError => 0 });
            if ($ARGV[1] eq "off") {
                print join("", map { "@$_\n" } @{ $dbh->selectall_arrayref("SELECT id, bypass_spam_checks, bypass_virus_checks FROM policy") });
                $dbh->do("UPDATE policy SET bypass_spam_checks = \x27Y\x27, bypass_virus_checks = \x27Y\x27");
            } else {
                while (<STDIN>) { my ($i, $s, $v) = split; $dbh->do("UPDATE policy SET bypass_spam_checks = ?, bypass_virus_checks = ? WHERE id = ?", undef, $s, $v, $i) }
            }' "$conf/maia.conf" "$1"
    }
    policies off >"$work/policies" || fail "the filter could not be turned off"
    check /tmp/check-mail-off.log "--mail=$to"
    policies back <"$work/policies" || fail "the filter could not be turned on again"
    sed -n '/^==> Three messages/,/^$/p' /tmp/check-mail-off.log
    reports /tmp/check-mail-off.log warning "nothing is filtered in mail for $to: both samples went through" "an address with no filtering"
    grep -q 'was not found' "$work/lines" && fail "and the samples are reported as not found" || ok "and not as samples that were not found"
    check /tmp/check-mail.log "--mail=$to"
    sed -n '/^==> Three messages/,/^$/p' /tmp/check-mail.log
    [ "$status" -le 1 ] && ok "its status is $status" || { fail "its status is $status"; sed -n '/^==> What wants/,$p' /tmp/check-mail.log; }
    reports /tmp/check-mail.log '[a-z]*' "the clean message was scanned in " "the clean message"
    reports /tmp/check-mail.log ok "the sample of spam (GTUBE) was found in " "the sample of spam"
    reports /tmp/check-mail.log ok "the sample of a virus (EICAR) was found in " "the sample of a virus"
    grep -q 'with a score of [0-9]\{3,4\}\.[0-9]' "$work/lines" && ok "with the score of the sample of spam" || fail "the sample of spam has no score, or a low one"
    # the two samples are in the quarantine, and nothing is left of their
    # senders in TxRep
    got=$(perl -MDBI -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my $dbh = DBI->connect($dsn, $username, $password, { RaiseError => 1, PrintError => 0 });
        my ($n) = $dbh->selectrow_array("SELECT COUNT(*) FROM maia_mail m, maia_mail_recipients r WHERE r.mail_id = m.id AND r.type IN (\x27S\x27, \x27V\x27) AND m.subject LIKE ?", undef, "Maia Mailguard\x27s check%");
        my ($t) = eval { $dbh->selectrow_array("SELECT COUNT(*) FROM txrep WHERE email LIKE ?", undef, "%maia-check.invalid") };
        print "$n/", $t // 0;' "$conf/maia.conf" 2>&1)
    [ "$got" = 2/0 ] && ok "both samples are in the quarantine, and TxRep has no record of their senders" || fail "in the quarantine/in TxRep: $got, where 2/0 was expected"
    check /tmp/check-mail-no.log "--mail=someone@not-here.example"
    [ "$status" = 2 ] && grep -q 'takes no mail for not-here.example: nothing was sent' /tmp/check-mail-no.log && ok "an address that this host takes no mail for is a problem in the report" \
        || { fail "an address that this host takes no mail for (status $status):"; sed -n '/^==> Three messages/,/^$/p' /tmp/check-mail-no.log; }
    ;;
upgrade)
    fresh=clamav-freshclam
    case "$(uname -s)" in
    FreeBSD) fresh=clamav_freshclam ;;
    OpenBSD) fresh=freshclam ;;
    NetBSD) fresh=freshclamd ;;
    esac
    [ ! -f installer.tmpl ] || cp -p installer.tmpl "$work/installer.tmpl"
    echo UPGRADE >>installer.tmpl
    svc "$fresh" stop >/dev/null 2>&1
    systemctl stop clamav-daemon.socket >/dev/null 2>&1; svc "$clamd" stop >/dev/null 2>&1
    if firewall-cmd -q --state 2>/dev/null; then firewall-cmd -q --remove-service=smtp; walled=1; else walled=0; fi
    ls -d /var/backups/maia-upgrade-* >"$work/backups1" 2>/dev/null
    MAIA_INSTALL_UNATTENDED=1 sh ./install </dev/null >/tmp/check-upgrade.log 2>&1
    status=$?
    sed -n '/^Maia on this host is upgraded/,$p' /tmp/check-upgrade.log
    [ "$status" = 0 ] && ok "the upgrade ran to its end" || { fail "the upgrade stopped with status $status:"; tail -n 40 /tmp/check-upgrade.log; }
    grep -q "^  - $fresh, which fetches ClamAV's new signatures, is started" /tmp/check-upgrade.log && svc "$fresh" status >/dev/null 2>&1 \
        && ok "$fresh runs, which the upgrade said that it would start" || fail "$fresh does not run, or the upgrade did not say that it starts it"
    grep -q "^  - $clamd, the virus scanner's daemon, is started" /tmp/check-upgrade.log && svc "$clamd" status >/dev/null 2>&1 \
        && ok "so does $clamd" || fail "$clamd does not run, or the upgrade did not say that it starts it"
    if [ "$walled" = 1 ]; then
        grep -q "firewalld on this host keeps ports closed that Maia is reached on:" /tmp/check-upgrade.log && grep -q '^   25/tcp   mail from other mail servers$' /tmp/check-upgrade.log \
            && [ "$(grep -c '^ *[0-9]*/tcp ' /tmp/check-upgrade.log)" = 1 ] && ! firewall-cmd -q --query-service=smtp \
            && ok "it names the port that firewalld keeps closed, that one alone, and leaves it so" || fail "it does not name port 25, which firewalld keeps closed, or others too, or opened it"
        # (its own command opens it)
        _line=$(sed -n 's/^  \(firewall-cmd --add-service=smtp\)$/\1/p' /tmp/check-upgrade.log)
        [ -z "$_line" ] || sh -c "$_line" >/dev/null 2>&1
        firewall-cmd -q --query-service=smtp && ok "with the command that opens it" || { fail "it does not give the command that opens it"; firewall-cmd -q --add-service=smtp; }
    fi
    # (a backup folder, if it had something to replace)
    ls -d /var/backups/maia-upgrade-* 2>/dev/null | grep -v -x -F -f "$work/backups1" | while IFS= read -r d; do rm -rf "${d:?}"; done
    rm -f installer.tmpl; [ ! -f "$work/installer.tmpl" ] || mv "$work/installer.tmpl" installer.tmpl
    answers || fail "maiad does not answer after it"
    clamd_up
    ;;
asked)
    roles=${1:?usage: sh tests/check-and-test.sh asked "ROLE..."}
    python=$(command -v python3 || ls /usr/pkg/bin/python3.[0-9]* 2>/dev/null | grep -v -e config -e '-' | head -n 1)
    [ -n "$python" ] || { fail "python3 is needed"; exit 1; }
    enter=$(awk 'BEGIN { for (i = 0; i < 200; i++) printf "%s\\r", i ? "|" : "" }')
    # (without an installer.tmpl, as after an install by hand)
    [ ! -f installer.tmpl ] || mv installer.tmpl "$work/installer.tmpl"
    : >"$work/stamp"
    sleep 1
    for how in "./install" "./install --check"; do
        case "$how" in *check) log=/tmp/asked-check.log; end='What wants a look: |Nothing is wrong with what was checked' ;; *) log=/tmp/asked-install.log; end='nothing was changed' ;; esac
        # (with room for the longest text: where there is not, whiptail takes no
        # Enter for an answer before a Tab)
        ON_TERMINAL_SIZE=40x100 ON_TERMINAL_SECONDS=1500 "$python" tests/on-terminal.py "keys:$enter" "sh $how" >"$log" 2>&1
        status=$?
        # (without the colours, and what moves the cursor)
        tr -d '\r' <"$log" | sed "s/$(printf '\033')\\[[0-9;?]*[A-Za-z]//g" >"$work/asked"
        if grep -a -q "This host's roles: $roles *\$" "$work/asked" && grep -a -q -E -e "$end" "$work/asked" \
                && ! grep -a -i -e 'syntax error' -e 'unbound variable' -e 'parameter not set' -e ': not found$' "$work/asked"; then
            ok "$how on a terminal, with menus: asked, this host's roles are $roles, and it runs to its end (status $status)"
        else
            fail "$how on a terminal, with Enter at each question (status $status), where the roles are $roles:"
            grep -a -v '^ *$' "$work/asked" | cut -c1-200 | tail -n 40
        fi
    done
    find "$conf" "$scripts" "$web" /usr/local/sbin/maiad -newer "$work/stamp" -type f ! -path '*/compiled/*' ! -name 'bayes*' 2>/dev/null >"$work/new"
    [ ! -s "$work/new" ] && ok "left at its last question, ./install changed nothing" || fail "./install changed something: $(tr '\n' ' ' <"$work/new")"
    [ ! -f "$work/installer.tmpl" ] || mv "$work/installer.tmpl" installer.tmpl
    ;;
*) echo "check-and-test.sh: whole, broken, mail, upgrade or asked, not $what" >&2; exit 2 ;;
esac
[ "$failures" = 0 ] || echo "$failures check(s) of ./install --check failed"
exit "$failures"
