#!/bin/sh
# Read-only facts for the climb-back change. Changes nothing.
C=/root/climb-back-20261203
SR_B=$C
. /root/stationary-roam-20261203/lib.sh

echo "== payload"
(cd "$C" && sha256sum -c payload.sha256 2>&1)

echo "== ini"
echo "state: $(sh "$C/triggers-set.sh" state)"
grep -nE '^(DisableFwTriggerRoamingByDefault|roam_triggers|gper_roam_enabled|rssi_weightage|gRoamScanHiRssi[A-Za-z]*)=' "$INI"
[ -e "$INI_DATA" ] && echo "WARNING: $INI_DATA exists"

echo "== supplicant"
echo "STA $(uci -q get wireless.sta.ifname) runs: $(sta_exe)"

echo "== now"
echo "AP interfaces: $(ap_count) ($(iw dev | awk '/Interface/ {i = $2} /type AP/ {printf "%s ", i}'))"
echo "gl-repeater pid: $(repeater_pid)"
if uplink_ok; then echo "uplink: ok"; else echo "uplink: NOT ok"; fi
for p in /tmp/stationary-roam-deadman.pid /tmp/climb-back-deadman.pid; do
    [ -f "$p" ] && kill -0 "$(cat "$p")" 2>/dev/null && echo "WARNING: a dead-man is running ($p)"
done
pgrep -x -f "/bin/sh /root/diag/[a-z0-9-]*test.sh" > /dev/null && echo "WARNING: a diag test is running"

echo "== tools"
for t in timeout start-stop-daemon logger iw uci logread wifi; do
    if command -v "$t" >/dev/null 2>&1; then echo "$t ok"; else echo "$t MISSING"; fi
done
