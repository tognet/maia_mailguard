#!/bin/sh
# sa-release-test.sh: which SpamAssassin a host has: the release that
# files/spamassassin.pin names, in place of the system's package, or that
# package (frontend/sa-source.sh, docs/spamassassin-source.txt). For the
# tests of every system, which run it as root, from the top of the source
# tree.
#
#   sh tests/sa-release-test.sh release [LOG]  the pinned release is here, as
#        it is meant to be, and nothing of the package is. LOG: the output of
#        what installed it
#   sh tests/sa-release-test.sh package        the package is, and nothing of
#        a release
#   sh tests/sa-release-test.sh back           runs
#        frontend/sa-package-back.sh, the way back from the release to the
#        package, and checks what it leaves, and that maiad works with it
#   sh tests/sa-release-test.sh is-back LOG    the same checks alone, after
#        something else ran it (rollback.sh): LOG is its output
#
# It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }

what=${1:?usage: sh tests/sa-release-test.sh release|package|back|is-back [LOG]}
log=${2:-}
pinned=$(sed -n 's/^VERSION=//p' files/spamassassin.pin)
# (its version as it gives it itself: with the tag of the pin's fixes)
tag=$(sed -n 's/^PATCH_TAG=//p' files/spamassassin.pin)
full=$pinned${tag:+-$tag}
patch=$(sed -n 's/^PATCH=//p' files/spamassassin.pin)

# what each system is to have, and where, written out: these are checks of
# frontend/sa-system.sh too, and so do not use it
name=spamassassin; bin=/usr/bin; state=/var/lib/spamassassin; maia=/etc/maia
conf=/etc/mail/spamassassin
case "$(uname -s)" in
FreeBSD)
    site=/usr/local/lib/perl5/site_perl; bin=/usr/local/bin; state=/var/db/spamassassin
    conf=/usr/local/etc/mail/spamassassin; maia=/usr/local/etc/maia-mailguard
    here() { pkg info -e "$name"; }
    unused() { pkg autoremove -n 2>/dev/null | grep -e 'p5-'; }
    ;;
OpenBSD)
    name=p5-Mail-SpamAssassin
    site=/usr/local/libdata/perl5/site_perl; bin=/usr/local/bin; state=/var/db/spamassassin
    here() { pkg_info -q | grep -q "^$name-[0-9]"; }
    unused() { pkg_delete -a -n -x -I 2>/dev/null | grep -e 'p5-'; }
    ;;
NetBSD)
    PATH=/usr/pkg/sbin:/usr/pkg/bin:/usr/local/bin:$PATH; export PATH
    site=/usr/pkg/lib/perl5/site_perl/$(perl -e 'printf "%vd", $^V'); bin=/usr/pkg/bin; state=/var/spamassassin
    conf=/usr/pkg/etc/spamassassin
    here() { pkg_info -q -e "$name-[0-9]*" >/dev/null 2>&1; }
    unused() { pkgin -n autoremove 2>/dev/null | grep -e 'p5-'; }
    ;;
*)
    if command -v dpkg-query >/dev/null 2>&1; then
        site=/usr/local/share/perl/$(perl -e 'printf "%vd", $^V'); conf=/etc/spamassassin
        here() { dpkg-query -W -f '${Status}\n' "$name" 2>/dev/null | grep -q '^[a-z]* ok installed'; }
        unused() { apt-get -s autoremove 2>/dev/null | grep '^Remv ' | grep -i perl; }
    elif command -v rpm >/dev/null 2>&1; then
        site=$(perl -e 'print grep { m{^/usr/local/share/perl5} } @INC')
        here() { rpm -q "$name" >/dev/null 2>&1; }
        unused() { dnf -q --assumeno autoremove 2>&1 | grep -i '^ *perl-'; }
    else
        site=/usr/share/perl5/site_perl; bin=/usr/bin/vendor_perl
        here() { pacman -Q "$name" >/dev/null 2>&1; }
        unused() { pacman -Qdtq 2>/dev/null | grep '^perl-'; }
    fi
    ;;
