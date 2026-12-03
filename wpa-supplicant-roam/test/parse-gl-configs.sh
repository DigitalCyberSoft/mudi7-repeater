#!/bin/sh
# Generate wpa_supplicant configs with GL's own generator
# (wpa_supplicant_setup_vif from /lib/wifi/wpa_supplicant.sh, Mudi patched
# copy) for a set of UCI inputs, then check that a wpa_supplicant binary
# parses each one. The binary runs under qemu-aarch64-static against a
# non-existent interface: config parsing happens before driver init, so a
# parse failure and a (expected) driver failure are told apart from the log.
#
# usage: parse-gl-configs.sh [wpa_supplicant-binary] [wpa_supplicant.sh]
# exit: 0 if every case behaves as expected, 1 otherwise. KEEP=1 keeps the sandbox.
# CASES=<file> reads the cases from that file instead of the list below.
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
BIN=$(readlink -f "${1:-$H/out/wpa_supplicant}")
GEN=$(readlink -f "${2:-$H/../gl-repeater-patches/patched/wpa_supplicant.sh}")
ASH=$H/../tools/bin/busybox
QEMU=$(command -v qemu-aarch64-static)
T=$(mktemp -d)
trap 'if [ -n "${KEEP:-}" ]; then echo "kept $T"; else rm -rf "$T"; fi' EXIT

# One case per line: name|expect (ok|reject)|ciphercaps|UCI assignments[|key_mgmt]
# key_mgmt, if given: the AKMs the config must list, in any order.
# ciphercaps: content of /sys/class/net/wifi1/ciphercaps, which the generator
# reads for psk2/sae/dpp ("-" = file absent; whether the Mudi has the file is
# not yet checked). Every case also gets: sta.mode=sta sta.ifname=wlan4
# sta.device=wifi1 sta.network=wwan sta.ssid=Lounge wifi1.force_hostapd_attach=0.
# The reject cases are known incompatibilities with upstream's parser:
# - sae without ciphercaps: GL writes "pairwise=" with no value, and upstream
#   refuses an empty cipher list ("no cipher values configured");
# - MLO STA: GL writes sta_mld_addr/num_mlo_links, which upstream lacks.
cat > "$T/cases" <<'EOF'
psk2-live|ok|-|sta.encryption=psk2 sta.key=correct-horse-battery sta.bssid=02:00:00:05:00:01
psk2-ciphercaps-gcmp|ok|ccmp gcmp|sta.encryption=psk2 sta.key=correct-horse-battery
psk2-pmf-optional|ok|-|sta.encryption=psk2 sta.key=correct-horse-battery sta.ieee80211w=1
psk-mixed|ok|-|sta.encryption=psk-mixed sta.key=correct-horse-battery
psk2-tkip-ccmp|ok|-|sta.encryption=psk2+tkip+ccmp sta.key=correct-horse-battery
psk2-hex-psk|ok|-|sta.encryption=psk2 sta.key=00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff
sae-ciphercaps|ok|ccmp|sta.encryption=sae sta.sae=1 sta.key=correct-horse-battery
sae-ciphercaps-gcmp|ok|ccmp gcmp|sta.encryption=sae sta.sae=1 sta.key=correct-horse-battery
sae-no-ciphercaps|reject|-|sta.encryption=sae sta.sae=1 sta.key=correct-horse-battery
psk2-sae-transition|ok|-|sta.encryption=psk2 sta.sae=1 sta.key=correct-horse-battery
owe|ok|-|sta.encryption=owe sta.owe=1
open|ok|-|sta.encryption=none
wep-open|ok|-|sta.encryption=wep-open sta.key=1 sta.key1=0123456789
wpa2-peap|ok|-|sta.encryption=wpa2 sta.eap_type=peap sta.identity=user sta.password=secret
wps-pbc|ok|-|sta.encryption=psk2 sta.key=correct-horse-battery sta.wps_pbc=1
suite-b-192|ok|-|sta.suite_b=192 sta.eap_type=tls sta.identity=user
mlo-sta|reject|-|sta.encryption=psk2 sta.key=correct-horse-battery sta.mld=mld0 mld0.mld_macaddr=02:00:00:00:00:01 mld0.link_mac=02:00:00:00:00:02
EOF
[ -n "${CASES:-}" ] && grep -vE '^[[:space:]]*(#|$)' "$CASES" > "$T/cases"

