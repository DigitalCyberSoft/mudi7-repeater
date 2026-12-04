# The Mudi's own 6 GHz AP (2026-12-03)

The 6 GHz AP (`wireless.wifi6g`, ifname wlan2, radio `wifi2`) is off in
GL's E5800 factory defaults: `/lib/functions/gl_util.sh`, `e5800` case,
`wifi6g.disabled='1'`, with no reason given there. The section itself is
complete: the same SSID as the 2.4 and 5 GHz APs, WPA3-SAE, radio `wifi2` with
band 6g, EHT160, channel auto, country DE.

## Result: the driver refused the start

`router/enable.sh` ran at 18:07:50. The 2.4 GHz AP (wlan0), the 5 GHz AP
(wlan1) and the uplink STA (wlan3, 5805 MHz) were up; both APs were on
2412 MHz at the time (see "Channel rules" below). hostapd asked for wlan2 on
5975 MHz at 160 MHz, and the driver refused it as a fourth interface
(`/etc/sys_log`, 18:07:53):

```text
wlan2(vdevid-3): START AP: mode SAP(1) 5975 bw 5 (5MHz 0 10MHz 0)
policy_mgr_get_pcl_4_port: Can't find index for 4th port pcl table
policy_mgr_get_channel_list: pcl is invalid
policy_mgr_get_pcl: failed to get channel list:16
policy_mgr_allow_concurrency: disallow connection:16
__wlan_hdd_cfg80211_start_ap: Connection failed due to concurrency check failure
```

hostapd (`/data/vendor/wifi/hostapd-wlan2.log`, lines 367-408) logged
`nl80211: Beacon set failed: -22 (Invalid argument)`, `Interface
initialization failed`, `wlan2: AP-DISABLED` and `Interface wlan2 wasn't
started`. The script rolled back at 18:08:18: `wifi6g.disabled=1` again,
`wifi multi_down wifi2 wlan2`. The uplink stayed up.

Not tried: the same start with the 5 GHz AP on 5 GHz, or with one of the
other two APs off.

## The first version of the script was wrong about the AP

It took `type AP` in `iw dev wlan2 info` for a running AP. The driver sets
that type before the start and kept it after the refusal. So the run logged
"wlan2 is an AP ... APs 3" and "uplink fine with three APs" about an AP that
never started; the rollback came from the refusal count, which was right.

