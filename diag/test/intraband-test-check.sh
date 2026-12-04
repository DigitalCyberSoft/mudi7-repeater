#!/bin/sh
# Run intraband-test.sh against stubs (iw, wpa_cli, hostapd_cli, ping,
# logger, sleep and the driver command; state in files), one scenario per
# run:
#   refuse:  with the flag set the forced roam fails, the driver drops the
#            uplink and gl-repeater rebuilds it (as at 22:55 on 2026-12-03);
#            the flag survives the rebuild;
#   reset:   as refuse, but the rebuild resets the flag;
#   samename: as refuse, rebuilt under the same name (new ifindex, as at
#            20:02:27 on 2026-12-03);
#   silent:  the forced roam fails and the link stays as it was;
#   through: the forced roam happens anyway; the flag must be cleared
#            before the roam back;
#   noset:   the driver ignores the set (nothing may be tested);
#   stuck:   the driver ignores the clear at the end (exit 4);
#   flag1, not5g, notarget: preconditions fail, nothing may be changed.
# Checks the result line, the exit code, the driver commands sent and that
# the dead-man stays quiet after a finished run.
# usage: intraband-test-check.sh SHELL...   exit: failures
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
st=$IBT_ST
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
esac
EOF
stub wpa_cli <<'EOF'
#!/bin/sh
st=$IBT_ST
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
case "$4" in wlan0) echo freq=2412 ;; wlan1) echo freq=5805 ;; *) exit 1 ;; esac
EOF
stub ping <<'EOF'
#!/bin/sh
st=$IBT_ST
[ "$6" = "$(cat "$st/sta")" ] || exit 2
case " $(cat "$st/pingok") " in *" $(cat "$st/bssid") "*) exit 0 ;; esac
exit 1
EOF
# the driver: the flag is device-level, so it is kept across STA rebuilds
# unless the scenario says otherwise
stub drvcmd <<'EOF'
#!/bin/sh
st=$IBT_ST
echo "$1 $2" >> "$st/calls"
if [ "$1" != "$(cat "$st/sta")" ]; then echo "qcacld-drvcmd: ioctl: No such device" >&2; exit 1; fi
sc=$(cat "$st/scenario")
set -- $2
case "$1" in
GETROAMINTRABAND) echo "GETROAMINTRABAND $(cat "$st/flag")" ;;
SETROAMINTRABAND)
    case "$sc" in
    noset) ;;
    stuck) [ "$2" = 0 ] || echo "$2" > "$st/flag" ;;
    *) echo "$2" > "$st/flag" ;;
    esac
    echo "$1 $2" ;;
FASTREASSOC)
    if [ "$2" = "$(cat "$st/target")" ]; then
        case "$sc" in
        through) echo "$2" > "$st/bssid"; echo 2412 > "$st/freq" ;;
        silent) ;;
        samename) cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"; echo 12 > "$st/sys/wlan3/ifindex" ;;
        *)
            echo wlan4 > "$st/sta"; cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"
            rm -r "$st/sys/wlan3"; mkdir "$st/sys/wlan4"; echo 11 > "$st/sys/wlan4/ifindex"
            [ "$sc" = reset ] && echo 0 > "$st/flag" ;;
        esac
    else
        echo "$2" > "$st/bssid"; echo 5805 > "$st/freq"
    fi
    echo "$1 $2 $3" ;;
