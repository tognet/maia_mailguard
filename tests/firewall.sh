#!/bin/sh
# firewall.sh: frontend/firewall.sh, which the installers end with (the ports
# that have to be open) and ./install --check goes by, with stand-ins for the
# firewalls' own commands. It needs neither root nor a firewall, and changes
# none. The install tests run it with a real one (tests/linux/install-and-test.sh).
#
#   sh tests/firewall.sh
set -u
cd "$(dirname "$0")/.." || exit 2
top=$PWD
. ./linux/scripts/installer-lib.sh
. ./frontend/firewall.sh
failures=0
t_ok()   { echo "ok   - $*"; }
t_fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/firewall-test.XXXXXX) || exit 2
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
FW="$work/state"; export FW
REAL_PATH=$PATH; export REAL_PATH

# ---------------------------------------------- stand-ins for the commands
# firewalld's: its services are files $FW/now-SERVICE and $FW/boot-SERVICE;
# it runs where $FW/running is there. --add-service=no-such fails.
cat >"$work/firewall-cmd" <<'FAKE'
#!/bin/sh
kind=now
for a in "$@"; do
    case "$a" in
    --state) [ -e "$FW/running" ]; exit ;;
    --permanent) kind=boot ;;
    --get-active-zones) printf 'public (default)\n  interfaces: eth0\ntrusted-lan\n  sources: 10.0.0.0/8\n'; exit 0 ;;
    --get-default-zone) echo public; exit 0 ;;
    --zone=*) zone=${a#*=} ;;
    --list-all) echo "$zone"; echo "  target: $(cat "$FW/target" 2>/dev/null || echo default)"; exit 0 ;;
    --query-service=*) [ "$zone" = public ] && [ -e "$FW/$kind-${a#*=}" ]; exit ;;
    --query-port=*) [ "$zone" = public ] && [ -e "$FW/$kind-$(echo "${a#*=}" | tr / -)" ]; exit ;;
    --add-service=*) [ ! -e "$FW/broken" ] || exit 13; : >"$FW/$kind-${a#*=}" ;;
    esac
done
FAKE
sed 's/^kind=now/kind=boot/' "$work/firewall-cmd" >"$work/firewall-offline-cmd"
# ufw's: $FW/ufw is what "ufw status" says
cat >"$work/ufw" <<'FAKE'
#!/bin/sh
case "$*" in
"status verbose") sed 's/^Status: active$/Status: active\nDefault: deny (incoming), allow (outgoing), disabled (routed)/' "$FW/ufw" ;;
status) cat "$FW/ufw" ;;
"app info Apache Full") printf 'Profile: Apache Full\nTitle: Web Server (HTTP,HTTPS)\nDescription: Apache v2 is the next generation of the 80s\n\nPorts:\n  80,443/tcp\n' ;;
"app info Postfix") printf 'Profile: Postfix\nTitle: Mail server (SMTP)\nDescription: Postfix is a mail server\n\nPort:\n  25/tcp\n' ;;
*) exit 1 ;;
esac
FAKE
# systemctl's: $FW/enabled when firewalld starts with the next boot
printf '#!/bin/sh\ncase "$*" in *is-enabled*firewalld*) [ -e "$FW/enabled" ] ;; *) exit 1 ;; esac\n' >"$work/systemctl"
printf '#!/bin/sh\ncat "$FW/pf" 2>/dev/null\n' >"$work/pfctl"
printf '#!/bin/sh\necho "${FAKE_OS:-Linux}"\n' >"$work/uname"
chmod 755 "$work"/firewall-cmd "$work"/firewall-offline-cmd "$work"/ufw "$work"/systemctl "$work"/pfctl "$work"/uname

