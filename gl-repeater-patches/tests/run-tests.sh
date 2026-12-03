#!/bin/sh
# Extract the patched functions from the original and patched modules and run
# the behaviour tests with stock Lua 5.4. Run from anywhere; needs python3, lua 5.4.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for kind in orig patched; do
    python3 -I "$here/extract_proto.py" "$root/$kind/repeater.lua" 826 950 "$work/$kind-check_status.luac"
    python3 -I "$here/extract_proto.py" "$root/$kind/repeater-vendor.lua" 759 849 "$work/$kind-listen_event.luac"
    python3 -I "$here/extract_proto.py" "$root/$kind/repeater-vendor.lua" 504 590 "$work/$kind-disconnect.luac"
done

lua -v
lua "$here/test_patches.lua" "$work"
