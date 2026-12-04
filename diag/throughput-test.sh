#!/bin/sh
# Desk test (2026-12-04): what the uplink carries on 5 GHz at the desk and
# on 2.4 GHz at about -75 dBm, for gate24's load threshold. Each measurement
# is a curl download from $URL through the uplink interface for SECS s,
# read two ways: curl's own count (size over time) and the interface's
# rx_bytes over the same time (gate24 measures load with the interface
# counters; IPA offload may bypass them).
#   0. require the uplink COMPLETED on 5 GHz, gate24 logging, curl, and the
#      2.4 GHz target in the latest scan (bss_flush 0, scan);
#   1. one download on 5 GHz;
#   2. /tmp/gate24.force = moving and up to 5 s for the flag to read 0 (with
#      1 the forced roam is refused and drops the uplink, 23:36);
#      FASTREASSOC <target> on the channel the latest scan shows (the
#      argument is only logged), up to 10 s for the link on it, one
#      download (the AP has ended each 2.4 GHz session about 31 s in);
#   3. FASTREASSOC back to the start AP (or up to 90 s for the uplink's own
#      recovery), the force file removed.
# A dead-man removes the force file and roams back after 120 s if this run
# has not finished. Logs to $OUT and syslog (tag throughput-test).
# usage: throughput-test.sh <bssid24> <ch24> [secs]
# exit: 0 both measured, 1 preconditions failed (nothing changed), 3 no
# 2.4 GHz measurement (the link did not reach or stay on the target), 5 a
# download was refused or brought nothing.
# Each measurement repeats 25 MB requests until SECS (default 6) s are up.
# Test: test/throughput-test-check.sh. Start detached:
#   start-stop-daemon -S -b -m -p /tmp/throughput-test.pid -x /bin/sh -- /root/diag/throughput-test.sh <bssid> <ch>
T=$1
TC=$2
SECS=${3:-6}
P=/data/vendor/wifi/wpa_supplicant
D=${TP_DRV:-/root/diag/qcacld-drvcmd}
OUT=${TP_LOG:-/tmp/throughput-test.log}
FORCE=${TP_FORCE:-/tmp/gate24.force}
G24LOG=${TP_G24LOG:-/tmp/gate24.log}
SYSNET=${TP_SYSNET:-/sys/class/net}
UPTIME=${TP_UPTIME:-/proc/uptime}
URL=${TP_URL:-https://speed.cloudflare.com/__down?bytes=25000000}
DONE=${TP_DONE:-/tmp/throughput-test.done}.$$
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t throughput-test "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
link() {
    iw dev "$s" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print b, f, g}'
}
bssid() { link | awk '{print $1}'; }
wst() { wpa_cli -p $P -i "$s" status 2>/dev/null | sed -n "s/^$1=//p"; }
flag() { "$D" "$s" GETROAMINTRABAND 2>/dev/null | awk '$1 == "GETROAMINTRABAND" {print $2}'; }
rx() { cat "$SYSNET/$s/statistics/rx_bytes" 2>/dev/null || echo 0; }
up() { cut -d' ' -f1 "$UPTIME"; }
dl() { # downloads for SECS s: curl's bytes and the rx_bytes delta over the
    # same wall time; "FAILED ..." when a request is refused or nothing came
    # (2026-12-04 09:48: the endpoint answers 403 to 100 MB requests, and
    # curl -s exits 0 on it)
    r0=$(rx)
    u0=$(up)
    tb=0
    code=200
    while :; do
        left=$(awk -v u0="$u0" -v u="$(up)" -v s="$SECS" 'BEGIN {l = s - (u - u0); print (l >= 1) ? int(l + 0.999) : 0}')
        [ "$left" -gt 0 ] || break
        c=$(curl -s -o /dev/null --interface "$s" --max-time "$left" -w '%{size_download} %{http_code}' "$URL" 2>/dev/null)
        set -- $c
        tb=$((tb + ${1:-0}))
        code=${2:-000}
        [ "$code" = 200 ] || break
    done
    r1=$(rx)
    u1=$(up)
    if [ "$code" != 200 ] || [ "$tb" -eq 0 ]; then
        echo "FAILED: http $code, $tb bytes"
        return
    fi
    awk -v b="$tb" -v r0="$r0" -v r1="$r1" -v u0="$u0" -v u1="$u1" 'BEGIN {
        t = u1 - u0
        printf "curl %.1f Mbit/s (%.1f MB in %.1f s), rx_bytes %.1f Mbit/s",
            (t > 0 ? b * 8 / 1e6 / t : 0), b / 1e6, t, (t > 0 ? (r1 - r0) * 8 / 1e6 / t : 0) }'
}

