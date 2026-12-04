#!/bin/sh
# Clear the Wi-Fi debug logs before a test walk, after archive-logs.sh on the
# laptop has copied them: truncate the supplicant and hostapd logs in
# /data/vendor/wifi in place (the daemons keep them open and append, so they
# continue at offset 0), delete their .back rotations, and delete the probe,
# trace and roam-test logs and the collectors' temporary files in /tmp. The
# gate24 log is truncated in place (the service appends to it).
# /etc/sys_log (GL's system log) is left alone.
set -eu
W=/data/vendor/wifi
for f in "$W"/*.log; do
    [ -f "$f" ] && : > "$f"
done
[ -f /tmp/gate24.log ] && : > /tmp/gate24.log
rm -f "$W"/*.log.back_* /tmp/probe.log /tmp/roamtest.log /tmp/cfg80211-trace.log \
    /tmp/trigger-watch.log /tmp/roam-profile-test*.log /tmp/ft-trial.log \
    /tmp/roam24-test.log* /tmp/intraband-test.log \
    /tmp/walk2-sup-*.txt /tmp/collect2.sh
echo "clear-logs: $(ls "$W"/*.log | wc -l) logs truncated in $W; $(du -sk "$W" | cut -f1) KiB left there"
