#!/bin/sh
# Run roam24-test.sh against stubs (iw, wpa_cli, hostapd_cli, ping, logger,
# sleep and the driver command; state in files), one scenario per run:
#   refuse: the target refuses, the driver drops the uplink and gl-repeater
#           rebuilds the STA on the start AP (as at 22:55 on 2026-12-03);
#   ok:     the roam completes and pings pass on the target;
#   dead:   the roam completes, pings fail, and after the third ping the
#           link is back on the start AP (as at 22:43:56 on 2026-12-03);
#   rebuild: as dead, but gl-repeater rebuilds the STA under the same name
#           (new ifindex, as at 20:02:27 on 2026-12-03);
#   clock:  as ok, with rounds of 2 s: the hold must follow the clock (the
#           23:13 run counted 3 s a round and held 29 s, not 45);
#   notarget, not5g: preconditions fail, nothing may be changed.
# Checks the result line, the exit code, the driver commands sent and that
# the dead-man stays quiet after a finished run.
# usage: roam24-test-check.sh SHELL...   exit: failures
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
st=$R24T_ST
sta=$(cat "$st/sta")
if [ "$#" -eq 1 ]; then
    printf 'phy#0\n\tInterface wlan0\n\t\ttype AP\n\tInterface %s\n\t\ttype managed\n' "$sta"
    exit 0
fi
[ "$2" = "$sta" ] || exit 237
b=$(cat "$st/bssid")
case "$3" in
link)
    if [ "$b" = none ]; then echo "Not connected."; exit 0; fi
    printf 'Connected to %s (on %s)\n\tfreq: %s\n\tsignal: -40 dBm\n' "$b" "$sta" "$(cat "$st/freq")" ;;
station)
    [ "$b" = none ] || printf 'Station %s (on %s)\n\ttx retries:\t3\n\ttx failed:\t1\n\ttx bitrate:\t86.6 MBit/s\n' "$b" "$sta" ;;
esac
EOF
stub wpa_cli <<'EOF'
#!/bin/sh
st=$R24T_ST
[ "$4" = "$(cat "$st/sta")" ] || exit 1
b=$(cat "$st/bssid")
case "$5" in
status)
    if [ "$b" = none ]; then echo wpa_state=SCANNING
    else printf 'bssid=%s\nfreq=%s\nwpa_state=COMPLETED\n' "$b" "$(cat "$st/freq")"; fi ;;
scan_results) cat "$st/scan" ;;
*) echo OK ;;
esac
EOF
stub hostapd_cli <<'EOF'
#!/bin/sh
case "$4" in wlan0) echo freq=2437 ;; wlan1) echo freq=5805 ;; *) exit 1 ;; esac
EOF
# ping -c 1 -W 1 -I IF GW; in "dead" the link moves to the start AP after
# the target's third ping
stub ping <<'EOF'
#!/bin/sh
st=$R24T_ST
[ "$6" = "$(cat "$st/sta")" ] || exit 2
b=$(cat "$st/bssid")
rc=1
case " $(cat "$st/pingok") " in *" $b "*) rc=0 ;; esac
if [ "$b" = "$(cat "$st/target")" ]; then
    n=$(($(cat "$st/n") + 1))
    echo "$n" > "$st/n"
    d=$(cat "$st/dropafter")
    if [ "$d" -gt 0 ] && [ "$n" -ge "$d" ]; then
        cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"
        [ "$(cat "$st/rebuild")" = y ] && echo 12 > "$st/sys/wlan3/ifindex"
    fi
fi
exit $rc
EOF
stub drvcmd <<'EOF'
#!/bin/sh
st=$R24T_ST
echo "$1 $2" >> "$st/calls"
set -- $2
if [ "$(cat "$st/scenario")" = refuse ]; then
    if [ "$2" = "$(cat "$st/target")" ]; then
        echo wlan4 > "$st/sta"; cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"
        rm -r "$st/sys/wlan3"; mkdir "$st/sys/wlan4"; echo 11 > "$st/sys/wlan4/ifindex"
    fi
else
    echo "$2" > "$st/bssid"
    if [ "$2" = "$(cat "$st/target")" ]; then echo 2412 > "$st/freq"; else echo 5805 > "$st/freq"; fi
fi
echo "$1 $2 $3"
EOF
stub logger <<'EOF'
#!/bin/sh
exit 0
EOF
# a fake clock for date +%s: each call advances it by the scenario's step
stub date <<'EOF'
#!/bin/sh
if [ "$1" = +%s ]; then
    c=$(cat "$R24T_ST/clock")
    echo $((c + $(cat "$R24T_ST/step"))) > "$R24T_ST/clock"
    echo "$c"
    exit 0
