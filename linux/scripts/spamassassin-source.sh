# spamassassin-source.sh: SpamAssassin from its own release, in place of the
# system's package, for the Linux installers of the systems that
# files/spamassassin.pin names. Read from the top of the source tree, after
# installer-lib.sh.
#
# Why: SpamAssassin does Maia's spam scoring, and its releases reach some
# systems' packages late, or never. The pin names one release, with its
# checksum, that the tests have run on, and the systems where the installer
# offers it. Elsewhere the system's package keeps up, and is what is used.
#
# An install with questions asks (frontend/questions.sh), with yes as its
# answer as it comes. An unattended install keeps the system's package,
# unless installer.tmpl has SPAMASSASSIN=source: with no one to show it to,
# the installer does the less intrusive of the two.
#
#   sa_source_wanted     installer.tmpl asks for it (SPAMASSASSIN=source),
#                        or the host has a release installed this way
#   sa_source_install    the release is downloaded and checked, built, and
#                        installed under /usr/local in place of the
#                        system's package, which is removed
#   sa_source_prepare    its two halves, for --rescue (upgrade/rescue.sh),
#   sa_source_put        which has other work to do between them
#
# What sa_source_install does, in this order, so that a host is never left
# without a SpamAssassin:
# 1. It stops if another installed package needs the system's package.
# 2. It downloads the release and its rules from Apache, and checks each
#    against the pin's SHA-256. MAIA_SPAMASSASSIN_URL names another place to
#    get them from first (a mirror, or file:///folder/%s); the checksums are
#    the pin's all the same.
# 3. It adds the pin's fix (PATCH), where the pin has one: a change of
#    SpamAssassin's own that the release does not have yet. Then it builds
#    the release, with the Perl modules the system's packages have: those
#    stay the system's, and get its updates.
# 4. Only then it removes the system's package. Its Perl modules are marked
#    as installed by hand first, so that a later clean-up does not take them.
#    Its settings stay where they are (/etc/spamassassin, or
#    /etc/mail/spamassassin): a file the package takes with it is put back.
# 5. It installs the release under /usr/local, with the settings folder the
#    system has and its rules in /var/lib/spamassassin. The release adds the
#    settings files it has and the folder lacks (v403.pre among them, which
#    loads the handler that reads HTML mail).
# 6. It installs the rules released with it, and then runs sa-update for
#    the current ones.
# 7. It points maia.conf's $sa_learn at /usr/local/bin/sa-learn, and a
#    nightly /usr/bin/sa-update in root's crontab at /usr/local/bin's, and
#    leaves /etc/maia/spamassassin-source, which says which release this is.
#
# On a host that has a release installed this way already, the same steps
# install the pinned release over it when that is newer, or when it is the
# same one with a fix that the release here was built without: there is no
# package to remove then. An older pin leaves a newer release as it is.
# The upgrade does both too, for a host that has Maia already
# (upgrade/maia-upgrade.sh).
#
# If the build fails, nothing has changed and the system's package stays.
# If the install fails after the package was removed, the package is
# installed again.
#
# The release builds spamc and spamd too (its build leaves them out on
# Windows only). Maia uses neither: maiad runs SpamAssassin itself.

. ./frontend/sa-pin.sh

# sa_source_wanted: installer.tmpl asks for the pinned release, or the host
# has a release installed this way already and installer.tmpl says nothing
# of it: it stays one, and moves to the pinned release when that is newer
sa_source_wanted() {
  case "$(tmpl SPAMASSASSIN)" in
  source) return 0 ;;
  '') sa_source_here ;;
  *) return 1 ;;
  esac
}

# sa_confdir: the folder of SpamAssassin's settings on this system
sa_confdir() {
  if [ -d /etc/spamassassin ] && [ ! -h /etc/spamassassin ]; then
    echo /etc/spamassassin
  elif [ -d /etc/mail/spamassassin ]; then
    echo /etc/mail/spamassassin
  elif command -v dpkg-query >/dev/null 2>&1; then
    echo /etc/spamassassin
  else
    echo /etc/mail/spamassassin
  fi
}


