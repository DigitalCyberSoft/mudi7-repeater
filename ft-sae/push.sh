#!/bin/sh
# Make v2 of Qualcomm's wpa_supplicant.sh (make-script.sh), copy it and the
# router scripts to the Mudi's /root/ft-sae-20261203, and verify every file
# there by sha256. Changes nothing else on the router.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
B=/root/ft-sae-20261203
sh "$H/make-script.sh" > /dev/null
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$H/out/wpa_supplicant.sh" "$H/router/"*.sh "$tmp/"
(cd "$tmp" && sha256sum *.sh > payload.sha256)
files=$(cd "$tmp" && ls)
(cd "$tmp" && tar -cf - $files) |
    "$SSH" "mkdir -p $B && tar -xf - -C $B && cd $B && chmod 755 *.sh && sha256sum -c payload.sha256"
echo "push: $(echo $files | wc -w) files in $B, checked"
