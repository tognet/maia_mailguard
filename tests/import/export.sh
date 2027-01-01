#!/bin/sh
# tests/import/export.sh [SHELL...]
#
# maia-export without an old host: tests/import/old-host.sh lays some out in
# folders, and MAIA_EXPORT_ROOT has it look there. Everything runs once for
# each shell found on this machine that /bin/sh could be, and on Linux with
# the awks of other systems too. On real hosts of about 2010, with their own
# tools: tests/import/old-hosts.sh.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
here=$top/tests/import
failures=0
note() { printf '\n=== %s\n' "$*"; }
ok()   { printf 'ok   - %s\n' "$*"; }
fail() { printf 'FAIL - %s\n' "$*"; failures=$((failures + 1)); }
work=$(mktemp -d "${TMPDIR:-/tmp}/maia-export-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' 0
tab=$(printf '\t')
unset MAIA_EXPORT_ROOT MAIA_EXPORT_PS MAIA_EXPORT_HOST 2>/dev/null

# Stand-ins for what asks this machine: Postfix's postconf, for the main.cf of
# the host laid out; its addresses; and the names, as DNS would have them
stub=$work/stub
mkdir "$stub"
cat >"$stub/postconf" <<'X'
#!/bin/sh
main=$(ls "$MAIA_EXPORT_ROOT"/usr/local/etc/postfix/main.cf "$MAIA_EXPORT_ROOT"/etc/postfix/main.cf 2>/dev/null | head -n 1)
[ -n "$main" ] || exit 1
case "$1 ${2:-}" in
    "-h config_directory") printf '%s\n' "${main#"$MAIA_EXPORT_ROOT"}" | sed 's,/main.cf$,,' ;;
    "-h mail_version") echo 2.7.1 ;;
    "-h "*) sed -n "s/^$2 = //p" "$main" ;;
    "-n ") cat "$main" ;;
esac
X
cat >"$stub/ifconfig" <<'X'
#!/bin/sh
printf 'em0: flags=8843\n\tinet 192.0.2.1 netmask 0xffffff00\nlo0: flags=8049\n\tinet 127.0.0.1\n'
X
printf '#!/bin/sh\nexit 1\n' >"$stub/ip"
cat >"$stub/getent" <<'X'
#!/bin/sh
case "$2" in
    mx1.example.net | relay.example.net) echo "192.0.2.1       $2" ;;
    mx2.example.net) echo "192.0.2.2       $2" ;;
    mx3.example.net) echo "192.0.2.3       $2" ;;
    *) exit 2 ;;
esac
X
cat >"$stub/host" <<'X'
#!/bin/sh
for name in "$@"; do :; done
case "$name" in
    filter-pri.example.net)
        echo "$name mail is handled by 20 mx3.example.net."
        echo "$name mail is handled by 10 mx1.example.net."
        echo "$name mail is handled by 10 mx2.example.net." ;;
    *) echo "$name has no MX record" ;;
