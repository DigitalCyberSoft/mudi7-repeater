#!/bin/sh
# Run router/setband.sh against stubs of iw, wpa_cli, hostapd_cli and logger
# and a sandbox syslog (paths via the UB_* variables). The wpa_cli stub plays
# the driver: with "ok" it applies SET setband to the 6 GHz channels of the
# iw phy stub and logs "set band bitmap: N" as reg_set_band does; with
# "ignore" it answers OK and changes nothing (the supplicant ignores the
# driver's result, ctrl_iface.c:332). When a shell is a BusyBox symlink, the
# script's awk, sed, grep, cut, tee, tr and date are BusyBox's too, as on the
# router.
# usage: setband-test.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/bb"
fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }

cat > "$T/bin/iw" <<'EOF'
#!/bin/sh
S=$UB_STUB
case "$1" in
    dev) [ -s "$S/sta" ] && printf 'phy#1\n\tInterface %s\n\t\ttype managed\n' "$(cat "$S/sta")"
         printf '\tInterface wlan1\n\t\ttype AP\n\tInterface wlan0\n\t\ttype AP\n' ;;
    phy) off=; [ "$(cat "$S/band")" = 3 ] && off=1
         printf 'Wiphy phy1\n\tBand 1:\n\t\tFrequencies:\n'
         printf '\t\t\t* 2412 MHz [1] (20.0 dBm)\n\t\t\t* 2484 MHz [14] (disabled)\n'
         printf '\tBand 2:\n\t\tFrequencies:\n'
         printf '\t\t\t* 5180 MHz [36] (23.0 dBm)\n\t\t\t* 5805 MHz [161] (23.0 dBm)\n\t\t\t* 5845 MHz [169] (disabled)\n'
         printf '\tBand 4:\n\t\tFrequencies:\n'
         for f in 5955:1 6135:37; do
             if [ -n "$off" ]; then printf '\t\t\t* %s MHz [%s] (disabled)\n' "${f%:*}" "${f#*:}"
             else printf '\t\t\t* %s MHz [%s] (23.0 dBm)\n' "${f%:*}" "${f#*:}"; fi
         done
         printf '\t\t\t* 7115 MHz [233] (disabled)\n'
         printf '\tSupported interface modes:\n\t\t * managed\n\t\t * AP\n' ;;
esac
EOF
cat > "$T/bin/wpa_cli" <<'EOF'
#!/bin/sh
S=$UB_STUB
while [ $# -gt 0 ]; do case "$1" in -p|-i) shift 2 ;; *) break ;; esac; done
case "$1" in
    status) printf 'bssid=02:00:00:00:00:03\nfreq=%s\nssid=net\nwpa_state=COMPLETED\n' "$(cat "$S/freq")" ;;
    SET) echo "SET $2 $3" >> "$S/calls"
         if [ "$(cat "$S/driver")" = ok ]; then
             case "$3" in 2G,5G) b=3 ;; 2G,5G,6G) b=7 ;; *) b= ;; esac
             if [ -n "$b" ]; then
                 echo "$b" > "$S/band"
                 echo "$(date '+%a %b %e %T %Y') kern.info kernel: [ 1.0][T1] [wpa_su][0x1f][$(date +%T).000] wlan: [1:I:REG] reg_set_band: set band bitmap: $b" >> "$S/syslog"
             fi
         fi
         echo OK ;;
esac
EOF
cat > "$T/bin/hostapd_cli" <<'EOF'
#!/bin/sh
case "$*" in *wlan0*) echo freq=2462 ;; *wlan1*) echo freq=2462 ;; esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
chmod 755 "$T/bin/"*