fi
exec /usr/bin/date "$@"
EOF
# the dead-man's 240 s become 2 s; every other sleep returns at once
stub sleep <<'EOF'
#!/bin/sh
[ "$1" = 240 ] && exec /usr/bin/sleep 2
exit 0
EOF

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # $1 scenario, $2 start bssid, $3 start freq, $4 target in the scan (y/n)
    R=$(mktemp -d -p "$W")
    st=$R/st
    mkdir -p "$st/sys/wlan3"
    echo 10 > "$st/sys/wlan3/ifindex"
    echo n > "$st/rebuild"
    echo 1000 > "$st/clock"
    echo 3 > "$st/step"
    echo "$1" > "$st/scenario"
    echo wlan3 > "$st/sta"
    echo "$2" > "$st/bssid"
    echo "$3" > "$st/freq"
    echo "$B0" > "$st/b0"
    echo "$T" > "$st/target"
    echo 0 > "$st/n"
    echo 0 > "$st/dropafter"
    echo "$B0 $T" > "$st/pingok"
    : > "$st/calls"
    : > "$R/syslog"
    printf 'bssid / frequency / signal level / flags / ssid\n%s\t5805\t-37\t[WPA2-SAE-CCMP][ESS]\tWPA3-Net\n' "$B0" > "$st/scan"
    [ "$4" = y ] && printf '%s\t2412\t-70\t[WPA2-SAE-CCMP][ESS]\tWPA3-Net\n' "$T" >> "$st/scan"
    echo "22:54:00 wlan3 gw=192.168.0.1 ping=ok wpa=[COMPLETED $2 $3] iw=[$2 $3 -37]" > "$R/probe"
}
run() {
    PATH=$W/bin:$PATH R24T_ST=$R/st R24_DRV=$W/bin/drvcmd R24_LOG=$R/log R24_SYSLOG=$R/syslog \
        R24_PROBE=$R/probe R24_DONE=$R/done R24_SYSNET=$R/st/sys $SH "$H/roam24-test.sh" "$T" 1 45 > "$R/out" 2>&1
    rc=$?
}
result() { sed -n 's/.* result: //p' "$R/log"; }
calls() { tr '\n' '|' < "$R/st/calls"; }
quiet() { # after the dead-man's 2 s: no dead-man line, its marker removed
    /usr/bin/sleep 3
    ! grep -q dead-man "$R/log" && [ -z "$(ls "$R" | grep '^done\.')" ]
}

for SH in "$@"; do
    fresh refuse "$B0" 5805 y
    run
    check "refuse: exit 3" [ "$rc" -eq 3 ]
    check "refuse: result says no roam" [ "$(result)" = "no roam: the link did not reach $T" ]
    check "refuse: no hold logged" eval '! grep -q " s: ping " "$R/log"'
    check "refuse: one roam command, none back" [ "$(calls)" = "wlan3 FASTREASSOC $T 1|" ]
    check "refuse: the rebuilt uplink followed" grep -q "uplink back by itself after 0 s: wlan4 link $B0 5805" "$R/log"
    check "refuse: dead-man quiet" quiet

    fresh ok "$B0" 5805 y
    run
    check "ok: exit 0" [ "$rc" -eq 0 ]
    check "ok: 15 pings on the target" [ "$(result)" = "roamed to $T; hold 45 s: 15 gateway pings ok on it, 0 failed, 0 checks with the link elsewhere" ]
    check "ok: roamed back to the start AP" eval '[ "$(calls)" = "wlan3 FASTREASSOC $T 1|wlan3 FASTREASSOC $B0 161|" ] && grep -q "back after 0 s: wlan3 link $B0 5805" "$R/log"'
    check "ok: dead-man quiet" quiet

    fresh dead "$B0" 5805 y
    echo 3 > "$R/st/dropafter"
    echo "$B0" > "$R/st/pingok"
    run
    check "dead: exit 0" [ "$rc" -eq 0 ]
    check "dead: 2 failed on the target, the rest elsewhere" [ "$(result)" = "roamed to $T; hold 45 s: 0 gateway pings ok on it, 2 failed, 13 checks with the link elsewhere" ]
    check "dead: no roam back sent, uplink followed" eval '[ "$(calls)" = "wlan3 FASTREASSOC $T 1|" ] && grep -q "uplink back by itself after 0 s: wlan3 link $B0" "$R/log"'
    check "dead: dead-man quiet" quiet

    fresh rebuild "$B0" 5805 y
    echo 3 > "$R/st/dropafter"
    echo "$B0" > "$R/st/pingok"
    echo y > "$R/st/rebuild"
    run
    check "rebuild: exit 0" [ "$rc" -eq 0 ]
    check "rebuild: hold stops at the rebuild" [ "$(result)" = "roamed to $T; hold 9 s: 0 gateway pings ok on it, 2 failed, 1 checks with the link elsewhere; STA rebuilt during the hold" ]
    check "rebuild: no roam back sent, uplink followed" eval '[ "$(calls)" = "wlan3 FASTREASSOC $T 1|" ] && grep -q "uplink back by itself after 0 s: wlan3 link $B0" "$R/log"'
    check "rebuild: dead-man quiet" quiet

    fresh clock "$B0" 5805 y
    echo 2 > "$R/st/step"
    run
    check "clock: 2 s rounds fill the 45 s hold (23 pings, 46 s)" [ "$(result)" = "roamed to $T; hold 46 s: 23 gateway pings ok on it, 0 failed, 0 checks with the link elsewhere" ]
    check "clock: dead-man quiet" quiet

    fresh notarget "$B0" 5805 n
    run
    check "notarget: exit 1, nothing sent" eval '[ "$rc" -eq 1 ] && [ -z "$(calls)" ] && grep -q "not in the latest scan; nothing changed" "$R/log"'

    fresh not5g 02:00:00:0b:00:04 2437 y
    run
    check "not5g: exit 1, nothing sent" eval '[ "$rc" -eq 1 ] && [ -z "$(calls)" ] && grep -q "needs the uplink COMPLETED on 5 GHz" "$R/log"'
done
exit $fails
