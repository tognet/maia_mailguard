#!/bin/sh
# unfinished.sh: an install that stops before its end, and one that ends with
# a problem (frontend/unfinished.sh); the package programs' patience
# (frontend/patient.sh); and an upgrade whose copies cannot be made
# (upgrade/maia-upgrade.sh). With stand-ins for the package programs and for
# ./install --check, in a folder of its own: it installs nothing. The last part
# needs root on Linux, for a small disk to fill, and is left out without.
# The real thing, on a host: tests/linux/install-and-test.sh.
#
#   sh tests/unfinished.sh
set -u
cd "$(dirname "$0")/.." || exit 2
top=$PWD
failures=0
ok_()  { echo "ok   - $*"; }
bad_() { echo "FAIL - $*"; failures=$((failures + 1)); }
work=$(mktemp -d /tmp/unfinished-test.XXXXXX) || exit 2
trap 'rm -rf "${work:?}"' EXIT
says() { if grep -q -F -e "$1" "$work/out"; then ok_ "$2"; else bad_ "$2: it does not say \"$1\""; sed 's/^/  /' "$work/out" | head -n 40; fi; }
says_not() { if grep -q -F -e "$1" "$work/out"; then bad_ "$2: it says \"$1\""; else ok_ "$2"; fi; }
is() { if [ "$1" = "$2" ]; then ok_ "$3"; else bad_ "$3: got \"$1\", not \"$2\""; fi; }

# ------------------------------------------------ the package programs
# stand-ins: each writes how it was called to calls, and does what the file
# answers says: a status a line, one for each call that is no question
mkdir "$work/bin"
for p in apt-get yum pacman pkg pkg_add; do
    cat >"$work/bin/$p" <<FAKE
#!/bin/sh
echo "$p \$*" >>"$work/calls"
case " \$* " in
*" -s "* | *" --assumeno "* | *" -n "*) cat "$work/simulated" 2>/dev/null; [ ! -e "$work/unknown" ]; exit ;;
esac
n=\$(sed -n 1p "$work/answers"); sed 1d "$work/answers" >"$work/a2"; cat "$work/a2" >"$work/answers"
exit "\${n:-0}"
FAKE
    chmod 755 "$work/bin/$p"
