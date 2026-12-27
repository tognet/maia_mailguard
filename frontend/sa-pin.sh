# frontend/sa-pin.sh: what files/spamassassin.pin says, for the installers'
# questions (frontend/questions.sh) and for what installs SpamAssassin from
# its own release (frontend/sa-source.sh). Read from the top of the source
# tree.
#
# Maia Mailguard installs one release of SpamAssassin on every system, the
# one the pin names, from Apache's own download and with the fixes of
# SpamAssassin's own that the release does not have yet, in place of the
# system's package. The systems' packages have it late, or never, and none
# has the fixes.

. ./frontend/sa-system.sh

# (MAIA_SPAMASSASSIN_PIN: another pin, in the same form, for a site that
# moves to a release ahead of this source tree, and for the tests)
sa_pin_file=${MAIA_SPAMASSASSIN_PIN:-./files/spamassassin.pin}

# sa_pin NAME: the value of NAME in the pin; nothing when it has none
sa_pin() {
  sed -n "s/^$1=//p" "$sa_pin_file" 2>/dev/null | head -n 1
}

# sa_source_offered: the installer installs the pinned release on this
# system: it has a package manager this knows, and the pin names a release
sa_source_offered() {
  [ -n "$sa_pm" ] && [ -n "$(sa_pin VERSION)" ]
}

# sa_package_ahead VERSION: the system's package, of that version, is newer
# than the pin's release (or is that release, where the pin adds no fixes to
# it): it is what is used then
sa_package_ahead() {
  [ -n "$1" ] || return 1
  _w=$(sa_pin VERSION)
  sa_older "$1" "$_w" && return 1
  [ -z "$(sa_pin PATCH)" ] || sa_older "$_w" "$1"
}

# sa_source_here: SpamAssassin on this host is a release the installer
# installed, in the package's place: its record says so, that is where Perl
# finds it, and it is not the package's (FreeBSD and OpenBSD have the
# package's in the same place)
sa_source_here() {
  [ -f "$sa_marker" ] || return 1
  _lib=$(sa_lib)
  [ -n "$_lib" ] || return 1
  case "$(sa_perl_version | cut -d ' ' -f 2)" in
  "$_lib"/*) ;;
  *) return 1 ;;
  esac
  case "$sa_pm" in
  pkg | pkg_add) if sa_package_installed; then return 1; fi ;;
  esac
  return 0
}

# sa_no_package: the lists of packages (linux/packages/, and the BSDs'
# scanner-packages.sh) leave the system's package of SpamAssassin out: a
# release is here in its place, or the upgrade is about to install it again
# for a newer Perl (sa_do, upgrade/maia-upgrade.sh)
sa_no_package() {
  [ "${sa_do:-}" = again ] || sa_source_here
}

# sa_source_current: the release the installer installed here is the one the
# pin names, with the pin's fixes added (its record says which it has), or a
# newer one: there is nothing to install. Not so where the pin has fixes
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
