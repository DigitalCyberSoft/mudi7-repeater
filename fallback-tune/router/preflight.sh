#!/bin/sh
# Read-only checks before deploy.sh: the ini is the early-fallback file, no
# /data ini copy, the helpers are in place, the payload is intact. Prints the
# current radio state. Exit 0 if ready.
C=/root/fallback-tune-20261203
ok=0
chk() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; ok=1; fi; }
chk "ini is the early-fallback file" '[ "$(sh $C/tune-set.sh state)" = before ]'
chk "no /data ini copy" '[ ! -e /data/vendor/wifi/WCNSS_qcom_cfg.ini ]'
chk "stationary-roam lib.sh present" '[ -f /root/stationary-roam-20261203/lib.sh ]'
chk "uplink-band setband.sh present" '[ -f /root/uplink-band-20261203/setband.sh ]'
chk "payload matches payload.sha256" '(cd $C && sha256sum -c payload.sha256 >/dev/null 2>&1)'
echo "driver country_code=$(cat /sys/module/wlan/parameters/country_code 2>/dev/null)"
sh /root/uplink-band-20261203/setband.sh state
exit $ok
