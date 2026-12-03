#!/bin/sh
# One-shot install of upstream wpa_supplicant 2.12.1 (via the wpa-roam
# wrapper) with automatic revert. Start detached:
#   start-stop-daemon -S -b -m -p /tmp/wpa-roam-deploy.pid -x /bin/sh -- /root/wpa-roam-20261202/deploy.sh
# Progress goes to deploy.log next to this script and to syslog (tag wpa-roam).
B=/root/wpa-roam-20261202
exec >> "$B/deploy.log" 2>&1
log() { echo "$(date '+%F %T') $*"; logger -t wpa-roam "$*"; }

# a dead-man from an earlier run would revert this one once its flag files
# are cleared below, so stop it first
if [ -f /tmp/wpa-roam-deadman.pid ] && kill "$(cat /tmp/wpa-roam-deadman.pid)" 2>/dev/null; then
    log "stopped the dead-man of an earlier run"
fi
rm -f /tmp/wpa-roam-ok /tmp/wpa-roam-reverted /tmp/wpa-roam-aborted /tmp/wpa-roam-deadman.pid
start-stop-daemon -S -b -m -p /tmp/wpa-roam-deadman.pid -x /bin/sh -- -c \
    "sleep 420; [ -f /tmp/wpa-roam-ok ] || [ -f /tmp/wpa-roam-reverted ] || [ -f /tmp/wpa-roam-aborted ] || sh $B/revert.sh deadman >> $B/deploy.log 2>&1"
log "dead-man armed: GL's wpa_supplicant returns in 420 s unless this deploy confirms"

if ! sh "$B/apply.sh"; then
    if grep -q " /usr/sbin/wpa_supplicant " /proc/mounts; then
        log "apply failed after mounting, reverting"
        sh "$B/revert.sh" apply-failed
    else
        touch /tmp/wpa-roam-aborted
        log "apply refused; nothing was changed"
    fi
    exit 1
fi

log "restarting gl-repeater"
/etc/init.d/repeater restart

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }
uplink_ok() {
    ubus call network.interface.wwan status 2>/dev/null | grep -q '"up": true' &&
        { ping -c 2 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 >/dev/null 2>&1; }
}
sta_exe() { # binary of the STA supplicant; procd's pid file holds ujail's pid
    # read the name each time: the restarted gl-repeater can recreate the STA
    # under another name (wlan3 before and wlan4 after on 2026-12-02)
    sta=$(uci -q get wireless.sta.ifname)
    for p in $(pidof wpa_supplicant); do
        e=$(readlink "/proc/$p/exe") || continue
        case "$e" in */ujail) continue ;; esac
        tr '\0' ' ' < "/proc/$p/cmdline" | grep -q -- "-i$sta " && { echo "$e"; return; }
    done
}

# require positive evidence from the new processes, not just the old link
ok=0 i=0 pid= exe=
while [ $i -lt 36 ]; do
    sleep 5
    i=$((i + 1))
    pid=$(repeater_pid)
    [ -n "$pid" ] || continue
    logread | grep -q "gl-repeater\[$pid\]: .*connected to " || continue
    uplink_ok || continue
    exe=$(sta_exe)
    ok=1
    break
done

if [ $ok = 1 ]; then
    log "new gl-repeater [$pid] connected, uplink answers ping, $sta supplicant is $exe; re-checking in 20 s"
    sleep 20
    if uplink_ok && [ "$(repeater_pid)" = "$pid" ]; then
        touch /tmp/wpa-roam-ok
        case "$exe" in
            */upstream/wpa_supplicant) log "confirmed: upstream wpa_supplicant runs $sta" ;;
            *) log "confirmed, but $sta runs $exe: the wrapper fell back for this network (see syslog tag wpa-roam)" ;;
        esac
        exit 0
    fi
fi
log "uplink not healthy after restart, reverting"
sh "$B/revert.sh" unhealthy
exit 1
