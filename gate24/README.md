# gate24: 2.4 GHz for the uplink only while moving

The user, 2026-12-03: "You can use the movement indicator to determine if
2.4 should be used also, and also the current bandwidth usage to see if the
usage will fit"; then, for the design below (Q8), "yes, build it". Design
and evidence: `../adaptive-roaming/README.md`, "Gating 2.4 GHz on motion and
load".

Why: the upstream APs end 2.4 GHz sessions. 0b:00:03 dropped the Mudi about
31 s into each of its three sessions, and 0b:00:04 refused 3 of 4 attempts
(`../fallback-tune/README.md`, desk tests). On the move, 2.4 GHz can bridge
a weak stretch; where the Mudi stays put, it would be dropped every ~31 s.

## What it does

`router/gate24.sh`, a procd service, once a second:

- reads the uplink's BSSID, band, signal and byte counters;
- motion from the signal of the AP in use only (a roam's step is not
  motion): "moving" once the 10 s range is >= 6 dB on two samples in a
  row; "still" after 120 s without that and a standard deviation under
  2 dB over >= 60 samples of the last 120 s (the detector chosen in Q2,
  now per AP). No sample within 3 s of an AP change or reconnect, and
  none above -15 dBm: the driver reports -1 and -8 dBm then (v2, after
  two false "moving" on 2026-12-04);
- load: the average over 10 s; "high" above the threshold, "ok" again
  under 80 % of it. The threshold is a `load_max=<Mbit/s>` line in
  `/etc/mudi7/gate24`, read at start, set by `install.sh load_max=<n>`;
  without it, no load gate. 8 Mbit/s since 2026-12-04 10:23;
- the driver's `SETROAMINTRABAND` (1: the firmware roams only within the
  uplink's band): 0 on 2.4 GHz, so the uplink can climb back; 0 on 5 GHz
  while moving with the load ok; 1 otherwise. Set only when that changes,
  read back after each set (a failed set is retried every 10 s), read
  every 30 s and set again if the driver lost it (driver reload), and set
  again on a new uplink interface (gl-repeater rebuilds);
- logs each decision to `/tmp/gate24.log` and syslog (tag `gate24`), with
  a status line every 60 s;
- on stop (TERM, INT, HUP) sets the flag to 0: roaming as before this kit.

`/tmp/gate24.force` holding `moving` or `still` overrides the motion state
(desk tests); delete it to go back to the detector.

The switch was tested on its own at 23:36
(`../adaptive-roaming/evidence/intraband-test-2026-12-03-2336.txt`): with
the flag set, a forced roam to 2.4 GHz did not start. On the firmware's own
low-signal roams (2026-12-04, desk, below): with the flag at 1 the scan
still covers the 2.4 GHz channels, but no 2.4 GHz AP is a candidate.

## Files on the router

| Path | |
|---|---|
| `/usr/lib/gate24/gate24.sh` | the daemon |
| `/usr/lib/gate24/qcacld-drvcmd` | copy of `/root/diag/qcacld-drvcmd` (sha256 `3df9d590...`, `../tools/qcacld-drvcmd.c`) |
| `/etc/init.d/gate24` | `router/gate24.init`: procd, START=99, restarts the daemon if it dies |
| `/etc/mudi7/gate24` | on while this file exists |
| `/tmp/gate24.log`, `/tmp/gate24/` | log (kept under 512 KB), sample rings |

Kit: `/root/gate24-20261203/` (`push.sh` copies and verifies it).

- Install and start: `sh /root/gate24-20261203/install.sh [load_max=<n>]`
  (new files only; refuses if any exists with other content; waits for
  the first decision). To change a file or the threshold: `uninstall.sh`,
  then `install.sh` again.
- Off, files kept: `rm /etc/mudi7/gate24 && /etc/init.d/gate24 stop`.
- Remove: `sh /root/gate24-20261203/uninstall.sh` (stops it, sets the flag
  to 0 and reads it back, removes the files).

## Tests

