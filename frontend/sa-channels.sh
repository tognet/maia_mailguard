# sa-channels.sh: more rules for SpamAssassin, from the channels that others
# publish, KAM's among them (docs/sa-channels.txt).
#
# ./install --sa-add-channel=NAME and --sa-remove-channel=NAME, on a host that
# has Maia, run it from the top of the source tree, as root:
#
#   sh frontend/sa-channels.sh add NAME...
#   sh frontend/sa-channels.sh remove NAME...
#
# The installers read it, after installer-lib.sh, and call sa_channels_setup
# at their end: the channels a new install is to have, from the option, or
# from the line SA_CHANNELS in installer.tmpl.
#
# NAME is a channel that this source tree knows (files/sa-channels/NAME.conf),
# or a publisher's own channel file, by its full path. The file goes into
# maia-channels in SpamAssassin's settings folder; files/maia-sa-update goes
# to /usr/local/sbin, and root's crontab runs it each night in place of
# sa-update. When the last channel is removed, all of that goes again.

sa_channels_updater=/usr/local/sbin/maia-sa-update

# sa_channels_known: the names of those in this source tree, on one line
sa_channels_known() {
  for _k in files/sa-channels/*.conf; do basename "$_k" .conf; done | tr '\n' ' ' | sed 's/ $//'
}

# sa_channel_file NAME: the channel file NAME stands for, or nothing
sa_channel_file() {
  case "$1" in
  */*) [ -f "$1" ] && echo "$1" ;;
  *[!A-Za-z0-9._-]* | '') ;;
  *) [ -f "files/sa-channels/$1.conf" ] && echo "files/sa-channels/$1.conf" ;;
  esac
  return 0
}

# sa_channels_here: this host has channels that were added
sa_channels_here() {
  for _h in "$cron_sa"/maia-channels/*.conf; do [ -f "$_h" ] && return 0; done
  return 1
}

# sa_channels_cron WANT: root's crontab runs maia-sa-update each night where
# it ran sa-update (WANT is on), or sa-update again (off). A line that runs
# sa-update with options is the site's own, and is left.
sa_channels_cron() {
  command -v crontab >/dev/null 2>&1 || return 1
  _ct=$(mktemp /tmp/maia-crontab.XXXXXX) || return 1
  cron_lines root >"$_ct"
  if [ "$1" = on ]; then
    _old='(?<![\w-])sa-update' _new=$sa_channels_updater
  else
    _old='maia-sa-update' _new=$(PATH=$cron_path:$PATH command -v sa-update)
    [ -n "$_new" ] || _new=sa-update
  fi
  if OLD=$_old NEW=$_new perl -pe 'next if /^\s*#/; s{(?<=\s)\S*?$ENV{OLD}(?=\s*(?:$|[>&|;]|[12]>))}{$ENV{NEW}}' "$_ct" >"$_ct.new" \
      && ! cmp -s "$_ct" "$_ct.new"; then
    crontab -u root "$_ct.new" || warn "root's crontab could not be written"
  fi
  rm -f "$_ct" "$_ct.new"
  if [ "$1" = on ]; then
    cron_lines root | grep -q '^[^#]*maia-sa-update' || return 1
  fi
  return 0
}

# sa_channels_update: the rules, now, with what maia-sa-update says; then a
# maiad that runs is restarted, if there are new ones. Status 1 when not all
# could be updated.
sa_channels_update() {
  _sc=$(mktemp /tmp/maia-sa-channels.XXXXXX) || return 1
  # (what goes wrong is said, and that the nightly job tries again)
  quietly_ok=0 quietly_fine="0 1 4" quietly "SpamAssassin's rules, and the channels'" sh -c '"$1" >"$2" 2>&1' sh "$sa_channels_updater" "$_sc"
  _st=$?
  sed 's/^maia-sa-update: //' "$_sc" | while IFS= read -r _l; do echo "  $_l"; done
  _bad=0
  grep -q -i -e 'could not be updated' -e 'did not answer' -e 'is not used' -e 'wait until' "$_sc" && _bad=1
  rm -f "$_sc"
  if [ "$_st" = 0 ] && [ "${1:-restart}" = restart ]; then
    sh -c "$cron_restart" && ok "maiad reads the new rules: it was restarted, where it runs"
  fi
  [ "$_bad" = 0 ]
}

# sa_channel_add NAME: its file, and what updates it, put in place; nothing is
# fetched yet
sa_channel_add() {
  _file=$(sa_channel_file "$1")
  if [ -z "$_file" ]; then
    case "$1" in
    */*) fail "$1 is not there" ;;
    *) fail "there is no channel $1 here: $(sa_channels_known); or give a publisher's own channel file, by its full path" ;;
    esac
    return 1
  fi
  if ! _what=$(sh files/maia-sa-update --check "$_file" 2>&1); then
    fail "$_what"
    return 1
  fi
  _nm=$(basename "$_file" .conf)
  case "$_nm" in
  *[!A-Za-z0-9._-]*) fail "$_file: a channel file's name may have letters, digits and . _ - alone"; return 1 ;;
  esac
  # (the same channel in another file: one of them would not be used)
  _twin=$(sh files/maia-sa-update --list | awk -v n="$_nm" -v c="${_what%%,*}" '$2 == c && $1 != n { print $1 }' | head -n 1)
  if [ -n "$_twin" ]; then
    fail "the channel ${_what%%,*} is here already, as $_twin"
    return 1
  fi
  mkdir -p "$cron_sa/maia-channels" /usr/local/sbin \
    && cp "$_file" "$cron_sa/maia-channels/$_nm.conf" && chmod 644 "$cron_sa/maia-channels/$_nm.conf" \
    && cp files/maia-sa-update "$sa_channels_updater" && chown 0:0 "$sa_channels_updater" && chmod 755 "$sa_channels_updater" \
    || { fail "the channel's file or maia-sa-update could not be put in place"; return 1; }
  ok "the channel $_nm is added: $_what"
}

