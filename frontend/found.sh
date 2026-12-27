#!/bin/sh
# frontend/found.sh: Maia Mailguard is on this host already. Shows what was
# found here (upgrade/maia-upgrade.sh --show-roles: the mail server, the scanner,
# the web interface, the database and the maintenance jobs), and asks what
# the installer is here for. Prints the answer:
#
#   upgrade   upgrade what is here (upgrade/maia-upgrade.sh, which shows it
#             again in detail and lets each part be corrected)
#   rescue    rescue mode: what is here is moved aside, and Maia installed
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

An upgrade keeps these parts and this host's configuration as they are. If a part is wrong, choose Upgrade: its next screen lets you correct each part before anything changes." upgrade \
    upgrade "Upgrade what is here (each part can be corrected first)" \
    rescue "Rescue mode: move files and config aside, install as if new" \
    quit "Leave: change nothing") || leave
[ "$do" = quit ] && leave
if [ "$mode" = menus ]; then
    clear >/dev/tty 2>/dev/null || true
fi
printf '%s\n' "$do"
