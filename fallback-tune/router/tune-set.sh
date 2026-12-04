#!/bin/sh
# Fallback test settings (2026-12-03): favour 2.4 GHz harder at distance.
#   rssi_pref_5g_rssi_thresh=70 -> 65  5 and 6 GHz candidates weaker than
#       -65 dBm (was -70) lose their bandwidth, NSS and beamforming credit
#       and the band bonus, which goes to 2.4 GHz APs below the threshold
#       (wlan_cm_bss_scoring.c in the qcacld mirror). On the 22:00 walk a
#       5 GHz AP at -65 (score 9426) beat a 2.4 GHz AP at -51 (8180) on
#       that credit.
#   RoamRssiDiff=5 -> 3  a candidate must be 3 dB stronger than the current
#       AP, not 5. On the 22:00 walk a 2.4 GHz AP at -72 scored above the
#       current 5 GHz AP at -76 (5115 vs 4772) and was not taken, 4 dB
#       being short of 5 (roam_score_delta and min_roam_score_delta are 0).
#   tune-set.sh apply    both lines changed
#   tune-set.sh restore  both lines back
#   tune-set.sh state    prints before, after or other
# Both directions write only a file whose sha256 is the pinned one, in place
# (cat > file) so owner, mode and inode stay. "before" is the early-fallback
# ini (its AFTER_SHA), so revert this change before reverting that one.
# The FT_* variables exist only so the local tests can point them at a sandbox.
INI=${FT_INI:-/etc/misc/wifi/WCNSS_qcom_cfg.ini}
INI_DATA=${FT_INI_DATA:-/data/vendor/wifi/WCNSS_qcom_cfg.ini}
BEFORE_SHA=20c8ec3e30b49f4b620290ad6b78b197e55aa56a88623b6820fe3331973fe10c
AFTER_SHA=5bb5ec4731e95b672eee82d0ddd423fda2f3ea5e7509ba4424164c08c62b09c8

sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

state() {
    case "$(sum "$INI")" in
        "$BEFORE_SHA") echo before ;;
        "$AFTER_SHA") echo after ;;
        *) echo other ;;
    esac
}

write_checked() { # $1 = candidate file, $2 = required sha256
    if [ "$(sum "$1")" != "$2" ]; then
        echo "tune-set: candidate $1 is not the expected file; $INI unchanged" >&2
        return 1
    fi
    cat "$1" > "$INI" && sync
    [ "$(sum "$INI")" = "$2" ]
}

swap() { # $1 $2 = first line and replacement, $3 $4 = second, $5 = required sha256
    tmp=/tmp/tune-set.$$
    awk -v a="$1" -v b="$2" -v c="$3" -v d="$4" \
        '{ if ($0 == a) print b; else if ($0 == c) print d; else print }' "$INI" > "$tmp"
    write_checked "$tmp" "$5"
    rc=$?
    rm -f "$tmp"
    return $rc
}

case "$1" in
apply)
    if [ -e "$INI_DATA" ]; then
        echo "tune-set: $INI_DATA exists (qcacld32.sh restores it on rmmod); refusing" >&2
        exit 1
    fi
    case "$(state)" in
        after) echo "tune-set: already applied"; exit 0 ;;
        before) ;;
        *) echo "tune-set: $INI is neither the early-fallback ini nor this change; refusing" >&2; exit 1 ;;
    esac
    swap rssi_pref_5g_rssi_thresh=70 rssi_pref_5g_rssi_thresh=65 RoamRssiDiff=5 RoamRssiDiff=3 "$AFTER_SHA" || exit 1
    echo "tune-set: $INI now has rssi_pref_5g_rssi_thresh=65 and RoamRssiDiff=3"
    ;;
restore)
    case "$(state)" in
        before) echo "tune-set: already the early-fallback values"; exit 0 ;;
        after) ;;
        *) echo "tune-set: $INI is neither the early-fallback ini nor this change; not touching it" >&2; exit 1 ;;
    esac
    swap rssi_pref_5g_rssi_thresh=65 rssi_pref_5g_rssi_thresh=70 RoamRssiDiff=3 RoamRssiDiff=5 "$BEFORE_SHA" || exit 1
    echo "tune-set: $INI back to rssi_pref_5g_rssi_thresh=70 and RoamRssiDiff=5"
    ;;
state)
    state
    ;;
*)
    echo "usage: tune-set.sh apply|restore|state" >&2
    exit 2
    ;;
esac
