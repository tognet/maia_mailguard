# sa-nightly.sh: what updates SpamAssassin's rules on this host each night,
# and the job for it where nothing does. Read from the top of the source
# tree, after installer-lib.sh, by frontend/sa-channels.sh and the upgrade
# (upgrade/maia-upgrade.sh); and run by itself, as root, it sets the job up:
#
#   sh frontend/sa-nightly.sh
#
# Rules come out on most days, and a host that scans mail has rules of its
# own, so each needs this: it is not one of the maintenance jobs, which one
# host only runs (./install --cron, docs/cronjob.txt). The job is a line in
# root's crontab, which restarts a maiad that runs when there were new rules
# (cron_rules_setup, in installer-lib.sh).
#
# What a host has for it already is looked for where systems and people keep
# such jobs: root's crontab; cron's own files (/etc/crontab, /etc/cron.d);
# the daily scripts (/etc/cron.daily; periodic's, on FreeBSD, where the
# package sa-utils puts one); and systemd's timers. The packages of
# SpamAssassin bring some of these, switched off as a rule: they count when
# they are on, and not when that package is about to be removed.

. ./frontend/sa-system.sh

# (another folder for /, for the tests)
sa_nightly_root=${MAIA_NIGHTLY_ROOT:-}

# sa_names_update FILE [always]: the program that updates the rules, as this
# file names it outside its comments, where that program is there and not
# switched off (always: also where it is not): sa-update, Maia's maia-sa-update, or what
# Debian's and Fedora's packages run it by
sa_names_update() {
  sed -e '/^[[:space:]]*#/d' "$1" 2>/dev/null \
    | grep -o -E '(/[A-Za-z0-9._/-]*/)?(maia-sa-update|sa-update|spamassassin-maint)(\.cron)?' | sort -u \
    | while read -r _w; do
        if [ "${2:-}" = always ]; then
          echo "$_w"
        elif [ "${_w#/}" != "$_w" ]; then
          if [ -f "$sa_nightly_root$_w" ] && ! sa_nightly_off "$sa_nightly_root$_w"; then echo "$_w"; fi
        elif PATH=${cron_path:-/usr/local/bin:/usr/bin}:$PATH command -v "$_w" >/dev/null 2>&1; then
          echo "$_w"
        fi
      done
}

# sa_nightly_one FILE WHERE [LEAVING [PATH]]: a line "KIND WHERE" when that file
# updates the rules: KIND is maia for maia-sa-update, which fetches the
# channels' too, or own. With LEAVING, not when the file (PATH, or WHERE) is
# one of the package of SpamAssassin, which is about to be removed.
sa_nightly_one() {
  _always=
  [ "$2" = "root's crontab" ] && _always=always
  _prog=$(sa_names_update "$1" $_always)
  [ -n "$_prog" ] || return 0
  if [ -n "${3:-}" ] && [ -z "$_always" ] && sa_package_has "${4:-$2}"; then return 0; fi
  if echo "$_prog" | grep -q maia-sa-update; then echo "maia $2"; else echo "own $2"; fi
}

# sa_nightly_off FILE: a job's script that is there, and does nothing here:
# Debian's, which does nothing without CRON=1 (its timer does the work); that
# of FreeBSD's sa-utils, with daily_sa_enable="NO"; and that of Fedora and the
# RHEL family, which their sa-update.timer runs. That timer is on as it comes,
# but the script looks for mimedefang, spamd, amavisd or spampd, and leaves
# the rules alone where it finds none of them: it does not know maiad. With
# SAUPDATE=yes it does not look.
sa_nightly_off() {
  if grep -q '^CRON=0' "$1" 2>/dev/null; then
    ! grep -q '^[[:space:]]*CRON=["'\'']\{0,1\}1' "$sa_nightly_root/etc/default/spamassassin" 2>/dev/null
  elif grep -q 'daily_sa_enable' "$1" 2>/dev/null; then
    cat "$sa_nightly_root/etc/periodic.conf" "$sa_nightly_root/etc/periodic.conf.local" 2>/dev/null \
      | grep '^[[:space:]]*daily_sa_enable=' | tail -n 1 | grep -q -i '=["'\'']\{0,1\}no'
  elif grep -q '^[^#]*SAUPDATE' "$1" 2>/dev/null; then
    ! grep -q '^[[:space:]]*SAUPDATE=["'\'']\{0,1\}yes' "$sa_nightly_root/etc/sysconfig/sa-update" 2>/dev/null
  else
    return 1
  fi
}

# sa_nightly_timers: systemd's timers that are on, one a line
sa_nightly_timers() {
  command -v systemctl >/dev/null 2>&1 || return 0
  {
    systemctl list-unit-files --type=timer --no-legend --no-pager 2>/dev/null | awk '$2 ~ /^enabled/ { print $1 }'
    systemctl list-units --type=timer --state=active --no-legend --no-pager --plain 2>/dev/null | awk '{ print $1 }'
  } | grep '\.timer$' | sort -u
}

