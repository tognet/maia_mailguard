#!/bin/sh
# host-state.sh: what an installer leaves alone on the host, and what it sets
# to start at boot. The install tests of every system run it twice, as root,
# from the top of the source tree:
#
#   sh tests/host-state.sh before
#        before the installer: this host gets settings of its own (a language,
#        lines in FreeBSD's rc.conf; with MAIA_TEST_FIREWALLD=1, on the RHEL
#        family, a firewalld that runs)
#   sh tests/host-state.sh after LOG
#        right after it: they are as they were, or as they have to be now; the
#        installer's output, in LOG, names the ports that have to be open; and
#        SpamAssassin had Maia's rules before maiad started
#
# It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
what=${1:?usage: sh tests/host-state.sh before, or after LOG}
os=$(uname -s)
debian=0; command -v apt-get >/dev/null 2>&1 && debian=1
has() { sed -n 's/^PARTS=/ /p' installer.tmpl | grep -q -e " $1\$" -e " $1 " || ! grep -q '^PARTS=' installer.tmpl; }

case "$what" in
before)
    if [ "$debian" = 1 ]; then
        # German, beside whatever the image has
        { DEBIAN_FRONTEND=noninteractive; export DEBIAN_FRONTEND
          apt-get update -q; apt-get install -y -q locales
          echo "de_DE.UTF-8 UTF-8" >>/etc/locale.gen; locale-gen; } >/tmp/host-state.log 2>&1
        if locale -a | grep -q -i '^de_DE\.utf'; then ok "this host has a language of its own (de_DE.UTF-8)"; else fail "no de_DE.UTF-8 could be made:"; tail -n 5 /tmp/host-state.log; fi
    fi
    if [ "${MAIA_TEST_FIREWALLD:-0}" = 1 ]; then
        { yum install -y firewalld && systemctl enable --now firewalld; } >/tmp/host-state.log 2>&1
        _n=0; until firewall-cmd --state >/dev/null 2>&1 || [ "$_n" -ge 30 ]; do sleep 1; _n=$((_n + 1)); done
        if firewall-cmd --state >/dev/null 2>&1; then ok "firewalld runs on this host"; else fail "firewalld does not run:"; tail -n 15 /tmp/host-state.log; journalctl -u firewalld --no-pager 2>/dev/null | tail -n 15; fi
    fi
    if [ "$os" = FreeBSD ]; then
        # one that says no, and one as a comment
        printf 'postfix_enable="NO"\n# clamav_clamd_enable="YES"\n' >>/etc/rc.conf
        ok "rc.conf has said no to Postfix, and has clamd's line as a comment"
    fi
    ;;
after)
    log=${2:?usage: sh tests/host-state.sh after LOG}
    # the install looked over itself, and left no record of an unfinished one
    # (frontend/unfinished.sh)
    if grep -q '^ok: it works: no problem was found' "$log" && [ ! -e /var/backups/maia-install-unfinished ]; then
        ok "the installer looked over what it installed, and found no problem"
    else
        fail "the installer found a problem in what it installed, or did not look:"
        sed -n '/^==> Looking over what/,/^==> /p' "$log" | head -n 40
        [ ! -e /var/backups/maia-install-unfinished ] || cat /var/backups/maia-install-unfinished
    fi
    if [ "$debian" = 1 ]; then
        if locale -a | grep -q -i '^de_DE\.utf'; then ok "the host's own language is still here"; else fail "the host's own language, de_DE.UTF-8, is gone: $(locale -a | tr '\n' ' ')"; fi
        if locale -a | grep -q -i '^en_US\.utf'; then ok "and en_US.UTF-8"; else fail "en_US.UTF-8 is missing"; fi
    fi
    # the ports, and the firewall
    ports=
    has scan && ports="25"
    has web && ports="$ports 80 443"
    if has scan && grep -q '^DELIVERY=local' installer.tmpl; then ports="$ports 587 465 143 993 110 995"; fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        grep -q 'on this host lets in what Maia needs: ports' "$log" && ok "the installer says that the firewall lets the ports in" || fail "the installer does not say that the firewall lets the ports in"
        for p in $ports; do
            case "$p" in 25) s=smtp ;; 80) s=http ;; 443) s=https ;; 465) s=smtps ;; 587) s=smtp-submission ;; 143) s=imap ;; 993) s=imaps ;; 110) s=pop3 ;; 995) s=pop3s ;; esac
            if firewall-cmd -q --query-service="$s" && firewall-cmd -q --permanent --query-service="$s"; then ok "firewalld lets $s in, now and after a reboot"; else fail "firewalld does not let $s in: $(firewall-cmd --list-services)"; fi
        done
    elif [ -n "$ports" ]; then
        if grep -q 'OPEN THESE PORTS YOURSELF' "$log" && grep -q 'the installer did not touch' "$log"; then ok "the installer says that the ports are not opened, and why"; else fail "the installer does not say that the ports are not opened"; fi
        for p in $ports; do
            grep -q "^\*\*\* *$p/tcp " "$log" && ok "it names port $p" || fail "it does not name port $p"
        done
        if [ "$os" = Linux ]; then
            if systemctl -q is-enabled firewalld 2>/dev/null; then fail "firewalld is set to start at boot, and was not"; else ok "it turned no firewall on"; fi
        fi
    fi
    if [ "$os" = FreeBSD ]; then
        # (once each: rc.conf had said no to the first)
        for s in postfix clamav_clamd; do
            has scan || continue
            if service "$s" enabled && [ "$(grep -c "^${s}_enable=" /etc/rc.conf)" = 1 ]; then ok "$s is set to start, in one line of rc.conf"; else fail "$s is not set to start, or by more than one line: $(grep "${s}_enable" /etc/rc.conf | tr '\n' ' ')"; fi
        done
    fi
    if has scan; then
        case "$os" in
        FreeBSD) sa=/usr/local/etc/mail/spamassassin; fresh=clamav_freshclam ;;
        NetBSD) sa=/usr/pkg/etc/spamassassin; fresh=freshclamd ;;
        OpenBSD) sa=/etc/mail/spamassassin; fresh=freshclam ;;
        *) sa=/etc/mail/spamassassin; fresh=clamav-freshclam ;;
        esac
        case "$os" in
        FreeBSD) service "$fresh" onestatus && service "$fresh" enabled ;;
        NetBSD) "/etc/rc.d/$fresh" onestatus ;;
        OpenBSD) rcctl check "$fresh" && rcctl ls on | grep -q -x "$fresh" ;;
        *) systemctl -q is-active "$fresh" && systemctl -q is-enabled "$fresh" ;;
        esac >/dev/null 2>&1 && ok "$fresh keeps ClamAV's signatures up to date" || fail "$fresh does not run, or not after a reboot"
        # maiad's pid file is written when it has started
        pid=/var/run/maia/maiad.pid
        _n=0; until [ -s "$pid" ] || [ "$_n" -ge 60 ]; do sleep 1; _n=$((_n + 1)); done
        got=$(perl -e 'my @t = map { (stat $_)[9] // exit } @ARGV; print $t[0] - $t[1]' "$pid" "$sa/clamav.cf")
        case "$got" in
        '') fail "maiad does not run, or $sa/clamav.cf is missing" ;;
        -*) fail "maiad started ${got#-} s before Maia's rules for SpamAssassin were there" ;;
        *) ok "maiad started after Maia's rules for SpamAssassin were there" ;;
        esac
    fi
    ;;
*) echo "host-state.sh: before or after, not $what" >&2; exit 2 ;;
esac
exit "$failures"
