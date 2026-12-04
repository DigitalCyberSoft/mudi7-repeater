#!/bin/sh
# Desk test (2026-12-03): does a firmware roam from 5 GHz to 2.4 GHz pass
# traffic? On the 22:42 walk the only completed 5 -> 2.4 GHz roam (to 0b:00:04,
# 2437 MHz) carried nothing: pings and ARP failed, ADDBA responses went
# unacknowledged, and after 9 s the Mudi dropped the link (PEER_XRETRY_FAIL).
# The 2.4 GHz desk sessions that passed traffic (19:42, 20:01) were
# supplicant connects, not roams.
#   0. require the uplink COMPLETED on 5 GHz and the target in the latest
#      scan (bss_flush 0, scan);
#   1. 10 s baseline: one gateway ping through the STA every 2 s, station
#      tx counters;
#   2. FASTREASSOC <target> <channel> (firmware roam invoke, as in
#      roam-profile-test.sh); up to 10 s for the link on the target;
#   3. only if the link reached the target: HOLD s on it by the clock, one
#      gateway ping every 2 to 3 s with link, signal and the station's tx
#      retries and failures; a ping counts for the target only if the link
#      was on it before and after the ping, other checks are counted apart
#      (the 23:13 run counted 3 s a round, so its "45 s" hold lasted 29 s);
#   4. FASTREASSOC back to the start AP, up to 15 s; if the uplink is gone,
#      gl-repeater's own recovery is followed (it rebuilds the STA).
# A failed roam invoke disconnects the uplink (2026-12-03 19:23 and 22:55,
# EXTERNAL_ROAM_FAILURE); gl-repeater rebuilds it. A dead-man roams back
# after 240 s if this run has not finished. Logs to $OUT and syslog (tag
# roam24-test), with the driver's lines for the run.
# usage: roam24-test.sh <target-bssid> <target-channel> [hold-s]
# exit: 0 after a roam (the result line says what passed), 1 when the
# preconditions failed and nothing was changed, 3 when the link never
# reached the target (no measurement). Test: test/roam24-test-check.sh.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/roam24-test.pid -x /bin/sh -- /root/diag/roam24-test.sh <bssid> <ch> [hold]
T=$1
TC=$2
HOLD=${3:-45}
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
D=${R24_DRV:-/root/diag/qcacld-drvcmd}
OUT=${R24_LOG:-/tmp/roam24-test.log}
SYSLOG=${R24_SYSLOG:-/etc/sys_log}
PROBE=${R24_PROBE:-/tmp/probe.log}
SYSNET=${R24_SYSNET:-/sys/class/net}
DONE=${R24_DONE:-/tmp/roam24-test.done}.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t roam24-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
apf() { hostapd_cli -p $H -i "$1" status 2>/dev/null | sed -n 's/^freq=//p'; }
txs() { iw dev "$s" station dump 2>/dev/null | awk '/tx retries/ {r = $3} /tx failed/ {f = $3} /tx bitrate/ {b = $3} END {printf "txretries=%s txfailed=%s txrate=%s", r, f, b}'; }
gwping() { if ping -c 1 -W 1 -I "$s" "$gw" > /dev/null 2>&1; then echo ok; else echo FAIL; fi; }
state() { echo "$s link $(link) $(wst wpa_state); APs wlan0 $(apf wlan0) wlan1 $(apf wlan1)"; }
# gl-repeater may rebuild the STA under the same name (2026-12-03 20:02:27);
# the new netdev has a new ifindex
ifx() { cat "$SYSNET/$1/ifindex" 2>/dev/null; }
rebuilt() { [ "$(sta)" != "$s" ] || [ "$(ifx "$s")" != "$x0" ]; }
since() { # syslog lines since $1 (HH:MM:SS) matching $2, time-stamped
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$1" '$4 >= t' | grep -E "$2" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?(\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] )?(wlan: \[[0-9]+:[A-Z]:[A-Z_]+\] )?/\1 /' |
        cut -c1-170
}

