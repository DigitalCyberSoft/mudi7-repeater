# Mudi 7 repeater mode: why the uplink keeps dropping, and what we're doing about it

This repo holds notes, fixes and evidence from running a GL.iNet Mudi 7
(GL-E5800, firmware 4.10.4) as a travel router in repeater mode. In that mode
it joins the venue's Wi-Fi and shares it with my own devices.

In places with lots of access points under one network name, like the
airport lounge where most of this was measured, it kept losing that uplink,
and browsers kept throwing "DNS not found" errors. This is what we found when
we took it apart, what we changed on our unit, and what's still broken.

Not affiliated with GL.iNet. Everything here was done on one Mudi 7 running
firmware 4.10.4, and the install scripts check file hashes and refuse to run
on anything else.

## The short version

- **The "DNS errors" weren't really DNS.** They were the Wi-Fi uplink
  dropping. While the uplink is down, the router's DNS server has nobody to
  ask, so every lookup fails and the browser blames DNS.
- **GL's repeater locks the uplink to a single access point.** A venue might
  run dozens of APs under the same name, but the Mudi sticks to the one it
  picked.
  - When that AP fades, the Mudi can't step over to the next one. It waits
    for GL's repeater manager to notice, blacklist the AP, rescan and
    reconnect.
  - That cost about a minute per drop. Once, a bug made it hang for 11
    minutes.
- **The Mudi 7's wpa_supplicant throws roams away.** The Wi-Fi chip's
  firmware moves to a better AP on its own. The supplicant (the program that
  handles the Wi-Fi login) discards that news with a log line that literally
  says "don't roam", and then the driver disconnects.
  - That code is recent: an older build of the same package, still on GL's
    own download server, doesn't have it.
- **It's not a GL-wide thing.** We checked seven other current GL firmware
  images.
  - Only one of them, the Slate 7, has a Wi-Fi stack that could use such a
    branch, and its supplicant doesn't have it.
  - On the other six it would have nothing to act on.
  - So it isn't a stay-put default that the Mudi 7 picked up by accident:
    the battery-less Slate 7 doesn't have it. The idea behind such a
    default does hold: a router that never moves only needs to roam when
    its AP fades or fails, and ours, sitting still overnight, roamed 16
    times anyway (details below).
- **The driver faked a disconnect after every roam.** With upstream
  wpa_supplicant 2.12.1 the roam got processed properly, but the Wi-Fi
  driver then disconnected within milliseconds.
  - GL's `wlan.ko` reports every finished roam twice: as a roam, then as a
    disconnect from the AP. Qualcomm's public driver code reports the roam
    only. The fake disconnect left the kernel thinking nobody owned the
    connection, so the next roam that needed a fresh SAE handshake hung,
    and the next roam report was thrown away.
  - A one-byte patch of the driver fixed it on 3 Dec
    ([`wlan-driver-fix/`](wlan-driver-fix/README.md)). On the next walk
    every roam completed: 1.0 to 1.3 seconds from the firmware's trigger to
    its result, the scan for a better AP and the SAE handshake included.
  - Three small supplicant patches cover what's left: the stock driver, a
    scan that never got retried, and duplicate SAE frames.
- **802.11r is on.** The venue's network supports Fast BSS Transition
  (FT-SAE), and since 3 Dec 17:08 our Mudi uses it where offered
  ([`ft-sae/`](ft-sae/README.md)). Four test roams at the desk took 0.32
  to 0.43 seconds from the firmware's trigger to its result, with no SAE
  handshake (forced roams to a known AP, so not quite comparable with the
  walk).
- **Sitting still didn't stop the drops.** Overnight on 2 to 3 Dec the Mudi
  didn't move, and still roamed 16 times and lost its uplink 3 times.
  - All 3 drops were gl-repeater's own gateway check giving up after about
    30 seconds without an answer from the venue's gateway. Each one also
    restarted the Mudi's own access point on the uplink's radio, kicking
    devices off it.
  - On 3 Dec we switched off packet-error and background-scan roaming (weak
    signal, lost beacons and AP steering can still trigger a roam), made the
    check wait about 2 minutes, and stopped it restarting the Mudi's Wi-Fi
    ([`stationary-roam/`](stationary-roam/README.md)). Too early to judge.
