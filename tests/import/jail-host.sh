# tests/import/jail-host.sh: an old host with FreeBSD jails, for
# tests/import/ssh.sh, which reads it after ssh-server.sh. On FreeBSD the jails
# are real ones, set up in /etc/jail.conf and started with rc.d/jail; on other
# systems jls, jexec and uname are stand-ins for those of FreeBSD 15, or of
# FreeBSD 7 (jails_of 7). The account old-jails logs in on their host with
# new-admin's key, where root is to be had without a password; its host has no
# Maia itself.
#
#   mailfilter  mx2.example.net, mail server and scanner (freebsd-mxscan), at
#               $jail_ip, which is its 127.0.0.1 too
#   www         www.example.net, with the addresses of its host; no Maia
#   apart       with a network of its own, and no host name; no Maia
#   spare       is set up, and does not run
#
# It is for a host that is thrown away afterwards. jails_end is for the end.
jails=/var/tmp/maia-jails
mkdir -p "$jails"
sh "$top/tests/import/old-host.sh" "$jails/mailfilter" freebsd-mxscan
mkdir -p "$jails/www" "$jails/apart" "$jails/mailfilter/usr/local/sbin" "$jails/mailfilter/var/tmp"
cat >"$jails/mailfilter/usr/local/sbin/postconf" <<'P'
#!/bin/sh
main=${MAIA_EXPORT_ROOT:-}/usr/local/etc/postfix/main.cf
case "$1 ${2:-}" in
"-h config_directory") echo /usr/local/etc/postfix ;;
"-h "*) sed -n "s/^$2 = //p" "$main" ;;
"-n ") cat "$main" ;;
esac
P
chmod 755 "$jails/mailfilter/usr/local/sbin/postconf"

account old-jails /bin/sh jails-pw
h=$(eval echo ~old-jails)
mkdir -p "$h/.ssh"
cp "$(eval echo ~new-admin)/.ssh/id_ed25519.pub" "$h/.ssh/authorized_keys"
chown -R old-jails "$h/.ssh"
chmod 700 "$h/.ssh"
chmod 600 "$h/.ssh/authorized_keys"
chmod 755 "$h"
if [ "$has_doas" = 1 ]; then printf 'permit nopass keepenv old-jails\n' >>"$etc/doas.conf"
else printf 'old-jails ALL=(ALL) NOPASSWD: ALL\n' >>"$etc/sudoers.d/maia-test"; fi

case "$os" in
freebsd)
    jail_ip=10.99.0.5
    ifconfig lo0 alias "$jail_ip/32"
    for j in mailfilter www apart; do
        for d in bin sbin lib libexec usr/bin usr/sbin usr/lib usr/libexec usr/share usr/local/bin usr/local/lib; do
            mkdir -p "$jails/$j/$d"
            mount_nullfs -o ro "/$d" "$jails/$j/$d" || fail "mount_nullfs /$d"
        done
        for d in dev tmp var/tmp var/run etc root; do mkdir -p "$jails/$j/$d"; done
        chmod 1777 "$jails/$j/tmp" "$jails/$j/var/tmp"
    done
    [ ! -e /etc/jail.conf ] || { fail "/etc/jail.conf is there already"; exit 1; }
    cat >/etc/jail.conf <<J
exec.clean;
mount.devfs;
persist;
path = "$jails/\${name}";

mailfilter {
       host.hostname = "mx2.example.net";
       ip4.addr = "$jail_ip";
}
www {
       host.hostname = "www.example.net";
       ip4 = inherit;
}
apart {
       vnet;
}
spare {
       host.hostname = "spare.example.net";
       ip4.addr = "$jail_ip";
}
J
    service jail onestart mailfilter www apart
    # (a filter that runs, by its name)
    cp /bin/sleep "$jails/mailfilter/usr/local/sbin/maiad"
    jexec mailfilter /usr/sbin/daemon -f /usr/local/sbin/maiad 3600
    sleep 1
    jls -v
    for j in mailfilter www apart; do for p in name host.hostname ip4 ip4.addr vnet; do echo "$j: $p is '$(jls -j "$j" "$p")'"; done; done
    # (Python's own library is not where the jail looks)
    jexec mailfilter /sbin/ldconfig -m /usr/local/lib
    jail_number=$(jls -j mailfilter jid)
    jail_start="service jail onestart spare"
    jails_end() {
        service jail onestop mailfilter www apart
        for j in mailfilter www apart; do
            mount -p | awk -v d="$jails/$j/" 'index($2, d) == 1 { print $2 }' | while read -r m; do umount "$m"; done
        done
        if mount -p | grep "$jails/" >/dev/null; then echo "still mounted below $jails"; else rm -rf "${jails:?}"; fi
        rm -f /etc/jail.conf
        ifconfig lo0 -alias "$jail_ip"
    }
    jails_of() { return 1; }
    in_jail() { jexec mailfilter "$@"; }
    ;;
