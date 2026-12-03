#!/bin/sh
# Router side: turn the RG650V's GNSS on, poll for up to $1 seconds (default
# 300) every 15 s for a position (AT+QGPSLOC=2) and the satellites in view
# (AT+QGPSGNMEA="GSV"), stop early on a fix, then turn GNSS off again unless
# $2 is "keep". Appends to /tmp/gnss-test.log.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/gnss-test.pid -x /bin/sh -- /root/diag/gnss-test.sh [seconds] [keep]
LIMIT=${1:-300}
KEEP=${2:-}
OUT=/tmp/gnss-test.log
at() { atcmd "$1" 2>&1 | grep -v '^smd port' | grep -v '^$'; }
log() { echo "$(date +%T) $*" >> "$OUT"; }

log "start: $(at 'AT+QGPS?' | tr '\n' ' ')"
log "AT+QGPS=1: $(at 'AT+QGPS=1' | tr '\n' ' ')"
i=0
while [ $i -le "$LIMIT" ]; do
    loc=$(at 'AT+QGPSLOC=2' | tr '\n' ' ')
    log "+${i}s loc: $loc"
    at 'AT+QGPSGNMEA="GSV"' | sed "s/^/$(date +%T) +${i}s /" >> "$OUT"
    case "$loc" in *"+QGPSLOC:"*) log "fix after ${i}s"; break ;; esac
    sleep 15
    i=$((i + 15))
done
if [ "$KEEP" = keep ]; then
    log "GNSS left on: $(at 'AT+QGPS?' | tr '\n' ' ')"
else
    log "AT+QGPSEND: $(at 'AT+QGPSEND' | tr '\n' ' ')"
    log "end: $(at 'AT+QGPS?' | tr '\n' ' ')"
fi
log "done"
