#!/bin/sh
# Run the 802.11r config cases through GL's own generator and the upstream
# binary (../wpa-supplicant-roam/test/parse-gl-configs.sh):
# - ft-configs.cases (ieee80211r as a UCI option, no flag): v2 passes all; v1
#   (fix 1 only) fails exactly the three SAE cases with ieee80211r, which
#   lose SAE there;
# - ft-flag.cases (flag file present, no UCI option): v2 passes all; v1
#   ignores the flag and fails the four cases that expect FT AKMs.
# Needs ../wpa-supplicant-roam/out/wpa_supplicant (build.sh) and
# qemu-aarch64-static. exit: 0 when all of this holds.
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
P=$H/../wpa-supplicant-roam/test/parse-gl-configs.sh
BIN=$H/../wpa-supplicant-roam/out/wpa_supplicant
V1S=$H/../gl-repeater-patches/patched/wpa_supplicant.sh
sh "$H/make-script.sh" > /dev/null || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
touch "$T/flag"
rc=0
# $1 label, $2 flag path, $3 cases, $4 script, $5 expected failing cases ("" = none)
expect() {
    out=$(MUDI7_FT_SAE_FLAG=$2 CASES=$H/test/$3 sh "$P" "$BIN" "$4" 2>&1)
    f=$(echo "$out" | sed -n 's/^FAIL \([^:]*\):.*/\1/p' | sort | tr '\n' ' ')
    if [ "$f" = "$5" ]; then
        echo "ok   $1: $(echo "$out" | grep -c '^ok') pass${5:+, failing as expected: $5}"
    else
        echo "FAIL $1: failing '$f', expected '$5'"; echo "$out" | grep -v '^ok' | sed 's/^/    /'; rc=1
    fi
}
expect "v2, UCI option" "$T/no-flag" ft-configs.cases "$H/out/wpa_supplicant.sh" ""
expect "v1, UCI option" "$T/no-flag" ft-configs.cases "$V1S" "ccmp-sae-r psk2-sae-r sae-r "
expect "v2, flag file" "$T/flag" ft-flag.cases "$H/out/wpa_supplicant.sh" ""
expect "v1, flag file" "$T/flag" ft-flag.cases "$V1S" "ccmp-sae-flag psk2-flag psk2-sae-flag sae-flag "
exit $rc
