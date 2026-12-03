#!/bin/sh
# Desk roam test: host-forced roams of the STA between two BSSIDs of the
# uplink network through the running supplicant (scan, then wpa_cli roam),
# for N rounds, recording what the supplicant and cfg80211 report after each.
# Appends to /tmp/roamtest.log. Run detached so a channel switch of the APs
# cannot cut it off:
#   start-stop-daemon -S -b -m -p /tmp/roamtest.pid -x /bin/sh -- \
#       /root/diag/roam-desk.sh <bssid-a> <bssid-b> [rounds] [wait-s]
A=$1
Z=$2
N=${3:-2}
W=${4:-15}
P=/data/vendor/wifi/wpa_supplicant
OUT=/tmp/roamtest.log
s=$(iw dev | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
log() { echo "$(date +%T) $*" >> "$OUT"; }
state() {
    log "  wpa: $(wpa_cli -p $P -i "$s" status | grep -E '^(wpa_state|bssid|freq)=' | tr '\n' ' ')"
    log "  iw:  $(iw dev "$s" link | grep -E 'Connected|Not connected|freq|signal' | tr -s '\t\n' '  ')"
}
log "start: STA $s, $N rounds between $A and $Z"
state
r=1
while [ "$r" -le "$N" ]; do
    for b in "$Z" "$A"; do
        wpa_cli -p $P -i "$s" scan > /dev/null
        sleep 6
        log "round $r: roam to $b: $(wpa_cli -p $P -i "$s" roam "$b")"
        sleep "$W"
        state
    done
    r=$((r + 1))
done
log "done"
