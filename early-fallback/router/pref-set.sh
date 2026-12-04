#!/bin/sh
# Early-fallback change (2026-12-03): add rssi_pref_5g_rssi_thresh=70 to the
# qcacld ini, after rssi_weightage=40. The ini does not set it today, so the
# default 76 applies. Below the threshold a 5 or 6 GHz AP loses its band
# bonus and its bandwidth, NSS and beamforming credit in the candidate
# score, and 2.4 GHz APs get the band bonus (wlan_cm_bss_scoring.c in the
# qcacld mirror); the driver sends the value to the firmware for roaming
# (wmi_unified_roam_tlv.c:4422).
#   pref-set.sh apply    insert rssi_pref_5g_rssi_thresh=70
#   pref-set.sh restore  remove it again
#   pref-set.sh state    prints before, after or other
# Both directions write only a file whose sha256 is the pinned one, in place
# (cat > file) so owner, mode and inode stay. "before" is the climb-back ini
# (its AFTER_SHA), so revert this change before reverting that one.
# The EF_* variables exist only so the local tests can point them at a sandbox.
INI=${EF_INI:-/etc/misc/wifi/WCNSS_qcom_cfg.ini}
INI_DATA=${EF_INI_DATA:-/data/vendor/wifi/WCNSS_qcom_cfg.ini}
BEFORE_SHA=ac6e679d993406fd1e3109ef33e771af8a1908a0296790fc9d2ad03efba70973
AFTER_SHA=20c8ec3e30b49f4b620290ad6b78b197e55aa56a88623b6820fe3331973fe10c
LINE=rssi_pref_5g_rssi_thresh=70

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
        echo "pref-set: candidate $1 is not the expected file; $INI unchanged" >&2
        return 1
    fi
    cat "$1" > "$INI" && sync
    [ "$(sum "$INI")" = "$2" ]
}

rewrite() { # $1 = awk program, $2 = required sha256
    tmp=/tmp/pref-set.$$
    awk -v l="$LINE" "$1" "$INI" > "$tmp"
    write_checked "$tmp" "$2"
    rc=$?
    rm -f "$tmp"
    return $rc
}

case "$1" in
apply)
    if [ -e "$INI_DATA" ]; then
        echo "pref-set: $INI_DATA exists (qcacld32.sh restores it on rmmod); refusing" >&2
        exit 1
    fi
    case "$(state)" in
        after) echo "pref-set: already applied"; exit 0 ;;
        before) ;;
        *) echo "pref-set: $INI is neither the climb-back ini nor this change; refusing" >&2; exit 1 ;;
    esac
    rewrite '{ print } $0 == "rssi_weightage=40" { print l }' "$AFTER_SHA" || exit 1
    echo "pref-set: $INI now has $LINE"
    ;;
restore)
    case "$(state)" in
        before) echo "pref-set: already without $LINE"; exit 0 ;;
        after) ;;
        *) echo "pref-set: $INI is neither the climb-back ini nor this change; not touching it" >&2; exit 1 ;;
    esac
    rewrite '$0 != l' "$BEFORE_SHA" || exit 1
    echo "pref-set: $INI back to the climb-back ini"
    ;;
state)
    state
    ;;
*)
    echo "usage: pref-set.sh apply|restore|state" >&2
    exit 2
    ;;
esac
