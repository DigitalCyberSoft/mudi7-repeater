#!/bin/sh
# Sandbox tests of make-patch.sh and the router scripts (the S09 hook, check.sh,
# apply.sh, revert.sh) with the real stock and patched modules. logger, mount,
# sync, sleep, reboot, start-stop-daemon and iw are stubs; each call is
# recorded as one line in $T/calls, starting with the command name.
# usage: test.sh <shell>...   exit: number of failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
STOCK=$H/backup/wlan.ko-gl-4.10.4
FIX_SHA=cfca17772517e5ef056aed8b34506c61d8fd855380dd753ae5e17a23c92979f7
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
sum() { sha256sum "$1" | cut -d' ' -f1; }
check() { # name, condition... (compound conditions go through eval)
    n=$1
    shift
    if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi
}
called() { grep -q -- "^$1" "$T/calls"; }
not_called() { ! grep -q -- "^$1" "$T/calls"; }
mode_is() { [ "$(cat "$T/r/D/mode" 2>/dev/null)" = "$1" ]; }
no_mode() { [ ! -e "$T/r/D/mode" ]; }
logged() { grep -q -- "^[0-9.]* $1" "$T/r/D/boot.log" 2>/dev/null; }

mkdir -p "$T/bin" "$T/out"
for c in logger mount sync sleep reboot start-stop-daemon hook-enable; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\nexit ${STUB_RC:-0}\n' "$c" "$T" > "$T/bin/$c"
done
# only mount honours STUB_RC
sed -i 's/exit ${STUB_RC:-0}/exit 0/' "$T/bin/logger" "$T/bin/sync" "$T/bin/sleep" \
    "$T/bin/reboot" "$T/bin/start-stop-daemon" "$T/bin/hook-enable"
# iw: "dev" lists the STA and an AP; "dev <sta> link" answers $IW_LINK
cat > "$T/bin/iw" <<EOF
#!/bin/sh
if [ "\$*" = dev ]; then
    printf 'phy#1\n\tInterface wlan3\n\t\ttype managed\n\tInterface wlan0\n\t\ttype AP\n'
else
    echo "\${IW_LINK:-Not connected.}"
fi
EOF
chmod 755 "$T/bin/"*
P=$T/bin:$PATH
CONNECTED="Connected to 02:00:00:0b:00:01 (on wlan3)"

# router with the stock module at T and the patched one installed in D
fresh() {
    rm -rf "$T/r"
    mkdir -p "$T/r/D" "$T/r/lib"
    : > "$T/calls"
    ln -s "$STOCK" "$T/r/lib/wlan.ko"
    ln -s "$T/out/wlan.ko" "$T/r/D/wlan.ko"
    echo "overlayfs:/overlay/rootfs-upper /usr/sbin/wpa_supplicant overlay rw 0 0" > "$T/r/mounts"
}
hook() { # $1: exit code of mount; runs the hook's start() against the sandbox
    PATH=$P STUB_RC=${1:-0} $SH -c ". '$H/router/wlan-fix.init'; D='$T/r/D'; T='$T/r/lib/wlan.ko'; MOUNTS='$T/r/mounts'; start"
}
chk() { # $1: iw link answer; check.sh with LIMIT 30 s (three polls)
    PATH=$P IW_LINK=$1 WF_D=$T/r/D WF_LIMIT=30 WF_MODULES=$T/r/modules $SH "$H/router/check.sh"
}
apply() {
    : > "$T/calls"
    PATH=$P WF_B=$T/a/B WF_D=$T/a/D WF_T=$T/a/lib/wlan.ko WF_HOOK=$T/a/etc/wlan-fix \
        WF_MOUNTS=$T/a/mounts WF_ENABLE=hook-enable $SH "$H/router/apply.sh" > /dev/null 2>&1
}

