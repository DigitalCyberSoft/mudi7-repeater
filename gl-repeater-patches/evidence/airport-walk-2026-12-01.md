# Walking through an airport terminal, 2026-12-01 15:04 to 15:13 (+0800)

What prompted this: walking through the terminal past many access points,
the same "DNS" errors came back, and the laptop dropped off the Mudi once and
took a while to get back.

Sources: router `/etc/sys_log` (read 15:13 to 15:16), laptop journal
(`journalctl -u NetworkManager -u iwd -k`). The laptop runs NetworkManager with
the iwd backend.

Network names, BSSIDs and client addresses are replaced with placeholders
(`02:00:00:05:00:NN` and `02:00:00:24:00:NN` are the 5 GHz and 2.4 GHz radios of
lounge AP NN).

## Uplink (gl-repeater, patches 1-4 active)

| Time | Event |
|---|---|
| 15:04:15 | Heartbeat failure, disconnected from Lounge 02:00:00:05:00:01 |
| 15:04:20 to 15:04:29 | connect 02:00:00:05:00:04 ch 149, wwan up 15:04:29 |
| 15:04:47 | Heartbeat failure + deauth, disconnected |
| 15:04:53 to 15:05:03 | connect 02:00:00:24:00:01 ch 11, associated, no IP |
| 15:05:16 | Heartbeat failure, disconnected; 15:05:18 `[no-ip]` disables that BSS |
| 15:05:22 to 15:05:30 | connect 02:00:00:24:00:04 ch 6, wwan up 15:05:30; the lounge gateway stops answering arping at 15:05:50 |
| 15:05:56 | Heartbeat failure, disconnected |
| 15:06:01 to 15:06:14 | connect 02:00:00:24:00:02 ch 1, associated 15:06:11, Heartbeat failure 15:06:13 |
| 15:06:19 to 15:06:57 | connect 02:00:00:24:00:07 ch 1, `connect timeout` after 35 s (patch 3) |
| 15:07:03 to 15:07:21 | scan (107 + 349 + 1 networks), "switch to any", `Airport Free WiFi` 02:00:00:0a:00:01 ch 132 (open), wwan up 15:07:21 |
| 15:08:04 to 15:08:18 | disconnected, then 02:00:00:0d:00:01 ch 149, wwan up 15:08:18 |
| 15:09:06 to 15:09:22 | disconnected, then 02:00:00:0c:00:02 ch 116, wwan up 15:09:22 |
| 15:11:51 to 15:12:06 | disconnected, then 02:00:00:0c:00:03 ch 36, wwan up 15:12:06 |
| 15:12:58 to 15:13:00 | disconnected and reconnected to the same BSS |

- dnsmasq `no servers found`: 15:04:18, 15:04:51, 15:05:59, 15:08:08, 15:09:09,
  15:11:54, 15:13:01. Longest uplink gap: 15:05:56 to 15:07:21 (85 s).
- Every wwan ifup restarted tailscaled through `19-tailscale-iface` (new PIDs at
  15:04:31, 15:05:32, 15:07:23) and, because `tailscale.settings.lan_gateway=1`,
  ran `/etc/init.d/firewall restart` (gl_tailscale lines 269-273). That hook
  comes from the glinet-tailscale-feed package, not from GL's firmware; it was
  fixed the same day in `gl-sdk4-tailscale` 1:1.3.6-1.

## Laptop drops from the Mudi's AP

The Mudi's 5 GHz AP (`wlan1`, 02:00:00:aa:00:05) follows the uplink's channel:
hostapd logs a channel switch at every uplink disconnect (back to 5180 MHz) and
every 5 GHz connect (to the uplink's channel): 5220, 5240, 5580, 5180, 5580,
5180, 5640, 5180, 5765, 5785 MHz. The driver logged
`hdd_sap_restart_with_channel_switch: Vdev 1 channel switch failed` at 15:04:29,
15:06:11, 15:07:17, 15:08:19, 15:09:20, 15:12:05.

| Laptop drop | Laptop log | Router log | Back |
|---|---|---|---|
| 15:06:55.82 | iwd `Deauthentication ... reason: 3, from_ap: false` (local); no kernel message | `SAP(1) Peer 02:00:00:cc:00:01 disassociated reason 3` | 15:07:02 (DHCP), 7 s |
| 15:08:25.17 | NM `ip:dhcp4: restarting`, iwd disconnected, two failed attempts 15:08:26-27 | AP switch 5180 to 5580 failed 15:08:19; laptop disassociated 15:08:28 | 15:08:38 (DHCP), 13 s |
| 15:12:10.73 | iwd `Deauthentication ... reason: 4, from_ap: false` (local, inactivity) | AP switch 5180 to 5765 failed 15:12:05 | 15:12:13 on `wlan0` (2.4 GHz, 02:00:00:aa:00:24) |

Another client (02:00:00:cc:00:02) reconnected at 15:07:25, 15:08:25 and
15:09:26 (moved to 2.4 GHz).

## Reading

- "DNS issues" while walking: uplink gaps (no upstream at all), not dnsmasq
  answers. The lounge SSID's APs faded one after another; gl-repeater kept
  picking the next lounge AP until all were disabled, then scanned and joined
  the airport network.
- Laptop drops at 15:08 and 15:12: each followed a failed AP channel switch by 6
  and 5 s. Interpretation: the AP moved channel and the laptop lost it. The
  15:06:55 drop has no AP channel switch within 44 s; cause not isolated.
- The 2.4 GHz AP (`wlan0`) did not change channel after 15:07:02 while the
  uplink stayed on 5 GHz.
