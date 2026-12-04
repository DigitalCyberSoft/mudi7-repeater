#!/bin/sh
# gate24 (2026-12-03, ~/mudi7/gate24): lets the uplink roam to 2.4 GHz only
# while the Mudi is moving (and, if G24_LOAD_MAX is set, while the uplink's
# load would fit). The upstream APs end 2.4 GHz sessions about 31 s in, so
# 2.4 GHz can bridge a weak stretch on the move but would cycle where the
# Mudi stays put (../adaptive-roaming/README.md, "Gating 2.4 GHz on motion
# and load").
# The switch is the driver's SETROAMINTRABAND (1: the firmware roams only
# within the uplink's band; device-level, 0 after a driver reload). Every
# second:
#   - the uplink's BSSID, band, signal and byte counters;
#   - motion from the signal of the AP in use only (a roam's step is no
#     motion): "moving" once the 10 s range is >= 6 dB on two samples in a
#     row; "still" again after 120 s without that and a standard deviation
#     under 2 dB over >= 60 samples of the last 120 s; no sample is taken
#     for 3 s after the uplink changes AP or reconnects, nor any above
#     -15 dBm (the driver reports -1 and -8 then);
#   - load: the average over the last 10 s; "high" above the threshold
#     (G24_LOAD_MAX, or "load_max=<Mbit/s>" in /etc/mudi7/gate24; read at
#     start), "ok" again under 80 % of it (0, the default: no load gate);
#   - the flag: 0 on 2.4 GHz (so the uplink can climb back), 0 on 5/6 GHz
#     while moving with the load ok, 1 otherwise. Set only when that
#     changes, read back after each set (a failed set is retried every
#     10 s), read every 30 s and set again if the driver lost it, and set
#     again on a new uplink interface (gl-repeater rebuilds it).
# /tmp/gate24.force holding "moving" or "still" overrides the motion state
# (desk tests). Decisions go to $LOG and syslog (tag gate24), with a status
# line every 60 s. On TERM, INT or HUP the flag goes back to 0 (no gate, as
# before this kit) and the script exits: 0 if it read back 0, 1 if not or
# if there was no uplink interface to clear it on.
# Run by /etc/init.d/gate24 (procd) while /etc/mudi7/gate24 exists.
D=${G24_DRV:-/usr/lib/gate24/qcacld-drvcmd}
LOG=${G24_LOG:-/tmp/gate24.log}
RUN=${G24_RUN:-/tmp/gate24}
FORCE=${G24_FORCE:-/tmp/gate24.force}
SYSNET=${G24_SYSNET:-/sys/class/net}
LOOPS=${G24_LOOPS:-0}
FLAGFILE=${G24_FLAGFILE:-/etc/mudi7/gate24}
# the load gate's threshold in Mbit/s: G24_LOAD_MAX, else the last
# "load_max=<n>" line of the flag file, else 0 (no load gate)
LOAD_MAX=${G24_LOAD_MAX:-$(sed -n 's/^load_max=\([0-9][0-9]*\)$/\1/p' "$FLAGFILE" 2>/dev/null | tail -n 1)}
LOAD_MAX=${LOAD_MAX:-0}
IN_WIN=10
IN_DB=6
OUT_WIN=120
OUT_SD=2
OUT_MIN=60
LOAD_WIN=10
SETTLE=3
SIG_MAX=-15
VERIFY=30
RETRY=10
STATUS=60
RING=$RUN/ring
LRING=$RUN/load
mkdir -p "$RUN"
: > "$RING"
: > "$LRING"

log() { echo "$(date '+%F %T') $*" >> "$LOG"; logger -t gate24 "$*"; }
sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
ifx() { cat "$SYSNET/$1/ifindex" 2>/dev/null; }
link() { # bssid freq signal, "none" when not connected
    iw dev "$1" link 2>/dev/null |
        awk '/^Connected to/ {b = $3} /^Not connected/ {b = "none"} /freq:/ {f = $2} /signal:/ {g = $2} END {print (b == "" ? "none" : b), f + 0, g + 0}'
}
flag() { "$D" "$1" GETROAMINTRABAND 2>/dev/null | awk '$1 == "GETROAMINTRABAND" {print $2}'; }
bytes() { echo $(($(cat "$SYSNET/$1/statistics/rx_bytes" 2>/dev/null || echo 0) + $(cat "$SYSNET/$1/statistics/tx_bytes" 2>/dev/null || echo 0))); }
setflag() { # $1 sta, $2 value, $3 reason: set, read back
    "$D" "$1" "SETROAMINTRABAND $2" > /dev/null 2>&1
    v=$(flag "$1")
    if [ "$v" = "$2" ]; then
        applied=$2
        log "flag $2 on $1 ($3)"
    else
        applied=
        retry_at=$((now + RETRY))
        log "flag $2 on $1 did not take (read ${v:-nothing}); retry in $RETRY s"
    fi
}

