#!/bin/sh
# Climb-back change (2026-12-03): add ROAM_TRIGGER_REASON_HIGH_RSSI (bit 4,
# "Roam triggered because sta is connected to a AP in 2.4GHz band and a
# better 5GHz AP is available") to the qcacld ini's roam_triggers, which the
# stationary-roam change set to 0x4260C.
#   triggers-set.sh apply    roam_triggers=0x4260C -> roam_triggers=0x4261C
#   triggers-set.sh restore  back to roam_triggers=0x4260C
#   triggers-set.sh state    prints before, after or other
# Both directions write only a file whose sha256 is the pinned one, in place
# (cat > file) so owner, mode and inode stay. "before" is the stationary-roam
# ini (its INI_NEW_SHA), so revert this change before reverting that one.
# The CB_* variables exist only so the local tests can point them at a sandbox.
INI=${CB_INI:-/etc/misc/wifi/WCNSS_qcom_cfg.ini}
INI_DATA=${CB_INI_DATA:-/data/vendor/wifi/WCNSS_qcom_cfg.ini}
BEFORE_SHA=48ffd977aae9868329c623003c89d030f20bf9f4d0911c5fe7333ccc34f7cbef
AFTER_SHA=ac6e679d993406fd1e3109ef33e771af8a1908a0296790fc9d2ad03efba70973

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
        echo "triggers-set: candidate $1 is not the expected file; $INI unchanged" >&2
        return 1
    fi
    cat "$1" > "$INI" && sync
    [ "$(sum "$INI")" = "$2" ]
}

swap() { # $1 = line to replace, $2 = replacement, $3 = required sha256
    tmp=/tmp/triggers-set.$$
    awk -v a="$1" -v b="$2" '{ if ($0 == a) print b; else print }' "$INI" > "$tmp"
    write_checked "$tmp" "$3"
    rc=$?
    rm -f "$tmp"
    return $rc
}

case "$1" in
apply)
    if [ -e "$INI_DATA" ]; then
        echo "triggers-set: $INI_DATA exists (qcacld32.sh restores it on rmmod); refusing" >&2
        exit 1
    fi
    case "$(state)" in
        after) echo "triggers-set: already applied"; exit 0 ;;
        before) ;;
        *) echo "triggers-set: $INI is neither the stationary-roam ini nor this change; refusing" >&2; exit 1 ;;
    esac
    swap roam_triggers=0x4260C roam_triggers=0x4261C "$AFTER_SHA" || exit 1
    echo "triggers-set: $INI now has roam_triggers=0x4261C"
    ;;
restore)
    case "$(state)" in
        before) echo "triggers-set: already roam_triggers=0x4260C"; exit 0 ;;
        after) ;;
        *) echo "triggers-set: $INI is neither the stationary-roam ini nor this change; not touching it" >&2; exit 1 ;;
    esac
    swap roam_triggers=0x4261C roam_triggers=0x4260C "$BEFORE_SHA" || exit 1
    echo "triggers-set: $INI back to roam_triggers=0x4260C"
    ;;
state)
    state
    ;;
*)
    echo "usage: triggers-set.sh apply|restore|state" >&2
    exit 2
    ;;
esac
