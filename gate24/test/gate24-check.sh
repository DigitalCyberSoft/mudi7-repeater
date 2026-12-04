#!/bin/sh
# Run gate24.sh against stubs (iw, logger, date, sleep and the driver
# command), one scripted second per loop: each "sleep" advances a fake clock
# and applies the next line of a sample list (uplink interface, ifindex,
# BSSID, frequency, signal, byte count, force file, driver event).
# Scenarios: still at the desk; a walk (moving, then still again); a roam's
# signal step (no motion); a 2.4 GHz uplink (flag 0) and back; STA rebuilds
# under the same and a new name; a driver that loses the flag; a drop and
# reconnect; the force file; the load gate; a driver that ignores the set;
# TERM; no uplink interface. Then install.sh and uninstall.sh in a sandbox.
# Checks the flag commands sent, the log and the exit codes.
# usage: gate24-check.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
B0=02:00:00:0b:00:01
B1=02:00:00:0b:00:02
T=02:00:00:0b:00:03
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"
stub() { cat > "$W/bin/$1"; chmod 755 "$W/bin/$1"; }

stub iw <<'EOF'
#!/bin/sh
st=$G24T_ST
sta=$(cat "$st/sta")
if [ "$#" -eq 1 ]; then
    printf 'phy#0\n\tInterface wlan0\n\t\ttype AP\n'
    [ "$sta" = - ] || printf '\tInterface %s\n\t\ttype managed\n' "$sta"
    exit 0
fi
[ "$2" = "$sta" ] || exit 237
b=$(cat "$st/bssid")
if [ "$b" = none ]; then echo "Not connected."; exit 0; fi
printf 'Connected to %s (on %s)\n\tfreq: %s\n\tsignal: %s dBm\n' "$b" "$sta" "$(cat "$st/freq")" "$(cat "$st/sig")"
EOF
# the driver: the flag is device-level; "noset" ignores every set
stub drvcmd <<'EOF'
#!/bin/sh
st=$G24T_ST
echo "$1 $2" >> "$st/calls"
if [ "$1" != "$(cat "$st/sta")" ]; then echo "qcacld-drvcmd: ioctl: No such device" >&2; exit 1; fi
set -- $2
case "$1" in
GETROAMINTRABAND) echo "GETROAMINTRABAND $(cat "$st/flag")" ;;
SETROAMINTRABAND) [ "$(cat "$st/mode")" = noset ] || echo "$2" > "$st/flag"; echo "$1 $2" ;;
esac
EOF
stub logger <<'EOF'
#!/bin/sh
exit 0
EOF
# the router's awk is BusyBox's
printf '#!/bin/sh\nexec %s awk "$@"\n' "$H/../tools/bin/busybox" > "$W/bin/awk"
chmod 755 "$W/bin/awk"
stub date <<'EOF'
#!/bin/sh
[ "$1" = +%s ] && exec cat "$G24T_ST/clock"
exec /usr/bin/date "$@"
EOF
# one second: the clock and the next sample line
stub sleep <<'EOF'
#!/bin/sh
st=$G24T_ST
[ -f "$st/slow" ] && /usr/bin/sleep 0.2
echo $(($(cat "$st/clock") + 1)) > "$st/clock"
i=$(($(cat "$st/i") + 1))
echo "$i" > "$st/i"
line=$(sed -n "${i}p" "$st/samples")
[ -n "$line" ] && apply "$line"
exit 0
EOF
# apply a sample: sta ifindex bssid freq signal bytes force event
stub apply <<'EOF'
#!/bin/sh
st=$G24T_ST
set -- $1
echo "$1" > "$st/sta"
if [ "$1" != - ]; then
    mkdir -p "$st/sys/$1/statistics"
    echo "$2" > "$st/sys/$1/ifindex"
    echo "$6" > "$st/sys/$1/statistics/rx_bytes"
    echo 0 > "$st/sys/$1/statistics/tx_bytes"
