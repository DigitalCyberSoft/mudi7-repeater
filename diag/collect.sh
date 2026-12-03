#!/bin/sh
# Router side, after a roam test or walk: print the roam-test log, the probe's
# state changes and failure count, the supplicant's roam lines, the driver's
# and gl-repeater's roam lines, and the cfg80211/kprobe trace, all from FROM
# (HH:MM:SS, today) on. Waits up to 240 s for roam-desk.sh to finish if it
# is running. usage: FROM=HH:MM:SS sh /root/diag/collect.sh
FROM=${FROM:?}
i=0
while [ -f /tmp/roamtest.pid ] && kill -0 "$(cat /tmp/roamtest.pid)" 2>/dev/null &&
    ! grep -q " done$" /tmp/roamtest.log 2>/dev/null && [ $i -lt 240 ]; do
    sleep 5
    i=$((i + 5))
done
echo "== roamtest"; cat /tmp/roamtest.log
echo "== probe since $FROM (changes; signal ignored)"
awk -v f="$FROM" '$1 >= f' /tmp/probe.log | sed -E 's/ gw=[0-9.]+//' |
    awk '{k = $0; sub(/^[0-9:]+ /, "", k); sub(/ -?[0-9]+\]$/, "]", k); if (k != p) {print; p = k}}'
echo "== probe failures since $FROM: $(awk -v f="$FROM" '$1 >= f && / ping=fail/' /tmp/probe.log | wc -l) of $(awk -v f="$FROM" '$1 >= f' /tmp/probe.log | wc -l) samples"
s=$(iw dev | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
e0=$(date -d "$(date +%F) $FROM" +%s)
echo "== supplicant ($s) since $FROM"
awk -v e="$e0" -F': ' '{split($1, t, "."); if (t[1] + 0 >= e) print}' /data/vendor/wifi/wpa_supplicant-$s.log |
    grep -E "Ignore retransmitted|SAE authentication transaction|Ignore disconnect|CTRL-EVENT-(CONNECTED|DISCONNECTED)|nl80211: (Roam|Disconnect|Connect) event|Drv Event (46|47|48)|Not connected: request|MLME connect failed|External auth|roam\+auth|Pending roam|No roam event|Explicitly disconnecting|Request association with|Post-roam|link check" |
    grep -viE "psk|passphrase|password" |
    awk '{split($1, t, "."); printf "%s.%s %s\n", strftime("%H:%M:%S", t[1]), substr(t[2], 1, 3), substr($0, index($0, " ") + 1)}' | cut -c1-170
echo "== kernel (OSIF, roam, WARN) and gl-repeater since $FROM"
grep "^$(date '+%a %b %e') " /etc/sys_log | awk -v f="$FROM" '$4 >= f' |
    grep -E "OSIF\].*(Roam|Connect|disconnect)|ROAM_RESULT|__cfg80211|WARNING|cm_fw_roam_ser_cb|tx_timeout|gl-repeater.*(connected|disconnected|connecting)|lim_tear_down" |
    sed -E 's/^[A-Z][a-z]{2} [A-Z][a-z]{2} +[0-9]+ ([0-9:]+) [0-9]{4} /\1 /; s/kernel: \[[ 0-9.]+\]\[ *[TC]?[0-9]+\] //; s/\[[a-z_]+\]\[0x[0-9a-f]+\]\[[0-9:.]+\] //' | cut -c1-175
echo "== cfg80211 trace since $FROM"
read -r ep up < /tmp/trace-epoch
T=/sys/kernel/debug/tracing
awk -v e="$ep" -v u="$up" '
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
    }' $T/trace $T/trace |
    awk -v f="$FROM" '$1 >= f' | grep -v "netdev:wlan[01](" | cut -c1-190
