# gl-repeater patches on the Mudi 7 (GL-E5800)

Local fixes for GL.iNet's repeater (Wi-Fi uplink) manager, made 2026-12-01 to
stop the long uplink outages behind the "DNS not found" errors. Kept here so
they can be judged, reverted or re-applied.

| | |
|---|---|
| Status | Fixes 1 to 4 **installed** 2026-12-01 14:14:59 +0800, confirmed 14:15:47. Fix 5 (`--keep-ap`) **installed** 2026-12-03 12:05:56 with [`../stationary-roam`](../stationary-roam/README.md). Change 5 (firmware roaming) was on 2026-12-01 14:37:55 to 14:53:16 and reverted; since 2026-12-03 it is on again with restricted triggers, under the stationary-roam change |
| Router | 192.168.8.1, firmware 4.10.4 (OpenWrt 23.05.4) |
| Packages patched | `gl-sdk4-repeater-v2` git-2026.218.35957-775d1bf-1, `wlan-uci` 1.0-1 |
| On the router | `/root/gl-repeater-patch-20261201/` (originals, patched files, scripts, `deploy.log`) |
| Revert fix 5 (first) | `ssh root@192.168.8.1 sh /root/stationary-roam-20261203/revert.sh manual` (the whole stationary-roam change; reloads the Wi-Fi driver). Run it before the next line: that script leaves fix-5 modules alone |
| Revert fixes 1 to 4 | `ssh root@192.168.8.1 sh /root/gl-repeater-patch-20261201/revert.sh manual` |
| Revert change 5 | Superseded 2026-12-03: the ini now carries the stationary-roam settings, which `/root/stationary-roam-20261203/revert.sh` restores. The 2026-12-01 script was `/root/wifi-roaming-20261201/revert.sh` |

## The fixes

### 1. The uplink was pinned to one access point

- **Defect.** gl-repeater sets `wireless.sta.bssid`. The QSDK script
  `/lib/wifi/wpa_supplicant.sh:507` (package `wlan-uci`) turns that into
  `bssid=` in the supplicant config. With `bssid` set, wpa_supplicant sends
  the AP as a hard requirement (`NL80211_ATTR_MAC`); hostap 2.11
  `wpa_supplicant/wpa_supplicant.c:4319-4328` logs "Limit connection to BSSID
  ... (bssid_set=1)". The lounge has many APs with the same name, but the
  Mudi could only ever use the one gl-repeater picked.
- **Before.** All 44 connects in the wlan4 supplicant log before the fix were
  pinned.
- **Fix.** Emit `bssid_hint=` instead (`wpa_supplicant.sh.diff`). The router's
  wpa_supplicant (v2.11-devel) accepts it. A parse test passed, and the
  control field `bssid_hintx` was rejected as "unknown network field".
- **After (verified 14:15).** The config has `bssid_hint=02:00:00:05:00:01`.
  The connect request carried only `* bssid_hint=` and `* freq_hint=5180`,
  with no `* bssid=`.
- **Limit.** On its own this does not give seamless roaming. The firmware
  still roams on some triggers, and GL's wpa_supplicant drops those roams
  (change 5 below, and `../wpa-supplicant-roam/`). What the fix gives on its
  own: after a drop, the supplicant can rejoin any AP with that name inside
  gl-repeater's 5 s disconnect-confirm window, instead of retrying only the
  dead one.

### 2. Disconnects from the AP actually in use were ignored

- **Defect.** `listen_event` (`repeater-nl80211.lua:809-811`) drops every
  `CTRL-EVENT-DISCONNECTED` whose `bssid=` differs from the AP gl-repeater
  asked for. Once fix 1 lets the supplicant pick another AP, a later
  disconnect from that AP would go unnoticed.
- **Fix.** Also accept the event once this connection attempt has seen
  `CTRL-EVENT-CONNECTED` (`ctx.connected`). Before any connect, foreign
  disconnects are still dropped, as GL intended.

### 3. A connection attempt could hang with no timeout (the 11 min outage)

- **Defect.** `check_status` (`repeater.lua:841-844`) cancels the 35 s connect
  timeout on every wake-up, even one that carries no event. On Dec 1 the
  no-IP recovery (`recover_from_no_ip`, `repeater.lua:2360-2380`) and the
  normal disconnect handling both reacted to the same drop.
