#!/bin/sh
# Sandbox test of router/apply.sh and router/revert.sh --no-restart with the
# real files: the running and new supplicant builds, the wrapper, GL's binary,
# both boot hooks, and repeater.lua v2 and v3 from the patcher. logger is a
# no-op. usage: apply-revert-test.sh <shell>...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
M=$(dirname "$H")
W=$M/wpa-supplicant-roam
CUR=ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033
NEW=231e12194adf8b06a2e67baa8af33f42a2df752be1d128da878caee0e6f70b02
CUR_HOOK=2bd36e1ac1047c9f7e5ce856b6319d5d06725223eef5d5d7b8895260f0b81063
REP_V2=5a76707775bfef92e9724fc03c2d1cff46784b9b8a0ef6f26454777186de58b3
REP_V3=66e9c334607cba8af7dc7b86845ee0f5672c02d9d47c234842aae0921d5f82d7
VENDOR_V2=4e111925f1d2be33d5f3b0d2fe2caa927b7e4f94538c919cf1d0a77ed952b477
T=$(mktemp -d)
trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/v2" "$T/v3"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/bin/logger"
python3 -I "$M/gl-repeater-patches/patch_glrepeater.py" --keep-ap "$M/gl-repeater-patches/orig" "$T/v2" > /dev/null
python3 -I "$M/gl-repeater-patches/patch_glrepeater.py" --keep-ap --gw-count "$M/gl-repeater-patches/orig" "$T/v3" > /dev/null
NEW_HOOK=$(sha256sum "$M/stationary-roam/router/wpa-roam.init" | cut -d' ' -f1)
fails=0
sum() { sha256sum "$1" | cut -d' ' -f1; }
check() { # name, condition... (compound conditions go through eval)
    n=$1
    shift
    if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi
}
fresh() { # the router at 14:45: build CUR, three-build hook, fixes 2-5
    chmod -R u+w "$T/r" 2>/dev/null
    rm -rf "$T/r" "$T/flags"
    mkdir -p "$T/r/B" "$T/r/L/upstream" "$T/r/L/qcacld" "$T/r/gl" "$T/flags"
    cp "$W/out/wpa_supplicant" "$M/stationary-roam/router/wpa-roam.init" "$T/v3/repeater.lua" \
        "$H/router/"*.sh "$T/r/B/"
    (cd "$T/r/B" && sha256sum wpa_supplicant wpa-roam.init repeater.lua > payload.sha256)
    cp "$W/backup/wpa_supplicant-2.12.1-patched-2" "$T/r/L/upstream/wpa_supplicant"
    cp "$W/router/wpa_supplicant.wrapper" "$T/r/L/wpa_supplicant"
    cp "$W/backup/wpa_supplicant.gl-qcacld-1.0-1" "$T/r/L/qcacld/wpa_supplicant"
    cp "$H/test/fixtures/wpa-roam.init.three-builds" "$T/r/hook"
    cp "$T/v2/repeater.lua" "$T/v2/repeater-vendor.lua" "$T/r/gl/"
    echo "overlayfs:/overlay/rootfs-upper /usr/sbin/wpa_supplicant overlay rw 0 0" > "$T/r/mounts"
}
run() { # script [args...]
    s=$1
    shift
    PATH=$T/bin:$PATH RF_LIB=$T/r/B/lib.sh RF_B=$T/r/B RF_L=$T/r/L RF_HOOK=$T/r/hook \
        RF_GLDIR=$T/r/gl RF_MOUNTS=$T/r/mounts RF_FLAGS=$T/flags \
        $SH "$T/r/B/$s" "$@" > "$T/out" 2>&1
}
state() { # upstream hook repeater as short names
    u=$(sum "$T/r/L/upstream/wpa_supplicant")
    h=$(sum "$T/r/hook")
    g=$(sum "$T/r/gl/repeater.lua")
    case "$u" in "$CUR") u=cur ;; "$NEW") u=new ;; esac
    case "$h" in "$CUR_HOOK") h=hook3 ;; "$NEW_HOOK") h=hook4 ;; esac
    case "$g" in "$REP_V2") g=v2 ;; "$REP_V3") g=v3 ;; esac
    echo "$u $h $g"
}
refuses() { # name, then the state must be unchanged and no file written
    run apply.sh
    rc=$?
    check "apply refuses: $1" eval '[ $rc -ne 0 ] && [ "$(state)" = "cur hook3 v2" ] && [ ! -e "$T/r/B/backup" ]'
}

# stubs for restore_aps: uci answers from the router's wireless config, iw
# reports an AP interface for each name in $T/aps-up, and wifi multi_up adds
# its interface there unless $T/wifi-fails exists
cat > "$T/bin/uci" <<EOF2
#!/bin/sh
[ "\$1" = -q ] && shift
case "\$1" in
    show) grep "^\$2\\." "$H/test/fixtures/uci-wireless.txt" ;;
    get) sed -n "s/^\$2='\\(.*\\)'\$/\\1/p" "$H/test/fixtures/uci-wireless.txt" ;;