fi
echo "$3" > "$st/bssid"
echo "$4" > "$st/freq"
echo "$5" > "$st/sig"
if [ "$7" = - ]; then rm -f "$st/force"; else echo "$7" > "$st/force"; fi
[ "$8" = reset ] && echo 0 > "$st/flag"
exit 0
EOF

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # $1 driver mode
    R=$(mktemp -d -p "$W")
    st=$R/st
    mkdir -p "$st/sys"
    echo 1000 > "$st/clock"
    echo 1 > "$st/i"
    echo 0 > "$st/flag"
    echo "$1" > "$st/mode"
    : > "$st/samples"
    : > "$st/calls"
}
# gen N sta ifindex bssid freq signal-pattern bytes/s force event: N lines;
# a signal pattern a/b alternates the two values each second
gen() {
    n=$1 s=$2 x=$3 b=$4 f=$5 p=$6 rate=$7 fo=$8 ev=$9
    k=0
    while [ $k -lt "$n" ]; do
        total=$(($(cat "$R/st/bytes" 2>/dev/null || echo 0) + rate))
        echo "$total" > "$R/st/bytes"
        case "$p" in
            */*) if [ $((k % 2)) = 0 ]; then g=${p%/*}; else g=${p#*/}; fi ;;
            *) g=$p ;;
        esac
        echo "$s $x $b $f $g $total $fo $ev" >> "$R/st/samples"
        ev=-
        k=$((k + 1))
    done
}
run() { # $1 extra env (NAME=value ...), loops = the sample count
    n=$(wc -l < "$R/st/samples")
    PATH=$W/bin:$PATH G24T_ST=$R/st apply "$(sed -n 1p "$R/st/samples")"
    env PATH="$W/bin:$PATH" G24T_ST="$R/st" G24_DRV="$W/bin/drvcmd" G24_LOG="$R/log" G24_RUN="$R/run" \
        G24_FORCE="$R/st/force" G24_SYSNET="$R/st/sys" G24_LOOPS="$n" G24_FLAGFILE="$R/flagfile" ${1:-} $SH "$H/router/gate24.sh" > "$R/out" 2>&1
    rc=$?
}
sets() { grep SETROAMINTRABAND "$R/st/calls" | tr '\n' '|'; }
S="SETROAMINTRABAND"

