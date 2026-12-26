#!/bin/sh
# spamassassin-package-back.sh: the system's package of SpamAssassin again,
# in place of a release Maia Mailguard installed under /usr/local
# (spamassassin-source.sh, docs/spamassassin-source.txt).
#
#   sh spamassassin-package-back.sh [FOLDER]
#
# Run as root. It needs nothing else of Maia's source tree: an upgrade that
# puts a release in the package's place leaves a copy of it in its backup
# folder, and rollback.sh there runs it. FOLDER is where it keeps the
# settings files it takes away; /var/backups/maia-spamassassin-DATE without
# one.
#
# In this order:
# 1. The release's files are put in an archive, and removed: those its
#    install recorded (.packlist), its folders in /usr/local/share, and its
#    own folder of rules in /var/lib/spamassassin. Perl looks under
#    /usr/local first, so the package cannot work beside them.
# 2. The settings files that came with the release and that the package
#    does not have (v403.pre and the like, which load plugins an earlier
#    SpamAssassin lacks) move to FOLDER. Every other settings file stays as
#    it is.
# 3. The package is installed, and what was removed with it. If that fails,
#    the release's files are put back from the archive, and the host is as
#    it was.
# 4. maia.conf's $sa_learn and a nightly sa-update in root's crontab name
#    the package's programs again.
#
# The version is the one the system has now, which can be newer than the
# one that was removed. The packages it needs stay marked as installed by
# hand. maiad has to be restarted afterwards: it has the release's code
# loaded (rollback.sh stops it first, and starts it at its end).

#
#   sh spamassassin-package-back.sh --release-aside FILE
#
# Only the first half of step 1: the release's files are put in the archive
# FILE and removed, and no package is installed. The rules, the settings and
# the record of the release stay. For spamassassin-source.sh, which then
# installs another release, or FILE's again (tar -xPf FILE).

marker=/etc/maia/spamassassin-source
aside=
if [ "${1:-}" = --release-aside ]; then
  aside=${2:-}
  [ -n "$aside" ] || { echo "error: --release-aside needs the name of an archive to make" >&2; exit 1; }
  shift 2
fi
keep=${1:-/var/backups/maia-spamassassin-$(date +%Y%m%d-%H%M%S)}

ok() { echo "ok: $*"; }
warn() { echo "warning: $*"; }
fail() { echo "error: $*" >&2; }
recorded() { sed -n "s/^$1=//p" "$marker" 2>/dev/null | head -n 1; }
perl_has() {
  perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}, "\n"' 2>/dev/null
}

[ "$(id -u)" = 0 ] || { fail "run this as root"; exit 1; }
has=$(perl_has)
case "$has" in
*" /usr/local/"*) ;;
*)
  [ -n "$aside" ] && { fail "SpamAssassin here is not a release under /usr/local (${has:-none was found})"; exit 1; }
  ok "SpamAssassin here is not a release under /usr/local (${has:-none was found}): nothing to do"
  exit 0
  ;;
esac
[ -f "$marker" ] || { fail "SpamAssassin is under /usr/local, but Maia's installer did not put it there (no $marker): left as it is"; exit 1; }
version=${has%% *}

if command -v apt-get >/dev/null 2>&1; then
  pm=apt conf=/etc/spamassassin
elif command -v dnf >/dev/null 2>&1; then
  pm=dnf conf=/etc/mail/spamassassin
else
  fail "neither apt-get nor dnf is here to install the package with"
  exit 1
fi
packages=$(recorded PACKAGES)
packages=${packages:-spamassassin}
spamd=$(recorded SPAMD)

work=$(mktemp -d /var/tmp/maia-spamassassin.XXXXXX) || exit 1
trap 'rm -rf "${work:?}"' EXIT
trap 'exit 1' INT TERM HUP

# the release's files (only ones under /usr/local are taken from its own
# record), and its folder of rules: 4.0.3's is 4.000003
find /usr/local/lib /usr/local/lib64 -path '*/auto/Mail/SpamAssassin/.packlist' 2>/dev/null >"$work/packlists"
if [ ! -s "$work/packlists" ]; then
  fail "the record of the files SpamAssassin $version installed (.packlist, under /usr/local) is not there: left as it is"
  exit 1
fi
rules=/var/lib/spamassassin/$(echo "$version" | awk -F. '{ printf "%d.%03d%03d", $1, $2, $3 }')
{
  while read -r p; do sed 's/ [a-z_]*=.*//' "$p"; echo "$p"; done <"$work/packlists"
  find /usr/local/share/spamassassin /usr/local/share/doc/spamassassin -type f 2>/dev/null
} | grep '^/usr/local/' | sort -u >"$work/all"
if [ -z "$aside" ]; then
  [ -d "$rules" ] && find "$rules" -type f >>"$work/all"
  echo "$marker" >>"$work/all"
fi
while read -r f; do
  if [ -f "$f" ] || [ -h "$f" ]; then echo "$f"; fi
done <"$work/all" >"$work/files"
# (each folder of its own, and those it is in, the innermost first)
sed 's|/[^/]*$||' "$work/files" | grep -i spamassassin \
  | awk '{ while (tolower($0) ~ /spamassassin/) { print; sub("/[^/]*$", "") } }' | sort -u -r >"$work/folders"

