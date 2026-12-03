# Shared helpers for the stationary-roam change (2026-12-03); sourced by
# ini-set, apply, revert, deploy and preflight. The wifi reload and health
# checks are the 2026-12-01 roaming helpers (gl-repeater-patches/router/roaming);
# sta_exe is from wpa-supplicant-roam/router/deploy.sh.
# The SR_* variables exist only so the local tests can point them at a sandbox.
B=${SR_B:-/root/stationary-roam-20261203}
INI=${SR_INI:-/etc/misc/wifi/WCNSS_qcom_cfg.ini}
INI_DATA=${SR_INI_DATA:-/data/vendor/wifi/WCNSS_qcom_cfg.ini}
GLDIR=${SR_GLDIR:-/usr/local/lib/lua/5.4/gl}
HOOK=${SR_HOOK:-/etc/init.d/wpa-roam}
RCD=${SR_RCD:-/etc/rc.d}
# what "/etc/init.d/wpa-roam enable" creates for START=09 (rc.common enable)
HOOK_LINK=$RCD/S09wpa-roam
ROAM=${SR_ROAM:-/usr/lib/wpa-roam}
REPCONF=${SR_REPCONF:-/etc/config/repeater}

INI_ORIG_SHA=ad1d4a8849c09ab8e394ccd8d3746838556a89c0f9a895cce197b808640eda0b
INI_NEW_SHA=48ffd977aae9868329c623003c89d030f20bf9f4d0911c5fe7333ccc34f7cbef
CHECK_CNT=60

log() { echo "$(date '+%F %T') $*"; logger -t stationary-roam "$*"; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }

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

# The Mudi's AP interface names change across reloads, so deploy.sh records
# how many interfaces were in AP mode before and this requires as many again
# (at least 1 when revert.sh runs without that record).
ap_count() { iw dev 2>/dev/null | grep -c 'type AP'; }
aps_up() { [ "$(ap_count)" -ge "$(cat "$B/aps-before" 2>/dev/null || echo 1)" ]; }

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }

uplink_ok() {
    ubus call network.interface.wwan status 2>/dev/null | grep -q '"up": true' &&
        { ping -c 2 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 >/dev/null 2>&1; }
}

# wait up to $1 seconds for the APs, a "connected to" from the current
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

sta_exe() { # binary of the STA supplicant; procd's pid file holds ujail's pid
    sta=$(uci -q get wireless.sta.ifname)
    for p in $(pidof wpa_supplicant); do
        e=$(readlink "/proc/$p/exe") || continue
        case "$e" in */ujail) continue ;; esac
        tr '\0' ' ' < "/proc/$p/cmdline" | grep -q -- "-i$sta " && { echo "$e"; return; }
    done
}

# install $1 over $2 keeping owner, mode and inode attributes of the target
install_over() {
    cp -p "$2" "$2.sr-tmp" && cat "$1" > "$2.sr-tmp" && mv "$2.sr-tmp" "$2"
}
