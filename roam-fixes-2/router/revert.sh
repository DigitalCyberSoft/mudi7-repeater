#!/bin/sh
# Put the builds that ran before back from the router backup: upstream
# wpa_supplicant CUR (patches 0001-0002) and repeater.lua v2 (fixes 2-5), then
# restart gl-repeater. The boot hook stays: it accepts both builds. Only the
# exact new files are replaced; anything else is left alone and reported.
# Usage: revert.sh [reason] [--no-restart]
. "${RF_LIB:-/root/roam-fixes-2-20261203/lib.sh}"
reason=${1:-manual}
restart=1
[ "${2:-}" = --no-restart ] && restart=0
touch "$FLAGS/roam-fixes-2-reverted"
log "reverting to patches 0001-0002 and gl-repeater fixes 2-5 ($reason)"
rc=0

up=$(sum "$L/upstream/wpa_supplicant")
if [ "$up" = "$NEW" ]; then
    if [ "$(sum "$B/backup/wpa_supplicant-patched-2")" = "$CUR" ] &&
        install_rename "$B/backup/wpa_supplicant-patched-2" "$L/upstream/wpa_supplicant" &&
        [ "$(sum "$L/upstream/wpa_supplicant")" = "$CUR" ]; then
        log "build $(echo "$CUR" | cut -c1-8) back in $L/upstream"
    else
        log "could not put build $(echo "$CUR" | cut -c1-8) back"
        rc=1
    fi
elif [ "$up" != "$CUR" ]; then
    log "$L/upstream/wpa_supplicant is neither build ($up); left alone"
    rc=1
fi

rep=$(sum "$GLDIR/repeater.lua")
if [ "$rep" = "$(want repeater.lua)" ]; then
    if [ "$(sum "$B/backup/repeater.lua.v2")" = "$REP_V2" ] &&
        install_rename "$B/backup/repeater.lua.v2" "$GLDIR/repeater.lua" &&
        [ "$(sum "$GLDIR/repeater.lua")" = "$REP_V2" ]; then
        log "repeater.lua v2 back in $GLDIR"
    else
        log "could not put repeater.lua v2 back"
        rc=1
    fi
elif [ "$rep" != "$REP_V2" ]; then
    log "$GLDIR/repeater.lua is neither v2 nor v3 ($rep); left alone"
    rc=1
fi

[ $restart = 1 ] || exit $rc

/etc/init.d/repeater restart
after_restart 120
if wait_healthy 240 "$CUR"; then
    log "reverted ($reason): uplink back on build $(echo "$CUR" | cut -c1-8) and fixes 2-5"
    exit $rc
fi
log "reverted ($reason): not healthy within 240 s"
exit 1
