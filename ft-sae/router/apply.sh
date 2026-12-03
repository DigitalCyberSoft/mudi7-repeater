#!/bin/sh
# Install Qualcomm's /lib/wifi/wpa_supplicant.sh v2 over v1 (fix 1) and create
# the flag /etc/mudi7/ft-sae. With both, GL writes key_mgmt "FT-SAE SAE" for a
# WPA3 network. (A wireless.sta.ieee80211r option does not last: gl-repeater
# rewrites the section when it restarts, 2026-12-03 17:04.) Every check runs
# before the first change; whether the flag existed is kept in $B. Nothing is
# restarted here; deploy.sh restarts gl-repeater, which makes GL write the
# STA config again.
. "${FT_LIB:-/root/ft-sae-20261203/lib.sh}"
die() { echo "apply: $*" >&2; exit 1; }

[ -n "$(want wpa_supplicant.sh)" ] && [ "$(sum "$B/wpa_supplicant.sh")" = "$(want wpa_supplicant.sh)" ] ||
    die "$B/wpa_supplicant.sh does not match payload.sha256"
[ "$(want wpa_supplicant.sh)" = "$V2" ] || die "the payload script is not v2"
cur=$(sum "$S")
[ "$cur" = "$V1" ] || [ "$cur" = "$V2" ] || die "$S is neither v1 nor v2 ($cur)"
if [ -e "$FLAG" ] && [ ! -f "$FLAG" ]; then
    die "$FLAG exists and is not a file"
fi

mkdir -p "$B/backup" || die "mkdir $B/backup failed"
if [ "$cur" = "$V1" ] && [ "$(sum "$B/backup/wpa_supplicant.sh.v1")" != "$V1" ]; then
    cp -p "$S" "$B/backup/wpa_supplicant.sh.v1"
fi
[ "$(sum "$B/backup/wpa_supplicant.sh.v1")" = "$V1" ] || die "no verified backup of v1"
if [ ! -f "$B/backup/flag-before" ]; then
    if [ -e "$FLAG" ]; then echo present; else echo absent; fi > "$B/backup/flag-before"
fi

if [ "$cur" != "$V2" ]; then
    install_rename "$B/wpa_supplicant.sh" "$S" && [ "$(sum "$S")" = "$V2" ] ||
        die "installing v2 failed; v1 is in $B/backup"
fi
echo "apply: $S is v2"

if [ ! -f "$FLAG" ]; then
    mkdir -p "$(dirname "$FLAG")" &&
        echo "802.11r (FT-SAE) for the STA; read by $S (Mudi 7 patch, ft-sae kit)" > "$FLAG" ||
        die "creating $FLAG failed"
fi
echo "apply: $FLAG exists (before: $(cat "$B/backup/flag-before"))"
