#!/bin/sh
# Sandbox test of router/enable.sh with stub uci, iw, wifi, wpa_cli,
# hostapd_cli, ping, logger and sleep (only the dead-man's sleep 300 waits, for
# $DEADMAN_S s). A shell named *busybox* also gets BusyBox's grep, sed, awk,
# date and file tools (../../tools/bin/busybox), like the router.
# usage: enable-test.sh <shell>...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
BB=$(cd "$H/../tools/bin" && pwd)/busybox
DEADMAN_S=1
export DEADMAN_S
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/bb"
for a in awk cat cp date grep mkdir rm sed touch tr; do ln -s "$BB" "$T/bb/$a"; done

cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
[ "$1" = -q ] && shift
case "$1" in
    get) v=$(sed -n "s/^$2=//p" "$ST/uci"); [ -n "$v" ] || exit 1; echo "$v" ;;
    set) k=${2%%=*}; sed -i "/^$k=/d" "$ST/uci"; echo "$2" >> "$ST/uci" ;;
    commit) echo "uci commit" >> "$ST/calls" ;;
esac
EOF
# iw dev: the STA, two APs, and wlan2 once the driver has given it type AP;
# iw dev wlan2 info shows a channel only for a started AP (as on 2026-12-03)
cat > "$T/bin/iw" <<'EOF'
#!/bin/sh
[ "$1" = dev ] || exit 1
if [ "$#" -eq 1 ]; then
    printf '\tInterface wlan3\n\t\ttype managed\n\tInterface wlan1\n\t\ttype AP\n\tInterface wlan0\n\t\ttype AP\n'
    [ -e "$ST/wlan2-type" ] && printf '\tInterface wlan2\n\t\ttype AP\n'
    exit 0
fi
[ "$2" = wlan2 ] && [ "$3" = info ] && [ -e "$ST/wlan2-type" ] || exit 1
printf 'Interface wlan2\n\ttype AP\n'
[ -e "$ST/wlan2-up" ] && printf '\tchannel 37 (6135 MHz), width: 160 MHz\n'
exit 0
EOF
# hostapd_cli status: wlan0 and wlan1 run; wlan2 runs only once started
cat > "$T/bin/hostapd_cli" <<'EOF'
#!/bin/sh
i=
while [ "$#" -gt 0 ]; do case "$1" in -p) shift 2 ;; -i) i=$2; shift 2 ;; *) break ;; esac; done
[ "$1" = status ] || exit 1
case "$i" in
    wlan0|wlan1) printf 'state=ENABLED\nfreq=2412\nchannel=1\n' ;;
    wlan2) [ -e "$ST/wlan2-up" ] || { echo "Failed to connect to hostapd"; exit 255; }
        printf 'state=ENABLED\nfreq=6135\nchannel=37\n' ;;
    *) exit 255 ;;
esac
EOF
# wifi multi_up: no-iface = wlan2 never appears; start-refused = wlan2 gets
# type AP but the start fails and the driver logs the 2026-12-03 18:07 lines
cat > "$T/bin/wifi" <<'EOF'
#!/bin/sh
echo "wifi $*" >> "$ST/calls"
case "$1" in
    multi_up)
        [ -e "$ST/no-iface" ] && exit 1
        touch "$ST/wlan2-type"
        if [ -e "$ST/start-refused" ]; then
            d="$(date '+%a %b %e') 23:59:59 2026 kern.err kernel: [hostap] wlan: [6912:E:POLICY_MGR]"
            printf '%s\n' "$d policy_mgr_get_pcl_4_port: Can't find index for 4th port pcl table" \
                "$d policy_mgr_allow_concurrency: disallow connection:16" \
                "$d __wlan_hdd_cfg80211_start_ap: Connection failed due to concurrency check failure" >> "$ST/syslog"
        else
            touch "$ST/wlan2-up"
        fi ;;
    multi_down) rm -f "$ST/wlan2-type" "$ST/wlan2-up" ;;
esac
exit 1
EOF
cat > "$T/bin/wpa_cli" <<'EOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do case "$1" in -p|-i) shift 2 ;; *) break ;; esac; done
case "$1" in
    status) echo "wpa_state=$(cat "$ST/wstate")"; echo key_mgmt=FT-SAE; echo bssid=02:00:00:00:00:01; echo freq=5805 ;;
    disconnect) echo DISCONNECTED > "$ST/wstate"; echo "wpa_cli disconnect" >> "$ST/calls"; echo OK ;;
    reconnect) echo "wpa_cli reconnect" >> "$ST/calls"
        { [ -e "$ST/reconnect-fails" ] && [ -e "$ST/wlan2-up" ]; } || echo COMPLETED > "$ST/wstate"; echo OK ;;
