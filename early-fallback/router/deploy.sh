#!/bin/sh
# Early-fallback deploy: pref-set.sh apply (rssi_pref_5g_rssi_thresh=70) and
# country-set.sh apply (DE -> AU), one Wi-Fi driver reload, then the runtime
# 6 GHz block (../uplink-band) again as soon as the uplink's interface and
# supplicant answer, since a reload clears it. Kept only if the APs, a new
# gl-repeater connection, the uplink and the upstream supplicant come back,
# the ini is the applied file and the radios read AU. Otherwise, or if
# nothing confirms within 600 s (dead-man), revert.sh runs. The driver's
# country_code parameter, the 6 GHz block, wlan1's band and the uplink's
# transmit power are logged before and after. The reload and health checks
# are the stationary-roam kit's (lib.sh); at the climb-back deploy (20:22)
# Wi-Fi was down about 38 s.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/early-fallback-deploy.pid -x /bin/sh -- /root/early-fallback-20261203/deploy.sh
C=/root/early-fallback-20261203
SR_B=$C
. /root/stationary-roam-20261203/lib.sh
UB=/root/uplink-band-20261203/setband.sh
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
exec >> "$C/deploy.log" 2>&1

sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
radio() { # driver country, uplink and APs, transmit powers
    s=$(sta)
    u=none
    # wpa_cli -i "" hangs (router-scripting notes); only with a name
    [ -n "$s" ] && u="$s $(wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n 's/^freq=//p') MHz $(iw dev "$s" info 2>/dev/null | awk '/txpower/ {print $1, $2, $3}')"
    echo "driver country_code=$(cat /sys/module/wlan/parameters/country_code 2>/dev/null); uplink $u;" \
        "wlan0 $(hostapd_cli -p $H -i wlan0 status 2>/dev/null | sed -n 's/^freq=//p')" \
        "wlan1 $(hostapd_cli -p $H -i wlan1 status 2>/dev/null | sed -n 's/^freq=//p');" \
        "iw phy limits: $(iw phy 2>/dev/null | awk '/\* (2412|2437|2462|5180|5240|5745|5805) MHz/ { p = $0; sub(/^[^(]*\(/, "", p); sub(/\).*$/, "", p); printf "%s %s, ", $2, p }')"
}

n=$(ap_count)
if [ "$n" -lt 1 ]; then
    log "no interface in AP mode before the change; refusing"
    exit 1
fi
echo "$n" > "$C/aps-before"
log "$n interfaces in AP mode before the change: $(iw dev | awk '/Interface/ {i = $2} /type AP/ {printf "%s ", i}')"
log "before: $(radio)"

if [ -f /tmp/early-fallback-deadman.pid ] && kill "$(cat /tmp/early-fallback-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/early-fallback-ok /tmp/early-fallback-reverted /tmp/early-fallback-deadman.pid
start-stop-daemon -S -b -m -p /tmp/early-fallback-deadman.pid -x /bin/sh -- -c \
    "sleep 600; [ -f /tmp/early-fallback-ok ] || [ -f /tmp/early-fallback-reverted ] || sh $C/revert.sh deadman >> $C/deploy.log 2>&1"
log "dead-man armed: revert and a driver reload in 600 s unless confirmed"

if ! sh "$C/pref-set.sh" apply; then
    log "ini apply refused or failed (see above); nothing changed or reloaded"
    touch /tmp/early-fallback-reverted
    exit 1
fi
if ! sh "$C/country-set.sh" apply; then
    log "country apply refused or failed (see above); ini restored, nothing reloaded"
    sh "$C/pref-set.sh" restore
    touch /tmp/early-fallback-reverted
    exit 1
fi

log "reloading the Wi-Fi driver"
reload_wifi

# the 6 GHz block as early as possible: before the uplink can settle on 6 GHz
i=0
while [ $i -lt 90 ]; do
    s=$(sta)
    [ -n "$s" ] && wpa_cli -p $P -i "$s" status 2>/dev/null | grep -q '^wpa_state=' && break
    sleep 1
    i=$((i + 1))
done
log "uplink interface ${s:-none} answers after ${i} s; applying the 6 GHz block"
sh "$UB" apply || log "6 GHz block refused or failed; tried again after the health check"

if wait_healthy 240; then
    [ "$(sh "$UB" state | sed -n 1p)" = "6ghz off" ] || sh "$UB" apply
    exe=$(sta_exe)
    log "APs up, gl-repeater [$pid] connected, uplink answers ping; STA supplicant ${exe:-not found}; ini $(sh "$C/pref-set.sh" state); country $(sh "$C/country-set.sh" state); $(sh "$UB" state | sed -n 1p)"
    log "after: $(radio)"
    if [ "$exe" = "$ROAM/upstream/wpa_supplicant" ] && [ "$(sh "$C/pref-set.sh" state)" = after ] &&
        [ "$(sh "$C/country-set.sh" state)" = AU ]; then
        log "re-checking in 20 s"
        sleep 20
        if aps_up && uplink_ok && [ "$(repeater_pid)" = "$pid" ] &&
            [ "$(sta_exe)" = "$ROAM/upstream/wpa_supplicant" ]; then
            touch /tmp/early-fallback-ok
            log "confirmed: rssi_pref_5g_rssi_thresh=70 and country AU stay"
            exit 0
        fi
    else
        log "the STA does not run upstream wpa_supplicant, or the ini or country is not the applied one"
    fi
fi
log "not healthy after the reload, reverting"
sh "$C/revert.sh" unhealthy
exit 1
