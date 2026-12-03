#!/bin/sh
# Install the wpa-roam wrapper and binaries under /usr/lib/wpa-roam and
# bind-mount the wrapper over /usr/sbin/wpa_supplicant.
# Refuses, changing nothing, unless /usr/sbin/wpa_supplicant is GL's binary,
# the payload matches payload.sha256, there is space, and upstream parses the
# live STA config. The mount is the last step. Restarts nothing (deploy.sh does).
B=/root/wpa-roam-20261202
L=/usr/lib/wpa-roam
T=/usr/sbin/wpa_supplicant
# wpa-supplicant-qcacld 1.0-1, recorded 2026-12-01
GL_SHA=f325582fdb0b982867a94dcae3ed1a8bbc06839da1a2204df8a5fb354ae57508

sum() { sha256sum "$1" | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$B/payload.sha256"; }
mounted() { grep -q " $T " /proc/mounts; }
die() { echo "apply: $*; refusing" >&2; exit 1; }

if mounted; then
    echo "apply: $T is already bind-mounted"
    exit 0
fi
[ "$(sum "$T")" = "$GL_SHA" ] || die "$T is not GL's wpa-supplicant-qcacld 1.0-1 binary"
for f in wpa_supplicant.upstream wpa_supplicant.wrapper; do
    [ "$(sum "$B/$f")" = "$(want $f)" ] || die "$B/$f does not match payload.sha256"
done

# the static binary is about 6.6 MiB and GL's copy 2.4 MiB. BusyBox df puts
# a long filesystem name (overlayfs:/overlay/rootfs-upper) on its own line,
# so take Available as the third field from the end of the last line.
avail=$(df -k /usr/lib | awk 'END {print $(NF - 2)}')
[ "${avail:-0}" -ge 12288 ] || die "only ${avail:-?} KiB free under /usr/lib"

sta=$(uci -q get wireless.sta.ifname)
conf=/data/vendor/wifi/wpa_supplicant-$sta.conf
[ -n "$sta" ] && [ -f "$conf" ] || die "no live STA config ($conf)"
to=
command -v timeout >/dev/null 2>&1 && to="timeout 10"
out=$($to "$B/wpa_supplicant.upstream" -d -c "$conf" -i wpa-roam-chk -D nl80211 2>&1)
case "$out" in
    *"Failed to read or parse configuration"*)
        echo "$out" | grep -E '^Line [0-9]+:' >&2
        die "upstream cannot parse the live config $conf (the wrapper would start GL's build anyway)" ;;
    *"Priority group"*) echo "apply: upstream parses $conf" ;;
    *) die "upstream dry run gave no parse result for $conf" ;;
esac

mkdir -p "$L/upstream" "$L/qcacld" || die "cannot create $L"
cp "$B/wpa_supplicant.upstream" "$L/upstream/wpa_supplicant" &&
    cp "$T" "$L/qcacld/wpa_supplicant" &&
    cp "$B/wpa_supplicant.wrapper" "$L/wpa_supplicant" &&
    chmod 755 "$L" "$L/upstream" "$L/qcacld" "$L/wpa_supplicant" \
        "$L/upstream/wpa_supplicant" "$L/qcacld/wpa_supplicant" || die "copy to $L failed"
[ "$(sum "$L/upstream/wpa_supplicant")" = "$(want wpa_supplicant.upstream)" ] &&
    [ "$(sum "$L/wpa_supplicant")" = "$(want wpa_supplicant.wrapper)" ] &&
    [ "$(sum "$L/qcacld/wpa_supplicant")" = "$GL_SHA" ] || die "hash mismatch under $L"

mount -o bind "$L/wpa_supplicant" "$T" || die "bind mount failed"
mounted || die "bind mount not visible in /proc/mounts"
echo "apply: $T now runs $L/wpa_supplicant"
