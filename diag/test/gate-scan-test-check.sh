#!/bin/sh
# Run gate-scan-test.sh against stubs (iw, wpa_cli, logger, sleep and the
# driver command; state in files). The stub driver "roams" on its own a few
# link reads after the trigger is set, and writes the ROAM_* lines a real
# roam would leave in the syslog:
#   still:   flag 1; the scan lists and candidates hold 5 GHz only (one
#            row's total score reads 2462, which is no frequency);
#   moving:  flag 0; 2412, 2437, 2462 scanned, one 2.4 GHz candidate;
#   moved:   the weak AP is on another channel than the argument (as
#            on 2026-12-04, 36 -> 149): the roam uses the scanned one;
#   noroam:  no roam within the wait: roam back, exit 3;
#   stuck:   the driver ignores the trigger restore: exit 4;
#   nog24, notarget: preconditions fail, nothing may be changed.
# usage: gate-scan-test-check.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
B0=02:00:00:0b:00:01
WK=02:00:00:0b:00:02
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"
stub() { cat > "$W/bin/$1"; chmod 755 "$W/bin/$1"; }

stub iw <<'EOF'
#!/bin/sh
st=$GST_ST
if [ "$#" -eq 1 ]; then
    printf 'phy#0\n\tInterface wlan0\n\t\ttype AP\n\tInterface wlan4\n\t\ttype managed\n'
    exit 0
fi
b=$(cat "$st/bssid")
# after the trigger is set, the "firmware" roams back on the 3rd link read
if [ -f "$st/armed" ]; then
    n=$(($(cat "$st/armed") + 1)); echo "$n" > "$st/armed"
    if [ "$n" -ge 3 ] && [ "$(cat "$st/mode")" != noroam ]; then
        rm "$st/armed"; cat "$st/b0" > "$st/bssid"; echo 5805 > "$st/freq"; b=$(cat "$st/b0")
        sh "$st/roamlines"
    fi
fi
if [ "$b" = "$(cat "$st/b0")" ]; then g=-39; else
    k=$(cat "$st/k")
    # "bogus": the first 4 reads after the roam say -1 dBm, as on 2026-12-04
    if [ "$(cat "$st/mode")" = bogus ] && [ "$k" -lt 4 ]; then g=-1; else g=$(( -72 - (k % 3) )); fi
    echo $((k + 1)) > "$st/k"
fi
printf 'Connected to %s (on wlan4)\n\tfreq: %s\n\tsignal: %s dBm\n' "$b" "$(cat "$st/freq")" "$g"
EOF
stub wpa_cli <<'EOF'
#!/bin/sh
st=$GST_ST
case "$5" in
status) printf 'bssid=%s\nfreq=%s\nwpa_state=COMPLETED\n' "$(cat "$st/bssid")" "$(cat "$st/freq")" ;;
scan_results) cat "$st/scan" ;;
*) echo OK ;;
esac
EOF
stub drvcmd <<'EOF'
#!/bin/sh
st=$GST_ST
echo "$1 $2" >> "$st/calls"
set -- $2
case "$1" in
GETROAMTRIGGER) echo "GETROAMTRIGGER $(cat "$st/trig")" ;;
GETROAMINTRABAND) [ -f "$st/force" ] && { [ "$(cat "$st/force")" = still ] && echo "GETROAMINTRABAND 1" || echo "GETROAMINTRABAND 0"; } || echo "GETROAMINTRABAND 1" ;;
SETROAMTRIGGER)
    if [ "$(cat "$st/mode")" = stuck ] && [ "$2" = -76 ]; then :; else echo "$2" > "$st/trig"; fi
    [ "$2" = -76 ] || echo 0 > "$st/armed"
    echo "$1 $2" ;;
FASTREASSOC)
    echo "$2" > "$st/bssid"
    if [ "$2" = "$(cat "$st/b0")" ]; then echo 5805 > "$st/freq"; else echo 5180 > "$st/freq"; fi
    echo "$1 $2 $3" ;;
esac
EOF
stub logger <<'EOF'
#!/bin/sh
exit 0
EOF
stub sleep <<'EOF'
#!/bin/sh
[ "$1" = 150 ] && exec /usr/bin/sleep 2
exit 0
EOF

fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # $1 mode, $2 weak AP in the scan (y/n), $3 gate24 log (y/n), [$4 its MHz]
    R=$(mktemp -d -p "$W")
    st=$R/st
    mkdir -p "$st"
    echo "$1" > "$st/mode"
    echo "$B0" > "$st/b0"
    echo "$B0" > "$st/bssid"
    echo 5805 > "$st/freq"
    echo -76 > "$st/trig"
    echo 0 > "$st/k"
    : > "$st/calls"
    : > "$R/syslog"
    printf 'bssid / frequency / signal level / flags / ssid\n%s\t5805\t-39\t[ESS]\tWPA3-Net\n' "$B0" > "$st/scan"
    [ "$2" = y ] && printf '%s\t%s\t-73\t[ESS]\tWPA3-Net\n' "$WK" "${4:-5180}" >> "$st/scan"
    : > "$R/g24log"
    [ "$3" = y ] && echo "2026-12-04 00:21:30 status: wlan4 $B0 5805 MHz -39 dBm; motion still; load ok; flag 1" > "$R/g24log"
    # the syslog lines of the roam: 5 GHz only for still, 2.4 GHz too otherwise
    if [ "$1" = moving ]; then
        list="2412 2437 2462 5180 5240 5745 5805"
        row24="02:00:00:0b:00:04 [00:30:01.100000] 2437 C_AP  236  34/4000  9/2000  9480       0       0"
    else
        list="5180 5240 5745 5805"
        row24=
    fi
    cat > "$st/roamlines" <<EOF2
