#!/bin/sh
# Desk test (2026-12-03): does SETROAMINTRABAND 1 keep the firmware from
# roaming the uplink to 2.4 GHz? In the qcacld source the flag is
# device-level and limits the roam-scan channel lists and the PCL band to
# the band of the current link; a forced roam has no band check on the host
# (../adaptive-roaming/README.md, "Gating 2.4 GHz on motion and load").
#   0. require the uplink COMPLETED on 5 GHz, the probe's gateway, the flag
#      at 0 and the target in the latest scan (bss_flush 0, scan);
#   1. 3 baseline gateway pings; SETROAMINTRABAND 1, read back; 3 pings
#      (the command restarts the firmware's roaming);
#   2. FASTREASSOC <target> <channel>, as roam24-test.sh; up to 10 s for
#      the link on the target;
#   3. no roam: the driver may drop the uplink (EXTERNAL_ROAM_FAILURE, as
#      at 22:55) and gl-repeater rebuild it; up to 90 s for COMPLETED, then
#      the flag is read on the uplink as it is then (1 after a rebuild: the
#      flag survives rebuilds);
#      roamed: the flag goes back to 0 at once (set, it would keep the
#      uplink on 2.4 GHz), 3 pings, FASTREASSOC back, up to 15 s;
#   4. SETROAMINTRABAND 0, read back.
# A dead-man sets the flag to 0 (and roams back if the link is on the
# target) after 200 s if this run has not finished. Logs to $OUT and syslog
# (tag intraband-test), with the driver's lines for the run.
# usage: intraband-test.sh <target-bssid> <target-channel>
# exit: 0 when the run finished (the result line says what happened), 1
# when the preconditions failed and nothing was changed, 5 when the flag
# did not read back 1 after the set (nothing tested), 4 when it did not
# read back 0 at the end: clear it by hand with
#   /root/diag/qcacld-drvcmd <sta> 'SETROAMINTRABAND 0'
# Test: test/intraband-test-check.sh. Start detached:
#   start-stop-daemon -S -b -m -p /tmp/intraband-test.pid -x /bin/sh -- /root/diag/intraband-test.sh <bssid> <ch>
T=$1
TC=$2
P=/data/vendor/wifi/wpa_supplicant
H=/data/vendor/wifi/hostapd
D=${IB_DRV:-/root/diag/qcacld-drvcmd}
OUT=${IB_LOG:-/tmp/intraband-test.log}
SYSLOG=${IB_SYSLOG:-/etc/sys_log}
PROBE=${IB_PROBE:-/tmp/probe.log}
SYSNET=${IB_SYSNET:-/sys/class/net}
DONE=${IB_DONE:-/tmp/intraband-test.done}.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t intraband-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
apf() { hostapd_cli -p $H -i "$1" status 2>/dev/null | sed -n 's/^freq=//p'; }
gwping() { if ping -c 1 -W 1 -I "$s" "$gw" > /dev/null 2>&1; then echo ok; else echo FAIL; fi; }
state() { echo "$s link $(link) $(wst wpa_state); APs wlan0 $(apf wlan0) wlan1 $(apf wlan1)"; }
# the flag as the driver reports it ("GETROAMINTRABAND 1"); empty if unread
flag() { "$D" "$1" GETROAMINTRABAND 2>/dev/null | awk '$1 == "GETROAMINTRABAND" {print $2}'; }
pings() { # $1 label, 3 gateway pings 2 s apart
    n=0
    while [ $n -lt 3 ]; do log "  $1: ping $(gwping); $(link)"; sleep 2; n=$((n + 1)); done
}
# gl-repeater may rebuild the STA under the same name (2026-12-03 20:02:27);
# the new netdev has a new ifindex
ifx() { cat "$SYSNET/$1/ifindex" 2>/dev/null; }
since() { # syslog lines since $1 (HH:MM:SS) matching $2, time-stamped
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$1" '$4 >= t' | grep -E "$2" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?(\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] )?(wlan: \[[0-9]+:[A-Z]:[A-Z_]+\] )?/\1 /' |
        cut -c1-170
}

