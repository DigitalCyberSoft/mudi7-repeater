#!/bin/sh
# Mudi 7 wlan driver fix: started by /etc/init.d/wlan-fix on the trial boot.
# Healthy within LIMIT seconds (wlan module live, an AP interface, the STA
# associated): mode "on". Otherwise mode "off" and reboot, so the next boot
# loads the stock wlan.ko. Exits quietly if the mode is changed meanwhile.
D=${WF_D:-/usr/lib/wlan-fix}
LIMIT=${WF_LIMIT:-420}
MODULES=${WF_MODULES:-/proc/modules}

note() {
    echo "$(cut -d' ' -f1 /proc/uptime) check: $*" >> "$D/boot.log"
    logger -t wlan-fix "check: $*"
}

healthy() {
    grep -q "^wlan " "$MODULES" || return 1
    iw dev 2>/dev/null | grep -q "type AP" || return 1
    s=$(iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
    [ -n "$s" ] && iw dev "$s" link 2>/dev/null | grep -q "^Connected to"
}

i=0
while [ "$i" -lt "$LIMIT" ]; do
    sleep 10
    i=$((i + 10))
    [ "$(cat "$D/mode" 2>/dev/null)" = trial-booted ] || exit 0
    if healthy; then
        echo on > "$D/mode" && sync
        note "Wi-Fi up ${i} s after S09 on the patched wlan.ko; mode on"
        exit 0
    fi
done
note "Wi-Fi not up ${LIMIT} s after S09; mode off, rebooting into the stock wlan.ko"
echo off > "$D/mode" && sync
reboot