esac
marker=$maia/spamassassin-source
list=$maia/spamassassin-files
perl_has() { perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}' 2>/dev/null; }
has=$(perl_has)
if here; then pkg_is=installed; else pkg_is="not installed"; fi
echo "SpamAssassin $has; the system's package: $pkg_is"

case "$what" in
release)
    [ "$has" = "$full $site/Mail/SpamAssassin.pm" ] && ok "SpamAssassin is the pinned release, $full, in $site" \
        || fail "SpamAssassin is not the pinned release, $full, in $site"
    if here; then fail "the system's package of SpamAssassin is still here"; else ok "the system's package of SpamAssassin is removed"; fi
    if [ "$bin" != /usr/local/bin ]; then
        [ ! -e "$bin/spamassassin" ] && [ ! -e "$bin/sa-update" ] && ok "its programs are gone from $bin" || fail "$bin still has its programs"
    fi
    _miss=
    for _p in sa-awl sa-check_spamd sa-compile sa-learn sa-update spamassassin; do
        [ -x "/usr/local/bin/$_p" ] || _miss="$_miss $_p"
    done
    [ -z "$_miss" ] && [ ! -e /usr/local/bin/spamc ] && [ ! -e /usr/local/bin/spamd ] \
        && ok "/usr/local/bin has its programs, without spamc and spamd" || fail "not in /usr/local/bin:$_miss"
    # (an installer that ran once more says that the release is here)
    if [ -n "$log" ] && grep -q "SpamAssassin $full is installed already" "$log"; then
        ok "the installer, run once more, found it here and left it"
        log=
    fi
    if [ -n "$log" ]; then
        grep -q 'downloaded Mail-SpamAssassin-.*tar.gz from https://[a-z.]*apache.org/.*its checksum is the pinned one' "$log" \
            && ok "the release came from Apache's own site, with the pinned checksum" \
            || fail "the log does not show the release downloaded from Apache with the pinned checksum"
    fi

    /usr/local/bin/spamassassin -V 2>/dev/null | grep -q "^SpamAssassin version $full\$" \
        && ok "spamassassin -V says so too: $full" || fail "spamassassin -V does not say $full: $(/usr/local/bin/spamassassin -V 2>&1 | head -n 1)"
    # its record, and the list of its files: each is there, readable, and no
    # package's; and nothing else of SpamAssassin's is in Perl's folder
    grep -q "^VERSION=$pinned\$" "$marker" 2>/dev/null && ok "$marker says which release it is" || fail "$marker is missing or wrong"
    grep '^/' "$list" >/tmp/sa-list 2>/dev/null
    while read -r _f; do [ -f "$_f" ] || echo "$_f"; done </tmp/sa-list >/tmp/sa-list-missing
    [ "$(wc -l </tmp/sa-list)" -ge 200 ] && [ ! -s /tmp/sa-list-missing ] \
        && ok "$list names its $(wc -l </tmp/sa-list | tr -d ' ') files, and each is there" \
        || { fail "$list names $(wc -l </tmp/sa-list) files; not there:"; head -n 5 /tmp/sa-list-missing; }
    find "$site/Mail/SpamAssassin" "$site/Mail/SpamAssassin.pm" /usr/local/share/spamassassin -type f 2>/dev/null \
        | grep -v -x -F -f /tmp/sa-list >/tmp/sa-list-more
    [ ! -s /tmp/sa-list-more ] && ok "and all of SpamAssassin's" || { fail "SpamAssassin's files that are not on the list:"; head -n 5 /tmp/sa-list-more; }
    _shut=$( { find "$site/Mail" /usr/local/share/spamassassin -type d ! -perm -005; find "$site/Mail/SpamAssassin" -type f ! -perm -004; } 2>/dev/null | head -n 5)
    [ -z "$_shut" ] && ok "every account can read them" || { fail "not readable by every account:"; echo "$_shut"; }

    # the fixes the pin adds: said, recorded, and every line of them in the
    # modules they are for
    if [ -n "$patch" ]; then
        { [ -z "$log" ] || grep -q "patched with .* SpamAssassin's developers have made since $pinned: $patch" "$log"; } && grep -q "^PATCH=$patch\$" "$marker" \
            && ok "the pin's fixes were added to it: $patch" || fail "the pin's fixes, $patch, were not added to it, or not recorded"
        perl -e '
            my ($patch, $site) = @ARGV; my ($file, %in, $bad, $n);
            open(my $p, "<", $patch) or die "$patch: $!\n";
            while (my $l = <$p>) {
                if ($l =~ m{^\+\+\+ b/lib/(\S+)}) {
                    $file = $1; open(my $m, "<", "$site/$file") or die "$site/$file: $!\n"; %in = map { $_ => 1 } <$m>;
                } elsif ($file && $l =~ s/^\+//) { $n++; next if $in{$l}; print "$file: $l"; $bad = 1 }
            }
            exit($bad || !$n);' "files/$patch" "$site" >/tmp/sa-patch-missing 2>&1 \
            && ok "the installed SpamAssassin has them" || { fail "the installed SpamAssassin does not have the fixes:"; head -n 10 /tmp/sa-patch-missing; }
    fi

    # one of them, tried (bug 8692): what is learned right after a scan has the
    # links of an HTML mail, as the scan itself has
    if [ -n "$patch" ] && grep -q 'bug 8692' "files/$patch"; then
        rm -rf /tmp/sa-links; mkdir -m 0700 /tmp/sa-links
        perl -MMail::SpamAssassin -e '
            my $sa = Mail::SpamAssassin->new({dont_copy_prefs => 1, local_tests_only => 1, userstate_dir => "/tmp/sa-links",
                rules_filename => "/dev/null", site_rules_filename => "/dev/null", config_text => join("\n",
                "loadhandler Mail::SpamAssassin::Handler::HTML", "loadplugin Mail::SpamAssassin::Plugin::Check",
                "loadplugin Mail::SpamAssassin::Plugin::Bayes", "util_rb_tld example", "use_bayes 1", "bayes_path /tmp/sa-links/bayes", "")});
            $sa->init(1);
            my $mail = $sa->parse("From: a\@a.example\nTo: b\@b.example\nSubject: links\nMessage-ID: <links\@a.example>\nMIME-Version: 1.0\n" .
                "Content-Type: text/html; charset=utf-8\n\n<html><body><a href=\"http://one.example/x\">one</a> <a href=\"http://two.example/\">two</a></body></html>\n");
            my $scan = $sa->check($mail);
            my $bayes = $sa->call_plugins("learner_get_implementation");
            print scalar(@{$bayes->get_body_from_msg($mail)->{bayes_token_uris}}), " of ", scalar($scan->get_uri_list), "\n";
            $scan->finish; $mail->finish; $sa->finish' >/tmp/sa-links.out 2>&1
        [ "$(tail -n 1 /tmp/sa-links.out)" = "2 of 2" ] && ok "what it learns right after a scan has the links of an HTML mail" \
            || { fail "links of an HTML mail that are learned right after its scan, not 2 of 2:"; head -n 5 /tmp/sa-links.out; }
        rm -rf /tmp/sa-links
    fi

    # the settings folder is the system's, with the settings files the
    # release adds: v403.pre loads the handler that reads HTML mail
    [ -f "$conf/local.cf" ] && [ -f "$conf/init.pre" ] && [ -f "$conf/v403.pre" ] \
        && ok "its settings are in $conf, with the release's own v403.pre" \
        || { fail "SpamAssassin's settings folder is not as expected:"; ls -la "$conf" 2>&1 | head -n 30; }
    /usr/local/bin/spamassassin -D --lint 2>&1 | grep -q 'registered Mail::SpamAssassin::Handler::HTML' \
        && ok "the handler that reads HTML mail is loaded" || fail "the HTML handler is not loaded"
    if /usr/local/bin/spamassassin --lint >/tmp/sa-lint.log 2>&1; then
        ok "spamassassin --lint has nothing to say"
    else
        fail "spamassassin --lint:"; head -n 15 /tmp/sa-lint.log
    fi
    ls -d "$state"/4.*/updates_spamassassin_org >/dev/null 2>&1 \
        && ok "its rules are in $state" || { fail "no rules in $state:"; ls -la "$state" 2>&1; }
    grep -q "^\$sa_learn = '/usr/local/bin/sa-learn';" "$maia/maia.conf" 2>/dev/null \
        && ok "maia.conf's \$sa_learn is /usr/local/bin/sa-learn" || fail "maia.conf's \$sa_learn is not /usr/local/bin/sa-learn"
    if crontab -u root -l 2>/dev/null | grep -v '^#' | grep -q 'sa-update'; then
        crontab -u root -l 2>/dev/null | grep -v '^#' | grep -q -e '/usr/local/bin/sa-update' -e '/usr/local/sbin/maia-sa-update' \
            && ok "root's nightly job runs the release's sa-update" || { fail "root's nightly job does not run the release's sa-update:"; crontab -u root -l; }
    fi
    # the packages it needs stay, though nothing holds them
    _gone=$(unused | head -n 8)
    [ -z "$_gone" ] && ok "a clean-up of unused packages would take none of the Perl modules" \
        || { fail "a clean-up of unused packages would take Perl modules:"; echo "$_gone"; }

    # FreeBSD's nightly security mail compares the packages' files with
    # their checksums: nothing of the release is in it
    if [ "$(uname -s)" = FreeBSD ]; then
        pkg check -s -a -q >/tmp/pkg-check 2>&1
        grep -i -e spamassassin -e "$site/Mail" /tmp/pkg-check >/tmp/pkg-check-sa
        [ ! -s /tmp/pkg-check-sa ] && ok "FreeBSD's check of the packages' files has nothing to say about SpamAssassin" \
            || { fail "FreeBSD's check of the packages' files:"; head -n 10 /tmp/pkg-check-sa; }
        pkg check -d -n -a >/tmp/pkg-deps 2>&1
        grep -q -i spamassassin /tmp/pkg-deps && { fail "a package misses SpamAssassin's:"; cat /tmp/pkg-deps; } \
            || ok "no package misses SpamAssassin's"
        if [ -x /usr/local/etc/periodic/security/460.pkg-checksum ]; then
            security_status_pkgchecksum_enable=YES security_status_pkgchecksum_period=daily \
                sh /usr/local/etc/periodic/security/460.pkg-checksum >/tmp/periodic-pkg 2>&1
            sed 's/^/  /' /tmp/periodic-pkg | head -n 10
            grep -q -i spamassassin /tmp/periodic-pkg && fail "the nightly security job names SpamAssassin, above" \
                || ok "nor has the nightly security job that runs it"
        fi
    fi
    ;;

package)
    here && ok "SpamAssassin is the system's package" || fail "SpamAssassin's package is not installed"
    [ ! -e "$marker" ] && [ ! -e "$list" ] && ok "no release is recorded" || fail "a release is recorded in $maia"
    ;;

