#!/bin/sh
# Install upstream wpa_supplicant with patches 0001-0003 (NEW) over CUR, the
# boot hook that also accepts NEW, and gl-repeater fix 6 (repeater.lua v3
# over v2). Every check runs before the first change. The hook goes first:
# it accepts both builds, so a failure at a later step leaves a state that
# boots; deploy.sh runs revert.sh --no-restart when this fails.
# Nothing is restarted here; deploy.sh restarts gl-repeater.
. "${RF_LIB:-/root/roam-fixes-2-20261203/lib.sh}"
die() { echo "apply: $*" >&2; exit 1; }

for f in wpa_supplicant wpa-roam.init repeater.lua; do
    [ -n "$(want "$f")" ] && [ "$(sum "$B/$f")" = "$(want "$f")" ] ||
        die "$B/$f does not match payload.sha256"
done
[ "$(want wpa_supplicant)" = "$NEW" ] || die "the payload binary is not the new build"
grep -q "$NEW" "$B/wpa-roam.init" || die "the payload hook does not accept the new build"
NEW_HOOK=$(want wpa-roam.init)
REP_V3=$(want repeater.lua)

up=$(sum "$L/upstream/wpa_supplicant")
[ "$up" = "$CUR" ] || [ "$up" = "$NEW" ] || die "$L/upstream/wpa_supplicant is neither build ($up)"
[ "$(sum "$L/wpa_supplicant")" = "$WRAP_SHA" ] || die "$L/wpa_supplicant is not the 2026-12-02 wrapper"
[ "$(sum "$L/qcacld/wpa_supplicant")" = "$GL_SHA" ] || die "$L/qcacld/wpa_supplicant is not GL's binary"
grep -q " /usr/sbin/wpa_supplicant " "$MOUNTS" || die "the upstream swap is not bind-mounted"
hk=$(sum "$HOOK")
[ "$hk" = "$CUR_HOOK" ] || [ "$hk" = "$NEW_HOOK" ] || die "$HOOK is neither known hook ($hk)"
rep=$(sum "$GLDIR/repeater.lua")
[ "$rep" = "$REP_V2" ] || [ "$rep" = "$REP_V3" ] || die "$GLDIR/repeater.lua is neither v2 nor v3 ($rep)"
[ "$(sum "$GLDIR/repeater-vendor.lua")" = "$VENDOR_V2" ] || die "$GLDIR/repeater-vendor.lua is not v2"

# backups on the router (the laptop keeps the same files, sha256-checked)
mkdir -p "$B/backup" || die "mkdir $B/backup failed"
backup() { # file, its expected sha256, backup name
    if [ "$(sum "$1")" = "$2" ] && [ "$(sum "$B/backup/$3")" != "$2" ]; then
        cp -p "$1" "$B/backup/$3"
    fi
    [ "$(sum "$B/backup/$3")" = "$2" ] || die "no verified backup $B/backup/$3"
}
backup "$L/upstream/wpa_supplicant" "$CUR" wpa_supplicant-patched-2
backup "$HOOK" "$CUR_HOOK" wpa-roam.init
backup "$GLDIR/repeater.lua" "$REP_V2" repeater.lua.v2

if [ "$hk" != "$NEW_HOOK" ]; then
    cat "$B/wpa-roam.init" > "$HOOK" && [ "$(sum "$HOOK")" = "$NEW_HOOK" ] ||
        die "writing $HOOK failed"
fi
echo "apply: boot hook accepts the new build"

if [ "$up" != "$NEW" ]; then
    install_rename "$B/wpa_supplicant" "$L/upstream/wpa_supplicant" &&
        [ "$(sum "$L/upstream/wpa_supplicant")" = "$NEW" ] ||
        die "installing the new build failed; the running one is in $B/backup"
fi
echo "apply: $L/upstream/wpa_supplicant is the new build"

if [ "$rep" != "$REP_V3" ]; then
    install_rename "$B/repeater.lua" "$GLDIR/repeater.lua" &&
        [ "$(sum "$GLDIR/repeater.lua")" = "$REP_V3" ] ||
        die "installing repeater.lua v3 failed; v2 is in $B/backup"
fi
echo "apply: $GLDIR/repeater.lua is v3 (fixes 2-6)"
