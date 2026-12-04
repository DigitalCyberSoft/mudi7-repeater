#!/bin/sh
# Install and start gate24 from this kit (/root/gate24-20261203): the daemon
# and a copy of /root/diag/qcacld-drvcmd in /usr/lib/gate24, the procd
# script as /etc/init.d/gate24, the flag /etc/mudi7/gate24 that turns it on.
# New files only: refuses if any of them exists with other content (a
# repeat install with the same files goes on). Waits up to 15 s for the
# daemon's first decision in its log.
# Off without removing: rm /etc/mudi7/gate24 && /etc/init.d/gate24 stop
# Remove: sh uninstall.sh
# usage: install.sh [load_max=<Mbit/s>]: the load gate's threshold, written
# into /etc/mudi7/gate24 (the daemon reads it at start); without it, no load
# gate.
# exit: 0 installed and running, 1 refused (nothing changed), 2 installed
# but no decision logged in 15 s (see the log tail it prints).
K=${G24_KIT:-$(cd "$(dirname "$0")" && pwd)}
LIB=${G24_LIBDIR:-/usr/lib/gate24}
INITD=${G24_INITD:-/etc/init.d}
FLAGFILE=${G24_FLAGFILE:-/etc/mudi7/gate24}
SRC_DRV=${G24_SRC_DRV:-/root/diag/qcacld-drvcmd}
SVC=${G24_SVC:-$INITD/gate24}
LOG=${G24_LOG:-/tmp/gate24.log}
WAIT=${G24_WAIT:-15}
# tools/qcacld-drvcmd.c as built and installed on 2026-12-03 15:57 (the
# variable is for the stub test)
DRV_SHA=${G24_DRV_SHA:-3df9d5904fef0804d814b765adb8369f9b7673607cc27b5ce4defafc6bf849ee}

sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
die() { echo "install: $*; nothing changed" >&2; exit 1; }
case "${1:-}" in
    '') LM= ;;
    load_max=[1-9]|load_max=[1-9][0-9]|load_max=[1-9][0-9][0-9]) LM=$1 ;;
    *) die "usage: install.sh [load_max=<1-999 Mbit/s>]" ;;
esac
# $1 installed path, $2 source: free, or already the same file
free_or_same() { [ ! -e "$1" ] || [ "$(sha "$1")" = "$(sha "$2")" ]; }

(cd "$K" && sha256sum -c payload.sha256 > /dev/null 2>&1) || die "kit files differ from payload.sha256"
[ "$(sha "$SRC_DRV")" = "$DRV_SHA" ] || die "$SRC_DRV is not the expected qcacld-drvcmd"
free_or_same "$LIB/gate24.sh" "$K/gate24.sh" || die "$LIB/gate24.sh exists with other content"
free_or_same "$LIB/qcacld-drvcmd" "$SRC_DRV" || die "$LIB/qcacld-drvcmd exists with other content"
free_or_same "$INITD/gate24" "$K/gate24.init" || die "$INITD/gate24 exists with other content"
[ ! -e "$FLAGFILE" ] || [ -f "$FLAGFILE" ] || die "$FLAGFILE exists and is not a file"
[ -d "$(dirname "$FLAGFILE")" ] || die "$(dirname "$FLAGFILE") is missing"

mkdir -p "$LIB"
cp "$K/gate24.sh" "$LIB/gate24.sh"
cp "$SRC_DRV" "$LIB/qcacld-drvcmd"
cp "$K/gate24.init" "$INITD/gate24"
chmod 755 "$LIB/gate24.sh" "$LIB/qcacld-drvcmd" "$INITD/gate24"
if [ "$(sha "$LIB/gate24.sh")" != "$(sha "$K/gate24.sh")" ] || [ "$(sha "$LIB/qcacld-drvcmd")" != "$DRV_SHA" ] ||
    [ "$(sha "$INITD/gate24")" != "$(sha "$K/gate24.init")" ]; then
    echo "install: a copied file does not match its source; run uninstall.sh" >&2
    exit 1
fi
echo "gate24 on, installed $(date '+%F %T')" > "$FLAGFILE"
[ -z "$LM" ] || echo "$LM" >> "$FLAGFILE"
n0=$(cat "$LOG" 2>/dev/null | wc -l)
"$SVC" enable
"$SVC" start
echo "install: files in $LIB and $INITD/gate24, flag $FLAGFILE; service enabled and started"
i=0
while [ $i -lt "$WAIT" ]; do
    if tail -n +$((n0 + 1)) "$LOG" 2>/dev/null | grep -q -E " flag [01] on | not connected"; then
        tail -n +$((n0 + 1)) "$LOG"
        exit 0
    fi
    sleep 1
    i=$((i + 1))
done
echo "install: no decision in the log after $WAIT s; log since the start:" >&2
tail -n +$((n0 + 1)) "$LOG" >&2
exit 2