back | is-back)
    if [ "$what" = back ]; then
        log=/tmp/sa-back.log
        # (kept: what is to be gone afterwards)
        grep '^/' "$list" >/tmp/sa-list 2>/dev/null
        case "$(uname -s)" in
        FreeBSD) service maiad stop ;;
        OpenBSD) rcctl stop maiad ;;
        NetBSD) /etc/rc.d/maiad stop ;;
        *) systemctl stop maiad ;;
        esac >/dev/null 2>&1
        if sh frontend/sa-package-back.sh >"$log" 2>&1; then ok "it ran to its end"; else fail "it stopped with status $?"; fi
        sed 's/^/  /' "$log"
        has=$(perl_has)
        echo "SpamAssassin $has"
    fi
    here && ok "SpamAssassin is the system's package again" || fail "the system's package of SpamAssassin is not installed"
    [ -n "$has" ] && ok "Perl finds it, $has" || fail "Perl finds no SpamAssassin"
    # (where the package has its files elsewhere, none of the release's is
    # left; where it has them in the same places, each is the package's)
    if [ "$bin" != /usr/local/bin ]; then
        _left=$(find /usr/local "$site" \( -ipath '*spamassassin*' -o -name 'sa-[a-z]*' \) 2>/dev/null)
    else
        _left=$(while read -r _f; do
            [ -e "$_f" ] || continue
            if [ "$(uname -s)" = FreeBSD ]; then pkg which -q "$_f" >/dev/null 2>&1; else pkg_info -q -E "$_f" >/dev/null 2>&1; fi || echo "$_f"
        done </tmp/sa-list)
    fi
    [ -z "$_left" ] && ok "nothing of the release is left" || { fail "left of the release:"; echo "$_left" | head -n 15; }
    [ ! -e "$marker" ] && [ ! -e "$list" ] && ok "its record is gone" || fail "its record is still in $maia"
    [ -f "$conf/local.cf" ] && [ -f "$conf/init.pre" ] && { [ ! -e "$conf/v403.pre" ] || case "$has" in 4.0.[012]\ *) false ;; esac; } \
        && ok "the settings folder is as the package has it" \
        || { fail "the settings folder is not as expected:"; ls -la "$conf" 2>&1 | head -n 30; }
    [ -f "$conf/clamav.cf" ] || [ -f /etc/mail/spamassassin/clamav.cf ] && ok "with Maia's files" || fail "Maia's files are gone from $conf"
    for f in "$maia/maia.conf" /etc/maia.conf; do
        [ -f "$f" ] && [ ! -h "$f" ] || continue
        _sl=$(sed -n "s/^\$sa_learn = '\(.*\)';.*/\1/p" "$f")
        [ -x "$_sl" ] && [ "$_sl" = "$bin/sa-learn" ] && ok "$f names the package's sa-learn, $_sl" || fail "$f: \$sa_learn is $_sl"
    done
    if crontab -u root -l 2>/dev/null | grep -v '^#' | grep -q '/sa-update'; then
        crontab -u root -l 2>/dev/null | grep -v '^#' | grep '/sa-update' | sed 's/^/  /'
        crontab -u root -l 2>/dev/null | grep -v '^#' | grep -q "[[:space:]]$bin/sa-update" \
            && ok "root's nightly sa-update is the package's" || fail "root's nightly sa-update is not the package's"
    fi
    if "$bin/spamassassin" --lint >/tmp/sa-back-lint.log 2>&1; then
        ok "spamassassin --lint has nothing to say, with the package's program"
    else
        fail "spamassassin --lint, with the package's program:"; head -n 15 /tmp/sa-back-lint.log
    fi
    grep -q "SpamAssassin is the system's package again, ${has%% *};" "$log" && ok "it said so" || fail "it did not say so"
    # (SA_LOCKED: the packages of it that the test had locked before)
    if [ -n "${SA_LOCKED:-}" ]; then
        if command -v apt-mark >/dev/null 2>&1; then _lk=$(apt-mark showhold); else _lk=$(pkg query -a '%k %n' | sed -n 's/^1 //p'); fi
        _un=
        for _p in $SA_LOCKED; do echo "$_lk" | grep -q -x "$_p" || _un="$_un $_p"; done
        [ -z "$_un" ] && ok "what was locked is locked again: $SA_LOCKED" || fail "not locked again:$_un"
    fi
    grep '^warning: \|^error: ' "$log" && fail "it warned, above" || ok "it warned of nothing"
    if [ "$what" = back ]; then
        case "$(uname -s)" in
        FreeBSD) service maiad start ;;
        OpenBSD) rcctl start maiad ;;
        NetBSD) /etc/rc.d/maiad start ;;
        *) systemctl start maiad ;;
        esac >/dev/null 2>&1
        answers() { perl -MIO::Socket::INET -e 'exit !IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => 10024, Timeout => 5)'; }
        _n=0
        until answers || [ "$_n" -ge 60 ]; do sleep 1; _n=$((_n + 1)); done
        answers && ok "maiad starts with the package's SpamAssassin, and answers" || fail "maiad does not answer with the package's SpamAssassin"
    fi
    ;;
esac

exit $failures