stop=0
trap 'stop=1' TERM INT HUP
state=still
hits=0
last_hit=0
load=ok
forced=
applied=
retry_at=0
settle=0
next_verify=0
next_status=0
cur=
conn=
loops=0
log "start: load gate $([ "$LOAD_MAX" -gt 0 ] && echo "$LOAD_MAX Mbit/s" || echo off)"
while [ "$stop" = 0 ]; do
    now=$(date +%s)
    s=$(sta)
    if [ -n "$s" ] && [ "$s:$(ifx "$s")" != "$cur" ]; then
        cur=$s:$(ifx "$s")
        applied=
        retry_at=0
        : > "$LRING"
        log "uplink interface $s (ifindex $(ifx "$s"))"
    fi
    set -- $( [ -n "$s" ] && link "$s" || echo none 0 0)
    b=$1
    f=$2
    g=$3
    if [ "$b" = none ]; then
        [ "$conn" = none ] || log "uplink ${s:-interface} not connected"
        conn=none
    else
        if [ "$conn" != "$b" ]; then
            log "uplink on $b $f MHz $g dBm"
            settle=$((now + SETTLE))
        fi
        conn=$b
        # right after a roam or a reconnect the driver reports -1, -1, then
        # -8 dBm (2026-12-04 09:44:27); such samples made two false
        # "moving": none within SETTLE s of the change, none above SIG_MAX
        if [ "$now" -ge "$settle" ] && [ "$g" -le "$SIG_MAX" ] && [ "$g" -ge -100 ]; then
            echo "$now $g $b" >> "$RING"
            awk -v c=$((now - OUT_WIN)) '$1 > c' "$RING" > "$RING.new" && mv "$RING.new" "$RING"
            # range over 10 s, samples and calm over 120 s: this AP's samples only
            set -- $(awk -v now="$now" -v b="$b" -v iw=$IN_WIN -v ow=$OUT_WIN -v sdmax=$OUT_SD -v nmin=$OUT_MIN '
                $3 != b { next }
                $1 > now - iw { if (n10 == 0 || $2 > mx) mx = $2; if (n10 == 0 || $2 < mn) mn = $2; n10++ }
                $1 > now - ow { n++; t += $2; tt += $2 * $2 }
                END {
                    v = n ? tt / n - (t / n) * (t / n) : 0; if (v < 0) v = 0
                    printf "%d %d %.2f %d\n", n10 ? mx - mn : 0, n, sqrt(v), (n >= nmin && sqrt(v) < sdmax)
                }' "$RING")
            rng=$1
            n120=$2
            sd=$3
            calm=$4
            if [ "$rng" -ge "$IN_DB" ]; then hits=$((hits + 1)); else hits=0; fi
            [ "$hits" -ge 2 ] && last_hit=$now
            if [ "$state" = still ] && [ "$hits" -ge 2 ]; then
                state=moving
                log "moving: $rng dB in $IN_WIN s on $b"
            elif [ "$state" = moving ] && [ $((now - last_hit)) -ge "$OUT_WIN" ] && [ "$calm" = 1 ]; then
                state=still
                log "still: sd $sd dB over $n120 samples on $b"
            fi
        fi
        if [ "$LOAD_MAX" -gt 0 ]; then
            echo "$now $(bytes "$s")" >> "$LRING"
            awk -v c=$((now - LOAD_WIN)) '$1 >= c' "$LRING" > "$LRING.new" && mv "$LRING.new" "$LRING"
            kbps=$(awk 'NR == 1 {t0 = $1; b0 = $2} {t1 = $1; b1 = $2} END {print (t1 > t0 && b1 >= b0) ? int((b1 - b0) * 8 / 1000 / (t1 - t0)) : 0}' "$LRING")
            if [ "$load" = ok ] && [ "$kbps" -gt $((LOAD_MAX * 1000)) ]; then
                load=high
                log "load high: $kbps kbit/s"
            elif [ "$load" = high ] && [ "$kbps" -lt $((LOAD_MAX * 800)) ]; then
                load=ok
                log "load ok: $kbps kbit/s"
            fi
        fi
    fi
    fv=$(cat "$FORCE" 2>/dev/null)
    case "$fv" in moving|still) ;; *) fv= ;; esac
    if [ "$fv" != "$forced" ]; then
        forced=$fv
        log "force: ${forced:-off}"
    fi
    motion=${forced:-$state}

    if [ "$b" != none ]; then
        if [ "$f" -lt 3000 ]; then
            want=0
            why="on 2.4 GHz"
        elif [ "$motion" = moving ] && [ "$load" = ok ]; then
            want=0
            why="moving, load $load"
        else
            want=1
            why="$motion, load $load"
        fi
        if [ "$want" != "$applied" ] && [ "$now" -ge "$retry_at" ]; then
            setflag "$s" "$want" "$why"
        elif [ -n "$applied" ] && [ "$now" -ge "$next_verify" ]; then
            next_verify=$((now + VERIFY))
            v=$(flag "$s")
            if [ "$v" != "$applied" ]; then
                log "flag read ${v:-nothing} on $s, expected $applied (driver reload?)"
                setflag "$s" "$want" "$why"
            fi
        fi
    fi
    if [ "$now" -ge "$next_status" ]; then
        next_status=$((now + STATUS))
        log "status: ${s:-none} $b $f MHz $g dBm; motion $motion; load $load; flag ${applied:-unset}"
        if [ "$(wc -c < "$LOG")" -gt 524288 ]; then
            tail -c 262144 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"
        fi
    fi
    loops=$((loops + 1))
    [ "$LOOPS" -gt 0 ] && [ "$loops" -ge "$LOOPS" ] && break
    sleep 1
done
s=$(sta)
if [ -z "$s" ]; then
    log "exit: no uplink interface; the flag stays as the driver has it"
    exit 1
fi
"$D" "$s" "SETROAMINTRABAND 0" > /dev/null 2>&1
v=$(flag "$s")
log "exit: flag 0 on $s (read ${v:-nothing})"
[ "$v" = 0 ]
