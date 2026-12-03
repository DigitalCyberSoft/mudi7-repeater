#!/bin/sh
# One-shot install of the 2026-12-01 gl-repeater patches with automatic revert.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/glrep-deploy.pid -x /bin/sh -- /root/gl-repeater-patch-20261201/deploy.sh
# Progress goes to deploy.log next to this script and to syslog (tag gl-repeater-patch).
B=/root/gl-repeater-patch-20261201
exec >> "$B/deploy.log" 2>&1
log() { echo "$(date '+%F %T') $*"; logger -t gl-repeater-patch "$*"; }

rm -f /tmp/glrep-patch-ok /tmp/glrep-patch-reverted /tmp/glrep-deadman.pid
start-stop-daemon -S -b -m -p /tmp/glrep-deadman.pid -x /bin/sh -- -c \
    "sleep 420; [ -f /tmp/glrep-patch-ok ] || [ -f /tmp/glrep-patch-reverted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: GL originals return in 420 s unless this deploy confirms"

if ! sh "$B/apply.sh"; then
    log "apply failed, reverting"
    sh "$B/revert.sh" apply-failed
    exit 1
fi

# defect 4 leftovers: STA supplicant instances whose interface no longer exists
cur=$(uci -q get wireless.sta.ifname)
for i in wlan3 wlan4 wlan5; do
    [ "$i" = "$cur" ] && continue
    [ -e "/sys/class/net/$i" ] && continue
    if ubus call service list '{"name":"wpa-supplicant_qcacld.init"}' | grep -q "\"$i\": {"; then
        log "stopping leftover wpa_supplicant instance $i (interface gone)"
        /etc/init.d/wpa-supplicant_qcacld.init stop "$i"
    fi
done

log "restarting gl-repeater"
/etc/init.d/repeater restart

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }
uplink_ok() {
    ubus call network.interface.wwan status 2>/dev/null | grep -q '"up": true' &&
        { ping -c 2 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 >/dev/null 2>&1; }
}

# require positive evidence from the new process, not just the old link
ok=0 i=0 pid=
while [ $i -lt 36 ]; do
    sleep 5
    i=$((i + 1))
    pid=$(repeater_pid)
    [ -n "$pid" ] || continue
    logread | grep -q "gl-repeater\[$pid\]: .*connected to " || continue
    uplink_ok || continue
    ok=1
    break
done

if [ $ok = 1 ]; then
    log "new gl-repeater [$pid] connected and the uplink answers ping; re-checking in 20 s"
    sleep 20
    if uplink_ok && [ "$(repeater_pid)" = "$pid" ]; then
        touch /tmp/glrep-patch-ok
        log "confirmed: patches stay"
        exit 0
    fi
fi
log "uplink not healthy after restart, reverting"
sh "$B/revert.sh" unhealthy
exit 1