- **Sequence on Dec 1.**
  1. 11:40:46: the next attempt (2.4 GHz, wlan3) attached to its supplicant.
  2. 11:40:47: `recover_from_no_ip` logged its closing "switch in 30
     seconds...". Just before that call it sends `cond_status:signal()`
     (`repeater.lua:2377`).
  3. gl-repeater logged nothing more until the repeater was disabled by hand
     at 11:51:37, 651 s later. In particular there was no "connect timeout",
     "connected" or "disconnected".
- **Interpretation.** The signal in step 2 woke the new attempt with no
  event, which cancelled its timeout. The behaviour tests show the mechanism
  with GL's original bytecode: after an empty wake-up the attempt never
  times out.
- **Fix.** Keep the timeout across empty wake-ups. Cancel it where the
  original handled a real event (the connected and disconnected branches).
  The key-error branch and every loop exit already cancel it at exit.

### 4. Switching bands left the old supplicant running

- **Defect.** On disconnect, gl-repeater runs
  `/sbin/wifi multi_down <radio> <ifname>` (`repeater-nl80211.lua:540`). The
  QSDK script stops the first `wifi-iface` whose `ifname` matches.
  gl-repeater renames the guest APs to the STA names wlan3/4/5
  (`repeater-nl80211.lua:549-571`). So `multi_down wifi0 wlan3` stopped
  `guest2g` (`qcacld32_commands.txt`: "hostapd_teardown_vif guest2g") and
  never stopped the STA's wpa_supplicant.
- **Before.** An orphan `wpa_supplicant -i wlan3` ran from 11:40:43 to
  14:14:59, writing debug lines to `/data` (13.6 MB log).
- **Fix.** Stop the STA supplicant through the QSDK init script first
  (`set -- %s %s; /etc/init.d/wpa-supplicant_qcacld.init stop "$2"; /sbin/wifi
  multi_down "$1" "$2"`), the same call the QSDK makes when the match works.
- **Cleanup at install.** Stopped the orphan wlan3 instance.

### 5. Firmware-triggered roaming (tried and reverted)

**Outcome.** On for 15 minutes; reverted at the user's request at 14:53:16.
Every firmware roam ended in a disconnect: 4 uplink outages of 10 to 19 s
in 15 minutes (`evidence/firmware-roaming-outages-2026-12-01.txt`), against
none in the 22 minutes before with fixes 1 to 4 alone.

**Cause.** GL's wpa_supplicant build (`wpa-supplicant-qcacld`) drops every
roam event (`evidence/wpa_supplicant-dont-roam.md`), and the driver then
reports a failed handover. The driver config switch is the wrong lever as
long as this supplicant binary is in use. Do not re-enable it without a
supplicant that processes roams; `../wpa-supplicant-roam/` is that attempt.

Correction (2026-12-02): firmware roaming was never fully off. With the ini
at 1 the firmware still roamed on `BACKGROUND SCAN` and `PER` triggers
(`../wpa-supplicant-roam/evidence/first-roams-2026-12-02.md`). We first read
that as the setting blocking only `LOW RSSI` roams, but overnight on 2 to 3
Dec two `LOW RSSI` roams went through with the ini still at 1, so it doesn't
reliably block any trigger we've seen.

**2026-12-03:** firmware roaming is on again, under upstream wpa_supplicant
2.12.1 (`../wpa-supplicant-roam/`), which processes roams. Only beacon miss,
low RSSI, forced, BTM, deauth and PMK timeout trigger it
(`roam_triggers=0x4260C`); packet-error roaming is off
(`gper_roam_enabled=0`). See [`../stationary-roam`](../stationary-roam/README.md).

**Details of the attempt:**

- **Setting.** `/etc/misc/wifi/WCNSS_qcom_cfg.ini` (target of
  `/lib/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini`) had
  `DisableFwTriggerRoamingByDefault=1`.
- **Before.** At every connect through 14:15:21 the driver logged "ROAM: send
  FW disable trigger roaming vdev=2 usr_disabled=0 ini_default_disable=1".
