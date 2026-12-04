#!/bin/sh
# Desk test of the climb back from 2.4 GHz to 5 GHz (2026-12-03) with the
# firmware's high-RSSI roam trigger switched on at runtime. That trigger
# ("Roam triggered because sta is connected to a AP in 2.4GHz band and a
# better 5GHz AP is available") is bit 4 of the ini's roam_triggers and off
# in 0x4260C, so an uplink on 2.4 GHz above the -76 dBm trigger stays there.
#   0. require the supplicant COMPLETED on a 5 GHz AP and wlan1 on 5 GHz; pick
#      the strongest 2.4 GHz AP of the network in a fresh scan (nothing is
#      changed if there is none);
#   1. a temporary pin to it (bssid), disconnect, reconnect, unpin, as in
#      fallback-24-test.sh (run of 19:42); a bssid change does not flush the
#      PMKSA cache, so the unpin does not deauthenticate;
#   2. on 2.4 GHz: set the roam triggers to today's set plus BETTER_RSSI with
#      the QCA vendor roam command CONTROL_SET (vendor bitmap 0x34E; the
#      driver maps it to BMISS, LOW_RSSI, HIGH_RSSI, FORCED, BTM, DEAUTH);
#   3. up to 120 s for the uplink to roam to 5 or 6 GHz, logging the
#      firmware's ROAM_TRIGGER, ROAM_SCAN and ROAM_RESULT lines; the result
#      names the trigger: HIGH RSSI (the climb back), DEAUTH RECEIVED (the
#      upstream AP kicked it, as at 19:43:21), another, or none;
#   4. set the vendor bitmap back to 0x346 (today's set; PMK_TIMEOUT has no
#      vendor bit and stays off until the next STA rebuild); if still on
#      2.4 GHz, a scan and a roam back to the start AP (FASTREASSOC); if not
#      connected, a plain reconnect.
# The vendor command goes through wpa_supplicant 2.12.1's VENDOR control
# command with nested=1, which flags the vendor data NLA_F_NESTED
# (driver_nl80211.c:12721); iw sends it unflagged and nl80211 refuses it
# ("expected nested data", 19:52). Payload: attr 1 ROAMING_SUBCMD = 7
# (CONTROL_SET), attr 2 REQ_ID = 1, attr 22 PARAM_CONTROL nested with attr 7
# TRIGGERS (u32), from hostap 2.12.1 qca-vendor.h. CONTROL_CLEAR is not
# used: in qcacld it resets the triggers to ENABLE_ROAM_TRIGGERS_ALL. The
# driver cannot report the trigger bitmap (its CONTROL_GET answers "No data
# requested"). gl-repeater rebuilds the STA about 5 s after a lost link with
# the ini's triggers; the test then follows the new STA and stops. A
# dead-man sets 0x346 and unpins after 300 s if this run has not finished.
# Appends to $OUT and syslog (tag climb-back-test).
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/climb-back-test.pid -x /bin/sh -- /root/diag/climb-back-test.sh
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
D=${CB_DRV:-/root/diag/qcacld-drvcmd}
OUT=${CB_LOG:-/tmp/climb-back-test.log}
SYSLOG=${CB_SYSLOG:-/etc/sys_log}
SYSNET=${CB_SYSNET:-/sys/class/net}
DONE=/tmp/climb-back-test.done.$$
SET_ON=080001000700000008000200010000000c001680080007004e030000
SET_OFF=080001000700000008000200010000000c0016800800070046030000
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t climb-back-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
wcli() { wpa_cli -p $P -i "$s" "$@" > /dev/null; }
apf() { hostapd_cli -p $H -i "$1" status 2>/dev/null | sed -n 's/^freq=//p'; }
state() { echo "STA $s link $(link), supplicant $(wst wpa_state) $(wst bssid) $(wst freq); APs wlan0 $(apf wlan0) wlan1 $(apf wlan1)"; }
# gl-repeater can rebuild the STA under the same name (20:02:27, wlan4 again);
# the new netdev has a new ifindex
ifx() { cat "$SYSNET/$1/ifindex" 2>/dev/null; }
rebuilt() { [ "$(sta)" != "$s" ] || [ "$(ifx "$s")" != "$x0" ]; }
on() { [ "$(bssid)" = "$1" ] && [ "$(wst wpa_state)" = COMPLETED ] && [ "$(wst bssid)" = "$1" ]; }
on24() { [ "$(wst wpa_state)" = COMPLETED ] && case "$(wst freq)" in 24*) true ;; *) false ;; esac; }
up56() { [ "$(wst wpa_state)" = COMPLETED ] && case "$(wst freq)" in 5*|6*) true ;; *) false ;; esac; }
since() { # syslog lines since $1 (HH:MM:SS) matching $2, time-stamped
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$1" '$4 >= t' | grep -E "$2" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?(\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] )?/\1 /' |
        cut -c1-190
}
vend() { # $1 name, $2 payload: the vendor command through the supplicant
    t=$(date +%T)
    r=$(wpa_cli -p $P -i "$s" vendor 1374 64 "$2" nested=1 2>&1)
    sleep 1
    e=$(since "$t" "failed to config roam triggers|Reject set roam trigger|Roam trigger bitmap supported only|nla_parse|Invalid ATTR|roam cmd type failed|attr request id failed")
    log "  vendor $1: reply '$r'${e:+; driver: $e}"
    [ "$r" != FAIL ] && [ -z "$e" ]
}
newsta() { # after a rebuild: up to 30 s for the new STA, then 30 s for COMPLETED
    j=0
    while [ "$j" -lt 30 ] && [ -z "$(sta)" ]; do sleep 1; j=$((j + 1)); done
    s=$(sta)
    x0=$(ifx "$s")
    while [ "$j" -lt 60 ] && [ "$(wst wpa_state)" != COMPLETED ]; do sleep 1; j=$((j + 1)); done
}