- **A roam to 6 GHz cost the Mudi its 5 GHz AP.** On a walk on 3 Dec the
  uplink's first roam went to a 6 GHz AP, and in the same second the driver
  moved the Mudi's own 5 GHz AP down to 2.4 GHz. With both of its APs on
  2.4 GHz, the driver then refused every 2.4 GHz AP for the uplink
  ("Concurrency not allowed"). We keep the uplink on 2.4 and 5 GHz now, a
  runtime driver setting ([`uplink-band/`](uplink-band/README.md)).
- **Check your Wi-Fi country.** Our unit was bought in Australia, but its
  factory data says DE (`cat /proc/gl-hw-info/country_code`), and its radios
  ran as DE. That capped the uplink at 14 dBm on channels 149 to 165; as AU
  it transmits at 21 dBm there ([`early-fallback/`](early-fallback/README.md)).
  It looks like an EU default; we have seen one unit.
- **Dropping to 2.4 GHz at the edge of coverage: the Mudi can, the venue's
  APs won't keep it there.** A forced roam from 5 to 2.4 GHz passed traffic
  at the desk (15 of 15 pings). But the venue's Ubiquiti APs push 2.4 GHz
  clients away: the nearest AP refused 3 of the Mudi's 4 attempts on its
  2.4 GHz radio, and another AP disconnected the Mudi about 31 seconds into
  each of the three 2.4 GHz sessions we left running. On a walk with
  settings that favour 2.4 GHz at a distance
  ([`fallback-tune/`](fallback-tune/README.md)), the one roam to 2.4 GHz
  passed nothing and cost 72 seconds (that roam would have qualified under
  the earlier settings too).
- **So 2.4 GHz is now only allowed while the Mudi is moving.** A small
  service, [`gate24/`](gate24/README.md), watches the uplink's signal (a
  change of 6 dB within 10 s on the same AP means moving) and its traffic,
  and sets a driver flag that keeps the firmware's roams on the current
  band. 2.4 GHz is allowed only while moving and while the uplink carries
  under 8 Mbit/s (2.4 GHz gave us 11.5 Mbit/s at -67 dBm against 255.5 on
  5 GHz at the desk). Desk-tested: with the flag set, the firmware's own
  low-signal roam listed no 2.4 GHz AP as a candidate; without it, three.
  A walk is still to come.

## What it looked like

- **Long uplink outages:** about a minute whenever the uplink AP changed.
  One outage lasted 651 seconds and only ended when the repeater was switched
  off and on by hand.
- **Walking through an airport terminal:** in nine minutes the router's DNS
  server logged "no servers found" seven times, and the longest uplink gap
  was 85 seconds
  ([evidence](gl-repeater-patches/evidence/airport-walk-2026-12-01.md)).
- **Clients falling off the Mudi's 5 GHz network:** this happened 5 to 6
  seconds after the Mudi's AP failed to follow the uplink to a new channel.
- **Firmware roaming switched on as a test:** 4 outages of 10 to 19 seconds
  in 15 minutes, one per roam
  ([evidence](gl-repeater-patches/evidence/firmware-roaming-outages-2026-12-01.txt)).

## What's going wrong

The first five live in GL's repeater manager (`gl-repeater`) and in the
Qualcomm script that writes the supplicant's config. They are fixed locally in
[`gl-repeater-patches/`](gl-repeater-patches/README.md).

1. **The uplink is pinned to one AP.**
   - gl-repeater writes the chosen AP's BSSID into the Wi-Fi config.
   - The script that writes wpa_supplicant's config turns that into
     `bssid=`, which means "this AP and no other". All 44 connections in our
     log from before the fix went out pinned.
   - Fix: write `bssid_hint=` instead, which is a preference rather than a
     requirement.
2. **A connection attempt can wait forever.**
   - gl-repeater cancels its 35-second connect timeout every time its status
     loop wakes up, even when the wake-up carries no news.
   - Two of its recovery paths react to the same drop, and one of them wakes
     the other's fresh attempt with nothing to report. That attempt then
     waits with no timeout at all: the 11-minute outage.
   - Fix: cancel the timeout only when a real event arrives.
