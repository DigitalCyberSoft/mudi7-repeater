#!/bin/sh
# Run throughput-test.sh against stubs (iw, wpa_cli, curl, logger, sleep and
# the driver command; state in files):
#   ok:      both downloads measured, the roam back sent, the force file
#            removed; the rates come from curl's numbers and the counter;
#   refused: the roam to 2.4 GHz does not happen: no 2.4 GHz download,
#            exit 3, the force file removed;
#   kicked:  the AP drops the link during the 2.4 GHz download: exit 3;
#   403:     the endpoint refuses: a failure (exit 5), not a measurement,
#            and no roam;
#   moved, 5 GHz target: the channel comes from the latest scan, and a
#            target not on 2.4 GHz is refused;
#   nog24, notarget: preconditions fail, nothing may be changed.
# usage: throughput-test-check.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
B0=02:00:00:0b:00:01
T=02:00:00:0b:00:03
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"
stub() { cat > "$W/bin/$1"; chmod 755 "$W/bin/$1"; }

stub iw <<'EOF'
#!/bin/sh
st=$TPT_ST
if [ "$#" -eq 1 ]; then
    printf 'phy#0\n\tInterface wlan0\n\t\ttype AP\n\tInterface wlan4\n\t\ttype managed\n'
    exit 0
fi
printf 'Connected to %s (on wlan4)\n\tfreq: %s\n\tsignal: %s dBm\n' "$(cat "$st/bssid")" "$(cat "$st/freq")" "$(cat "$st/sig")"
EOF
stub wpa_cli <<'EOF'
#!/bin/sh
st=$TPT_ST
case "$5" in
status) printf 'bssid=%s\nfreq=%s\nwpa_state=COMPLETED\n' "$(cat "$st/bssid")" "$(cat "$st/freq")" ;;
scan_results) cat "$st/scan" ;;
*) echo OK ;;
esac
EOF
# curl: 25 MB per request, 0.5 s each on 5 GHz (400 Mbit/s) and 5 s each
# on 2.4 GHz (40 Mbit/s); the counter and the clock move with it; "403"
# refuses every request as the endpoint did for 100 MB on 2026-12-04
stub curl <<'EOF'
#!/bin/sh
st=$TPT_ST
echo "curl $*" >> "$st/calls"
if [ "$(cat "$st/mode")" = 403 ]; then printf '1 403'; exit 0; fi
if [ "$(cat "$st/freq")" = 2412 ]; then d=5; else d=0.5; fi
echo $(($(cat "$st/rx") + 25000000)) > "$st/rx"
awk -v d="$d" '{printf "%.2f 0.00\n", $1 + d}' "$st/uptime" > "$st/uptime.new" && mv "$st/uptime.new" "$st/uptime"
[ "$(cat "$st/mode")" = kicked ] && [ "$(cat "$st/freq")" = 2412 ] && { cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"; echo -39 > "$st/sig"; }
printf '25000000 200'
EOF
stub drvcmd <<'EOF'
#!/bin/sh
st=$TPT_ST
echo "$1 $2" >> "$st/calls"
set -- $2
case "$1" in
GETROAMINTRABAND) [ -f "$st/force" ] && echo "GETROAMINTRABAND 0" || echo "GETROAMINTRABAND 1" ;;
FASTREASSOC)
    if [ "$2" = "$(cat "$st/b0")" ]; then echo "$2" > "$st/bssid"; echo 5805 > "$st/freq"; echo -39 > "$st/sig"
    elif [ "$(cat "$st/mode")" != refused ]; then echo "$2" > "$st/bssid"; echo 2412 > "$st/freq"; echo -75 > "$st/sig"; fi
    echo "$1 $2 $3" ;;