s=$(sta)
x0=$(ifx "$s")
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
wcli scan
sleep 7
seen=$(wpa_cli -p $P -i "$s" scan_results |
    awk -F'\t' -v c="$ssid" 'NR > 1 && $5 == c && $2 >= 2412 && $2 <= 2472 {print $3, $1, $2}' | sort -n -r)
if [ -z "$seen" ]; then
    log "no 2.4 GHz AP of the network in a fresh scan; nothing changed"
    exit 1
fi
log "2.4 GHz APs of the network (dBm bssid MHz): $(echo "$seen" | tr '\n' ';')"
tgt=$(echo "$seen" | awk 'NR == 1 {print $2}')
tf=$(echo "$seen" | awk 'NR == 1 {print $3}')

( sleep 300; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; triggers back and unpin on $s"
  wpa_cli -p $P -i "$s" vendor 1374 64 "$SET_OFF" nested=1 > /dev/null 2>&1
  wpa_cli -p $P -i "$s" set_network "$id" bssid any > /dev/null
  [ "$(wst wpa_state)" = COMPLETED ] || wpa_cli -p $P -i "$s" reconnect > /dev/null; }; rm -f "$DONE" ) &

log "temporary pin $tgt ($tf MHz), disconnect, flush the PMKSA cache, reconnect"
wcli set_network "$id" bssid "$tgt"
wcli disconnect
# The 19:58 run reused a PMKSA cached at 19:42 for this AP: association
# succeeded, then the AP deauthenticated with reason 15 (4-way handshake
# timeout). Flushed while disconnected, the reconnect does a full SAE.
wcli pmksa_flush
sleep 1
wcli reconnect
i=0
while [ "$i" -lt 25 ] && ! on "$tgt" && ! rebuilt; do sleep 1; i=$((i + 1)); done
rebuilt || wcli set_network "$id" bssid any
log "  after ${i} s, unpinned: $(state)"

res="not run: the uplink did not reach $tgt"
trig=none
set_ok=no
if ! rebuilt && on24; then
    if vend "SET 0x34E (plus BETTER_RSSI)" "$SET_ON"; then set_ok=yes; fi
    T1=$(date +%T)
    res="stayed on 2.4 GHz for 120 s"
    k=0
    while [ "$k" -lt 120 ]; do
        sleep 5
        k=$((k + 5))
        rebuilt && { res="the STA was rebuilt after $k s"; break; }
        log "  $k s: $(state)"
        up56 && { res="back on 5/6 GHz within $k s"; break; }
    done
    since "$T1" "ROAM_TRIGGER|ROAM_SCAN|ROAM_RESULT|Connecting to|Deauth|disconnect" | sed 's/^/    /' >> "$OUT"
    trig=$(since "$T1" "ROAM_TRIGGER" | sed -n 's/.*Reason: "\([^"]*\)".*/\1/p' | tr '\n' ',' | sed 's/,$//')
fi

if rebuilt; then
    newsta
    log "  the STA is now $s (ini triggers); after ${j} s: $(state)"
else
    [ "$set_ok" = yes ] && vend "SET 0x346 (back)" "$SET_OFF"
    if on24; then
        wcli scan
        sleep 7
        if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "drv FASTREASSOC $B0 $C0 => $r"; else log "drv FASTREASSOC FAILED: $r"; fi
        i=0
        while [ "$i" -lt 10 ] && ! on "$B0" && ! rebuilt; do sleep 1; i=$((i + 1)); done
    elif [ "$(wst wpa_state)" != COMPLETED ]; then
        wcli reconnect
        i=0
        while [ "$i" -lt 40 ] && [ "$(wst wpa_state)" != COMPLETED ] && ! rebuilt; do sleep 1; i=$((i + 1)); done
    fi
    rebuilt && newsta
fi
log "end: $(state); trigger set: $set_ok; result: $res; roam triggers seen: ${trig:-none}"
touch "$DONE"
[ "$(wst wpa_state)" = COMPLETED ]