# sa_package_installed: the system's package of SpamAssassin is installed
sa_package_installed() {
  if command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W -f '${Status}\n' spamassassin 2>/dev/null | grep -q '^install ok installed'
  else
    rpm -q spamassassin >/dev/null 2>&1
  fi
}

# sa_fetch FILE SHA256 TO: FILE downloaded to TO and checked: from
# MAIA_SPAMASSASSIN_URL if there is one, then Apache's site, then its
# archive. A copy whose checksum is not the pin's is not used.
sa_fetch() {
  for _base in "${MAIA_SPAMASSASSIN_URL:-}" "$(sa_pin URL)" "$(sa_pin ARCHIVE)"; do
    [ -n "$_base" ] || continue
    _url=$(echo "$_base" | sed "s|%s|$1|")
    rm -f "$3"
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL --retry 2 -o "$3" "$_url" 2>/dev/null
    else
      wget -q -O "$3" "$_url" 2>/dev/null
    fi
    [ -s "$3" ] || continue
    if echo "$2  $3" | sha256sum -c - >/dev/null 2>&1; then
      ok "downloaded $1 from ${_url%/*}, and its checksum is the pinned one"
      return 0
    fi
    warn "$1 from ${_url%/*} does not have the pinned checksum: not used"
  done
  rm -f "$3"
  return 1
}

# sa_keep_dependencies: the packages the system's SpamAssassin needs are
# marked as installed by hand: the release needs the same Perl modules, and
# without the package nothing else would hold them
sa_keep_dependencies() {
  if command -v dpkg-query >/dev/null 2>&1; then
    for _p in $(dpkg-query -W -f '${Depends}, ${Recommends}\n' spamassassin 2>/dev/null \
        | tr ',|' '\n\n' | sed 's/([^)]*)//g; s/:any//g; s/[[:space:]]//g' | sort -u); do
      dpkg-query -W -f '${Status}\n' "$_p" 2>/dev/null | grep -q '^install ok installed' || continue
      apt-mark manual "$_p" >/dev/null 2>&1
    done
  else
    _deps=$(rpm -qR spamassassin 2>/dev/null | sed 's/ .*//' | grep -v '^rpmlib(' | sort -u \
      | while read -r _c; do rpm -q --whatprovides --qf '%{NAME}\n' "$_c" 2>/dev/null | grep -v ' '; done | sort -u \
      | grep -v -x spamassassin)
    # shellcheck disable=SC2086
    [ -n "$_deps" ] && dnf mark install $_deps >/dev/null 2>&1
  fi
  return 0
}

# sa_packages_here: the system's package, and those that are only parts of
# it, that are installed, on one line
sa_packages_here() {
  if command -v dpkg-query >/dev/null 2>&1; then
    for _p in spamassassin sa-compile spamd spamc; do
      dpkg-query -W -f '${Status}\n' "$_p" 2>/dev/null | grep -q '^install ok installed' && echo "$_p"
    done
  elif sa_package_installed; then
    echo spamassassin
  fi | tr '\n' ' ' | sed 's/ $//'
}

# sa_spamd_enabled: SpamAssassin's own daemon, which Maia does not use, is
# set to start at boot: its unit's name, or nothing
sa_spamd_enabled() {
  for _u in spamd spamassassin; do
    systemctl -q is-enabled "$_u.service" 2>/dev/null && echo "$_u"
  done
  return 0
}

# sa_learn_set FILE: maia.conf's $sa_learn, the one maiadbtool.pl
# --expire-bayes runs, is the release's
sa_learn_set() {
  [ -f "$1" ] && grep -q '^\$sa_learn = ' "$1" || return 0
  sed -i "s|^\\\$sa_learn = .*|\\\$sa_learn = '/usr/local/bin/sa-learn';|" "$1"
}

# sa_package_remove: the system's package removed, and those that are only
# parts of it ($_pkgs)
sa_package_remove() {
  if command -v dpkg-query >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    [ -z "$_pkgs" ] || DEBIAN_FRONTEND=noninteractive apt-get remove -y $_pkgs
  else
    dnf remove -y --noautoremove spamassassin
  fi
}

