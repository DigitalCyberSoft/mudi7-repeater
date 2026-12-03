#!/bin/sh
# Stop loading the patched wlan.ko: mode "off", so the next boot loads the
# stock module. The running module stays until then; --reboot reboots now.
D=${WF_D:-/usr/lib/wlan-fix}
echo off > "$D/mode" && sync || { echo "revert: writing $D/mode failed" >&2; exit 1; }
logger -t wlan-fix "revert: mode off; the stock wlan.ko loads at the next boot"
echo "revert: mode off; the stock wlan.ko loads at the next boot"
if [ "${1:-}" = --reboot ]; then
    reboot
fi
