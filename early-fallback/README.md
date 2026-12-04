# Falling back to 2.4 GHz sooner, and the Wi-Fi country (AU)

Two changes that share one Wi-Fi driver reload (2026-12-03 21:33).

## 1. `rssi_pref_5g_rssi_thresh=70`

The user, after the 20:31 walk: "It's not aggresive enough on switching to
2.4", then "improve the 2ghz experience". On walk 3 the uplink's pings over
5 GHz already failed at -72 and -76 dBm (15:24:40, 15:24:42), but the
driver's candidate scoring kept favouring 5 GHz down to -76.

In the qcacld scoring (`wlan_cm_bss_scoring.c` in the mirror
github Pzqqt/android_kernel_xiaomi_marble@b1ae0192, lines 1792-1811 and
`cm_roam_calculate_prorated_pcnt_by_rssi`), an AP weaker than
`rssi_pref_5g_rssi_thresh` gets no bandwidth, NSS or beamforming credit,
and the band bonus goes to 2.4 GHz APs only. The ini doc
(`cfg_mlme_score_params.h`): "A RSSI threshold above which 5 GHz is not
favored", default 76, range 0-96. The router's ini did not set it. The
driver sends the value to the firmware with the other roam scoring
parameters (`wmi_unified_roam_tlv.c:4422`); GL's wlan.ko has the ini name.

`router/pref-set.sh` inserts the line after `rssi_weightage=40`. It writes
only pinned files: before = the climb-back ini (`ac6e679d...`), after =
`20c8ec3e...`. So this change is reverted before climb-back, and
climb-back before stationary-roam.

The driver logs the scoring parameters only at debug level
(`wmi_debug("... prefer 5g threshold %d")`), so there is no read-back on
the router. No ini error was logged at the load.

## 2. The Wi-Fi country: DE to AU

