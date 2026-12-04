# Diagnostics for roaming tests on the Mudi 7

Router-side scripts go to `/root/diag/` on the Mudi; run the long ones
detached (`start-stop-daemon -S -b -m -p <pidfile> -x /bin/sh -- <script>`)
so a dropped SSH session or a channel switch cannot stop them. Each file's
header has its exact usage.

| Script | Side | What it does |
|---|---|---|
| `probe.sh` | router | once a second: gateway ping through the STA, the supplicant's state and BSSID, cfg80211's link and signal (`/tmp/probe.log`) |
| `trace-on.sh` / `trace-off.sh` | router | cfg80211 tracepoints plus 11 kprobes on the driver's roam and SAE functions; `trace-off.sh` converts the trace to wall-clock time with a calibration marker and removes the kprobes |
| `roam-desk.sh` | router | host-forced roams between two BSSIDs through the running supplicant (`wpa_cli roam`), N rounds |
| `collect.sh` | router | after a test: roam-test log, probe changes and failures, supplicant roam lines, kernel and gl-repeater lines, the trace (`FROM=HH:MM:SS`) |
| `archive-logs.sh` | laptop | stops the probe and trace, copies the router's Wi-Fi debug logs, the probe and test logs and the gate24 log to `../router-logs/` (ignored by git) |
| `clear-logs.sh` | router | truncates the Wi-Fi debug logs and the gate24 log in place before a walk, deletes the probe and test logs |
| `gnss-test.sh` | router | turns the RG650V's GNSS on, polls for a fix and satellites, turns it off again |
| `motion-replay.py` | laptop | replays the adaptive-roaming motion detector over a `probe.sh` log |
| `roam-profile-test.sh` | router | desk test of runtime roam settings (`SETROAMTRIGGER`, `SETROAMSCANPERIOD`) on a weaker AP, with a dead-man |
| `trigger-watch.sh` | router | sets a runtime roam trigger for a walk, logs the driver's trigger, BSSID and signal every 10 s, and puts the old trigger back after N hours |
| `ft-trial.sh` | router | 802.11r on the running STA without persistence: `on` adds FT-SAE to the network's `key_mgmt` and reconnects (back to SAE if not COMPLETED in 20 s), `off` undoes it |
| `fallback-24-test.sh` | router | moves the uplink to the network's strongest 2.4 GHz AP seen in the latest scan (or `FB_TARGET`) with a temporary `bssid` pin (hints are ignored by the driver), unpins, waits `FB_HOLD` (60) s for a return to 5 GHz, roams back; follows gl-repeater rebuilds (name or ifindex change) |
| `climb-back-test.sh` | router | the same move (plus a PMKSA flush), then switches the firmware's high-RSSI roam trigger on at runtime (QCA vendor roam CONTROL_SET through `wpa_cli vendor ... nested=1`), waits 120 s and names the roam trigger it sees; restores the vendor bitmap 0x346 |
| `roam24-test.sh` | router | forces one firmware roam (`FASTREASSOC`) from the 5 GHz uplink to a given 2.4 GHz BSS from the latest scan, pings the gateway through it for a hold time (by the clock) with signal and tx retries, then roams back; dead-man after 240 s; exit 3 if the link never reached the target |
| `intraband-test.sh` | router | sets `SETROAMINTRABAND 1` (roam only within the uplink's band), forces a roam to a given 2.4 GHz BSS, follows any drop or STA rebuild, reads the flag back, clears it; dead-man clears it after 200 s; exit 4 if it could not be cleared |
| `gate-scan-test.sh` | router | with gate24 forced still (flag 1) or moving (flag 0): forces a roam to a weak 5 GHz AP, sets the roam trigger at its top signal so the firmware roams on its own, then reports the 2.4 GHz channels in its `ROAM_SCAN` lists and the 2.4 GHz rows in its candidate tables; restores the trigger; dead-man after 150 s; stub test `test/gate-scan-test-check.sh` (11 checks per shell). Run 2026-12-04 09:38 (`../adaptive-roaming/evidence/gate-scan-test-2026-12-04-0938.txt`) |
| `throughput-test.sh` | router | curl downloads through the uplink interface for 6 s on 5 GHz, then (gate24 forced moving) on a given 2.4 GHz AP, by curl's count and the interface counter; roams back; a refused or empty download is a failure (exit 5); stub test `test/throughput-test-check.sh` (11 checks per shell) |
| `ap-switch-back.sh` | router | moves an AP (default wlan1) to the uplink's non-DFS 5 GHz channel at 80 MHz with `hostapd_cli chan_switch`; restarts the AP if hostapd does not report it ENABLED in 20 s; dead-man 120 s. Clients that cannot follow a 2.4 to 5 GHz switch drop (`../ap-6g/README.md`) |

The driver commands go through `../tools/qcacld-drvcmd.c`, installed on the
router as `/root/diag/qcacld-drvcmd`.

Lessons that are now in the scripts:

- A supplicant roam (`wpa_cli roam`) to a 2.4 GHz AP was refused by the
  driver ("policy_mgr_allow_concurrency: disallow connection:16") while both
  of the Mudi's APs were on 2.4 GHz, and the refusal left the supplicant
  DISCONNECTED while the driver stayed connected (2026-12-03 16:24:02).
  `FASTREASSOC <bssid> <channel>` (a firmware roam invoke) to the current
  AP resynchronised it in 1 s; `roam-profile-test.sh` roams only through
  the firmware. With the 5 GHz AP on 5 GHz the driver accepted a 2.4 GHz
  uplink (19:42, 20:01).
- Each run's dead-man watches a marker named after its own PID: a shared
  marker let a later run re-arm an earlier run's dead-man.
- A `FASTREASSOC` whose target is not found is not harmless: the driver
  then disconnects the uplink (`QCA_DISCONNECT_REASON_EXTERNAL_ROAM_FAILURE`)
  and gl-repeater rebuilds it (19:23, 13.5 s offline).
- The supplicant leaves BSS selection to the driver and sends only
  `bssid_hint`/`freq_hint`, which the driver ignored (19:34: hinted 2412 MHz,
  connected on 5805 MHz). Only a `bssid` set on the network is sent as a
  requirement. `set_network` on the connected network flushes its PMKSA
  entry and deauthenticates for every name except `bssid`, `bssid_*`,
  `scan_freq` and `priority` (hostap 2.12.1 `ctrl_iface.c`), so pins are
  set and cleared with `bssid`, never with `freq_list`.
- gl-repeater rebuilds the STA about 5 s after a lost link, sometimes under
  the same name (20:02:27, wlan4 again); the scripts also compare
  `/sys/class/net/<sta>/ifindex`.
- A reconnect that reuses a PMKSA cached for the same AP earlier can end in
  a 4-way handshake timeout (19:58, reason 15); `climb-back-test.sh`
  flushes the cache after its own disconnect.
- QCA vendor commands with a policy need the vendor data flagged nested:
  `iw ... vendor send` is refused ("expected nested data");
  `wpa_cli vendor 1374 <subcmd> <one hex string> nested=1` works.
- `scan_results` lists the supplicant's whole BSS table, which keeps APs
  the latest scan did not see; a connect uses only the latest scan
  (21:12: the pinned 0b:00:04 was not in it, no network was found, gl-repeater
  rebuilt the STA, 12 s down). The BSS `age` is no test either: it counts
  from the driver's sighting, so APs on the channels scanned first were
  7-8 s old right after the scan (21:20). `fallback-24-test.sh` now runs
  `bss_flush 0` (keeps only the BSS in use) before each scan.

- APs change channel (0b:00:02 went from 36 to 149 overnight): a roam forced
  on the old channel finds nothing and drops the uplink (2026-12-04
  09:40:03). The scripts take the channel from the latest scan.
- Right after a roam or reconnect the driver reports the signal as -1, then
  -8 dBm for about 3 s (2026-12-04 09:44:27): `SETROAMTRIGGER -1` was
  refused, and gate24 v1 counted the step as motion. Ignore readings above
  -15 dBm and the first 3 s.
- A forced roam in the same second as a `SETROAMINTRABAND` change failed
  inside the firmware ("Start handoff failed- internal error", 09:56:20);
  wait 3 s after the change.
- `curl -s` exits 0 on an HTTP error: speed.cloudflare.com answers 403 to
  requests of 100 MB and more (09:48). Check `%{http_code}` and the bytes.
- A result line must come from what was measured: the first
  `roam24-test.sh` run (22:55) logged a hold result for a roam the AP had
  refused, and the second (23:13) counted 3 s a round while rounds took
  about 2 s, so its "45 s" hold lasted 29 s. The script now holds only
  after the link reached the target, and by the clock.

`fallback-24-test.sh`, `climb-back-test.sh` and `ap-switch-back.sh` were
stub-tested under BusyBox ash and dash before each run; those harnesses are
not in the repository. `roam24-test.sh` was syntax-checked only before its
first run; its stub test is `test/roam24-test-check.sh SHELL...` (22 checks
per shell). `intraband-test.sh` was stub-tested before its run:
`test/intraband-test-check.sh SHELL...` (18 checks per shell).

## Not published

The `evidence/` files named above are raw router logs and are not
published (they name networks and devices); the lines and numbers quoted
here come from them.