# host OS COMMAND...: a host with these commands, and nothing set
host() {
    FAKE_OS=$1; export FAKE_OS
    shift
    rm -rf "${work:?}/bin" "${work:?}/state"; mkdir "$work/bin" "$work/state"
    for c in uname systemctl "$@"; do cp "$work/$c" "$work/bin/"; done
    # the system's own commands, without its firewalls'
    for c in grep sed awk cut tr sort cat rm mktemp head tail wc printf fold; do
        printf '#!/bin/sh\nPATH=$REAL_PATH; export PATH\nexec %s "$@"\n' "$c" >"$work/bin/$c"
    done
    chmod 755 "$work"/bin/*
}
# run COMMAND...: with this host's commands alone, in a folder with its
# installer.tmpl
run() { ( cd "$work" && PATH=$work/bin && export PATH && "$@" ); }
is() { if [ "$1" = "$2" ]; then t_ok "$3"; else t_fail "$3: got \"$1\", not \"$2\""; fi; }
says() { if grep -q -F -e "$1" "$work/out"; then t_ok "$2"; else t_fail "$2: it does not say \"$1\""; sed 's/^/  /' "$work/out"; fi; }
says_not() { if grep -q -F -e "$1" "$work/out"; then t_fail "$2: it says \"$1\""; else t_ok "$2"; fi; }
parts() { printf 'HOST=mx\nPARTS=%s\nDELIVERY=%s\n' "$1" "$2" >"$work/installer.tmpl"; }

# ------------------------------------------------------- which one is here
host Linux;                                       is "$(run fw_what)" none "no firewall"
host Linux firewall-cmd;                          is "$(run fw_what)" firewalld-off "firewalld, off"
: >"$FW/enabled";                                 is "$(run fw_what)" firewalld-boot "firewalld, off until the next boot"
: >"$FW/running";                                 is "$(run fw_what)" firewalld "firewalld, running"
host Linux ufw; echo "Status: inactive" >"$FW/ufw"; is "$(run fw_what)" ufw-off "ufw, off"
echo "Status: active" >"$FW/ufw";                 is "$(run fw_what)" ufw "ufw, on"
host Linux ufw firewall-cmd; echo "Status: active" >"$FW/ufw"; is "$(run fw_what)" ufw "ufw on, and firewalld off beside it"
host FreeBSD pfctl; echo "Status: Enabled for 3 days" >"$FW/pf"; is "$(run fw_what)" pf "pf, on"
echo "Status: Disabled" >"$FW/pf";                is "$(run fw_what)" none "pf, off"

# ---------------------------------------------------- which ports, by parts
is "$(fw_ports 1 1 0 | fw_list 1 " ")" "25 80 443" "the ports of mail and the web interface"
is "$(fw_ports 1 0 1 | fw_list 1 " ")" "25 587 465 143 993 110 995" "those of a host with mailboxes"
is "$(fw_ports 0 0 0)" "" "none, for a host with the maintenance jobs alone"

# ---------------------------------------------------- firewalld, running
host Linux firewall-cmd firewall-offline-cmd; : >"$FW/running"; : >"$FW/boot-http"; : >"$FW/now-http"
parts "database mx scan web cron" local
run firewall_summary >"$work/out" 2>&1
says "lets in what Maia needs: ports 25, 80, 443, 587, 465, 143, 993, 110, 995" "firewalld runs: the ports are opened, and said"
says_not "OPEN THESE PORTS" "and are not left to the administrator"
is "$(cd "$FW" && ls | grep -c -e '^now-' -e '^boot-')" 18 "each now, and from the next boot on"
host Linux firewall-cmd firewall-offline-cmd; : >"$FW/running"; : >"$FW/broken"
run firewall_summary >"$work/out" 2>&1
says "OPEN THESE PORTS YOURSELF" "firewalld runs, and refuses: said, where it cannot be missed"
says "firewall-cmd --permanent --add-service=smtp --add-service=http" "with the command"

# ------------------------------------------- firewalld, not running: left so
host Linux firewall-cmd firewall-offline-cmd
parts "database mx scan web cron" none
run firewall_summary >"$work/out" 2>&1
says "OPEN THESE PORTS YOURSELF: the installer has not done it" "firewalld is off: the ports are the administrator's"
says " 25/tcp   mail from other mail servers" "port 25 is named"
says " 80/tcp   the web interface" "and port 80"
says_not "587/tcp" "and not those of mailboxes, which this host has none of"
says "turned none on: a mistake there can lock you out of the host" "and why the installer does not do it"
sed 's/^\*\*\* *//' "$work/out" | tr -d '\n' | sed 's/ \\/ /g' >"$work/out1"; grep -q -F -e "firewall-offline-cmd --add-service=smtp --add-service=http --add-service=https" "$work/out1" \
    && t_ok "with the command for a firewalld that is off, all of it" || t_fail "the command for a firewalld that is off is not whole: $(cat "$work/out1")"
says "firewall-offline-cmd --add-service=smtp" "with the command for a firewalld that is off"
says "see that it lets your SSH in" "and a word on SSH"
is "$(cd "$FW" && ls)" "" "and nothing of firewalld's was changed"
: >"$FW/enabled"
run firewall_summary >"$work/out" 2>&1
says "STARTS WITH THE NEXT BOOT" "firewalld that starts with the next boot: said"
: >"$FW/boot-smtp"; : >"$FW/boot-80-tcp"; : >"$FW/boot-https"
run firewall_summary >"$work/out" 2>&1
says "firewalld on this host lets in what Maia needs: ports 25, 80, 443" "and nothing is left to do where it lets them in then"
rm -f "$FW"/boot-*; echo ACCEPT >"$FW/target"
run firewall_summary >"$work/out" 2>&1
says "firewalld on this host lets in what Maia needs" "nor in a zone that accepts everything"

# --------------------------------------------------------------------- ufw
host Linux ufw
cat >"$FW/ufw" <<'UFW'
Status: active

To                         Action      From
--                         ------      ----
22/tcp                     ALLOW       Anywhere
Apache Full                ALLOW       Anywhere
25/tcp                     DENY        Anywhere
22/tcp (v6)                ALLOW       Anywhere (v6)
Apache Full (v6)           ALLOW       Anywhere (v6)
UFW
run fw_lets ufw 80 http && t_ok "ufw lets port 80 in, by a program's profile" || t_fail "ufw: port 80 is let in, by a program's profile"
run fw_lets ufw 25 smtp && t_fail "ufw: port 25 is denied" || t_ok "and not port 25, which a rule denies"
run firewall_summary >"$work/out" 2>&1
says "ufw allow 25/tcp" "the command for ufw"
says_not "ufw allow 80/tcp" "for what it does not let in alone"
sed 's/^25.*/Postfix                    ALLOW       Anywhere/' "$FW/ufw" >"$FW/n" && mv "$FW/n" "$FW/ufw"
run firewall_summary >"$work/out" 2>&1
says "ufw on this host lets in what Maia needs: ports 25, 80, 443" "nothing is left to do once ufw lets both in"
sed 's/^Postfix.*/25,587\/tcp                 LIMIT       Anywhere/' "$FW/ufw" >"$FW/n" && mv "$FW/n" "$FW/ufw"
run fw_lets ufw 587 smtp-submission && t_ok "a rule for more than one port" || t_fail "a rule for more than one port is not read"

# ---------------------------------------------------------------------- pf
host FreeBSD pfctl; echo "Status: Enabled for 3 days" >"$FW/pf"
run firewall_summary >"$work/out" 2>&1
says "pass in proto tcp to port { 25 80 443 }" "the line for pf"

# ------------------------------------------- a host that needs none of them
host Linux; parts "database cron" none
run firewall_summary >"$work/out" 2>&1
is "$(cat "$work/out")" "" "a host with neither mail nor the web interface: nothing to say"
# the message is readable on a terminal of 80 columns
host Linux firewall-cmd firewall-offline-cmd; parts "database mx scan web cron" none
run firewall_summary >"$work/out" 2>&1
long=$(awk 'length($0) > 80' "$work/out")
is "$long" "" "no line is longer than 80 columns"

cd "$top" || exit 2
[ "$failures" = 0 ] && echo "all checks passed" || echo "$failures check(s) failed"
[ "$failures" = 0 ]
