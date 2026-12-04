#!/bin/sh
# Undo the fallback-tune change and reload the Wi-Fi driver: the ini back to
# the early-fallback ini (rssi_pref_5g_rssi_thresh=70, RoamRssiDiff=5). The
# reload also clears the runtime 6 GHz block (../uplink-band), which was on
# before the deploy, so it is applied again once the uplink is back.
# Reboots if the APs do not come back after the reload (a fresh boot loads
# the restored ini). The reload and the health checks are the
# stationary-roam kit's (lib.sh); SR_B points its record files (aps-before)
# at this kit's directory.
# Usage: revert.sh [reason] [--no-reload]
C=${FT_C:-/root/fallback-tune-20261203}
SR_B=$C
. "${FT_SRLIB:-/root/stationary-roam-20261203/lib.sh}"
UB=${FT_UB:-/root/uplink-band-20261203/setband.sh}
reason=${1:-manual}
reload=1
[ "${2:-}" = --no-reload ] && reload=0
touch "${FT_FLAGS:-/tmp}/fallback-tune-reverted"
log "reverting the fallback-tune change ($reason)"
rc=0
sh "$C/tune-set.sh" restore || rc=1
[ $reload = 1 ] || exit $rc

reload_wifi
if wait_healthy 240; then
    log "reverted ($reason): APs and uplink back"
    sh "$UB" apply || log "the 6 GHz block was not applied again; see $UB state"
    exit $rc
fi
if aps_up; then
    log "reverted ($reason): APs back, uplink not confirmed"
    exit 1
fi
log "reverted ($reason): APs did not come back, rebooting"
sync
reboot
