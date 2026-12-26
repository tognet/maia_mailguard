# frontend/sa-pin.sh: what files/spamassassin.pin says, for the installers'
# questions (frontend/questions.sh) and for the installers that install
# SpamAssassin from its own release (linux/scripts/spamassassin-source.sh).
# Read from the top of the source tree.
#
# SpamAssassin's releases reach some systems' packages late, or never: a
# release with security fixes then has to wait for each system's own
# updates. On the systems the pin names, the installer offers to install
# the pinned release itself, from Apache's own download, in place of the
# system's package. Everywhere else the system's package keeps up, and is
# what is installed.

# (MAIA_SPAMASSASSIN_PIN: another pin, in the same form, for a site that
# moves to a release ahead of this source tree, and for the tests)
sa_pin_file=${MAIA_SPAMASSASSIN_PIN:-./files/spamassassin.pin}

# the installer's record of a release it installed, on the host
sa_marker=/etc/maia/spamassassin-source

# sa_pin NAME: the value of NAME in the pin; nothing when it has none
sa_pin() {
  sed -n "s/^$1=//p" "$sa_pin_file" 2>/dev/null | head -n 1
}

# sa_system: this system as the pin names systems, ID-MAJOR from
# /etc/os-release ("debian-13", "rocky-9"); nothing where there is no such
# file
sa_system() {
  [ -r /etc/os-release ] || return 0
  (
    . /etc/os-release
    [ -n "${ID:-}" ] && echo "$ID-$(echo "${VERSION_ID:-}" | sed 's/[^0-9].*//')"
  )
}

# sa_source_offered: this system is one where the installer offers the
# pinned release (SYSTEMS in the pin)
sa_source_offered() {
  _sys=$(sa_system)
  [ -n "$_sys" ] || return 1
  case " $(sa_pin SYSTEMS) " in
  *" $_sys "*) return 0 ;;
  esac
  return 1
}

# sa_package_version: the version of SpamAssassin in the system's own
# package: the one installed, else the one apt would install; nothing when
# neither can be told
sa_package_version() {
  if command -v dpkg-query >/dev/null 2>&1; then
    _v=$(dpkg-query -W -f '${Status} ${Version}\n' spamassassin 2>/dev/null | sed -n 's/^install ok installed //p')
    [ -n "$_v" ] || _v=$(apt-cache policy spamassassin 2>/dev/null | sed -n 's/^ *Candidate: //p' | grep -v '(none)')
  elif command -v rpm >/dev/null 2>&1; then
    # (the one installed only: asking the package manager what it would
    # install takes it a while, with nothing to show meanwhile)
    _v=$(rpm -q --qf '%{VERSION}\n' spamassassin 2>/dev/null | grep '^[0-9]')
  else
    _v=
  fi
  # (the upstream version: without Debian's epoch and revision)
  echo "$_v" | sed 's/^[0-9]*://; s/[-+~].*//' | head -n 1
}

# sa_package_needed_by: the installed packages, other than SpamAssassin's
# own, that need the system's package of it: with one of them here, the
# package cannot be removed, and the pinned release is not offered
sa_package_needed_by() {
  if command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W -f '${db:Status-Abbrev}|${Package}|${Depends}, ${Pre-Depends}\n' 2>/dev/null \
      | awk -F'|' '$1 ~ /^ii/ && $3 ~ /(^|[ ,|])spamassassin([ ,(|]|$)/ { print $2 }' \
      | grep -v -x -e spamassassin -e sa-compile -e spamd -e spamc
  elif command -v rpm >/dev/null 2>&1; then
    rpm -q --whatrequires spamassassin 2>/dev/null | grep -v -e '^no package requires' -e '^spamassassin-'
  fi
  return 0
}

# sa_perl_version: the version of the SpamAssassin Perl finds, and where
sa_perl_version() {
  perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}, "\n"' 2>/dev/null
}

# sa_source_here: SpamAssassin on this host is a release the installer
# installed, under /usr/local, in the package's place (its record says so,
# and that is where Perl finds it)
sa_source_here() {
  [ -f "$sa_marker" ] || return 1
  case "$(sa_perl_version | cut -d ' ' -f 2)" in
  /usr/local/*) return 0 ;;
  esac
  return 1
}

# sa_source_current: the release the installer installed here is the one the
# pin names, with the pin's fix added (its record says which it has), or a
# newer one: there is nothing to install. Not so where the pin has a fix
# that the release here was built without, though its number is the same.
sa_source_current() {
  _h=$(sa_perl_version | cut -d ' ' -f 1)
  _w=$(sa_pin VERSION)
  sa_older "$_h" "$_w" && return 1
  [ "$_h" = "$_w" ] || return 0
  _fix=$(sa_pin PATCH)
  [ -z "$_fix" ] || [ "$(sed -n 's/^PATCH=//p' "$sa_marker" 2>/dev/null | head -n 1)" = "$_fix" ]
}

# sa_older HAVE THAN: release HAVE is older than release THAN (also when
# HAVE is not known)
sa_older() {
  [ -n "$1" ] || return 0
  # (part by part, as numbers; sort -V is not everywhere: NetBSD has none)
  echo "$1 $2" | awk '{
    n = split($1, a, "."); m = split($2, b, ".")
    for (i = 1; i <= n || i <= m; i++) {
      if (a[i] + 0 < b[i] + 0) { older = 1; break }
      if (a[i] + 0 > b[i] + 0) break
    }
    exit !older
  }'
}