esac
EOF2
cat > "$T/bin/iw" <<EOF2
#!/bin/sh
grep -qx "\$2" "$T/aps-up" 2>/dev/null || exit 1
printf 'Interface %s\\n\\ttype AP\\n' "\$2"
EOF2
cat > "$T/bin/wifi" <<EOF2
#!/bin/sh
echo "wifi \$*" >> "$T/wifi-calls"
[ -e "$T/wifi-fails" ] || echo "\$3" >> "$T/aps-up"
exit 1
EOF2
chmod 755 "$T/bin/uci" "$T/bin/iw" "$T/bin/wifi"
restore() { # aps that are up..., then run restore_aps from lib.sh
    printf '%s\n' "$@" > "$T/aps-up"
    rm -f "$T/wifi-calls"
    PATH=$T/bin:$PATH RF_WIFI=$T/bin/wifi RF_B=$T/r/B $SH -c ". '$H/router/lib.sh'; restore_aps" > "$T/out" 2>&1
}

for SH in "$@"; do
    fresh
    restore wlan0 wlan1 wlan4
    check "restore_aps: all enabled APs up, nothing started" [ ! -e "$T/wifi-calls" ]
    restore wlan0 wlan4
    check "restore_aps: starts the missing 5 GHz AP only" eval '[ "$(cat "$T/wifi-calls")" = "wifi multi_up wifi1 wlan1" ] && grep -q "AP wlan1 is up" "$T/out"'
    restore wlan4
    check "restore_aps: both missing APs, never the disabled ones" eval '[ "$(sort "$T/wifi-calls" | tr "\n" "|")" = "wifi multi_up wifi0 wlan0|wifi multi_up wifi1 wlan1|" ]'
    touch "$T/wifi-fails"
    restore wlan0 wlan4
    check "restore_aps: reports an AP that stays down" grep -q "AP wlan1 is still down" "$T/out"
    rm -f "$T/wifi-fails"
    check "fixture: the router before (cur hook3 v2)" [ "$(state)" = "cur hook3 v2" ]
    run apply.sh
    check "apply succeeds" [ $? -eq 0 ]
    check "apply installs new hook4 v3" [ "$(state)" = "new hook4 v3" ]
    check "apply keeps the vendor module" [ "$(sum "$T/r/gl/repeater-vendor.lua")" = "$VENDOR_V2" ]
    check "apply backs up the running build, hook and v2" eval '[ "$(sum "$T/r/B/backup/wpa_supplicant-patched-2")" = "$CUR" ] && [ "$(sum "$T/r/B/backup/wpa-roam.init")" = "$CUR_HOOK" ] && [ "$(sum "$T/r/B/backup/repeater.lua.v2")" = "$REP_V2" ]'
    check "apply leaves no temp file" eval '[ -z "$(find "$T/r" -name "*.rf-tmp")" ]'
    run apply.sh
    rc=$?
    check "apply again succeeds, no change" eval '[ $rc -eq 0 ] && [ "$(state)" = "new hook4 v3" ]'
    run revert.sh test --no-restart
    rc=$?
    check "revert restores cur and v2, keeps hook4" eval '[ $rc -eq 0 ] && [ "$(state)" = "cur hook4 v2" ]'
    check "revert sets its flag" [ -e "$T/flags/roam-fixes-2-reverted" ]
    run revert.sh test --no-restart
    rc=$?
    check "revert again changes nothing" eval '[ $rc -eq 0 ] && [ "$(state)" = "cur hook4 v2" ]'
    run apply.sh
    rc=$?
    check "apply after revert" eval '[ $rc -eq 0 ] && [ "$(state)" = "new hook4 v3" ]'

    fresh; echo x >> "$T/r/B/wpa_supplicant"; refuses "payload binary fails its sha256"
    fresh; cp "$W/backup/wpa_supplicant-2.12.1-unpatched" "$T/r/L/upstream/wpa_supplicant"
    run apply.sh
    rc=$?
    check "apply refuses: unpatched build installed" eval '[ $rc -ne 0 ] && [ ! -e "$T/r/B/backup" ]'
    fresh; echo x >> "$T/r/L/wpa_supplicant"; refuses "wrapper differs"
    fresh; echo x >> "$T/r/L/qcacld/wpa_supplicant"; refuses "GL's copy differs"
    fresh; : > "$T/r/mounts"; refuses "no bind mount"
    fresh; echo "# x" >> "$T/r/hook"
    run apply.sh
    rc=$?
    check "apply refuses: unknown hook" eval '[ $rc -ne 0 ] && [ ! -e "$T/r/B/backup" ]'
    fresh; cp "$M/gl-repeater-patches/orig/repeater.lua" "$T/r/gl/repeater.lua"
    run apply.sh
    rc=$?
    check "apply refuses: GL's original repeater.lua" eval '[ $rc -ne 0 ] && [ ! -e "$T/r/B/backup" ]'
    fresh; echo x >> "$T/r/gl/repeater-vendor.lua"; refuses "vendor module differs"

    # a failure at the last step: the gl directory is read-only
    fresh; chmod 555 "$T/r/gl"
    run apply.sh
    rc=$?
    check "apply fails when repeater.lua cannot be written" eval '[ $rc -ne 0 ] && [ "$(state)" = "new hook4 v2" ]'
    chmod 755 "$T/r/gl"
    run revert.sh apply-failed --no-restart
    rc=$?
    check "revert after the failed apply restores cur" eval '[ $rc -eq 0 ] && [ "$(state)" = "cur hook4 v2" ]'
done
exit $fails