done
record=$work/record
# patient PROGRAM ANSWERS ARG...: its output in out, its status in st
patient() {
    _p=$1; printf '%s\n' $2 >"$work/answers"; shift 2
    : >"$work/calls"; echo "STARTED=now" >"$record"
    PATH=$top/frontend/patient/$_p:$work/bin:$PATH MAIA_PAUSE=0 MAIA_PATIENCE=${patience:-900} MAIA_INSTALL_RECORD=$record "$_p" "$@" >"$work/out" 2>&1
    st=$?
}
patient apt-get "0" install -y foo
is "$st $(wc -l <"$work/calls" | tr -d ' ')" "0 1" "apt-get install: once, when it works"
is "$(cat "$work/calls")" "apt-get -o DPkg::Lock::Timeout=900 install -y foo" "and it waits for another that has the packages"
patient apt-get "100 0 0" install -y foo
is "$st" 0 "apt-get install, once more when it fails"
is "$(tr '\n' ';' <"$work/calls")" "apt-get -o DPkg::Lock::Timeout=900 install -y foo;apt-get -s install -y foo;apt-get update;apt-get -o DPkg::Lock::Timeout=900 install -y foo;" "after it asked for the lists again"
is "$(grep -c PACKAGES "$record")" 0 "and nothing is written down"
patient apt-get "100 0 100" install -y foo bar
is "$st" 100 "a failure twice is one"
is "$(grep PACKAGES "$record")" "PACKAGES=apt-get install -y foo bar" "and is written down"
: >"$work/unknown"; patient apt-get "100" install -y nosuch; rm -f "$work/unknown"
is "$st $(grep -c Timeout "$work/calls")" "100 1" "a package that there is not is asked for once"
patient apt-get "0" --version
is "$(cat "$work/calls")" "apt-get --version" "what changes no packages goes to apt-get as it is"
echo "Error: Unable to find a match: nosuch" >"$work/simulated"
patient yum "1" install -y nosuch; : >"$work/simulated"
is "$st $(grep -v -c assumeno "$work/calls")" "1 1" "yum: the same"
patient yum "1 0" install -y foo
is "$st $(grep -v -c assumeno "$work/calls")" "0 2" "yum install, once more when it fails"
patient pkg_add "1 0" -I foo
is "$st $(wc -l <"$work/calls" | tr -d ' ')" "0 2" "pkg_add, too"
patient pkg "1 1" install -y foo
is "$st $(tr '\n' ';' <"$work/calls")" "1 pkg install -y foo;pkg install -n -y foo;pkg install -y foo;" "pkg: once more, and no more"
patient pacman "0" -S --noconfirm --needed foo
is "$st $(cat "$work/calls")" "0 pacman -S --noconfirm --needed foo" "pacman as it is, when nothing is in the way"
MAIA_PACMAN_LOCK=$work/db.lck; export MAIA_PACMAN_LOCK
if [ -d /proc/self/fd ]; then
    : >"$MAIA_PACMAN_LOCK"
    patient pacman "0" -S --noconfirm --needed foo
    says "is left of a pacman that no longer runs" "the lock that a pacman left which was cut off is named"
    is "$st $([ -e "$MAIA_PACMAN_LOCK" ] && echo there)" "0 " "and taken away"
    sleep 30 9>"$MAIA_PACMAN_LOCK" &
    holder=$!
    patience=3 patient pacman "1 1" -S --noconfirm --needed foo
    is "$st $([ -e "$MAIA_PACMAN_LOCK" ] && echo there)" "1 there" "one that a program has open stays"
    says "waiting for it" "and it is waited for"
    unset patience
    kill "$holder"; rm -f "$MAIA_PACMAN_LOCK"
fi
unset MAIA_PACMAN_LOCK
patient yum "130" install -y foo
is "$st $(wc -l <"$work/calls" | tr -d ' ')" "130 1" "one that is stopped is not begun again"

# ----------------------------------------------------- an install's record
mkdir "$work/tree"
for d in linux frontend upgrade files; do ln -s "$top/$d" "$work/tree/$d"; done
printf 'HOST=mx\nFQDN=mx.example.com\nDOMAIN=example.com\nDBNAME=maia\nDBUSER=maia\nMAIAPASS=secret\nDBSERVER=localhost\nWEBSRV=mx.example.com\nPARTS=scan mx web\n' >"$work/tree/installer.tmpl"
# an "installer": COMMANDS with the library and the record's functions; what
# it says in out, its status in st. $work/check is what --check says, and its
# first line the status
cat >"$work/tree/try.sh" <<'TRY'
. ./linux/scripts/installer-lib.sh
. ./frontend/unfinished.sh
install_look_at() { sed 1d "$WORK/check" >"$1"; echo "$2" >"$WORK/check-parts"; return "$(sed -n 1p "$WORK/check")"; }
eval "$TRY"
TRY
try() { ( cd "$work/tree" && WORK=$work TRY=$1 MAIA_INSTALL_RECORD=$record MAIA_INSTALL_UNATTENDED=1 "${SHELL_UNDER_TEST:-sh}" ./try.sh ) >"$work/out" 2>&1 </dev/null; st=$?; }
good="0
==> The database
  ok        its login works
  warning   Maia has no administrator yet
            -> log in once"
bad="2
==> The mail's way through
  ok        Postfix answers at 127.0.0.1:25
  problem   maiad does not answer at 127.0.0.1:10024: nothing listens
            there
            -> see that it runs
  warning   something small

==> What wants a look: 1 problem, 1 warning
  problem   Mail: maiad does not answer at..."

