#!/bin/sh
# Stationary-roam settings in the qcacld ini.
#   ini-set.sh apply    original -> new: DisableFwTriggerRoamingByDefault=0 and,
#                       right after it, roam_triggers=0x4260C,
#                       gper_roam_enabled=0, rssi_weightage=40
#   ini-set.sh restore  new -> original, from the saved copy
#   ini-set.sh state    prints orig, new or other
# Both directions write only a file whose sha256 is the pinned one, in place
# (cat > file) so owner, mode and inode stay.
. "${SR_LIB:-/root/stationary-roam-20261203/lib.sh}"

state() {
    case "$(sum "$INI")" in
        "$INI_ORIG_SHA") echo orig ;;
        "$INI_NEW_SHA") echo new ;;
        *) echo other ;;
    esac
}

write_checked() { # $1 = candidate file, $2 = required sha256
    if [ "$(sum "$1")" != "$2" ]; then
        echo "ini-set: candidate $1 is not the expected file; $INI unchanged" >&2
        return 1
    fi
    cat "$1" > "$INI" && sync
    [ "$(sum "$INI")" = "$2" ]
}

case "$1" in
apply)
    if [ -e "$INI_DATA" ]; then
        echo "ini-set: $INI_DATA exists (qcacld32.sh restores it on rmmod); refusing" >&2
        exit 1
    fi
    case "$(state)" in
        new) echo "ini-set: already applied"; exit 0 ;;
        orig) ;;
        *) echo "ini-set: $INI is neither the recorded original nor the new file; refusing" >&2; exit 1 ;;
    esac
    tmp=/tmp/ini-set.$$
    awk '{ if ($0 == "DisableFwTriggerRoamingByDefault=1") {
               print "DisableFwTriggerRoamingByDefault=0"
               print "roam_triggers=0x4260C"
               print "gper_roam_enabled=0"
               print "rssi_weightage=40"
           } else print }' "$INI" > "$tmp"
    write_checked "$tmp" "$INI_NEW_SHA"
    rc=$?
    rm -f "$tmp"
    [ $rc = 0 ] && echo "ini-set: $INI now has the stationary-roam settings"
    exit $rc
    ;;
restore)
    case "$(state)" in
        orig) echo "ini-set: already the original"; exit 0 ;;
        new) ;;
        *) echo "ini-set: $INI is neither the original nor the new file; not touching it" >&2; exit 1 ;;
    esac
    write_checked "$B/WCNSS_qcom_cfg.ini.orig" "$INI_ORIG_SHA" || exit 1
    echo "ini-set: $INI restored to the original"
    ;;
state)
    state
    ;;
*)
    echo "usage: ini-set.sh apply|restore|state" >&2
    exit 2
    ;;
esac
