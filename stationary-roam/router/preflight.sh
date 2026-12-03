#!/bin/sh
# Read-only facts for the stationary-roam change. Changes nothing.
. /root/stationary-roam-20261203/lib.sh

echo "== payload"
(cd "$B" && sha256sum -c payload.sha256 2>&1)

echo "== gl-repeater modules"
for n in repeater.lua repeater-vendor.lua; do
    live=$(sum "$GLDIR/$n")
    s="other ($live)"
    [ "$live" = "$(want "v1/$n")" ] && s="fixes 2-4"
    [ "$live" = "$(want "v2/$n")" ] && s="fixes 2-5"
    echo "$n: $s"
done

echo "== ini"
echo "state: $(sh "$B/ini-set.sh" state)"
grep -nE '^(FastRoamEnabled|DisableFwTriggerRoamingByDefault|roam_triggers|gper_roam_enabled|rssi_weightage)=' "$INI"
[ -e "$INI_DATA" ] && echo "WARNING: $INI_DATA exists"

echo "== uci"
echo "inactive_check_cnt=[$(uci -q get repeater.@main[0].inactive_check_cnt)]"

echo "== boot hook and boot order"
ls -la "$HOOK" "$HOOK_LINK" 2>&1 | cut -c1-120
ls /etc/rc.d | grep -E '^S(0[0-9]|1[0-5])' | tr '\n' ' '
echo

echo "== supplicant"
grep " /usr/sbin/wpa_supplicant " /proc/mounts | cut -c1-70
for f in "$ROAM/wpa_supplicant" "$ROAM/upstream/wpa_supplicant" "$ROAM/qcacld/wpa_supplicant" /usr/sbin/wpa_supplicant; do
    echo "$(sum "$f" | cut -c1-16) $f"
done
echo "STA $(uci -q get wireless.sta.ifname) runs: $(sta_exe)"

echo "== now"
echo "AP interfaces: $(ap_count) ($(iw dev | awk '/Interface/ {i = $2} /type AP/ {printf "%s ", i}'))"
echo "gl-repeater pid: $(repeater_pid)"
if uplink_ok; then echo "uplink: ok"; else echo "uplink: NOT ok"; fi

echo "== space (KiB free)"
for d in /root /etc /usr/local/lib/lua/5.4/gl; do
    echo "$d $(df -k "$d" | awk 'END {print $(NF - 2)}')"
done

echo "== tools"
for t in timeout start-stop-daemon logger iw uci logread; do
    if command -v "$t" >/dev/null 2>&1; then echo "$t ok"; else echo "$t MISSING"; fi
done
