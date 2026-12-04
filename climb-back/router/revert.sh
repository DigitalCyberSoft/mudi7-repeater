#!/bin/sh
# Undo the climb-back change and reload the Wi-Fi driver: roam_triggers back
# to 0x4260C (the stationary-roam ini). Reboots if the APs do not come back
# after the reload (a fresh boot loads the restored ini). The reload and the
# health checks are the stationary-roam kit's (lib.sh); SR_B points its
# record files (aps-before) at this kit's directory.
# Usage: revert.sh [reason] [--no-reload]
C=${CB_C:-/root/climb-back-20261203}
SR_B=$C
. "${CB_SRLIB:-/root/stationary-roam-20261203/lib.sh}"
reason=${1:-manual}
reload=1
[ "${2:-}" = --no-reload ] && reload=0
touch "${CB_FLAGS:-/tmp}/climb-back-reverted"
log "reverting the climb-back change ($reason)"
rc=0
sh "$C/triggers-set.sh" restore || rc=1
[ $reload = 1 ] || exit $rc

reload_wifi
if wait_healthy 240; then
    log "reverted ($reason): APs and uplink back"
    exit $rc
fi
if aps_up; then
    log "reverted ($reason): APs back, uplink not confirmed"
    exit 1
fi
log "reverted ($reason): APs did not come back, rebooting"
sync
reboot