usage() { echo "usage: $0 <bssid24> <ch24> [secs]" >&2; exit 2; }
case "$T" in ??:??:??:??:??:??) ;; *) usage ;; esac
case "$TC" in ''|*[!0-9]*) usage ;; esac
s=$(sta)
B0=$(bssid)
f0=$(wst freq)
log "start: 2.4 GHz target $T channel $TC, $SECS s per download; $s link $(link) $(wst wpa_state)"
case "$f0" in
    5[0-9][0-9][0-9]) C0=$(((f0 - 5000) / 5)) ;;
    *) C0= ;;
esac
if [ -z "$s" ] || [ -z "$C0" ] || [ "$(wst wpa_state)" != COMPLETED ] || ! command -v curl > /dev/null ||
    ! tail -n 5 "$G24LOG" 2>/dev/null | grep -q -E " status: | flag [01] on "; then
    log "needs the uplink COMPLETED on 5 GHz, curl and gate24 logging; nothing changed"
    exit 1
fi
wpa_cli -p $P -i "$s" bss_flush 0 > /dev/null
wpa_cli -p $P -i "$s" scan > /dev/null
sleep 8
seen=$(wpa_cli -p $P -i "$s" scan_results | awk -F'\t' -v t="$T" 'NR > 1 && $1 == t {print $2, $3}')
if [ -z "$seen" ]; then
    log "target $T not in the latest scan; nothing changed"
    exit 1
fi
# the channel the AP is on now (APs move: 0b:00:02 went from channel 36 to 149
# overnight, 2026-12-04)
tf=${seen%% *}
case "$tf" in
    24[0-9][0-9]) TC=$(((tf - 2407) / 5)) ;;
    *) log "target $T is on $tf MHz, not 2.4 GHz; nothing changed"; exit 1 ;;
esac
log "target in the latest scan (MHz dBm): $seen; channel $TC (argument $2)"

( sleep 120; [ -e "$DONE" ] || { s=$(sta); log "dead-man: run $$ not finished; force file removed, roam back on $s"
  rm -f "$FORCE"; [ "$(bssid)" = "$T" ] && "$D" "$s" "FASTREASSOC $B0 $C0" > /dev/null 2>&1; }; rm -f "$DONE" ) &

r5=$(dl)
log "5 GHz on $(link): $r5"
case "$r5" in
    FAILED*)
        log "end: $s link $(link); result: 5 GHz: $r5; 2.4 GHz: not attempted"
        touch "$DONE"
        exit 5
        ;;
esac

echo moving > "$FORCE"
i=0
while [ $i -lt 5 ] && [ "$(flag)" != 0 ]; do sleep 1; i=$((i + 1)); done
log "force moving: flag $(flag) after $i s"
# the flag change restarts the firmware's roaming; a forced roam in the same
# second failed with "Start handoff failed- internal error" (09:56:20)
sleep 3
if r=$("$D" "$s" "FASTREASSOC $T $TC" 2>&1); then log "FASTREASSOC $T $TC => $r"; else log "FASTREASSOC FAILED: $r"; fi
i=0
while [ $i -lt 10 ] && [ "$(bssid)" != "$T" ]; do sleep 1; i=$((i + 1)); done
log "  after ${i} s: $s link $(link)"
r24=
if [ "$(bssid)" = "$T" ]; then
    l24=$(link)
    r24=$(dl)
    [ "$(bssid)" = "$T" ] || r24="$r24 (the link left $T during it: $(link))"
    log "2.4 GHz on $l24: $r24"
fi

if [ "$(bssid)" = "$T" ]; then
    if r=$("$D" "$s" "FASTREASSOC $B0 $C0" 2>&1); then log "FASTREASSOC back $B0 $C0 => $r"; else log "FASTREASSOC back FAILED: $r"; fi
    i=0
    while [ $i -lt 15 ] && [ "$(bssid)" != "$B0" ]; do sleep 1; i=$((i + 1)); done
    log "  back after ${i} s: $s link $(link)"
else
    i=0
    while [ $i -lt 90 ] && { [ -z "$(sta)" ] || [ "$(wpa_cli -p $P -i "$(sta)" status 2>/dev/null | sed -n 's/^wpa_state=//p')" != COMPLETED ]; }; do sleep 1; i=$((i + 1)); done
    s=$(sta)
    log "  uplink after ${i} s: $s link $(link)"
fi
rm -f "$FORCE"
log "end: $s link $(link); result: 5 GHz: $r5; 2.4 GHz: ${r24:-not measured}"
touch "$DONE"
case "$r5$r24" in *FAILED*) exit 5 ;; esac
case "$r24" in ''|*"left $T"*) exit 3 ;; esac
