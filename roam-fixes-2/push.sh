#!/bin/sh
# Copy the payload (upstream wpa_supplicant with patches 0001-0003, the boot
# hook that accepts it, repeater.lua with fixes 2-6) and the router scripts
# to the Mudi's /root/roam-fixes-2-20261203, then verify each file there by
# sha256. Changes nothing else on the router.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
M=$(dirname "$H")
SSH=$M/tools/mudi-ssh.sh
B=/root/roam-fixes-2-20261203
NEW=231e12194adf8b06a2e67baa8af33f42a2df752be1d128da878caee0e6f70b02
REP_V3=66e9c334607cba8af7dc7b86845ee0f5672c02d9d47c234842aae0921d5f82d7

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/p" "$tmp/glr"
python3 -I "$M/gl-repeater-patches/patch_glrepeater.py" --keep-ap --gw-count \
    "$M/gl-repeater-patches/orig" "$tmp/glr" > /dev/null
cp "$M/wpa-supplicant-roam/out/wpa_supplicant" "$M/stationary-roam/router/wpa-roam.init" \
    "$tmp/glr/repeater.lua" "$H/router/"*.sh "$tmp/p/"
cd "$tmp/p"
if [ "$(sha256sum wpa_supplicant | cut -d' ' -f1)" != "$NEW" ]; then
    echo "push: wpa-supplicant-roam/out/wpa_supplicant is not $NEW (run build.sh)" >&2
    exit 1
fi
if [ "$(sha256sum repeater.lua | cut -d' ' -f1)" != "$REP_V3" ]; then
    echo "push: the patcher no longer writes repeater.lua $REP_V3" >&2
    exit 1
fi
grep -q "$NEW" wpa-roam.init || { echo "push: the boot hook does not accept $NEW" >&2; exit 1; }
sha256sum wpa_supplicant wpa-roam.init repeater.lua > payload.sha256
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