cat > "$T/run-case.sh" <<'EOF'
# sourced by busybox ash: $1 = UCI assignments, $2 = output dir
wlan_module_path=$2
[ -n "$wlan_module_path" ] || exit 99
get_wlan_module_path() { echo "$wlan_module_path"; }
qlog_cmd() { :; }
ifconfig() { :; }
ubus() { return 1; }
config_load() { :; }
config_get() { # var section option [default]
    eval "__v=\${UCI__${2}__${3}-}"
    [ -n "$__v" ] || __v=${4-}
    eval "$1=\$__v"
}
config_get_bool() {
    config_get "$@"
    eval "case \$$1 in 1|on|true|yes|enabled) $1=1;; *) $1=0;; esac"
}
config_set() { eval "UCI__${1}__${2}=\$3"; }
config_list_foreach() { # section option func
    eval "__l=\${UCI__${1}__${2}-}"
    for __i in $__l; do "$3" "$__i"; done
}
append() { eval "$1=\"\${$1:+\${$1}\${3:- }}\$2\""; }
find_net_config() { config_get __n "$1" network; echo "$__n"; }
bridge_interface() { :; }
prepare_key_wep() { echo "$1"; }
for a in sta.mode=sta sta.ifname=wlan4 sta.device=wifi1 sta.network=wwan \
    sta.ssid=Lounge wifi1.force_hostapd_attach=0 $1; do
    k=${a%%=*}; v=${a#*=}
    eval "UCI__${k%%.*}__${k#*.}=\$v"
done
. "$GEN"
wpa_supplicant_setup_vif sta nl80211
EOF

fail=0
while IFS='|' read -r name expect caps uci km; do
    out=$T/$name
    mkdir -p "$out/sys/class/net/wifi1"
    [ "$caps" = "-" ] || echo "$caps" > "$out/sys/class/net/wifi1/ciphercaps"
    # the only change to GL's generator: sysfs reads come from the sandbox
    sed "s#/sys/class/net/#$out/sys/class/net/#g" "$GEN" > "$out/wpa_supplicant.sh"
    GEN=$out/wpa_supplicant.sh "$ASH" ash "$T/run-case.sh" "$uci" "$out" > "$out/gen.log" 2>&1
    conf=$out/wpa_supplicant-wlan4.conf
    if [ ! -s "$conf" ]; then
        echo "FAIL $name: generator wrote no config"; sed 's/^/    /' "$out/gen.log"; fail=1; continue
    fi
    sed -i "s#^ctrl_interface=.*#ctrl_interface=$out/ctrl#" "$conf"
    timeout 20 "$QEMU" "$BIN" -dd -c "$conf" -i mudi-test0 -D nl80211 > "$out/wpas.log" 2>&1
    if grep -q "Failed to read or parse configuration" "$out/wpas.log"; then got=reject
    elif grep -q "Reading configuration file" "$out/wpas.log" &&
        grep -qE "nl80211|Could not read interface mudi-test0" "$out/wpas.log"; then got=ok
    else got=unknown; fi
    keys=$(grep -vE '^\s*$|^\s*(network=\{|\})' "$conf" | sed -E 's/^\s+//; s/=.*//' | tr '\n' ' ')
    gotkm=$(sed -n 's/^[[:space:]]*key_mgmt=//p' "$conf" | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ')
    wantkm=$(echo "$km" | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ')
    if [ -n "$km" ] && [ "$gotkm" != "$wantkm" ]; then
        echo "FAIL $name: key_mgmt is '$gotkm', expected '$wantkm'"; fail=1
    elif [ "$got" = "$expect" ]; then
        echo "ok   $name ($expect)${km:+, key_mgmt $gotkm}: $keys"
    else
        echo "FAIL $name: expected $expect, got $got: $keys"; fail=1
    fi
    grep -E '^Line [0-9]+:' "$out/wpas.log" | sed 's/^/    /'
done < "$T/cases"
exit $fail