fresh() { # $1 driver ok|ignore, $2 uplink freq, $3 STA name ('' for none)
    rm -rf "$T/st"
    mkdir -p "$T/st"
    echo "$1" > "$T/st/driver"
    echo "$2" > "$T/st/freq"
    printf '%s' "$3" > "$T/st/sta"
    echo 7 > "$T/st/band"
    : > "$T/st/calls"
    : > "$T/st/syslog"
    : > "$T/st/log"
}
run() {
    PATH=$T/bb:$T/bin:$PATH UB_STUB=$T/st UB_SYSLOG=$T/st/syslog UB_LOG=$T/st/log UB_WAIT=0 \
        $SH "$H/router/setband.sh" "$@" > "$T/out" 2>&1
}
calls() { tr '\n' '|' < "$T/st/calls"; }

for SH in "$@"; do
    rm -f "$T/bb/"*
    case "$(readlink -f "$SH")" in
        */busybox) for a in awk sed grep cut tee tr date; do ln -s "$(readlink -f "$SH")" "$T/bb/$a"; done ;;
    esac

    fresh ok 5805 wlan4
    run state; rc=$?
    check "state: 6ghz on, counts from iw phy" eval '[ $rc -eq 0 ] && [ "$(sed -n 1p "$T/out")" = "6ghz on" ] && grep -q "2.4 GHz 1/2, 5 GHz 2/3, 6 GHz 2/3 enabled" "$T/out"'
    run apply; rc=$?
    check "apply: exit 0, one SET setband 2G,5G" eval '[ $rc -eq 0 ] && [ "$(calls)" = "SET setband 2G,5G|" ]'
    check "apply: the driver line is logged" grep -q "driver: .*set band bitmap: 3" "$T/st/log"
    check "apply: before and after snapshots" eval 'grep -q "before: uplink wlan4 COMPLETED 02:00:00:00:00:03 5805; APs wlan0 2462 wlan1 2462" "$T/st/log" && grep -q "after: .*6 GHz 0/3 enabled" "$T/st/log"'
    run state
    check "state after apply: 6ghz off" [ "$(sed -n 1p "$T/out")" = "6ghz off" ]
    run apply; rc=$?
    check "apply again: exit 0, already off, nothing sent" eval '[ $rc -eq 0 ] && grep -q "already off" "$T/out" && [ "$(calls)" = "SET setband 2G,5G|" ]'
    run restore; rc=$?
    check "restore: exit 0, 2G,5G,6G then AUTO" eval '[ $rc -eq 0 ] && [ "$(calls)" = "SET setband 2G,5G|SET setband 2G,5G,6G|SET setband AUTO|" ]'
    run state
    check "state after restore: 6ghz on" [ "$(sed -n 1p "$T/out")" = "6ghz on" ]
    run restore; rc=$?
    check "restore again: exit 0, already on, nothing sent" eval '[ $rc -eq 0 ] && grep -q "already on" "$T/out" && [ "$(grep -c . "$T/st/calls")" -eq 3 ]'

    fresh ignore 5805 wlan4
    run apply; rc=$?
    check "driver ignores it: apply exit 1, FAILED, still on" eval '[ $rc -eq 1 ] && grep -q "apply: FAILED" "$T/out" && grep -q "driver: no line" "$T/out" && [ "$(cat "$T/st/band")" = 7 ]'

    fresh ok 6135 wlan4
    run apply; rc=$?
    check "uplink on 6 GHz: apply refused, nothing sent" eval '[ $rc -eq 1 ] && grep -q "6135 MHz (6 GHz)" "$T/out" && [ ! -s "$T/st/calls" ] && [ "$(cat "$T/st/band")" = 7 ]'

    fresh ok 5805 ''
    run apply; rc=$?
    check "no uplink interface: apply refused, nothing sent" eval '[ $rc -eq 1 ] && grep -q "no uplink interface" "$T/out" && [ ! -s "$T/st/calls" ]'

    fresh ok 5805 wlan4
    echo 3 > "$T/st/band"
    echo ignore > "$T/st/driver"
    run restore; rc=$?
    check "driver ignores it: restore exit 1, FAILED" eval '[ $rc -eq 1 ] && grep -q "restore: FAILED" "$T/out"'

    run bogus; rc=$?
    check "unknown command: usage, exit 2" eval '[ $rc -eq 2 ] && grep -q usage "$T/out"'
done
exit "$fails"
