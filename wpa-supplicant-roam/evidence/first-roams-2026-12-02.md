# First roams with upstream wpa_supplicant 2.12.1 (2026-12-02)

Sources:
- the upstream supplicant's debug log (`-dd -t`), filtered around the roams;
- kernel, gl-repeater and wpa-roam lines from `/etc/sys_log`;
- `deploy-2026-12-02.log` (in this folder).

The raw logs are not published: they identify networks and devices, and the
SAE debug output gives away the network password's length. The network name
and BSSIDs below are placeholders.

Times are local (+0800). The supplicant log stamps are epoch seconds (`-t`).

## Setup

- **Uplink:** "WPA3-Net", WPA3-SAE. UCI has `encryption='ccmp'`, `sae='1'` and a `bssid` hint of `02:00:00:0b:00:03`. BSSIDs seen: `02:00:00:0b:00:01` (5805 MHz) and `02:00:00:0b:00:02` (5180 MHz).
- **Install:** upstream through the wrapper at 17:20:50 (gl-repeater restart). The STA came back as `wlan4` (it was `wlan3` before the restart).
- **Firmware setting:** `DisableFwTriggerRoamingByDefault=1`, unchanged.

## Timeline

- **17:21:18:** SAE connect through `NL80211_CMD_EXTERNAL_AUTH` to `02:00:00:0b:00:01`.
  - Driver: `send FW disable trigger roaming vdev=2 usr_disabled=0 ini_default_disable=1`, the same line as under GL's binary (17:13:20, and 1 Dec).
  - Upstream then sends Qualcomm's roaming policy (`Roaming policy: allowed=1`). The driver rejects it: `wlan_hdd_cfg80211_set_fast_roaming: ROAM_CONFIG: sme_config_fast_roaming failed with status=16`.
- **17:32:04 to 17:32:07: first roam.**
  1. The firmware triggers `ROAM_TRIGGER ... Reason: "PER"`.
  2. It asks for SAE with `02:00:00:0b:00:02` (`External auth action: 0`). Upstream runs the SAE commit; the AP answers status 126, so it retries with hash-to-element. The confirm succeeds, and `External auth status: 0` and `NL80211_CMD_SET_PMKSA` follow.
  3. The firmware reports `ROAM_RESULT ... SUCCESS`, then the roam+auth vendor event. Upstream logs `connection authorized` and `CTRL-EVENT-CONNECTED - Connection to 02:00:00:0b:00:02 completed`. GL's binary returns at this point ("don't roam").
  4. Upstream sets the state `COMPLETED -> ASSOCIATED` and issues four `DEL_KEY` calls.
  5. The roaming policy is sent again and fails with status 16.
  6. 29 ms after the roam event, the driver sends `NL80211_CMD_DISCONNECT` with reason 2 (`PREV_AUTH_NOT_VALID`), and `CTRL-EVENT-DISCONNECTED` follows.
  7. At 17:32:07: `hdd_sap_restart_with_channel_switch: Vdev 1 channel switch failed`. The Mudi's AP on that radio did not follow the uplink from 161 to 36.
  8. gl-repeater logs `connected to WPA3-Net ...`, `interface "wwan" up`, and no portal. It does not reconnect.
- **17:38:05 and 17:51:30: two more `PER` roams, both `SUCCESS`.**
  - The supplicant logs `Pending roam indication, delay processing roam+auth vendor event`.
  - About 1 ms later the driver disconnects, again with reason 2. Upstream deleted no keys this time.
  - Kernel: `WARNING: CPU: ... at net/wireless/sme.c:1088 __cfg80211_roamed`, logged at 17:38:06 and 17:51:30.
  - The AP channel switch fails again (17:38:07, 17:51:31).
  - At 17:38:06 gl-repeater logs a `STATUS` timeout and `arping fail 1 / 15`, then nothing more.
- **17:53:57:** `wpa_state=DISCONNECTED`, and `iw dev wlan4 link` reports `Not connected.`.
- **17:55:21:** `ping -I wlan4 1.1.1.1` gets 3/3 replies (about 7.7 ms). `wwan` has been up since 17:21:18, and the Mudi is reachable over the tailnet.

## Roam triggers in `/etc/sys_log`, 1 to 2 Dec

| Period | Supplicant | ini | Triggers and results |
|---|---|---|---|
| 1 Dec before 14:36:49 | GL | 1 | 6× `LOW RSSI`, all `FAILED Reason: SCAN NOT STARTED` |
| 1 Dec 14:36:49 to 14:53:16 | GL | 0 | `HIGH RSSI`, 2× `BTM TRIGGER`, all `SUCCESS` (GL dropped them) |
| 2 Dec 17:12 to 17:20:50 | GL | 1 | `LOW RSSI` FAILED; `BACKGROUND SCAN` SUCCESS at 17:13:11 (GL's `wlan5` log has one "don't roam"); `BACKGROUND SCAN` "CURRENT AP STILL OK" |
| 2 Dec after 17:20:50 | upstream | 1 | 3× `PER`, all `SUCCESS` |

## Findings

1. Upstream processes the firmware roam, including SAE external authentication with the new AP and the roam+auth event. GL's binary drops the same event.
2. The driver disconnects within 1 to 29 ms after each roam, whether or not the supplicant processed it. That fits the 1 Dec reading of a driver-side handover-failure disconnect. The cause is not isolated; this log extract has no driver disconnect source code.
3. After the first disconnect, cfg80211 and the supplicant consider `wlan4` disconnected, while the firmware keeps an association that carries traffic. Later roams hit the cfg80211 warning. How long this state holds (GTK rekeys, a real link loss) is not yet observed.
4. The Mudi's AP on the uplink's radio failed to follow every channel change, as on 1 Dec.
5. Correction to the 1 Dec notes:
   - With ini=1 the firmware still roams on `BACKGROUND SCAN` and `PER` triggers; ini=1 blocks the `LOW RSSI` ones ("SCAN NOT STARTED").
   - Upstream's roaming-policy command changed nothing, because it failed both times.
   - Firmware roaming was therefore already happening under GL's binary, which dropped the roams.
