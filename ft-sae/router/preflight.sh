#!/bin/sh
# Read-only: what deploy.sh would find. Prints the script version, the flag,
# the STA, its config's key_mgmt, the APs and gl-repeater, and
# checks the payload.
. "${FT_LIB:-/root/ft-sae-20261203/lib.sh}"
cur=$(sum "$S")
case "$cur" in
    "$V1") v="v1 (fix 1)" ;;
    "$V2") v="v2 (fix 1 and FT-SAE next to SAE)" ;;
    *) v="unknown ($cur)" ;;
esac
echo "$S: $v"
echo "flag $FLAG: $([ -f "$FLAG" ] && echo present || echo absent)"
echo "wireless.sta.ieee80211r: $(uci -q get wireless.sta.ieee80211r || echo unset)"
echo "wireless.sta.mode: $(uci -q get wireless.sta.mode), encryption: $(uci -q get wireless.sta.encryption), sae: $(uci -q get wireless.sta.sae)"
s=$(sta_if)
echo "STA: ${s:-none}, $(sta_status wpa_state), key_mgmt $(sta_status key_mgmt), bssid $(sta_status bssid)"
[ -n "$s" ] && echo "config key_mgmt: $(sed -n 's/^[[:space:]]*key_mgmt=//p' "$CONFDIR/wpa_supplicant-$s.conf")"
echo "APs: $(ap_count); gl-repeater: $(repeater_pid)"
echo "flag before apply: $(cat "$B/backup/flag-before" 2>/dev/null || echo not recorded)"
if [ "$(sum "$B/wpa_supplicant.sh")" = "$(want wpa_supplicant.sh)" ] && [ "$(want wpa_supplicant.sh)" = "$V2" ]; then
    echo "payload: ok"
else
    echo "payload: MISMATCH"
fi
