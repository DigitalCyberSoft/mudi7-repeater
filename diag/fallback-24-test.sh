#!/bin/sh
# Desk test of the uplink's fallback to 2.4 GHz (2026-12-03), the supplicant
# path: as after a lost link, can the uplink join a 2.4 GHz AP of its network
# while the Mudi's 2.4 GHz AP is on 2.4 GHz and its 5 GHz AP on 5 GHz? Every
# refusal logged that day came while both Mudi APs sat on 2.4 GHz
# (../ap-6g/README.md).
#   0. require the supplicant COMPLETED on a 5 GHz AP and wlan1 on 5 GHz; pick
#      the strongest 2.4 GHz AP of the network in the latest scan, or
#      FB_TARGET (nothing is changed if there is none after 4 scans);
#   1. pin the network to that BSSID, disconnect, reconnect; up to 25 s for
#      COMPLETED on it. A pinned BSSID is the only way to make the driver use
#      a given AP: without it the supplicant sends only bssid_hint/freq_hint
#      (hostap 2.12.1 wpa_supplicant.c:4936), and on 2026-12-03 19:34 the
#      driver ignored a 2.4 GHz hint and connected on 5805 MHz;
#   2. unpin ("bssid any"; a bssid change does not flush the PMKSA cache,
#      ctrl_iface.c, so it does not deauthenticate). If on 2.4 GHz: up to
#      FB_HOLD (default 60) s for the firmware to roam back to 5 GHz by itself (the climb back;
#      ROAM_TRIGGER_REASON_HIGH_RSSI, "connected to a AP in 2.4GHz band and a
#      better 5GHz AP is available", is bit 4 of the ini's roam_triggers and
#      off in 0x4260C), logging its roam lines; if still on 2.4 GHz, a scan
#      and a roam back to the start AP (FASTREASSOC). If not connected, a
#      plain reconnect;
#   3. result: ok, refused by the driver (its "Concurrency not allowed" or
#      "disallow connection" lines), rejected by the AP, not found (the
#      supplicant's log), or failed.
# gl-repeater rebuilds the STA about 5 s after a lost link, under a new name
# and with its own config (no pin); the test then follows the new STA and
# stops. A failed FASTREASSOC disconnects the uplink (19:23,
# EXTERNAL_ROAM_FAILURE); the rebuild restores it. A dead-man unpins after
# 300 s if this run has not finished. Earlier versions: 19:23 forced a
# firmware roam first (target not found, uplink dropped 13.5 s); 19:34
# limited the network with freq_list (the driver ignored it, and clearing it
# on the connected network deauthenticated).
# Appends to $OUT and syslog (tag fallback-24-test), with the driver's and the
# supplicant's lines for the step.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/fallback-24-test.pid -x /bin/sh -- /root/diag/fallback-24-test.sh
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
D=${FB_DRV:-/root/diag/qcacld-drvcmd}
OUT=${FB_LOG:-/tmp/fallback-24-test.log}
SYSLOG=${FB_SYSLOG:-/etc/sys_log}
SUPLOG=${FB_SUPLOG:-/data/vendor/wifi/wpa_supplicant}
SYSNET=${FB_SYSNET:-/sys/class/net}
DONE=/tmp/fallback-24-test.done.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t fallback-24-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
wcli() { wpa_cli -p $P -i "$s" "$@" > /dev/null; }
apf() { hostapd_cli -p $H -i "$1" status 2>/dev/null | sed -n 's/^freq=//p'; }
aps() { echo "APs wlan0 $(apf wlan0) wlan1 $(apf wlan1)"; }
state() { echo "STA $s link $(link), supplicant $(wst wpa_state) $(wst bssid) $(wst freq); $(aps)"; }
# gl-repeater can rebuild the STA under the same name (20:02:27, wlan4 again);
# the new netdev has a new ifindex
ifx() { cat "$SYSNET/$1/ifindex" 2>/dev/null; }
rebuilt() { [ "$(sta)" != "$s" ] || [ "$(ifx "$s")" != "$x0" ]; }
on() { [ "$(bssid)" = "$1" ] && [ "$(wst wpa_state)" = COMPLETED ] && [ "$(wst bssid)" = "$1" ]; }
driverlines() { # the driver's and gl-repeater's lines since $T0
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$T0" '$4 >= t' |
        grep -E "Concurrency not allowed|disallow connection|4th port|Connecting to|ROAM_RESULT|channel switch|hdd_softap_set_channel_change|Deauth|locally-generated disconnect|gl-repeater" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?/\1 /' | cut -c1-200
}
suplines() { # the supplicant's events since $E0 (its log has epoch timestamps)
    awk -F: -v e="$E0" '$1 + 0 >= e' "$SUPLOG-$s0.log" 2>/dev/null |
        grep -E "CTRL-EVENT-(ASSOC-REJECT|AUTH-REJECT|SSID-TEMP-DISABLED|NETWORK-NOT-FOUND|CONNECTED|DISCONNECTED)|Limit connection to BSSID|Trying to associate|nl80211: Connect \(" |
        cut -c1-200
}
newsta() { # after a rebuild: up to 30 s for the new STA, then 30 s for COMPLETED
    j=0
    while [ "$j" -lt 30 ] && [ -z "$(sta)" ]; do sleep 1; j=$((j + 1)); done
    s=$(sta)
    x0=$(ifx "$s")
    while [ "$j" -lt 60 ] && [ "$(wst wpa_state)" != COMPLETED ]; do sleep 1; j=$((j + 1)); done
}
backto5() { # the uplink back on 5 GHz, preferably on the start AP
    i=0
    if [ "$(wst wpa_state)" = COMPLETED ]; then
        case "$(wst freq)" in
            24*)
                wcli scan
                sleep 7
                if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "drv FASTREASSOC $B0 $C0 => $r"; else log "drv FASTREASSOC FAILED: $r"; fi
                while [ "$i" -lt 10 ] && ! on "$B0" && ! rebuilt; do sleep 1; i=$((i + 1)); done
                ;;
        esac
    else
        wcli reconnect
        while [ "$i" -lt 40 ] && [ "$(wst wpa_state)" != COMPLETED ] && ! rebuilt; do sleep 1; i=$((i + 1)); done
    fi
    rebuilt && { newsta; log "  the STA was rebuilt as $s"; }
    log "  after ${i} s: $(state)"
}