esac
X
chmod 755 "$stub"/*
PATH=$stub:$PATH
export PATH
# (for a host with jails alone)
jstub=$work/jstub
mkdir "$jstub"

shell=sh
files=$work/files
# export_from KIND HOST ARGS...: maia-export on that laid-out host; its files go
# to $files, what it says to $work/said
export_from() {
    kind=$1 name=$2
    shift 2
    # ($shell in words: busybox sh)
    MAIA_EXPORT_HOST=$name MAIA_EXPORT_ROOT=$work/$kind MAIA_EXPORT_PS=$work/$kind/ps \
        $shell "$top/maia-export" --out "$files" "$@" >"$work/said" 2>&1
}
said() { grep -F -e "$1" "$work/said" >/dev/null; }
# said_flat TEXT: whatever way it is wrapped
said_flat() { tr '\n' ' ' <"$work/said" | tr -s ' ' | grep -F -e "$1" >/dev/null; }
unpacked=$work/unpacked
unpack() {
    rm -rf "$unpacked"
    mkdir -p "$unpacked"
    gzip -dc "$files/maia-export-$1-$(date +%Y%m%d).tar.gz" | ( cd "$unpacked" && tar xf - ) \
        && mv "$unpacked/maia-export-$1"/* "$unpacked"/ && rmdir "$unpacked/maia-export-$1"
}
# has FILE PATTERN: does the file inside the export have it?
has() { grep -e "$2" "$unpacked/$1" >/dev/null 2>&1; }
parts_are() { [ "$(sed -n "s/^parts$tab//p" "$unpacked/manifest")" = "$1" ]; }
sums() { ( cd "$work/$1" && find . -type f -exec cksum {} \; | sort ); }
mode_of() { ls -l "$1" | cut -c 1-10; }
none_of() { [ -z "$(ls -a "$files" | grep -e "$1")" ]; }
kinds="freebsd-mxscan freebsd-port netbsd-web debian-all debian-webcron amavis"

checks() {
    rm -rf "$files"
    mkdir -p "$files"
    for kind in $kinds; do rm -rf "${work:?}/$kind"; sh "$here/old-host.sh" "$work/$kind" "$kind"; done

    note "[$with] a host that has nothing of Maia's, and what runs in its jails"
    # (the amavis host has a configuration, and nothing that runs it; FreeBSD's
    # ps shows what is in the host's jails as well)
    mkdir -p "$work/nothing" "$work/jailer"
    cp -R "$work/freebsd-mxscan/usr" "$work/jailer/"
    printf '#!/bin/sh\necho "${JAILED:-0}"\n' >"$jstub/sysctl"
    printf '#!/bin/sh\necho "  PID TT  STAT    TIME COMMAND"\necho "  733  -  SsJ  0:12.00 maiad (master) (perl)"\necho "  901  -  Ss   0:00.10 sshd: root"\n' >"$jstub/ps"
    chmod 755 "$jstub/sysctl" "$jstub/ps"
    seen() { MAIA_EXPORT_HOST=host.example.net MAIA_EXPORT_ROOT=$work/$1 PATH=$jstub:$PATH $shell "$top/maia-export" --out "$files" --show >"$work/said" 2>&1; }
    seen nothing
    if [ $? = 3 ] && said "Nothing of Maia's is " && none_of maia-export; then ok "nothing of Maia's: status 3"; else fail "nothing there:"; cat "$work/said"; fi
    seen jailer
    if said_flat "usr/local/etc/maiad.conf is here, but nothing runs or starts it"; then ok "a maiad in one of its jails is not this host's"; else fail "a jail's maiad:"; cat "$work/said"; fi
    JAILED=1; export JAILED
    seen jailer
    if said_flat "it runs, with /usr/local/etc/maiad.conf"; then ok "in the jail, it is"; else fail "in the jail:"; cat "$work/said"; fi
    unset JAILED

    note "[$with] maia-export on old hosts"
    sums freebsd-mxscan >"$work/before"
    if export_from freebsd-mxscan mx2.example.net --yes && unpack mx2.example.net && parts_are scan,mx; then
        ok "a FreeBSD host with the filter and Postfix is seen as that"
    else
        fail "maia-export on FreeBSD:"; cat "$work/said"
    fi
    sums freebsd-mxscan >"$work/after"
    if cmp -s "$work/before" "$work/after"; then ok "nothing on the host was changed"; else fail "the host was changed"; fi
    if [ "$(mode_of "$files"/maia-export-mx2.*.gz)" = -rw------- ] && [ "$(ls -A "$files" | wc -l | tr -d ' ')" = 1 ]; then
        ok "one file, for its owner only, and nothing left beside it"
    else
        fail "the file:"; ls -la "$files"
    fi
    if has maiad.conf mx2.example.net && has blowfish.key 'not a real key' && has spamassassin/rules/site.cf SITE_RULE && has spamassassin/init.pre TextCat \
            && has postfix/main.cf content_filter && has postfix/master.cf 10025 && has postfix/files/usr/local/etc/postfix/transport 10.0.0.20 \
            && has postfix/files/usr/local/etc/postfix/recipients.pcre abuse && has postfix/files/usr/local/etc/postfix/relay_domains example.com \
            && has postfix/files/usr/local/etc/postfix/aliases.cf 'query = SELECT 1'; then
        ok "with maiad.conf, the key, SpamAssassin's files, Postfix's files and the maps they name"
    else
        fail "what is in the file:"; ( cd "$unpacked" && find . -type f )
    fi
    if [ -z "$(find "$unpacked" -type f -exec grep -l -E 'swordfish|PRIVATE KEY' {} \;)" ] && [ ! -d "$unpacked/spamassassin/sa-update-keys" ] && [ ! -f "$unpacked/maia.conf" ] \
            && said "sasl_passwd: smtp_sasl_password_maps" && said "tls/key.pem"; then
        ok "without passwords for other servers and TLS keys, which it names, and without files of parts not here"
    else
        fail "what must not be in the file:"; cat "$work/said"
    fi
    if has database "^host${tab}sql1.example.net\$" && has database "^type${tab}pgsql\$" && has database "^here${tab}no\$" && said "sql1.example.net (the database)"; then
        ok "the database's host is named as another to look at"
    else
        fail "the database's host:"; cat "$unpacked/database" "$work/said"
    fi
    if has manifest "^filter_host${tab}smtp-amavis:\[127.0.0.1\]:10024${tab}127.0.0.1${tab}here\$" && ! said "(a filter)"; then
        ok "a filter on this host is no other host"
    else
        fail "the filter's host:"; cat "$unpacked/manifest" "$work/said"
    fi

    if export_from freebsd-port mx1.example.net --yes && unpack mx1.example.net && parts_are scan,mx \
            && said "set to start at boot" && said_flat "no web server runs or starts at boot" && [ ! -f "$unpacked/config.php" ] && [ ! -f "$unpacked/maia.conf" ]; then
        ok "a FreeBSD host with the port, everything stopped: the parts in use are seen, and those the port only brought are not"
    else
        fail "maia-export on a host with FreeBSD's port:"; cat "$work/said"
    fi
    if has database "^host${tab}sql1.example.net\$" && has database "^from${tab}/usr/local/etc/maia/maiad.conf\$" && said_flat "as /usr/local/etc/maia/maiad.conf says"; then
        ok "the database is the one of the part in use, not of the port's unused maia.conf"
    else
        fail "which file names the database:"; cat "$unpacked/database"
    fi
    if said_flat "Behind that name are mx1.example.net (this host), mx2.example.net, mx3.example.net" \
            && said_flat "mx2.example.net (a filter), mx3.example.net (a filter)" && ! said_flat "mx1.example.net (a filter)" \
            && [ "$(grep -c "^filter_host${tab}amavis:filter-pri.example.net:10024${tab}" "$unpacked/manifest")" = 3 ] \
            && has manifest "${tab}mx1.example.net${tab}here\$" && has manifest "${tab}mx3.example.net${tab}other\$"; then
        ok "a filter's name with several hosts behind it: they are named, without this one"
    else
        fail "the hosts behind the filter's name:"; cat "$work/said" "$unpacked/manifest"
    fi
    if export_from netbsd-web www.example.net --yes && unpack www.example.net && parts_are web,database && said_flat "set to start at boot, and does not run now"; then
        ok "a web server that is set to start at boot, and stopped, counts"
    else
        fail "maia-export on a host whose web server is stopped:"; cat "$work/said"
    fi

    if export_from debian-all mail.example.org --yes && unpack mail.example.org && parts_are scan,mx,web,cron,database \
            && has amavisd.conf 1.0.2 && has maia.conf template_dir && has config.php maia_sql_dsn && has templates/digest.tpl digest \
            && has blowfish.key 'real key' && has postfix/files/etc/postfix/transport 10.0.0.9; then
        ok "a Debian host with everything is seen as that (the filter named in master.cf, the web interface under the server's root)"
    else
        fail "maia-export on a Debian host with everything:"; cat "$work/said"; ( cd "$unpacked" && find . -type f )
    fi
    if has database "^password${tab}it's \"old\"\$" && has database "^type${tab}mysql\$" && has database "^here${tab}yes\$" && has database-access.txt "GRANT SELECT ON maia" \
            && ! said "it's \"old\"" && ! grep -F -e "it's \"old\"" "$unpacked/database-access.txt" >/dev/null; then
        ok "a password with quotes in it is read, and not shown"
    else
        fail "the database as it was found:"; cat "$unpacked/database" "$work/said"
    fi
    if [ "$(grep -c "^on${tab}/var/spool/cron/crontabs/amavis${tab}" "$unpacked/cron")" = 3 ] && has cron "^off${tab}.*send-quarantine-reminders" \
            && has cron "^on${tab}/usr/local/bin/maia-nightly, which it runs${tab}.*expire-quarantine-cache" && ! has cron 'backup-everything' && ! has cron 'learns what'; then
        ok "the jobs of a user's crontab: those that run, one switched off, one by a script of the site's; and no others"
    else
        fail "the jobs:"; cat "$unpacked/cron"
    fi
    if export_from debian-webcron web1.example.com --yes && unpack web1.example.com && parts_are web,cron && [ ! -f "$unpacked/maiad.conf" ] && [ ! -d "$unpacked/postfix" ] \
            && has config.php maia_sql_dsn && has maia.conf dsn && has templates/digest.tpl digest && said "but nothing runs"; then
        ok "a host with the web interface and the scripts, where a maiad.conf lies unused, is seen as that"
    else
        fail "maia-export on a host with web and cron:"; cat "$work/said"
    fi
    if ! export_from amavis other.example.com --yes && said "Nothing of Maia's is in use" && none_of 'maia-export-other'; then
        ok "amavisd-new and a web site of others' are not taken for Maia"
    else
        fail "maia-export on a host without Maia:"; cat "$work/said"
    fi

    note "[$with] a Postfix that asks a database for its domains"
    rm -rf "$work/freebsd-sqlmx" "$work/client"
    sh "$here/old-host.sh" "$work/freebsd-sqlmx" freebsd-sqlmx
    mkdir "$work/client"
    cat >"$work/client"/psql <<X
#!/bin/sh
# (a stand-in for one of 8.3: what it was asked, and with which password)
case " \$* " in *" --help "*) echo "  -W  force password prompt"; exit 0 ;; *" -w "*) echo "psql: invalid option -- w" >&2; exit 1 ;; esac
{ echo "args: \$*"; echo "password: \$PGPASSWORD"; sed 's/^/sql: /'; } >>"$work/client/log"
[ ! -e "$work/client/away" ] || { echo "psql: could not connect to server: Connection refused" >&2; exit 2; }
if grep 'SELECT domain, transport' "$work/client/log" >/dev/null; then printf 'example.net\tsmtp:[mail.example.net]\nexample.com\tsmtp:[10.0.0.20]:2525\nplain.example\t\n'
else printf 'example.net\t1\nexample.com\t1\nplain.example\t1\n'; fi
X
    chmod 755 "$work/client/psql"
    _path=$PATH
    PATH=$work/client:$PATH MAIA_EXPORT_ASK=1
    export PATH MAIA_EXPORT_ASK
    _dir=$unpacked/postfix/files/usr/local/etc/postfix
    if export_from freebsd-sqlmx mx5.example.net --yes && unpack mx5.example.net \
            && [ "$(tr '\t\n' '= ' <"$_dir/routes.cf.list")" = 'example.net=smtp:[mail.example.net] example.com=smtp:[10.0.0.20]:2525 ' ] \
            && [ "$(grep -c . "$_dir/relaydomains.cf.list")" = 3 ] && [ ! -e "$_dir/aliases.cf.list" ]; then
        ok "the domains and routes that Postfix asks a database for are listed, and not the addresses of people"
    else
        fail "the lists from the database:"; cat "$work/said" "$work/client/log"; find "$unpacked/postfix"
    fi
    if grep '^args: -h db5.example.net -p 5433 -U postfix -d postfix ' "$work/client/log" >/dev/null && grep '^password: swordfish 2$' "$work/client/log" >/dev/null \
            && grep '^sql: SELECT domain, transport FROM transport WHERE domain IS NOT NULL AND active;$' "$work/client/log" >/dev/null && grep '^sql: BEGIN READ ONLY;$' "$work/client/log" >/dev/null \
            && ! grep '^args:.*swordfish' "$work/client/log" >/dev/null && [ -z "$(find "$unpacked" -type f -exec grep -l swordfish {} \;)" ] && ! said swordfish; then
        ok "with Postfix's own account, only reading, and its password is in no command line, no message and no file"
    else
        fail "how the database was asked:"; cat "$work/client/log"
    fi
    if has manifest "^left${tab}/usr/local/etc/postfix/canonical${tab}canonical_maps: only its table is there" && ! has manifest 'no-such.sock' && ! has manifest 'body_checks:'; then
        ok "a map of which only the table is there is named; a socket is not taken for one"
    else
        fail "what was not packed:"; grep '^left' "$unpacked/manifest"
    fi
    touch "$work/client/away"
    if export_from freebsd-sqlmx mx6.example.net --yes && said_flat "transport_maps: its domains could not be listed. db5.example.net:5433 did not answer it: psql: could not connect"; then
        ok "a database that does not answer is said"
    else
        fail "a database that is away:"; cat "$work/said"
    fi
    PATH=$_path
    unset MAIA_EXPORT_ASK
    rm -f "$files"/maia-export-mx5* "$files"/maia-export-mx6*

    note "[$with] maia-export: what is asked and named"
    if printf '\n' | export_from freebsd-mxscan mx3.example.net && unpack mx3.example.net && parts_are scan,mx && said "Is that right?"; then
        ok "Enter confirms what was found"
    else
        fail "Enter:"; cat "$work/said"
    fi
    if printf 'no\nscan, frobnicate\nweb\nscan cron\n' | export_from freebsd-mxscan mx4.example.net && unpack mx4.example.net && parts_are scan,cron \
            && said "no part 'frobnicate'" && said "name its folder with --web" && has maia.conf dsn && [ ! -d "$unpacked/postfix" ]; then
        ok "other parts can be named, and one that is not here is refused"
    else
        fail "naming the parts:"; cat "$work/said"
    fi
    if export_from freebsd-port mx8.example.net --parts cron && unpack mx8.example.net && has database "^from${tab}/usr/local/etc/maia/maia.conf\$"; then
        ok "the database goes by the parts as they are named"
    else
        fail "the database of a named part:"; cat "$work/said"
    fi
    if ! export_from freebsd-mxscan mx5.example.net </dev/null && said "nothing was written" && none_of mx5; then
        ok "without an answer nothing is written"
    else
        fail "no answer:"; cat "$work/said"
    fi
    if export_from debian-all mx6.example.net --show && said "nothing was written" && said "GRANT SELECT" && none_of mx6; then
        ok "--show says what it finds and writes nothing"
    else
        fail "--show:"; cat "$work/said"
    fi
    if export_from debian-webcron web2.example.com --parts=scan,web && unpack web2.example.com && parts_are scan,web && has maiad.conf mydomain; then
        ok "--parts does without the question"
    else
        fail "--parts:"; cat "$work/said"
    fi
    if ! export_from amavis other.example.com --parts scan --yes && said "name it with --maiad-conf" \
            && export_from amavis other.example.com --parts scan --maiad-conf /etc/amavis/amavisd.conf && unpack other.example.com && has amavisd.conf example.com; then
        ok "--maiad-conf names a file in an unusual place"
    else
        fail "--maiad-conf:"; cat "$work/said"
    fi
    if ! export_from debian-all mx7.example.net --yes --dump && said "the database did not answer" && none_of mx7; then
        ok "--dump without a database that answers is refused"
    else
        fail "--dump:"; cat "$work/said"
    fi
    if $shell "$top/maia-export" --help >"$work/said" 2>&1 && said "--maiad-conf FILE" && said "./install --import" && ! said "set -u" \
            && [ -z "$(awk 'length($0) > 79' "$work/said")" ]; then
        ok "--help"
    else
        fail "--help:"; cat "$work/said"
    fi
}

if [ $# -gt 0 ]; then
    for shell in "$@"; do with=$shell; checks; done
else
    for shell in sh dash bash mksh ksh "busybox sh"; do
        # (busybox: with its own tools, as a system that has no others)
        command -v "${shell%% *}" >/dev/null 2>&1 || continue
        with=$shell
        checks
    done
    # The tools of other systems, under /bin/sh: awk as the BSDs have it, and
    # mawk, which old Debian has; BusyBox's
    shell=sh
    for awk in original-awk mawk gawk; do
        command -v "$awk" >/dev/null 2>&1 || continue
        printf '#!/bin/sh\nexec %s "$@"\n' "$awk" >"$stub/awk"
        chmod 755 "$stub/awk"
        with=$awk
        checks
        rm -f "$stub/awk"
    done
    if command -v busybox >/dev/null 2>&1; then
        for tool in awk sed grep tar gzip tr cut sort head tail find; do
            printf '#!/bin/sh\nexec busybox %s "$@"\n' "$tool" >"$stub/$tool"
            chmod 755 "$stub/$tool"
        done
        with="BusyBox's tools"
        checks
    fi
fi

echo
if [ "$failures" = 0 ]; then echo "All of it passed."; else echo "$failures failed."; exit 1; fi
