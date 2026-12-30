#!/bin/sh
# services.sh: what the upgrade and ./install --check make of the services
# beside maiad, freshclam and clamd (upgrade/services.sh), and of ports that this host's firewall
# keeps closed (fw_here in frontend/firewall.sh): what the upgrade says of
# them at its end (upgrade/left.sh). With stand-ins for the systems' own
# commands: nothing is started, and no firewall is needed. The upgrade tests
# of every system have the real ones.
#
#   sh tests/services.sh [SHELL...]
#
# Each SHELL runs it, with set -u, as the upgrade does (see tests/roles.sh).
# It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
tree=$(pwd)
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/services.XXXXXX) || exit 2
trap 'rm -rf "$work"' EXIT
if [ "$#" = 0 ]; then
    set -- sh
    [ "$(uname -s)" != Linux ] || for s in dash bash mksh ksh; do command -v "$s" >/dev/null 2>&1 && set -- "$@" "$s"; done
fi

# a host: RUNS, BOOTS and UNITS are the services that run, that are set to
# start at boot, and that there are; JOB is what a job of its has it run;
# ANSWERS the ports that something listens on, FIREWALL and LETS the firewall
# and the ports that it lets in; DOVECOT=maia where the installer set it up
cat >"$work/host" <<HOST
set -u
. $tree/frontend/firewall.sh
. $tree/upgrade/services.sh
. $tree/upgrade/left.sh
HOST
cat >>"$work/host" <<'HOST'
has() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }
warn() { echo "warning: $*"; }
tmp=$W/tmp
dovecot_conf_dir() { echo "$W/dovecot"; }
postconf() { echo cyrus; }
dovecot() { :; }
freshclam() { :; }
systemctl() {
    case "$*" in
    *is-active*) has "$RUNS" "${3%.service}" ;;
    *is-enabled*) has "$BOOTS" "${3%.service}" ;;
    show*) echo "WantedBy=" ;;
    cat*) has "$UNITS" "${2%.service}" ;;
    esac
}
service() { case "$2" in onestatus) has "$RUNS" "$1" ;; enabled) has "$BOOTS" "$1" ;; esac; }
rcctl() { case "$1" in check) has "$RUNS" "$2" ;; ls) echo "$BOOTS" | tr ' ' '\n' ;; esac; }
job_files() { if [ -n "$JOB" ]; then echo "$JOB" >"$tmp/job"; echo "the crontab of root|$tmp/job"; fi; }
fw_answers() { has "$ANSWERS" "$1"; }
fw_what() { echo "$FIREWALL"; }
fw_lets() { has "$LETS" "$2"; }
eval "$DO"
HOST
mkdir "$work/tmp" "$work/dovecot"
OS=linux; W=$work; RUNS=; BOOTS=; UNITS=clamav-freshclam; JOB=; ANSWERS=; FIREWALL=none; LETS=
has_scanner=1; role_scan=1; has_web=1; role_web=1; role_mx=1
export OS W RUNS BOOTS UNITS JOB ANSWERS FIREWALL LETS has_scanner role_scan has_web role_web role_mx

# on COMMAND, with the host's variables before it: what it says, in $work/out
on() { DO=$1; export DO; "$shell" "$work/host" >"$work/out" 2>&1; }
says() { if grep -q -x -F -e "$1" "$work/out"; then ok "$2"; else fail "$2: it does not say \"$1\", but:"; sed 's/^/  /' "$work/out"; fi; }
silent() { if [ ! -s "$work/out" ]; then ok "$1"; else fail "$1: it says:"; sed 's/^/  /' "$work/out"; fi; }
is() { if [ "$(cat "$work/out")" = "$1" ]; then ok "$2"; else fail "$2: it is \"$(cat "$work/out")\", not \"$1\""; fi; }
narrow() { if awk 'length($0) > 80 { exit 1 }' "$work/out"; then ok "$1"; else fail "$1: $(awk 'length($0) > 80' "$work/out")"; fi; }

for shell in "$@"; do
    echo "--- with $shell"
    # ------------------------------------------- ClamAV's new signatures
    # (the variables stay for a function in some shells: they are set for each)
    find='signatures_find; echo "$sig_service/$sig_job/$sig_off"; service_boots clamav-freshclam && echo boots || :'
    RUNS="cron clamav-freshclam"; BOOTS=clamav-freshclam
    on "$find"; is "clamav-freshclam//
boots" "freshclam's service runs"
    on signatures_left; silent "and nothing is said"
    RUNS=cron
    on "$find"; is "//clamav-freshclam
