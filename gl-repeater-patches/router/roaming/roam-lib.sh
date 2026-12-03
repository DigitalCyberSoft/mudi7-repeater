# Shared helpers for the firmware-roaming change; sourced by deploy and revert.
B=/root/wifi-roaming-20261201

log() { echo "$(date '+%F %T') $*"; logger -t wifi-roaming "$*"; }

# Full Wi-Fi driver reload in boot order: gl-repeater off, QSDK "wifi up"
# (disable all radios + rmmod wlan, then insmod wlan + enable), gl-repeater on.
reload_wifi() {
    /etc/init.d/repeater stop
    # gl-repeater runs its own multi_down/multi_up teardown after SIGTERM;
    # let it and any /sbin/wifi it started finish before the full reload
    i=0
    while [ $i -lt 30 ] && { [ -n "$(repeater_pid)" ] || ps w | grep -q '[/]sbin/wifi '; }; do
        sleep 1
        i=$((i + 1))
    done
    log "gl-repeater stopped and wifi idle after ${i}s"
    timeout 180 wifi up
    log "wifi up exited with $?"
    /etc/init.d/repeater start
}

# The Mudi's AP interface names are not fixed (wlan0 + wlan1 on 2026-12-01,
# wlan0 + wlan2 on 2026-12-02), so deploy.sh records how many interfaces were
# in AP mode before the reload and this requires at least as many again
# (at least 1 when revert.sh runs without that record).
ap_count() { iw dev 2>/dev/null | grep -c 'type AP'; }
aps_up() { [ "$(ap_count)" -ge "$(cat "$B/aps-before" 2>/dev/null || echo 1)" ]; }

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }

uplink_ok() {
    ubus call network.interface.wwan status 2>/dev/null | grep -q '"up": true' &&
        { ping -c 2 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 >/dev/null 2>&1; }
}

# wait up to $1 seconds for both APs, a "connected to" from the current
# gl-repeater process, and a working uplink
wait_healthy() {
    i=0
    while [ $i -lt "$1" ]; do
        sleep 5
        i=$((i + 5))
        aps_up || continue
        pid=$(repeater_pid)
        [ -n "$pid" ] || continue
        logread | grep -q "gl-repeater\[$pid\]: .*connected to " || continue
        uplink_ok || continue
        return 0
    done
    return 1
}
