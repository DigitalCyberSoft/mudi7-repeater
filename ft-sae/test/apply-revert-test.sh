#!/bin/sh
# Sandbox test of router/apply.sh and router/revert.sh --no-restart with the
# real v1 and v2 scripts; the flag lives in the sandbox. logger is a no-op.
# usage: apply-revert-test.sh <shell>...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
V1=b25bd5b6afac51d4e812f8866b28e972394c94600d637174b5adb48ca5684b5e
V2=630d26cd043c36418ecce0132b8b90366b34d988d077c7e5b784b4a540013c7b
sh "$H/make-script.sh" > /dev/null
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/bin/logger"
fails=0
sum() { sha256sum "$1" | cut -d' ' -f1; }
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
fresh() { # the router after fix 1: v1, no flag
    rm -rf "$T/r"
    mkdir -p "$T/r/B" "$T/r/flags" "$T/r/etc"
    cp "$H/out/wpa_supplicant.sh" "$H/router/"*.sh "$T/r/B/"
    (cd "$T/r/B" && sha256sum wpa_supplicant.sh > payload.sha256)
    cp "$H/../gl-repeater-patches/patched/wpa_supplicant.sh" "$T/r/script"
}
F=$T/r/etc/mudi7/ft-sae
run() { s=$1; shift
    PATH=$T/bin:$PATH FT_LIB=$T/r/B/lib.sh FT_B=$T/r/B FT_S=$T/r/script FT_FLAG=$F \
        FT_FLAGS=$T/r/flags $SH "$T/r/B/$s" "$@" > "$T/out" 2>&1
}
ver() { case "$(sum "$T/r/script")" in "$V1") echo v1 ;; "$V2") echo v2 ;; *) echo other ;; esac; }
before() { cat "$T/r/B/backup/flag-before" 2>/dev/null; }

for SH in "$@"; do
    fresh
    run apply.sh; rc=$?
    check "apply: exit 0" [ $rc -eq 0 ]
    check "apply: script is v2" [ "$(ver)" = v2 ]
    check "apply: flag created" [ -f "$F" ]
    check "apply: v1 backup verified" [ "$(sum "$T/r/B/backup/wpa_supplicant.sh.v1")" = "$V1" ]
    check "apply: flag recorded as absent before" [ "$(before)" = absent ]
    run apply.sh; rc=$?
    check "apply again: exit 0, same state" eval '[ $rc -eq 0 ] && [ "$(ver)" = v2 ] && [ -f "$F" ] && [ "$(before)" = absent ]'
    run revert.sh test --no-restart; rc=$?
    check "revert: exit 0, v1, flag and its directory gone" eval '[ $rc -eq 0 ] && [ "$(ver)" = v1 ] && [ ! -e "$F" ] && [ ! -e "$T/r/etc/mudi7" ]'
    run revert.sh test --no-restart; rc=$?
    check "revert again: exit 0, no change" eval '[ $rc -eq 0 ] && [ "$(ver)" = v1 ] && [ ! -e "$F" ]'

    fresh; mkdir -p "$T/r/etc/mudi7"; echo mine > "$F"
    run apply.sh; rc=$?
    check "flag there before: apply keeps it" eval '[ $rc -eq 0 ] && [ "$(ver)" = v2 ] && [ "$(cat "$F")" = mine ] && [ "$(before)" = present ]'
    run revert.sh test --no-restart; rc=$?
    check "flag there before: revert leaves it" eval '[ $rc -eq 0 ] && [ "$(ver)" = v1 ] && [ "$(cat "$F")" = mine ]'

    fresh; echo "# local edit" >> "$T/r/script"
    run apply.sh; rc=$?
    check "refuse: unknown script, nothing changed" eval '[ $rc -eq 1 ] && [ ! -e "$F" ] && [ ! -e "$T/r/B/backup" ]'
    fresh; echo x >> "$T/r/B/wpa_supplicant.sh"
    run apply.sh; rc=$?
    check "refuse: payload mismatch, nothing changed" eval '[ $rc -eq 1 ] && [ "$(ver)" = v1 ] && [ ! -e "$F" ]'
    fresh; mkdir -p "$F"
    run apply.sh; rc=$?
    check "refuse: flag path is a directory" eval '[ $rc -eq 1 ] && [ "$(ver)" = v1 ] && [ ! -e "$T/r/B/backup" ]'

    fresh; echo file > "$T/r/etc/mudi7"
    run apply.sh; rc=$?
    check "flag cannot be created: apply exit 1 after installing v2" eval '[ $rc -eq 1 ] && [ "$(ver)" = v2 ]'
    run revert.sh apply-failed --no-restart; rc=$?
    check "then revert: v1, the blocking file untouched" eval '[ $rc -eq 0 ] && [ "$(ver)" = v1 ] && [ "$(cat "$T/r/etc/mudi7")" = file ]'

    fresh
    run apply.sh
    echo "# local edit" >> "$T/r/script"
    run revert.sh test --no-restart; rc=$?
    check "script changed after apply: left alone, exit 1, flag removed" eval '[ $rc -eq 1 ] && [ "$(ver)" = other ] && [ ! -e "$F" ]'
    fresh
    run apply.sh
    rm -f "$F"
    run revert.sh test --no-restart; rc=$?
    check "flag removed by hand after apply: revert exit 0, v1" eval '[ $rc -eq 0 ] && [ "$(ver)" = v1 ]'
    fresh
    run revert.sh test --no-restart; rc=$?
    check "revert with no apply record: v1 kept, exit 1" eval '[ $rc -eq 1 ] && [ "$(ver)" = v1 ]'
done
exit $fails
