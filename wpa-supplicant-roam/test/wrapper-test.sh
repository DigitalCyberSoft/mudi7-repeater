#!/bin/sh
# Exercise router/wpa_supplicant.wrapper's choice between upstream and GL's
# binary. The wrapper copy differs only in L (sandbox instead of
# /usr/lib/wpa-roam). upstream/wpa_supplicant runs the real build under
# qemu-aarch64-static for the dry run and prints "UPSTREAM <args>" for the
# real start; qcacld/wpa_supplicant prints "QCACLD <args>"; logger is a no-op.
# usage: wrapper-test.sh <shell>...   exit: 0 if all pass
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
QEMU=$(command -v qemu-aarch64-static)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/L/upstream" "$T/L/qcacld" "$T/bin"
sed "s#^L=/usr/lib/wpa-roam\$#L=$T/L#" "$H/router/wpa_supplicant.wrapper" > "$T/L/wpa_supplicant"
grep -q "^L=$T/L\$" "$T/L/wpa_supplicant" || { echo "could not retarget L"; exit 1; }
cat > "$T/L/upstream/wpa_supplicant" <<EOF
#!/bin/sh
case " \$* " in *" wpa-roam-chk "*) exec "$QEMU" "$H/out/wpa_supplicant" "\$@" ;; esac
echo "UPSTREAM \$*"
EOF
printf '#!/bin/sh\necho "QCACLD $*"\n' > "$T/L/qcacld/wpa_supplicant"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod 755 "$T/L/wpa_supplicant" "$T/L/upstream/wpa_supplicant" "$T/L/qcacld/wpa_supplicant" "$T/bin/logger"

printf 'ctrl_interface=%s/ctrl\nupdate_config=1\nwps_cred_add_sae=1\nwowlan_triggers=magic_pkt\nnetwork={\n\tssid="x"\n\tkey_mgmt=WPA-PSK\n\tpsk="12345678"\n\tpairwise=CCMP\n\tmulti_ap_backhaul_sta=\n}\n' "$T" > "$T/good.conf"
sed 's/^\tpairwise=CCMP/\tpairwise=/' "$T/good.conf" > "$T/bad.conf"
GL="-Dnl80211 -iwlan4 -P $T/w.pid -f $T/w.log -d"

fail=0
check() { # shell name expected-prefix args...
    sh=$1 name=$2 want=$3
    shift 3
    got=$(PATH="$T/bin:$PATH" "$sh" "$T/L/wpa_supplicant" "$@" 2>&1 | tail -1)
    case "$got" in
        "$want"*) echo "ok   [$sh] $name: $got" ;;
        *) echo "FAIL [$sh] $name: wanted '$want...', got '$got'"; fail=1 ;;
    esac
}
for sh in "$@"; do
    check "$sh" good-config "UPSTREAM -t $GL -c $T/good.conf" $GL -c "$T/good.conf"
    check "$sh" attached-c "UPSTREAM -t $GL -c$T/good.conf" $GL "-c$T/good.conf"
    check "$sh" rejected-config "QCACLD $GL -c $T/bad.conf" $GL -c "$T/bad.conf"
    check "$sh" no-c "QCACLD -v" -v
    mv "$T/L/upstream/wpa_supplicant" "$T/L/upstream/gone"
    check "$sh" upstream-missing "QCACLD $GL -c $T/good.conf" $GL -c "$T/good.conf"
    mv "$T/L/upstream/gone" "$T/L/upstream/wpa_supplicant"
done
exit $fail
