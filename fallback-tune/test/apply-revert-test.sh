#!/bin/sh
# Run tune-set.sh and revert.sh --no-reload against a sandbox ini (paths via
# the FT_* variables), with the stationary-roam kit's lib.sh and a logger
# stub. Covers apply, repeated apply, state, restore, repeated restore,
# refusals that must change nothing (a /data ini copy, another ini) and
# revert.sh.
# usage: apply-revert-test.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
BEFORE=20c8ec3e30b49f4b620290ad6b78b197e55aa56a88623b6820fe3331973fe10c
AFTER=5bb5ec4731e95b672eee82d0ddd423fda2f3ea5e7509ba4424164c08c62b09c8
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/bin/logger"
fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
sum() { sha256sum "$1" | cut -d' ' -f1; }
fresh() { # a new sandbox each time
    R=$(mktemp -d -p "$T")
    mkdir -p "$R/C" "$R/data" "$R/flags"
    cp "$H/router/"*.sh "$R/C/"
    cp "$H/backup/WCNSS_qcom_cfg.ini.before" "$R/ini"
    chmod 754 "$R/ini"
    ino=$(stat -c %i "$R/ini")
}
run() { s=$1; shift
    PATH=$T/bin:$PATH FT_INI=$R/ini FT_INI_DATA=$R/data/ini FT_C=$R/C FT_FLAGS=$R/flags \
        FT_SRLIB=$H/../stationary-roam/router/lib.sh FT_UB=/nonexistent $SH "$R/C/$s" "$@" > "$R/out" 2>&1
}
diffs() { diff "$H/backup/WCNSS_qcom_cfg.ini.before" "$R/ini" | grep '^[<>]' | tr '\n' '|'; }

for SH in "$@"; do
    fresh
    check "the backup is the early-fallback ini" [ "$(sum "$R/ini")" = "$BEFORE" ]
    run tune-set.sh state
    check "state: before" [ "$(cat "$R/out")" = before ]
    run tune-set.sh apply; rc=$?
    check "apply: exit 0, pinned sha" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$AFTER" ]'
    check "apply: exactly the two lines changed" [ "$(diffs)" = "< rssi_pref_5g_rssi_thresh=70|< RoamRssiDiff=5|> rssi_pref_5g_rssi_thresh=65|> RoamRssiDiff=3|" ]
    check "apply: written in place (inode and mode kept)" eval '[ "$(stat -c %i "$R/ini")" = "$ino" ] && [ "$(stat -c %a "$R/ini")" = 754 ]'
    run tune-set.sh apply; rc=$?
    check "apply again: exit 0, already applied" eval '[ $rc -eq 0 ] && grep -q "already applied" "$R/out" && [ "$(sum "$R/ini")" = "$AFTER" ]'
    run tune-set.sh restore; rc=$?
    check "restore: exit 0, back to the early-fallback ini" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$BEFORE" ]'
    run tune-set.sh restore; rc=$?
    check "restore again: exit 0, unchanged" eval '[ $rc -eq 0 ] && grep -q "already" "$R/out" && [ "$(sum "$R/ini")" = "$BEFORE" ]'

    fresh
    : > "$R/data/ini"
    run tune-set.sh apply; rc=$?
    check "data ini copy present: apply refused, ini unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$BEFORE" ]'

    fresh
    echo "# local edit" >> "$R/ini"
    other=$(sum "$R/ini")
    run tune-set.sh apply; rc=$?
    check "other ini: apply refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$other" ]'
    run tune-set.sh restore; rc=$?
    check "other ini: restore refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$other" ]'

    fresh
    run tune-set.sh apply
    run revert.sh test --no-reload; rc=$?
    check "revert.sh --no-reload: early-fallback ini, flag file, exit 0" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$BEFORE" ] && [ -e "$R/flags/fallback-tune-reverted" ]'
done
exit "$fails"
