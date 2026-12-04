#!/bin/sh
# Desk test (2026-12-04): with gate24 holding SETROAMINTRABAND at 1 (still)
# or 0 (moving), which channels does the firmware's own low-signal roam scan,
# and which candidates does it consider? In the qcacld source the flag cuts
# the roam-scan channel lists to the uplink's band; a walk would show it,
# this shows it at the desk:
#   0. require the uplink COMPLETED on 5 GHz, gate24 running, the weak AP in
#      the latest scan (bss_flush 0, scan);
#   1. /tmp/gate24.force = <still|moving>; up to 5 s for the driver's flag to
#      read 1 or 0;
#   2. FASTREASSOC <weak-bssid> on the channel the latest scan shows (the
#      argument is only logged); up to 10 s for the link on it;
#   3. 5 signal samples, then SETROAMTRIGGER at the highest of them, so the
#      next dip crosses it and the firmware starts its own LOW RSSI roam;
#   4. up to WAIT s (default 60) for the link to leave the weak AP;
#   5. SETROAMTRIGGER back to its value before the run, FASTREASSOC back to
#      the start AP if the link is still on the weak one, the force file
#      removed (gate24 back to its detector);
#   6. the driver's ROAM_TRIGGER, ROAM_SCAN, candidate table and ROAM_RESULT
#      lines since step 2, and a result line: the flag, the 2.4 GHz channels
#      in the scan lists, the 2.4 GHz candidates.
# A dead-man restores the trigger, removes the force file and roams back
# after 150 s if this run has not finished. Logs to $OUT and syslog (tag
# gate-scan-test).
# usage: gate-scan-test.sh <weak-bssid> <weak-channel> <still|moving> [wait-s]
# exit: 0 when the firmware roamed on its own (the result line says what it
# scanned), 1 when the preconditions failed and nothing was changed, 3 when
# no roam came in WAIT s (no scan to read; the settings were restored), 4
# when the trigger could not be restored (set it by hand:
#   /root/diag/qcacld-drvcmd <sta> 'SETROAMTRIGGER <value>').
# Test: test/gate-scan-test-check.sh. Start detached:
#   start-stop-daemon -S -b -m -p /tmp/gate-scan-test.pid -x /bin/sh -- /root/diag/gate-scan-test.sh <bssid> <ch> <still|moving>
W=$1
WC=$2
MODE=$3
WAIT=${4:-60}
P=/data/vendor/wifi/wpa_supplicant
D=${GS_DRV:-/root/diag/qcacld-drvcmd}
OUT=${GS_LOG:-/tmp/gate-scan-test.log}
SYSLOG=${GS_SYSLOG:-/etc/sys_log}
FORCE=${GS_FORCE:-/tmp/gate24.force}
G24LOG=${GS_G24LOG:-/tmp/gate24.log}
DONE=${GS_DONE:-/tmp/gate-scan-test.done}.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t gate-scan-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
sig() { link | awk '{print $3}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
get() { "$D" "$s" "GET$1" 2>/dev/null | awk -v k="GET$1" '$1 == k {print $2}'; }
since() { # syslog lines since $1 (HH:MM:SS) matching $2, time-stamped
    grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$1" '$4 >= t' | grep -E "$2" |
        sed -E 's/^.{11}([0-9:]+) [0-9]+ [a-z]+\.[a-z]+ (kernel: \[[ 0-9.]+\]\[ *[A-Z]*[0-9]+\] )?(\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] )?(wlan: \[[0-9]+:[A-Z]:[A-Z_]+\] )?/\1 /' |
        cut -c1-170
}

usage() { echo "usage: $0 <weak-bssid> <weak-channel> <still|moving> [wait-s]" >&2; exit 2; }
case "$W" in ??:??:??:??:??:??) ;; *) usage ;; esac
case "$WC" in ''|*[!0-9]*) usage ;; esac
case "$MODE" in still) want=1 ;; moving) want=0 ;; *) usage ;; esac
s=$(sta)
B0=$(bssid)
f0=$(wst freq)
trig0=$(get ROAMTRIGGER)
log "start: weak AP $W channel $WC, gate24 forced $MODE (flag $want), wait $WAIT s; $s link $(link) $(wst wpa_state); trigger ${trig0:-unread}"
case "$f0" in
    5[0-9][0-9][0-9]) C0=$(((f0 - 5000) / 5)) ;;
    *) C0= ;;
esac
if [ -z "$s" ] || [ -z "$C0" ] || [ "$(wst wpa_state)" != COMPLETED ] || [ -z "$trig0" ] ||
    ! tail -n 5 "$G24LOG" 2>/dev/null | grep -q -E " status: | flag [01] on "; then
    log "needs the uplink COMPLETED on 5 GHz, the trigger readable and gate24 logging; nothing changed"
    exit 1
fi
wpa_cli -p $P -i "$s" bss_flush 0 > /dev/null
wpa_cli -p $P -i "$s" scan > /dev/null
sleep 8
seen=$(wpa_cli -p $P -i "$s" scan_results | awk -F'\t' -v t="$W" 'NR > 1 && $1 == t {print $2, $3}')
if [ -z "$seen" ]; then
    log "weak AP $W not in the latest scan; nothing changed"
    exit 1
