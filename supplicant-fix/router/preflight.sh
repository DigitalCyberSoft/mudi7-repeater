#!/bin/sh
# Read-only facts before swapping in the patched upstream wpa_supplicant.
. /root/supplicant-fix-20261203/lib.sh

name() {
    case "$1" in
        "$OLD") echo "unpatched build" ;;
        "$PREV") echo "first patched build" ;;
        "$NEW") echo "current patched build" ;;
        "$OLD_HOOK") echo "hook accepting the unpatched build only" ;;
        "$PREV_HOOK") echo "hook accepting the unpatched and first patched builds" ;;
        "$(want wpa-roam.init)") echo "hook accepting all three builds" ;;
        *) echo "other ($1)" ;;
    esac
}

echo "== payload"
(cd "$B" && sha256sum -c payload.sha256 2>&1)
echo "== installed"
echo "upstream binary: $(name "$(sum "$L/upstream/wpa_supplicant")")"
echo "boot hook: $(name "$(sum "$HOOK")")"
echo "wrapper ok: $([ "$(sum "$L/wpa_supplicant")" = "$WRAP_SHA" ] && echo yes || echo NO)"
echo "GL copy ok: $([ "$(sum "$L/qcacld/wpa_supplicant")" = "$GL_SHA" ] && echo yes || echo NO)"
echo "bind mount: $(grep -c " /usr/sbin/wpa_supplicant " "$MOUNTS")"
echo "== now"
echo "STA $(sta_if), supplicant pid $(sta_pid), binary: $(name "$(sta_sum)")"
echo "AP interfaces: $(ap_count); gl-repeater pid: $(repeater_pid)"
if uplink_ok; then echo "uplink: ok"; else echo "uplink: NOT ok"; fi
echo "free in /usr/lib/wpa-roam: $(df -k "$L" | awk 'END {print $(NF - 2)}') KiB"
for t in timeout start-stop-daemon logger iw logread pidof; do
    command -v "$t" >/dev/null 2>&1 || echo "$t MISSING"
done
