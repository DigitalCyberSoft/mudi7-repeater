#!/bin/sh
# Set DisableFwTriggerRoamingByDefault in the qcacld ini (live file and, if
# present, the QSDK backup that qcacld32.sh restores on rmmod).
# Usage: roam-set.sh 0|1     (0 = firmware-triggered roaming allowed)
# Edits in place (cat > file) so owner, mode and inode stay; refuses unless
# exactly one line changes.
v=$1
case "$v" in 0|1) ;; *) echo "usage: roam-set.sh 0|1" >&2; exit 2;; esac
rc=0
for f in /etc/misc/wifi/WCNSS_qcom_cfg.ini /data/vendor/wifi/WCNSS_qcom_cfg.ini; do
    [ -f "$f" ] || continue
    n=$(grep -c '^DisableFwTriggerRoamingByDefault=[01]$' "$f")
    if [ "$n" != 1 ]; then
        echo "roam-set: $f has $n DisableFwTriggerRoamingByDefault lines, expected 1" >&2
        rc=1
        continue
    fi
    grep -q "^DisableFwTriggerRoamingByDefault=$v\$" "$f" && continue
    tmp=/tmp/roam-set.$$
    sed "s/^DisableFwTriggerRoamingByDefault=[01]\$/DisableFwTriggerRoamingByDefault=$v/" "$f" > "$tmp"
    # BusyBox here has no diff: count differing lines, -1 if the length changed
    changed=$(awk 'NR == FNR { a[FNR] = $0; n = FNR; next }
                   { m = FNR; if (a[FNR] != $0) c++ }
                   END { print (n == m) ? c + 0 : -1 }' "$f" "$tmp")
    if [ "$changed" != 1 ]; then
        echo "roam-set: unexpected diff for $f ($changed lines)" >&2
        rm -f "$tmp"
        rc=1
        continue
    fi
    cat "$tmp" > "$f" && rm -f "$tmp" && sync || rc=1
    echo "roam-set: $f now DisableFwTriggerRoamingByDefault=$v"
done
exit $rc
