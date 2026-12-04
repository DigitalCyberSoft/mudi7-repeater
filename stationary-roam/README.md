# Stationary-roam: a Mudi 7 that sits still should keep its uplink (2026-12-03)

Goal: no uplink drops while the Mudi sits in one place. This builds on
[`../wpa-supplicant-roam/`](../wpa-supplicant-roam/README.md) (upstream
wpa_supplicant, which processes firmware roams) and on gl-repeater fixes 1 to
4 ([`../gl-repeater-patches/`](../gl-repeater-patches/README.md)).

## Why

Overnight 2-3 Dec, stationary, under the upstream wpa_supplicant:

| | |
|---|---|
| Firmware roam triggers | 16 (14 `PER`, 2 `LOW RSSI`); 12 roams succeeded |
| Roams 18:07-19:35 | 10, between the same two APs (−37 dBm and −66 dBm) |
| gl-repeater teardowns | 3, all from its gateway ARP check (15 failures in 30 s) |
| AP channel-switch failures | 15 |

- 19:04: a `PER` (packet error) roam at 19:01 moved the uplink to the weaker
  AP (the firmware's score: 7526 vs 7501, channel load outweighing signal);
  2.5 min later the gateway stopped answering ARP and gl-repeater reconnected.
- 03:19 and 03:21: the venue's gateway went silent with no Wi-Fi event on our
  side; the first reconnect got an address from a different upstream
  (gateway `100.64.0.1`) that passed no traffic, so gl-repeater went round
  again.
- Every gl-repeater reconnect also restarted the Mudi's own AP, so our
  devices dropped too.

## The change

| Piece | Setting | Undo |
|---|---|---|
| Roam triggers | `DisableFwTriggerRoamingByDefault=0`, `roam_triggers=0x4260C` (beacon miss, low RSSI, forced, BTM, deauth, PMK timeout), `gper_roam_enabled=0` | `ini-set.sh restore` |
| Candidate choice | `rssi_weightage=40` (default 20; channel congestion stays 25) | same |
| Gateway check | `repeater.@main[0].inactive_check_cnt=60` (GL default 15, about 30 s; 60 is about 2 min). `/usr/sbin/gl-repeater` reads this option and defaults it to 15 | `uci delete` |
| AP restart | gl-repeater fix 5: the gateway-check reconnect keeps the AP up | fixes 2-4 back |
| Reboots | `/etc/init.d/wpa-roam` (S09) re-applies the upstream wpa_supplicant bind mount | hook removed |

ini: `/etc/misc/wifi/WCNSS_qcom_cfg.ini` goes from sha256 `ad1d4a88...`
(3755 bytes) to `48ffd977...` (3815 bytes): line 27 changed, three lines
inserted after it. Both directions write only a file with the pinned hash.
Key names are in the Mudi's `wlan.ko` (5.2.1.110D); their meaning is from
public qcacld-3.0 (`cfg_mlme_lfr.h`, `cfg_mlme_scoring.h`), not this exact
build.

Fix 5 is `../gl-repeater-patches/patch_glrepeater.py --keep-ap` (hashes in
`v2.sha256`); without the flag the patcher still writes exactly fixes 2-4.

The boot hook bind-mounts the upstream wpa_supplicant only while GL's binary
and the three files of the `wpa-supplicant-roam` install still have their
installed hashes; otherwise it logs and leaves GL's binary alone.

## Before you try it

- **Firmware 4.10.4, with gl-repeater fixes 1 to 4 and the upstream
  wpa_supplicant already installed.** `apply.sh` checks both by hash and
  refuses otherwise.
- **GL's files from your own router.** Rebuild `../gl-repeater-patches/orig/`
  and `patched/` as that README explains; `push.sh` and the tests need them.
- **Your router's ini.** It's GL's file, so it isn't in this repo:

  ```sh
  mkdir -p backup
  ../tools/mudi-ssh.sh 'cat /etc/misc/wifi/WCNSS_qcom_cfg.ini' > backup/WCNSS_qcom_cfg.ini.orig
  sha256sum backup/WCNSS_qcom_cfg.ini.orig
  # must be ad1d4a8849c09ab8e394ccd8d3746838556a89c0f9a895cce197b808640eda0b
  ```

  If yours differs, the scripts refuse to touch it. Don't edit the pinned
  hashes to force it.
- **Disruption.** The deploy reloads the Wi-Fi driver: both of the Mudi's
  networks go down, every client drops, and the uplink is out for about
  40 s.

## Tests

- `../gl-repeater-patches/tests/run-tests.sh`: 50 behaviour tests, 22 of them
  for fix 5 (a marked disconnect skips the four AP commands, an unmarked one
  is unchanged, the mark is set and cleared around the call).
- `test/apply-revert-test.sh /path/to/busybox-ash dash`: apply, repeat,
  revert, five refusals that change nothing, and an ini write failure that
  is undone; 19 checks per shell. Needs `patched/`, the ini copy and the
  upstream build (`../wpa-supplicant-roam/build.sh`, which writes
  `out/wpa_supplicant`).

## Steps

1. `./push.sh`: payload to `/root/stationary-roam-20261203`, hashes checked.
2. `../tools/mudi-ssh.sh 'sh /root/stationary-roam-20261203/preflight.sh'` (read-only).
3. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/stationary-roam-deploy.pid -x /bin/sh -- /root/stationary-roam-20261203/deploy.sh'`,
   then read `/root/stationary-roam-20261203/deploy.log`. A 600 s dead-man
   reverts unless the APs, gl-repeater, the uplink and the upstream
   supplicant come back.
4. Revert: `sh /root/stationary-roam-20261203/revert.sh manual` (reloads the
   driver; reboots if the APs do not return). To go back to GL's stock
   repeater, run this first, then the gl-repeater-patches `revert.sh`; on its
   own that one leaves fix 5's modules in place.

`apply.sh` backs up `/etc/config/repeater` on the router only, because it
holds your saved networks' keys.

## Deployed on our unit, 2026-12-03

Router clock (+0800):

| Time | |
|---|---|
| 12:04:49 | preflight: fixes 2-4, original ini, option unset, no hook, uplink on upstream wpa_supplicant, 2 APs, uplink ok |
| 12:05:56 | deploy: apply, dead-man armed, driver reload |
| 12:06:18 | `wifi up` exited 1 with the same GL warnings as both 1 Dec reloads |
| 12:06:34 | uplink connected, on upstream wpa_supplicant |
| 12:07:01 | confirmed |

- The uplink was down about 38 s.
- The 12:06:34 connect ran `cm_roam_switch_to_init` without
  `ROAM: send FW disable trigger roaming ... ini_default_disable=1`, which the
  03:21:34 connect had logged, and the roam offload config (`RSO_CFG`)
  followed. The driver doesn't log the other three keys; the check for those
  is that no `ROAM_TRIGGER` with reason `PER` appears from now on.
- Too early to say whether this stops the drops.

## Later changes (2026-12-03)

- The boot hook and `router/apply.sh` pin the upstream builds they accept.
  Each new build was added before it was installed: since 15:12 the hook
  (`router/wpa-roam.init`, sha256 `7f3331d6...`) accepts `380fde74`
  (unpatched), `75e366e7`, `ceefc925` and `231e1219` (patches 0001-0003,
  see `../wpa-supplicant-roam`). The kits that re-pushed it:
  `../supplicant-fix` and `../roam-fixes-2`.
- `test/apply-revert-test.sh`: 19 checks per shell (57 with ash, dash and
  bash).
- 20:22: `../climb-back` changed this kit's `roam_triggers=0x4260C` to
  `0x4261C` (adds the high-RSSI trigger, 2.4 GHz back to 5 GHz). The ini is
  then neither of this kit's pinned files, so `ini-set.sh restore` refuses:
  run `../climb-back/router/revert.sh` first.
- 21:33: `../early-fallback` added `rssi_pref_5g_rssi_thresh=70` on top of
  climb-back's ini (and set the Wi-Fi country to AU).
- 22:19: `../fallback-tune` changed that threshold to 65 and RoamRssiDiff
  to 3. Revert order: fallback-tune, early-fallback, climb-back, then this
  kit.

## Judging

To compare with the night above, on the router:

```sh
grep -E '^(Thu|Fri) Dec  [34] ' /etc/sys_log | grep -oE 'ROAM_TRIGGER.*Reason: "[A-Z _]+"' | sort | uniq -c
grep -c 'keep the AP up' /etc/sys_log
grep -c 'The connection is inactivity' /etc/sys_log
grep 'send FW disable trigger roaming' /etc/sys_log | tail -2
```