if ! tar -cPf "$work/release.tar" -T "$work/files" 2>"$work/tar.log"; then
  fail "SpamAssassin $version could not be kept aside: left as it is"
  sed 's/^/  | /' "$work/tar.log" | head -n 5
  exit 1
fi

# release_remove: the files listed, and the folders of its own they leave
# empty
release_remove() {
  tr '\n' '\0' <"$work/files" | xargs -0 rm -f --
  while read -r d; do rmdir "$d" 2>/dev/null; done <"$work/folders"
}
if [ -n "$aside" ]; then
  cp "$work/release.tar" "$aside" || { fail "$aside could not be written: SpamAssassin $version is left as it is"; exit 1; }
  release_remove
  ok "SpamAssassin $version is removed from /usr/local; its files are in $aside"
  exit 0
fi

# settings_aside: the vNNN.pre files that are not the package's, to $keep.
# (dpkg knows them of a package removed too; rpm once it is installed)
settings_aside() {
  if [ "$pm" = apt ]; then dpkg-query -L spamassassin; else rpm -ql spamassassin; fi \
    2>/dev/null | grep '\.pre$' >"$work/package.pre"
  [ -s "$work/package.pre" ] || return 0
  for f in "$conf"/v[0-9]*.pre; do
    [ -f "$f" ] || continue
    grep -q -x -F "$f" "$work/package.pre" && continue
    mkdir -p "$keep" && mv "$f" "$keep/" && echo "$f" >>"$work/moved"
  done
}

: >"$work/moved"
[ "$pm" = apt ] && settings_aside
release_remove

package_install() {
  if [ "$pm" = apt ]; then
    # shellcheck disable=SC2086
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $packages
  else
    # shellcheck disable=SC2086
    dnf install -y $packages
  fi
}
echo "Installing the system's package of SpamAssassin ($packages) ..."
if ! package_install >"$work/install.log" 2>&1 </dev/null; then
  # (Debian's lists of packages may be too old to download with)
  [ "$pm" = apt ] && apt-get update >>"$work/install.log" 2>&1 </dev/null
  package_install >>"$work/install.log" 2>&1 </dev/null
fi
has=$(perl_has)
if [ -z "$has" ] || [ ! -x /usr/bin/sa-update ]; then
  fail "the system's package of SpamAssassin could not be installed:"
  tail -n 15 "$work/install.log" | sed 's/^/  | /'
  tar -xPf "$work/release.tar"
  while read -r f; do mv "$keep/${f##*/}" "$f"; done <"$work/moved"
  rmdir "$keep" 2>/dev/null
  fail "SpamAssassin $version, from its own release, is back in place: this host is as it was"
  exit 1
fi
settings_aside
ok "SpamAssassin is the system's package again, ${has%% *}; release $version is removed from /usr/local"
[ -s "$work/moved" ] && echo "  settings files that came with $version are in $keep: $(sed 's|.*/||' "$work/moved" | tr '\n' ' ')"
rmdir /etc/maia 2>/dev/null

# spamd, which Maia does not use: set to start at boot only if it was
for u in spamd spamassassin; do
  systemctl cat "$u.service" >/dev/null 2>&1 || continue
  case " $spamd " in
  *" $u "*) systemctl enable --now "$u.service" >/dev/null 2>&1 && ok "$u is set to start at boot, as it was" ;;
  *) systemctl disable --now "$u.service" >/dev/null 2>&1 ;;
  esac
done

# (/etc/maia.conf: an install from before 1.05)
for f in /etc/maia/maia.conf /etc/maia.conf; do
  [ -f "$f" ] && [ ! -h "$f" ] && grep -q '^\$sa_learn = .*/usr/local/bin/sa-learn' "$f" || continue
  sed -i '/^\$sa_learn = /s|/usr/local/bin/sa-learn|/usr/bin/sa-learn|' "$f" \
    && ok "$f: \$sa_learn is /usr/bin/sa-learn again"
done
if crontab -u root -l 2>/dev/null | grep -q '^[^#]*/usr/local/bin/sa-update'; then
  if crontab -u root -l 2>/dev/null | sed '/^[^#]/s|/usr/local/bin/sa-update|/usr/bin/sa-update|g' >"$work/crontab" \
      && crontab -u root "$work/crontab"; then
    ok "root's crontab runs /usr/bin/sa-update each night again"
  else
    warn "root's crontab still runs /usr/local/bin/sa-update, which is gone: change it to /usr/bin/sa-update"
  fi
fi

# (status 1: there are no newer rules than the ones here)
/usr/bin/sa-update >"$work/rules.log" 2>&1
case $? in
0 | 1) ok "its rules are the current ones (sa-update)" ;;
*)
  # (Debian's and Ubuntu's packages have no rules of their own)
  warn "sa-update could not fetch SpamAssassin's rules, and without them it scores nothing: run /usr/bin/sa-update again until it does, then restart maiad"
  ;;
esac
if ! /usr/bin/spamassassin --lint >"$work/lint.log" 2>&1; then
  warn "spamassassin --lint has something to say about the settings in $conf:"
  head -n 10 "$work/lint.log" | sed 's/^/  | /'
fi
exit 0
