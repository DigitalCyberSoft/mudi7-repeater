# Shared helpers for swapping in the patched upstream wpa_supplicant
# (2026-12-03, ~/mudi7/wpa-supplicant-roam/patches); sourced by apply, revert,
# deploy and preflight. The SF_* variables exist only for the local tests.
B=${SF_B:-/root/supplicant-fix-20261203}
L=${SF_L:-/usr/lib/wpa-roam}
HOOK=${SF_HOOK:-/etc/init.d/wpa-roam}
MOUNTS=${SF_MOUNTS:-/proc/mounts}

# upstream 2.12.1: as built 2026-12-02 (OLD), with the first 2026-12-03
# patches (PREV, installed 13:28), and with the current patches/ (NEW)
OLD=380fde74e469200d5640a84fc48645e8ed5ab5e4ba5c955b3259e7b804cae522
PREV=75e366e75388bfdc33394845ef996d248501a6a681530482d2cb2ce177c66bee
NEW=ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033
GL_SHA=f325582fdb0b982867a94dcae3ed1a8bbc06839da1a2204df8a5fb354ae57508
WRAP_SHA=0a1d425b4518a69a742110e61738e590b5ed4de2004780bd28d967e585be69ac
# earlier boot hooks: accepting OLD only, and OLD or PREV
OLD_HOOK=189e3d798396abe4f044d36de80df19cda6711ad5d35da008b17cee0997a58d1
PREV_HOOK=48c2c6648f6700000359535c0505bffce3a7cc8c1d02a77c379b5a0b75ac0e2d

log() { echo "$(date '+%F %T') $*"; logger -t supplicant-fix "$*"; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }

# put file $1 at $2 by rename: a running copy of $2 keeps its inode and the
# new file keeps $2's owner and mode
install_rename() { cp -p "$2" "$2.sf-tmp" && cat "$1" > "$2.sf-tmp" && mv "$2.sf-tmp" "$2"; }

# The STA is the one interface in managed mode. wireless.sta.ifname is not
# always set (unset after the 2026-12-03 12:55 reconnect).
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