# sa_package_back: the system's package installed again, after an install
# of the release that failed
sa_package_back() {
  if command -v dpkg-query >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${_pkgs:-spamassassin}
  else
    dnf install -y spamassassin
  fi
}

# sa_step LABEL COMMAND...: a step that says a lot (a build, a package
# manager): what it says is kept, and its last lines shown only if it
# fails; one line when it is done. With a terminal there is the line of
# progress meanwhile (step_wait, installer-lib.sh). $sa_work is where.
sa_step() {
  _sl=$1
  shift
  "$@" >"$sa_work/step.log" 2>&1 </dev/null &
  if step_wait "$_sl" $!; then
    ok "$_sl: done"
    return 0
  fi
  tail -n 20 "$sa_work/step.log" | sed 's/^/  | /'
  return 1
}

# sa_tmpl_check: installer.tmpl's SPAMASSASSIN line can be used here:
# "source" (on a system the pin names) or "package", or no line at all
sa_tmpl_check() {
  case "$(tmpl SPAMASSASSIN)" in
  '' | package) return 0 ;;
  source)
    sa_source_offered && return 0
    fail "installer.tmpl: SPAMASSASSIN=source is for $(sa_pin SYSTEMS): this is $(sa_system), where the system's package is used"
    return 1
    ;;
  *)
    fail "installer.tmpl: SPAMASSASSIN=$(tmpl SPAMASSASSIN), where it can be source or package"
    return 1
    ;;
  esac
}

# sa_rules_dir VERSION: where that release has its rules: 4.0.3's are in
# /var/lib/spamassassin/4.000003
sa_rules_dir() {
  echo "/var/lib/spamassassin/$(echo "$1" | awk -F. '{ printf "%d.%03d%03d", $1, $2, $3 }')"
}

# sa_done_with: the work folder goes
sa_done_with() {
  if [ -n "${sa_work:-}" ] && [ -d "$sa_work" ]; then rm -rf "${sa_work:?}"; fi
  sa_work=
}

# sa_paths_set: what names SpamAssassin's programs by their path names the
# release's: maia.conf's $sa_learn (the install's own maia.conf, before it
# is put in place; else the host's), and a nightly sa-update in root's
# crontab that was set up while the system's package was here
sa_paths_set() {
  sa_learn_set ./maia.conf
  sa_learn_set /etc/maia/maia.conf
  crontab -u root -l 2>/dev/null | grep -q '^[^#]*/usr/bin/sa-update' || return 0
  if crontab -u root -l 2>/dev/null | sed '/^[^#]/s|/usr/bin/sa-update|/usr/local/bin/sa-update|g' | crontab -u root -; then
    ok "root's crontab runs /usr/local/bin/sa-update each night now"
  else
    warn "root's crontab still runs /usr/bin/sa-update, which is gone: change it to /usr/local/bin/sa-update"
  fi
}

# sa_conf_link: /etc/mail/spamassassin, the link to its settings folder that
# Debian's package has, and takes along as it is removed: Maia's installers
# and scripts use that name
sa_conf_link() {
  if [ "$sa_conf" = /etc/spamassassin ] && [ ! -e /etc/mail/spamassassin ] && [ ! -h /etc/mail/spamassassin ]; then
    mkdir -p /etc/mail && ln -s ../spamassassin /etc/mail/spamassassin
  fi
}

