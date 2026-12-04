#!/bin/sh
# Run triggers-set.sh and revert.sh --no-reload against a sandbox ini (paths
# via the CB_* variables), with the stationary-roam kit's lib.sh and a
# logger stub. Covers apply, repeated apply, state, restore, repeated
# restore, refusals that must change nothing, a write that lands on the
# wrong content, and revert.sh.
# usage: apply-revert-test.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
BEFORE=48ffd977aae9868329c623003c89d030f20bf9f4d0911c5fe7333ccc34f7cbef
AFTER=ac6e679d993406fd1e3109ef33e771af8a1908a0296790fc9d2ad03efba70973
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/bin/logger"
fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
sum() { sha256sum "$1" | cut -d' ' -f1; }
fresh() { # the router after the stationary-roam change
    rm -rf "$T/r"
    mkdir -p "$T/r/C" "$T/r/data" "$T/r/flags"
    cp "$H/router/"*.sh "$T/r/C/"
    cp "$H/backup/WCNSS_qcom_cfg.ini.before" "$T/r/ini"
    chmod 754 "$T/r/ini"
    ino=$(stat -c %i "$T/r/ini")
}
run() { s=$1; shift
    PATH=$T/bin:$PATH CB_INI=$T/r/ini CB_INI_DATA=$T/r/data/ini CB_C=$T/r/C CB_FLAGS=$T/r/flags \
        CB_SRLIB=$H/../stationary-roam/router/lib.sh $SH "$T/r/C/$s" "$@" > "$T/out" 2>&1
}
line() { grep '^roam_triggers=' "$T/r/ini"; }

for SH in "$@"; do
    fresh
    check "the backup is the stationary-roam ini" [ "$(sum "$T/r/ini")" = "$BEFORE" ]
    run triggers-set.sh state
    check "state: before" [ "$(cat "$T/out")" = before ]
    run triggers-set.sh apply; rc=$?
    check "apply: exit 0, 0x4261C, pinned sha" eval '[ $rc -eq 0 ] && [ "$(line)" = roam_triggers=0x4261C ] && [ "$(sum "$T/r/ini")" = "$AFTER" ]'
    check "apply: only line 28 changed" eval '[ "$(diff "$H/backup/WCNSS_qcom_cfg.ini.before" "$T/r/ini" | grep -c "^[<>]")" -eq 2 ] && diff "$H/backup/WCNSS_qcom_cfg.ini.before" "$T/r/ini" | grep -q "^28c28$"'
    check "apply: written in place (inode and mode kept)" eval '[ "$(stat -c %i "$T/r/ini")" = "$ino" ] && [ "$(stat -c %a "$T/r/ini")" = 754 ]'
    run triggers-set.sh apply; rc=$?
    check "apply again: exit 0, already applied" eval '[ $rc -eq 0 ] && grep -q "already applied" "$T/out" && [ "$(sum "$T/r/ini")" = "$AFTER" ]'
    run triggers-set.sh restore; rc=$?
    check "restore: exit 0, back to the stationary-roam ini" eval '[ $rc -eq 0 ] && [ "$(sum "$T/r/ini")" = "$BEFORE" ]'
    run triggers-set.sh restore; rc=$?
    check "restore again: exit 0, unchanged" eval '[ $rc -eq 0 ] && [ "$(sum "$T/r/ini")" = "$BEFORE" ]'

    fresh
    : > "$T/r/data/ini"
    run triggers-set.sh apply; rc=$?
    check "data copy present: apply refused, ini unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$T/r/ini")" = "$BEFORE" ]'

    fresh
    echo "# local edit" >> "$T/r/ini"
    before_other=$(sum "$T/r/ini")
    run triggers-set.sh apply; rc=$?
    check "other ini: apply refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$T/r/ini")" = "$before_other" ]'
    run triggers-set.sh restore; rc=$?
    check "other ini: restore refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$T/r/ini")" = "$before_other" ]'

    fresh
    sed -i 's/^roam_triggers=0x4260C$/roam_triggers=0x4260c/' "$T/r/ini"
    mixed=$(sum "$T/r/ini")
    run triggers-set.sh apply; rc=$?
    check "lower-case variant is 'other': refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$T/r/ini")" = "$mixed" ]'

    fresh
    run triggers-set.sh apply
    run revert.sh test --no-reload; rc=$?
    check "revert --no-reload: exit 0, ini restored, flag set" eval '[ $rc -eq 0 ] && [ "$(sum "$T/r/ini")" = "$BEFORE" ] && [ -f "$T/r/flags/climb-back-reverted" ]'
    run revert.sh test --no-reload; rc=$?
    check "revert again: exit 0, unchanged" eval '[ $rc -eq 0 ] && [ "$(sum "$T/r/ini")" = "$BEFORE" ]'
done
exit $fails