- **What that turns off.** Qualcomm's firmware API header (`fw-api/fw/wmi_unified.h`,
  from a qcacld kernel tree on GitHub, not the Mudi's exact build) defines
  `WMI_VDEV_ROAM_11KV_CTRL_DISABLE_FW_TRIGGER_ROAMING` as "Disable all
  FW-triggered roaming (e.g. low RSSI/final bmiss/BTM/PER) while still
  allowing host-invoked roaming". Final beacon miss is the "Heartbeat
  Failure" behind most of the outages.
- **Change.** Set the line to `0` with `router/roaming/roam-set.sh`, then
  reloaded the driver. The script edits in place and also edits the QSDK
  backup copy `/data/vendor/wifi/WCNSS_qcom_cfg.ini` when one exists, because
  `qcacld32.sh` restores that backup on every `rmmod wlan`. It refuses unless
  exactly one line changes.
- **Reload.** In boot order: gl-repeater stopped, `wifi up` (QSDK: `rmmod wlan`
  then `insmod wlan.ko`), gl-repeater started. `wifi up` printed QSDK
  warnings and exited 1; the health checks still passed.
- **After (verified).** `rmmod wlan done` 14:37:02, `insmod wlan.ko done`
  14:37:05. At the next connect (14:37:30) `cm_roam_switch_to_init` ran
  without the "send FW disable trigger roaming" line, and roam offload is
  configured (`RSO_CFG ... pmksa caching:1 OKC:1 key_mgmt_offload:1`).
- **Side effects of the reload.** Both Mudi APs were down about 40 s. The
  2.4 GHz AP came back on channel 6 (was 1). The 5 GHz AP follows the uplink,
  now on channel 48 (was 36).
- **Watch.** When the uplink roams to an AP on another 5 GHz channel, the
  Mudi's 5 GHz AP has to move with it (`gWlanMccToSccSwitchMode=3`).
  Whether 5 GHz devices stay connected through that is untested. If they
  drop at roams, revert change 5.
- **First firmware roam, 14:40:36**
  (`evidence/first-fw-roam-2026-12-01.txt`).
  - **What happened:**
    1. The firmware roamed from `02:00:00:05:00:05` (channel 48) to
       `02:00:00:05:00:02`. The driver logged "Roam with ... is SUCCESS",
       and the Mudi's 5 GHz AP moved to channel 157.
    2. The Mudi's wpa_supplicant then logged "Ignore connect event (cmd=47)
       don't roam". That message is not in upstream hostap 2.11.
    3. The driver disconnected (reason 2).
    4. The supplicant rejoined on its own 1 s later, on a 2.4 GHz AP
       (`02:00:00:24:00:02`, channel 1), and the Mudi's 2.4 GHz AP followed
       to channel 1.
    5. gl-repeater logged "disconnected from", then "connected to", and did
       no teardown (fixes 2 and 3 working).
    6. wwan went down and up once (14:40:42 to 14:40:46).
  - **Net:** about 10 s without uplink, against the earlier 60 s and longer
    outages, but not a seamless roam.
  - **Why it refused (disassembled 2026-12-01,
    `evidence/wpa_supplicant-dont-roam.md`):** this build's `mlme_event_connect`
    returns on every `cmd == NL80211_CMD_ROAM`, with no config or runtime
    condition. In the roam+auth vendor-event handler, the processing code was
    compiled out entirely. So with this supplicant binary a firmware roam can
    never be seamless. The driver disconnected afterwards with source 9
    (`CM_ROAM_DISCONNECT`, "HO failure", per the public qcacld enum).

### Fix 5 (2026-12-03): the gateway-check reconnect keeps the AP up

`patch_glrepeater.py --keep-ap`. Without the flag the output is still exactly
fixes 2 to 4.

- **Problem.** gl-repeater's gateway check (`repeater.lua:351-449`) arpings
  the gateway and, after `inactive_check_cnt` failures (default 15, about
  30 s), calls `disconnect`. The vendor part (`repeater-nl80211.lua:504-590`)
  also restarts the Mudi's own AP (lines 575-583: `hostapd_cli` disassociate,
  `multi_down`, 1.5 s sleep, `multi_up`). All three uplink teardowns on the
  night of 2 to 3 Dec came from this check, and each one dropped the Mudi's
  Wi-Fi clients.