# sa_channels_nightly: cron runs maia-sa-update from now on
sa_channels_nightly() {
  if sa_channels_cron on; then
    ok "root's crontab runs maia-sa-update each night, for SpamAssassin's rules and the channels'"
  else
    warn "root's crontab runs no maia-sa-update: have it run $sa_channels_updater"
    warn "each night in place of sa-update (docs/sa-channels.txt)"
    return 1
  fi
}

# sa_channels_gone: with no channel left, sa-update by itself again
sa_channels_gone() {
  sa_channels_here && return 0
  sa_channels_cron off
  rmdir "$cron_sa/maia-channels" 2>/dev/null
  rm -f "${sa_channels_updater:?}"
  ok "no channel is left: root's crontab runs sa-update by itself again"
}

# sa_channels_setup: for the installers, once cron's jobs are set up: the
# channels the option names (MAIA_SA_CHANNELS) and installer.tmpl's line
# SA_CHANNELS. What a --rescue left is seen to as well: channels that are
# still here are updated from now on as before, and rules whose channel is
# gone are removed.
sa_channels_setup() {
  wants_scripts || return 0
  [ -n "${cron_sa:-}" ] || cron_values
  _add="${MAIA_SA_CHANNELS:-} $(tmpl SA_CHANNELS)"
  _left=$(ls -d /var/lib/spamassassin/.maia-channels /var/db/spamassassin/.maia-channels /var/spamassassin/.maia-channels 2>/dev/null)
  if [ -z "$(echo "$_add" | tr -d ' ')" ] && ! sa_channels_here && [ -z "$_left" ]; then
    return 0
  fi
  stage "More rules for SpamAssassin"
  slow
  for _n in $_add; do sa_channel_add "$_n"; done
  if sa_channels_here; then
    cp files/maia-sa-update "$sa_channels_updater" && chmod 755 "$sa_channels_updater"
    sa_channels_nightly
    sa_channels_update || warn "not all of the rules above could be fetched now: the nightly job tries again"
  elif [ -n "$_left" ]; then
    # (what is left of an install that had channels)
    cp files/maia-sa-update "$sa_channels_updater" && chmod 755 "$sa_channels_updater"
    sa_channels_update
    sa_channels_gone
  fi
  return 0
}

# ------------------------------------------------------ run by itself
case "$0" in
*sa-channels.sh)
  _os=$(uname | tr '[:upper:]' '[:lower:]')
  if [ ! -f "$_os/scripts/installer-lib.sh" ] || [ ! -f files/maia-sa-update ]; then
    echo "Run this from the top of the Maia source tree." >&2
    exit 1
  fi
  . "./$_os/scripts/installer-lib.sh"
  cron_values
  PATH=$cron_path:$PATH
  export PATH
  _do=${1:-}
  case "$_do" in
  add | remove) shift ;;
  *) echo "usage: sh frontend/sa-channels.sh add|remove NAME..." >&2; exit 2 ;;
  esac
  [ "$(id -u)" = 0 ] || { fail "run this as root"; exit 1; }
  if ! command -v sa-update >/dev/null 2>&1; then
    fail "SpamAssassin is not on this host: channels are for each host that scans mail"
    exit 1
  fi
  _status=0
  if [ "$_do" = add ]; then
    stage "More rules for SpamAssassin"
    _added=0
    for _n in "$@"; do
      if sa_channel_add "$_n"; then _added=1; else _status=1; fi
    done
    [ "$_added" = 1 ] || exit 1
    sa_channels_nightly || _status=1
    slow
    if ! sa_channels_update; then
      warn "not all of the rules above could be fetched now: the nightly job tries again"
      _status=1
    fi
    echo
    echo "Each host of this Maia Mailguard that scans mail has rules of its own: add the"
    echo "channel on each. To take it out again: ./install --sa-remove-channel=NAME"
  else
    stage "Fewer rules for SpamAssassin"
    _removed=0
    for _n in "$@"; do
      _nm=$(basename "$_n" .conf)
      # (by its file's name, or by the channel's own)
      _have=$(sh files/maia-sa-update --list | awk -v n="$_nm" -v c="$_n" '$1 == n || $2 == c { print $1 }' | head -n 1)
      if [ -z "$_have" ]; then
        fail "there is no channel $_n on this host$(sh files/maia-sa-update --list | awk '{ s = s " " $1 } END { if (s) print ": it has" s }')"
        _status=1
        continue
      fi
      rm -f "${cron_sa:?}/maia-channels/${_have:?}.conf" && ok "the channel $_have is taken out"
      _removed=1
    done
    [ "$_removed" = 1 ] || exit 1
    slow
    # (maia-sa-update removes the rules of a channel whose file is gone)
    [ -x "$sa_channels_updater" ] || { cp files/maia-sa-update "$sa_channels_updater" && chmod 755 "$sa_channels_updater"; }
    sa_channels_update || _status=1
    sa_channels_gone
  fi
  exit "$_status"
  ;;
esac