boots" "it is set to start at boot, and does not run: the one that the upgrade starts"
    BOOTS=
    on "$find"; is "//clamav-freshclam" "it does neither"
    on signatures_left
    says "warning: Nothing on this host fetches ClamAV's new signatures: clamav-freshclam" "which is said"
    says "  systemctl enable --now clamav-freshclam" "with the command"
    narrow "within 80 columns"
    JOB='# 7 * * * * root /usr/bin/freshclam'
    on "$find"; is "//clamav-freshclam" "a job that is a comment is none"
    JOB='7 * * * * root /usr/bin/freshclam --quiet'
    on "$find"; is "/the crontab of root/" "a job runs freshclam"
    on signatures_left; silent "and nothing is said"
    JOB=; UNITS=
    on signatures_left
    says "warning: Nothing on this host fetches ClamAV's new signatures: it has no service" "there is no service for it"
    narrow "within 80 columns"
    role_scan=0
    on signatures_left; silent "a host whose maiad is dormant: nothing is said"
    role_scan=1; UNITS=clamav-freshclam
    OS=openbsd
    on signatures_left; says "  rcctl enable freshclam && rcctl start freshclam" "OpenBSD's command"
    BOOTS="clamd freshclam"
    on 'signatures_find; service_boots "$sig_off" && echo "$sig_off"'; is freshclam "OpenBSD's, set to start at boot"
    BOOTS=
    OS=freebsd
    on signatures_left; grep -q '^  sysrc clamav_freshclam_enable=YES && service clamav.freshclam start$' "$work/out" && ok "FreeBSD's command" || { fail "FreeBSD's command:"; cat "$work/out"; }
    OS=netbsd
    on 'service_turn_on freshclamd'; is "echo freshclamd=YES >>/etc/rc.conf && /etc/rc.d/freshclamd start" "NetBSD's command"
    OS=linux

    # ------------------------------------------------------------- clamd
    find='clamd_find; echo "($clamd_off)"'
    rm -rf "$work/clamav"; mkdir "$work/clamav"
    RUNS="cron clamd@scan"; BOOTS="clamav-daemon clamd@scan"
    on "$find"; is "()" "clamd runs, under one of its names"
    on clamd_left; silent "and nothing is said"
    RUNS=cron; BOOTS="cron clamd@scan"
    on "$find"; is "(clamd@scan)" "it is set to start at boot, and does not run: the one that the upgrade starts"
    on "sig_dirs=$work/clamav; clamd_left"
    says "It needs ClamAV's signatures, which freshclam fetches. Once they are here:" "it could not be started, without signatures"
    on "sig_dirs=$work/clamav; sig_tries=1; signatures_come && echo here || echo none"; is none "they are waited for, and not without end"
    : >"$work/clamav/main.cvd"; : >"$work/clamav/daily.cld"
    on "sig_dirs=$work/clamav; signatures_come && echo here || echo none"; is here "they are here"
    on "sig_dirs=$work/clamav; clamd_left"
    says "  systemctl start clamd@scan" "with them, the command is given, and where to see why"
    narrow "within 80 columns"
    BOOTS=
    on "$find"; is "()" "a clamd that is off is left off"
    on clamd_left; silent "and nothing is said"
    OS=openbsd; BOOTS=clamd
    on "sig_dirs=$work/clamav; clamd_left"; says "  rcctl start clamd" "OpenBSD's command"
    OS=freebsd; BOOTS=clamav_clamd
    on "sig_dirs=$work/clamav; clamd_left"; says "  service clamav_clamd start" "FreeBSD's command"
    OS=linux; BOOTS=

    # ------------------------------------- ports that the firewall closes
    FIREWALL=firewalld; LETS="25 80"; ANSWERS="25 80 587 465 143"
    rm -f "$work/dovecot/dovecot.conf"
    on firewall_left; silent "a host without mailboxes, whose ports are let in: nothing is said"
    echo "# Written by Maia's installer" >"$work/dovecot/dovecot.conf"
    on firewall_left
    says "warning: firewalld on this host keeps ports closed that Maia is reached on:" "one with mailboxes, whose ports are not let in"
    says "  587/tcp   mail that mail programs send" "each is named"
    says "  143/tcp   mail programs reading their mail, with IMAP" "those that something answers on"
    if grep -q -e '993/tcp' -e ' 25/tcp' -e ' 80/tcp' "$work/out"; then fail "and no others: $(cat "$work/out")"; else ok "and no others"; fi
    sed 's/ \\$//' "$work/out" | tr -s ' \n' '  ' >"$work/out1"
    if grep -q -F -e "open them: firewall-cmd --permanent --add-service=smtp-submission --add-service=smtps --add-service=imap firewall-cmd --add-service=smtp-submission --add-service=smtps --add-service=imap" "$work/out1"; then
        ok "with the commands, for now and for the next boot"; else fail "the commands: $(cat "$work/out1")"; fi
    narrow "within 80 columns"
    LETS="25 80 587 465 143"
    on firewall_left; silent "they are let in: nothing is said"
    LETS="25 443 587 465 143"; ANSWERS="25 80 443 587 465 143"
    on firewall_left; silent "the web interface with HTTPS alone is as good"
    LETS="25 80 587 465 143"
    on firewall_left; says "  443/tcp   the web interface with HTTPS" "HTTPS that is not let in"
    FIREWALL=firewalld-boot
    on firewall_left
    says "warning: firewalld is off now, starts with the next boot, and then keeps these" "a firewalld that starts with the next boot"
    says "  firewall-offline-cmd --add-service=https" "with its command"
    narrow "within 80 columns"
    FIREWALL=ufw
    on firewall_left; says "  ufw allow 443/tcp" "ufw's command"
    for f in pf firewalld-off none; do
        FIREWALL=$f
        on firewall_left; silent "$f, whose rules are not read: nothing is said"
    done
    FIREWALL=firewalld; role_web=0; role_mx=0
    on firewall_left; silent "a host with neither mail nor the web interface: nothing is said"
    FIREWALL=none; LETS=; ANSWERS=; role_web=1; role_mx=1
done

echo
[ "$failures" = 0 ] && echo "all checks passed" || echo "$failures check(s) failed"
exit "$failures"
