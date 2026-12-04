#!/bin/sh
# Move one of the Mudi's APs (default wlan1, the 5 GHz AP on radio wifi1) to
# the uplink's 5 GHz channel with a channel switch announcement
# (hostapd_cli chan_switch, 80 MHz). For the AP the driver leaves on 2.4 GHz
# after an uplink roam to 6 GHz (../ap-6g/README.md, "Channel rules").
# Refuses unless the AP is ENABLED on another frequency and the uplink is
# COMPLETED on a non-DFS 5 GHz channel of an 80 MHz block (36-48, 149-161).
# If hostapd does not report the AP ENABLED within 20 s of the switch, it
# restarts the AP (wifi multi_up); a dead-man does the same after 120 s if
# this run has not finished. Appends to $LOG and syslog (tag ap-switch-back),
# with the driver's lines about the switch.
# usage: ap-switch-back.sh [ap-ifname radio]   exit: 0 switched, 1 not
AP=${1:-wlan1}
RADIO=${2:-wifi1}
LOG=${ASB_LOG:-/tmp/ap-switch-back.log}
SYSLOG=${ASB_SYSLOG:-/etc/sys_log}
WIFI=${ASB_WIFI:-/sbin/wifi}
H=/data/vendor/wifi/hostapd
P=/data/vendor/wifi/wpa_supplicant
DONE=/tmp/ap-switch-back.done.$$
log() { echo "$(date '+%F %T') $*" >> "$LOG"; logger -t ap-switch-back "$*"; }
hst() { hostapd_cli -p $H -i "$AP" status 2>/dev/null | sed -n "s/^$1=//p"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
wst() { s=$(sta); [ -n "$s" ] && wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }

f=$(wst freq)
log "start: $AP $(hst state) freq $(hst freq), uplink $(sta) $(wst wpa_state) freq $f"
[ "$(hst state)" = ENABLED ] || { log "$AP is not ENABLED; nothing changed"; exit 1; }
[ "$(wst wpa_state)" = COMPLETED ] || { log "the uplink is not COMPLETED; nothing changed"; exit 1; }
case "$f" in
    5180|5200|5220|5240) base=36 ;;
    5745|5765|5785|5805) base=149 ;;
    *) log "uplink freq '$f' is not a non-DFS 5 GHz channel in an 80 MHz block; nothing changed"; exit 1 ;;
esac
[ "$(hst freq)" = "$f" ] && { log "$AP is already on $f; nothing changed"; exit 1; }
ch=$(((f - 5000) / 5))
cf1=$((5000 + 5 * (base + 6)))
if [ $(((ch - base) / 4 % 2)) -eq 0 ]; then sec=1; else sec=-1; fi

( sleep 120; [ -e "$DONE" ] || { log "dead-man: run $$ not finished"
  [ "$(hst state)" = ENABLED ] || { "$WIFI" multi_up "$RADIO" "$AP" > /dev/null 2>&1; log "dead-man: restarted $AP"; }; }
  rm -f "$DONE" ) &

T0=$(date +%T)
args="5 $f sec_channel_offset=$sec center_freq1=$cf1 bandwidth=80 ht vht he eht"
r=$(hostapd_cli -p $H -i "$AP" chan_switch $args 2>&1)
log "chan_switch $args: $r"
i=0
while [ "$i" -lt 20 ]; do
    sleep 2
    i=$((i + 2))
    [ "$(hst state)" = ENABLED ] && [ "$(hst freq)" = "$f" ] && break
done
st=$(hst state)
nf=$(hst freq)
if [ "$st" = ENABLED ] && [ "$nf" = "$f" ]; then
    log "switched: $AP ENABLED on $nf after ${i} s"
    rc=0
elif [ "$st" = ENABLED ]; then
    log "not switched: $AP ENABLED on $nf"
    rc=1
else
    log "$AP state '$st' after the switch; restarting it"
    "$WIFI" multi_up "$RADIO" "$AP" > /dev/null 2>&1
    j=0
    while [ "$j" -lt 30 ] && [ "$(hst state)" != ENABLED ]; do sleep 2; j=$((j + 2)); done
    log "after the restart: $AP $(hst state) freq $(hst freq)"
    rc=1
fi
grep "^$(date '+%a %b %e') " "$SYSLOG" 2>/dev/null | awk -v t="$T0" '$4 >= t' |
    grep -E "hdd_softap_set_channel_change|SAP set channel|channel switch|CSA|$AP:" | cut -c1-220 >> "$LOG"
touch "$DONE"
exit $rc
