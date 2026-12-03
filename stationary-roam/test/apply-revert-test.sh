#!/bin/sh
# Run apply.sh, ini-set.sh and revert.sh --no-reload against a sandbox laid
# out like the router (paths via the SR_* variables in lib.sh), with uci and
# logger stubbed. The payload is built the way push.sh builds it.
# Covers: clean apply, repeated apply, revert, refusals that must change
# nothing, and a failed write during apply that must be undone.
# usage: apply-revert-test.sh SHELL...   e.g. /tmp/ash (a busybox symlink) dash
# exit: 0 if every check passes
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
P=$H/../gl-repeater-patches
W=$H/../wpa-supplicant-roam
fail=0

check() { # description, shell condition
    if eval "$2"; then echo "ok   [$name] $1"; else echo "FAIL [$name] $1"; fail=1; fi
}

new_sandbox() {
    T=$(mktemp -d)
    mkdir -p "$T/B/v1" "$T/B/v2" "$T/gl" "$T/ini" "$T/init.d" "$T/rc.d" "$T/roam/upstream" \
        "$T/roam/qcacld" "$T/config" "$T/bin" "$T/data"
    python3 -I "$P/patch_glrepeater.py" --keep-ap "$P/orig" "$T/build" > /dev/null
    cp "$T/build/repeater.lua" "$T/build/repeater-vendor.lua" "$T/B/v2/"
    cp "$P/patched/repeater.lua" "$P/patched/repeater-vendor.lua" "$T/B/v1/"
    cp "$H/backup/WCNSS_qcom_cfg.ini.orig" "$H/router/"*.sh "$H/router/wpa-roam.init" "$T/B/"
    (cd "$T/B" && sha256sum v1/repeater.lua v1/repeater-vendor.lua v2/repeater.lua \
        v2/repeater-vendor.lua WCNSS_qcom_cfg.ini.orig wpa-roam.init > payload.sha256)
    # router state before the change: fixes 2-4 installed, original ini
    cp "$P/patched/repeater.lua" "$P/patched/repeater-vendor.lua" "$T/gl/"
    cp "$H/backup/WCNSS_qcom_cfg.ini.orig" "$T/ini/WCNSS_qcom_cfg.ini"
    cp "$W/out/wpa_supplicant" "$T/roam/upstream/wpa_supplicant"
    cp "$W/router/wpa_supplicant.wrapper" "$T/roam/wpa_supplicant"
    echo "config main" > "$T/config/repeater"
    cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
# file-backed stub for repeater.@main[0].inactive_check_cnt
[ "$1" = -q ] && shift
case "$1" in
    get) [ -f "$SR_UCI_STORE" ] && cat "$SR_UCI_STORE" ;;
    set) echo "${2#*=}" > "$SR_UCI_STORE" ;;
    delete) rm -f "$SR_UCI_STORE" ;;
    commit) ;;
    *) exit 1 ;;
esac
exit 0
EOF
    printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
    chmod +x "$T/bin/uci" "$T/bin/logger"
    SR_B=$T/B SR_LIB=$T/B/lib.sh SR_INI=$T/ini/WCNSS_qcom_cfg.ini SR_INI_DATA=$T/data/WCNSS_qcom_cfg.ini
    SR_GLDIR=$T/gl SR_HOOK=$T/init.d/wpa-roam SR_RCD=$T/rc.d SR_ROAM=$T/roam
    SR_REPCONF=$T/config/repeater SR_UCI_STORE=$T/uci-store
    export SR_B SR_LIB SR_INI SR_INI_DATA SR_GLDIR SR_HOOK SR_RCD SR_ROAM SR_REPCONF SR_UCI_STORE
    PATH=$T/bin:$ORIG_PATH
}

snapshot() {
    for f in gl/repeater.lua gl/repeater-vendor.lua ini/WCNSS_qcom_cfg.ini init.d/wpa-roam uci-store; do
        printf '%s %s\n' "$f" "$(sha256sum "$T/$f" 2>/dev/null | cut -c1-16)"
    done
    ls "$T/rc.d"
}

sh_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
want() { awk -v n="$1" '$2 == n {print $1}' "$T/B/payload.sha256"; }
applied() {
    [ "$(sh_of "$T/gl/repeater.lua")" = "$(want v2/repeater.lua)" ] &&
        [ "$(sh_of "$T/gl/repeater-vendor.lua")" = "$(want v2/repeater-vendor.lua)" ] &&
        [ "$(sh "$T/B/ini-set.sh" state)" = new ] && [ "$(cat "$T/uci-store" 2>/dev/null)" = 60 ] &&
        [ "$(sh_of "$T/init.d/wpa-roam")" = "$(want wpa-roam.init)" ] && [ -L "$T/rc.d/S09wpa-roam" ]
}
pristine() {
    [ "$(sh_of "$T/gl/repeater.lua")" = "$(want v1/repeater.lua)" ] &&
        [ "$(sh_of "$T/gl/repeater-vendor.lua")" = "$(want v1/repeater-vendor.lua)" ] &&
        [ "$(sh "$T/B/ini-set.sh" state)" = orig ] && [ ! -e "$T/uci-store" ] &&
        [ ! -e "$T/init.d/wpa-roam" ] && [ ! -e "$T/rc.d/S09wpa-roam" ]
}

refusal() { # description, setup command
    new_sandbox
    eval "$2"
    before=$(snapshot)
    "$shell" "$T/B/apply.sh" > "$T/out" 2>&1
    rc=$?
    check "refuses $1" '[ $rc != 0 ]'
    check "nothing changed after refusing $1" '[ "$(snapshot)" = "$before" ]'
    rm -rf "$T"
}

ORIG_PATH=$PATH
for shell in "$@"; do
    name=$(basename "$shell")

    new_sandbox
    check "sandbox starts pristine" pristine
    "$shell" "$T/B/apply.sh" > "$T/out" 2>&1
    check "apply succeeds" '[ $? = 0 ]'
    check "apply installs all four parts" applied
    grep -q 'gper_roam_enabled=0' "$T/ini/WCNSS_qcom_cfg.ini"
    check "ini has gper_roam_enabled=0" '[ $? = 0 ]'
    "$shell" "$T/B/apply.sh" > "$T/out" 2>&1
    check "second apply is a no-op success" '[ $? = 0 ] && applied'
    "$shell" "$T/B/revert.sh" test --no-reload > "$T/out" 2>&1
    check "revert succeeds" '[ $? = 0 ]'
    check "revert restores every part" pristine
    rm -rf "$T"

    refusal "an unknown gl-repeater module" 'echo x >> "$T/gl/repeater.lua"'
    refusal "an unknown ini" 'sed -i "s/^gNumVdevs=6$/gNumVdevs=5/" "$T/ini/WCNSS_qcom_cfg.ini"'
    refusal "a /data ini copy" 'cp "$T/ini/WCNSS_qcom_cfg.ini" "$T/data/"'
    refusal "a different inactive_check_cnt" 'echo 15 > "$T/uci-store"'
    refusal "a foreign boot hook" 'echo "#!/bin/sh" > "$T/init.d/wpa-roam"'

    new_sandbox
    chmod 444 "$T/ini/WCNSS_qcom_cfg.ini"
    "$shell" "$T/B/apply.sh" > "$T/out" 2>&1
    rc=$?
    chmod 644 "$T/ini/WCNSS_qcom_cfg.ini"
    check "a failed ini write fails apply" '[ $rc != 0 ]'
    check "a failed ini write is undone completely" pristine
    rm -rf "$T"
done
rm -f /tmp/stationary-roam-reverted
exit $fail
