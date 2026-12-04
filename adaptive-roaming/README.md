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

## Falling back to 2.4 GHz and climbing back (2026-12-03 evening)

The user: "In some cases it would be better to downgrade the connection to
even 2.4ghz to keep the connection live when the signal is weak", and
"Make sure we can come back from a distance 2.4 back to 5ghz when it's
appropriate".

- **Down.** Every 2.4 GHz refusal that day came while both of the Mudi's
  APs were on 2.4 GHz (its 5 GHz AP had been pushed there after uplink roams
  to 6 GHz, `../ap-6g/README.md`). Qualcomm's rule: no third interface on one
  radio for STA plus multi-AP. With the 5 GHz AP on 5 GHz the driver
  accepted a 2.4 GHz uplink (2412 MHz, -72 dBm) in about 1 s, twice
  (`evidence/fallback-24-test-2026-12-03-1942.txt`,
  `evidence/climb-back-test-2026-12-03-2001.txt`).
- **Forcing it for a test.** Only a pinned `bssid` makes the driver use a
  given AP: otherwise the supplicant sends `bssid_hint`/`freq_hint`, which
  the driver may ignore and did (19:34, hinted 2412 MHz, connected on
  5805 MHz). A stale cached PMKSA made one pinned connect fail with a
  4-way handshake timeout (19:58); the test now flushes it.
- **Back.** The upstream network deauthenticated the Mudi on 2.4 GHz after
  20 to 30 s, twice (reason 34); the firmware then roamed to 5 GHz, once in
  1.7 s, once failing ("SAE preauth failed", 13 s offline). The Mudi's own
  climb back is the high-RSSI trigger, now on (`../climb-back`, 20:22);
  not yet seen working.

## The 2.4 GHz uplink on this network (2026-12-03, 21:00-21:25)

The upstream 'WPA3-Net' APs are Ubiquiti (OUI a8:9c:6c, 94:2a:6f).

- Band steering: the near AP's 2.4 GHz radio (2437 MHz, -35 dBm) showed
  'WPA3-Net' (0b:00:04) in a scan at 21:09, but not in the scans at 21:12,
  21:20 and 21:22, where the same radio answered for its 'Legacy-Net'
  SSID and the far APs (0b:00:06 -73, 0b:00:07 -79) showed 'WPA3-Net'. (Four
  scans at 21:17 used a wrong freshness check and are not counted.) So the
  AP mostly hides 'WPA3-Net' on 2.4 GHz from the Mudi while it hears
  the Mudi well on 5 GHz. On the walks the firmware's roam scans still listed
  'WPA3-Net' 2.4 GHz APs (20:32:17: 2437 MHz at -54 dBm), so at the edge
  of 5 GHz they are visible.
- Both 2.4 GHz uplink sessions at the desk (19:42, 20:01; far AP 0b:00:03 at
  -70 to -72) ended with a DISASSOC, reason 34 (`REASON_XS_UNACKED_FRAMES`),
  31-32 s after association, with no scan, BTM request or roam logged by
  the Mudi before it. The same reason ended the 5 GHz link on both walks
  at -81/-83 dBm (17:46:08, 20:32:56). Cause not isolated: a signal floor
  on the AP ("minimum RSSI") fits all four; band steering fits the two at
  the desk. A test on the near AP's 2.4 GHz radio would separate them, but
  that AP hides it.
- The return from 2.4 GHz after the 19:43 kick took about 0.5 s (firmware
  roam to 5805); after the 20:02 kick it failed ("SAE preauth failed",
  auth frames to the 5805 AP not acknowledged) and cost 13 s.
- 40 MHz on 2.4 GHz would not help: both 2.4 GHz APs seen run 20 MHz
  ("no secondary channel").
- Power save on the uplink (`iw ... get power_save`: on) made no
  measurable difference on 5 GHz: 40 pings to the gateway averaged
  6.0 ms on, 5.6 ms off, 6.1 ms on.
