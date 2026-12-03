# Shared helpers for the second round of roaming fixes (2026-12-03 afternoon):
# upstream wpa_supplicant with patches 0001-0003 and gl-repeater fix 6,
# installed together with one gl-repeater restart. Sourced by apply, revert,
# deploy and preflight. The RF_* variables exist only for the local tests.
B=${RF_B:-/root/roam-fixes-2-20261203}
L=${RF_L:-/usr/lib/wpa-roam}
HOOK=${RF_HOOK:-/etc/init.d/wpa-roam}
GLDIR=${RF_GLDIR:-/usr/local/lib/lua/5.4/gl}
MOUNTS=${RF_MOUNTS:-/proc/mounts}
FLAGS=${RF_FLAGS:-/tmp}

# upstream 2.12.1 with patches 0001-0002 (running since 2026-12-03 13:51, CUR)
# and with 0001-0003 (NEW)
CUR=ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033
NEW=231e12194adf8b06a2e67baa8af33f42a2df752be1d128da878caee0e6f70b02
GL_SHA=f325582fdb0b982867a94dcae3ed1a8bbc06839da1a2204df8a5fb354ae57508
WRAP_SHA=0a1d425b4518a69a742110e61738e590b5ed4de2004780bd28d967e585be69ac
# the running boot hook accepts three builds; the payload's adds NEW
CUR_HOOK=2bd36e1ac1047c9f7e5ce856b6319d5d06725223eef5d5d7b8895260f0b81063
# gl-repeater fixes 2-5 (v2, running); fixes 2-6 (v3) is the payload's
REP_V2=5a76707775bfef92e9724fc03c2d1cff46784b9b8a0ef6f26454777186de58b3
VENDOR_V2=4e111925f1d2be33d5f3b0d2fe2caa927b7e4f94538c919cf1d0a77ed952b477

log() { echo "$(date '+%F %T') $*"; logger -t roam-fixes-2 "$*"; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }

# put file $1 at $2 by rename: a running copy of $2 keeps its inode and the
# new file keeps $2's owner and mode
install_rename() { cp -p "$2" "$2.rf-tmp" && cat "$1" > "$2.rf-tmp" && mv "$2.rf-tmp" "$2"; }

# The STA is the one interface in managed mode (wireless.sta.ifname is not
# always set)
sta_if() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
sta_pid() { # the STA supplicant itself; procd's pid file holds ujail's pid
    s=$(sta_if)
    [ -n "$s" ] || return 0
    for p in $(pidof wpa_supplicant); do
        e=$(readlink "/proc/$p/exe") || continue
        case "$e" in */ujail) continue ;; esac
        tr '\0' ' ' < "/proc/$p/cmdline" | grep -q -- "-i$s " && { echo "$p"; return 0; }
    done
}
sta_sum() { p=$(sta_pid); [ -n "$p" ] && sum "/proc/$p/exe"; }

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }
ap_count() { iw dev 2>/dev/null | grep -c 'type AP'; }

# gl-repeater's stop path can take down the AP on the STA's radio and leave
# it down (2026-12-03 15:01:23: wlan1 stayed down through two restarts). Start
# every enabled AP without an AP interface, with the command gl-repeater uses
# for its AP restart; its exit status says nothing (1 on success), so check
# the interface.
WIFI=${RF_WIFI:-/sbin/wifi}
ap_is_up() { iw dev "$1" info 2>/dev/null | grep -q 'type AP'; }
restore_aps() {
    for s in $(uci -q show wireless | sed -n "s/^wireless\.\([^.]*\)\.mode='ap'$/\1/p"); do
        [ "$(uci -q get "wireless.$s.disabled")" = 1 ] && continue
        ifn=$(uci -q get "wireless.$s.ifname")
        dev=$(uci -q get "wireless.$s.device")
        [ -n "$ifn" ] && [ -n "$dev" ] || continue
        ap_is_up "$ifn" && continue
        log "AP $ifn ($s on $dev) is down after the restart; starting it"
        "$WIFI" multi_up "$dev" "$ifn" > /dev/null 2>&1
        if ap_is_up "$ifn"; then log "AP $ifn is up"; else log "AP $ifn is still down"; fi
    done
}

# after "/etc/init.d/repeater restart": wait up to $1 seconds for the new
# gl-repeater to connect, then start any AP the restart left down
after_restart() {
    i=0
    while [ $i -lt "$1" ]; do
        sleep 5
        i=$((i + 5))
        pid=$(repeater_pid)
        [ -n "$pid" ] && logread | grep -q "gl-repeater\[$pid\]: .*connected to " && break
    done
    restore_aps
}
aps_up() { [ "$(ap_count)" -ge "$(cat "$B/aps-before" 2>/dev/null || echo 1)" ]; }
uplink_ok() {
    ubus call network.interface.wwan status 2>/dev/null | grep -q '"up": true' &&
        { ping -c 2 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 >/dev/null 2>&1; }
}

# wait up to $1 seconds for the APs, a "connected to" from the current
# gl-repeater, a working uplink, and the STA supplicant running binary $2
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
        [ "$(sta_sum)" = "$2" ] || continue
        return 0
    done
    return 1
}