3. **Disconnects from the AP actually in use are ignored.**
   - gl-repeater only listens for disconnects that name the AP it asked for.
     Once the supplicant may pick a different AP (fix 1), those disconnects
     would go unnoticed.
   - Fix: accept them once the attempt has connected.
4. **Switching bands can leave the old supplicant running.**
   - The teardown command stops the first Wi-Fi interface with a matching
     name, and gl-repeater gives the guest networks those same names.
   - So the command can stop the guest network instead. Our orphaned
     supplicant ran for about two and a half hours and wrote 13.6 MB of logs.
   - Fix: stop the supplicant explicitly first.
5. **A quiet gateway restarts the Mudi's own Wi-Fi.**
   - gl-repeater has a gateway check: it ARP-pings the venue's gateway, and
     after 15 failed tries 2 seconds apart (about 30 seconds) it tears the
     uplink down and reconnects.
   - That teardown also restarts the Mudi's own AP on the uplink's radio, so
     your devices get kicked off even when the problem is upstream.
   - All three uplink drops on the night of 2 to 3 Dec came from this check.
   - Fix 5: keep the AP up for this reconnect. We also raised the limit to 60
     tries (about 2 minutes) with an option gl-repeater already reads
     (`repeater.@main[0].inactive_check_cnt`, default 15).

The rest live in the closed-source Wi-Fi driver and in the supplicant binary,
so there's nothing to patch directly:

6. **The Mudi's own AP has to follow the uplink, and often fails to.** The
   AP shares a radio with the uplink, so when the uplink changes channel the
   AP has to move with it.
   - The driver logged `Vdev 1 channel switch failed` six times during a
     nine-minute walk, and after each of the three roams we watched on 2 Dec.
   - Clients on that band dropped a few seconds later.
7. **The supplicant discards firmware roams** ("don't roam", next section).
8. **The driver disconnects right after a roam even when the supplicant
   handles it** ([`wpa-supplicant-roam/`](wpa-supplicant-roam/README.md)).
   - Afterwards the router's own view of the link says "disconnected" while
     the firmware keeps passing traffic.
   - It works, but it's a strange state, and we don't know yet how long it
     stays harmless.

The firmware also roams more than its settings suggest. The driver config
has `DisableFwTriggerRoamingByDefault=1`, but roams triggered by background
scans and by packet errors (`PER`) went ahead anyway on 1 and 2 Dec, and GL's
supplicant dropped them. We first thought the setting at least blocked the
low-signal roams, but overnight on 2 to 3 Dec two of those went through too.

## The "don't roam" branch

### What it is

In the nl80211 layer of the Mudi 7's wpa_supplicant (package
`wpa-supplicant-qcacld` 1.0-1), the function that handles connect events has
an extra check that upstream doesn't. Reconstructed from the disassembly:

```c
if (cmd == NL80211_CMD_ROAM) {      /* not in upstream hostap */
        wpa_printf(MSG_DEBUG, "nl80211: Ignore connect event (cmd=%d) don't roam", cmd);
        return;
}
```

The check reads nothing but the event type: no setting, no driver flag. The
same code is inlined into the handler for Qualcomm's roam event, so both
ways the driver reports a roam are dropped
([disassembly notes](gl-repeater-patches/evidence/wpa_supplicant-dont-roam.md)).

### Was it put there on purpose?

Somebody wrote it on purpose: it's a separate branch with its own new log
message. The timeline:

- GL's public package feed for the Mudi 7 has an older build of the same
  package, with its source dated 2025-09-04. That build has no "don't roam"
  string, and its code goes straight on to upstream's roam handling.
- The build in firmware 4.10.4 has its source dated 2026-03-23, and it has
  the branch.

So it arrived between September 2025 and March 2026. The package is built by
GL from Quectel's SDK for the 5G module inside the Mudi 7: its metadata
points at `quectel-rg650v/quectel/src/external/wpa_supplicant_8`.

Whether the branch came from Qualcomm, Quectel or GL can't be told from the
binaries. None of the E5800 release notes on GL's download server (4.8.1 to
4.10.4) mentions roaming.

### Do they use it on every model?

No. We pulled the Wi-Fi bits out of the current firmware of seven other GL
routers ([full notes](gl-repeater-patches/evidence/dont-roam-across-models-2026-12-03.md)):

