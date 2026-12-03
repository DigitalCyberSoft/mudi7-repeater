#!/bin/sh
# Run a command on the Mudi (root@192.168.8.1) over one shared SSH connection.
#
# The password is read from $MUDI_PASS_FILE (default /tmp/mudi.txt). It is never
# stored in this folder. The router's host key is pinned in ./known_hosts. When
# a Tailscale exit node routes 192.168.8.1 into the tunnel (LAN access off),
# the connection is bound to wlan0 through bindproxy.py.
# MUDI_HOST=<address> reaches the router another way (for example its tailnet
# address when this laptop is not on the Mudi's Wi-Fi); the host key is still
# checked against the pinned 192.168.8.1 entry (HostKeyAlias).
#
# usage: mudi-ssh.sh '<remote command>'
#        mudi-ssh.sh -O exit        (close the shared connection)
T=$(dirname "$(readlink -f "$0")")
host=${MUDI_HOST:-192.168.8.1}
# XDG_RUNTIME_DIR can name another user's directory (on 2026-12-03 it was
# /run/user/0 for uid 1000), so take the first writable one.
rd=${XDG_RUNTIME_DIR:-/tmp}
[ -w "$rd" ] || rd=/run/user/$(id -u)
[ -w "$rd" ] || rd=/tmp
cp="$rd/cm-mudi${MUDI_HOST:+-$MUDI_HOST}"
if [ "$1" = "-O" ]; then
    exec ssh -o ControlPath="$cp" -O "$2" "root@$host"
fi
export MUDI_PASS_FILE="${MUDI_PASS_FILE:-/tmp/mudi.txt}"
if [ ! -r "$MUDI_PASS_FILE" ]; then
    echo "mudi-ssh: cannot read the password file $MUDI_PASS_FILE" >&2
    exit 2
fi
if [ "$host" = 192.168.8.1 ] && ip route get 192.168.8.1 2>/dev/null | grep -q "dev tailscale0"; then
    set -- -o "ProxyCommand=python3 -I $T/bindproxy.py %h %p wlan0" "root@$host" "$@"
else
    set -- "root@$host" "$@"
fi
SSH_ASKPASS="$T/mudi-askpass.sh" SSH_ASKPASS_REQUIRE=force exec ssh \
    -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$T/known_hosts" \
    -o HostKeyAlias=192.168.8.1 \
    -o PreferredAuthentications=password,keyboard-interactive -o PubkeyAuthentication=no \
    -o ControlMaster=auto -o ControlPath="$cp" -o ControlPersist=20m -o ConnectTimeout=10 \
    "$@"
