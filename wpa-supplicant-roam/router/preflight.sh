#!/bin/sh
# Read-only checks before deploy.sh: prints the facts the trial depends on.
# Changes nothing; Wi-Fi secrets are masked. The dry run executes the new
# binary against a non-existent interface (it stops at driver init).
B=/root/wpa-roam-20261202
T=/usr/sbin/wpa_supplicant
sta=$(uci -q get wireless.sta.ifname)
conf=/data/vendor/wifi/wpa_supplicant-$sta.conf

echo "== $T"
sha256sum "$T"
ls -l "$T"
grep " $T " /proc/mounts || echo "not bind-mounted"
opkg list-installed 2>/dev/null | grep -i supplicant
echo "== /etc/init.d/wpa-supplicant_qcacld.init"
cat /etc/init.d/wpa-supplicant_qcacld.init
echo "== /etc/capabilities/wpa_supplicant.json"
cat /etc/capabilities/wpa_supplicant.json
echo "== ciphercaps (GL's generator reads /sys/class/net/<radio>/ciphercaps)"
ls /sys/class/net/*/ciphercaps 2>/dev/null || echo "none"
echo "== uci wireless.sta (secrets masked)"
uci show wireless.sta | sed -E "s/(\.(key|key[1-4]|sae_password|password|priv_key_pwd)=).*/\1'***'/"
echo "== STA supplicant ($sta; procd's pid file holds ujail's pid)"
for p in $(pidof wpa_supplicant); do
    tr '\0' ' ' < "/proc/$p/cmdline" | grep -q -- "-i$sta " || continue
    echo "pid=$p exe=$(readlink "/proc/$p/exe")"
    tr '\0' ' ' < "/proc/$p/cmdline"
    echo
done
echo "== live config $conf (secret lines removed)"
grep -vE '^\s*(psk|sae_password|password|wep_key[0-3]|private_key_passwd)=' "$conf"
echo "== upstream dry run on the live config"
"$B/wpa_supplicant.upstream" -v | head -1
"$B/wpa_supplicant.upstream" -d -c "$conf" -i wpa-roam-chk -D nl80211 2>&1 |
    grep -E 'Priority group|Failed to read or parse|^Line [0-9]+:|Failed to initialize driver|Failed to add interface'
echo "== space"
df -k /usr/lib /data 2>/dev/null
echo "== tools"
for t in timeout logger start-stop-daemon readlink; do
    printf '%s: %s\n' "$t" "$(command -v "$t" || echo MISSING)"
done
echo "== other files naming $T"
grep -rlF "$T" /etc /lib /usr/sbin /usr/bin /usr/lib/lua /usr/local/lib 2>/dev/null | grep -vx "$T" | head -20
echo "== firmware roaming ini"
grep -H DisableFwTriggerRoamingByDefault /etc/misc/wifi/WCNSS_qcom_cfg.ini /data/vendor/wifi/WCNSS_qcom_cfg.ini 2>/dev/null
echo "== supplicant debug logs"
ls -l /data/vendor/wifi/*.log 2>/dev/null
