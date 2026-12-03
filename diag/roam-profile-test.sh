#!/bin/sh
# Desk test for the adaptive-roaming "moving" profile (2026-12-03): does the
# firmware act on SETROAMTRIGGER and SETROAMSCANPERIOD changed at runtime?
#   1. require the supplicant to be COMPLETED on a 5 GHz AP; up to 3 scans
#      for the strongest other 5 GHz AP of the same network between -55 and
#      -72 dBm (nothing is changed if there is none);
#   2. SETROAMDELTA 50, so no AP qualifies as a roam candidate, and roam to it;
#   3. phase A, 40 s: SETROAMTRIGGER -50 (the driver accepts -100 to -50),
#      rescan interval unchanged (0);
#   4. phase B, 30 s: SETROAMSCANPERIOD 5;
#   5. restore the original trigger, interval and margin, roam back.
# Roams go through the firmware (driver command FASTREASSOC, a roam invoke),
# not through the supplicant: on 2026-12-03 16:24:02 a supplicant roam to a
# 2.4 GHz AP was refused by the driver ("policy_mgr_allow_concurrency:
# disallow connection:16") and left the supplicant DISCONNECTED while the
# driver stayed connected. A FASTREASSOC to the current AP resynced it. Only
# 5 GHz targets: the channel number FASTREASSOC takes is ambiguous for 6 GHz.
# A dead-man restores and roams back after 240 s if this run has not
# finished. Appends to /tmp/roam-profile-test.log and syslog (tag
# roam-profile-test); the firmware's ROAM_TRIGGER/ROAM_SCAN/ROAM_RESULT lines
# are in /etc/sys_log.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/roam-profile-test.pid -x /bin/sh -- /root/diag/roam-profile-test.sh
P=/data/vendor/wifi/wpa_supplicant
D=/root/diag/qcacld-drvcmd
OUT=/tmp/roam-profile-test.log
DONE=/tmp/roam-profile-test.done.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t roam-profile-test "$*"; }
drv() {
    if r=$("$D" "$s" "$1" 2>&1); then log "drv $1 => $r"; return 0; fi
    log "drv $1 FAILED: $r"
    return 1
}
get() { "$D" "$s" "$1" 2>/dev/null | awk '{print $2}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /signal:/ {g = $2} END {print b, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status | sed -n "s/^$1=//p"; }
# 5 GHz channel number of a frequency in MHz, empty outside 5150-5895
chan5() { [ "$1" -ge 5150 ] 2>/dev/null && [ "$1" -le 5895 ] && echo $(($1 / 5 - 1000)); }
reassoc() {
    drv "FASTREASSOC $1 $2" || return 1
    i=0
    while [ "$i" -lt 10 ]; do
        sleep 1
        i=$((i + 1))
        [ "$(bssid)" = "$1" ] && [ "$(wst wpa_state)" = COMPLETED ] && break
    done
    log "  after ${i}s: link $(link), supplicant $(wst wpa_state) $(wst bssid)"
    [ "$(bssid)" = "$1" ] && [ "$(wst wpa_state)" = COMPLETED ]
}
observe() {
    i=0
    while [ "$i" -lt "$1" ]; do
        sleep 5
        log "  link: $(link), supplicant $(wst wpa_state)"
        i=$((i + 1))
    done
}
restore() {
    rc=0
    drv "SETROAMSCANPERIOD $PER0" || rc=1
    drv "SETROAMTRIGGER $TRG0" || rc=1
    drv "SETROAMDELTA $DEL0" || rc=1
    log "values now: trigger $(get GETROAMTRIGGER) interval $(get GETROAMSCANPERIOD) margin $(get GETROAMDELTA)"
    if [ "$(bssid)" != "$B0" ] || [ "$(wst wpa_state)" != COMPLETED ]; then
        log "roam back to $B0 (channel $C0)"
        reassoc "$B0" "$C0" || rc=1
    fi
    log "link: $(link), supplicant $(wst wpa_state) $(wst bssid)"
    return $rc
}

s=$(iw dev | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
B0=$(bssid)
log "start: STA ${s:-none}, link $(link), supplicant $(wst wpa_state) $(wst bssid) $(wst freq)"
ssid=$(wst ssid)
C0=$(chan5 "$(wst freq)")
if [ -z "$B0" ] || [ "$B0" = none ] || [ "$(wst wpa_state)" != COMPLETED ] ||
    [ "$(wst bssid)" != "$B0" ] || [ -z "$ssid" ] || [ -z "$C0" ]; then
    log "needs the supplicant COMPLETED on the driver's 5 GHz AP; nothing changed"
    exit 1
fi
TRG0=$(get GETROAMTRIGGER)
PER0=$(get GETROAMSCANPERIOD)
DEL0=$(get GETROAMDELTA)
for v in "$TRG0" "$PER0" "$DEL0"; do
    case "$v" in
        ''|*[!0-9-]*) log "could not read trigger/interval/margin ($TRG0/$PER0/$DEL0); nothing changed"; exit 1 ;;
    esac
done
log "original: trigger $TRG0 interval $PER0 margin $DEL0"

tgt=
n=0
while [ -z "$tgt" ] && [ "$n" -lt 3 ]; do
    n=$((n + 1))
    wpa_cli -p $P -i "$s" scan > /dev/null
    sleep 6
    wpa_cli -p $P -i "$s" scan_results |
        awk -F'\t' -v c="$ssid" -v n="$n" 'NR > 1 && $5 == c {print "  scan " n ": seen", $1, $2, $3}' >> "$OUT"
    pick=$(wpa_cli -p $P -i "$s" scan_results |
        awk -F'\t' -v c="$ssid" -v cur="$B0" 'NR > 1 && $5 == c && $1 != cur && $2 >= 5150 && $2 <= 5895 && $3 <= -55 && $3 >= -72 {print $3, $1, $2}' |
        sort -n -r | head -n 1)
    tgt=$(echo "$pick" | awk '{print $2}')
    tch=$(chan5 "$(echo "$pick" | awk '{print $3}')")
done
if [ -z "$tgt" ] || [ -z "$tch" ]; then
    log "no other 5 GHz AP of the network between -55 and -72 dBm in $n scans; nothing changed"
    exit 1
fi

( sleep 240; [ -e "$DONE" ] || { log "dead-man: run $$ not finished, restoring"; restore; }; rm -f "$DONE" ) &

ok=0
if drv "SETROAMDELTA 50"; then
    log "roam to $tgt (channel $tch)"
    reassoc "$tgt" "$tch" && ok=1
fi
if [ "$ok" -ne 1 ]; then
    log "not on $tgt; restoring"
    restore
    touch "$DONE"
    exit 1
fi

log "phase A: trigger -50, rescan interval $PER0, 40 s"
drv "SETROAMTRIGGER -50"
observe 8
log "phase B: rescan interval 5 s, 30 s"
drv "SETROAMSCANPERIOD 5"
observe 6

log "restore"
if restore; then
    touch "$DONE"
    log "done"
    exit 0
fi
touch "$DONE"
log "done, restore incomplete"
exit 1
