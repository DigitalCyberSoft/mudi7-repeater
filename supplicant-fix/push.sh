#!/bin/sh
# Copy the patched upstream wpa_supplicant, the boot hook that accepts both
# builds, and the router scripts to the Mudi's /root/supplicant-fix-20261203,
# then verify each file there by sha256. Changes nothing else on the router.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
B=/root/supplicant-fix-20261203
NEW=ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033
# out/ holds a later build since 2026-12-03 14:55; this kit deploys the backup
BIN=$H/../wpa-supplicant-roam/backup/wpa_supplicant-2.12.1-patched-2

if [ "$(sha256sum "$BIN" | cut -d' ' -f1)" != "$NEW" ]; then
    echo "push: $BIN is not the patched build $NEW" >&2
    exit 1
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$BIN" "$H/../stationary-roam/router/wpa-roam.init" "$H/router/"*.sh "$tmp/"
cd "$tmp"
sha256sum wpa_supplicant wpa-roam.init > payload.sha256
# space-separated: the list also goes inside a remote command line
files=$(ls | tr '\n' ' ')

"$SSH" "mkdir -p $B && chmod 700 $B"
for f in $files; do
    "$SSH" "cat > $B/$f" < "$f"
done
"$SSH" "chmod 755 $B/*.sh"

local_sums=$(sha256sum $files)
remote_sums=$("$SSH" "cd $B && sha256sum $files")
if [ "$local_sums" != "$remote_sums" ]; then
    echo "push: hash mismatch on the router" >&2
    printf 'local:\n%s\nremote:\n%s\n' "$local_sums" "$remote_sums" >&2
    exit 1
fi
echo "push: $(echo $files | wc -w) files in $B verified by sha256"
