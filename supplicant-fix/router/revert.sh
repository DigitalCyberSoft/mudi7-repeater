#!/bin/sh
# Put the unpatched upstream build (OLD) back from the router backup and
# restart gl-repeater so the STA runs it. The boot hook stays: it accepts
# all three builds. Only an exact patched build is replaced; anything else is
# left alone and reported.
# Usage: revert.sh [reason] [--no-restart]
. "${SF_LIB:-/root/supplicant-fix-20261203/lib.sh}"
reason=${1:-manual}
restart=1
[ "${2:-}" = --no-restart ] && restart=0
touch /tmp/supplicant-fix-reverted
log "reverting to the unpatched upstream build ($reason)"
rc=0

up=$(sum "$L/upstream/wpa_supplicant")
if [ "$up" = "$NEW" ] || [ "$up" = "$PREV" ]; then
    if [ "$(sum "$B/backup/wpa_supplicant-unpatched")" = "$OLD" ] &&
        install_rename "$B/backup/wpa_supplicant-unpatched" "$L/upstream/wpa_supplicant" &&
        [ "$(sum "$L/upstream/wpa_supplicant")" = "$OLD" ]; then
        log "unpatched build back in $L/upstream"
    else
        log "could not put the unpatched build back"
        rc=1
    fi
elif [ "$up" != "$OLD" ]; then
    log "$L/upstream/wpa_supplicant is neither build ($up); left alone"
    rc=1
fi

[ $restart = 1 ] || exit $rc

/etc/init.d/repeater restart
if wait_healthy 240 "$OLD"; then
    log "reverted ($reason): uplink back on the unpatched build"
    exit $rc
fi
log "reverted ($reason): not healthy within 240 s"
exit 1