# sa_package_out: the system's package is removed, and what SpamAssassin
# has on this host besides stays: the Perl modules it needs, its settings,
# and the rules of a release that is here ($sa_was). Uses $sa_work, a new
# folder, and $sa_conf.
sa_package_out() {
  mkdir "$sa_work/conf"
  [ -d "$sa_conf" ] && cp -a "$sa_conf/." "$sa_work/conf/"
  [ -n "${sa_was:-}" ] && [ -d /var/lib/spamassassin ] && cp -a /var/lib/spamassassin "$sa_work/rules"
  _pkgs=$(sa_packages_here)
  sa_keep_dependencies
  if ! sa_step "Removing the system's package of SpamAssassin" sa_package_remove; then
    fail "the system's package of SpamAssassin could not be removed: it stays"
    return 1
  fi
  sa_conf_link
  # (Debian's package deletes /var/lib/spamassassin as it is removed,
  # whatever is in it: the rules of a release beside it too)
  if [ -d "$sa_work/rules" ]; then
    mkdir -p /var/lib/spamassassin && cp -a "$sa_work/rules/." /var/lib/spamassassin/
  fi
  # (rpm takes a settings file no one changed with the package, and renames
  # one that was changed, FILE.rpmsave: each is put back as it was)
  mkdir -p "$sa_conf"
  ( cd "$sa_work/conf" && find . -type f ) | while read -r _f; do
    [ -e "$sa_conf/$_f" ] && continue
    mkdir -p "$(dirname "$sa_conf/$_f")"
    cp -a "$sa_work/conf/$_f" "$sa_conf/$_f"
    if [ -f "$sa_conf/$_f.rpmsave" ] && cmp -s "$sa_conf/$_f" "$sa_conf/$_f.rpmsave"; then
      rm -f "${sa_conf:?}/${_f:?}.rpmsave"
    fi
  done
  ok "the system's package of SpamAssassin is removed; the Perl modules it needed stay"
}

# sa_second_package_out: the system's package, installed again beside a
# release that is here, is removed; the release, its settings and its rules
# stay (the upgrade offers it, upgrade/maia-upgrade.sh)
sa_second_package_out() {
  sa_conf=$(sa_confdir)
  sa_was=$(sa_perl_version | cut -d ' ' -f 1)
  sa_work=$(mktemp -d "${sa_tmp:-/tmp}/maia-spamassassin.XXXXXX") || return 1
  sa_package_out
  _st=$?
  sa_done_with
  [ "$_st" = 0 ] || return 1
  sa_paths_set
  /usr/local/bin/spamassassin --lint >/dev/null 2>&1 \
    || warn "spamassassin --lint has something to say about the settings in $sa_conf: run it to see"
  return 0
}

# sa_patch_add: the pin's fix is added to the release's source ($sa_src), if
# the pin has one. (patch itself is not on every host: a small system of the
# RHEL family has none.) Status 1, having said why, when it cannot be.
sa_patch_add() {
  _fix=$(sa_pin PATCH)
  [ -n "$_fix" ] || return 0
  _file=$(dirname "$sa_pin_file")/$_fix
  if [ ! -f "$_file" ]; then
    fail "$_file, the fix that files/spamassassin.pin names, is not there"
    return 1
  fi
  if ! command -v patch >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get install -y patch
    else
      dnf install -y patch
    fi >"$sa_work/patch.log" 2>&1 </dev/null
  fi
  if ! command -v patch >/dev/null 2>&1; then
    fail "patch is needed to add SpamAssassin's own fix to it, and could not be installed"
    return 1
  fi
  if ! patch -d "$sa_src" -p1 -s -f -N -F 0 <"$_file" >"$sa_work/patch.log" 2>&1; then
    fail "SpamAssassin's own fix, $_fix, does not fit SpamAssassin $sa_ver:"
    head -n 5 "$sa_work/patch.log" | sed 's/^/  /'
    return 1
  fi
  ok "SpamAssassin's own fix is added to it: $_fix"
}

