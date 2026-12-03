#!/bin/sh
# Undo the stationary-roam change and reload the Wi-Fi driver:
#   gl-repeater modules back to fixes 2-4, inactive_check_cnt removed, the
#   original ini back, the boot hook disabled and removed.
# Each part is undone only if it is exactly what apply.sh installed; anything
# else is left alone and reported. The upstream wpa_supplicant bind mount
# (2026-12-02, wpa-supplicant-roam) is not part of this change and stays.
# Reboots if the APs do not come back after the reload (a fresh boot loads
# the restored ini).
# Usage: revert.sh [reason] [--no-reload]
. "${SR_LIB:-/root/stationary-roam-20261203/lib.sh}"
reason=${1:-manual}
reload=1
[ "${2:-}" = --no-reload ] && reload=0
touch /tmp/stationary-roam-reverted
log "reverting the stationary-roam change ($reason)"
rc=0

for n in repeater.lua repeater-vendor.lua; do
    live=$(sum "$GLDIR/$n")
    if [ "$live" = "$(want "v2/$n")" ]; then
        if install_over "$B/v1/$n" "$GLDIR/$n" && [ "$(sum "$GLDIR/$n")" = "$(want "v1/$n")" ]; then
            log "$n back to fixes 2-4"
        else
            log "could not put $n back"
            rc=1
        fi
    elif [ "$live" != "$(want "v1/$n")" ]; then
        log "$GLDIR/$n is neither version ($live); left alone"
        rc=1
    fi
done

if [ "$(uci -q get repeater.@main[0].inactive_check_cnt)" = "$CHECK_CNT" ]; then
    uci delete repeater.@main[0].inactive_check_cnt && uci commit repeater &&
        log "inactive_check_cnt removed (GL default 15)" || rc=1
fi

sh "$B/ini-set.sh" restore || rc=1

if [ -L "$HOOK_LINK" ]; then
    rm -f "$HOOK_LINK" || rc=1
fi
if [ -e "$HOOK" ]; then
    if [ "$(sum "$HOOK")" = "$(want wpa-roam.init)" ]; then
        rm -f "$HOOK" && log "boot hook removed" || rc=1
    else
        log "$HOOK is not this boot hook; left alone"
        rc=1
    fi
fi

[ $reload = 1 ] || exit $rc

reload_wifi
if wait_healthy 240; then
    log "reverted ($reason): APs and uplink back"
    exit $rc
fi
if aps_up; then
    log "reverted ($reason): APs back, uplink not confirmed"
    exit 1
fi
log "reverted ($reason): APs did not come back, rebooting"
sync
reboot
