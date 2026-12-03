#!/bin/sh
# Read-only state of the wlan driver fix, including which code the running
# module has at the patch site, read through a kprobe fetch argument (the
# kernel has no /proc/kcore): 0x1400002f patched, 0x1400000b stock.
D=/usr/lib/wlan-fix
T=/lib/modules/5.15-perf/extra/wlan.ko
TR=/sys/kernel/debug/tracing

live_insn() {
    a=$(awk '$3 == "osif_connect_handler" {print $1}' /proc/kallsyms)
    [ -n "$a" ] || return 1
    x=$(printf '0x%x' $((0x$a + 0x25c)))
    echo "p:wlanfix/insn vfs_statfs insn=@$x:x32" >> $TR/kprobe_events || return 1
    mkdir -p $TR/instances/wlanfix
    echo 1 > $TR/instances/wlanfix/events/wlanfix/insn/enable
    df / > /dev/null
    echo 0 > $TR/instances/wlanfix/events/wlanfix/insn/enable
    grep -m1 -o 'insn=0x[0-9a-f]*' $TR/instances/wlanfix/trace | cut -d= -f2
    rmdir $TR/instances/wlanfix
    echo "-:wlanfix/insn" >> $TR/kprobe_events
}

echo "mode: $(cat $D/mode 2>/dev/null || echo none)"
echo "hook enabled: $([ -L /etc/rc.d/S09wlan-fix ] && echo yes || echo no)"
echo "bind mount: $(grep -c " $T " /proc/mounts)"
echo "module file seen at $T: $(sha256sum $T | cut -c1-16)"
case "$(live_insn)" in
    0x1400002f) echo "running wlan.ko: patched" ;;
    0x1400000b) echo "running wlan.ko: stock" ;;
    "") echo "running wlan.ko: could not read the patch site" ;;
    *) echo "running wlan.ko: unknown code at the patch site" ;;
esac
echo "boot.log:"
tail -5 $D/boot.log 2>/dev/null