# sa_source_prepare: the pinned release, downloaded, checked and built, in
# $sa_work; nothing on the host has changed yet. Status 1, having said why,
# when it could not be.
sa_source_prepare() {
  sa_ver=$(sa_pin VERSION)
  sa_rules=$(sa_pin RULES)
  sa_conf=$(sa_confdir)
  _file=Mail-SpamAssassin-$sa_ver.tar.gz
  if ! sa_source_offered; then
    fail "SpamAssassin from its own release is for $(sa_pin SYSTEMS), and this is $(sa_system)"
    return 1
  fi
  if [ -z "$sa_ver" ] || [ -z "$(sa_pin SHA256)" ] || [ -z "$sa_rules" ] || [ -z "$(sa_pin RULES_SHA256)" ]; then
    fail "files/spamassassin.pin does not name a release, its rules and their checksums"
    return 1
  fi
  for _need in perl make gcc tar gzip sha256sum; do
    command -v "$_need" >/dev/null 2>&1 || { fail "$_need is needed to build SpamAssassin, and is not installed"; return 1; }
  done
  sa_work=$(mktemp -d "${sa_tmp:-/tmp}/maia-spamassassin.XXXXXX") || return 1
  if ! sa_fetch "$_file" "$(sa_pin SHA256)" "$sa_work/$_file" \
      || ! sa_fetch "$sa_rules" "$(sa_pin RULES_SHA256)" "$sa_work/$sa_rules"; then
    fail "SpamAssassin $sa_ver could not be downloaded with the pinned checksum: nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  # built with the settings folder the system has, and the rules where the
  # system's package keeps them
  sa_src=$sa_work/Mail-SpamAssassin-$sa_ver
  if ! ( cd "$sa_work" && tar -xzf "$_file" ) || [ ! -f "$sa_src/Makefile.PL" ]; then
    fail "$_file could not be unpacked"
    sa_done_with
    return 1
  fi
  if ! sa_patch_add; then
    fail "nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  if ! ( cd "$sa_src" && perl Makefile.PL PREFIX=/usr/local CONFDIR="$sa_conf" \
        LOCALSTATEDIR=/var/lib/spamassassin </dev/null ) \
      >"$sa_work/configure.log" 2>&1 || grep -q -i 'REQUIRED module' "$sa_work/configure.log"; then
    fail "SpamAssassin $sa_ver cannot be built here:"
    grep -i -e 'REQUIRED module' -e 'error' "$sa_work/configure.log" | head -n 15 | sed 's/^/  /'
    sa_done_with
    return 1
  fi
  if ! sa_step "Building SpamAssassin $sa_ver" make -C "$sa_src"; then
    fail "SpamAssassin $sa_ver did not build: nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  return 0
}

