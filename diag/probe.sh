#!/bin/sh
# Once a second: does the uplink gateway answer through the STA, and what do
# the supplicant (wpa_state, BSSID) and cfg80211 (iw link) think? Ground truth
# for outages during roaming tests. Writes to RAM; stop with
#   start-stop-daemon -K -p /tmp/probe.pid
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/probe.pid -x /bin/sh -- /root/diag/probe.sh
OUT=${1:-/tmp/probe.log}
P=/data/vendor/wifi/wpa_supplicant
while :; do
    t=$(date +%T)
    s=$(iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
    if [ -z "$s" ]; then
        echo "$t no-sta"
        sleep 1
        continue
    fi
    gw=$(ip route show default dev "$s" 2>/dev/null | awk '{print $3; exit}')
    p=fail
    [ -n "$gw" ] && timeout 2 ping -c 1 -W 1 -I "$s" "$gw" >/dev/null 2>&1 && p=ok
    w=$(timeout 2 wpa_cli -p "$P" -i "$s" status 2>/dev/null |
        awk -F= '/^wpa_state=/ {st = $2} /^bssid=/ {b = $2} /^freq=/ {f = $2} END {print st, b, f}')
    k=$(timeout 2 iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}')
    echo "$t $s gw=${gw:-none} ping=$p wpa=[$w] iw=[$k]"
    sleep 1
done >> "$OUT"
