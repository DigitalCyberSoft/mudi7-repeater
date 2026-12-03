#!/bin/sh
# Enable firmware-triggered roaming (DisableFwTriggerRoamingByDefault=0),
# reload the Wi-Fi driver, keep the change only if the APs, gl-repeater and
# the uplink come back. Start detached:
#   start-stop-daemon -S -b -m -p /tmp/wifiroam-deploy.pid -x /bin/sh -- /root/wifi-roaming-20261201/deploy.sh
. /root/wifi-roaming-20261201/roam-lib.sh
exec >> "$B/deploy.log" 2>&1

n=$(ap_count)
if [ "$n" -lt 1 ]; then
    log "no interface in AP mode before the change; refusing"
    exit 1
fi
echo "$n" > "$B/aps-before"
log "$n interfaces in AP mode before the change: $(iw dev | awk '/Interface/ {i = $2} /type AP/ {printf "%s ", i}')"

# a dead-man from an earlier run would revert this one once its flag files
# are cleared below, so stop it first
if [ -f /tmp/wifiroam-deadman.pid ] && kill "$(cat /tmp/wifiroam-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/wifiroam-ok /tmp/wifiroam-reverted /tmp/wifiroam-deadman.pid
start-stop-daemon -S -b -m -p /tmp/wifiroam-deadman.pid -x /bin/sh -- -c \
    "sleep 600; [ -f /tmp/wifiroam-ok ] || [ -f /tmp/wifiroam-reverted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: original ini and a driver reload in 600 s unless confirmed"

if ! sh "$B/roam-set.sh" 0; then
    log "ini edit failed, nothing reloaded"
    sh "$B/roam-set.sh" 1
    touch /tmp/wifiroam-reverted
    exit 1
fi

log "reloading the Wi-Fi driver"
reload_wifi

if wait_healthy 240; then
    log "APs up, gl-repeater [$pid] connected, uplink answers ping; re-checking in 20 s"
    sleep 20
    if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ]; then
        touch /tmp/wifiroam-ok
        log "confirmed: firmware roaming stays enabled"
        dmesg | grep -iE 'FW disable trigger roaming|FwTriggerRoaming' | tail -3
        exit 0
    fi
fi
log "not healthy after the reload, reverting"
sh "$B/revert.sh" unhealthy
exit 1
