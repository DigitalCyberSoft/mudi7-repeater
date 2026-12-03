#!/bin/sh
# Read-only facts before installing the new supplicant build and fix 6.
. /root/roam-fixes-2-20261203/lib.sh

name() {
    case "$1" in
        "$CUR") echo "build with patches 0001-0002 (running before)" ;;
        "$NEW") echo "build with patches 0001-0003 (new)" ;;
        "$CUR_HOOK") echo "hook accepting three builds" ;;
        "$(want wpa-roam.init)") echo "hook accepting four builds" ;;
        "$REP_V2") echo "fixes 2-5 (v2)" ;;
        "$(want repeater.lua)") echo "fixes 2-6 (v3)" ;;
        "$VENDOR_V2") echo "fixes 2, 4, 5 (v2)" ;;
        *) echo "other ($1)" ;;
    esac
}

echo "== payload"
(cd "$B" && sha256sum -c payload.sha256 2>&1)
echo "== installed"
echo "upstream binary: $(name "$(sum "$L/upstream/wpa_supplicant")")"
echo "boot hook: $(name "$(sum "$HOOK")")"
echo "repeater.lua: $(name "$(sum "$GLDIR/repeater.lua")")"
echo "repeater-vendor.lua: $(name "$(sum "$GLDIR/repeater-vendor.lua")")"
echo "wrapper ok: $([ "$(sum "$L/wpa_supplicant")" = "$WRAP_SHA" ] && echo yes || echo NO)"
echo "GL copy ok: $([ "$(sum "$L/qcacld/wpa_supplicant")" = "$GL_SHA" ] && echo yes || echo NO)"
echo "bind mount: $(grep -c " /usr/sbin/wpa_supplicant " "$MOUNTS")"
echo "== now"
echo "STA $(sta_if), supplicant pid $(sta_pid), binary: $(name "$(sta_sum)")"
echo "AP interfaces: $(ap_count); gl-repeater pid: $(repeater_pid)"
if uplink_ok; then echo "uplink: ok"; else echo "uplink: NOT ok"; fi
echo "free in $L: $(df -k "$L" | awk 'END {print $(NF - 2)}') KiB"
