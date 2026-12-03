#!/bin/sh
# Turn 802.11r on for the STA (apply.sh), restart gl-repeater so GL writes the
# STA config again, and keep the change only if the APs, the new gl-repeater,
# the uplink, and the STA on FT-SAE with "FT-SAE SAE" in its config all come
# back. Otherwise, or if nothing confirms within 420 s, revert.sh runs.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/ft-sae-deploy.pid -x /bin/sh -- /root/ft-sae-20261203/deploy.sh
. "${FT_LIB:-/root/ft-sae-20261203/lib.sh}"
exec >> "$B/deploy.log" 2>&1

n=$(ap_count)
if [ "$n" -lt 1 ]; then
    log "no interface in AP mode before the change; refusing"
    exit 1
fi
echo "$n" > "$B/aps-before"
log "$n interfaces in AP mode; STA $(sta_if) $(sta_status wpa_state) key_mgmt $(sta_status key_mgmt)"

# a dead-man from an earlier run would revert this one once its flag files
# are cleared below, so stop it first
if [ -f /tmp/ft-sae-deadman.pid ] && kill "$(cat /tmp/ft-sae-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f "$FLAGS/ft-sae-ok" "$FLAGS/ft-sae-reverted" /tmp/ft-sae-deadman.pid
start-stop-daemon -S -b -m -p /tmp/ft-sae-deadman.pid -x /bin/sh -- -c \
    "sleep 420; [ -f $FLAGS/ft-sae-ok ] || [ -f $FLAGS/ft-sae-reverted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: revert and a gl-repeater restart in 420 s unless confirmed"

if ! sh "$B/apply.sh"; then
    log "apply refused or failed (see above); undoing any change, nothing restarted"
    sh "$B/revert.sh" apply-failed --no-restart
    exit 1
fi

log "restarting gl-repeater so GL writes the STA config with 802.11r"
/etc/init.d/repeater restart
after_restart 120

if wait_healthy 240 ft; then
    log "APs up, gl-repeater [$pid] connected, uplink answers ping, STA $(sta_if) on FT-SAE"
    log "re-checking in 20 s"
    sleep 20
    if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ] &&
        [ "$(sta_status key_mgmt)" = FT-SAE ] && conf_has_ft; then
        touch "$FLAGS/ft-sae-ok"
        log "confirmed: 802.11r stays on"
        exit 0
    fi
fi
log "not healthy after the restart, reverting"
sh "$B/revert.sh" unhealthy
exit 1