case "$T" in ??:??:??:??:??:??) ;; *) echo "usage: $0 <target-bssid> <target-channel>" >&2; exit 2 ;; esac
case "$TC" in ''|*[!0-9]*) echo "usage: $0 <target-bssid> <target-channel>" >&2; exit 2 ;; esac
s=$(sta)
x0=$(ifx "$s")
B0=$(bssid)
f0=$(wst freq)
gw=$(tail -n 1 "$PROBE" 2>/dev/null | sed -n 's/.* gw=\([0-9.]*\) .*/\1/p')
v0=$(flag "$s")
log "start: target $T channel $TC; $(state); gw ${gw:-none}; flag ${v0:-unread}"
case "$f0" in
    5[0-9][0-9][0-9]) C0=$(((f0 - 5000) / 5)) ;;
    *) C0= ;;
esac
if [ -z "$s" ] || [ -z "$C0" ] || [ "$(wst wpa_state)" != COMPLETED ] || [ -z "$gw" ] || [ "$v0" != 0 ]; then
    log "needs the uplink COMPLETED on 5 GHz, the probe's gateway and the flag at 0; nothing changed"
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

( sleep 200; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; flag to 0 on $s"
  "$D" "$s" "SETROAMINTRABAND 0" > /dev/null 2>&1
  [ "$(bssid)" = "$T" ] && "$D" "$s" "FASTREASSOC $B0 $C0" > /dev/null 2>&1; }; rm -f "$DONE" ) &

T0=$(date +%T)
pings baseline
r=$("$D" "$s" "SETROAMINTRABAND 1" 2>&1)
v=$(flag "$s")
log "SETROAMINTRABAND 1 => '$r'; read back ${v:-unread}"
if [ "$v" != 1 ]; then
    "$D" "$s" "SETROAMINTRABAND 0" > /dev/null 2>&1
    v=$(flag "$s")
    log "end: the flag did not take; set 0, read back ${v:-unread}; $(state)"
    touch "$DONE"
    [ "$v" = 0 ] || exit 4
    exit 5
fi
pings "flag 1"

if r=$("$D" "$s" "FASTREASSOC $T $TC" 2>&1); then log "FASTREASSOC $T $TC => $r"; else log "FASTREASSOC FAILED: $r"; fi
i=0
while [ $i -lt 10 ] && [ "$(bssid)" != "$T" ]; do sleep 1; i=$((i + 1)); done
log "  after ${i} s: $(state)"

if [ "$(bssid)" = "$T" ]; then
    r=$("$D" "$s" "SETROAMINTRABAND 0" 2>&1)
    v=$(flag "$s")
    log "on $T with the flag set; SETROAMINTRABAND 0 => '$r'; read back ${v:-unread}"
    pings "on the target"
    if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "FASTREASSOC back $B0 $C0 => $r"; else log "FASTREASSOC back FAILED: $r"; fi
    i=0
    while [ $i -lt 15 ] && [ "$(bssid)" != "$B0" ]; do sleep 1; i=$((i + 1)); done
    log "  back after ${i} s: $(state)"
    res="roamed to $T with the flag set: it does not stop a forced roam"
else
    i=0
    while [ $i -lt 90 ] && { [ -z "$(sta)" ] || [ "$(wpa_cli -p $P -i "$(sta)" status 2>/dev/null | sed -n 's/^wpa_state=//p')" != COMPLETED ]; }; do sleep 1; i=$((i + 1)); done
    s2=$(sta)
    if [ "$s2" != "$s" ] || [ "$(ifx "$s2")" != "$x0" ]; then rb=yes; else rb=no; fi
    s=$s2
    v=$(flag "$s")
    log "  uplink after ${i} s: $(state); STA rebuilt: $rb; flag on it: ${v:-unread}"
    res="no roam to $T with the flag set; STA rebuilt: $rb; flag after: ${v:-unread}"
fi

s=$(sta)
r=$("$D" "$s" "SETROAMINTRABAND 0" 2>&1)
v=$(flag "$s")
log "SETROAMINTRABAND 0 on $s => '$r'; read back ${v:-unread}"
since "$T0" "ROAM_TRIGGER|ROAM_SCAN|ROAM_RESULT|_AP  |AUTH RX\]|REASSOC\]|Roam with|disconnect .*reason|Connecting to|csa_reason|Deauth|DISASSOC|intra band|gl-repeater.*(disconnected|connecting|connected to|disable|switch|multi_down)" | sed 's/^/    driver: /' >> "$OUT"
log "end: $(state); flag ${v:-unread}; result: $res"
touch "$DONE"
[ "$v" = 0 ] || exit 4
