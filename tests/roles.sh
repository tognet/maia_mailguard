#!/bin/sh
# roles.sh: the upgrade's and the check's question about what this host does
# for Maia (upgrade/roles.sh), for hosts with every choice of Maia's parts,
# each in use or not: as text, and as a list to tick.
#
#   sh tests/roles.sh [SHELL...]
#
# Each SHELL reads the upgrade's own functions as the upgrade does, with set -u,
# where a variable that was never set ends it. Without one it is sh, which is
# what runs the upgrade, and on Linux dash, bash, mksh and ksh too, as far as
# they are here: other systems' sh. (Not on NetBSD, whose ksh, which is not its
# sh, takes "$@" with nothing in it for a variable that is not set.) No Maia, no database and no mail server
# is needed, and nothing is changed. It exits with the number of failed checks.
set -u
cd "$(dirname "$0")/.." || exit 2
tree=$(pwd)
failures=0
ok()   { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/roles.XXXXXX) || exit 2
trap 'rm -rf "$work"' EXIT
if [ "$#" = 0 ]; then
    set -- sh
    [ "$(uname -s)" != Linux ] || for s in dash bash mksh ksh; do command -v "$s" >/dev/null 2>&1 && set -- "$@" "$s"; done
fi

# the box: keeps the lines it was given, and prints the parts that are ticked,
# as they came
mkdir "$work/frontend"
cat >"$work/frontend/ask.sh" <<'BOX'
[ "$1" = parts ] || exit 1
cat "$3" >box-text
shift 3
: >box-lines
while [ "$#" -ge 3 ]; do
    echo "$1|$3|$2" >>box-lines
    [ "$3" = on ] && echo "$1"
    shift 3
done
exit 0
BOX

# the upgrade's part, with what it finds on a host given: PARTS and USED, and
# WAY (menus or text) and FOR (upgrade or check)
cat >"$work/host" <<HOST
set -u
. $tree/upgrade/roles.sh
HOST
cat >>"$work/host" <<'HOST'
has() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }
has "$PARTS" scan && has_scanner=1 || has_scanner=0
has "$PARTS" cron && has_scripts=1 || has_scripts=0
web_here=; web_left=
has "$PARTS" web && web_here=/var/www/html/maia
from_legacy=0; scan_conf=/etc/maia/maiad.conf; scripts_here=/var/lib/maia/scripts
db_file=; tmp=.; UNATTENDED=0; roles_for=$FOR; roles_by=
up_menus=0; [ "$WAY" = menus ] && up_menus=1
maiad_enabled() { has "$USED" scan; }
maiad_running() { has "$USED" scan; }
cron_runs() { has "$USED" cron && echo "the crontab of maia"; }
web_served() { has "$USED" web && echo "Apache serves it (/etc/apache2/conf-enabled/maia.conf)"; }
mx_find() { role_mx=0; mx_local=0; why_mx="no Postfix here"; }
stage() { echo "==> $*"; }
ask() { printf '%s ' "$*"; }
warn() { echo "warning: $*"; }
question() { echo "asked: $*"; return 0; }
up_left() { echo "left"; exit 9; }
roles_find
roles_confirm
echo
echo "roles: $role_scan$role_web$role_cron"
HOST

for sh in "$@"; do
    n=0 wrong=0
    for parts in "" scan web cron "scan web" "scan cron" "web cron" "scan web cron"; do
        for used in "" "$parts" scan web cron; do
            # (what is in use is here)
            case " $parts " in *" $used "* | "$used") ;; *) continue ;; esac
            want=
            for p in scan web cron; do
                case " $used " in *" $p "*) want="${want}1" ;; *) want="${want}0" ;; esac
            done
            for way in menus text; do
                for for in upgrade check; do
                    n=$((n + 1))
                    ( cd "$work" && rm -f box-lines && PARTS=$parts USED=$used WAY=$way FOR=$for "$sh" ./host ) </dev/null >"$work/out" 2>"$work/err"
                    status=$?
                    lines=$(sed 's/|.*//' "$work/box-lines" 2>/dev/null | tr '\n' ' ')
                    # (the list has the parts that are here, and no others)
                    [ "$way" = menus ] && [ -n "$parts" ] && expect="$parts " || expect=
                    if [ "$status" != 0 ] || [ -s "$work/err" ] || ! grep -q "^roles: $want\$" "$work/out" || [ "$lines" != "$expect" ] \
                            || { [ -s "$work/box-lines" ] && grep -q -v '^[a-z]*|o[nf]*|[a-z]*  *[a-z][^|]*: ' "$work/box-lines"; }; then
                        wrong=$((wrong + 1))
                        echo "  $sh, $for, $way: a host with '$parts', of them in use '$used' (status $status):"
                        sed 's/^/    /' "$work/err" "$work/box-lines" 2>/dev/null
                        tail -n 3 "$work/out" | sed 's/^/    /'
                    fi
                done
            done
        done
    done
    [ "$wrong" = 0 ] && ok "$sh: a host with any of Maia's parts, in use or not, is asked about those that are here ($n hosts)" \
        || fail "$sh: $wrong of $n hosts are asked wrong, above"
done
exit "$failures"
