# Shared helpers for 802.11r on the STA (2026-12-03): Qualcomm's
# /lib/wifi/wpa_supplicant.sh v2 (fix 1, plus a flag file that turns
# ieee80211r on and SAE kept next to FT-SAE) and the flag /etc/mudi7/ft-sae,
# installed with one gl-repeater restart. Sourced by apply, revert, deploy and
# preflight. The FT_* variables exist only for the local tests.
B=${FT_B:-/root/ft-sae-20261203}
S=${FT_S:-/lib/wifi/wpa_supplicant.sh}
FLAG=${FT_FLAG:-/etc/mudi7/ft-sae}
CONFDIR=${FT_CONFDIR:-/data/vendor/wifi}
FLAGS=${FT_FLAGS:-/tmp}

# fix 1's script (gl-repeater-patches, running since 2026-12-01) and v2
V1=b25bd5b6afac51d4e812f8866b28e972394c94600d637174b5adb48ca5684b5e
V2=630d26cd043c36418ecce0132b8b90366b34d988d077c7e5b784b4a540013c7b

log() { echo "$(date '+%F %T') $*"; logger -t ft-sae "$*"; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }

# put file $1 at $2 by rename; the new file keeps $2's owner and mode
install_rename() { cp -p "$2" "$2.ft-tmp" && cat "$1" > "$2.ft-tmp" && mv "$2.ft-tmp" "$2"; }

# The STA is the one interface in managed mode
sta_if() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
sta_status() { s=$(sta_if); [ -n "$s" ] && wpa_cli -p "$CONFDIR/wpa_supplicant" -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
# does the STA's config file list both FT-SAE and SAE?
conf_has_ft() {
    s=$(sta_if)
    [ -n "$s" ] && awk '/^[[:space:]]*key_mgmt=/ {
            sub(/^[[:space:]]*key_mgmt=/, ""); n = split($0, a, " ")
            for (i = 1; i <= n; i++) k[a[i]] = 1
        } END {exit !(k["FT-SAE"] && k["SAE"])}' "$CONFDIR/wpa_supplicant-$s.conf"
}

repeater_pid() { ps w | awk '/[\/]usr\/sbin\/gl-repeater$/ {print $1; exit}'; }
ap_count() { iw dev 2>/dev/null | grep -c 'type AP'; }

# gl-repeater's stop path can leave the AP on the STA's radio down
# (roam-fixes-2, 2026-12-03 15:01). Start every enabled AP without an AP
# interface; wifi multi_up exits 1 even on success, so check the interface.
WIFI=${FT_WIFI:-/sbin/wifi}
ap_is_up() { iw dev "$1" info 2>/dev/null | grep -q 'type AP'; }
restore_aps() {
    for a in $(uci -q show wireless | sed -n "s/^wireless\.\([^.]*\)\.mode='ap'$/\1/p"); do
        [ "$(uci -q get "wireless.$a.disabled")" = 1 ] && continue
        ifn=$(uci -q get "wireless.$a.ifname")
        dev=$(uci -q get "wireless.$a.device")
        [ -n "$ifn" ] && [ -n "$dev" ] || continue
        ap_is_up "$ifn" && continue
        log "AP $ifn ($a on $dev) is down after the restart; starting it"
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
# gl-repeater, a working uplink and the STA COMPLETED; with $2 = ft also the
# STA on FT-SAE and its config listing FT-SAE and SAE, with $2 = sae neither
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
        [ "$(sta_status wpa_state)" = COMPLETED ] || continue
        if [ "$2" = ft ]; then
            [ "$(sta_status key_mgmt)" = FT-SAE ] && conf_has_ft || continue
        else
            conf_has_ft && continue
        fi
        return 0
    done
    return 1
}
