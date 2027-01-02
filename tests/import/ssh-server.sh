# tests/import/ssh-server.sh: an ssh server of the test's own, for
# tests/import/ssh.sh and database-steps.sh, which read it: on 127.0.0.1, port
# $sshport. Its accounts are the old hosts, laid out in folders of $work:
#
#   old-sudo   csh; logs in with the password sudo-pw, which sudo asks for;
#              web1.example.com (debian-webcron), in $work/webcron
#   old-key    logs in with new-admin's key; sudo or doas asks for nothing;
#              mail.example.org (debian-all), in $work/all
#   old-su     logs in with that key, and only su helps, with root-pw; ports are
#              not forwarded; web.example.net (netbsd-web), in $work/web
#
# new-admin is the one who uses sudo on the new host. All of that stays, and
# root's password is root-pw: it is for a host that is thrown away afterwards.
# It needs $top, $work, $os and fail; stop_sshd is for the end.
sshport=2222
umask 022
stop_sshd() { [ ! -s "$work/sshd.pid" ] || kill "$(cat "$work/sshd.pid")" 2>/dev/null; for u in old-key old-sudo old-su; do pkill -u "$u" 2>/dev/null; done; }

# --- the accounts: account NAME SHELL PASSWORD
account() {
    case "$os" in
    freebsd) pw useradd "$1" -m -s "$2" -G wheel; printf '%s\n' "$3" | pw usermod "$1" -h 0 ;;
    openbsd) useradd -m -s "$2" -G wheel -p "$(printf '%s\n' "$3" | encrypt)" "$1" ;;
    netbsd) useradd -m -s "$2" -G wheel -p "$(pwhash "$3")" "$1" ;;
    *) useradd -m -s "$2" "$1" && printf '%s:%s\n' "$1" "$3" | chpasswd ;;
    esac || fail "the account $1"
}
csh=$(command -v tcsh || command -v csh)
account old-sudo "$csh" sudo-pw
account old-key /bin/sh key-pw
account old-su /bin/sh su-pw
account new-admin /bin/sh admin-pw
case "$os" in
freebsd) echo root-pw | pw usermod root -h 0 ;;
openbsd) usermod -p "$(echo root-pw | encrypt)" root ;;
netbsd) usermod -p "$(pwhash root-pw)" root ;;
*) echo root:root-pw | chpasswd ;;
esac
case "$os" in freebsd) etc=/usr/local/etc ;; netbsd) etc=/usr/pkg/etc ;; *) etc=/etc ;; esac
# (what the server says of the old host has to get through)
if command -v sudo >/dev/null 2>&1; then
    [ -d "$etc/sudoers.d" ] || mkdir "$etc/sudoers.d"
    printf 'Defaults env_keep += "MAIA_EXPORT_ROOT MAIA_EXPORT_PS MAIA_EXPORT_HOST"\nold-sudo ALL=(ALL) ALL\n' >"$etc/sudoers.d/maia-test"
    chmod 440 "$etc/sudoers.d/maia-test"
    has_sudo=1
else has_sudo=0; fi
if command -v doas >/dev/null 2>&1; then
    printf 'permit nopass keepenv old-key\n' >"$etc/doas.conf"
    chown root "$etc/doas.conf"
    chmod 600 "$etc/doas.conf"
    has_doas=1
elif [ "$has_sudo" = 1 ]; then
    printf 'old-key ALL=(ALL) NOPASSWD: ALL\n' >>"$etc/sudoers.d/maia-test"
    has_doas=0
fi
echo "sudo: $has_sudo, doas: $has_doas"

# --- the old hosts, and the server
sh "$top/tests/import/old-host.sh" "$work/web" netbsd-web
sh "$top/tests/import/old-host.sh" "$work/webcron" debian-webcron
sh "$top/tests/import/old-host.sh" "$work/all" debian-all
mkdir "$work/bin"
printf '#!/bin/sh\nmain=$MAIA_EXPORT_ROOT/etc/postfix/main.cf\n[ -f "$main" ] || exit 1\ncase "$1 ${2:-}" in\n"-h config_directory") echo /etc/postfix ;;\n"-h "*) sed -n "s/^$2 = //p" "$main" ;;\n"-n ") cat "$main" ;;\nesac\n' >"$work/bin/postconf"
chmod 755 "$work/bin/postconf"
ssh-keygen -q -t ed25519 -N '' -f "$work/hostkey"
# (files get other permissions than they are made with in the homes on GitHub's
# runners, so all of them are set)
for u in new-admin root; do
    h=$(eval "echo ~$u")
    mkdir -p "$h/.ssh"
    chmod 700 "$h/.ssh"
done
h=$(eval echo ~new-admin)
rm -f /root/.ssh/known_hosts "$h/.ssh"/*
ssh-keygen -q -t ed25519 -N '' -f "$h/.ssh/id_ed25519"
printf 'Host old-web\n  HostName 127.0.0.1\n  Port %s\n  User old-key\n  StrictHostKeyChecking accept-new\nHost 127.0.0.1\n  StrictHostKeyChecking accept-new\n' "$sshport" >"$h/.ssh/config"
chmod 600 "$h/.ssh/config" "$h/.ssh/id_ed25519"
chown -R new-admin "$h/.ssh"
for u in old-key old-su; do
    o=$(eval "echo ~$u")
    mkdir -p "$o/.ssh"
    cp "$h/.ssh/id_ed25519.pub" "$o/.ssh/authorized_keys"
    chown -R "$u" "$o/.ssh"
    chmod 700 "$o/.ssh"
    chmod 600 "$o/.ssh/authorized_keys"
    chmod 755 "$o"
done
cat >"$work/sshd_config" <<X
Port $sshport
ListenAddress 127.0.0.1
HostKey $work/hostkey
PidFile $work/sshd.pid
PasswordAuthentication yes
KbdInteractiveAuthentication no
PermitRootLogin no
AllowTcpForwarding yes
LogLevel VERBOSE
Match User old-key
    SetEnv MAIA_EXPORT_ROOT=$work/all MAIA_EXPORT_PS=$work/all/ps MAIA_EXPORT_HOST=mail.example.org
Match User old-sudo
    SetEnv MAIA_EXPORT_ROOT=$work/webcron MAIA_EXPORT_PS=$work/webcron/ps MAIA_EXPORT_HOST=web1.example.com
Match User old-su
    AllowTcpForwarding no
    SetEnv MAIA_EXPORT_ROOT=$work/web MAIA_EXPORT_PS=$work/web/ps MAIA_EXPORT_HOST=web.example.net
X
mkdir -p /run/sshd /var/empty 2>/dev/null
"$(command -v sshd || echo /usr/sbin/sshd)" -f "$work/sshd_config" -E "$work/sshd.log" || { fail "sshd"; cat "$work/sshd.log"; exit 1; }
