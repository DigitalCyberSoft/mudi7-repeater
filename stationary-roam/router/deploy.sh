#!/bin/sh
# Combined stationary-roam deploy: apply.sh (gl-repeater fix 5,
# inactive_check_cnt, ini, boot hook), one Wi-Fi driver reload, and keep it
# only if the APs, the new gl-repeater, the uplink and the upstream supplicant
# come back. Otherwise, or if nothing confirms within 600 s, revert.sh runs.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/stationary-roam-deploy.pid -x /bin/sh -- /root/stationary-roam-20261203/deploy.sh
. /root/stationary-roam-20261203/lib.sh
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
if [ -f /tmp/stationary-roam-deadman.pid ] && kill "$(cat /tmp/stationary-roam-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/stationary-roam-ok /tmp/stationary-roam-reverted /tmp/stationary-roam-deadman.pid
start-stop-daemon -S -b -m -p /tmp/stationary-roam-deadman.pid -x /bin/sh -- -c \
    "sleep 600; [ -f /tmp/stationary-roam-ok ] || [ -f /tmp/stationary-roam-reverted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: full revert and a driver reload in 600 s unless confirmed"

if ! sh "$B/apply.sh"; then
    log "apply refused or failed (see above); nothing reloaded"
    touch /tmp/stationary-roam-reverted
    exit 1
fi

log "reloading the Wi-Fi driver"
reload_wifi

if wait_healthy 240; then
    exe=$(sta_exe)
    log "APs up, gl-repeater [$pid] connected, uplink answers ping; STA supplicant ${exe:-not found}"
    log "driver lines 'send FW disable trigger roaming' in logread: $(logread | grep -c 'send FW disable trigger roaming')"
    if [ "$exe" = "$ROAM/upstream/wpa_supplicant" ]; then
        log "re-checking in 20 s"
        sleep 20
        if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ] &&
            [ "$(sta_exe)" = "$ROAM/upstream/wpa_supplicant" ]; then
            touch /tmp/stationary-roam-ok
            log "confirmed: the stationary-roam change stays"
            exit 0
        fi
    else
        log "the STA does not run upstream wpa_supplicant; with firmware roaming on, GL's binary turns each roam into a disconnect"
    fi
fi
log "not healthy after the reload, reverting"
sh "$B/revert.sh" unhealthy
exit 1
