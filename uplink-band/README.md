# Keeping the uplink off 6 GHz

On 2026-12-03 each uplink roam from 5 GHz to 6 GHz made the driver move
the Mudi's 5 GHz AP (wlan1) to 2.4 GHz at 20 MHz, where it stayed until an
AP restart: 12:47, 14:00, 15:24, 17:44 and 20:32 (`../ap-6g/README.md`).
With both of the Mudi's APs on 2.4 GHz the driver refuses a 2.4 GHz uplink
("don't allow 3rd home channel on same MAC"), so on the 20:31 walk the
uplink could not fall back to 2.4 GHz when 5 GHz got weak
(`../adaptive-roaming/README.md`). The AP on 2.4 GHz also capped the
laptop's downloads at about 130 Mbit/s (18:42 test).

## The change

The driver's device-wide band goes from 2.4 + 5 + 6 GHz to 2.4 + 5 GHz.
`router/setband.sh apply` sends it through wpa_supplicant 2.12.1's
`SET setband 2G,5G`, the QCA vendor command SETBAND with
`QCA_WLAN_VENDOR_ATTR_SETBAND_MASK` = 3 (`driver_nl80211.c:13678-13734`).

What the driver does with it, in the qcacld source of
github Pzqqt/android_kernel_xiaomi_marble@b1ae0192 (older than GL's
wlan.ko; GL's build has the same function names and log strings):

- `hdd_reg_set_band` → `reg_set_band` disables every 6 GHz channel
  (`reg_build_chan_list.c:459-490`) and logs `set band bitmap: 3` at
  info level (`reg_utils.c:675`).
- The channel weights the driver sends the firmware for roaming mark 6 GHz
  disallowed while the band is 2.4 + 5 GHz (`wma_main.c:9261-9272`).
- A new connection starts with the device-wide band as its roam band
  (`wlan_cm_roam_api.c:1668-1669`), so gl-repeater's STA rebuilds keep it.
- After the change the driver re-checks the uplink and the APs
  (`wlan_hdd_regulatory.c:1583-1820`): the uplink is disconnected only if
  its channel, phy mode or width became invalid, and an AP moves only if
  it now shares a radio with the uplink. Neither applied here.

It lasts until the driver reloads (a Wi-Fi reload or a reboot). The
supplicant answers OK even when the driver refuses (`ctrl_iface.c:332`),
so the script judges success by `iw phy`: no enabled 6 GHz channel.

`setband.sh restore` sets 2.4 + 5 + 6 GHz again, then returns the
supplicant's own scan band to AUTO. `setband.sh state` prints `6ghz off`
or `6ghz on`, the enabled channels per band, the uplink and the APs.

Not changed: candidate scoring. Below `rssi_pref_5g_rssi_thresh` (default
76, not set in the router's ini) a 5 or 6 GHz AP loses its band bonus and
the bonus goes to 2.4 GHz APs (`wlan_cm_bss_scoring.c:1792-1811`). At the
17:46 dead spot the supplicant and the firmware both picked 2.4 GHz APs;
the driver's concurrency rule and an AUTH failure stopped them. Scoring is
revisited only if a walk with the AP on 5 GHz shows the uplink holding on
to weak 5 GHz.

## Tests

`test/setband-test.sh SHELL...` runs the script against stubs of `iw`,
`wpa_cli`, `hostapd_cli` and `logger`; the `wpa_cli` stub plays the driver
(applies the band and logs `set band bitmap: N`, or ignores it). 14 checks
per shell: apply, state, repeated apply, restore, repeated restore, a
driver that ignores the command (apply and restore must fail), refusal
while the uplink is on 6 GHz (disabling 6 GHz would drop it), no uplink
interface, usage. With a BusyBox shell the script's awk, sed, grep, cut,
tee, tr and date are BusyBox's too.

    ln -s ~/mudi7/tools/bin/busybox /tmp/ash
    test/setband-test.sh /tmp/ash /usr/bin/dash

2026-12-03: 28/28. Three broken copies of the script (no failure check, no
6 GHz refusal, no AUTO step) each failed at least one check.

## Record

- `push.sh` copied `setband.sh` to `/root/uplink-band-20261203` (sha256
  checked).
- 20:57:31 `setband.sh apply`: driver `reg_set_band: set band bitmap: 3`;
  6 GHz channels 24/60 → 0/60 enabled; uplink stayed COMPLETED on the same
  5805 MHz AP; both APs stayed on 2462 MHz; no AP move, disconnect or CSA
  in the driver log; 61 probe pings 20:57:25-20:58:30, none failed.
  Evidence: `evidence/setband-apply-2026-12-03-2057.txt`.
- As the source predicted, the band change did not move wlan1 back from
  2462 MHz (it was moved by the 20:32 roam, not by a band change).

Start it detached with a pidfile: without `-m -p`, BusyBox
`start-stop-daemon -x /bin/sh` finds the probe's shell and refuses
("/bin/sh is already running", 20:57:11, nothing changed).

    start-stop-daemon -S -b -m -p /tmp/uplink-band.pid -x /bin/sh -- /root/uplink-band-20261203/setband.sh apply
    cat /tmp/uplink-band.log

The script's syslog search reads `/etc/sys_log` (124 MB on 2026-12-03),
which took about 10 s.

## Open

- Done 21:06:01 (user: "yes"): `../diag/ap-switch-back.sh` moved wlan1
  from 2462 to 5805 MHz (80 MHz) in 2 s; its one client stayed associated
  (the laptop was on wlan0).
- A walk: the uplink must stay off 6 GHz (firmware ROAM_SCAN channel
  lists without 6 GHz, no 6 GHz roam), fall back to 2.4 GHz at weak 5 GHz,
  and climb back (`../climb-back/`).
- Making it survive a driver reload: the ini's `BandCapability=3` gives the
  same band at load (`wlan_hdd_main.c:2700-2746`), but it also leaves the
  6 GHz band out of the wiphy (`hdd_init_6ghz`, `wlan_hdd_cfg80211.c:458`);
  how GL's scripts treat the enabled 6 GHz radio `wifi2` then is not
  checked.

## After driver reloads

Each reload clears it. 21:34:03: the `../early-fallback` deploy applied
it again right after its reload, while the uplink was still scanning
(`set band bitmap: 3`; uplink then on 5805 MHz). That kit's `revert.sh`
does the same. A reboot or any other reload needs
`setband.sh apply` again until this is made permanent.

## Way back

    sh /root/uplink-band-20261203/setband.sh restore

or any driver reload.

## Not published

The `evidence/` files named above are raw router logs and are not
published (they name networks and devices); the lines and numbers quoted
here come from them.
