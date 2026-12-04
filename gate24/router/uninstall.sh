#!/bin/sh
# Stop and remove gate24: stop the service (the daemon sets the flag back to
# 0 on its way out), set SETROAMINTRABAND 0 once more and read it back,
# disable the service, remove /etc/init.d/gate24, /usr/lib/gate24 and the
# flag /etc/mudi7/gate24. The roaming is then as before the kit.
# exit: 0 done and the driver reads 0 (or no uplink interface to read), 1 if
# the flag did not read back 0 (set it by hand:
#   /root/diag/qcacld-drvcmd <sta> 'SETROAMINTRABAND 0').
LIB=${G24_LIBDIR:-/usr/lib/gate24}
INITD=${G24_INITD:-/etc/init.d}
FLAGFILE=${G24_FLAGFILE:-/etc/mudi7/gate24}
SRC_DRV=${G24_SRC_DRV:-/root/diag/qcacld-drvcmd}
SVC=${G24_SVC:-$INITD/gate24}

sta() { iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}'; }
D=$LIB/qcacld-drvcmd
[ -x "$D" ] || D=$SRC_DRV

rm -f "$FLAGFILE"
[ -x "$SVC" ] && "$SVC" stop
s=$(sta)
rc=0
if [ -n "$s" ]; then
    "$D" "$s" "SETROAMINTRABAND 0" > /dev/null 2>&1
    v=$("$D" "$s" GETROAMINTRABAND 2>/dev/null | awk '$1 == "GETROAMINTRABAND" {print $2}')
    echo "uninstall: SETROAMINTRABAND 0 on $s, read back ${v:-nothing}"
    [ "$v" = 0 ] || rc=1
else
    echo "uninstall: no uplink interface; the flag is as the driver has it (0 after a driver reload)"
fi
[ -x "$SVC" ] && "$SVC" disable
rm -f "$INITD/gate24" "$LIB/gate24.sh" "$LIB/qcacld-drvcmd"
rmdir "$LIB" 2>/dev/null
for p in "$INITD/gate24" "$LIB" "$FLAGFILE"; do
    if [ -e "$p" ]; then
        echo "uninstall: $p is still there" >&2
        rc=1
    fi
done
[ $rc = 0 ] && echo "uninstall: gate24 removed"
exit $rc
