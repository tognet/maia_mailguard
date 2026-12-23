#!/bin/sh
# frontend/found.sh: Maia Mailguard is on this host already. Shows what was
# found here (upgrade/maia-upgrade.sh --show-roles: the mail server, the scanner,
# the web interface, the database and the maintenance jobs), and asks what
# the installer is here for. Prints the answer:
#
#   upgrade   upgrade what is here (upgrade/maia-upgrade.sh, which shows it
#             again in detail and lets each part be corrected)
#   rescue    start over: what is here is moved aside, and Maia installed
#             as on a new host (the installer's --rescue)
#
# and leaves, with status 1, for the third answer: nothing changes.
# Run by upgrade_if_installed (installer-lib.sh) for an install that is not
# unattended, from the top of the source tree. How it asks is in
# frontend/ui.sh.

. ./frontend/ui.sh

found=$(sh ./upgrade/maia-upgrade.sh --show-roles 2>/dev/null)
[ -n "$found" ] || found="  (what it has could not be listed: the upgrade shows it)"

do=$(ui_menu "Maia Mailguard is on this host already" "This is what was found here:

$found

Is that right? An upgrade keeps these parts and this host's configuration as they are. It shows this again, with its reasons, before it changes anything, and each part can be corrected there." upgrade \
    upgrade "Upgrade what is here" \
    rescue "Start over: move it aside, and install as on a new host" \
    quit "Leave: change nothing") || leave
[ "$do" = quit ] && leave
if [ "$mode" = menus ]; then
    clear >/dev/tty 2>/dev/null || true
fi
printf '%s\n' "$do"
