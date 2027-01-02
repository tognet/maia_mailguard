#!/bin/sh
# site-settings.sh: the configuration as an installer writes it
# (process-changes.sh of each platform), for several answers, is what the
# upgrade makes of this version's templates for that host
# (upgrade/merge-site-settings.pl). Where the two differ, an upgrade takes the
# file for one that the site changed, and puts a .pkgnew beside it.
#
# Runs anywhere, as any user, from the top of the source tree:
#
#   sh tests/site-settings.sh
cd "$(dirname "$0")/.." || exit 2
tree=$(pwd)
failed=0
ok() { echo "ok   - $*"; }
fail() { echo "FAIL - $*"; failed=1; }
work=$(mktemp -d) || exit 2
trap 'rm -rf "${work:?}"' EXIT
for d in files frontend linux freebsd openbsd netbsd upgrade; do ln -s "$tree/$d" "$work/$d"; done
cd "$work" || exit 2

# try OS TEMPLATES DBSERVER DBTYPE DELIVERY PASSWORD
try() {
    printf 'HOST=mx\nFQDN=mx.maia.test\nDOMAIN=maia.test\nWEBSRV=webmail.maia.test\nMAILDOMAIN=maia.test\nDBSERVER=%s\nDBTYPE=%s\nDELIVERY=%s\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=%s\n' \
        "$3" "$4" "$5" "$6" >installer.tmpl
    [ "$5" != server ] || echo "NEXTHOP=mail.maia.test" >>installer.tmpl
    if ! PATH="$work/$1/scripts:$PATH" "$shell" "$1/scripts/process-changes.sh" >said 2>&1; then
        fail "$1: process-changes.sh: $(tail -n 3 said)"
        return
    fi
    for f in maia.conf maiad.conf config.php; do
        perl upgrade/merge-site-settings.pl "$2/$f.tmpl" "$f" >merged
        cmp -s merged "$f" || { fail "$1: $f, with the database on $3 ($4) and DELIVERY=$5, is taken for one that the site changed:"; diff "$f" merged | head -n 12; return; }
    done
    ok "$1: with the database on $3 ($4) and DELIVERY=$5, nothing is taken for the site's change"
}
for os in linux freebsd openbsd netbsd; do
    shell=sh
    case "$(head -n 1 "$os/scripts/process-changes.sh")" in *bash*) shell=bash ;; esac
    command -v "$shell" >/dev/null 2>&1 || continue
    templates=$(ls -d "$os"/cfg_t* 2>/dev/null | head -n 1)
    [ -n "$templates" ] || templates=linux/cfg_tpl
    try "$os" "$templates" localhost mysql local pw
    try "$os" "$templates" localhost mysql none pw
    try "$os" "$templates" db.maia.test mysql local "a'b\"c\\d\$e#f&g!1"
    try "$os" "$templates" db.maia.test pgsql server pw
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
