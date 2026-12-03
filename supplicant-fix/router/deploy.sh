#!/bin/sh
# Install the patched upstream wpa_supplicant (apply.sh), restart gl-repeater
# so the STA starts it, and keep it only if the APs, the new gl-repeater, the
# uplink and the STA running the patched binary all come back. Otherwise, or
# if nothing confirms within 420 s, revert.sh runs.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/supplicant-fix-deploy.pid -x /bin/sh -- /root/supplicant-fix-20261203/deploy.sh
. /root/supplicant-fix-20261203/lib.sh
exec >> "$B/deploy.log" 2>&1

n=$(ap_count)
if [ "$n" -lt 1 ]; then
    log "no interface in AP mode before the change; refusing"
    exit 1
fi
echo "$n" > "$B/aps-before"
log "$n interfaces in AP mode; STA $(sta_if) runs $(sta_sum | cut -c1-16)"

# a dead-man from an earlier run would revert this one once its flag files
# are cleared below, so stop it first
if [ -f /tmp/supplicant-fix-deadman.pid ] && kill "$(cat /tmp/supplicant-fix-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/supplicant-fix-ok /tmp/supplicant-fix-reverted /tmp/supplicant-fix-deadman.pid
start-stop-daemon -S -b -m -p /tmp/supplicant-fix-deadman.pid -x /bin/sh -- -c \
    "sleep 420; [ -f /tmp/supplicant-fix-ok ] || [ -f /tmp/supplicant-fix-reverted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: revert and a gl-repeater restart in 420 s unless confirmed"

if ! sh "$B/apply.sh"; then
    log "apply refused or failed (see above); nothing restarted"
    touch /tmp/supplicant-fix-reverted
    exit 1
fi

log "restarting gl-repeater so the STA starts the patched build"
/etc/init.d/repeater restart

if wait_healthy 240 "$NEW"; then
    log "APs up, gl-repeater [$pid] connected, uplink answers ping, STA $(sta_if) runs the patched build"
    log "re-checking in 20 s"
    sleep 20
    if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ] && [ "$(sta_sum)" = "$NEW" ]; then
        touch /tmp/supplicant-fix-ok
        log "confirmed: the patched build stays"
        exit 0
    fi
fi
log "not healthy after the restart, reverting"
sh "$B/revert.sh" unhealthy
exit 1
