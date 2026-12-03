#!/bin/sh
# Extract the patched functions from the original and patched modules and run
# the behaviour tests with stock Lua 5.4. Run from anywhere; needs python3, lua 5.4.
# "patched" is the committed fixes 2-4; "keepap" is built here with
# patch_glrepeater.py --keep-ap (fixes 2-5).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 -I "$root/patch_glrepeater.py" --keep-ap "$root/orig" "$work/keepap" > /dev/null

for kind in orig patched keepap; do
    src=$root/$kind
    [ "$kind" = keepap ] && src=$work/keepap
    python3 -I "$here/extract_proto.py" "$src/repeater.lua" 826 950 "$work/$kind-check_status.luac"
    python3 -I "$here/extract_proto.py" "$src/repeater-vendor.lua" 759 849 "$work/$kind-listen_event.luac"
    python3 -I "$here/extract_proto.py" "$src/repeater-vendor.lua" 504 590 "$work/$kind-disconnect.luac"
    python3 -I "$here/extract_proto.py" "$src/repeater.lua" 351 449 "$work/$kind-inactivity_check.luac"
done

# fix 5 must leave the functions of fixes 2 and 3 byte-identical
for fn in check_status listen_event; do
    cmp "$work/patched-$fn.luac" "$work/keepap-$fn.luac"
done
echo "keepap: check_status and listen_event identical to patched"

lua -v
lua "$here/test_patches.lua" "$work"