fi
# the channel the AP is on now (2026-12-04 09:40: 0b:00:02 had moved from
# channel 36 to 149, and the roam forced on 36 found nothing and dropped the
# uplink)
wf=${seen%% *}
case "$wf" in
    5[0-9][0-9][0-9]) WC=$(((wf - 5000) / 5)) ;;
    2[0-9][0-9][0-9]) WC=$(((wf - 2407) / 5)) ;;
esac
log "weak AP in the latest scan (MHz dBm): $seen; channel $WC (argument $2)"

( sleep 150; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; trigger $trig0, force file removed, roam back on $s"
  "$D" "$s" "SETROAMTRIGGER $trig0" > /dev/null 2>&1; rm -f "$FORCE"
  [ "$(bssid)" = "$W" ] && "$D" "$s" "FASTREASSOC $B0 $C0" > /dev/null 2>&1; }; rm -f "$DONE" ) &

echo "$MODE" > "$FORCE"
i=0
while [ $i -lt 5 ] && [ "$(get ROAMINTRABAND)" != "$want" ]; do sleep 1; i=$((i + 1)); done
v=$(get ROAMINTRABAND)
log "force $MODE: flag ${v:-unread} after $i s"
# the flag change restarts the firmware's roaming; a forced roam in the same
# second failed with "Start handoff failed- internal error" (2026-12-04
# 09:56:20, throughput-test.sh)
sleep 3

T0=$(date +%T)
if r=$("$D" "$s" "FASTREASSOC $W $WC" 2>&1); then log "FASTREASSOC $W $WC => $r"; else log "FASTREASSOC FAILED: $r"; fi
i=0
while [ $i -lt 10 ] && [ "$(bssid)" != "$W" ]; do sleep 1; i=$((i + 1)); done
log "  after ${i} s: $s link $(link)"

roamed=no
if [ "$(bssid)" = "$W" ]; then
    # 5 usable samples in up to 15 s: right after a roam the driver reports
    # -1 and -8 dBm (09:43:54 on 2026-12-04, when this set "-1" and the
    # driver refused it)
    hi=
    n=0
    k=0
    while [ $n -lt 5 ] && [ $k -lt 15 ]; do
        g=$(sig)
        case "$g" in
            -[0-9]*) if [ "$g" -le -15 ]; then
                    [ -z "$hi" ] || [ "$g" -gt "$hi" ] && hi=$g
                    n=$((n + 1))
                fi ;;
        esac
        sleep 1
        k=$((k + 1))
    done
    if [ -n "$hi" ] && [ "$hi" -le -50 ]; then
        r=$("$D" "$s" "SETROAMTRIGGER $hi" 2>&1)
        log "  $n signal samples up to $hi dBm; SETROAMTRIGGER $hi => '$r'; read back $(get ROAMTRIGGER)"
    else
        log "  no usable sample for the trigger (${hi:-none}; the driver takes -100 to -50); it stays at $trig0"
    fi
    i=0
    while [ $i -lt "$WAIT" ] && [ "$(bssid)" = "$W" ]; do sleep 1; i=$((i + 1)); done
    if [ "$(bssid)" != "$W" ]; then roamed=yes; fi
    log "  after ${i} s: $s link $(link); roamed on its own: $roamed"
fi

s=$(sta)
"$D" "$s" "SETROAMTRIGGER $trig0" > /dev/null 2>&1
t=$(get ROAMTRIGGER)
log "SETROAMTRIGGER $trig0 on $s: read back ${t:-unread}"
if [ "$(bssid)" = "$W" ]; then
    if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "FASTREASSOC back $B0 $C0 => $r"; else log "FASTREASSOC back FAILED: $r"; fi
    i=0
    while [ $i -lt 15 ] && [ "$(bssid)" != "$B0" ]; do sleep 1; i=$((i + 1)); done
    log "  back after ${i} s: $s link $(link)"
fi
rm -f "$FORCE"

lines=$(since "$T0" "ROAM_TRIGGER|ROAM_SCAN|_AP  |ROAM_RESULT|AUTH RX\]|Roam with|disconnect .*reason|Connecting to")
echo "$lines" | sed 's/^/    driver: /' >> "$OUT"
# 2.4 GHz channels in the scan lists ({...} on ROAM_SCAN lines) and 2.4 GHz
# rows in the candidate tables
ch24=$(echo "$lines" | grep "ROAM_SCAN" | grep -o "{[^}]*}" | tr -d '{}' | tr ' ' '\n' | awk '$1 >= 2400 && $1 < 2500' | sort -u | tr '\n' ' ')
nscan=$(echo "$lines" | grep -c "ROAM_SCAN")
# the frequency is the field before the row type (P_AP, C_AP, R_AP); a total
# score can read 2462 too (22:02:25)
c24=$(echo "$lines" | awk '{for (k = 2; k <= NF; k++) if ($k ~ /^[A-Z]_AP$/ && $(k - 1) ~ /^24[0-9][0-9]$/) n++} END {print n + 0}')
res="flag ${v:-unread}; roamed on its own: $roamed; $nscan ROAM_SCAN lines, 2.4 GHz channels in them: ${ch24:-none}; 2.4 GHz candidate rows: $c24"
log "end: $s link $(link); result: $res"
touch "$DONE"
[ "$t" = "$trig0" ] || exit 4
[ "$roamed" = yes ] || exit 3