| Model | Uplink stack | "don't roam"? |
|---|---|---|
| Mudi 7 (GL-E5800), 4.10.4 | Qualcomm qcacld (roams in firmware), supplicant built from Quectel's SDK | **yes** |
| Slate 7 (GL-BE3600), 4.10.3 | Qualcomm QSDK, Qualcomm's own supplicant | no |
| Slate AX (GL-AXT1800), 4.8.5 | ath11k + OpenWrt `wpad` | can't apply |
| Slate Plus (GL-A1300), 4.5.24 | ath10k + OpenWrt `wpad` | can't apply |
| Mudi / Mudi V2 (GL-E750, GL-E750V2), 4.3.31 | ath9k + ath10k + OpenWrt `wpad` | can't apply |
| Flint 2 (GL-MT6000), Beryl AX (GL-MT3000), Puli AX (GL-XE3000) | MediaTek `mt_wifi`, no wpa_supplicant for the uplink | n/a |

"Can't apply" means that on those Linux-standard (mac80211) drivers, the
supplicant makes the roaming decisions itself. Upstream ignores the driver's
connect and roam events there entirely, so a branch that drops them would
change nothing.

### The battery theory

The idea: not roaming makes sense for a router that never moves, and a
router without a battery doesn't move while it runs. So GL might ship "no
roaming" everywhere, and the battery-powered Mudi 7 got it by accident.