esac
EOF
stub logger <<'EOF'
#!/bin/sh
exit 0
EOF
# the dead-man's 200 s become 2 s; every other sleep returns at once
stub sleep <<'EOF'
#!/bin/sh
[ "$1" = 200 ] && exec /usr/bin/sleep 2
exit 0
EOF

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # $1 scenario, $2 start freq, $3 target in the scan (y/n), $4 start flag
    R=$(mktemp -d -p "$W")
    st=$R/st
    mkdir -p "$st/sys/wlan3"
    echo 10 > "$st/sys/wlan3/ifindex"
    echo "$1" > "$st/scenario"
    echo wlan3 > "$st/sta"
    echo "$B0" > "$st/bssid"
    echo "$2" > "$st/freq"
    echo "$B0" > "$st/b0"
    echo "$T" > "$st/target"
    echo "$4" > "$st/flag"
    echo "$B0 $T" > "$st/pingok"
    : > "$st/calls"
    : > "$R/syslog"
    printf 'bssid / frequency / signal level / flags / ssid\n%s\t5805\t-37\t[WPA2-SAE-CCMP][ESS]\tWPA3-Net\n' "$B0" > "$st/scan"
    [ "$3" = y ] && printf '%s\t2412\t-75\t[WPA2-SAE-CCMP][ESS]\tWPA3-Net\n' "$T" >> "$st/scan"
    echo "23:33:37 wlan3 gw=192.168.0.1 ping=ok wpa=[COMPLETED $B0 $2] iw=[$B0 $2 -39]" > "$R/probe"
}
run() {
    PATH=$W/bin:$PATH IBT_ST=$R/st IB_DRV=$W/bin/drvcmd IB_LOG=$R/log IB_SYSLOG=$R/syslog \
        IB_PROBE=$R/probe IB_DONE=$R/done IB_SYSNET=$R/st/sys $SH "$H/intraband-test.sh" "$T" 1 > "$R/out" 2>&1
    rc=$?
}
result() { sed -n 's/.* result: //p' "$R/log"; }
calls() { tr '\n' '|' < "$R/st/calls"; }
quiet() { # after the dead-man's 2 s: no dead-man line, its marker removed
    /usr/bin/sleep 3
    ! grep -q dead-man "$R/log" && [ -z "$(ls "$R" | grep '^done\.')" ]
}
G=GETROAMINTRABAND
S=SETROAMINTRABAND

for SH in "$@"; do
    fresh refuse 5805 y 0
    run
    check "refuse: exit 0" [ "$rc" -eq 0 ]
    check "refuse: no roam, rebuilt, flag kept" [ "$(result)" = "no roam to $T with the flag set; STA rebuilt: yes; flag after: 1" ]
    check "refuse: commands" [ "$(calls)" = "wlan3 $G|wlan3 $S 1|wlan3 $G|wlan3 FASTREASSOC $T 1|wlan4 $G|wlan4 $S 0|wlan4 $G|" ]
    check "refuse: flag 0 at the end" [ "$(cat "$R/st/flag")" = 0 ]
    check "refuse: dead-man quiet" quiet

    fresh reset 5805 y 0
    run
    check "reset: the rebuild cleared the flag" [ "$(result)" = "no roam to $T with the flag set; STA rebuilt: yes; flag after: 0" ]

    fresh samename 5805 y 0
    run
    check "samename: the rebuild is seen" [ "$(result)" = "no roam to $T with the flag set; STA rebuilt: yes; flag after: 1" ]

    fresh silent 5805 y 0
    run
    check "silent: no roam, no rebuild" eval '[ "$rc" -eq 0 ] && [ "$(result)" = "no roam to $T with the flag set; STA rebuilt: no; flag after: 1" ]'
    check "silent: flag 0 at the end" [ "$(cat "$R/st/flag")" = 0 ]

    fresh through 5805 y 0
    run
    check "through: exit 0, result" eval '[ "$rc" -eq 0 ] && [ "$(result)" = "roamed to $T with the flag set: it does not stop a forced roam" ]'
    check "through: flag cleared before the roam back" [ "$(calls)" = "wlan3 $G|wlan3 $S 1|wlan3 $G|wlan3 FASTREASSOC $T 1|wlan3 $S 0|wlan3 $G|wlan3 FASTREASSOC $B0 161|wlan3 $S 0|wlan3 $G|" ]
    check "through: back on the start AP" grep -q "back after 0 s: wlan3 link $B0 5805" "$R/log"
    check "through: dead-man quiet" quiet

    fresh noset 5805 y 0
    run
    check "noset: exit 5, no roam sent" eval '[ "$rc" -eq 5 ] && ! grep -q FASTREASSOC "$R/st/calls" && grep -q "the flag did not take" "$R/log"'

    fresh stuck 5805 y 0
    run
    check "stuck: exit 4, flag still 1" eval '[ "$rc" -eq 4 ] && [ "$(cat "$R/st/flag")" = 1 ] && grep -q "end: .* flag 1; result:" "$R/log"'

    fresh flag1 5805 y 1
    run
    check "flag1: exit 1, only read" eval '[ "$rc" -eq 1 ] && [ "$(calls)" = "wlan3 $G|" ]'

    fresh not5g 2412 y 0
    run
    check "not5g: exit 1, only read" eval '[ "$rc" -eq 1 ] && [ "$(calls)" = "wlan3 $G|" ]'

    fresh notarget 5805 n 0
    run
    check "notarget: exit 1, only read" eval '[ "$rc" -eq 1 ] && [ "$(calls)" = "wlan3 $G|" ] && grep -q "not in the latest scan; nothing changed" "$R/log"'
done
exit $fails