for SH in "$@"; do
    fresh ok
    gen 40 wlan3 10 $B0 5805 -39 0 - -
    run
    check "still: flag 1 once, 0 on exit, exit 0" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && [ "$rc" -eq 0 ]'
    check "still: GET read-backs and 30 s checks only" [ "$(grep -c GETROAMINTRABAND "$R/st/calls")" -eq 4 ]

    fresh ok
    gen 15 wlan3 10 $B0 5805 -39 0 - -
    gen 40 wlan3 10 $B0 5805 -50/-58 0 - -
    gen 200 wlan3 10 $B0 5805 -60 0 - -
    run
    check "walk: 1, 0 when moving, 1 when still, 0 on exit" [ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|wlan3 $S 1|wlan3 $S 0|" ]
    check "walk: moving and still logged" eval 'grep -q "moving: " "$R/log" && grep -q "still: sd 0.00 dB" "$R/log"'

    fresh ok
    gen 15 wlan3 10 $B0 5805 -39 0 - -
    gen 40 wlan3 10 $B0 5805 -50/-58 0 - -
    gen 200 wlan3 10 $B0 5805 -60/-65 0 - -
    run
    check "walk, then a 5 dB wobble (sd 2.5): stays moving" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|wlan3 $S 0|" ] && ! grep -q "still: " "$R/log"'

    fresh ok
    gen 30 wlan3 10 $B0 5805 -39 0 - -
    gen 60 wlan3 10 $B1 5745 -76 0 - -
    run
    check "roam step: no motion" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && ! grep -q "moving" "$R/log"'

    # the driver's readings right after a roam and after a reconnect
    # (2026-12-04 09:44:27: -1, -1, -8, then the real signal)
    fresh ok
    gen 30 wlan3 10 $B0 5805 -39 0 - -
    gen 2 wlan3 10 $B1 5745 -1 0 - -
    gen 1 wlan3 10 $B1 5745 -8 0 - -
    gen 60 wlan3 10 $B1 5745 -76 0 - -
    run
    check "bogus readings after a roam: no motion" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && ! grep -q "moving" "$R/log"'
    fresh ok
    gen 20 wlan3 10 $B0 5805 -39 0 - -
    gen 5 wlan3 10 none 0 0 0 - -
    gen 1 wlan3 10 $B0 5805 0 0 - -
    gen 1 wlan3 10 $B0 5805 -1 0 - -
    gen 1 wlan3 10 $B0 5805 -8 0 - -
    gen 30 wlan3 10 $B0 5805 -39 0 - -
    run
    check "bogus readings after a reconnect: no motion" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && ! grep -q "moving" "$R/log"'

    fresh ok
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    gen 20 wlan3 10 $T 2412 -75 0 - -
    gen 20 wlan3 10 $B0 5805 -39 0 - -
    run
    check "2.4 GHz: 0 there, 1 back on 5 GHz" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|wlan3 $S 1|wlan3 $S 0|" ] && grep -q "flag 0 on wlan3 (on 2.4 GHz)" "$R/log"'

    fresh ok
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    gen 10 wlan3 12 $B0 5805 -39 0 - -
    run
    check "rebuild, same name: set again" [ "$(sets)" = "wlan3 $S 1|wlan3 $S 1|wlan3 $S 0|" ]

    fresh ok
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    gen 10 wlan4 11 $B0 5805 -39 0 - -
    run
    check "rebuild, new name: set on it" [ "$(sets)" = "wlan3 $S 1|wlan4 $S 1|wlan4 $S 0|" ]

    fresh ok
    gen 11 wlan3 10 $B0 5805 -39 0 - -
    gen 30 wlan3 10 $B0 5805 -39 0 - reset
    run
    check "driver lost the flag: seen at the 30 s check, set again" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 1|wlan3 $S 0|" ] && grep -q "flag read 0 on wlan3, expected 1" "$R/log"'

    fresh ok
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    gen 10 wlan3 10 none 0 0 0 - -
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    run
    check "drop and reconnect: no change, logged once" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && [ "$(grep -c "not connected" "$R/log")" -eq 1 ]'

    fresh ok
    gen 10 wlan3 10 $B0 5805 -39 0 - -
    gen 15 wlan3 10 $B0 5805 -39 0 moving -
    gen 15 wlan3 10 $B0 5805 -39 0 - -
    run
    check "force file: moving opens, removal closes" eval '[ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|wlan3 $S 1|wlan3 $S 0|" ] && grep -q "force: moving" "$R/log" && grep -q "force: off" "$R/log"'

    fresh ok
    gen 20 wlan3 10 $B0 5805 -39 100000 moving -
    gen 20 wlan3 10 $B0 5805 -39 5000000 moving -
    gen 30 wlan3 10 $B0 5805 -39 100000 moving -
    run G24_LOAD_MAX=20
    check "load gate: high load closes, low load opens" eval '[ "$(sets)" = "wlan3 $S 0|wlan3 $S 1|wlan3 $S 0|wlan3 $S 0|" ] && grep -q "load high: " "$R/log" && grep -q "load ok: " "$R/log"'
    fresh ok
    gen 20 wlan3 10 $B0 5805 -39 100000 moving -
    gen 20 wlan3 10 $B0 5805 -39 5000000 moving -
    gen 30 wlan3 10 $B0 5805 -39 100000 moving -
    printf 'gate24 on, installed 2026-12-04\nload_max=20\n' > "$R/flagfile"
    run
    check "load gate from load_max= in the flag file" eval '[ "$(sets)" = "wlan3 $S 0|wlan3 $S 1|wlan3 $S 0|wlan3 $S 0|" ] && grep -q "start: load gate 20 Mbit/s" "$R/log"'
    fresh ok
    gen 20 wlan3 10 $B0 5805 -39 5000000 moving -
    run
    check "load gate off by default" eval '[ "$(sets)" = "wlan3 $S 0|wlan3 $S 0|" ] && ! grep -q "load high" "$R/log"'

    fresh noset
    gen 35 wlan3 10 $B0 5805 -39 0 - -
    run
    check "set ignored: retried every 10 s, not every second" [ "$(grep -c "$S 1" "$R/st/calls")" -eq 4 ]

    fresh ok
    gen 600 wlan3 10 $B0 5805 -39 0 - -
    touch "$R/st/slow"
    PATH=$W/bin:$PATH G24T_ST=$R/st apply "$(sed -n 1p "$R/st/samples")"
    env PATH="$W/bin:$PATH" G24T_ST="$R/st" G24_DRV="$W/bin/drvcmd" G24_LOG="$R/log" G24_RUN="$R/run" \
        G24_FORCE="$R/st/force" G24_SYSNET="$R/st/sys" $SH "$H/router/gate24.sh" > "$R/out" 2>&1 &
    pid=$!
    /usr/bin/sleep 1.5
    kill -TERM $pid
    wait $pid
    rc=$?
    check "TERM: flag 0, exit 0" eval '[ "$rc" -eq 0 ] && [ "$(sets)" = "wlan3 $S 1|wlan3 $S 0|" ] && grep -q "exit: flag 0 on wlan3 (read 0)" "$R/log"'

    fresh ok
    gen 5 - 0 none 0 0 0 - -
    run
    check "no uplink interface: nothing sent, exit 1" eval '[ "$rc" -eq 1 ] && [ ! -s "$R/st/calls" ]'

    # install.sh and uninstall.sh in a sandbox; the service is a stub that
    # logs a first decision on start
    R=$(mktemp -d -p "$W")
    mkdir -p "$R/kit" "$R/lib" "$R/initd" "$R/etc" "$R/st/sys"
    cp "$H/router/gate24.sh" "$H/router/gate24.init" "$H/router/install.sh" "$H/router/uninstall.sh" "$R/kit/"
    (cd "$R/kit" && sha256sum gate24.sh gate24.init install.sh uninstall.sh > payload.sha256)
    cp "$W/bin/drvcmd" "$R/drv"
    echo wlan3 > "$R/st/sta"
    echo 1 > "$R/st/flag"
    : > "$R/st/calls"
    echo ok > "$R/st/mode"
    printf '#!/bin/sh\necho "$1" >> %s/svc\n[ "$1" = start ] && echo "x flag 1 on wlan3 (still, load ok)" >> %s/log\nexit 0\n' "$R" "$R" > "$R/svcstub"
    chmod 755 "$R/svcstub"
    ienv() { env PATH="$W/bin:$PATH" G24T_ST="$R/st" G24_KIT="$R/kit" G24_LIBDIR="$R/lib/gate24" G24_INITD="$R/initd" \
        G24_FLAGFILE="$R/etc/gate24" G24_SRC_DRV="$R/drv" G24_SVC="$R/svcstub" G24_LOG="$R/log" G24_WAIT=2 \
        G24_DRV_SHA="$(sha256sum "$R/drv" | cut -d' ' -f1)" "$@"; }
    ienv $SH "$R/kit/install.sh" > "$R/out" 2>&1
    rc=$?
    check "install: exit 0, files and flag in place, service enabled and started" eval '[ "$rc" -eq 0 ] &&
        cmp -s "$R/lib/gate24/gate24.sh" "$H/router/gate24.sh" && cmp -s "$R/initd/gate24" "$H/router/gate24.init" &&
        cmp -s "$R/lib/gate24/qcacld-drvcmd" "$R/drv" && [ -f "$R/etc/gate24" ] && [ "$(tr "\n" " " < "$R/svc")" = "enable start " ]'
    ienv $SH "$R/kit/install.sh" load_max=8 > "$R/out" 2>&1
    rc=$?
    check "install again with the same files and load_max=8: exit 0, written to the flag file" eval '[ "$rc" -eq 0 ] && [ "$(grep -c "^load_max=8$" "$R/etc/gate24")" -eq 1 ]'
    ienv $SH "$R/kit/install.sh" load_max=x > "$R/out" 2>&1
    rc=$?
    check "install with a bad load_max: exit 1, the flag file as it was" eval '[ "$rc" -eq 1 ] && grep -q "^load_max=8$" "$R/etc/gate24"'
    ienv $SH "$R/kit/uninstall.sh" > "$R/out" 2>&1
    rc=$?
    check "uninstall: exit 0, flag 0, files gone, stopped and disabled" eval '[ "$rc" -eq 0 ] && [ "$(cat "$R/st/flag")" = 0 ] &&
        [ ! -e "$R/lib/gate24" ] && [ ! -e "$R/initd/gate24" ] && [ ! -e "$R/etc/gate24" ] &&
        [ "$(tr "\n" " " < "$R/svc")" = "enable start enable start stop disable " ]'
    echo "#!/bin/sh /etc/rc.common" > "$R/initd/gate24"
    ienv $SH "$R/kit/install.sh" > "$R/out" 2>&1
    rc=$?
    check "install over another /etc/init.d/gate24: exit 1, nothing changed" eval '[ "$rc" -eq 1 ] && [ ! -e "$R/lib/gate24" ] && [ ! -e "$R/etc/gate24" ] && [ "$(cat "$R/initd/gate24")" = "#!/bin/sh /etc/rc.common" ]'
    rm "$R/initd/gate24"
    ienv G24_DRV_SHA=0000 $SH "$R/kit/install.sh" > "$R/out" 2>&1
    rc=$?
    check "install with another drvcmd: exit 1, nothing changed" eval '[ "$rc" -eq 1 ] && [ ! -e "$R/lib/gate24" ] && [ ! -e "$R/initd/gate24" ]'
    printf '#!/bin/sh\necho "$1" >> %s/svc\nexit 0\n' "$R" > "$R/svcstub"
    ienv $SH "$R/kit/install.sh" > "$R/out" 2>&1
    rc=$?
    check "install without a first decision in the log: exit 2" [ "$rc" -eq 2 ]
done
exit $fails
