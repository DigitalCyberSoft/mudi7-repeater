# Motion-adaptive roaming (design in progress, 2026-12-03)

Goal, in the user's words: "more aggressively roam while moving, as opposed
to being more chill with resources while still".

## Decided so far

1. **Runtime control.** The driver's Android private commands
   (`../tools/qcacld-drvcmd.c`) change roam settings without a driver
   reload. `SETROAMTRIGGER -70` read back -70 and pushed `RSO_CFG` to the
   firmware with no drop (15:57). The QCA vendor roam-control attributes this
   `wlan.ko` knows predate `CONNECTED_LOW_RSSI_THRESHOLD`.
2. **Motion signal.** The connected AP's signal, read once a second.
   "Moving" when the trailing-10 s range is 6 dB or more on two consecutive
   samples; "still" again after 120 s without a trigger and with a standard
   deviation under 2 dB. `../diag/motion-replay.py` on the recorded walks:
   "moving" at the start of both walks, no trigger in 20 still minutes at
   the desk.
3. **Profiles.** Still = today's settings: trigger -76 dBm, no rescan after
   an empty scan, rescan step 5 dB, margin 5 dB. Moving = trigger -70 dBm
   and a rescan every 5 s after an empty scan.

## Firmware behaviour

From the router's `/etc/sys_log`, 6 cases on 2 and 3 Dec: after a scan that
finds no better AP the firmware runs one full scan 4 to 7 s later, then
scans again only at each further 5 dB drop (`next_rssi_threshold` 81, 86,
91).

## Desk test, 2026-12-03 16:24 to 16:38

`../diag/roam-profile-test.sh` (the raw log and `sys_log` excerpts are not
published).

- Run 1: the supplicant roam to a 2.4 GHz AP was refused by the driver and
  left the supplicant out of sync with it (resynchronised at 16:33:43 with
  `FASTREASSOC` to the current AP). 0 of 242 probe pings failed.
- Run 2: changed nothing (no usable AP; with the supplicant out of sync its
  SSID was empty).
- Run 3: on a 5180 MHz AP at -70/-71 dBm, the trigger raised to -50 for
  40 s, then the rescan interval set to 5 s for 30 s. Each change pushed
  `RSO_CFG`; the firmware logged no low-signal scan in those 70 s. 0 of 81
  probe pings failed.
- Reading: raising the trigger above the current signal does not start a
  scan. Not known yet: whether a trigger set at runtime fires when the
  signal later falls through it, which is how every logged LOW RSSI trigger
  fired. The firmware's roam info at the roam back (16:38:21) showed
  `rssi_th: -75`, 5 dB under the signal; what that value means is not
  established.

## Open

- How a runtime trigger behaves on a falling signal (a walk with -70 set
  beforehand answers it).
- Where the switching logic runs; re-applying the profile after reconnects
  and STA rebuilds.
- gl-repeater `switch_interval` 30 s to 5 s (faster retry after a connect
  timeout).
