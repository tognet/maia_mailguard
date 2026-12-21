#!/bin/sh
# Scratch probe: auth_username_format forms that take both "user" and
# "user@maia.test" (any case) for a system account, and refuse other
# domains, on this system's Dovecot, set up by installer-lib.sh.
set -u
. ./linux/scripts/installer-lib.sh
printf 'HOST=mx\nFQDN=mx.maia.test\nDOMAIN=maia.test\nDBSERVER=localhost\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=x\nWEBSRV=mx.maia.test\nDB_INSTALL\nDELIVERY=local\n' >installer.tmpl
if command -v apt-get >/dev/null; then export DEBIAN_FRONTEND=noninteractive; apt-get update -q >/dev/null; apt-get install -y -q postfix openssl passwd >/dev/null 2>&1
elif command -v dnf >/dev/null; then dnf -y -q install postfix openssl procps-ng shadow-utils >/dev/null 2>&1
else pacman -Syu --noconfirm --needed postfix openssl >/dev/null 2>&1; fi
postconf -e "myhostname=mx.maia.test" "mydomain=maia.test"
mkdir -p "$(postconf -h queue_directory)"
"$(postconf -h command_directory)/postfix" check >/dev/null 2>&1
tls_setup >/dev/null
dovecot_install >/tmp/dv-install.log 2>&1 || tail -5 /tmp/dv-install.log
ver=$(dovecot --version)
dovecot_setup postconf >/dev/null
conf="$(dovecot_conf_dir)/dovecot.conf"
cp "$conf" /tmp/dovecot.conf.base
useradd -m -s /usr/sbin/nologin tester 2>/dev/null || useradd -m tester
echo 'tester:Probe-pass-1' | chpasswd
echo "===== Dovecot $ver"

try() {
  cp /tmp/dovecot.conf.base "$conf"
  printf '%s\n' "auth_username_format = $1" >>"$conf"
  echo
  echo "--- auth_username_format = $1"
  if ! err=$(doveconf -n 2>&1 >/dev/null) || [ -n "$err" ]; then
    echo "    doveconf: $err" | head -n 3
    [ -z "$(doveconf -n 2>/dev/null)" ] && return
  fi
  echo "    doveconf -n: $(doveconf -n 2>/dev/null | grep auth_username_format)"
  dovecot </dev/null >/tmp/dv-start.log 2>&1 || { echo "    dovecot did not start: $(cat /tmp/dv-start.log)"; return; }
  sleep 1
  for u in tester Tester tester@maia.test Tester@Maia.Test tester@other.test tester@maia.test.evil; do
    r=$(doveadm auth login "$u" Probe-pass-1 2>&1 | tr '\n' ' ')
    case "$r" in
      *"auth succeeded"*) printf '    %-22s ok   (%s)\n' "$u" "$(echo "$r" | grep -o 'user=[^ ]*' | tail -n 1)" ;;
      *) printf '    %-22s FAIL %s\n' "$u" "$(echo "$r" | cut -c1-120)" ;;
    esac
  done
  doveadm stop >/dev/null 2>&1
  sleep 1
}

case "$ver" in
2.3*|2.2*)
  try '%{if;%d;eq;maia.test;%Ln;%Lu}'
  try '%{if;%Ld;eq;maia.test;%Ln;%Lu}'
  ;;
*)
  try '%{user | lower | regexp("@maia[.]test$", "")}'
  try '%{user | lower | regexp("^(.*)@maia[.]test$", "\\1")}'
  try '%{user | lower | regexp("^(.*)@maia[.]test$", "\1")}'
  try '%{user | lower | regexp("^(.*)@(maia[.]test|other[.]example)$", "\\1")}'
  try '%{user | domain | lower | if("eq", "maia.test", user | username | lower, user | lower)}'
  ;;
esac