- The Mudi's country was DE (all radios, driver `country_code=DE`, 11d
  off), its factory default, although it was bought in Australia; the
  uplink transmitted 14 dBm on channel 161 (DE limit for 5725-5875 MHz).
  The upstream APs advertise US. Changed to AU at 21:33 with the
  `-70` threshold (`../early-fallback`): 21 dBm on channel 161.

## Changed for the next walk (2026-12-03 evening)

- 20:57: the uplink kept off 6 GHz (runtime driver band, `../uplink-band`);
  21:06: the 5 GHz AP back on 5 GHz.
- 21:33: `rssi_pref_5g_rssi_thresh=70` (5 GHz APs weaker than -70 dBm lose
  their scoring bonus to 2.4 GHz APs; default 76) and country AU, one
  reload; the 6 GHz block applied again after it (`../early-fallback`).
- 21:43: logs archived (`router-logs/20261203-214328.tar.gz`) and cleared,
  probe restarted.

## Walk, 2026-12-03 22:00 to 22:04 (`evidence/walk-2026-12-03-2200.txt`)

The walk covered most of the site, through many concrete walls; the user
noticed little dropoff. From the probe and the driver:

- The uplink stayed on 5 GHz (5805, 5240, 5745 MHz): no 6 GHz, no
  "Concurrency not allowed", and wlan1 followed it within 5 GHz.
- Two firmware roams worked in 0.8 and 0.6 s (LOW RSSI at -76).
- 10 gaps, 55 s in all over about 4 minutes (30 failed probe pings):
  - 13 s from 22:01:49: on 5745 MHz at -82 to -85 the Mudi's frames went
    unacknowledged (`PEER_XRETRY_FAIL`); every AP in range was at -78 to
    -88, so the scans found no candidate; reconnected to another 5745 MHz
    AP at -79.
  - 15 s from 22:03:02: the Ubiquiti AP sent a BTM request with
    disassociation imminent (6 candidates); the firmware tried the near
    AP's 2.4 GHz radio, which refused it (AUTH status 2); the AP
    disassociated the Mudi 5 s later (reason 12, BSS transition), then left
    its auth frames unacknowledged; gl-repeater reconnected at 22:03:14.
  - The others 2-8 s, at -75 to -82.
- No 2.4 GHz uplink:
  - at 22:01:12 the firmware took 5745 MHz at -65 (score 9426) over a
    2.4 GHz AP at -51 (8180); both were above -70, so the new threshold did
    not apply;
  - in the weak spots the 2.4 GHz APs were weak too (-72 to -78) and none
    was 5 dB better than the current link (`RoamRssiDiff`);
  - the near AP's 2.4 GHz radio (0b:00:04) refused the Mudi both times it was
    tried (22:02:25, 22:03:03), which fits the band steering seen at the
    desk.

## Gating 2.4 GHz on motion and load (2026-12-03, 23:3x)

The user, after the desk tests in `../fallback-tune/README.md`: "You can
use the movement indicator to determine if 2.4 should be used also, and
also the current bandwidth usage to see if the usage will fit".

- Why motion fits: the upstream APs end 2.4 GHz sessions (0b:00:03 about 31 s
  into each of its three; 0b:00:04 refused 3 of 4), so 2.4 GHz can bridge a
  weak stretch while moving, but at a weak spot where the Mudi stays put it
  would be dropped every ~31 s (about 5 s out each time, 23:14:00). Desk
  data only; whether 0b:00:03 does this at range is untested.
- The motion detector (Q2 above, `../diag/motion-replay.py`) takes the
  10 s signal range across roams. Over the desk log of 22:50 to 23:25 it
  went "moving" at 23:13:31 (range 38 dB, the roam to 0b:00:03) and "still"
  at 23:16:12; the Mudi did not move. Needed: the range within one BSSID
  only. Untested: a still period at a weak signal (the replayed still
  periods were at the desk, -37 dBm).
- Load: per-second byte counters on the uplink are enough to measure it.
  The threshold needs the real 2.4 GHz throughput at the fallback signal
  (the 23:13 run gave PHY rates of 51.6 to 103.2 Mbit/s at -74 to -76 dBm,
  not throughput) and the internet line's speed.