rm -f "$record"; echo "$good" >"$work/check"
try 'install_begins; stage "One"; install_look; install_words; install_ends'
is "$st" 0 "an install that works: status 0"
says "The install is done. What to do next:" "it says that it is done"
says_not "administrator" "and not of the administrator that is not there yet, which its last words do"
[ ! -e "$record" ] && ok_ "nothing is left of its record" || bad_ "its record is left"
is "$(cat "$work/check-parts")" "scan web mx" "what is looked at are this host's parts"

echo "$bad" >"$work/check"
try 'install_begins; stage "One"; install_note PACKAGES "yum install -y foo"; install_look; install_words; echo "the next steps"; install_ends; echo "too far"'
is "$st" 1 "one with a problem: status 1"
says "The install is not complete" "it does not say that it is done"
says "THE INSTALL IS NOT COMPLETE: something does not work" "but that it is not complete, at its very end"
says "- maiad does not answer at 127.0.0.1:10024: nothing listens" "with the problem"
says "yum install -y foo" "and the packages that could not be installed"
says_not "too far" "and ends there"
is "$(grep -c '^ENDED=' "$record")" 1 "its record stays"
is "$(grep -c -i secret "$record")" 0 "without a password"

rm -f "$record"
try 'install_begins; stage "Installing something"; exit 3'
is "$st" 3 "one that stops on its way: its own status"
says "THE INSTALL DID NOT COME TO ITS END" "it says so"
says 'It stopped at: Installing something.' "and where"
# (as Ctrl-C does it)
try 'install_begins; stage "Two"; kill -INT $$; sleep 1; echo "too far"'
says "It stopped at: Two." "one that is interrupted, too"
says_not "too far" "and it goes no further"
[ -f "$record" ] && ok_ "the record stays" || bad_ "the record is gone"

# the next run
try 'install_left && install_left_says'
says 'did not come to its end: it stopped at "Two".' "the next run knows how far it came"
try 'install_left && install_left_lately && echo lately'
says "lately" "and that it was of late"
touch -t 202601010000 "$record"
try 'install_left && { install_left_lately || echo "long ago"; }'
says "long ago" "or not"
echo "$good" >"$work/check"
try 'install_left || echo "all works"'
says "all works" "where all of it works meanwhile, it is taken for done"
[ ! -e "$record" ] && ok_ "and the record goes" || bad_ "and the record is still there"
# what an earlier one made in the database is known to the next
try 'install_begins; install_note DB_MADE maia; install_note DBUSER_MADE maia; exit 1'
try 'install_begins; record_has DB_MADE maia && record_has DBUSER_MADE maia && ! record_has DB_LOADED && echo known; exit 1'
says "known" "what the first made in the database, the next knows"
is "$(grep -c '^STAGE=' "$record")" 0 "and begins its own list of stages"

# the first screen offers to start it again (frontend/found.sh), and the
# questions the answers of the first time (frontend/questions.sh), as plain text
screen() { printf "$1" | ( cd "$work/tree" && MAIA_UNFINISHED="The install stopped." MAIA_UNFINISHED_FIRST=$2 MAIA_INSTALL_PLAIN=1 sh frontend/found.sh 2>"$work/out" ); }
is "$(screen '\n' again)" again "the first screen: Enter starts the install again"
says "The install stopped." "it says why"
is "$(screen '\n' upgrade)" upgrade "where it was long ago, Enter upgrades"
is "$(screen '1\n' upgrade)" again "and starting again is offered"
is "$(screen '5\n' again)" "" "and leaving"
echo "ROOTPASS=secret-too" >>"$work/tree/installer.tmpl"
cp "$work/tree/installer.tmpl" "$work/tmpl"
answers() { printf "$1" | ( cd "$work/tree" && MAIA_INSTALL_AGAIN=1 MAIA_INSTALL_PLAIN=1 MAIA_INSTALL_UNATTENDED=0 sh frontend/questions.sh ) >"$work/out" 2>&1; st=$?; }
answers '\n'
is "$st" 0 "the answers of the first time: Enter takes them"
says "FQDN=mx.example.com" "they are shown"
says_not "secret" "without the passwords"
cmp -s "$work/tree/installer.tmpl" "$work/tmpl" && ok_ "and installer.tmpl is as it was" || bad_ "installer.tmpl was changed"
answers 'n\n'
says "How this host begins" "no asks the questions"

