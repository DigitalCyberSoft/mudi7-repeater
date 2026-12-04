#!/bin/sh
# Turn on the Mudi's own 6 GHz AP (wireless.wifi6g, off in GL's E5800
# defaults) and keep it only if the uplink still works with it. With three
# APs the uplink STA is the fourth connection, and on 2026-12-03 the driver
# refused a STA connect at that count ("policy_mgr_get_pcl_4_port: Can't find
# index for 4th port pcl table" -> "disallow connection"). So after the AP is
# up this disconnects and reconnects the uplink once. If the AP does not come
# up, the uplink does not come back within 40 s, or the driver logs a
# concurrency refusal, it puts wifi6g back to disabled, takes wlan2 down and
# reconnects the uplink. A dead-man does the same after 300 s if this run has
# not finished. The wireless config is backed up first (router only, mode 600:
# it holds Wi-Fi keys). Appends to $B/enable.log and syslog (tag ap-6g).
# "Up" means hostapd reports state=ENABLED: the driver gives wlan2 type AP
# before the AP starts, and keeps it when the start fails. Run 2026-12-03
# 18:07 with the first version, which checked the type: the driver refused
# the start ("__wlan_hdd_cfg80211_start_ap: Connection failed due to
# concurrency check failure"), the run still logged wlan2 as up, and the
# refusal count rolled it back (../README.md).
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/ap-6g.pid -x /bin/sh -- /root/ap-6g-20261203/enable.sh
B=${AP_B:-/root/ap-6g-20261203}
WCONF=${AP_WCONF:-/etc/config/wireless}
WIFI=${AP_WIFI:-/sbin/wifi}
SYSLOG=${AP_SYSLOG:-/etc/sys_log}
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
DONE=$B/done.$$
mkdir -p "$B"
log() { echo "$(date '+%F %T') $*" >> "$B/enable.log"; logger -t ap-6g "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
wst() { s=$(sta); [ -n "$s" ] && wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
ap_up() { hostapd_cli -p $H -i "$1" status 2>/dev/null | grep -qx 'state=ENABLED'; }
ap_freq() { hostapd_cli -p $H -i "$1" status 2>/dev/null | awk -F= '$1 == "freq" || $1 == "channel" {printf "%s=%s ", $1, $2}'; }
ap_count() {
    n=0
    for i in $(iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type AP/ {print i}'); do
        ap_up "$i" && n=$((n + 1))
    done
    echo "$n"
}
uplink_ok() { ping -c 2 -W 3 1.1.1.1 > /dev/null 2>&1 || ping -c 2 -W 3 8.8.8.8 > /dev/null 2>&1; }
# The driver refused 2.4 GHz uplink candidates 27 times on 2026-12-03, each
# time while both of the Mudi's APs were on 2.4 GHz (none for 5 or 6 GHz), so
# only 5-7 GHz "Concurrency not allowed" lines count.
refusals() { grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$T0" '$4 >= t' |
    grep -cE 'Concurrency not allowed for this channel freq [5-7][0-9]{3}|disallow connection|Can.t find index for 4th port|concurrency check failure'; }
wait_uplink() { # up to $1 s for the STA COMPLETED and the uplink answering
    i=0
    while [ "$i" -lt "$1" ]; do
        sleep 2
        i=$((i + 2))
        [ "$(wst wpa_state)" = COMPLETED ] && uplink_ok && return 0
    done
    return 1
}
rollback() {
    log "rolling back: $1"
    uci set wireless.wifi6g.disabled=1 && uci commit wireless
    "$WIFI" multi_down wifi2 wlan2 > /dev/null 2>&1
    ap_up wlan2 && log "hostapd still reports wlan2 ENABLED after multi_down"
    if ! wait_uplink 10; then
        s=$(sta)
        [ -n "$s" ] && wpa_cli -p $P -i "$s" reconnect > /dev/null 2>&1
        if wait_uplink 40; then log "uplink back after the rollback"; else log "uplink still down after the rollback; gl-repeater will rebuild the STA"; fi
    fi
    log "rolled back: wifi6g disabled=$(uci -q get wireless.wifi6g.disabled), APs $(ap_count)"
    touch "$DONE"
    exit 1
}

T0=$(date +%T)
log "start: STA $(sta) $(wst wpa_state) $(wst key_mgmt), APs $(ap_count), wifi6g disabled=$(uci -q get wireless.wifi6g.disabled)"
[ "$(uci -q get wireless.wifi6g.mode)" = ap ] && [ -n "$(uci -q get wireless.wifi6g.ssid)" ] &&
    [ -n "$(uci -q get wireless.wifi6g.key)" ] && [ "$(uci -q get wireless.wifi6g.sae)" = 1 ] ||
    { log "wifi6g is not a WPA3 AP with an SSID and key; nothing changed"; exit 1; }
[ "$(uci -q get wireless.wifi2.disabled)" = 0 ] || { log "radio wifi2 is disabled; nothing changed"; exit 1; }
[ "$(uci -q get wireless.wifi6g.disabled)" = 1 ] || { log "wifi6g is not disabled; nothing changed"; exit 1; }
ap_up wlan2 && { log "an AP already runs on wlan2; nothing changed"; exit 1; }
[ "$(wst wpa_state)" = COMPLETED ] && uplink_ok || { log "the uplink is not up now; nothing changed"; exit 1; }
n0=$(ap_count)
if [ ! -f "$B/wireless.before" ]; then
    (umask 077 && cp "$WCONF" "$B/wireless.before") || { log "backing up $WCONF failed; nothing changed"; exit 1; }
fi

( sleep 300; [ -e "$DONE" ] || { log "dead-man: run $$ not finished"; uci set wireless.wifi6g.disabled=1; uci commit wireless;
  "$WIFI" multi_down wifi2 wlan2 > /dev/null 2>&1; log "dead-man: wifi6g disabled again"; }; rm -f "$DONE" ) &

uci set wireless.wifi6g.disabled=0 && uci commit wireless || rollback "uci commit failed"
"$WIFI" multi_up wifi2 wlan2 > /dev/null 2>&1
i=0
while [ "$i" -lt 30 ] && ! ap_up wlan2; do sleep 2; i=$((i + 2)); done
ap_up wlan2 || rollback "wlan2 did not come up within 30 s (hostapd state not ENABLED)"
log "wlan2 is up: $(ap_freq wlan2); APs $(ap_count) (before $n0)"
[ "$(ap_count)" -gt "$n0" ] || rollback "AP count did not grow ($(ap_count), before $n0)"
wait_uplink 20 || rollback "uplink lost after wlan2 came up"
log "uplink fine with three APs; reconnect test"
s=$(sta)
wpa_cli -p $P -i "$s" disconnect > /dev/null 2>&1
sleep 1
wpa_cli -p $P -i "$s" reconnect > /dev/null 2>&1
wait_uplink 40 || rollback "uplink did not come back within 40 s of the reconnect"
r=$(refusals)
[ "$r" -eq 0 ] || rollback "the driver logged $r concurrency refusals"
log "reconnected: STA $(sta) $(wst wpa_state) $(wst key_mgmt) $(wst bssid) $(wst freq); no concurrency refusals; 6 GHz AP stays"
touch "$DONE"
exit 0