esac
EOF
cat > "$T/bin/ping" <<'EOF'
#!/bin/sh
[ "$(cat "$ST/wstate")" = COMPLETED ]
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
cat > "$T/bin/sleep" <<'EOF'
#!/bin/sh
[ "$1" = 300 ] && exec /bin/sleep "$DEADMAN_S"
exit 0
EOF
chmod 755 "$T/bin/"*

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
setup() { # wifi6g complete and disabled, the uplink up, an empty syslog
    ST=$T/st.$1
    export ST
    rm -rf "$ST"
    mkdir -p "$ST"
    echo COMPLETED > "$ST/wstate"
    printf '%s\n' wireless.wifi6g.mode=ap wireless.wifi6g.ssid=Net wireless.wifi6g.key=k wireless.wifi6g.sae=1 \
        wireless.wifi6g.disabled=1 wireless.wifi2.disabled=0 > "$ST/uci"
    echo "config wifi-iface 'wifi6g'" > "$ST/wconf"
    : > "$ST/syslog"
}
run() {
    case $SH in *busybox*) p=$T/bin:$T/bb:$PATH ;; *) p=$T/bin:$PATH ;; esac
    PATH=$p AP_B=$ST/B AP_WCONF=$ST/wconf AP_WIFI=$T/bin/wifi AP_SYSLOG=$ST/syslog $SH "$H/router/enable.sh"
}
dis() { sed -n 's/^wireless.wifi6g.disabled=//p' "$ST/uci"; }
L() { cat "$ST/B/enable.log"; }

for SH in "$@"; do
    setup A
    run; rc=$?
    /bin/sleep 1.5
    check "AP up: exit 0, enabled, reconnect tested, stays" eval '[ $rc -eq 0 ] && [ "$(dis)" = 0 ] && [ -e "$ST/wlan2-up" ] && grep -q "wpa_cli reconnect" "$ST/calls" && L | grep -q "6 GHz AP stays"'
    check "AP up: logs hostapd's channel and 3 APs" eval 'L | grep -q "wlan2 is up: freq=6135 channel=37 ; APs 3 (before 2)"'
    check "AP up: wireless config backed up, mode 600" [ "$(stat -c %a "$ST/B/wireless.before")" = 600 ]
    check "AP up: dead-man silent" eval '! L | grep -q dead-man'

    setup B1
    touch "$ST/no-iface"
    run; rc=$?
    check "wlan2 never appears: rolled back" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && L | grep -q "did not come up" && grep -q multi_down "$ST/calls"'

    setup B2
    touch "$ST/start-refused"
    run; rc=$?
    check "start refused, type AP: rolled back, wlan2 gone" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && L | grep -q "did not come up" && [ ! -e "$ST/wlan2-type" ]'
    check "start refused, type AP: no reconnect test, never logged as up" eval '! grep -q "wpa_cli disconnect" "$ST/calls" && ! L | grep -qE "wlan2 is (up|an AP)" && L | grep -q "rolled back: wifi6g disabled=1, APs 2"'

    setup C
    touch "$ST/reconnect-fails"
    run; rc=$?
    check "reconnect fails: rolled back, wlan2 down, uplink back" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && [ ! -e "$ST/wlan2-up" ] && [ "$(cat "$ST/wstate")" = COMPLETED ] && L | grep -q "uplink back after the rollback"'

    setup D
    echo "$(date '+%a %b %e') 23:59:59 2026 kern.info if_mgr_validate_candidate: Concurrency not allowed for this channel freq 5180" > "$ST/syslog"
    run; rc=$?
    check "5 GHz candidate refused: rolled back" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && L | grep -q "logged 1 concurrency refusals"'

    setup D2
    echo "$(date '+%a %b %e') 23:59:59 2026 kern.info if_mgr_validate_candidate: Concurrency not allowed for this channel freq 2412" > "$ST/syslog"
    run; rc=$?
    check "2.4 GHz candidate refused only: AP stays" eval '[ $rc -eq 0 ] && [ "$(dis)" = 0 ] && L | grep -q "6 GHz AP stays"'

    setup G
    echo "$(date '+%a %b %e') 23:59:59 2026 kern.err __wlan_hdd_cfg80211_start_ap: Connection failed due to concurrency check failure" > "$ST/syslog"
    run; rc=$?
    check "start-AP refusal line: rolled back" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && L | grep -q "logged 1 concurrency refusals"'

    setup E
    echo DISCONNECTED > "$ST/wstate"
    run; rc=$?
    check "uplink down before: nothing changed" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && [ ! -e "$ST/calls" ] && [ ! -e "$ST/B/wireless.before" ]'

    setup F
    sed -i 's/^wireless.wifi6g.sae=1/wireless.wifi6g.sae=0/' "$ST/uci"
    run; rc=$?
    check "not WPA3: nothing changed" eval '[ $rc -eq 1 ] && [ "$(dis)" = 1 ] && [ ! -e "$ST/calls" ]'
    /bin/sleep 1.5
done
exit $fails
