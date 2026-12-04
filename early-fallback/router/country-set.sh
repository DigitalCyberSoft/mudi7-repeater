#!/bin/sh
# Country change (2026-12-03): the Mudi's Wi-Fi country DE -> AU on all three
# radios (wireless.wifi0/1/2.country). DE is this unit's factory default
# (/proc/gl-hw-info/country_code=DE, which GL's gl_util.sh get_country_code
# falls back to) although it was bought in Australia. GL's qcacld32.sh passes
# the country to the driver at insmod (insmod wlan country_code=..., lines
# 82-100), so it takes effect at the next driver load. A factory reset
# returns it to DE.
#   country-set.sh apply    DE -> AU on wifi0, wifi1, wifi2
#   country-set.sh restore  AU -> DE
#   country-set.sh state    prints DE, AU or "mixed: <wifi0> <wifi1> <wifi2>"
# Refuses when the wireless config has uncommitted uci changes (the commit
# would take them along) or the radios disagree. apply first copies the
# wireless config, which holds the Wi-Fi keys, to a router-only backup
# (mode 600); it is never copied off the router.
# The EF_* variables exist only so the local tests can point them at a sandbox.
WIRELESS=${EF_WIRELESS:-/etc/config/wireless}
BK=${EF_BK:-/root/early-fallback-20261203/wireless.before}
RADIOS="wifi0 wifi1 wifi2"

get() { for r in $RADIOS; do printf '%s ' "$(uci -q get wireless.$r.country)"; done; }

state() {
    case "$(get)" in
        "DE DE DE ") echo DE ;;
        "AU AU AU ") echo AU ;;
        *) echo "mixed: $(get)" ;;
    esac
}

set_all() { # $1 = country
    if [ -n "$(uci changes wireless)" ]; then
        echo "country-set: uncommitted uci changes in wireless; refusing" >&2
        return 1
    fi
    for r in $RADIOS; do
        uci set wireless.$r.country="$1" || return 1
    done
    uci commit wireless && sync
    [ "$(state)" = "$1" ]
}

case "$1" in
apply)
    case "$(state)" in
        AU) echo "country-set: already AU"; exit 0 ;;
        DE) ;;
        *) echo "country-set: radios are $(get); refusing" >&2; exit 1 ;;
    esac
    if [ ! -e "$BK" ]; then
        (umask 077 && cp "$WIRELESS" "$BK") || { echo "country-set: backup to $BK failed; nothing changed" >&2; exit 1; }
    fi
    echo "country-set: backup $BK sha256 $(sha256sum "$BK" | cut -c1-16)"
    set_all AU || { echo "country-set: setting AU failed; radios now $(get)" >&2; exit 1; }
    echo "country-set: wifi0, wifi1, wifi2 now AU"
    ;;
restore)
    case "$(state)" in
        DE) echo "country-set: already DE"; exit 0 ;;
        AU) ;;
        *) echo "country-set: radios are $(get); not touching them" >&2; exit 1 ;;
    esac
    set_all DE || { echo "country-set: setting DE failed; radios now $(get)" >&2; exit 1; }
    echo "country-set: wifi0, wifi1, wifi2 back to DE"
    ;;
state)
    state
    ;;
*)
    echo "usage: country-set.sh apply|restore|state" >&2
    exit 2
    ;;
esac