# ----------------------------- an upgrade that cannot copy what it replaces
sed -n '/^make_backup() {/,/^}/p;/^keep_copy() {/,/^}/p;/^keep_all() {/,/^}/p;/^make_dirs() {/,/^}/p;/^put() {/,/^}/p;/^program() {/,/^}/p;/^room() {/,/^}/p;/^room_says() {/,/^}/p;/^room_check() {/,/^}/p;/^room_need=/p' upgrade/maia-upgrade.sh >"$work/copies.sh"
if [ "$(uname -s)" = Linux ] && [ "$(id -u)" = 0 ] && mkdir "$work/small" "$work/big" && mount -t tmpfs -o size=256k none "$work/small" 2>/dev/null; then
    trap 'umount "$work/small" 2>/dev/null; rm -rf "${work:?}"' EXIT
    cat >"$work/copy.sh" <<'COPY'
. ./linux/scripts/installer-lib.sh
. "$WORK/copies.sh"
owner_of() { stat -c '%u:%g' "$1"; }
mode_of() { stat -c '%a' "$1"; }
nothing="nothing was changed"
count_new=0; count_replaced=0; backup_made=0
maiad_bin=$WORK/big/maiad; scripts_dir=$WORK/big
eval "$TRY"
COPY
    copy() { WORK=$work TRY=$1 sh "$work/copy.sh" >"$work/out" 2>&1; st=$?; }
    head -c 400000 /dev/urandom >"$work/big/old"
    head -c 1000 /dev/urandom >"$work/big/new"
    cp "$work/big/old" "$work/big/was"
    copy 'backup=$WORK/small/b; program "$WORK/big/new" "$WORK/big/old"; echo "too far"'
    is "$st" 1 "a copy that does not fit on the disk: the upgrade stops"
    says "so it is not replaced: the disk is full" "and says why"
    says_not "too far" "and goes no further"
    cmp -s "$work/big/old" "$work/big/was" && ok_ "the file is as it was" || bad_ "the file was changed"
    [ ! -e "$work/small/b/files$work/big/old" ] && ok_ "and no half copy is left for rollback.sh" || bad_ "a half copy is left for rollback.sh"
    is "$(wc -l <"$work/small/b/replaced.txt" | tr -d ' ')" 0 "nor is it on the list of what was replaced"
    copy 'backup=$WORK/big/b; cp "$WORK/big/new" "$WORK/small/x"; program "$WORK/big/old" "$WORK/small/x"; echo "too far"'
    is "$st" 1 "a new file that does not fit: the upgrade stops"
    cmp -s "$work/small/x" "$work/big/new" && ok_ "and the old one is as it was" || bad_ "and the old one was changed"
    is "$(find "$work/small" -name '*.maia-upgrade.*' | wc -l | tr -d ' ')" 0 "with nothing left beside it"
    copy 'backup=$WORK/small/b/x; room_check; echo "too far"'
    says "and the upgrade wants 50" "a disk with too little room is seen before anything changes"
    says_not "too far" "and nothing is begun"
    copy 'backup=$WORK/big/b2; room_need=1; room_check; program "$WORK/big/new" "$WORK/big/old"; echo done'
    cmp -s "$work/big/old" "$work/big/new" && cmp -s "$work/big/b2/files$work/big/old" "$work/big/was" && ok_ "with room, the file is replaced, and its copy is whole" || bad_ "with room, the file is not replaced, or its copy is not whole"
else
    echo "(not root on Linux, or no small disk can be made: the upgrade's copies are not tried)"
fi

[ "$failures" = 0 ] && echo "all checks passed" || echo "$failures check(s) failed"
[ "$failures" = 0 ]
