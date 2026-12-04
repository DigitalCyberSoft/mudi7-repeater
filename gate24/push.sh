#!/bin/sh
# Copy the gate24 kit to the Mudi's /root/gate24-20261203 and verify each
# file by sha256 there. Changes nothing else on the router; install.sh is
# run separately. install.sh takes qcacld-drvcmd from /root/diag.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
C=/root/gate24-20261203

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/out"
cp "$H/router/gate24.sh" "$H/router/gate24.init" "$H/router/install.sh" "$H/router/uninstall.sh" "$tmp/out/"
cd "$tmp/out"
sha256sum gate24.sh gate24.init install.sh uninstall.sh > payload.sha256
# space-separated: the list is also sent inside a remote command line
files=$(find . -type f | sed 's#^\./##' | sort | tr '\n' ' ')

"$SSH" "mkdir -p $C && chmod 700 $C && test -x /root/diag/qcacld-drvcmd"
for f in $files; do
    "$SSH" "cat > $C/$f" < "$f"
done
"$SSH" "chmod 755 $C/*.sh"

local_sums=$(sha256sum $files)
remote_sums=$("$SSH" "cd $C && sha256sum $files")
if [ "$local_sums" != "$remote_sums" ]; then
    echo "push: hash mismatch on the router" >&2
    printf 'local:\n%s\nremote:\n%s\n' "$local_sums" "$remote_sums" >&2
    exit 1
fi
echo "push: $(echo $files | wc -w) files in $C verified by sha256"
