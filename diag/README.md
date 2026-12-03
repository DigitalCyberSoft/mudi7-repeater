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
| `archive-logs.sh` | laptop | stops the probe and trace, copies the router's Wi-Fi debug logs to `../router-logs/` (ignored by git) |
| `clear-logs.sh` | router | truncates the Wi-Fi debug logs in place before a walk |
| `gnss-test.sh` | router | turns the RG650V's GNSS on, polls for a fix and satellites, turns it off again |
| `motion-replay.py` | laptop | replays the adaptive-roaming motion detector over a `probe.sh` log |
| `roam-profile-test.sh` | router | desk test of runtime roam settings (`SETROAMTRIGGER`, `SETROAMSCANPERIOD`) on a weaker AP, with a dead-man |
| `ft-trial.sh` | router | 802.11r on the running STA without persistence: `on` adds FT-SAE to the network's `key_mgmt` and reconnects (back to SAE if not COMPLETED in 20 s), `off` undoes it |

The driver commands go through `../tools/qcacld-drvcmd.c`, installed on the
router as `/root/diag/qcacld-drvcmd`.

Lessons that are now in the scripts:

- A supplicant roam (`wpa_cli roam`) to a 2.4 GHz AP is refused by the
  driver while the Mudi's own APs run ("policy_mgr_allow_concurrency:
  disallow connection:16"), and the refusal leaves the supplicant
  DISCONNECTED while the driver stays connected (2026-12-03 16:24:02).
  `FASTREASSOC <bssid> <channel>` (a firmware roam invoke) to the current
  AP resynchronised it in 1 s; `roam-profile-test.sh` roams only through
  the firmware.
- Each run's dead-man watches a marker named after its own PID: a shared
  marker let a later run re-arm an earlier run's dead-man.
