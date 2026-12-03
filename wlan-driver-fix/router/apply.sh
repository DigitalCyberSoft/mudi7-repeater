#!/bin/sh
# Install the wlan driver fix for one trial boot: the patched module and
# check.sh in /usr/lib/wlan-fix, the S09 hook, mode "trial". Every check runs
# before the first change. Nothing is loaded here; the next boot does that.
# The WF_* variables exist only for the local tests.
B=${WF_B:-/root/wlan-fix-20261203}
D=${WF_D:-/usr/lib/wlan-fix}
T=${WF_T:-/lib/modules/5.15-perf/extra/wlan.ko}
HOOK=${WF_HOOK:-/etc/init.d/wlan-fix}
MOUNTS=${WF_MOUNTS:-/proc/mounts}
die() { echo "apply: $*" >&2; exit 1; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }

for f in wlan.ko check.sh wlan-fix.init; do
    [ -n "$(want "$f")" ] && [ "$(sum "$B/$f")" = "$(want "$f")" ] ||
        die "$B/$f does not match payload.sha256"
done
stock=$(sed -n 's/^STOCK_SHA=//p' "$B/wlan-fix.init")
fix=$(sed -n 's/^FIX_SHA=//p' "$B/wlan-fix.init")
[ -n "$fix" ] && [ "$(want wlan.ko)" = "$fix" ] || die "the payload module is not the one the hook expects"
if grep -q " $T " "$MOUNTS"; then
    die "$T is already bind-mounted"
fi
[ -n "$stock" ] && [ "$(sum "$T")" = "$stock" ] || die "$T is not the stock module the patch was made from"
if [ -e "$HOOK" ] && [ "$(sum "$HOOK")" != "$(want wlan-fix.init)" ]; then
    die "$HOOK exists and differs from the payload"
fi
free=$(df -k "$(dirname "$D")" | awk 'END {print $(NF - 2)}')
[ "$free" -gt 40000 ] || die "only $free KiB free for $D"

mkdir -p "$D" || die "mkdir $D failed"
cat "$B/wlan.ko" > "$D/wlan.ko.tmp" && mv "$D/wlan.ko.tmp" "$D/wlan.ko" &&
    cat "$B/check.sh" > "$D/check.sh" && chmod 755 "$D/check.sh" &&
    cat "$B/wlan-fix.init" > "$HOOK" && chmod 755 "$HOOK" ||
    die "copying the files failed"
[ "$(sum "$D/wlan.ko")" = "$fix" ] && [ "$(sum "$D/check.sh")" = "$(want check.sh)" ] &&
    [ "$(sum "$HOOK")" = "$(want wlan-fix.init)" ] || die "an installed file does not match the payload"
if [ -n "${WF_ENABLE:-}" ]; then
    "$WF_ENABLE" "$HOOK"
else
    "$HOOK" enable
fi || die "enabling $HOOK failed"
echo trial > "$D/mode" && sync || die "writing $D/mode failed"
echo "apply: installed; the next boot loads the patched wlan.ko once (mode trial)"
