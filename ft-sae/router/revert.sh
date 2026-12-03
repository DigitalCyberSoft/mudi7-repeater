#!/bin/sh
# Undo apply.sh: remove the flag /etc/mudi7/ft-sae if apply created it, put
# v1 back from the router backup when the script is exactly v2, then restart
# gl-repeater so GL writes the STA config without FT-SAE. Anything else is
# left alone and reported.
# Usage: revert.sh [reason] [--no-restart]
. "${FT_LIB:-/root/ft-sae-20261203/lib.sh}"
reason=${1:-manual}
restart=1
[ "${2:-}" = --no-restart ] && restart=0
touch "$FLAGS/ft-sae-reverted"
log "reverting 802.11r on the STA ($reason)"
rc=0

case "$(cat "$B/backup/flag-before" 2>/dev/null)" in
    absent)
        if [ -f "$FLAG" ]; then
            if rm -f "$FLAG"; then log "removed $FLAG"; else log "could not remove $FLAG"; rc=1; fi
            rmdir "$(dirname "$FLAG")" 2>/dev/null
        fi
        ;;
    present) log "$FLAG existed before apply; left in place" ;;
    *) log "no record of $FLAG before apply; left as it is"; rc=1 ;;
esac

cur=$(sum "$S")
if [ "$cur" = "$V2" ]; then
    if [ "$(sum "$B/backup/wpa_supplicant.sh.v1")" = "$V1" ] &&
        install_rename "$B/backup/wpa_supplicant.sh.v1" "$S" && [ "$(sum "$S")" = "$V1" ]; then
        log "$S is v1 again"
    else
        log "could not put v1 back in $S"
        rc=1
    fi
elif [ "$cur" != "$V1" ]; then
    log "$S is neither v1 nor v2 ($cur); left alone"
    rc=1
fi

[ $restart = 1 ] || exit $rc

/etc/init.d/repeater restart
after_restart 120
if wait_healthy 240 sae; then
    log "reverted ($reason): uplink back with key_mgmt from v1"
    exit $rc
fi
log "reverted ($reason): not healthy within 240 s"
exit 1