esac
EOF
stub logger <<'EOF'
#!/bin/sh
exit 0
EOF
stub sleep <<'EOF'
#!/bin/sh
[ "$1" = 120 ] && exec /usr/bin/sleep 2
exit 0
EOF

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # $1 mode, $2 target in the scan (y/n), $3 gate24 log (y/n), [$4 its MHz]
    R=$(mktemp -d -p "$W")
    st=$R/st
    mkdir -p "$st/sys/wlan4/statistics"
    echo "$1" > "$st/mode"
    echo "$B0" > "$st/b0"
    echo "$B0" > "$st/bssid"
    echo 5805 > "$st/freq"
    echo -39 > "$st/sig"
    echo 0 > "$st/rx"
    ln -s "$st/rx" "$st/sys/wlan4/statistics/rx_bytes"
    echo "1000.00 0.00" > "$st/uptime"
    : > "$st/calls"
    printf 'bssid / frequency / signal level / flags / ssid\n%s\t5805\t-39\t[ESS]\tWPA3-Net\n' "$B0" > "$st/scan"
    [ "$2" = y ] && printf '%s\t%s\t-74\t[ESS]\tWPA3-Net\n' "$T" "${4:-2412}" >> "$st/scan"
    : > "$R/g24log"
    [ "$3" = y ] && echo "2026-12-04 09:40:00 status: wlan4 $B0 5805 MHz -39 dBm; motion still; load ok; flag 1" > "$R/g24log"
}
run() {
    env PATH="$W/bin:$PATH" TPT_ST="$R/st" TP_DRV="$W/bin/drvcmd" TP_LOG="$R/log" TP_FORCE="$R/st/force" \
        TP_G24LOG="$R/g24log" TP_SYSNET="$R/st/sys" TP_UPTIME="$R/st/uptime" TP_DONE="$R/done" \
        $SH "$H/throughput-test.sh" "$T" 1 > "$R/out" 2>&1
    rc=$?
}
result() { sed -n 's/.* result: //p' "$R/log"; }
quiet() { /usr/bin/sleep 3; ! grep -q dead-man "$R/log" && [ -z "$(ls "$R" | grep '^done\.')" ]; }

for SH in "$@"; do
    fresh ok y y
    run
    check "ok: exit 0, both rates from curl and the counter" eval '[ "$rc" -eq 0 ] && [ "$(result)" = "5 GHz: curl 400.0 Mbit/s (275.0 MB in 5.5 s), rx_bytes 400.0 Mbit/s; 2.4 GHz: curl 40.0 Mbit/s (50.0 MB in 10.0 s), rx_bytes 40.0 Mbit/s" ]'
    check "ok: 25 MB requests bound to the uplink interface, repeated for the time" [ "$(grep -c -- "curl -s -o /dev/null --interface wlan4 .*bytes=25000000" "$R/st/calls")" -eq 13 ]
    check "ok: roamed back, force file removed" eval 'grep -q "wlan4 FASTREASSOC $B0 161" "$R/st/calls" && [ ! -e "$R/st/force" ] && [ "$(cat "$R/st/bssid")" = "$B0" ]'
    check "ok: dead-man quiet" quiet

    fresh ok y y 2437
    run
    check "moved: the roam goes to the channel of the latest scan (6)" grep -q "wlan4 FASTREASSOC $T 6" "$R/st/calls"

    fresh ok y y 5240
    run
    check "target on 5 GHz: exit 1, nothing sent" eval '[ "$rc" -eq 1 ] && [ ! -s "$R/st/calls" ]'

    fresh refused y y
    run
    check "refused: exit 3, only the 5 GHz downloads, force file removed" eval '[ "$rc" -eq 3 ] && [ "$(grep -c "^curl " "$R/st/calls")" -eq 11 ] && [ ! -e "$R/st/force" ] && grep -q "2.4 GHz: not measured" "$R/log"'

    fresh kicked y y
    run
    check "kicked: exit 3, noted" eval '[ "$rc" -eq 3 ] && grep -q "the link left $T during it" "$R/log" && [ ! -e "$R/st/force" ]'

    fresh 403 y y
    run
    check "403: exit 5, failed not measured, no roam, no force file" eval '[ "$rc" -eq 5 ] && grep -q "result: 5 GHz: FAILED: http 403, 1 bytes; 2.4 GHz: not attempted" "$R/log" && ! grep -q FASTREASSOC "$R/st/calls" && [ ! -e "$R/st/force" ]'

    fresh ok y n
    run
    check "no gate24 log: exit 1, nothing sent" eval '[ "$rc" -eq 1 ] && [ ! -s "$R/st/calls" ]'

    fresh ok n y
    run
    check "target not in the scan: exit 1, nothing sent" eval '[ "$rc" -eq 1 ] && [ ! -s "$R/st/calls" ] && [ ! -e "$R/st/force" ]'
done
exit $fails
