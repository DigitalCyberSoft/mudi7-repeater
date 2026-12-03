#!/bin/sh
# Install the 2026-12-01 Mudi 7 gl-repeater patches over GL's original files.
# Refuses unless every live file is GL's original or already patched, and
# unless the saved originals and patched files match their recorded hashes.
# Does not restart gl-repeater (deploy.sh does).
B=/root/gl-repeater-patch-20261201
FILES="repeater.lua:/usr/local/lib/lua/5.4/gl/repeater.lua
repeater-vendor.lua:/usr/local/lib/lua/5.4/gl/repeater-vendor.lua
wpa_supplicant.sh:/lib/wifi/wpa_supplicant.sh"

sum() { sha256sum "$1" | cut -d' ' -f1; }
want() { awk -v n="$2" '$2 == n {print $1}' "$B/$1.sha256"; }

for pair in $FILES; do
    name=${pair%%:*} dst=${pair#*:}
    for kind in orig patched; do
        if [ "$(sum "$B/$kind/$name")" != "$(want $kind "$name")" ]; then
            echo "apply: $B/$kind/$name does not match $kind.sha256; refusing" >&2
            exit 1
        fi
    done
    live=$(sum "$dst")
    if [ "$live" != "$(want orig "$name")" ] && [ "$live" != "$(want patched "$name")" ]; then
        echo "apply: $dst is neither GL's original nor the patched file; refusing" >&2
        exit 1
    fi
done

for pair in $FILES; do
    name=${pair%%:*} dst=${pair#*:}
    [ "$(sum "$dst")" = "$(want patched "$name")" ] && continue
    # cp -p keeps the live file's owner and mode on the replacement
    if ! { cp -p "$dst" "$dst.glrep-tmp" && cat "$B/patched/$name" > "$dst.glrep-tmp" &&
           mv "$dst.glrep-tmp" "$dst"; }; then
        echo "apply: failed to install $dst" >&2
        exit 1
    fi
    if [ "$(sum "$dst")" != "$(want patched "$name")" ]; then
        echo "apply: $dst hash mismatch after install" >&2
        exit 1
    fi
done
echo "apply: patched files in place"
