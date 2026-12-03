#!/bin/sh
# Copy the patched wlan.ko and the router scripts to the Mudi's
# /root/wlan-fix-20261203, then verify each file there by sha256. Changes
# nothing else on the router; router/apply.sh installs.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
B=/root/wlan-fix-20261203
FIX_SHA=cfca17772517e5ef056aed8b34506c61d8fd855380dd753ae5e17a23c92979f7

if [ "$(sha256sum "$H/out/wlan.ko" | cut -d' ' -f1)" != "$FIX_SHA" ]; then
    echo "push: $H/out/wlan.ko is not the patched module (run make-patch.sh)" >&2
    exit 1
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$H/out/wlan.ko" "$H/router/"* "$tmp/"
cd "$tmp"
sha256sum wlan.ko check.sh wlan-fix.init > payload.sha256
# space-separated: the list also goes inside a remote command line
files=$(ls | tr '\n' ' ')

"$SSH" "mkdir -p $B && chmod 700 $B"
for f in $files; do
    "$SSH" "cat > $B/$f" < "$f"
done
"$SSH" "chmod 755 $B/*.sh $B/wlan-fix.init"

local_sums=$(sha256sum $files)
remote_sums=$("$SSH" "cd $B && sha256sum $files")
if [ "$local_sums" != "$remote_sums" ]; then
    echo "push: hash mismatch on the router" >&2
    printf 'local:\n%s\nremote:\n%s\n' "$local_sums" "$remote_sums" >&2
    exit 1
fi
echo "push: $(echo $files | wc -w) files in $B verified by sha256"