- **Fix.** The check sets `net.mudi_keep_ap = true` around its
  `self:disconnect()` call (line 426) and clears it afterwards. The vendor
  `disconnect` sees the mark, logs "gateway-check reconnect: keep the AP up"
  and skips the AP restart. Every other disconnect is unchanged.
- **Tests.** 22 more in `tests/run-tests.sh`: a marked disconnect skips the
  four AP commands, an unmarked one is unchanged, the mark alone does nothing
  in the fixes 2 to 4 build, the mark is set and cleared around the call, and
  the functions of fixes 2 and 3 are byte-identical to the fixes 2 to 4 build.
- **Installed** 2026-12-03 12:05:56 with the stationary-roam change, which
  also sets `inactive_check_cnt=60`.

### Fix 6 (2026-12-03): the gateway check also counts a missing gateway

`patch_glrepeater.py --keep-ap --gw-count` (`--gw-count` needs `--keep-ap`;
without it the output is unchanged).

- **Problem.** The same check returns early when wwan has no gateway
  (`repeater.lua:374-377`): it re-arms its timer and never counts a failure,
  so a link that lost its lease is never reconnected by it. On the
  2026-12-03 walk wwan was down from 12:49:57 to 12:55:47 and nothing
  reconnected for 6 minutes.
- **Fix.** The no-gateway branch now adds one to the failure count, logs
  "The connection inactivity check: no wwan gateway N / limit iface X" and
  continues where a failed gateway probe continues (line 412): the interval,
  the threshold test and the reconnect, with fix 5's AP-keeping mark. Before
  patching, the patcher checks the opcodes it relies on (pcs 35-43, 93-97,
  108) and the jumps into pcs 40-43 and 108.
- **Tests.** 14 more in `tests/run-tests.sh` (64 in all); every other
  function is byte-identical to the fixes 2-5 build.
- **Installed** 2026-12-03 15:12:07, confirmed 15:13:00, with
  `../roam-fixes-2`: `repeater.lua` v3 sha256 `66e9c334...`;
  `repeater-vendor.lua` stays at v2 (`4e111925...`). On the 15:23 walk the
  new line appeared 9 times while the Mudi was out of coverage.

## How the patches were made and checked

- `diffs/` shows every change without GL's files. `make-diffs.sh` extracts
  each changed function (`tests/extract_proto.py`), lists it with stock
  `luac -l -l`, and diffs GL's original against fixes 2 to 4
  (`fixes-2-4.diff`) and fixes 2 to 4 against fixes 2 to 5 (`fix-5.diff`),
  with 3 lines of context. No other function in either module differs.

- `patch_glrepeater.py`:
  - **Inputs.** Accepts only GL's exact files (SHA-256 pinned) and checks
    every instruction it touches against the expected disassembly.
  - **Edits.** New code is appended after each function and entered by a
    `JMP` that replaces one instruction, so no existing jump changes. Line
    info is rebuilt with Lua's own rules and checked by replaying Lua's
    lookup for every instruction.
  - **Output.** GL-format files for the router plus `*.stock.luac` for
    `luac -l -l` review. The disassembly diff against the originals shows
    only the intended sites.
- `tests/run-tests.sh`: 50 behaviour tests under stock Lua 5.4.8 (28 for
  fixes 2 to 4, 22 for fix 5). Each
  patched function is run from GL's original and from the patched bytecode
  with mocks:
  - the original reproduces bugs 2 to 4;
  - the patched version fixes them;
  - all other paths behave the same, including the other three `disconnect`
    commands.
- On the router, before install:
  - the router's runtime loaded the patched files: gl-repeater's `eco`, whose
    process maps `/usr/lib/liblua5.4.so.0.0.0`, and `lua5.4`. The controls
    passed: GL's originals loaded and a stock-header file was rejected;
  - `require` of both modules worked in a separate `eco` process;
  - `sh -n` passed for the shell file.
- Install (`router/deploy.sh`):
  - armed a 420 s dead-man revert;
  - installed with hash checks (`router/apply.sh`) and restarted gl-repeater;
  - kept the patches only after the new process logged "connected to", wwan
    was up with IPv4, and pings passed twice 20 s apart.

