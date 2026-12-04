#!/bin/sh
# Laptop side: stop the probe and the trace on the Mudi, then copy its Wi-Fi
# debug logs (/data/vendor/wifi/*.log*), the probe, trace and roam-test logs
# and the gate24 service's log (../gate24, running since 2026-12-04)
# to ~/mudi7/router-logs/<date-time>.tar.gz as one gzip stream (nothing is
# staged on the router). The archive must hold every listed file, each at
# least as large as listed (hostapd and the supplicant keep appending).
# Prints the archive path. Clearing is router-side: clear-logs.sh.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
SSH=$H/../tools/mudi-ssh.sh
D=$H/../router-logs
mkdir -p "$D"
A=$D/$(date +%Y%m%d-%H%M%S).tar.gz

"$SSH" 'if start-stop-daemon -K -q -p /tmp/probe.pid; then echo "probe stopped"; else echo "probe was not running"; fi
    rm -f /tmp/probe.pid
    if [ "$(cat /sys/kernel/debug/tracing/tracing_on)" = 1 ] && [ -f /tmp/trace-epoch ]; then
        sh /root/diag/trace-off.sh
    fi' >&2
# the router's list of what it sends: size and name
"$SSH" 'cd / && ls -l data/vendor/wifi/*.log* tmp/probe.log tmp/roamtest.log tmp/cfg80211-trace.log tmp/trigger-watch.log tmp/roam-profile-test*.log tmp/ft-trial.log tmp/gate24.log tmp/roam24-test.log* tmp/intraband-test.log 2>/dev/null' |
    awk '{print $5, $NF}' | sort -k2 > "$A.want"
files=$(awk '{print $2}' "$A.want" | tr '\n' ' ')
"$SSH" "cd / && tar -cf - $files | gzip -c" > "$A"
tar -tvzf "$A" | awk '{print $3, $NF}' | sort -k2 > "$A.got"
if ! awk 'NR == FNR {want[$2] = $1; next} {got[$2] = $1}
        END {
            for (f in want) if (!(f in got) || got[f] + 0 < want[f] + 0) { print "missing or short: " f; bad = 1 }
            for (f in got) if (!(f in want)) { print "unexpected: " f; bad = 1 }
            exit bad
        }' "$A.want" "$A.got" >&2; then
    echo "archive-logs: $A does not hold the router's files" >&2
    exit 1
fi
echo "archive-logs: $(wc -l < "$A.got") files, $(du -k "$A" | cut -f1) KiB compressed" >&2
rm -f "$A.want" "$A.got"
echo "$A"