case "$T" in ??:??:??:??:??:??) ;; *) echo "usage: $0 <target-bssid> <target-channel> [hold-s]" >&2; exit 2 ;; esac
case "$TC" in ''|*[!0-9]*) echo "usage: $0 <target-bssid> <target-channel> [hold-s]" >&2; exit 2 ;; esac
s=$(sta)
x0=$(ifx "$s")
B0=$(bssid)
f0=$(wst freq)
gw=$(tail -n 1 "$PROBE" 2>/dev/null | sed -n 's/.* gw=\([0-9.]*\) .*/\1/p')
log "start: target $T channel $TC hold $HOLD s; $(state); gw ${gw:-none}"
case "$f0" in
    5[0-9][0-9][0-9]) C0=$(((f0 - 5000) / 5)) ;;
    *) C0= ;;
esac
if [ -z "$s" ] || [ -z "$C0" ] || [ "$(wst wpa_state)" != COMPLETED ] || [ -z "$gw" ]; then
    log "needs the uplink COMPLETED on 5 GHz and the probe's gateway; nothing changed"
    exit 1
fi
wpa_cli -p $P -i "$s" bss_flush 0 > /dev/null
wpa_cli -p $P -i "$s" scan > /dev/null
sleep 8
seen=$(wpa_cli -p $P -i "$s" scan_results | awk -F'\t' -v t="$T" 'NR > 1 && $1 == t {print $2, $3}')
if [ -z "$seen" ]; then
    log "target $T not in the latest scan; nothing changed"
    exit 1
fi
log "target in the latest scan (MHz dBm): $seen"

( sleep 240; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; roaming back to $B0 on $s"
  "$D" "$s" "FASTREASSOC $B0 $C0" > /dev/null 2>&1; }; rm -f "$DONE" ) &

T0=$(date +%T)
i=0
while [ $i -lt 5 ]; do
    log "  baseline: ping $(gwping); $(link); $(txs)"
    sleep 2
    i=$((i + 1))
done

if r=$("$D" "$s" "FASTREASSOC $T $TC" 2>&1); then log "FASTREASSOC $T $TC => $r"; else log "FASTREASSOC FAILED: $r"; fi
i=0
while [ $i -lt 10 ] && [ "$(bssid)" != "$T" ]; do sleep 1; i=$((i + 1)); done
log "  after ${i} s: $(state)"

ok=0
fail=0
off=0
k=0
roamed=0
if [ "$(bssid)" = "$T" ]; then
    roamed=1
    t0=$(date +%s)
    while [ $k -lt "$HOLD" ]; do
        rebuilt && break
        b1=$(bssid)
        p=$(gwping)
        if [ "$b1" != "$T" ] || [ "$(bssid)" != "$T" ]; then off=$((off + 1))
        elif [ "$p" = ok ]; then ok=$((ok + 1))
        else fail=$((fail + 1)); fi
        log "  $k s: ping $p; $(link); $(txs)"
        sleep 2
        k=$(($(date +%s) - t0))
    done
    res="roamed to $T; hold $k s: $ok gateway pings ok on it, $fail failed, $off checks with the link elsewhere"
    if rebuilt; then res="$res; STA rebuilt during the hold"; fi
else
    res="no roam: the link did not reach $T"
fi

if ! rebuilt && [ "$(bssid)" = "$T" ]; then
    if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "FASTREASSOC back $B0 $C0 => $r"; else log "FASTREASSOC back FAILED: $r"; fi
    i=0
    while [ $i -lt 15 ] && [ "$(bssid)" != "$B0" ]; do sleep 1; i=$((i + 1)); done
    log "  back after ${i} s: $(state)"
else
    i=0
    while [ $i -lt 90 ] && { [ -z "$(sta)" ] || [ "$(wpa_cli -p $P -i "$(sta)" status 2>/dev/null | sed -n 's/^wpa_state=//p')" != COMPLETED ]; }; do sleep 1; i=$((i + 1)); done
    s=$(sta)
    log "  uplink back by itself after ${i} s: $(state)"
fi
since "$T0" "ROAM_TRIGGER|ROAM_RESULT|AUTH RX\]|REASSOC\]|Roam with|XRETRY|disconnect .*reason|Connecting to|csa_reason|ch_avoid_event_tlv: range|addba rsp tx completion failed|Deauth|DISASSOC|gl-repeater.*(disconnected|connecting|disable|switch|multi_down)" | sed 's/^/    driver: /' >> "$OUT"
log "end: $(state); result: $res"
touch "$DONE"
[ "$roamed" = 1 ] || exit 3
