#!/bin/sh
# Copy the trial files to the Mudi's /root/wpa-roam-20261202 and verify each
# by sha256 on the router. Changes nothing else there; preflight.sh and
# deploy.sh are run separately. Needs ../tools/mudi-ssh.sh (password file).
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
B=/root/wpa-roam-20261202
[ -f "$H/out/wpa_supplicant" ] || { echo "push: no out/wpa_supplicant; run ./build.sh" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$H/out/wpa_supplicant" "$tmp/wpa_supplicant.upstream"
cp "$H/router/wpa_supplicant.wrapper" "$H/router/apply.sh" "$H/router/revert.sh" \
    "$H/router/deploy.sh" "$H/router/preflight.sh" "$tmp/"
(cd "$tmp" && sha256sum wpa_supplicant.upstream wpa_supplicant.wrapper > payload.sha256)
files=$(cd "$tmp" && echo *)

"$SSH" "mkdir -p $B && chmod 700 $B"
for f in $files; do
    "$SSH" "cat > $B/$f" < "$tmp/$f"
done
"$SSH" "chmod 755 $B/*.sh $B/wpa_supplicant.upstream $B/wpa_supplicant.wrapper"

local_sums=$(cd "$tmp" && sha256sum $files)
remote_sums=$("$SSH" "cd $B && sha256sum $files")
if [ "$local_sums" != "$remote_sums" ]; then
    echo "push: hash mismatch on the router" >&2
    printf 'local:\n%s\nremote:\n%s\n' "$local_sums" "$remote_sums" >&2
    exit 1
fi
echo "push: $(echo "$files" | wc -w) files in $B, hashes match"
