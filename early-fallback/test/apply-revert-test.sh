#!/bin/sh
# Run pref-set.sh, country-set.sh and revert.sh --no-reload against a sandbox
# ini and a file-backed uci stub (paths via the EF_* variables), with the
# stationary-roam kit's lib.sh and a logger stub. Covers apply, repeated
# apply, state, restore, repeated restore, refusals that must change nothing
# (a /data ini copy, another ini, uncommitted uci changes, radios that
# disagree), the router-only wireless backup and revert.sh.
# usage: apply-revert-test.sh SHELL...   exit: failures
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
BEFORE=ac6e679d993406fd1e3109ef33e771af8a1908a0296790fc9d2ad03efba70973
AFTER=20c8ec3e30b49f4b620290ad6b78b197e55aa56a88623b6820fe3331973fe10c
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
# uci: committed values in $EF_UCISTUB/committed, staged ones in .../staged
cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
U=$EF_UCISTUB
[ "$1" = -q ] && shift
case "$1" in
    get) v=$(grep "^$2=" "$U/staged" | tail -n 1 | cut -d= -f2-)
         [ -n "$v" ] || v=$(grep "^$2=" "$U/committed" | tail -n 1 | cut -d= -f2-)
         [ -n "$v" ] && echo "$v" ;;
    set) echo "$2" >> "$U/staged" ;;
    commit) while IFS= read -r l; do
                k=${l%%=*}
                grep -v "^$k=" "$U/committed" > "$U/c.tmp"
                echo "$l" >> "$U/c.tmp"
                cat "$U/c.tmp" > "$U/committed"
            done < "$U/staged"
            : > "$U/staged" ;;
    changes) cat "$U/staged" ;;
esac
EOF
chmod 755 "$T/bin/logger" "$T/bin/uci"
fails=0
check() { n=$1; shift; if "$@"; then echo "ok   [$SH] $n"; else echo "FAIL [$SH] $n"; fails=$((fails + 1)); fi; }
sum() { sha256sum "$1" | cut -d' ' -f1; }
fresh() { # $1 = the three countries; a new sandbox each time
    R=$(mktemp -d -p "$T")
    mkdir -p "$R/C" "$R/data" "$R/flags" "$R/uci"
    cp "$H/router/"*.sh "$R/C/"
    cp "$H/backup/WCNSS_qcom_cfg.ini.before" "$R/ini"
    chmod 754 "$R/ini"
    ino=$(stat -c %i "$R/ini")
    set -- $1
    printf 'wireless.wifi0.country=%s\nwireless.wifi1.country=%s\nwireless.wifi2.country=%s\n' "$1" "$2" "$3" > "$R/uci/committed"
    : > "$R/uci/staged"
    printf "config wifi-device 'wifi0'\n\toption key 'not-a-real-key'\n" > "$R/wireless"
}
run() { s=$1; shift
    PATH=$T/bin:$PATH EF_INI=$R/ini EF_INI_DATA=$R/data/ini EF_C=$R/C EF_FLAGS=$R/flags \
        EF_UCISTUB=$R/uci EF_WIRELESS=$R/wireless EF_BK=$R/C/wireless.before \
        EF_SRLIB=$H/../stationary-roam/router/lib.sh EF_UB=/nonexistent $SH "$R/C/$s" "$@" > "$R/out" 2>&1
}
line() { grep -c '^rssi_pref_5g_rssi_thresh=70$' "$R/ini"; }
cc() { cut -d= -f2 "$R/uci/committed" | tr '\n' ' '; }