- The switch: `SET setband` is device-wide (it would take the 2.4 GHz
  channels from the Mudi's own 2.4 GHz AP too). GL's `wlan.ko` has
  `SETROAMINTRABAND`/`GETROAMINTRABAND`. In the qcacld source
  (Pzqqt/android_kernel_xiaomi_marble@b1ae0192) the flag is device-level
  (`ucfg_mlme_set_roam_intra_band(hdd_ctx->psoc, ...)`,
  `wlan_hdd_ioctl.c:3758-3805`) and limits the firmware's roam-scan
  channel lists to the band of the current link
  (`wlan_cm_roam_offload.c:1840-1847`, `1979-1986`, `4565-4575`) and the
  PCL band (`wlan_policy_mgr_core.c:1791-1799`); the ini text calls it a
  preference (`cfg_mlme_lfr.h:1886-1904`). It must be off while the
  uplink is on 2.4 GHz, or it could not climb back. A forced roam
  (`cm_start_roam_invoke`, `wlan_cm_roam_offload.c:5284-5376`) has no band
  check on the host. `SETROAMDELTA` (the `RoamRssiDiff` margin) is also
  there at runtime. The `RSO_CFG ... num_chan` line is not in the router's
  log at the current level. Untested on GL's build.
- Switch test, 23:36 (Q7, the user: "yes, run it";
  `evidence/intraband-test-2026-12-03-2336.txt`, `../diag/intraband-test.sh`):
  `SETROAMINTRABAND 1` read back 1 and pings kept passing. With it set,
  the forced roam to 0b:00:03 that worked at 23:13 did not start (no FORCED
  SCAN logged); the driver dropped the uplink (`EXTERNAL_ROAM_FAILURE`)
  and reconnected to 0b:00:01 by itself, about 8 s without uplink, no
  rebuild, no laptop gap over 1 s. The flag still read 1 after that, and
  read 0 after the clear. Not shown yet: the firmware's own low-signal
  roams leaving out 2.4 GHz with the flag set (a walk's `ROAM_SCAN` lines),
  and the flag across a gl-repeater STA rebuild.
- Built (Q8, the user: "yes, build it"): `../gate24/`, a procd service on
  the router running the gate once a second with the detector per AP;
  load gate off until measured. Running since 2026-12-04 00:01:00.
- Desk tests 2026-12-04 (the user: "Continue without a walk", then "yes,
  run both"): the firmware's own LOW RSSI roam, with the flag at 1, still
  scanned the 2.4 GHz channels but listed no 2.4 GHz candidate; at 0 it
  listed three (`evidence/gate-scan-test-2026-12-04-0938.txt`). 2.4 GHz on
  0b:00:03 at -67 dBm carried 11.5 Mbit/s, 5 GHz at the desk 255.5 Mbit/s;
  the uplink's byte counter sees forwarded traffic
  (`../gate24/evidence/throughput-2026-12-04-1013.txt`). The driver's -1
  and -8 dBm readings after roams fooled the detector; fixed in gate24 v2.
- Not covered by any gate: the 22:43:56 roam to 0b:00:04 passed nothing and
  cost 72 s while walking.

## Open

- The walk: the uplink must stay off 6 GHz, drop to 2.4 GHz when 5 GHz
  fades (firmware `ROAM_SCAN`/`ROAM_RESULT` lines and candidate tables),
  and come back (`[ROAM_TRIGGER] ... "HIGH RSSI"` in `/etc/sys_log`).
- How a runtime trigger behaves on a falling signal (a walk with -70 set
  beforehand answers it).
- Where the switching logic runs; re-applying the profile after reconnects
  and STA rebuilds: for the 2.4 GHz gate, `../gate24/` (a service on the
  router). The moving and still roam profiles of Q3 are not in it.
- gl-repeater `switch_interval` 30 s to 5 s (faster retry after a connect
  timeout).

## Not published

The `evidence/` files named above are raw router logs and are not
published (they name networks and devices); the lines and numbers quoted
here come from them.
