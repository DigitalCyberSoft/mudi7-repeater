#!/bin/sh
# Climb-back deploy: triggers-set.sh apply, one Wi-Fi driver reload, and keep
# it only if the APs, a new gl-repeater connection, the uplink and the
# upstream supplicant come back and the ini still reads 0x4261C. Otherwise,
# or if nothing confirms within 600 s (dead-man), revert.sh runs. The reload
# and health checks are the stationary-roam kit's (lib.sh), as on its deploy
# at 12:05, when Wi-Fi was down from 12:05:56 to 12:06:34.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/climb-back-deploy.pid -x /bin/sh -- /root/climb-back-20261203/deploy.sh
C=/root/climb-back-20261203
SR_B=$C
. /root/stationary-roam-20261203/lib.sh
exec >> "$C/deploy.log" 2>&1

n=$(ap_count)
if [ "$n" -lt 1 ]; then
    log "no interface in AP mode before the change; refusing"
    exit 1
fi
echo "$n" > "$C/aps-before"
log "$n interfaces in AP mode before the change: $(iw dev | awk '/Interface/ {i = $2} /type AP/ {printf "%s ", i}')"

if [ -f /tmp/climb-back-deadman.pid ] && kill "$(cat /tmp/climb-back-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/climb-back-ok /tmp/climb-back-reverted /tmp/climb-back-deadman.pid
start-stop-daemon -S -b -m -p /tmp/climb-back-deadman.pid -x /bin/sh -- -c \
    "sleep 600; [ -f /tmp/climb-back-ok ] || [ -f /tmp/climb-back-reverted ] || sh $C/revert.sh deadman >> $C/deploy.log 2>&1"
log "dead-man armed: revert and a driver reload in 600 s unless confirmed"

if ! sh "$C/triggers-set.sh" apply; then
    log "apply refused or failed (see above); nothing reloaded"
    touch /tmp/climb-back-reverted
    exit 1
fi

log "reloading the Wi-Fi driver"
reload_wifi

if wait_healthy 240; then
    exe=$(sta_exe)
    log "APs up, gl-repeater [$pid] connected, uplink answers ping; STA supplicant ${exe:-not found}; ini $(sh "$C/triggers-set.sh" state)"
    if [ "$exe" = "$ROAM/upstream/wpa_supplicant" ] && [ "$(sh "$C/triggers-set.sh" state)" = after ]; then
        log "re-checking in 20 s"
        sleep 20
        if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ] &&
            [ "$(sta_exe)" = "$ROAM/upstream/wpa_supplicant" ]; then
            touch /tmp/climb-back-ok
            log "confirmed: roam_triggers=0x4261C stays"
            exit 0
        fi
    else
        log "the STA does not run upstream wpa_supplicant, or the ini is not the applied file"
    fi
fi
log "not healthy after the reload, reverting"
sh "$C/revert.sh" unhealthy
exit 1
