#!/bin/sh
# Stop tracing, save the trace with local wall-clock times to $1
# (default /tmp/cfg80211-trace.log), disable the events again and remove the
# kprobes trace-on.sh added.
set -e
T=/sys/kernel/debug/tracing
OUT=${1:-/tmp/cfg80211-trace.log}
echo 0 > $T/tracing_on
read -r epoch up < /tmp/trace-epoch
# trace stamps are seconds since boot (same clock as /proc/uptime); the
# "mudi-epoch" marker from trace-on.sh gives the offset to wall-clock time
awk -v e="$epoch" -v u="$up" '
    FNR == NR {
        if (!off && /mudi-epoch [0-9]+/ && match($0, / [0-9]+\.[0-9]+: /)) {
            s = substr($0, RSTART + 1, RLENGTH - 3) + 0
            n = split($0, f, " ")
            off = f[n] - s
        }
        next
    }
    /^#/ {next}
    match($0, / [0-9]+\.[0-9]+: /) {
        s = substr($0, RSTART + 1, RLENGTH - 3) + 0
        w = off ? s + off : e + (s - u)
        printf "%s.%03d %s\n", strftime("%H:%M:%S", int(w)), (w - int(w)) * 1000, substr($0, RSTART + RLENGTH)
    }' $T/trace $T/trace > "$OUT"
for f in $T/events/cfg80211/*/enable; do echo 0 > "$f"; done
if [ -d $T/events/mudi ]; then
    echo 0 > $T/events/mudi/enable
    for e in $T/events/mudi/*/; do
        echo "-:mudi/$(basename "$e")" >> $T/kprobe_events
    done
fi
echo "trace-off: $(wc -l < "$OUT") events in $OUT"