## Files

| Here | On the router |
|---|---|
| `orig/` (not published, see below) | `/root/gl-repeater-patch-20261201/orig/` (GL's originals, `cp -p`) |
| `patched/` (not published: 99.7 to 99.9% of its bytes are GL's; see `diffs/`) | `/root/gl-repeater-patch-20261201/patched/` |
| `diffs/fixes-2-4.diff`, `diffs/fix-5.diff`, `diffs/fix-6.diff` (from `make-diffs.sh`) | not installed: disassembly diffs of the changed functions, for reading |
| `router/*.sha256` | same names; `apply.sh` and `revert.sh` check them |
| `router/apply.sh`, `revert.sh`, `deploy.sh` | same names |
| `evidence/deploy-2026-12-01.log` | `/root/gl-repeater-patch-20261201/deploy.log` |
| `router/roaming/` (roam-set, roam-lib, deploy, revert) | `/root/wifi-roaming-20261201/`, plus `WCNSS_qcom_cfg.ini.orig` (md5 3272ce6c...) |
| `evidence/firmware-roaming-deploy-2026-12-01.log` | `/root/wifi-roaming-20261201/deploy.log` |

Installed paths: `/usr/local/lib/lua/5.4/gl/repeater.lua`,
`/usr/local/lib/lua/5.4/gl/repeater-vendor.lua`, `/lib/wifi/wpa_supplicant.sh`.

`../tools/bindproxy.py` reaches the Mudi over SSH while a Tailscale exit
node without LAN access is active:
`ssh -o ProxyCommand='python3 -I ../tools/bindproxy.py %h %p wlan0' root@192.168.8.1`

## Rebuilding `orig/` and `patched/` from your own router

GL's files are not in this repository: the Lua modules are GL.iNet's compiled
code and `/lib/wifi/wpa_supplicant.sh` is marked "Confidential and
Proprietary - Qualcomm Technologies, Inc.". To get them, copy them from a
GL-E5800 on firmware 4.10.4 (`gl-sdk4-repeater-v2`
git-2026.218.35957-775d1bf-1, `wlan-uci` 1.0-1) and rebuild:

```sh
mkdir -p orig patched
scp root@192.168.8.1:/usr/local/lib/lua/5.4/gl/repeater.lua \
    root@192.168.8.1:/usr/local/lib/lua/5.4/gl/repeater-vendor.lua \
    root@192.168.8.1:/lib/wifi/wpa_supplicant.sh orig/
(cd orig && sha256sum -c ../router/orig.sha256)       # must print OK three times
python3 -I patch_glrepeater.py orig patched
cp orig/wpa_supplicant.sh patched/ && patch patched/wpa_supplicant.sh < wpa_supplicant.sh.diff
(cd patched && sha256sum -c ../router/patched.sha256) # must print OK three times
tests/run-tests.sh
```

If `orig.sha256` does not match, your firmware has different files: stop
there. The patcher refuses other inputs on purpose. On 2026-12-03 this
procedure reproduced all three hashes in `router/patched.sha256` from GL's
originals.

Fix 5 needs no other file: `python3 -I patch_glrepeater.py --keep-ap orig
<dir>` writes fixes 2 to 5, and `../stationary-roam/push.sh` builds it that
way and checks it against `../stationary-roam/v2.sha256`. With `orig/` in
place, `./make-diffs.sh` should leave `diffs/` unchanged
(`git diff --exit-code diffs/`).

## What survives what

- **Reboot:** survives (the files are on the overlay).
- **Upgrades:** `opkg upgrade` of `gl-sdk4-repeater-v2` or `wlan-uci`, or any
  firmware upgrade, puts GL's files back.
  - Do not copy the patched files onto a newer version.
  - Run `patch_glrepeater.py` on the new files; it refuses anything it was
    not written for. Then review the new disassembly.
- **Revert:** `revert.sh` only replaces files that are exactly the patched
  version. A newer GL file is left alone and reported.

## Install record, 2026-12-01

| Time | Event |
|---|---|
| 14:14:59 | dead-man armed, patched files installed, orphan wlan3 supplicant stopped, gl-repeater restarted |
| 14:15:00 to 14:15:04 | GL's disconnect path restarted the Mudi's 5 GHz AP (`wifi5g`); 5 GHz clients dropped |
| 14:15:22 | new gl-repeater connected to the same AP; wwan up |
| 14:15:47 | health checks passed, patches kept |
| 14:15:12 to 14:15:31 | tailscaled restarted twice (14:15:12, 14:15:23) and dnsmasq twice (14:15:19, 14:15:30). The second pair follows the wwan ifup at 14:15:23, consistent with the `19-tailscale-iface` hook (`gl_tailscale restart` on every ifup); the trigger of the first pair was not identified |
| until 14:21:39 | the router's Tailscale was offline (`Online: false` at 14:20:42); it got a map response from control at 14:21:39 and was `Online: true` at 14:21:40 |

| 14:36:49 | change 5: dead-man armed (600 s), ini line set to 0 |
| 14:36:57 to 14:37:34 | gl-repeater stopped, Wi-Fi driver reloaded, both APs and the uplink back |
| 14:37:55 | health checks passed, change 5 kept; dead-man stopped afterwards |
| 14:40 to 14:47 | 4 firmware roams, each followed by a disconnect (10 to 19 s outages) |
| 14:53:16 to 14:54:01 | change 5 reverted on the user's go-ahead: ini restored, driver reloaded, APs and uplink back; driver again sends "disable trigger roaming" |

Any revert or re-install of fixes 1 to 4 restarts gl-repeater and causes the
same effects as the 14:15 install. Reverting change 5 reloads the Wi-Fi
driver: every Wi-Fi client drops for about 40 s.

## How to judge it

On the router:

```sh
# fix 1: every connect should carry only the hint
grep -E '^\s*\* (bssid|bssid_hint)=' /data/vendor/wifi/wpa_supplicant-wlan4.log | tail
# fix 3: every ATTACH should be followed within about 40 s by "connected to",
# "disconnected from" or "connect timeout"
grep -E 'ATTACH|connected to|disconnected from|connect timeout' /etc/sys_log | tail -40
# fix 4: only the current STA interface should have a supplicant
for p in $(pidof wpa_supplicant); do tr '\0' ' ' < /proc/$p/cmdline; echo; done
# outages: dnsmasq logs "no servers found" whenever the uplink is gone
grep 'no servers found' /etc/sys_log | awk '{print $2, $3}' | uniq -c
```

A drop that recovers in a few seconds is logged as "disconnected from ..."
followed by "connected to" without "confirmed". That is the supplicant
rejoining on its own, which fix 1 makes possible.

Change 5 (firmware roaming):

```sh
# must print nothing for connects after 14:37 on 2026-12-01
grep 'send FW disable trigger roaming' /etc/sys_log | tail -3
# a roam shows as CTRL-EVENT-CONNECTED to a new BSSID with no DISCONNECTED before it
grep -E 'CTRL-EVENT-(CONNECTED|DISCONNECTED)' /data/vendor/wifi/wpa_supplicant-wlan4.log | tail
# gl-repeater logs "connected to" again at a roam, with no "connecting to bss" before it
grep -E 'connecting to bss|connected to|disconnected from' /etc/sys_log | tail -20
```

## Known, not patched

- **Two recovery paths act on one drop.** `recover_from_no_ip` and the
  disconnect handling both run. Fix 3 removes the hang this caused. The
  duplicate work (an extra disconnect and a stale 30 s switch timer) remains.
- **gl-repeater's logs after a roam.** It still names the BSS it asked
  for (`ctx.bss`) in "connected to", and `connected_bssid` is not updated.
  The no-IP recovery would blacklist that BSS, not the current one.
- **Every STA disconnect also restarts the Mudi's AP on the same radio.**
  All clients on that band drop, even when the next AP is on the same channel.
- **The Tailscale hotplug hook restarted Tailscale and dnsmasq on every ifup**
  (not GL's code). `/etc/hotplug.d/iface/19-tailscale-iface` comes from the
  `gl-sdk4-tailscale` package of glinet-tailscale-feed. 1:1.3.5-1 stopped the
  dnsmasq restarts, and 1:1.3.6-1 (installed 2026-12-01 17:44) stopped the
  tailscaled and firewall restarts on unchanged ifups.