This unit was bought in Australia (the user, 21:3x: "IT was bought in AU,
and this DE setting should be noted for the readme as it seems default for
EU"), but its Wi-Fi country was DE:

- `/proc/gl-hw-info/country_code` (factory data) is `DE`;
- GL's `get_country_code()` (`/lib/functions/gl_util.sh:64-65`) reads
  `board_special.hardware.country_code`, else that file; the radios' uci
  country (`wireless.wifi0/1/2.country`) was DE too (where GL's defaults
  call it was not traced);
- GL's `/lib/wifi/qcacld32.sh` loads the driver with
  `insmod wlan country_code=<uci country>` (lines 82-100), so the driver ran
  with `country_code=DE` and 802.11d off (`g11dSupportEnabled=0`).

The upstream APs of 'WPA3-Net' advertise US (`iw dev wlan4 scan
dump`: "Country: US", 21:4x); with 802.11d off the Mudi does not follow
them. The "CC:" in the driver's "Connecting to" lines is the Mudi's own
country: DE before the change, AU at 21:34. (Earlier on 2026-12-03 I had
read it as the APs' and told the user they advertise DE; wrong.)

What DE cost: the uplink transmitted 14 dBm on channels 149-165, where the
upstream APs are (5745, 5805 MHz). wireless-regdb (`db.txt`,
git.kernel.org wens/wireless-regdb) has, for the ranges that matter:

| Range | DE | AU | US |
|---|---|---|---|
| 2400-2483.5 MHz | 100 mW | 4000 mW (ch 1-13) | 30 dBm, 2400-2472 (ch 1-11) |
| 5150-5250 MHz (ch 36-48) | 200 mW | 200 mW | 23 dBm for clients |
| 5725/5730-5850 MHz (ch 149-165) | 25 mW (to 5875) | 4000 mW | 30 dBm |

US was considered (user: "US would give us the most bands, yeah?") and not
used: it gives nothing more on the channels the upstream uses and adds
only channels it does not use (120-128, 169-177, 6 GHz above 6585 MHz);
the AU entry's source is the Australian class licence
(legislation.gov.au F2025L01047, Table 8), and US settings in Australia
would be outside it. The country must match where the Mudi is used.

`router/country-set.sh` sets `wireless.wifi0/1/2.country` with uci, after
copying `/etc/config/wireless` (it holds the Wi-Fi keys) to
`/root/early-fallback-20261203/wireless.before`, mode 600, on the router
only. It refuses if the wireless config has uncommitted uci changes or the
radios disagree. A factory reset brings DE back.

## The 6 GHz block after the reload

A reload clears the runtime driver band (`../uplink-band`). `deploy.sh`
applies it again as soon as the uplink's supplicant answers, before the
uplink can settle on 6 GHz; `revert.sh` does the same after its reload.

## Tests

`test/apply-revert-test.sh SHELL...` (sandbox ini, a file-backed uci stub,
the stationary-roam `lib.sh`): 21 checks per shell, 42 with BusyBox ash and
dash on 2026-12-03. They cover:
- pref-set apply, repeat, restore and repeat; one line, right after
  `rssi_weightage=40`, written in place;
- country-set apply, repeat, restore and repeat; the backup has mode 600
  and its content is not printed;
- refusals that change nothing: a `/data` ini copy, another ini,
  uncommitted uci changes, radios that disagree;
- `revert.sh --no-reload`.

Two broken copies (no uncommitted-changes guard; the line inserted after
`RoamRssiDiff=5`) failed 1 and 3 checks.

## Deployed 2026-12-03 (`evidence/deploy-2026-12-03-2133.txt`)

| Time | |
|---|---|
| before 21:33 | `push.sh` (7 files verified), `preflight.sh`: all 8 checks ok |
| 21:33:29 | deploy: 2 APs, dead-man armed (600 s), ini and country applied, driver reload |
| 21:33:52 | `wifi up` exited 1, as at 12:06 and 20:22 |
| 21:34:03 | uplink interface answered after 10 s; 6 GHz block applied while it was still scanning (`set band bitmap: 3`) |
| 21:34:21 | APs up, gl-repeater connected, uplink answers, upstream supplicant, ini after, country AU, 6 GHz off |
| 21:34:42 | confirmed after a 20 s re-check |

| | before (DE) | after (AU) |
|---|---|---|
| driver `country_code` | DE | AU |
| uplink on 5805 MHz, `iw dev ... info` txpower | 14 dBm | 21 dBm |
| `iw phy` limit 2412/2437/2462 MHz | 20 dBm | 30 dBm |
| `iw phy` limit 5180/5240 MHz | 23 dBm | 23 dBm |
| `iw phy` limit 5745/5805 MHz | 14 dBm | 36 dBm |
| enabled 5 GHz channels | 26 of 28 | 22 of 28 |

The uplink's pings failed from 21:33:31 to 21:34:07 (32 of the probe's
once-a-second pings). The laptop (on the 2.4 GHz AP) lost Wi-Fi at 21:33:38;
NetworkManager's first retry failed and the next came after its 90 s
backoff, so it was offline until 21:35:12 (94 s). After the reload the
uplink was on the same 5805 MHz AP and wlan1 followed it from 5220 to 5805.

## Steps

1. `./push.sh`: the kit to `/root/early-fallback-20261203`, hashes
   checked. Needs `/root/stationary-roam-20261203/lib.sh` and
   `/root/uplink-band-20261203/setband.sh`.
2. `../tools/mudi-ssh.sh 'sh /root/early-fallback-20261203/preflight.sh'`
   (read-only).
3. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/early-fallback-deploy.pid -x /bin/sh -- /root/early-fallback-20261203/deploy.sh'`,
   then read `deploy.log` there.
4. Revert: `sh /root/early-fallback-20261203/revert.sh manual` (ini line
   out, country DE, driver reload, the 6 GHz block again; reboots if the
   APs do not return). Run it before the climb-back revert, and after the
   `../fallback-tune` revert (22:19: its ini sits on top of this one).

## Not published

- `backup/WCNSS_qcom_cfg.ini.before`: this unit's qcacld ini, GL's file.
  The kit pins that file and its result by sha256 (in `router/`) and
  refuses any other ini, so it only applies as is to an ini identical to
  this unit's. The tests need the file in `backup/`; copy it from your
  router (`/etc/misc/wifi/WCNSS_qcom_cfg.ini`) and check its sha256.
- The `evidence/` files named above: raw router logs (they name networks
  and devices); the lines and numbers quoted here come from them.