*)
    real_uname=$(command -v uname)
    uname_is() {
        printf '#!/bin/sh\nif [ "$1" = -r ]; then echo %s; else exec %s "$@"; fi\n' "$1" "$real_uname" >/usr/local/bin/uname
        chmod 755 /usr/local/bin/uname
    }
    jail_ip=127.0.0.5
    jail_number=3
    jail_start="/etc/rc.d/jail onestart spare"
    [ ! -x /usr/sbin/service ] || jail_start="service jail onestart spare"
    mkdir -p /usr/local/bin "$work/no-maia"
    : >"$work/no-maia/ps"
    printf '3|mailfilter|mx2.example.net|disable|%s,10.99.0.6|inherit\n4|www|www.example.net|inherit||inherit\n5|apart||disable||new\n' "$jail_ip" >"$jails/list"
    cat >/usr/local/bin/jls <<J
#!/bin/sh
list=$jails/list
J
    cat >>/usr/local/bin/jls <<'J'
if [ "$(uname -r)" = 7.4-RELEASE ]; then
    echo "   JID  IP Address      Hostname                      Path"
    awk -F '|' '{ split($5, a, ","); printf "%6d  %-15.15s %-29.29s /jails/%s\n", $1, (a[1] == "" ? "-" : a[1]), ($3 == "" ? "-" : $3), $2 }' "$list"
    exit 0
fi
j=
if [ "$1" = -j ]; then j=$2; shift 2; fi
case "$1" in jid) n=1 ;; name) n=2 ;; host.hostname) n=3 ;; ip4) n=4 ;; ip4.addr) n=5 ;; vnet) n=6 ;; *) echo "jls: unknown parameter: $1" >&2; exit 1 ;; esac
awk -F '|' -v j="$j" -v n="$n" 'j == "" || $1 == j || $2 == j { print ($n == "" ? "\"\"" : $n) }' "$list"
J
    cat >/usr/sbin/jexec <<J
#!/bin/sh
list=$jails/list
jails=$jails
J
    cat >>/usr/sbin/jexec <<'J'
echo "$*" >>$jails/calls
# (the number alone: FreeBSD 7 knows no other)
name=$(awk -F '|' -v j="$1" '$1 == j { print $2 }' "$list")
[ -n "$name" ] || { echo "jexec: jail \"$1\" not found" >&2; exit 1; }
shift
MAIA_EXPORT_ROOT=$jails/$name MAIA_EXPORT_PS=$jails/$name/ps PATH=$jails/$name/usr/local/sbin:$PATH
[ -n "${MAIA_EXPORT_HOST:-}" ] || MAIA_EXPORT_HOST=$(awk -F '|' -v n="$name" '$2 == n { print $3 }' "$list")
export MAIA_EXPORT_ROOT MAIA_EXPORT_PS MAIA_EXPORT_HOST PATH
[ -f "$MAIA_EXPORT_PS" ] || : >"$MAIA_EXPORT_PS"
exec "$@"
J
    uname_is 15.1-RELEASE
    : >"$jails/calls"
    chmod 666 "$jails/calls"
    chmod 755 /usr/local/bin/jls /usr/sbin/jexec
    mkdir -p /etc/jail.conf.d
    printf '# spare {\nspare\n{\n  path = /jails/spare;\n}\n' >/etc/jail.conf.d/spare.conf
    cat >>"$work/sshd_config" <<J
Match User old-jails
    SetEnv MAIA_EXPORT_ROOT=$work/no-maia MAIA_EXPORT_PS=$work/no-maia/ps
J
    kill -HUP "$(cat "$work/sshd.pid")"
    sleep 1
    jails_end() { rm -rf "${jails:?}" /usr/local/bin/jls /usr/sbin/jexec /usr/local/bin/uname /var/run/jail_mailfilter.id /etc/jail.conf.d; }
    # jails_of 7: what is before FreeBSD 8
    jails_of() {
        # (where a login finds the stand-in for uname first)
        [ "$os" = linux ] || return 1
        uname_is 7.4-RELEASE
        echo 3 >/var/run/jail_mailfilter.id
        rm -rf /etc/jail.conf.d
    }
    in_jail() { "$@"; }
    ;;
esac