s=$(sta)
x0=$(ifx "$s")
s0=$s
B0=$(bssid)
log "start: $(state) $(wst key_mgmt)"
ssid=$(wst ssid)
id=$(wst id)
f0=$(wst freq)
case "$f0" in
    51[5-9][0-9]|5[2-7][0-9][0-9]|58[0-8][0-9]) C0=$((f0 / 5 - 1000)) ;;
    *) C0= ;;
esac
if [ -z "$s" ] || [ -z "$B0" ] || [ "$B0" = none ] || ! on "$B0" || [ -z "$ssid" ] || [ -z "$id" ] || [ -z "$C0" ]; then
    log "needs the supplicant COMPLETED on a 5 GHz AP; nothing changed"
    exit 1
fi
case "$(apf wlan1)" in
    5*) ;;
    *) log "wlan1 is on '$(apf wlan1)', not 5 GHz; nothing changed"; exit 1 ;;
esac
# The supplicant connects only to a BSS of its latest scan, but scan_results
# lists its whole BSS table, which keeps APs that scan did not see. On
# 2026-12-03 21:12 the pinned 0b:00:04 (2437 MHz, -36) was missing from the
# latest scan (the Ubiquiti AP answered there for 'Legacy-Net' only), the
# reconnect found no network, and gl-repeater rebuilt the STA 5 s later.
# So each scan starts from an empty table (BSS_FLUSH 0 keeps only the BSS
# in use) and only what it saw is listed. The BSS age is no test: it counts
# from when the driver saw the AP, so APs on the channels scanned first were
# 7-8 s old 8 s after the request (21:20). Up to 4 scans. FB_TARGET picks
# one BSSID instead of the strongest.
fresh24() {
    wpa_cli -p $P -i "$s" scan_results |
        awk -F'\t' -v c="$ssid" 'NR > 1 && $5 == c && $2 >= 2412 && $2 <= 2472 {print $3, $1, $2}' | sort -n -r
}
seen=
n=0
while [ -z "$seen" ] && [ "$n" -lt 4 ]; do
    n=$((n + 1))
    wcli bss_flush 0
    wcli scan
    sleep 7
    seen=$(fresh24)
    [ -n "$FB_TARGET" ] && seen=$(echo "$seen" | awk -v t="$FB_TARGET" '$2 == t')
    log "scan $n: 2.4 GHz APs of the network in the latest scan (dBm bssid MHz): $(echo "$seen" | tr '\n' ';')"
