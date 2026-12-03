#!/bin/sh
# Put DisableFwTriggerRoamingByDefault=1 back, reload the Wi-Fi driver, and
# reboot if the APs do not come back (a fresh boot loads the restored ini).
# Usage: revert.sh [reason]
. /root/wifi-roaming-20261201/roam-lib.sh
reason=${1:-manual}
touch /tmp/wifiroam-reverted
log "reverting firmware roaming ($reason)"
if ! sh "$B/roam-set.sh" 1; then
    log "could not restore the ini line; copying the saved original"
    cat "$B/WCNSS_qcom_cfg.ini.orig" > /etc/misc/wifi/WCNSS_qcom_cfg.ini
fi
reload_wifi
if wait_healthy 240; then
    log "reverted ($reason): APs and uplink back"
    exit 0
fi
if aps_up; then
    log "reverted ($reason): APs back, uplink not confirmed"
    exit 1
fi
log "reverted ($reason): APs did not come back, rebooting"
sync
reboot
