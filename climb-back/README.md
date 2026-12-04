# Climb back from 2.4 GHz to 5 GHz (2026-12-03)

The uplink can now fall back to 2.4 GHz at a distance: the driver accepted a
2.4 GHz uplink while the Mudi's 5 GHz AP was on 5 GHz (desk tests 19:42 and
20:01, `../adaptive-roaming/evidence/`). This change lets it climb back by
itself.

## Why it did not

The stationary-roam change (`../stationary-roam/`, 12:05) set
`roam_triggers=0x4260C`: beacon miss, low RSSI, forced, BTM, deauth, PMK
timeout. Bit 4, `ROAM_TRIGGER_REASON_HIGH_RSSI`, was off. Public qcacld-3.0
(`wlan_cm_roam_public_struct.h`) describes it as:

```c
 * ROAM_TRIGGER_REASON_HIGH_RSSI: Roam triggered because sta is connected to
 * a AP in 2.4GHz band and a better 5GHz AP is available
```

Without it the uplink stays on 2.4 GHz while the 2.4 GHz signal is above
the -76 dBm low-RSSI trigger, however good a 5 GHz AP is.

The driver only arms it on 2.4 GHz: it sends a zero high-RSSI delta while the
uplink is on 5 GHz (`wlan_cm_roam_offload.c`, "If the current operation
channel is 5G frequency band, then there is no need to enable the HI_RSSI
feature"). The firmware interface calls the delta the "5G scan RSSI change
threshold value" (`fw-api/fw/wmi_unified.h`); the qcacld defaults, which the
Mudi's ini does not override, are delta 10 dB, at least 15 s between 5 GHz
scans, at most 3 scans, none above -30 dBm. Reading of those names, not
verified on this firmware: the 5 GHz scan follows a change in the 2.4 GHz
signal, so walking back toward the AP triggers it and a device at rest does
not.

## The change

`router/triggers-set.sh` replaces line 28 of
`/etc/misc/wifi/WCNSS_qcom_cfg.ini`, `roam_triggers=0x4260C`, with
`roam_triggers=0x4261C`. It writes in place and only files with the pinned
sha256: before `48ffd977...` (the stationary-roam ini), after `ac6e679d...`.
The ini is read when the driver loads, so the deploy reloads Wi-Fi.
`backup/WCNSS_qcom_cfg.ini.before` is the router's file before the change
(no secrets).

## Tests

- `test/apply-revert-test.sh <shell>...`: 14 checks per shell (28 with
  BusyBox ash and dash): apply, repeat, only line 28 changed, in place
  (inode and mode kept), restore, repeat, refusals that change nothing (a
  `/data` copy of the ini, any other content), and `revert.sh --no-reload`.
- Before the change, `../diag/climb-back-test.sh` switched the same trigger
  on at runtime with the QCA vendor roam command: the driver accepted it,
  but no HIGH RSSI roam happened in the 20 s before the upstream AP
  deauthenticated the Mudi (reason 34). The runtime setting is lost at every
  gl-repeater rebuild, which is why this is in the ini.

## Deployed 2026-12-03 (`deploy.log` on the router)

| Time | |
|---|---|
| 20:13 | `push.sh` (6 files verified), `preflight.sh`: state before, upstream supplicant, 2 APs, uplink ok |
| 20:22:17 | deploy: dead-man armed (600 s), ini applied, driver reload |
| 20:22:40 | `wifi up` exited 1 with the same GL warnings as the earlier reloads |
| 20:23:02 | APs up, gl-repeater [11809] connected, uplink answers, upstream supplicant, ini after |
| 20:23:23 | confirmed after a 20 s re-check |

The router had no Wi-Fi from about 20:22:24 to 20:23:02. The laptop on the
Mudi's 5 GHz AP was offline 103 s (20:22:17 to 20:24:00): it lost the AP at
20:22:26 and rejoined only at 20:23:58, a minute after the APs were back.
After the reload: uplink on 5805 MHz, 5 GHz AP on 5805 MHz, 2.4 GHz AP on
2462 MHz (ACS). The log lines carry the tag `stationary-roam`, because the
kit uses that kit's `lib.sh` for the reload and the health checks.

## Not verified yet

That the firmware roams back on its own. The test is a walk: out until the
uplink drops to 2.4 GHz, then back toward the AP, with `../diag/probe.sh`
logging; the firmware's `[ROAM_TRIGGER] ... Reason: "HIGH RSSI"` lines in
`/etc/sys_log` show the climb back. The 2.4 GHz fallback itself is blocked
whenever the Mudi's 5 GHz AP has been pushed onto 2.4 GHz, which happens
after an uplink roam to 6 GHz (`../ap-6g/README.md`).

## Steps

1. `./push.sh`: the kit to `/root/climb-back-20261203`, hashes checked.
   Needs `/root/stationary-roam-20261203/lib.sh`.
2. `../tools/mudi-ssh.sh 'sh /root/climb-back-20261203/preflight.sh'`
   (read-only).
3. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/climb-back-deploy.pid -x /bin/sh -- /root/climb-back-20261203/deploy.sh'`,
   then read `deploy.log` there. One driver reload; a 600 s dead-man
   reverts unless the APs, a new gl-repeater connection, the uplink and the
   upstream supplicant come back with the ini applied.
4. Revert: `sh /root/climb-back-20261203/revert.sh manual` (restores 0x4260C,
   reloads the driver, reboots if the APs do not return). Run it before the
   stationary-roam revert, whose ini restore refuses a file it does not know.

Later change: 21:33 `../early-fallback` added `rssi_pref_5g_rssi_thresh=70`
to this kit's ini. `triggers-set.sh restore` then refuses (the file is
neither of its pinned ones): revert early-fallback first.

With gate24 (`../gate24`, 2026-12-04): its flag (`SETROAMINTRABAND`) is 0
whenever the uplink is on 2.4 GHz, so this trigger's climb back to 5 GHz is
never blocked; with the flag at 1 the firmware would roam only within the
current band.

## Not published

- `backup/WCNSS_qcom_cfg.ini.before`: this unit's qcacld ini, GL's file.
  The kit pins that file and its result by sha256 (in `router/`) and
  refuses any other ini, so it only applies as is to an ini identical to
  this unit's. The tests need the file in `backup/`; copy it from your
  router (`/etc/misc/wifi/WCNSS_qcom_cfg.ini`) and check its sha256.
- The `evidence/` files named above: raw router logs (they name networks
  and devices); the lines and numbers quoted here come from them.
