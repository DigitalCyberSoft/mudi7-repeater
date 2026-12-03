#!/bin/sh
# Sandbox test of router/apply.sh and router/revert.sh --no-restart with the
# real files: GL's binary, the wrapper, both upstream builds and both hooks.
# logger is a no-op. usage: apply-revert-test.sh <shell>...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
M=$(dirname "$H")
W=$M/wpa-supplicant-roam
OLD=380fde74e469200d5640a84fc48645e8ed5ab5e4ba5c955b3259e7b804cae522
PREV=75e366e75388bfdc33394845ef996d248501a6a681530482d2cb2ce177c66bee
NEW=ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033
OLD_HOOK=189e3d798396abe4f044d36de80df19cda6711ad5d35da008b17cee0997a58d1
PREV_HOOK=48c2c6648f6700000359535c0505bffce3a7cc8c1d02a77c379b5a0b75ac0e2d
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/bin/logger"
cp "$H/test/fixtures/wpa-roam.init.one-build" "$T/old-hook"
fails=0
sum() { sha256sum "$1" | cut -d' ' -f1; }
check() { # name, condition...
    n=$1
    shift
    if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi
}
fresh() { # router state before the swap
    rm -rf "$T/r"
    mkdir -p "$T/r/B" "$T/r/L/upstream" "$T/r/L/qcacld"
    # the build this kit deploys; out/ holds a later build since 2026-12-03 14:55
    cp "$W/backup/wpa_supplicant-2.12.1-patched-2" "$T/r/B/wpa_supplicant"
    cp "$M/stationary-roam/router/wpa-roam.init" "$H/router/"*.sh "$T/r/B/"
    (cd "$T/r/B" && sha256sum wpa_supplicant wpa-roam.init > payload.sha256)
    cp "$W/backup/wpa_supplicant-2.12.1-unpatched" "$T/r/L/upstream/wpa_supplicant"
    cp "$W/router/wpa_supplicant.wrapper" "$T/r/L/wpa_supplicant"
    cp "$W/backup/wpa_supplicant.gl-qcacld-1.0-1" "$T/r/L/qcacld/wpa_supplicant"
    cp "$T/old-hook" "$T/r/hook"
    echo "overlayfs:/overlay/rootfs-upper /usr/sbin/wpa_supplicant overlay rw 0 0" > "$T/r/mounts"
}
fresh_prev() { # the router at 13:30: first patched build, two-build hook
    fresh
    cp "$W/backup/wpa_supplicant-2.12.1-patched-1" "$T/r/L/upstream/wpa_supplicant"
    cp "$H/test/fixtures/wpa-roam.init.two-builds" "$T/r/hook"
    mkdir -p "$T/r/B/backup"
    cp "$W/backup/wpa_supplicant-2.12.1-unpatched" "$T/r/B/backup/wpa_supplicant-unpatched"
}
run() { # script args...
    s=$1
    shift
    SF_B=$T/r/B SF_L=$T/r/L SF_HOOK=$T/r/hook SF_MOUNTS=$T/r/mounts SF_LIB=$T/r/B/lib.sh \
        PATH="$T/bin:$PATH" "$SH" "$T/r/B/$s" "$@" > "$T/out" 2>&1
}
state() { echo "$(sum "$T/r/L/upstream/wpa_supplicant") $(sum "$T/r/hook")"; }

for SH in "$@"; do
    fresh
    [ "$(sum "$T/r/hook")" = "$OLD_HOOK" ] || { echo "setup: old hook is not $OLD_HOOK"; exit 99; }
    newhook=$(sum "$M/stationary-roam/router/wpa-roam.init")
    ino=$(ls -i "$T/r/L/upstream/wpa_supplicant" | cut -d' ' -f1)
    run apply.sh; rc=$?
    check "apply succeeds" [ $rc = 0 ]
    check "binary is the patched build" [ "$(sum "$T/r/L/upstream/wpa_supplicant")" = "$NEW" ]
    check "binary replaced by rename (new inode)" [ "$(ls -i "$T/r/L/upstream/wpa_supplicant" | cut -d' ' -f1)" != "$ino" ]
    check "binary keeps its mode" [ -x "$T/r/L/upstream/wpa_supplicant" ]
    check "hook accepts both builds" [ "$(sum "$T/r/hook")" = "$newhook" ]
    check "unpatched build backed up" [ "$(sum "$T/r/B/backup/wpa_supplicant-unpatched")" = "$OLD" ]
    check "old hook backed up" [ "$(sum "$T/r/B/backup/wpa-roam.init")" = "$OLD_HOOK" ]
    before=$(state)
    run apply.sh; rc=$?
    same=no; [ $rc = 0 ] && [ "$(state)" = "$before" ] && same=yes
    check "repeat apply succeeds and changes nothing" [ $same = yes ]
    run revert.sh test --no-restart; rc=$?
    check "revert succeeds" [ $rc = 0 ]
    check "revert puts the unpatched build back" [ "$(sum "$T/r/L/upstream/wpa_supplicant")" = "$OLD" ]
    check "revert keeps the hook that accepts both" [ "$(sum "$T/r/hook")" = "$newhook" ]
    run apply.sh; rc=$?
    again=no; [ $rc = 0 ] && [ "$(sum "$T/r/L/upstream/wpa_supplicant")" = "$NEW" ] && again=yes
    check "apply after revert succeeds" [ $again = yes ]

    fresh_prev
    [ "$(sum "$T/r/hook")" = "$PREV_HOOK" ] || { echo "setup: two-build hook is not $PREV_HOOK"; exit 99; }
    run apply.sh; rc=$?
    check "from the first patched build: apply succeeds" [ $rc = 0 ]
    check "from the first patched build: binary is the new build" [ "$(sum "$T/r/L/upstream/wpa_supplicant")" = "$NEW" ]
    check "from the first patched build: it is backed up" [ "$(sum "$T/r/B/backup/wpa_supplicant-patched-1")" = "$PREV" ]
    check "from the first patched build: hook accepts all three" [ "$(sum "$T/r/hook")" = "$newhook" ]
    run revert.sh test --no-restart; rc=$?
    back=no; [ $rc = 0 ] && [ "$(sum "$T/r/L/upstream/wpa_supplicant")" = "$OLD" ] && back=yes
    check "from the first patched build: revert gives the unpatched build" [ $back = yes ]
    fresh_prev
    rm "$T/r/B/backup/wpa_supplicant-unpatched"
    before=$(state)
    run apply.sh; rc=$?
    check "from the first patched build without the unpatched backup: refuses" [ $rc != 0 ]
    check "nothing changed after that refusal" [ "$(state)" = "$before" ]

    for case in unknown-binary unknown-hook no-mount bad-payload; do
        fresh
        case $case in
            unknown-binary) cp "$W/router/wpa_supplicant.wrapper" "$T/r/L/upstream/wpa_supplicant" ;;
            unknown-hook) echo "# other" >> "$T/r/hook" ;;
            no-mount) : > "$T/r/mounts" ;;
            bad-payload) echo x >> "$T/r/B/wpa_supplicant" ;;
        esac
        before=$(state)
        run apply.sh; rc=$?
        check "refuses $case" [ $rc != 0 ]
        check "nothing changed after refusing $case" [ "$(state)" = "$before" ]
    done
done
exit $fails