for SH in "$@"; do
    fresh "DE DE DE"
    check "the backup is the climb-back ini" [ "$(sum "$R/ini")" = "$BEFORE" ]
    run pref-set.sh state
    check "pref state: before" [ "$(cat "$R/out")" = before ]
    run pref-set.sh apply; rc=$?
    check "pref apply: exit 0, line present once, pinned sha" eval '[ $rc -eq 0 ] && [ "$(line)" = 1 ] && [ "$(sum "$R/ini")" = "$AFTER" ]'
    check "pref apply: inserted right after rssi_weightage=40, nothing else changed" eval '[ "$(diff "$H/backup/WCNSS_qcom_cfg.ini.before" "$R/ini" | sed -n 1p)" = "30a31" ] && [ "$(diff "$H/backup/WCNSS_qcom_cfg.ini.before" "$R/ini" | grep -c "^[<>]")" -eq 1 ]'
    check "pref apply: written in place (inode and mode kept)" eval '[ "$(stat -c %i "$R/ini")" = "$ino" ] && [ "$(stat -c %a "$R/ini")" = 754 ]'
    run pref-set.sh apply; rc=$?
    check "pref apply again: exit 0, already applied" eval '[ $rc -eq 0 ] && grep -q "already applied" "$R/out" && [ "$(sum "$R/ini")" = "$AFTER" ]'
    run pref-set.sh restore; rc=$?
    check "pref restore: exit 0, back to the climb-back ini" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$BEFORE" ]'
    run pref-set.sh restore; rc=$?
    check "pref restore again: exit 0, unchanged" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$BEFORE" ]'

    run country-set.sh state
    check "country state: DE" [ "$(cat "$R/out")" = DE ]
    run country-set.sh apply; rc=$?
    check "country apply: exit 0, all AU, committed" eval '[ $rc -eq 0 ] && [ "$(cc)" = "AU AU AU " ] && [ ! -s "$R/uci/staged" ]'
    check "country apply: wireless backup, mode 600, same content" eval '[ "$(stat -c %a "$R/C/wireless.before")" = 600 ] && cmp -s "$R/wireless" "$R/C/wireless.before"'
    check "country apply: the backup's content is not printed" eval '! grep -q not-a-real-key "$R/out"'
    run country-set.sh apply; rc=$?
    check "country apply again: exit 0, already AU" eval '[ $rc -eq 0 ] && grep -q "already AU" "$R/out" && [ "$(cc)" = "AU AU AU " ]'
    run country-set.sh restore; rc=$?
    check "country restore: exit 0, all DE" eval '[ $rc -eq 0 ] && [ "$(cc)" = "DE DE DE " ]'
    run country-set.sh restore; rc=$?
    check "country restore again: exit 0, unchanged" eval '[ $rc -eq 0 ] && grep -q "already DE" "$R/out"'

    fresh "DE DE DE"
    : > "$R/data/ini"
    run pref-set.sh apply; rc=$?
    check "data ini copy present: pref apply refused, ini unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$BEFORE" ]'

    fresh "DE DE DE"
    echo "# local edit" >> "$R/ini"
    other=$(sum "$R/ini")
    run pref-set.sh apply; rc=$?
    check "other ini: pref apply refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$other" ]'
    run pref-set.sh restore; rc=$?
    check "other ini: pref restore refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(sum "$R/ini")" = "$other" ]'

    fresh "DE DE DE"
    echo "wireless.wifi0.channel=36" > "$R/uci/staged"
    run country-set.sh apply; rc=$?
    check "uncommitted uci change: country apply refused, nothing committed" eval '[ $rc -eq 1 ] && [ "$(cc)" = "DE DE DE " ] && grep -q "uncommitted" "$R/out"'

    fresh "DE AU DE"
    run country-set.sh apply; rc=$?
    check "radios disagree: country apply refused, unchanged" eval '[ $rc -eq 1 ] && [ "$(cc)" = "DE AU DE " ]'

    fresh "DE DE DE"
    run pref-set.sh apply
    run country-set.sh apply
    run revert.sh test --no-reload; rc=$?
    check "revert.sh --no-reload: climb-back ini, DE, flag file, exit 0" eval '[ $rc -eq 0 ] && [ "$(sum "$R/ini")" = "$BEFORE" ] && [ "$(cc)" = "DE DE DE " ] && [ -e "$R/flags/early-fallback-reverted" ]'
done
exit "$fails"
