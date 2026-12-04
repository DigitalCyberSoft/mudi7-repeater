#!/bin/sh
# Router side, for a walk with a runtime roam trigger: set SETROAMTRIGGER to
# $1 (dBm, -100 to -50), then every 10 s log the time, the STA, the driver's
# trigger (GETROAMTRIGGER), the BSSID and the signal to /tmp/trigger-watch.log,
# so the walk shows whether a roam, reconnect or STA rebuild resets it. After
# $2 hours (default 3) it puts back the trigger it found at the start if the
# STA still has $1, and exits. It never re-applies $1 after a change.
# Start detached:
#   start-stop-daemon -S -b -m -p /tmp/trigger-watch.pid -x /bin/sh -- /root/diag/trigger-watch.sh -70 3
# Stop early: start-stop-daemon -K -p /tmp/trigger-watch.pid, then
#   /root/diag/qcacld-drvcmd <sta> 'SETROAMTRIGGER -76'
D=/root/diag/qcacld-drvcmd
OUT=/tmp/trigger-watch.log
want=${1:-}
hours=${2:-3}
case "$want" in -[5-9][0-9]|-100) ;; *) echo "usage: $0 <-100..-50> [hours]" >&2; exit 2 ;; esac
case "$hours" in ''|*[!0-9]*) echo "trigger-watch: hours must be a whole number" >&2; exit 2 ;; esac
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t trigger-watch "$*"; }
sta() { iw dev | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
get() { [ -n "$1" ] && "$D" "$1" GETROAMTRIGGER 2>/dev/null | awk '{print $2}'; }
link() { iw dev "$1" link 2>/dev/null |
    awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /signal:/ {g = $2} END {print b, g}'; }

s=$(sta)
orig=$(get "$s")
case "$orig" in
    -[0-9]*) ;;
    *) log "cannot read the trigger on ${s:-no STA}; nothing changed"; exit 1 ;;
esac
if ! r=$("$D" "$s" "SETROAMTRIGGER $want" 2>&1); then
    log "SETROAMTRIGGER $want on $s failed: $r"
    exit 1
fi
log "start: STA $s, trigger $orig -> $(get "$s"); $(link "$s"); back to $orig after $hours h"
end=$(($(date +%s) + hours * 3600))
while [ "$(date +%s)" -lt "$end" ]; do
    s=$(sta)
    echo "$(date +%T) ${s:-none} trigger=$(get "$s") $(link "$s")" >> "$OUT"
    sleep 10
done
s=$(sta)
now=$(get "$s")
if [ "$now" = "$want" ] && "$D" "$s" "SETROAMTRIGGER $orig" > /dev/null 2>&1; then
    log "end: trigger on $s back to $(get "$s") (was $now)"
elif [ "$now" = "$want" ]; then
    log "end: putting $orig back on $s failed; trigger is $(get "$s")"
    exit 1
else
    log "end: trigger on ${s:-no STA} is ${now:-unreadable}, not $want; left alone"
fi
