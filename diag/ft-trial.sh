#!/bin/sh
# Router side: try 802.11r (FT-SAE) on the running STA without making it
# persistent. "on" sets the current network's key_mgmt to "SAE FT-SAE" (the
# supplicant prefers FT-SAE where the AP offers it and keeps SAE for APs that
# do not), then disconnects and reconnects so the next association uses it.
# If the supplicant is not COMPLETED within 20 s it goes back to SAE. "off"
# sets SAE and reconnects. GL rewrites the config with key_mgmt=SAE whenever
# gl-repeater rebuilds the STA, which also ends the trial.
# Appends to /tmp/ft-trial.log and syslog (tag ft-trial). Start detached:
#   start-stop-daemon -S -b -m -p /tmp/ft-trial.pid -x /bin/sh -- /root/diag/ft-trial.sh on|off
P=/data/vendor/wifi/wpa_supplicant
OUT=/tmp/ft-trial.log
mode=${1:-}
case "$mode" in
    on) km="SAE FT-SAE" ;;
    off) km="SAE" ;;
    *) echo "usage: $0 on|off" >&2; exit 2 ;;
esac
s=$(iw dev | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
c() { wpa_cli -p $P -i "$s" "$@"; }
log() { echo "$(date +%T) $*" >> "$OUT"; logger -t ft-trial "$*"; }
st() { c status | grep -E '^(wpa_state|bssid|freq|key_mgmt)=' | tr '\n' ' '; }
state() { c status | sed -n 's/^wpa_state=//p'; }
switch() {
    log "set_network $id key_mgmt $1: $(c set_network "$id" key_mgmt $1)"
    log "disconnect: $(c disconnect)"
    sleep 1
    log "reconnect: $(c reconnect)"
    i=0
    while [ "$i" -lt 20 ]; do
        sleep 1
        i=$((i + 1))
        [ "$(state)" = COMPLETED ] && break
    done
    log "after ${i}s: $(st)"
    [ "$(state)" = COMPLETED ]
}

id=$(c status | sed -n 's/^id=//p')
if [ -z "$s" ] || [ -z "$id" ] || [ "$(state)" != COMPLETED ]; then
    log "needs the STA COMPLETED on a configured network; nothing changed"
    exit 1
fi
log "start ($mode): $s network $id, $(st)"
if switch "$km"; then
    log "done"
    exit 0
fi
if [ "$mode" = on ]; then
    log "not COMPLETED with FT-SAE: back to SAE"
    switch SAE && { log "back on SAE"; exit 1; }
fi
log "still not COMPLETED; gl-repeater's checks will rebuild the STA"
exit 1