Now "up" means hostapd's `state=ENABLED` (`hostapd_cli -p
/data/vendor/wifi/hostapd -i wlan2 status`), and the logged channel comes
from hostapd. The refusal count also matches the start failure line. It
ignores `Concurrency not allowed for this channel freq 24xx`: the driver
refused 2.4 GHz uplink candidates 27 times on 2026-12-03, each time while
both of the Mudi's APs were on 2.4 GHz, and none for 5 or 6 GHz. The copy on the router
(`/root/ap-6g-20261203/enable.sh`, sha256 `7ec89a5f6e18a921...`) is the
first version.

## Channel rules seen on 2026-12-03

These come from the 5 GHz AP; any AP on the 5/6 GHz radio shares that radio
with the uplink.

- The 5 GHz AP follows the uplink's channel. The driver moved it within 5 GHz
  23 times that day, for example to 5180 MHz at 17:09:25 and back to 5805 MHz
  at 17:09:35, within a second of each FT roam (`hdd_softap_set_channel_change:
  vdev_id: 1, forced: 0, csa_reason: 5`, then hostapd's `driver starting
  channel switch`).
- When the uplink roamed from 5 GHz to 6 GHz, the driver moved the 5 GHz AP
  to 2.4 GHz at 20 MHz. The AP stayed there after the uplink came back to
  5 GHz, until the next AP restart. This happened 4 times:

  | Move | To | Uplink roam |
  |---|---|---|
  | 12:47:02 | 2462 MHz | 5805 to 6135 MHz (driver log) |
  | 14:00:59 | 2462 MHz | a roam stats event in the same second; target not in the logs |
  | 15:24:44 | 2412 MHz | 5805 to 6135 MHz (supplicant log) |
  | 17:44:52 | 2412 MHz | 5805 to 6135 MHz (supplicant log) |

  Each of the four logged `reg_freq_to_chan_for_chlist: invalid frequency 1`.
  `/etc/sys_log` holds no earlier move of wlan1 to 2.4 GHz; it goes back to
  2026-11-25. Its only earlier 6 GHz uplink was a fresh connect, not a roam
  (2026-12-01 20:06:27, 6135 MHz). The driver started a channel change for
  the AP then (`vdev_id: 1, ... csa_reason: 5`), but no switch followed, and
  the AP stayed on 5180 MHz.
- At 18:30 the 5 GHz AP was still on 2412 MHz (hostapd `status`) with 2
  clients. The 2.4 GHz AP was on the same channel with none, and the uplink
  was on 5805 MHz.

Interpretation, not tested: a 6 GHz AP would fall under the same rule and
leave 6 GHz whenever the uplink is on 5 GHz.

## Moving the 5 GHz AP back: switch test, 2026-12-03 18:42

At the user's request, `../diag/ap-switch-back.sh` moved wlan1 from 2412 MHz
to the uplink's channel with `hostapd_cli chan_switch 5 5805
sec_channel_offset=-1 center_freq1=5775 bandwidth=80 ht vht he eht`. hostapd
reported it ENABLED on 5805 MHz at 80 MHz after 2 s, and the driver accepted
it (`hdd_softap_set_channel_change: vdev_id: 1, forced: 1`). The driver's
usual second step after a move failed here too, as after each of its own
moves (`SAP set channel failed for channel freq: 5805, bw: 2`), and the AP
stayed at 80 MHz.

Throughput from the laptop at the desk (signal -34 dBm on 2.4 GHz, -53 dBm
on 5 GHz), medians of 3 runs in Mbit/s
(`evidence/switch-test-2026-12-03-1842.txt`):

| | AP on 2412 MHz, 20 MHz | AP on 5805 MHz, 80 MHz |
|---|---|---|
| laptop link rate (tx) | 287 | 1081 |
| laptop to router (iperf3) | 175 | 537 |
| router to laptop (iperf3) | 128 | 704 |
| internet upload, laptop (Cloudflare) | 153 | 177 |
| internet download, laptop | 122 (Cloudflare) | 232 (kernel.org) |
| internet download, router alone | 277 (Cloudflare, 2 runs) | 232 (kernel.org) |
| ping to the router, avg | 6.9 ms | 5.5 ms |

The two download sources differ because Cloudflare answered `429 Too Many
Requests` (`Retry-After: 3334`) after about 30 test downloads. The comparison
still holds: on 2412 MHz no download through the AP could pass the AP hop's
126-133 Mbit/s. On 5805 MHz the laptop got the same median as the router
alone from that source, so the uplink, not the AP, set the limit.

The cost: the laptop did not follow the switch. Its kernel logged `BSS
02:00:00:aa:00:05 switches to unsupported channel (0 MHz), disconnecting`
at 18:42:53. Then the AP rejected it temporarily (`comeback duration 1000
TU`, then status 30). Its attempt on the 2.4 GHz AP timed out, and
NetworkManager waited 89 s before the next try. The laptop was back at
18:44:27, about 93 s without Wi-Fi. The laptop's log for that day shows the
same message at 14:01:00, when the driver moved this AP from 5805 to
2462 MHz, and no disconnect during four moves within 5 GHz (14:43 to
14:44). So this client drops on a switch between bands and follows one
within a band. The cause of "(0 MHz)" is not isolated; a capture of the
AP's beacons during a switch between bands would show what it announced.

The AP now follows the uplink within 5 GHz again. The next uplink roam to
6 GHz puts it back on 2.4 GHz.

Later the same evening: a roam to 6 GHz at 20:32:02 put it on 2.4 GHz again,
and on the walk that followed the driver then refused 2.4 GHz uplink
candidates. Since 20:57 the uplink is kept off 6 GHz (`../uplink-band`, a
runtime driver band of 2.4 + 5 GHz), and at 21:06:01 `../diag/ap-switch-back.sh`
moved the AP from 2462 back to 5805 MHz (2 s; its one client stayed). A
6 GHz AP of the Mudi's own would need that band setting restored first.

## Files

- `router/enable.sh`: the guarded enable. It refuses unless `wifi6g` is a
  WPA3 AP with an SSID and key and is disabled, radio `wifi2` is on, and the
  uplink is up. It backs up `/etc/config/wireless` first: router only, mode
  600, because the file holds Wi-Fi keys. Then it enables `wifi6g` and runs
  `wifi multi_up wifi2 wlan2`. It waits up to 30 s for hostapd's
  `state=ENABLED`, checks the uplink, and disconnects and reconnects the
  uplink once. Last, it counts concurrency refusals in sys_log. Any failure
  rolls back; a 300 s dead-man covers a run that dies. Log:
  `/root/ap-6g-20261203/enable.log`.
- `test/enable-test.sh <shell>...`: 13 checks per shell, 26 with BusyBox ash
  and dash. The stubs model 18:07: wlan2 gets type AP, hostapd never reaches
  ENABLED, and the driver's lines land in sys_log. The first version fails 5
  of the 13, including both checks for that case.

## Revert by hand

`uci set wireless.wifi6g.disabled=1; uci commit wireless; wifi multi_down wifi2 wlan2`.
The wireless backup is `/root/ap-6g-20261203/wireless.before` (Wi-Fi keys,
mode 600, router only).

## Not published

The `evidence/` files named above are raw router logs and are not
published (they name networks and devices); the lines and numbers quoted
here come from them.
