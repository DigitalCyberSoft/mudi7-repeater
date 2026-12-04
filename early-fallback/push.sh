#!/bin/sh
# Copy the early-fallback kit to the Mudi's /root/early-fallback-20261203 and
# verify each file by sha256 there. Changes nothing else on the router;
# preflight.sh and deploy.sh are run separately. Needs the stationary-roam
# kit's lib.sh in /root/stationary-roam-20261203 and the uplink-band kit in
# /root/uplink-band-20261203.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
C=/root/early-fallback-20261203

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/out/backup"
cp "$H/router/"*.sh "$tmp/out/"
cp "$H/backup/WCNSS_qcom_cfg.ini.before" "$tmp/out/backup/"
cd "$tmp/out"
sha256sum pref-set.sh country-set.sh revert.sh deploy.sh preflight.sh backup/WCNSS_qcom_cfg.ini.before > payload.sha256
# space-separated: the list is also sent inside a remote command line
files=$(find . -type f | sed 's#^\./##' | sort | tr '\n' ' ')

"$SSH" "mkdir -p $C/backup && chmod 700 $C && test -f /root/stationary-roam-20261203/lib.sh && test -f /root/uplink-band-20261203/setband.sh"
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