for SH in "$@"; do
    # make-patch.sh
    rm -f "$T/out/wlan.ko"
    PATH=$P $SH "$H/make-patch.sh" "$STOCK" "$T/out/wlan.ko" > /dev/null
    check "make-patch: output is the patched module" [ "$(sum "$T/out/wlan.ko" 2>/dev/null)" = "$FIX_SHA" ]
    check "make-patch: exactly one byte differs" [ "$(cmp -l "$STOCK" "$T/out/wlan.ko" | wc -l)" -eq 1 ]
    head -c 1000 "$STOCK" > "$T/short"
    PATH=$P $SH "$H/make-patch.sh" "$T/short" "$T/bad.ko" > /dev/null 2>&1
    rc=$?
    check "make-patch: refuses another input" eval '[ $rc -ne 0 ] && [ ! -e "$T/bad.ko" ]'

    # S09 hook
    fresh; hook
    check "hook: no mode file, nothing happens" eval '[ ! -s "$T/calls" ] && no_mode && [ ! -e "$T/r/D/boot.log" ]'
    fresh; echo off > "$T/r/D/mode"; hook
    check "hook: mode off, nothing happens" eval '[ ! -s "$T/calls" ] && mode_is off'
    fresh; echo trial > "$T/r/D/mode"; hook
    check "hook: trial mounts the patched module" called "mount -o bind $T/r/D/wlan.ko $T/r/lib/wlan.ko"
    check "hook: trial marks the boot" mode_is trial-booted
    check "hook: trial is recorded in boot.log" logged "boot: patched wlan.ko in place (mode trial)$"
    check "hook: trial starts check.sh" called "start-stop-daemon -S -b -m -p /var/run/wlan-fix-check.pid -x /bin/sh -- $T/r/D/check.sh"
    fresh; echo on > "$T/r/D/mode"; hook
    check "hook: on mounts" called "mount -o bind"
    check "hook: on stays on, no check" eval 'mode_is on && not_called start-stop-daemon'
    fresh; echo trial-booted > "$T/r/D/mode"; hook
    check "hook: unconfirmed trial sets off, no mount" eval 'mode_is off && not_called mount'
    check "hook: unconfirmed trial is logged" eval 'called "logger -t wlan-fix boot: the trial boot was never confirmed" && logged "boot: the trial boot was never confirmed"'
    fresh; echo on > "$T/r/D/mode"; rm "$T/r/lib/wlan.ko"; echo other > "$T/r/lib/wlan.ko"; hook
    check "hook: other stock module, no mount" eval 'not_called mount && called "logger -t wlan-fix boot: files differ"'
    fresh; echo on > "$T/r/D/mode"; rm "$T/r/D/wlan.ko"; echo other > "$T/r/D/wlan.ko"; hook
    check "hook: damaged patched module, no mount" eval 'not_called mount && mode_is on'
    fresh; echo trial > "$T/r/D/mode"; echo "x $T/r/lib/wlan.ko y" >> "$T/r/mounts"; hook
    check "hook: already mounted, nothing happens" eval '[ ! -s "$T/calls" ] && mode_is trial && [ ! -e "$T/r/D/boot.log" ]'
    fresh; echo trial > "$T/r/D/mode"; hook 1
    check "hook: failed mount leaves trial-booted, no check" eval 'mode_is trial-booted && not_called start-stop-daemon'
    check "hook: failed mount is logged" called "logger -t wlan-fix boot: bind mount failed"

    # check.sh
    fresh; echo trial-booted > "$T/r/D/mode"; echo "wlan 12394496 0 - Live 0x0 (O)" > "$T/r/modules"
    chk "$CONNECTED"
    check "check: healthy sets on, no reboot" eval 'mode_is on && not_called reboot'
    check "check: healthy is logged" eval 'called "logger -t wlan-fix check: Wi-Fi up 10 s after S09" && logged "check: Wi-Fi up 10 s after S09"'
    fresh; echo trial-booted > "$T/r/D/mode"; echo "wlan 12394496 0 - Live 0x0 (O)" > "$T/r/modules"
    chk ""
    check "check: STA never associated, off and reboot" eval 'mode_is off && called reboot'
    check "check: failure is recorded in boot.log" logged "check: Wi-Fi not up 30 s after S09"
    check "check: three polls before giving up" [ "$(grep -c "^sleep 10" "$T/calls")" -eq 3 ]
    fresh; echo trial-booted > "$T/r/D/mode"; : > "$T/r/modules"
    chk "$CONNECTED"
    check "check: no wlan module, off and reboot" eval 'mode_is off && called reboot'
    fresh; echo on > "$T/r/D/mode"; : > "$T/r/modules"
    chk ""
    check "check: mode changed meanwhile, no action" eval 'mode_is on && not_called reboot && not_called logger'

    # apply.sh
    rm -rf "$T/a"
    mkdir -p "$T/a/B" "$T/a/lib" "$T/a/etc"
    cp "$T/out/wlan.ko" "$H/router/check.sh" "$H/router/wlan-fix.init" "$T/a/B/"
    (cd "$T/a/B" && sha256sum wlan.ko check.sh wlan-fix.init > payload.sha256)
    ln -s "$STOCK" "$T/a/lib/wlan.ko"
    echo "overlayfs:/overlay/rootfs-upper /usr/sbin/wpa_supplicant overlay rw 0 0" > "$T/a/mounts.ok"
    { cat "$T/a/mounts.ok"; echo "x $T/a/lib/wlan.ko y"; } > "$T/a/mounts"
    apply
    rc=$?
    check "apply: refuses when already mounted" eval '[ $rc -ne 0 ] && [ ! -e "$T/a/D" ]'
    cp "$T/a/mounts.ok" "$T/a/mounts"
    echo corrupt >> "$T/a/B/check.sh"
    apply
    rc=$?
    check "apply: refuses a payload that fails its sha256" eval '[ $rc -ne 0 ] && [ ! -e "$T/a/D" ]'
    cp "$H/router/check.sh" "$T/a/B/check.sh"
    rm "$T/a/lib/wlan.ko"; echo other > "$T/a/lib/wlan.ko"
    apply
    rc=$?
    check "apply: refuses when the module is not the stock one" eval '[ $rc -ne 0 ] && [ ! -e "$T/a/D" ]'
    rm "$T/a/lib/wlan.ko"; ln -s "$STOCK" "$T/a/lib/wlan.ko"
    echo other > "$T/a/etc/wlan-fix"
    apply
    rc=$?
    check "apply: refuses to overwrite a different hook" eval '[ $rc -ne 0 ] && [ ! -e "$T/a/D" ]'
    rm "$T/a/etc/wlan-fix"
    apply
    rc=$?
    check "apply: succeeds" [ $rc -eq 0 ]
    check "apply: patched module installed" [ "$(sum "$T/a/D/wlan.ko" 2>/dev/null)" = "$FIX_SHA" ]
    check "apply: hook and check.sh installed" eval 'cmp -s "$T/a/etc/wlan-fix" "$H/router/wlan-fix.init" && cmp -s "$T/a/D/check.sh" "$H/router/check.sh"'
    check "apply: hook enabled" called "hook-enable $T/a/etc/wlan-fix"
    check "apply: mode trial" [ "$(cat "$T/a/D/mode" 2>/dev/null)" = trial ]
    echo on > "$T/a/D/mode"
    apply
    rc=$?
    check "apply: a rerun succeeds and sets trial again" eval '[ $rc -eq 0 ] && [ "$(cat "$T/a/D/mode")" = trial ]'

    # revert.sh
    : > "$T/calls"
    PATH=$P WF_D=$T/a/D $SH "$H/router/revert.sh" > /dev/null
    check "revert: mode off, no reboot" eval '[ "$(cat "$T/a/D/mode")" = off ] && not_called reboot'
    PATH=$P WF_D=$T/a/D $SH "$H/router/revert.sh" --reboot > /dev/null
    check "revert --reboot reboots" called reboot
done
exit $fails
