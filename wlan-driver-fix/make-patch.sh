#!/bin/sh
# Make the patched wlan.ko from GL's stock module (Mudi 7 firmware 4.10.4).
# One branch in osif_connect_handler changes, so a completed roam is reported
# to cfg80211 as a roam only, as in Qualcomm's public qca-wifi-host-cmn,
# instead of a roam followed by a disconnect (reason 2, "by AP"):
#   .text+0x21d43c  b 0x21d468   (to the osif_cm_indicate_disconnect call)
#               ->  b 0x21d4f8   (to osif_cm_connect_comp_ind, as upstream)
# usage: make-patch.sh [stock wlan.ko [output]]
set -eu
H=$(cd "$(dirname "$0")" && pwd)
IN=${1:-$H/backup/wlan.ko-gl-4.10.4}
OUT=${2:-$H/out/wlan.ko}
STOCK_SHA=34439f45975fff46f3cd1f5e93835bc53921998cf6305f99c5ed18f6322ab084
FIX_SHA=cfca17772517e5ef056aed8b34506c61d8fd855380dd753ae5e17a23c92979f7
# .text starts at file offset 0x248b4c (readelf -S); no relocation covers the
# patched word
OFF=$((0x248b4c + 0x21d43c))

die() { echo "make-patch: $*" >&2; exit 1; }
sum() { sha256sum "$1" | cut -d' ' -f1; }

[ "$(sum "$IN")" = "$STOCK_SHA" ] || die "$IN is not the stock module"
old=$(od -An -tx1 -j "$OFF" -N 4 "$IN" | tr -d ' \n')
[ "$old" = 0b000014 ] || die "unexpected bytes $old at offset $OFF"
mkdir -p "$(dirname "$OUT")"
cp "$IN" "$OUT.tmp"
# b imm26=0x2f, little-endian
printf '\057\000\000\024' | dd of="$OUT.tmp" bs=1 seek="$OFF" conv=notrunc 2>/dev/null
if [ "$(sum "$OUT.tmp")" != "$FIX_SHA" ]; then
    rm -f "$OUT.tmp"
    die "the result is not $FIX_SHA"
fi
mv "$OUT.tmp" "$OUT"
echo "make-patch: $OUT ($FIX_SHA)"