The first half holds. A router that stays put only needs to roam when its
AP fades or fails, and our Mudi, sitting still overnight, roamed 16 times,
10 of them back and forth between the same two APs
([Where things stand](#where-things-stand)). Our change for a stationary
Mudi drops the packet-error and background-scan roams and keeps the ones
for a fading or failing AP, or when the AP asks.

The second half doesn't fit what we found:

- The only device with the branch is the Mudi 7, which has a battery.
- The Slate 7 (no battery, and the closest relative: also Qualcomm, also
  Wi-Fi 7) runs Qualcomm's own supplicant without it.
- The battery-powered Mudi V2 (7000 mAh) and Puli AX (6400 mAh) can't show
  it either way: their Wi-Fi stacks never hand the supplicant a firmware
  roam to drop.
- An older build of the Mudi 7's own supplicant didn't have it either.

So whatever the branch is for, it isn't a stay-put default that the Mudi 7
inherited.

### What the Mudi V2 does share

You'd expect the Mudi V2 to have the same problem, and half of it is there.

- The V2's repeater (firmware 4.3.31) also writes the chosen AP's BSSID into
  the uplink config, and OpenWrt's config generator turns that into the same
  hard `bssid=` pin. So the V2 should also cling to a fading AP until the
  repeater gives up and rescans.
- The roam-dropping half can't happen there: its ath9k/ath10k radios don't
  roam in firmware, and its supplicant is OpenWrt's.

This is read from the V2's firmware, not tested on a V2.

### Why would anyone want no roaming here?

This part is our interpretation; nobody has said why.

- On the Mudi 7 the uplink and the Mudi's own AP share a radio. When the
  uplink roams to an AP on another channel, the AP has to move too, and we
  watched that move fail repeatedly, knocking clients off.
- A "never roam" rule would be a blunt way to avoid that.
- But the firmware still roams on some triggers. So in practice you get the
  disconnect without the roam: the worst of both.

## What we've changed on our unit

| Change | Where | Status (2026-12-04) | Undo |
|---|---|---|---|
| gl-repeater fixes 1 to 4 | [`gl-repeater-patches/`](gl-repeater-patches/README.md) | installed since 2026-12-01 | `revert.sh`; a firmware or package upgrade also puts GL's files back |
| Firmware roaming switch (`DisableFwTriggerRoamingByDefault=0`) | `gl-repeater-patches/router/roaming/` | tried for 15 minutes on 2026-12-01 with GL's supplicant, reverted (every roam became a 10 to 19 s outage); on again since 2026-12-03 under the stationary-roam change | the stationary-roam `revert.sh` |
| Upstream wpa_supplicant 2.12.1 (static build) through a wrapper and a bind mount | [`wpa-supplicant-roam/`](wpa-supplicant-roam/README.md) | installed 2026-12-02 17:20; kept across reboots by a boot hook since 2026-12-03 | the stationary-roam `revert.sh` (removes the hook), then this `revert.sh` |
| Stationary-roam: firmware roams only on weak signal, lost beacons, AP steering (BTM), deauth, PMK timeout or a host request; signal weighs more when picking an AP; gateway check waits about 2 minutes; gl-repeater fix 5 keeps the Mudi's AP up | [`stationary-roam/`](stationary-roam/README.md) | installed 2026-12-03 12:05, confirmed 12:07 | `revert.sh` (reloads the Wi-Fi driver) |
| Supplicant patches 0001-0003 ([`wpa-supplicant-roam/patches/`](wpa-supplicant-roam/patches/)) | [`supplicant-fix/`](supplicant-fix/README.md), then [`roam-fixes-2/`](roam-fixes-2/README.md) | 0001-0002 since 2026-12-03 13:51, 0001-0003 since 15:12 | `roam-fixes-2` `revert.sh`, then `supplicant-fix` `revert.sh` |
| `wlan.ko` without the fake post-roam disconnect (one byte) | [`wlan-driver-fix/`](wlan-driver-fix/README.md) | since 2026-12-03 about 14:40 (one reboot) | `revert.sh --reboot` |
| gl-repeater fix 6: the gateway check also counts a missing gateway | [`gl-repeater-patches/`](gl-repeater-patches/README.md), installed with `roam-fixes-2` | since 2026-12-03 15:12 | `roam-fixes-2` `revert.sh` |
| 802.11r: FT-SAE next to SAE for the uplink | [`ft-sae/`](ft-sae/README.md) | since 2026-12-03 17:08 | `revert.sh` |
| High-RSSI roam trigger: the uplink may climb back from 2.4 to 5 GHz | [`climb-back/`](climb-back/README.md) | since 2026-12-03 20:22 | `revert.sh` (driver reload) |
| Uplink kept off 6 GHz (driver band 2.4 + 5 GHz, runtime) | [`uplink-band/`](uplink-band/README.md) | since 2026-12-03 20:57; lost on a driver reload, so the later kits apply it again | `setband.sh restore` |
| 5 and 6 GHz APs lose their scoring bonus below -70 dBm (default -76); Wi-Fi country AU (was the factory DE) | [`early-fallback/`](early-fallback/README.md) | since 2026-12-03 21:34 | `revert.sh` (driver reload) |
| Test values: that threshold at -65 dBm, a 3 dB roam margin (was 5) | [`fallback-tune/`](fallback-tune/README.md) | since 2026-12-03 22:19 | `revert.sh` (driver reload), first |
| 2.4 GHz for the uplink only while moving and under 8 Mbit/s | [`gate24/`](gate24/README.md) | since 2026-12-04 00:01, the load limit since 10:23 | `uninstall.sh` |

The wrapper checks every config GL writes and falls back to GL's binary if
upstream can't parse it. GL's file is never modified, only covered by a bind
mount. A reboot used to undo the swap; since 3 Dec a boot hook re-applies it,
but only while GL's binary and the three installed files still have their
recorded hashes.

## Where things stand

**3 Dec evening and 4 Dec:**

- A walk at 20:31 found the 6 GHz problem above. With the uplink kept off
  6 GHz, the -70 dBm threshold and the right country, a walk at 22:00 stayed
  on 5 GHz the whole time with 55 seconds of gaps in about 4 minutes; it
  never used 2.4 GHz.
- With the test values (-65 dBm, 3 dB) a walk at 22:42 made one roam to
  2.4 GHz. It passed no traffic, and the uplink was out for 72 seconds.
- At the desk: the 2.4 GHz behaviour of the venue's APs above, and the
  2.4 GHz gate ([`gate24/`](gate24/README.md)), running since 4 Dec 00:01.
  Two driver quirks turned up on the way: right after a roam it reports
  the signal as -1 and then -8 dBm for about 3 seconds (that fooled the
  gate's motion detector until we filtered it), and a forced roam in the
  same second as a roam-setting change fails inside the firmware.
- Next: a walk with the gate running.

**3 Dec afternoon:**

- A half walk at 14:00 lost the uplink for 46 seconds: two roams to APs
  that needed a fresh SAE handshake hung (the driver's fake disconnect,
  above). That led to the driver fix.
- With the driver fix and the supplicant patches, a walk at 15:23 roamed
  three times in 1.0 to 1.3 seconds each (trigger to result, scan and SAE
  included), and every SAE request reached the supplicant. Walking
  out of coverage still takes a while to recover from: after a failed
  connect gl-repeater waits 30 seconds before it tries again.
- 802.11r has been on since 17:08.
- Next: roaming harder while moving and staying calm while sitting still
  ([`adaptive-roaming/`](adaptive-roaming/README.md), work in progress).

**Earlier, overnight on 2 to 3 Dec:**

With upstream wpa_supplicant (2 Dec 18:00 to 3 Dec 10:47, times +0800):

- **Roams:** the firmware started 16 roams, 14 on packet errors and 2 on low
  signal. 12 succeeded. 10 of them went back and forth between the same two
  APs between 18:07 and 19:35, on a router that never moved.
- **Warnings and AP moves:** the kernel logged 10 `__cfg80211_roamed`
  warnings, and the Mudi's AP failed to follow the channel 15 times.
- **Uplink drops:** 3, at 19:04, 03:20 and 03:21. Each time the gateway had
  stopped answering for about 30 seconds before gl-repeater's check gave up
  and reconnected, which took another 12 to 15 seconds.
  - 19:04 came 2.5 minutes after a packet-error roam moved the uplink from an
    AP at −37 dBm to one at −66 dBm; the firmware's scoring ranked channel
    load above signal. Why the gateway then stopped answering isn't pinned
    down: earlier stays on that AP were fine.
  - 03:20 and 03:21: the venue's gateway went quiet with no Wi-Fi event on
    our side. The first reconnect got an address from a different upstream
    network that passed no traffic, so gl-repeater went round again.
  - Each reconnect also restarted the Mudi's own AP on the uplink's radio
    and kicked the devices on it.
- **At 10:47:** the supplicant still said `DISCONNECTED` and `iw` said "Not
  connected", yet pings out through the uplink interface came back fine.

**3 Dec, 12:05:** we installed the
[`stationary-roam/`](stationary-roam/README.md) change for exactly this
case. Too early to judge.

That isn't a like-for-like comparison with the minute-long outages from
before (different place, different network), and it isn't clean either.
Still open:

- Whether the stationary-roam settings stop the back-and-forth roams and the
  drops overnight.
- Why the driver disconnected right after every roam is answered (the fake
  disconnect above), and so is the half-connected state it left behind.

## If you have a Mudi 7

To see whether yours does the same, run on the router. The uplink interface
name changes between `wlan3`, `wlan4` and `wlan5`, hence the wildcard:

```sh
# pinned connects
grep -h 'Limit connection to BSSID' /data/vendor/wifi/wpa_supplicant-wlan*.log | tail -3
# roams thrown away
grep -h "don't roam" /data/vendor/wifi/wpa_supplicant-wlan*.log | tail -3
# firmware roams and their outcome
grep -E 'ROAM_TRIGGER|ROAM_RESULT' /etc/sys_log | tail -5
```

If you want to try the fixes, read the folder READMEs first:

- **Firmware:** everything targets firmware 4.10.4, and the scripts refuse
  other versions.
- **GL's files:** you'll need to copy GL's files off your own router (the
  Lua modules, `wpa_supplicant.sh`, `wlan.ko`). They aren't ours to
  redistribute, so they're not in this repo.
- **Disruption:** installing or reverting the repeater fixes drops your
  uplink for about 25 seconds, and kicks clients off the Mudi's network on
  the same band as the uplink. The stationary-roam change reloads the Wi-Fi
  driver: both of the Mudi's networks go down and the uplink is out for
  about 40 seconds. The driver fix needs one reboot, and boots the patched
  module in a trial mode that falls back to the stock one if Wi-Fi doesn't
  come up. The supplicant and 802.11r kits restart gl-repeater: about 30
  seconds without uplink.
- **Safety net:** every change has a revert script, and the installers arm
  an automatic revert that fires unless the uplink comes back.

## What's in here

- [`gl-repeater-patches/`](gl-repeater-patches/README.md): the six
  gl-repeater fixes, plus the tooling around them.
  - A bytecode patcher for GL's compiled Lua (it only accepts GL's exact
    files) and behaviour tests that run GL's original and patched functions
    under stock Lua 5.4.
  - Disassembly diffs of every function the patches change
    ([`diffs/`](gl-repeater-patches/diffs/)), readable without GL's files.
  - Router install/revert scripts with an automatic revert.
  - The firmware-roaming experiment, and the evidence notes.
- [`wpa-supplicant-roam/`](wpa-supplicant-roam/README.md): a reproducible
  static build of upstream wpa_supplicant 2.12.1 for the Mudi 7, the wrapper
  and install scripts, config-compatibility tests against GL's own config
  generator, and the roam results.
- [`stationary-roam/`](stationary-roam/README.md): the 3 Dec settings for a
  Mudi that sits still (roam triggers, AP scoring, the gateway check, fix 5,
  a boot hook), with apply/revert/deploy scripts and sandbox tests.
- [`wlan-driver-fix/`](wlan-driver-fix/README.md): the one-byte driver
  patch (made from your own copy of `wlan.ko`), a boot hook with a trial
  mode, and sandbox tests.
- [`supplicant-fix/`](supplicant-fix/README.md) and
  [`roam-fixes-2/`](roam-fixes-2/README.md): the install kits for the
  patched supplicant builds and gl-repeater fix 6.
- [`ft-sae/`](ft-sae/README.md): 802.11r for the uplink, as a diff of
  Qualcomm's config script plus a flag file, with config tests run through
  GL's own generator.
- [`diag/`](diag/README.md): the probe, tracing and desk-test scripts used
  for the measurements.
- [`adaptive-roaming/`](adaptive-roaming/README.md): roaming harder while
  moving, the fallback to 2.4 GHz and the climb back: the design notes and
  the walk and desk results behind the kits below.
- [`climb-back/`](climb-back/README.md), [`uplink-band/`](uplink-band/README.md),
  [`early-fallback/`](early-fallback/README.md) and
  [`fallback-tune/`](fallback-tune/README.md): the 3 Dec evening changes
  (the high-RSSI trigger, the uplink off 6 GHz, the -70 dBm threshold with
  the Wi-Fi country, the -65 dBm test values), each with deploy and revert
  scripts and sandbox tests.
- [`gate24/`](gate24/README.md): the 2.4 GHz gate, a procd service with
  install and uninstall scripts and a sandbox test that drives it second by
  second.
- [`ap-6g/`](ap-6g/README.md): our attempt at a 6 GHz AP on the Mudi (the
  driver refused a third AP), the rules for which channel the Mudi's APs
  end up on, and a test of moving the 5 GHz AP back to 5 GHz.
- `tools/`: SSH helpers for the router, `qcacld-drvcmd.c` (reads and sets
  the driver's roam settings at runtime), `secret-scan.sh` (our pre-push
  check for the router password and Wi-Fi keys), and `firmware-probe/`,
  which pulls single files out of GL firmware images over HTTP range
  requests (that's how the model comparison was done without downloading
  whole images).

## What's not in here, and why

- **GL's and Qualcomm's files:** the compiled Lua modules, the
  `wpa_supplicant.sh` config script (marked "Confidential and Proprietary"
  by Qualcomm) and GL's wpa_supplicant binary. The READMEs explain how to
  copy them from your own router, and the hashes to check them against.
  The patched Lua modules aren't here either, because 99.7 to 99.9% of
  their bytes are GL's original code;
  [`gl-repeater-patches/diffs/`](gl-repeater-patches/diffs/) shows every
  change instead.
- **This unit's qcacld ini** (`backup/` in `climb-back/`, `early-fallback/`
  and `fallback-tune/`): GL's file. Those kits pin it by sha256 and refuse
  any other ini.
- **GL's `wlan.ko`, stock or patched:** 17 MB of GL's and Qualcomm's binary.
  `wlan-driver-fix/make-patch.sh` makes the patched module from your own
  copy and checks both hashes.
- **Raw router logs:** they identify networks, devices and places. The notes
  quote the lines that matter, with network names, BSSIDs and device
  addresses swapped for placeholders (`02:00:00:...`).