# sa_source_put: what sa_source_prepare built is installed. What is here
# goes first: a release under /usr/local, whose files are kept until the
# new one is in place, or else the system's package. (A package beside a
# release that is here is left: something on the host brought it back.) If
# the install fails, what was here is put back, and the status is 1.
sa_source_put() {
  sa_was=
  sa_source_here && sa_was=$(sa_perl_version | cut -d ' ' -f 1)
  # (what is removed is recorded with the release, for the way back,
  # spamassassin-package-back.sh; a move to a newer release keeps the
  # record. spamd only on a host that had Maia already: on a new one it is
  # as the package has just set it up, and Maia does not use it)
  sa_record=$(sa_packages_here)
  _spamd=
  if [ -n "$sa_was" ] || [ -z "$sa_record" ]; then
    sa_record=$(sed -n 's/^PACKAGES=//p' "$sa_marker" 2>/dev/null)
    _spamd=$(sed -n 's/^SPAMD=//p' "$sa_marker" 2>/dev/null)
  elif [ "${sa_upgrading:-0}" = 1 ]; then
    _spamd=$(sa_spamd_enabled | tr '\n' ' ' | sed 's/ $//')
  fi
  if [ -n "$sa_was" ]; then
    if ! sa_step "Removing SpamAssassin $sa_was from /usr/local" \
        sh linux/scripts/spamassassin-package-back.sh --release-aside "$sa_work/release.tar"; then
      fail "SpamAssassin $sa_was, from its own release, could not be removed: it stays"
      sa_done_with
      return 1
    fi
  elif sa_package_installed && ! sa_package_out; then
    sa_done_with
    return 1
  fi
  sa_conf_link
  mkdir -p "$sa_conf"

  if ! sa_step "Installing SpamAssassin $sa_ver under /usr/local" make -C "$sa_src" install \
      || [ "$(sa_perl_version | cut -d ' ' -f 1)" != "$sa_ver" ]; then
    if [ -n "$sa_was" ]; then
      tar -xPf "$sa_work/release.tar"
      fail "SpamAssassin $sa_ver could not be installed: $sa_was is put back"
    else
      fail "SpamAssassin $sa_ver could not be installed: the system's package is installed again"
      _pkgs=$sa_record
      sa_step "Installing the system's package of SpamAssassin" sa_package_back
    fi
    sa_done_with
    return 1
  fi
  ok "SpamAssassin $sa_ver is installed: $(sa_perl_version | cut -d ' ' -f 2)"

  # the rules released with it, where this release has none here yet, then
  # the current ones
  if [ ! -d "$(sa_rules_dir "$sa_ver")/updates_spamassassin_org" ]; then
    ( cd "$sa_work" && sha256sum "$sa_rules" >"$sa_rules.sha256" && sha512sum "$sa_rules" >"$sa_rules.sha512" )
    if /usr/local/bin/sa-update --nogpg --install "$sa_work/$sa_rules" >"$sa_work/rules.log" 2>&1; then
      ok "the rules released with it are installed"
    else
      warn "the rules released with SpamAssassin $sa_ver could not be installed:"
      tail -n 5 "$sa_work/rules.log" | sed 's/^/  /'
    fi
  fi
  # (sa-update's status is 1 when there are no newer rules than the host has)
  quietly_ok=0 quietly_fine="0 1" quietly "SpamAssassin's rules (sa-update)" /usr/local/bin/sa-update
  case $? in
  0 | 1) ;;
  *) warn "sa-update could not fetch the current rules now: the nightly job tries again" ;;
  esac
  if ! /usr/local/bin/spamassassin --lint >"$sa_work/lint.log" 2>&1; then
    warn "spamassassin --lint has something to say about the settings in $sa_conf:"
    head -n 10 "$sa_work/lint.log" | sed 's/^/  /'
  fi
  sa_paths_set

  mkdir -p "$(dirname "$sa_marker")"
  {
    echo "# SpamAssassin on this host is installed from its own release, under"
    echo "# /usr/local, by Maia Mailguard's installer, in place of the system's"
    echo "# package. The system's updates do not cover it: running a newer Maia"
    echo "# Mailguard's installer again installs the release that one has."
    echo "VERSION=$sa_ver"
    if [ -n "$(sa_pin PATCH)" ]; then
      echo "# SpamAssassin's own fix that was added to it"
      echo "PATCH=$(sa_pin PATCH)"
    fi
    echo "INSTALLED=$(date +%Y-%m-%d)"
    echo "# the system's packages that were removed for it, and spamd's unit if"
    echo "# that was set to start at boot: spamassassin-package-back.sh installs"
    echo "# them again"
    echo "PACKAGES=$sa_record"
    echo "SPAMD=$_spamd"
  } >"$sa_marker"
  sa_done_with
  return 0
}

sa_source_install() {
  _ver=$(sa_pin VERSION)
  stage "Installing SpamAssassin $_ver from its own release"

  # here already, or a newer release is: the pin of an older source tree
  # does not take a host back (sa_source_current, frontend/sa-pin.sh)
  _have=$(sa_perl_version | cut -d ' ' -f 1)
  if sa_source_here; then
    if [ -x /usr/local/bin/spamassassin ] && sa_source_current; then
      if [ "$_have" = "$_ver" ]; then
        ok "SpamAssassin $_ver is installed from its own release already"
      else
        ok "SpamAssassin $_have is installed from its own release, which is newer than this source tree's $_ver: left as it is"
      fi
      sa_paths_set
      return 0
    fi
    if [ "$_have" = "$_ver" ]; then
      echo "SpamAssassin $_ver, installed from its own release, is built and installed again,"
      echo "now with SpamAssassin's own fix for $(sa_pin PATCH_REASON)." | fold -s -w 76
    else
      echo "SpamAssassin $_have, installed from its own release, moves to $_ver."
    fi
  else
    _others=$(sa_package_needed_by)
    if [ -n "$_others" ]; then
      fail "the system's package of SpamAssassin is needed by other packages installed here:"
      echo "$_others" | sed 's/^/  /'
      echo "  It cannot be removed, so SpamAssassin stays the system's package."
      return 1
    fi
  fi
  sa_source_prepare && sa_source_put
}
