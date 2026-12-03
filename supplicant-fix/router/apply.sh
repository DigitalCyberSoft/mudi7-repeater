#!/bin/sh
# Install the patched upstream wpa_supplicant (NEW) over the 2026-12-02 build
# (OLD) or the first patched one (PREV) in /usr/lib/wpa-roam/upstream, and the
# boot hook that accepts all three.
# Every check runs before the first change. The hook goes first: it accepts
# either build, so a failure at the binary step leaves a consistent state.
# Nothing is restarted here; deploy.sh restarts gl-repeater.
. "${SF_LIB:-/root/supplicant-fix-20261203/lib.sh}"
die() { echo "apply: $*" >&2; exit 1; }

for f in wpa_supplicant wpa-roam.init; do
    [ -n "$(want "$f")" ] && [ "$(sum "$B/$f")" = "$(want "$f")" ] ||
        die "$B/$f does not match payload.sha256"
done
[ "$(want wpa_supplicant)" = "$NEW" ] || die "the payload binary is not the patched build"

up=$(sum "$L/upstream/wpa_supplicant")
[ "$up" = "$OLD" ] || [ "$up" = "$PREV" ] || [ "$up" = "$NEW" ] ||
    die "$L/upstream/wpa_supplicant is none of the known builds ($up)"
[ "$(sum "$L/wpa_supplicant")" = "$WRAP_SHA" ] || die "$L/wpa_supplicant is not the 2026-12-02 wrapper"
[ "$(sum "$L/qcacld/wpa_supplicant")" = "$GL_SHA" ] || die "$L/qcacld/wpa_supplicant is not GL's binary"
grep -q " /usr/sbin/wpa_supplicant " "$MOUNTS" || die "the upstream swap is not bind-mounted"
hk=$(sum "$HOOK")
[ "$hk" = "$OLD_HOOK" ] || [ "$hk" = "$PREV_HOOK" ] || [ "$hk" = "$(want wpa-roam.init)" ] ||
    die "$HOOK is none of the known boot hooks ($hk)"

# backups on the router (the laptop keeps the same files, sha256-checked)
mkdir -p "$B/backup"
if [ "$up" = "$OLD" ] && [ "$(sum "$B/backup/wpa_supplicant-unpatched")" != "$OLD" ]; then
    cp -p "$L/upstream/wpa_supplicant" "$B/backup/wpa_supplicant-unpatched"
fi
[ "$(sum "$B/backup/wpa_supplicant-unpatched")" = "$OLD" ] || die "no verified backup of the unpatched build"
if [ "$up" = "$PREV" ] && [ "$(sum "$B/backup/wpa_supplicant-patched-1")" != "$PREV" ]; then
    cp -p "$L/upstream/wpa_supplicant" "$B/backup/wpa_supplicant-patched-1"
fi
[ "$up" != "$PREV" ] || [ "$(sum "$B/backup/wpa_supplicant-patched-1")" = "$PREV" ] ||
    die "no verified backup of the first patched build"
if [ "$hk" = "$OLD_HOOK" ] && [ "$(sum "$B/backup/wpa-roam.init")" != "$OLD_HOOK" ]; then
    cp -p "$HOOK" "$B/backup/wpa-roam.init"
fi
[ "$hk" != "$OLD_HOOK" ] || [ "$(sum "$B/backup/wpa-roam.init")" = "$OLD_HOOK" ] ||
    die "no verified backup of the boot hook"

if [ "$hk" != "$(want wpa-roam.init)" ]; then
    cat "$B/wpa-roam.init" > "$HOOK" && [ "$(sum "$HOOK")" = "$(want wpa-roam.init)" ] ||
        die "writing $HOOK failed"
fi
echo "apply: boot hook accepts all three builds"

if [ "$up" != "$NEW" ]; then
    install_rename "$B/wpa_supplicant" "$L/upstream/wpa_supplicant" &&
        [ "$(sum "$L/upstream/wpa_supplicant")" = "$NEW" ] ||
        die "installing the patched build failed; the unpatched one is in $B/backup"
fi
echo "apply: $L/upstream/wpa_supplicant is the patched build"
