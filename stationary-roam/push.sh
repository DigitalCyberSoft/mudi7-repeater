#!/bin/sh
# Copy the stationary-roam payload to the Mudi's /root/stationary-roam-20261203
# and verify each file by sha256 there. Changes nothing else on the router;
# preflight.sh and deploy.sh are run separately.
#   v1/  gl-repeater modules with fixes 2-4 (installed 2026-12-01), for revert
#   v2/  the same plus fix 5, built here with patch_glrepeater.py --keep-ap
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
P=$H/../gl-repeater-patches
B=/root/stationary-roam-20261203

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/out/v1" "$tmp/out/v2"
python3 -I "$P/patch_glrepeater.py" --keep-ap "$P/orig" "$tmp/build" > /dev/null
cp "$tmp/build/repeater.lua" "$tmp/build/repeater-vendor.lua" "$tmp/out/v2/"
(cd "$tmp/out/v2" && sha256sum -c --quiet "$H/v2.sha256")
cp "$P/patched/repeater.lua" "$P/patched/repeater-vendor.lua" "$tmp/out/v1/"
(cd "$tmp/out/v1" && sha256sum -c --quiet --ignore-missing "$P/router/patched.sha256")
cp "$H/backup/WCNSS_qcom_cfg.ini.orig" "$H/router/"*.sh "$H/router/wpa-roam.init" "$tmp/out/"
cd "$tmp/out"
sha256sum v1/repeater.lua v1/repeater-vendor.lua v2/repeater.lua v2/repeater-vendor.lua \
    WCNSS_qcom_cfg.ini.orig wpa-roam.init > payload.sha256
# space-separated: the list is also sent inside a remote command line, where a
# newline would start a new command
files=$(find . -type f | sed 's#^\./##' | sort | tr '\n' ' ')

"$SSH" "mkdir -p $B/v1 $B/v2 && chmod 700 $B"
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