p="\$(date '+%a %b %e %T %Y') kern.info kernel:"
{
echo "\$p [00:30:01.000000] [ROAM_TRIGGER]: VDEV[2] Reason: \"LOW RSSI\" Cur_Rssi threshold:72 Current AP RSSI: 74"
echo "\$p [00:30:01.000000] [ROAM_SCAN]: VDEV[2] Scan_type: PARTIAL next_rssi_threshold: 77 dBm {$list }"
echo "\$p 02:00:00:0b:00:02 [00:30:01.000000] 5180 P_AP    0  74/2480 12/1800  2462       0       0"
echo "\$p 02:00:00:0b:00:01 [00:30:01.200000] 5805 R_AP  954  39/4000  5/2000 10301       0       0"
[ -n "$row24" ] && echo "\$p $row24"
echo "\$p [00:30:01.500000] [ROAM_RESULT]: VDEV[2] SUCCESS"
} >> $R/syslog
EOF2
}
run() { # $1 mode, $2 wait
    env PATH="$W/bin:$PATH" GST_ST="$R/st" GS_DRV="$W/bin/drvcmd" GS_LOG="$R/log" GS_SYSLOG="$R/syslog" \
        GS_FORCE="$R/st/force" GS_G24LOG="$R/g24log" GS_DONE="$R/done" \
        $SH "$H/gate-scan-test.sh" "$WK" 36 "$1" "$2" > "$R/out" 2>&1
    rc=$?
}
result() { sed -n 's/.* result: //p' "$R/log"; }
quiet() { /usr/bin/sleep 3; ! grep -q dead-man "$R/log" && [ -z "$(ls "$R" | grep '^done\.')" ]; }

for SH in "$@"; do
    fresh still y y
    run still 60
    check "still: exit 0, flag 1, no 2.4 GHz scanned or considered" eval '[ "$rc" -eq 0 ] && [ "$(result)" = "flag 1; roamed on its own: yes; 1 ROAM_SCAN lines, 2.4 GHz channels in them: none; 2.4 GHz candidate rows: 0" ]'
    check "still: trigger set to the top sample, then restored" eval 'grep -q "wlan4 SETROAMTRIGGER -72" "$R/st/calls" && [ "$(cat "$R/st/trig")" = -76 ]'
    check "still: no roam back sent, force file removed" eval '[ "$(grep -c FASTREASSOC "$R/st/calls")" -eq 1 ] && [ ! -e "$R/st/force" ]'
    check "still: dead-man quiet" quiet

    fresh moving y y
    run moving 60
    check "moving: flag 0, 2.4 GHz scanned and one candidate" eval '[ "$rc" -eq 0 ] && [ "$(result)" = "flag 0; roamed on its own: yes; 1 ROAM_SCAN lines, 2.4 GHz channels in them: 2412 2437 2462 ; 2.4 GHz candidate rows: 1" ]'

    fresh still y y 5745
    run still 60
    check "moved: the roam goes to the channel of the latest scan (149)" grep -q "wlan4 FASTREASSOC $WK 149" "$R/st/calls"

    fresh bogus y y
    run still 60
    check "bogus -1 readings: skipped, trigger from the real samples" eval 'grep -q "wlan4 SETROAMTRIGGER -72" "$R/st/calls" && ! grep -q "SETROAMTRIGGER -1" "$R/st/calls"'

    fresh noroam y y
    run still 5
    check "noroam: exit 3, roamed back, trigger restored, force removed" eval '[ "$rc" -eq 3 ] && grep -q "wlan4 FASTREASSOC $B0 161" "$R/st/calls" && [ "$(cat "$R/st/trig")" = -76 ] && [ ! -e "$R/st/force" ]'

    fresh stuck y y
    run still 60
    check "stuck: exit 4" [ "$rc" -eq 4 ]

    fresh still y n
    run still 60
    check "no gate24 log: exit 1, only the trigger read" eval '[ "$rc" -eq 1 ] && [ "$(tr "\n" "|" < "$R/st/calls")" = "wlan4 GETROAMTRIGGER|" ]'

    fresh still n y
    run still 60
    check "weak AP not in the scan: exit 1, nothing set" eval '[ "$rc" -eq 1 ] && ! grep -q "SET\|FASTREASSOC" "$R/st/calls" && [ ! -e "$R/st/force" ]'
done
exit $fails
