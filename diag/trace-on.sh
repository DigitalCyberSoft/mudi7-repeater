#!/bin/sh
# Enable the cfg80211 tracepoints that show who connects, disconnects,
# deauthenticates or deletes keys, and which management frames the driver
# hands to cfg80211. The kernel has no function tracer, only these events,
# so kprobes (group "mudi") add the driver's firmware-roam and SAE steps and
# the kernel's external-auth request with its return value. A probe that
# cannot be placed is reported and skipped.
# Writes a "mudi-epoch <seconds>" marker into the trace as the wall-clock
# second changes, so trace-off.sh can print wall-clock times to about 10 ms
# (/tmp/trace-epoch, whole seconds only, is the fallback).
set -e
T=/sys/kernel/debug/tracing
echo 0 > $T/tracing_on
echo 4096 > $T/buffer_size_kb
echo > $T/trace
for e in rdev_connect rdev_disconnect rdev_deauth rdev_disassoc rdev_del_key rdev_add_key \
    rdev_set_rekey_data rdev_external_auth rdev_update_connect_params \
    cfg80211_rx_mlme_mgmt cfg80211_rx_unprot_mlme_mgmt cfg80211_tx_mlme_mgmt \
    cfg80211_gtk_rekey_notify cfg80211_send_rx_auth cfg80211_send_rx_assoc; do
    echo 1 > $T/events/cfg80211/$e/enable
done

# kprobes: remove the ones of an earlier run first
if [ -d $T/events/mudi ]; then
    echo 0 > $T/events/mudi/enable
    for e in $T/events/mudi/*/; do
        echo "-:mudi/$(basename "$e")" >> $T/kprobe_events
    done
fi
n=0
for p in \
    "p:mudi/fw_roam_start wlan:cm_fw_roam_start" \
    "p:mudi/fw_roam_abort wlan:cm_fw_roam_abort_req" \
    "p:mudi/fw_roam_ser_cb wlan:cm_fw_roam_ser_cb reason=%x1:u32" \
    "p:mudi/roam_event wlan:cm_roam_event_handler" \
    "p:mudi/sae_callback wlan:csr_sae_callback" \
    "p:mudi/ext_auth_req cfg80211_external_auth_request action=+0(%x1):u32" \
    "r:mudi/ext_auth_req_ret cfg80211_external_auth_request ret=\$retval:s32" \
    "p:mudi/ext_auth_status wlan:wlan_hdd_cfg80211_external_auth" \
    "p:mudi/preauth_status_to_fw wlan:wma_send_roam_preauth_status" \
    "p:mudi/roam_sync wlan:cm_roam_sync_event_handler" \
    "p:mudi/connect_handler wlan:osif_connect_handler"; do
    if echo "$p" >> $T/kprobe_events 2>/dev/null; then
        n=$((n + 1))
    else
        echo "trace-on: could not place: $p"
    fi
done
[ $n -eq 0 ] || echo 1 > $T/events/mudi/enable

echo "$(date +%s) $(cut -d' ' -f1 /proc/uptime)" > /tmp/trace-epoch
echo 1 > $T/tracing_on
s0=$(date +%s)
while [ "$(date +%s)" = "$s0" ]; do :; done
echo "mudi-epoch $((s0 + 1))" > $T/trace_marker
echo "trace-on: $(grep -l 1 $T/events/cfg80211/*/enable | wc -l) cfg80211 events and $n kprobes enabled"
