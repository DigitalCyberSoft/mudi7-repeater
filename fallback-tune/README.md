# Test settings: 2.4 GHz harder at distance

User, 2026-12-03 after the 22:00 walk: "Test settings that would favor 2.4
more aggresively at distance". On that walk the uplink never used 2.4 GHz
(`../adaptive-roaming/README.md`, "Walk, 2026-12-03 22:00 to 22:04").

## What the 22:00 walk's candidate tables show

`roam_score_delta` and `min_roam_score_delta` are 0 (defaults in
`cfg_mlme_scoring.h` of the qcacld mirror; not set in the router's ini),
so a candidate is taken when it scores best and is `RoamRssiDiff` dB
stronger than the current AP.

- 22:02:21: a 2.4 GHz AP at -72 dBm scored 5115 against the current 5 GHz
  AP at -76 (4772), and the firmware reported "NO CANDIDATE FOUND": 4 dB
  stronger is short of `RoamRssiDiff=5`.
- 22:01:12: a 5 GHz AP at -65 (score 9426) beat a 2.4 GHz AP at -51
  (8180) on bandwidth, NSS and beamforming credit, which an AP keeps while
  it is stronger than `rssi_pref_5g_rssi_thresh` (70 since 21:34).
- At the far points (22:01:42 to 22:01:46, 22:02:43 to 22:02:48) every
  2.4 GHz AP was weaker than the 5 GHz link; no score setting changes that.

Not used: the 5 GHz RSSI penalty (`5g_rssi_penalize_*`, or at runtime the
QCA roam subcommand SET_EXTSCAN_ROAM_PARAMS, which GL's driver has as
`hdd_set_ext_roam_params`). In the mirror the runtime values never reach
the firmware (`cm_roam_scan_offload_rssi_thresh` fills the WMI command from
the ini, `wlan_cm_roam_offload.c:1093-1117`), and the WMI layer sends a
`penalty_threshold_5g` that nothing assigns (`wmi_unified_roam_tlv.c:234`).
GL's driver is newer, but logs these only at debug level, so a test of it
could not be read.

## The change

`router/tune-set.sh` changes two ini lines, pinned files only: before =
the early-fallback ini (`20c8ec3e...`), after = `5bb5ec47...`.

| Line | Was | Test |
|---|---|---|
| `rssi_pref_5g_rssi_thresh` | 70 | 65 |
| `RoamRssiDiff` | 5 | 3 |

With these, the two moments above would have gone to 2.4 GHz (if the
firmware scores as the driver's code does). Cost: 5 GHz APs between -65 and
-70 dBm lose their credit, so the uplink takes a stronger 2.4 GHz AP there,
at lower throughput; and a 3 dB margin allows more roams between similar
APs once the current one is below the -76 trigger.

Revert order: this kit, then early-fallback, then climb-back, then
stationary-roam.

## Tests

`test/apply-revert-test.sh SHELL...`: 12 checks per shell (24 with BusyBox
ash and dash): apply, exactly the two lines, in place, repeat, restore,
repeat, refusals that change nothing (a `/data` copy of the ini, another
ini), `revert.sh --no-reload`. A broken copy writing `RoamRssiDiff=2`
failed 3 checks. The first version of the test had a malformed assertion
(`check ... [ A ] || [ B ]`, so `check` saw only A, a form that could not
match); fixed before the kit was used.

## Deployed 2026-12-03 (`evidence/deploy-2026-12-03-2218.txt`)

| Time | |
|---|---|
| before 22:18 | `push.sh` (6 files verified), `preflight.sh`: 5 of 5 ok |
| 22:18:25 | deploy: 2 APs, dead-man armed, ini applied, driver reload |
| 22:18:47 | `wifi up` exited 1, as at every reload that day |
| 22:18:57 | uplink interface answered after 9 s; 6 GHz block applied while it was still scanning |
| 22:19:14 | APs up, gl-repeater connected, uplink answers, upstream supplicant, ini after, 6 GHz off |
| 22:19:36 | confirmed after a 20 s re-check |

After the reload: uplink on the same 5805 MHz AP at 21 dBm, country AU,
wlan1 from 5180 to 5805 with the uplink. The probe was not running (the
22:08 archive stops it), so the outage was not measured. 22:22: logs
cleared and the probe started for the walk.

## Walk, 2026-12-03 22:42 to 22:45 (`evidence/walk-2026-12-03-2242.txt`)

The user: "I dont think it made it to 2.4". It did, once, and it carried no
traffic:

- 22:43:56: on 5805 MHz at -76 the firmware moved the uplink to the near
  AP's 2.4 GHz radio (0b:00:04, 2437 MHz, -70; score 5115 against 4516).
  Auth and reassociation returned status 0; the supplicant logged an FT-SAE
  roam with "Connection authorized by device"; the Mudi's 2.4 GHz AP moved
  from 2462 to 2437 with it. This move would also have qualified under the
  old values (6 dB stronger; both APs below the -70 threshold).
- No traffic passed: every probe ping and gl-repeater ARP check failed;
  at 22:43:58 four ADDBA responses from the Mudi went unacknowledged; at
  22:44:05 the Mudi dropped the link (`PEER_XRETRY_FAIL`).
- Recovery took about 60 s more: a reconnect to 5805 MHz at -82 failed
  (22:44:10 to 22:44:12); gl-repeater then disabled that AP, took the
  uplink down, waited its 30 s `switch_interval` (22:44:19 to 22:44:49),
  scanned, and the driver reconnected to 5805 MHz at 22:45:05.
- Gaps: 7, 106 s in total over about 3 minutes (the 22:00 walk: 10 gaps,
  55 s). The 72 s gap from 22:43:53 is this event; the next longest, 13 s,
  is the same far point as at 22:00 (5745 MHz at -84 to -85).
- The driver logged cellular coexistence "channel avoid" events toggling
  every few seconds (2457-2472 MHz from 22:43:59); 2437 MHz was outside the
  flagged range, and none was in force during the desk sessions at 19:42
  and 20:01, so they do not explain this.

This was the first firmware roam from 5 to 2.4 GHz that completed on this
Mudi (17:45:58 was refused by the AP). The 2.4 GHz desk sessions that did
pass traffic (19:42, 20:01) were supplicant connects, not roams. Not
isolated: whether a 5 to 2.4 GHz roam ever passes traffic here, and
whether the Mudi's own 2.4 GHz AP switching channel in the same second is
involved.

## Desk tests, 2026-12-03 22:54 and 23:13

`../diag/roam24-test.sh` forces one firmware roam (`FASTREASSOC`) from the
5 GHz uplink to a given 2.4 GHz BSS, pings the gateway through it, then
roams back.

22:54, to 0b:00:04 (`evidence/roam24-test-2026-12-03-2254.txt`; the user:
"yes, run the desk test"). Target on 2437 MHz, the channel wlan0 was on,
so the Mudi's 2.4 GHz AP would not have to move.

- No roam: 0b:00:04 answered the authentication with status 2
  (22:55:02.769), the firmware found no candidate, and the driver dropped
  the uplink (`EXTERNAL_ROAM_FAILURE`). gl-repeater rebuilt the STA and
  reconnected to 0b:00:01. Uplink out 22 s (probe: last good ping 22:55:02,
  next 22:55:24).
- 0b:00:04 gave the same answer at 22:02:25 and 22:03:03 on the 22:00 walk
  (5 GHz link at -77 and -79 dBm) and accepted once, at 22:43:56 (-76).

23:13, to 0b:00:03 (`evidence/roam24-test-2026-12-03-2313.txt`; the user:
"yes, run it"). 0b:00:03 (2412 MHz) took this Mudi's supplicant connects at
19:42 and 20:01; the roam moves wlan0 from 2437 to 2412 MHz, as the walk
roam moved wlan0 to 2437.

- The roam worked and passed traffic: ROAM_RESULT SUCCESS at
  23:13:29.662, then 15 of 15 gateway pings on 0b:00:03 from 23:13:30 to
  23:13:59 at -74 to -76 dBm, 51.6 to 103.2 Mbit/s. The probe lost no ping
  at the roam; the laptop lost 1.2 s at wlan0's channel switch.
- So the Mudi's side of a 5 to 2.4 GHz roam works, channel switch
  included. Why the 22:43:56 roam to 0b:00:04 passed nothing is not isolated
  (0b:00:04, the range, or both).
- At 23:14:00.331, 30.8 s after the roam, 0b:00:03 disassociated the Mudi
  with reason 34 (`REASON_XS_UNACKED_FRAMES` in the driver's log). The
  firmware roamed back to 0b:00:01 by 23:14:04.2; probe pings failed for
  about 5 s.
- 0b:00:03 ended all three of its 2.4 GHz sessions with this Mudi that way,
  about 31 s in (19:43:21, 20:02:19, 23:14:00), at -69 to -76 dBm, while
  in this run every ping before it was answered. Reading, not verified: a
  timed policy on the upstream APs (band steering, for example) that ends
  this client's 2.4 GHz sessions. The UniFi controller's settings for
  'WPA3-Net' (band steering, minimum RSSI) and its event log for this
  client at 23:14:00 would settle it.

On this network, then, the 2.4 GHz fallback is limited by the upstream
APs: 0b:00:04 refused 3 of 4 attempts, and 0b:00:03 ended each session after
about 31 s.

Two defects in `roam24-test.sh`, found by these runs and fixed (diffs in
the evidence files; stub test `../diag/test/roam24-test-check.sh`, 22
checks per shell): the 22:54 result line reported a hold on 0b:00:04 that
never happened ("0 gateway pings ok, 0 failed"), and the hold counted 3 s
a round while rounds took about 2 s, so the 23:13 "45 s" hold lasted 29 s.

## With gate24 (since 2026-12-04)

`../gate24` keeps the firmware from roaming the uplink to 2.4 GHz while the
Mudi is still, or while the uplink carries more than 8 Mbit/s. The values
above now act only while it is moving with a light load. On the desk the
firmware's own low-signal roam listed no 2.4 GHz candidate with the gate
closed and three with it open
(`../adaptive-roaming/evidence/gate-scan-test-2026-12-04-0938.txt`).

## Steps

1. `./push.sh`, then `sh /root/fallback-tune-20261203/preflight.sh`
   (read-only).
2. `start-stop-daemon -S -b -m -p /tmp/fallback-tune-deploy.pid -x /bin/sh -- /root/fallback-tune-20261203/deploy.sh`;
   it applies the 6 GHz block again after the reload.
3. Revert: `sh /root/fallback-tune-20261203/revert.sh manual`.

## Not published

- `backup/WCNSS_qcom_cfg.ini.before`: this unit's qcacld ini, GL's file.
  The kit pins that file and its result by sha256 (in `router/`) and
  refuses any other ini, so it only applies as is to an ini identical to
  this unit's. The tests need the file in `backup/`; copy it from your
  router (`/etc/misc/wifi/WCNSS_qcom_cfg.ini`) and check its sha256.
- The `evidence/` files named above: raw router logs (they name networks
  and devices); the lines and numbers quoted here come from them.
