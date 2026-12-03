#!/bin/sh
# Make out/wpa_supplicant.sh (v2): fix 1's patched Qualcomm script
# (../gl-repeater-patches/patched/wpa_supplicant.sh, v1) with
# wpa_supplicant.sh.ft-sae.diff applied. Both hashes are pinned.
# usage: make-script.sh [v1-file]
set -eu
H=$(cd "$(dirname "$0")" && pwd)
V1=b25bd5b6afac51d4e812f8866b28e972394c94600d637174b5adb48ca5684b5e
V2=630d26cd043c36418ecce0132b8b90366b34d988d077c7e5b784b4a540013c7b
src=${1:-$H/../gl-repeater-patches/patched/wpa_supplicant.sh}
if [ "$(sha256sum "$src" | cut -d' ' -f1)" != "$V1" ]; then
    echo "make-script: $src is not v1 ($V1)" >&2
    exit 1
fi
mkdir -p "$H/out"
cp "$src" "$H/out/wpa_supplicant.sh.tmp"
patch -s "$H/out/wpa_supplicant.sh.tmp" < "$H/wpa_supplicant.sh.ft-sae.diff"
if [ "$(sha256sum "$H/out/wpa_supplicant.sh.tmp" | cut -d' ' -f1)" != "$V2" ]; then
    echo "make-script: the patched script is not v2 ($V2)" >&2
    rm -f "$H/out/wpa_supplicant.sh.tmp"
    exit 1
fi
mv "$H/out/wpa_supplicant.sh.tmp" "$H/out/wpa_supplicant.sh"
echo "make-script: out/wpa_supplicant.sh $V2"
