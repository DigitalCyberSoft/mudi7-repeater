#!/bin/sh
# Remove the bind mount, so /usr/sbin/wpa_supplicant is GL's binary again, and
# restart gl-repeater so the STA supplicant restarts from it.
# /usr/lib/wpa-roam stays (inert without the mount); delete it to reclaim
# about 9 MiB. A reboot also drops the mount.
# Usage: revert.sh [reason]
T=/usr/sbin/wpa_supplicant
GL_SHA=f325582fdb0b982867a94dcae3ed1a8bbc06839da1a2204df8a5fb354ae57508
reason=${1:-manual}
rc=0

if grep -q " $T " /proc/mounts; then
    # a wrapper dry run in progress keeps the mount busy; detach lazily then
    umount "$T" 2>/dev/null || umount -l "$T" || rc=1
fi
if grep -q " $T " /proc/mounts; then
    echo "revert: $T is still bind-mounted" >&2
    rc=1
elif [ "$(sha256sum "$T" | cut -d' ' -f1)" != "$GL_SHA" ]; then
    echo "revert: $T is not GL's binary after unmounting" >&2
    rc=1
fi

touch /tmp/wpa-roam-reverted
/etc/init.d/repeater restart
logger -t wpa-roam "reverted to GL's wpa_supplicant ($reason), rc=$rc"
echo "$(date '+%F %T') revert ($reason) done, rc=$rc"
exit $rc
