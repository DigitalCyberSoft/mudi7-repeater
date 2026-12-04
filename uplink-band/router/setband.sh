#!/bin/sh
# Keep the Mudi's uplink off 6 GHz, at runtime (2026-12-03).
#   setband.sh apply    driver band 2.4 + 5 GHz: the 6 GHz channels disabled
#   setband.sh restore  driver band 2.4 + 5 + 6 GHz (the ini default), then
#                       the supplicant's own scan band back to AUTO
#   setband.sh state    "6ghz off" or "6ghz on", the enabled channels per
#                       band (iw phy), the uplink and the APs
# exit: 0 done or already so, 1 refused or failed, 2 usage.
#
# Why: on 2026-12-03 each uplink roam from 5 to 6 GHz made the driver move
# the Mudi's 5 GHz AP to 2.4 GHz (12:47, 14:00, 15:24, 17:44, 20:32), and
# with both APs on 2.4 GHz the driver refuses a 2.4 GHz uplink, so the 20:31
# walk could not fall back to 2.4 GHz.
#
# How: wpa_supplicant 2.12.1's "SET setband 2G,5G" sends the QCA vendor
# command SETBAND with QCA_WLAN_VENDOR_ATTR_SETBAND_MASK = 3
# (driver_nl80211.c:13678-13734). In the qcacld source (github
# Pzqqt/android_kernel_xiaomi_marble@b1ae0192, older than GL's wlan.ko):
#   - hdd_reg_set_band -> reg_set_band disables every 6 GHz channel
#     (reg_build_chan_list.c:459-490) and logs "set band bitmap: 3" at info
#     level (reg_utils.c:675);
#   - the channel weights sent to the firmware for roaming mark 6 GHz
#     disallowed while the band is 2.4 + 5 GHz (wma_main.c:9261-9272);
#   - a new connection starts with the device-wide band as its roam band
#     (wlan_cm_roam_api.c:1668-1669), so gl-repeater's STA rebuilds keep it.
# It lasts until the driver reloads (Wi-Fi reload, reboot).
# The supplicant answers OK even when the driver refuses (ctrl_iface.c:332),
# so success is read from iw phy: no enabled 6 GHz channel.
# The UB_* variables exist only so the local tests can point them at stubs.
P=${UB_P:-/data/vendor/wifi/wpa_supplicant}
H=${UB_H:-/data/vendor/wifi/hostapd}
SYSLOG=${UB_SYSLOG:-/etc/sys_log}
OUT=${UB_LOG:-/tmp/uplink-band.log}
WAIT=${UB_WAIT:-3}

log() { echo "$(date +%T) $*" | tee -a "$OUT"; logger -t uplink-band "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
wst() { wpa_cli -p "$P" -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
apf() { hostapd_cli -p "$H" -i "$1" status 2>/dev/null | sed -n 's/^freq=//p'; }
counts() { # enabled/listed channels per band
    iw phy 2>/dev/null | awk '
        /\* [0-9.]+ MHz \[/ {
            f = $2 + 0; d = ($0 ~ /disabled/)
            if (f >= 5925) { n6++; if (!d) e6++ }
            else if (f >= 4900) { n5++; if (!d) e5++ }
            else { n2++; if (!d) e2++ }
        }
        END { printf "2.4 GHz %d/%d, 5 GHz %d/%d, 6 GHz %d/%d enabled\n", e2, n2, e5, n5, e6, n6 }'
}
e6() { counts | sed -n 's/.*6 GHz \([0-9]*\)\/.*/\1/p'; }
snapshot() {
    s=$(sta)
    if [ -n "$s" ]; then u="$s $(wst wpa_state) $(wst bssid) $(wst freq)"; else u=none; fi
    echo "uplink $u; APs wlan0 $(apf wlan0) wlan1 $(apf wlan1); $(counts)"
}
since() { # syslog lines since $1 (HH:MM:SS) matching $2, time-stamped
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$1" '$4 >= t' | grep -E "$2" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?(\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] )?/\1 /' |
        cut -c1-160
}
setband() { # $1: bands for SET setband
    t=$(date +%T)
    r=$(wpa_cli -p "$P" -i "$s" SET setband "$1" 2>&1)
    sleep "$WAIT"
    drv=$(since "$t" "set band bitmap|band is the same|SET BAND|disable all bands|Failed to set the band|attr SETBAND|Invalid ATTR|Failed to send RSO update" | tr '\n' ';')
    log "  SET setband $1: supplicant '$r'; driver: ${drv:-no line}"
}

apply() {
    s=$(sta)
    if [ -z "$s" ]; then log "apply: no uplink interface; nothing changed"; return 1; fi
    f=$(wst freq)
    case "$f" in *[!0-9]*|'') f=0 ;; esac
    if [ "$f" -ge 5925 ]; then
        log "apply: the uplink is on $f MHz (6 GHz); disabling 6 GHz would drop it; nothing changed"
        return 1
    fi
    if [ "$(e6)" = 0 ]; then log "apply: 6 GHz is already off ($(counts))"; return 0; fi
    log "apply: before: $(snapshot)"
    setband 2G,5G
    log "  after: $(snapshot)"
    if [ "$(e6)" != 0 ]; then log "apply: FAILED: 6 GHz channels still enabled"; return 1; fi
    log "apply: done; 6 GHz off until the driver reloads"
}

restore() {
    s=$(sta)
    if [ -z "$s" ]; then log "restore: no uplink interface; nothing changed"; return 1; fi
    if [ "$(e6)" != 0 ]; then log "restore: 6 GHz is already on ($(counts))"; return 0; fi
    log "restore: before: $(snapshot)"
    setband 2G,5G,6G
    # The supplicant keeps the bands it was given for its own scans; AUTO
    # leaves the scan channels to the driver again, as before apply.
    setband AUTO
    log "  after: $(snapshot)"
    if [ "$(e6)" = 0 ]; then log "restore: FAILED: 6 GHz channels still disabled"; return 1; fi
    log "restore: done"
}

case "$1" in
    apply) apply ;;
    restore) restore ;;
    state)
        if [ "$(e6)" = 0 ]; then echo "6ghz off"; else echo "6ghz on"; fi
        snapshot
        ;;
    *) echo "usage: $0 apply|restore|state" >&2; exit 2 ;;
esac