`test/gate24-check.sh SHELL...`: 27 checks per shell (BusyBox ash and
dash; the daemon's awk is BusyBox awk). The daemon runs against a fake
driver and a scripted sample per second:
- still at the desk;
- a walk, then still again;
- a walk, then a 5 dB wobble that must stay "moving";
- a roam's signal step (no motion);
- a 2.4 GHz uplink and back;
- STA rebuilds under the same and a new name;
- a driver that loses the flag;
- a drop and reconnect;
- the force file;
- the load gate, on and off, and its threshold from the flag file;
- the driver's -1 and -8 dBm readings after a roam and a reconnect;
- a driver that ignores the set;
- TERM;
- no uplink interface.

Then install and uninstall run in a sandbox. Nine mutations of the daemon
(motion across APs, 2.4 GHz not 0, no re-apply on a new STA, no 30 s
check, no retry throttle, no clear on exit, no calm needed for "still",
the load gate never reopening, readings unfiltered) each fail their
check.

## Deployed 2026-12-04 (`evidence/deploy-2026-12-04-0001.txt`)

| Time | |
|---|---|
| 00:00:51 | `push.sh` (5 files verified); flag 0, gate24 not installed |
| 00:01:00 | `install.sh`: files in place, service enabled (S99, K10) and started; first decision "flag 1 on wlan4 (still, load ok)" |
| 00:01:13 | force file `moving`: flag 0; removed at 00:01:16: flag 1 |
| 00:01:18 | `kill -9` of the daemon: procd restarted it at 00:01:23, flag 1 again |
| 00:01:27 | service stop: "exit: flag 0 on wlan4 (read 0)" |
| 00:01:29 | service start: flag 1; left running |

The probe passed 50 of 50 gateway pings from 00:00:50 to 00:01:43. Not
tested yet: a walk (the detector on real motion, and the firmware's own
roams with the flag set), a reboot, a driver reload.

gate24 changes only the runtime flag, so it is independent of the ini kits.
A driver reload (for example `../fallback-tune/router/revert.sh`) brings
the flag back to the ini's default (0, per the source) and a new uplink
interface; the daemon sets it again on the new interface, or at its next
30 s check if the interface keeps its index.

## v2 and desk tests, 2026-12-04

- v2 (`router/gate24.sh` 60ef1e38, installed 09:48:13 by uninstall and
  install; v1 kept as `/root/gate24-20261203/gate24.sh.ba8410fb`): the
  driver's -1 and -8 dBm readings right after a roam or reconnect made v1
  log "moving" twice (09:40:08, 09:43:57) and hold the gate open for 2
  minutes on the desk. After the update, three roam or reconnect events
  brought no false "moving" (`evidence/update-2026-12-04-0948.txt`).
- The firmware's own LOW RSSI roam with the flag at 1 and at 0, from a
  weak 5 GHz AP (`../adaptive-roaming/evidence/gate-scan-test-2026-12-04-0938.txt`):
  the same scan list both times, {2412 2437 2462 5180 5240 5745 5805};
  0 candidates on 2.4 GHz with the flag at 1, 3 with it at 0 (0b:00:03, 0b:00:06,
  0b:00:07). 0b:00:01 (5 GHz) won both times.
- Throughput (`evidence/throughput-2026-12-04-1013.txt`): 5 GHz at the
  desk 255.5 Mbit/s; 2.4 GHz on 0b:00:03 at -67 dBm 11.5 Mbit/s (one 6 s
  sample, one TCP stream). The uplink's byte counter matched both the
  router's own download and a laptop download through the Mudi within
  4 % (protocol overhead), so the load gate sees forwarded traffic.
- v3 (`router/gate24.sh` 80cf4c43, `install.sh` 4701ab3a), installed
  10:23:41 with `load_max=8` (the user: "yes, set it to 8"; v2 kept as
  `gate24.sh.60ef1e38`): with a laptop download through the Mudi, the load
  went high within 2 s and the flag went to 1 while "moving"; 10 s after
  the download the load was ok again (`evidence/load-max-2026-12-04-1023.txt`).
  The gate reopening while still moving was not seen live (the checks
  ended the forced "moving" too early); the stub test covers it.
- A forced roam in the same second as a flag change failed inside the
  firmware ("Start handoff failed- internal error", 09:56:20). The test
  scripts now wait 3 s. Whether the firmware's own roams can hit this
  when gate24 changes the flag is not known.

## Not published

The `evidence/` files named above are raw router logs and are not
published (they name networks and devices); the lines and numbers quoted
here come from them.