done
if [ -z "$seen" ]; then
    log "no ${FB_TARGET:-2.4 GHz AP of the network} in the latest of $n scans; nothing changed"
    exit 1
fi
tgt=$(echo "$seen" | awk 'NR == 1 {print $2}')
tf=$(echo "$seen" | awk 'NR == 1 {print $3}')

( sleep 300; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; unpin on $s"
  wpa_cli -p $P -i "$s" set_network "$id" bssid any > /dev/null
  [ "$(wst wpa_state)" = COMPLETED ] || wpa_cli -p $P -i "$s" reconnect > /dev/null; }; rm -f "$DONE" ) &

T0=$(date +%T)
E0=$(date +%s)
log "pin $tgt ($tf MHz), disconnect, reconnect"
wcli set_network "$id" bssid "$tgt"
wcli disconnect
sleep 1
wcli reconnect
i=0
while [ "$i" -lt 25 ] && ! on "$tgt" && ! rebuilt; do sleep 1; i=$((i + 1)); done
if rebuilt; then
    res="no connection to $tgt; the STA was rebuilt as $(sta) after ${i} s"
else
    wcli set_network "$id" bssid any
    if on "$tgt"; then res=ok; else res="no connection to $tgt in ${i} s"; fi
fi
log "  after ${i} s: $(state)"
dl=$(driverlines)
sl=$(suplines)
n=$(echo "$dl" | grep -cE "Concurrency not allowed for this channel freq 24|disallow connection")
if [ "$res" != ok ]; then
    if [ "$n" -gt 0 ]; then
        res="refused by the driver ($n lines); $res"
    elif echo "$sl" | grep -qE "ASSOC-REJECT|AUTH-REJECT"; then
        res="rejected by the AP; $res"
    elif echo "$sl" | grep -q NETWORK-NOT-FOUND; then
        res="not found; $res"
    else
        res="failed; $res"
    fi
fi
echo "$dl" | sed 's/^/    driver: /' >> "$OUT"
echo "$sl" | sed 's/^/    supplicant: /' >> "$OUT"

up="not checked"
if [ "$res" = ok ]; then
    T0=$(date +%T)
    up=no
    k=0
    while [ "$k" -lt "${FB_HOLD:-60}" ]; do
        sleep 5
        k=$((k + 5))
        rebuilt && break
        log "  on 2.4 GHz, $k s: $(state)"
        case "$(wst freq)" in 5*|6*) up="by itself within $k s"; break ;; esac
    done
    driverlines | grep -E "ROAM_RESULT|Connecting to|channel switch" | sed 's/^/    climb-back window: /' >> "$OUT"
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$T0" '$4 >= t' | grep -E "ROAM_TRIGGER|ROAM_SCAN" |
        sed -E 's/^.{11}([0-9:]+) .*\[(ROAM_[A-Z]+)\]/\1 [\2]/' | cut -c1-160 | sed 's/^/    climb-back window: /' >> "$OUT"
fi
if rebuilt; then
    newsta
    log "  the STA is now $s; after ${j} s: $(state)"
else
    backto5
fi
log "end: $(state); result: $res; back to 5 GHz by itself: $up"
touch "$DONE"
[ "$(wst wpa_state)" = COMPLETED ]
