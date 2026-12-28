#!/bin/sh
# rescue-apt.sh: rescue mode's way with packages on Debian and Ubuntu
# (rescue_remove and rescue_install in upgrade/rescue.sh), where a package
# that stays needs one that is removed, while the repository has a newer
# version of another, with a dependency that has to be of the same version.
# apt then refuses to install them until what is missing is back.
#
# With five small packages of its own, from a repository in a folder of its
# own, on this host's dpkg; they are removed again. Needs root, dpkg and apt.
#
#   sudo sh tests/rescue-apt.sh
set -u
cd "$(dirname "$0")/.." || exit 2
top=$PWD
failures=0
ok_()  { echo "ok   - $*"; }
bad_() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/rescue-apt-test.XXXXXX) || exit 2
chmod 755 "$work"
names="maia-test-common maia-test-mod4 maia-test-cli4 maia-test-mod6 maia-test-meta"
# shellcheck disable=SC2086
clean() { dpkg --purge $names >/dev/null 2>&1; rm -rf "${work:?}"; }
trap clean EXIT
trap 'exit 130' INT TERM

# PACKAGE VERSION [DEPENDS]
make_deb() {
    mkdir -p "$work/$1-$2/DEBIAN" "$work/repo"
    { printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: test <test@example.com>\n' "$1" "$2"
      [ -z "${3-}" ] || echo "Depends: $3"
      echo "Description: for tests/rescue-apt.sh"; } >"$work/$1-$2/DEBIAN/control"
    dpkg-deb -b "$work/$1-$2" "$work/repo/$1_$2_all.deb" >/dev/null || exit 2
    { cat "$work/$1-$2/DEBIAN/control"
      echo "Filename: ./$1_$2_all.deb"
      echo "Size: $(wc -c <"$work/repo/$1_$2_all.deb")"
      echo "SHA256: $(sha256sum "$work/repo/$1_$2_all.deb" | cut -d' ' -f1)"
      echo; } >>"$work/repo/Packages"
}
for v in 1 2; do
    make_deb maia-test-common $v
    make_deb maia-test-mod4 $v "maia-test-common (= $v)"
    make_deb maia-test-cli4 $v "maia-test-common (= $v)"
done
make_deb maia-test-mod6 1
make_deb maia-test-meta 1 maia-test-mod6
mkdir -p "$work/lists/partial"
echo "deb [trusted=yes] file:$work/repo ./" >"$work/sources.list"
cat >"$work/apt.conf" <<CONF
Dir::Etc::sourcelist "$work/sources.list";
Dir::Etc::sourceparts "-";
Dir::State::lists "$work/lists";
CONF
APT_CONFIG=$work/apt.conf
export APT_CONFIG
apt-get update -q >"$work/out" 2>&1 || { cat "$work/out"; exit 2; }
DEBIAN_FRONTEND=noninteractive apt-get install -y -q maia-test-meta maia-test-mod4=1 maia-test-cli4=1 maia-test-common=1 >"$work/out" 2>&1 \
    || { cat "$work/out"; exit 2; }

# the functions, out of the script
tmp=$work/tmp
mkdir "$tmp"
rescue_fam=deb
rescue_policy_rc=0
for f in rescue_without rescue_remove rescue_install; do
    sed -n "/^$f() {/,/^}/p" "$top/upgrade/rescue.sh" >>"$work/functions"
done
# shellcheck disable=SC1091
. "$work/functions"
version() { dpkg-query -W -f '${Status} ${Version}' "$1" 2>/dev/null | sed -n 's/^install ok installed //p'; }

if rescue_remove apache maia-test-mod4 maia-test-mod6 >"$work/out" 2>&1; then ok_ "the packages are removed"; else bad_ "the packages are not removed"; cat "$work/out"; fi
if apt-get install -y -q maia-test-mod4 maia-test-mod6 >"$work/out" 2>&1; then
    bad_ "apt alone installs them: this test no longer has what it is about"
else
    ok_ "apt alone refuses to install them"
fi
if rescue_install spamassassin maia-test-mod4 maia-test-mod6 >"$work/out" 2>&1; then ok_ "rescue mode installs them"; else bad_ "rescue mode does not install them"; cat "$work/out"; fi
[ "$(version maia-test-mod4) $(version maia-test-mod6)" = "2 1" ] && ok_ "both are there, the newest" || bad_ "maia-test-mod4 '$(version maia-test-mod4)', maia-test-mod6 '$(version maia-test-mod6)'"
[ "$(version maia-test-meta) $(version maia-test-cli4) $(version maia-test-common)" = "1 2 2" ] && ok_ "what stayed is still there, and fits" \
    || bad_ "maia-test-meta '$(version maia-test-meta)', maia-test-cli4 '$(version maia-test-cli4)', maia-test-common '$(version maia-test-common)'"
if apt-get check -q >/dev/null 2>&1; then ok_ "apt finds nothing broken"; else bad_ "apt finds something broken"; fi
[ ! -e /usr/sbin/policy-rc.d ] && ok_ "services start again (no policy-rc.d is left)" || echo "     - /usr/sbin/policy-rc.d is there (this host's own?)"

echo
[ "$failures" = 0 ] && { echo "all of it as it should be"; exit 0; }
echo "$failures failed"
exit 1
