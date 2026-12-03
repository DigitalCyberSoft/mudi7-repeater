#!/bin/sh
# Write disassembly diffs of the functions the patches change, so the changes
# can be read without GL's files:
#   diffs/fixes-2-4.diff  GL's original -> fixes 2-4 (installed 2026-12-01)
#   diffs/fix-5.diff      fixes 2-4 -> fixes 2-5 (--keep-ap, 2026-12-03)
#   diffs/fix-6.diff      fixes 2-5 -> fixes 2-6 (--keep-ap --gw-count, 2026-12-03)
# Each changed function is extracted on its own (tests/extract_proto.py) and
# listed with stock luac 5.4 (luac -p -l -l: -p, or luac also writes
# luac.out; memory addresses removed); the diffs keep 3 lines of context. No
# other function in either module changes.
# Needs orig/ (see the README), python3, luac 5.4 and GNU diff.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 -I "$here/patch_glrepeater.py" "$here/orig" "$work/v1" > /dev/null
python3 -I "$here/patch_glrepeater.py" --keep-ap "$here/orig" "$work/v2" > /dev/null
python3 -I "$here/patch_glrepeater.py" --keep-ap --gw-count "$here/orig" "$work/v3" > /dev/null
(cd "$work/v1" && sha256sum -c --quiet --ignore-missing "$here/router/patched.sha256")
(cd "$work/v2" && sha256sum -c --quiet "$here/../stationary-roam/v2.sha256")
echo "66e9c334607cba8af7dc7b86845ee0f5672c02d9d47c234842aae0921d5f82d7  repeater.lua" |
    (cd "$work/v3" && sha256sum -c --quiet)

# listing of one function: $1 = module dir, $2 = module, $3/$4 = its lines
list() {
    python3 -I "$here/tests/extract_proto.py" "$1/$2" "$3" "$4" "$work/fn.luac"
    luac -p -l -l "$work/fn.luac" | sed -E 's/ (at|for) 0x[0-9a-f]+//; s/; 0x[0-9a-f]+$/; (nested function)/'
}

# $1/$2 = old/new module dir, $3/$4 = old/new label, $5 = module,
# $6/$7 = the function's lines, $8 = title
fdiff() {
    list "$1" "$5" "$6" "$7" > "$work/a"
    list "$2" "$5" "$6" "$7" > "$work/b"
    printf '\n# %s (%s:%s-%s)\n' "$8" "$5" "$6" "$7"
    rc=0
    diff -U3 --label "$5:$6-$7 $3" --label "$5:$6-$7 $4" "$work/a" "$work/b" || rc=$?
    # 1 means the listings differ, which is expected; 0 would mean no change
    if [ "$rc" -ne 1 ]; then
        echo "make-diffs: diff of $5:$6-$7 exited $rc" >&2
        exit 1
    fi
}

mkdir -p "$here/diffs"
{
    echo "# GL's original -> fixes 2-4: disassembly diffs of the changed functions"
    echo "# (make-diffs.sh; luac 5.4 -l -l, 3 lines of context)"
    fdiff "$here/orig" "$work/v1" "GL original" "fixes 2-4" repeater-vendor.lua 798 846 \
        "fix 2: listen_event's event handler accepts disconnects from the AP in use"
    fdiff "$here/orig" "$work/v1" "GL original" "fixes 2-4" repeater.lua 826 950 \
        "fix 3: check_status keeps the connect timeout across empty wake-ups"
    fdiff "$here/orig" "$work/v1" "GL original" "fixes 2-4" repeater-vendor.lua 504 590 \
        "fix 4: disconnect stops the STA supplicant first"
} > "$here/diffs/fixes-2-4.diff"
{
    echo "# fixes 2-4 -> fixes 2-5: disassembly diffs of the changed functions"
    echo "# (make-diffs.sh; luac 5.4 -l -l, 3 lines of context)"
    fdiff "$work/v1" "$work/v2" "fixes 2-4" "fixes 2-5" repeater.lua 351 449 \
        "fix 5: the gateway check marks the network around its reconnect"
    fdiff "$work/v1" "$work/v2" "fixes 2-4" "fixes 2-5" repeater-vendor.lua 504 590 \
        "fix 5: disconnect skips the AP restart for a marked network"
} > "$here/diffs/fix-5.diff"
{
    echo "# fixes 2-5 -> fixes 2-6: disassembly diffs of the changed functions"
    echo "# (make-diffs.sh; luac 5.4 -l -l, 3 lines of context)"
    fdiff "$work/v2" "$work/v3" "fixes 2-5" "fixes 2-6" repeater.lua 351 449 \
        "fix 6: the gateway check counts a missing wwan gateway as a failed check"
} > "$here/diffs/fix-6.diff"
echo "make-diffs: wrote diffs/fixes-2-4.diff, diffs/fix-5.diff and diffs/fix-6.diff"
