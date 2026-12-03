#!/bin/sh
# Put GL's original gl-repeater files back and restart gl-repeater.
# Only replaces a live file that is exactly the patched version; anything else
# (for example a newer GL package) is left alone and reported.
# Usage: revert.sh [reason]
B=/root/gl-repeater-patch-20261201
FILES="repeater.lua:/usr/local/lib/lua/5.4/gl/repeater.lua
repeater-vendor.lua:/usr/local/lib/lua/5.4/gl/repeater-vendor.lua
wpa_supplicant.sh:/lib/wifi/wpa_supplicant.sh"
reason=${1:-manual}
rc=0

sum() { sha256sum "$1" | cut -d' ' -f1; }
want() { awk -v n="$2" '$2 == n {print $1}' "$B/$1.sha256"; }

for pair in $FILES; do
    name=${pair%%:*} dst=${pair#*:}
    live=$(sum "$dst")
    [ "$live" = "$(want orig "$name")" ] && continue
    if [ "$live" != "$(want patched "$name")" ]; then
        echo "revert: $dst matches neither GL's original nor the patch; left alone" >&2
        rc=1
        continue
    fi
    if ! { cp -p "$dst" "$dst.glrep-tmp" && cat "$B/orig/$name" > "$dst.glrep-tmp" &&
           mv "$dst.glrep-tmp" "$dst"; }; then
        echo "revert: failed to restore $dst" >&2
        rc=1
        continue
    fi
    [ "$(sum "$dst")" = "$(want orig "$name")" ] || { echo "revert: $dst hash mismatch" >&2; rc=1; }
done

touch /tmp/glrep-patch-reverted
/etc/init.d/repeater restart
logger -t gl-repeater-patch "reverted to GL originals ($reason), rc=$rc"
echo "$(date '+%F %T') revert ($reason) done, rc=$rc"
exit $rc
