#!/bin/sh
# Install the stationary-roam change without reloading anything:
#   1. gl-repeater modules with fix 5 (fixes 2-5, "v2") over fixes 2-4 ("v1")
#   2. repeater.@main[0].inactive_check_cnt=60
#   3. the qcacld ini settings (ini-set.sh apply)
#   4. the boot hook that re-applies the upstream wpa_supplicant bind mount
# Every check runs before the first change. If a change step then fails, the
# steps already done are undone (revert.sh --no-reload). deploy.sh reloads.
. "${SR_LIB:-/root/stationary-roam-20261203/lib.sh}"
die() { echo "apply: $*" >&2; exit 1; }

# payload
for f in v1/repeater.lua v1/repeater-vendor.lua v2/repeater.lua v2/repeater-vendor.lua \
    WCNSS_qcom_cfg.ini.orig wpa-roam.init; do
    [ -n "$(want "$f")" ] && [ "$(sum "$B/$f")" = "$(want "$f")" ] ||
        die "$B/$f does not match payload.sha256"
done
[ "$(sum "$B/WCNSS_qcom_cfg.ini.orig")" = "$INI_ORIG_SHA" ] || die "saved ini is not the recorded original"

# live state
for n in repeater.lua repeater-vendor.lua; do
    live=$(sum "$GLDIR/$n")
    [ "$live" = "$(want "v1/$n")" ] || [ "$live" = "$(want "v2/$n")" ] ||
        die "$GLDIR/$n is neither fixes 2-4 nor fixes 2-5 ($live)"
done
cnt=$(uci -q get repeater.@main[0].inactive_check_cnt)
[ -z "$cnt" ] || [ "$cnt" = "$CHECK_CNT" ] || die "inactive_check_cnt is already set to $cnt"
[ -e "$INI_DATA" ] && die "$INI_DATA exists"
case "$(sh "$B/ini-set.sh" state)" in
    orig|new) ;;
    *) die "$INI is neither the recorded original nor the new file" ;;
esac
if [ -e "$HOOK" ] && [ "$(sum "$HOOK")" != "$(want wpa-roam.init)" ]; then
    die "$HOOK exists and is not this boot hook"
fi
case "$(sum "$ROAM/upstream/wpa_supplicant")" in 380fde74e469200d5640a84fc48645e8ed5ab5e4ba5c955b3259e7b804cae522|75e366e75388bfdc33394845ef996d248501a6a681530482d2cb2ce177c66bee|ceefc9257983ad322dece82b0e7ca14d478d8322c134e6fbe91fe74f3c530033|231e12194adf8b06a2e67baa8af33f42a2df752be1d128da878caee0e6f70b02) up=ok ;; *) up= ;; esac
[ -n "$up" ] &&
    [ "$(sum "$ROAM/wpa_supplicant")" = 0a1d425b4518a69a742110e61738e590b5ed4de2004780bd28d967e585be69ac ] ||
    die "$ROAM is not the 2026-12-02 upstream wpa_supplicant install"

# router-side backup of the only config file the change edits besides the ini
# (it holds saved Wi-Fi keys, so it stays on the router)
mkdir -p "$B/backup"
[ -f "$B/backup/repeater.config" ] || cp -p "$REPCONF" "$B/backup/repeater.config"
[ -f "$B/backup/repeater.config.sha256" ] || sum "$B/backup/repeater.config" > "$B/backup/repeater.config.sha256"

undo() {
    echo "apply: $1 failed; undoing the steps already done" >&2
    sh "$B/revert.sh" apply-failed --no-reload
    exit 1
}

for n in repeater.lua repeater-vendor.lua; do
    [ "$(sum "$GLDIR/$n")" = "$(want "v2/$n")" ] && continue
    install_over "$B/v2/$n" "$GLDIR/$n" && [ "$(sum "$GLDIR/$n")" = "$(want "v2/$n")" ] ||
        undo "installing $n"
done
echo "apply: gl-repeater modules are fixes 2-5"

if [ "$cnt" != "$CHECK_CNT" ]; then
    uci set repeater.@main[0].inactive_check_cnt="$CHECK_CNT" && uci commit repeater ||
        undo "setting inactive_check_cnt"
fi
[ "$(uci -q get repeater.@main[0].inactive_check_cnt)" = "$CHECK_CNT" ] || undo "checking inactive_check_cnt"
echo "apply: repeater.@main[0].inactive_check_cnt=$CHECK_CNT"

sh "$B/ini-set.sh" apply || undo "the ini edit"

if [ "$(sum "$HOOK")" != "$(want wpa-roam.init)" ]; then
    cat "$B/wpa-roam.init" > "$HOOK" && chmod 755 "$HOOK" || undo "installing $HOOK"
fi
ln -sf ../init.d/wpa-roam "$HOOK_LINK" && [ -L "$HOOK_LINK" ] || undo "enabling the boot hook"
echo "apply: boot hook $HOOK enabled ($HOOK_LINK)"