# sa_nightly [leaving]: all that updates the rules here, a line for each
# (sa_nightly_one)
sa_nightly() {
  _nt=$(mktemp -d /tmp/maia-nightly.XXXXXX) || return 1
  _lv=${1:-}
  cron_lines root >"$_nt/root"
  sa_nightly_one "$_nt/root" "root's crontab"
  for _nf in /etc/crontab /etc/anacrontab "$sa_nightly_root"/etc/cron.d/* "$sa_nightly_root"/usr/local/etc/cron.d/*; do
    _nf=$sa_nightly_root${_nf#"$sa_nightly_root"}
    if [ -f "$_nf" ]; then sa_nightly_one "$_nf" "${_nf#"$sa_nightly_root"}" "$_lv"; fi
  done
  for _nf in "$sa_nightly_root"/etc/cron.hourly/* "$sa_nightly_root"/etc/cron.daily/* \
      "$sa_nightly_root"/etc/periodic/daily/* "$sa_nightly_root"/usr/local/etc/periodic/daily/* \
      "$sa_nightly_root/etc/daily.local"; do
    [ -f "$_nf" ] || continue
    if [ "${_nf##*/}" != daily.local ] && [ ! -x "$_nf" ]; then continue; fi
    if sa_nightly_off "$_nf"; then continue; fi
    sa_nightly_one "$_nf" "${_nf#"$sa_nightly_root"}" "$_lv"
  done
  sa_nightly_timers | while read -r _tm; do
    # what its service runs; and where that is a script, what the script does
    _un=$(systemctl show -p Unit "$_tm" 2>/dev/null </dev/null | sed -n 's/^Unit=//p')
    [ -n "$_un" ] || _un=${_tm%.timer}.service
    systemctl cat "$_un" 2>/dev/null </dev/null | sed -n 's/^ExecStart[A-Za-z]*=[-@:+!]*//p' >"$_nt/unit"
    for _ex in $(awk '{ print $1 }' "$_nt/unit"); do
      if [ -f "$sa_nightly_root$_ex" ] && head -n 1 "$sa_nightly_root$_ex" 2>/dev/null | LC_ALL=C grep -q '^#!' \
          && ! sa_nightly_off "$sa_nightly_root$_ex"; then
        cat "$sa_nightly_root$_ex" >>"$_nt/unit"
      fi
    done
    _fr=$(systemctl show -p FragmentPath "$_tm" 2>/dev/null </dev/null | sed -n 's/^FragmentPath=//p')
    sa_nightly_one "$_nt/unit" "the timer $_tm" "$_lv" "${_fr:-$_tm}"
  done
  rm -rf "${_nt:?}"
  return 0
}

# sa_nightly_by KIND [leaving]: where they are updated, in words, by KIND
# (maia, own, or any); nothing where they are not
sa_nightly_by() {
  sa_nightly "${2:-}" | awk -v k="$1" 'k == "any" || $1 == k { sub(/^[a-z]+ /, ""); s = s (s == "" ? "" : ", ") $0 } END { if (s != "") print s }'
}

# sa_nightly_ask: the question, with yes as its answer as it comes
sa_nightly_ask() {
  ask "Update SpamAssassin's rules each night, from root's crontab? (Y/n)"
  read -r answer || answer=
  [ -t 0 ] || echo
  case "$answer" in [nN]*) return 1 ;; esac
  return 0
}

# sa_nightly_add: the job: sa-update, or maia-sa-update on a host with
# channels (sa_channels_cron, in frontend/sa-channels.sh)
sa_nightly_add() {
  cron_rules_setup restart || return 1
  if ls "$cron_sa"/maia-channels/*.conf >/dev/null 2>&1; then
    command -v sa_channels_cron >/dev/null 2>&1 || . ./frontend/sa-channels.sh
    sa_channels_cron on || return 1
    ok "it runs maia-sa-update, for the channels' rules too"
  fi
  return 0
}

# ------------------------------------------------------ run by itself
# (once: sa-channels.sh, which this can read, reads this)
case "${sa_nightly_ran:-0}:$0" in
0:*sa-nightly.sh)
  sa_nightly_ran=1
  _os=$(uname | tr '[:upper:]' '[:lower:]')
  if [ ! -f "$_os/scripts/installer-lib.sh" ]; then
    echo "Run this from the top of the Maia source tree." >&2
    exit 1
  fi
  . "./$_os/scripts/installer-lib.sh"
  [ "$(id -u)" = 0 ] || { fail "run this as root"; exit 1; }
  cron_values
  _by=$(sa_nightly_by any)
  if [ -n "$_by" ]; then
    ok "SpamAssassin's rules are updated already, by $_by: nothing was changed"
    exit 0
  fi
  sa_nightly_add
  exit $?
  ;;
esac
