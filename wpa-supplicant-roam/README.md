# Upstream wpa_supplicant (roaming) trial for the Mudi 7

Started 2026-12-02. The goal: replace the wpa_supplicant that drops every
firmware roam with one that processes them, without touching GL's files.

## What and why

- The "don't roam" branch is in the nl80211 driver layer of GL's
  wpa_supplicant (package `wpa-supplicant-qcacld` 1.0-1, "v2.11-devel",
  sha256 `f325582f...`). `mlme_event_connect` returns on every
  `NL80211_CMD_ROAM`, and the Qualcomm roam+auth vendor event handler has no
  processing code left. Evidence:
  `../gl-repeater-patches/evidence/wpa_supplicant-dont-roam.md`.
- The source of GL's build is not public, so the roaming version is upstream
  hostap.
  It processes `NL80211_CMD_ROAM` and, with `CONFIG_DRIVER_NL80211_QCA`, the
  roam+auth event (`qca_nl80211_key_mgmt_auth`). It also sends Qualcomm's
  within-ESS roaming-policy command, which this driver rejects (status 16,
  see `evidence/first-roams-2026-12-02.md`), and hands the PMK to the
  firmware.
- The binary does not start roams; the firmware does. Corrected 2026-12-02:
  with `DisableFwTriggerRoamingByDefault=1` (the live value since 2026-12-01
  14:53:16) the firmware still roams on `BACKGROUND SCAN` and `PER` triggers.
  The setting blocks only `LOW RSSI` roams ("SCAN NOT STARTED"). See
  `evidence/first-roams-2026-12-02.md`.

## Build

| Input | Version | Provenance checked 2026-12-02 |
|---|---|---|
| hostap | 2.12.1 (2026-12-02, security fixes over 2.12) | signature by Jouni Malinen's key `EC4AA0A991A5F2464582D52D2B6EF432EFC895FA` (DSA, 2000) |
| OpenSSL | 3.5.10, static, providers built in | published sha256; signature by `B146647E45A7B33947AB226B2A2C87D161692D40`, listed on openssl-library.org/source |
| libnl-tiny | `bc92a280` (2023-07-27) | the commit OpenWrt v23.05.4 pins |
| toolchain | OpenWrt 23.05.4 aarch64_cortex-a53, gcc 12.3.0, musl | `sha256sums` signed by the LEDE build key `54CC74307A2C6DC9CE618269CD84BCED626471F1`, listed on openwrt.org |

The signatures were checked in a private keyring (`cache/gnupg`). The
fingerprints were cross-checked on each project's own site, and `build.sh`
pins the resulting sha256 values.

- `./build.sh` writes `out/wpa_supplicant`: static, stripped, 6,846,728
  bytes, sha256 `380fde74e469200d5640a84fc48645e8ed5ab5e4ba5c955b3259e7b804cae522`.
  Two builds are byte-identical (`SOURCE_DATE_EPOCH` fixes OpenSSL's build
  date). It takes about 50 s once the downloads are in `cache/`.
- Configuration: `wpa_supplicant.config`, upstream `defconfig` with each
  change marked "Mudi:".
  - Added: `DRIVER_NL80211_QCA`, `LIBNL_TINY`, `WEP` (GL can write
    `wep_key0`), `WNM`, `SUITEB(192)`, `GETRANDOM`.
  - Dropped: WEXT/wired/MACsec drivers, D-Bus, smartcard, EAP-TNC, and
    P2P/AP/Wi-Fi Display. P2P would create a `p2p-dev-<if>` interface on the
    radio that the Mudi's own AP shares.
  - Kept because GL needs them: `WPS` (GL writes `wps_cred_add_sae=1` into
    every config) and `DEBUG_FILE` (GL passes `-f`).

## Behaviour differences from GL's build

- Upstream 2.12 and later enable `drop_unicast_ip_in_l2_multicast` on every
  network, writing 1 to `/proc/sys/net/ipv{4,6}/conf/<sta>/drop_unicast_in_l2_multicast`
  on association. GL's 2.11-devel does this for Hotspot 2.0 networks only.
- WoWLAN: GL writes `wowlan_triggers=magic_pkt`. If the driver advertises
  `magic_pkt` and then rejects `NL80211_CMD_SET_WOWLAN`, upstream refuses to
  bring the interface up (`wpa_supplicant.c:8348`). GL's build runs the same
  config today; a failure would show as no uplink and trigger the automatic
  revert.
- The wrapper adds `-t`, so the debug log
  (`/data/vendor/wifi/wpa_supplicant-<sta>.log`) gets timestamps.
- The STA supplicant's argv[0] becomes `/usr/lib/wpa-roam/upstream/wpa_supplicant`;
  the process name stays `wpa_supplicant` (`pidof`/`killall` unchanged).
- 2.12.1's new `-x` (allowed config write location) is opt-in; GL does not
  pass it.

## Config compatibility: `test/parse-gl-configs.sh`

The test runs GL's own generator (`wpa_supplicant_setup_vif` from the patched
`/lib/wifi/wpa_supplicant.sh`) under BusyBox ash with UCI stubbed. The new
binary then parses each config under `qemu-aarch64-static`. 17 cases.

That script is Qualcomm's and is not in this repository. Build
`../gl-repeater-patches/patched/wpa_supplicant.sh` from your router's copy
first (`../gl-repeater-patches/README.md`, "Rebuilding"), and point `ASH` at a
BusyBox binary:

```sh
./build.sh
ASH=$(command -v busybox) test/parse-gl-configs.sh out/wpa_supplicant
ln -sf "$(command -v busybox)" /tmp/ash    # BusyBox picks the applet from its name
test/wrapper-test.sh /tmp/ash dash
```

- **15 parse:**
  - psk2, including the uplink config in use on 2026-12-01;
  - PMF optional, WPA/WPA2 mixed, TKIP+CCMP, hex PSK;
  - SAE with a `ciphercaps` file, WPA2/WPA3 transition, OWE;
  - open, WEP, PEAP, WPS PBC, Suite-B-192.
- **2 rejected, as expected:**
  - WPA3-only (`encryption=sae`) when `/sys/class/net/<radio>/ciphercaps` is
    absent. GL then writes `pairwise=` with no value, which upstream refuses
    ("no cipher values configured").
  - MLO STA: GL writes `sta_mld_addr`/`num_mlo_links`, which upstream lacks.
    `wireless.sta` had no `mld` option on 2026-12-01.

## Install design

- Nothing in `/usr/sbin` is replaced. `apply.sh` installs `/usr/lib/wpa-roam/`:
  - `wpa_supplicant`, the wrapper;
  - `upstream/wpa_supplicant`;
  - `qcacld/wpa_supplicant`, a copy of GL's binary.

  It then bind-mounts the wrapper over `/usr/sbin/wpa_supplicant`. A reboot
  drops the mount and so restores stock.
- The wrapper dry-runs the config GL just wrote (`-d -c <conf> -i wpa-roam-chk`).
  It starts upstream only if the output contains "Priority group", which
  upstream prints only after a successful parse; otherwise it starts GL's
  binary. Each choice is logged under syslog tag `wpa-roam`.
  `test/wrapper-test.sh` passes 10/10 under BusyBox ash and dash.
- `deploy.sh`:
  1. arms a 420 s dead-man;
  2. runs `apply.sh`, which refuses, changing nothing, unless GL's binary
     hash matches, the payload matches `payload.sha256`, 12 MiB are free and
     the live config parses;
  3. restarts gl-repeater;
  4. waits up to 180 s for the new gl-repeater to report "connected to",
     `wwan` up and ping, and records the STA supplicant's `/proc/<pid>/exe`;
  5. re-checks after 20 s, or reverts.
- Side effects of deploy and revert: the gl-repeater restart drops the uplink
  about 25 s and restarts the Mudi's AP on the uplink's radio (5 GHz clients
  drop). The Tailscale hotplug hook runs, without restarts since glue
  1:1.3.6-1.

## Steps

0. Keep your own copy of GL's binary before anything else, on the router
   and off it. The install never writes `/usr/sbin/wpa_supplicant`, but a
   backup costs nothing:
   `ssh root@192.168.8.1 'mkdir -p /root/wpa-roam-20261202/backup && cp -p /usr/sbin/wpa_supplicant /root/wpa-roam-20261202/backup/wpa_supplicant.gl-qcacld-1.0-1'`,
   then `scp` it off. Its sha256 must be `f325582f...` (the full hash is in
   `router/apply.sh`); `apply.sh` refuses any other binary.
1. `/tmp/mudi.txt` present and 192.168.8.1 reachable.
2. `./push.sh`: copies to `/root/wpa-roam-20261202` and compares hashes.
3. `../tools/mudi-ssh.sh 'sh /root/wpa-roam-20261202/preflight.sh'` (read-only).
   Resolve anything unexpected first: `ciphercaps`, `mld`, the capabilities
   JSON, other files naming `/usr/sbin/wpa_supplicant`, space, `timeout`.
4. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/wpa-roam-deploy.pid -x /bin/sh -- /root/wpa-roam-20261202/deploy.sh'`,
   then read `/root/wpa-roam-20261202/deploy.log`.
5. Revert: `sh /root/wpa-roam-20261202/revert.sh manual`, or reboot. Purge:
   `rm -rf /usr/lib/wpa-roam`.

## Firmware roaming ini (not needed)

- `../gl-repeater-patches/router/roaming/` sets
  `DisableFwTriggerRoamingByDefault=0` and reloads the Wi-Fi driver. The
  reload drops all of the Mudi's Wi-Fi.
- It was not run on 2026-12-02: roams already happen with the ini at 1, so
  the step would add only the reload.
- Its health check was fixed the same day. It had hard-coded `wlan0` and
  `wlan1` as the Mudi's APs, and on 2026-12-02 they were `wlan0` and `wlan2`;
  a reload would have failed the check and ended in a reboot.

## Patches (2026-12-03)

`build.sh` applies `patches/*.patch` in name order before it builds; each
patch starts with its reason and evidence.

- `0001` keeps the supplicant connected through the stock driver's
  post-roam disconnect (`../wlan-driver-fix` removes that disconnect from
  the module) and counts a pending QCA roam+auth event as a roam indication.
- `0002` requests a new scan after a scan the driver aborted while the
  station was not connected (stuck 6 minutes, 2026-12-03 12:49:51 to
  12:55:47).
- `0003` drops 802.11 retransmissions of external authentication (SAE)
  frames (desk test 2026-12-03 14:43:03).

| Build (sha256) | Patches | On the router | Laptop copy |
|---|---|---|---|
| `380fde74...` | none | 2026-12-02 17:20 to 2026-12-03 13:28 | `backup/wpa_supplicant-2.12.1-unpatched` |
| `75e366e7...` | first 0001 (500 ms window), 0002 | 13:28 to 13:50 | `backup/wpa_supplicant-2.12.1-patched-1` |
| `ceefc925...` | 0001 rewritten, 0002 | 13:50 to 15:12 | `backup/wpa_supplicant-2.12.1-patched-2` |
| `231e1219...` | 0001 with the pending-event fix, 0002, 0003 | since 15:12 | rebuilt in `out/` (two runs, same hash) |

`test/parse-gl-configs.sh` now also takes `CASES=<file>` and an optional
fifth field per case, the AKMs the config must list (used by `../ft-sae`).

Only the current patch set is in `patches/`; the older builds were kept as
binaries (in `backup/`, not published) because their patch versions are not. Kits: `../supplicant-fix`
(to `ceefc925`) and `../roam-fixes-2` (to `231e1219`, with gl-repeater
fix 6). The boot hook (`../stationary-roam`) accepts all four builds.

## Status

- 2026-12-02 16:40: built and tested on the laptop; the Mudi was offline.
- 17:15: GL's binary backed up. All three copies have sha256 `f325582f...`
  (2,429,425 bytes):
  - router: `/root/wpa-roam-20261202/backup/wpa_supplicant.gl-qcacld-1.0-1`,
    copied with `cp -p`;
  - a copy off the router (not published here, since it is GL's binary);
  - the live `/usr/sbin/wpa_supplicant`, which the install never writes.
- 17:19:45: the first deploy refused and changed nothing. `apply.sh` read
  BusyBox `df` line 2, but a long filesystem name sits on a line of its own.
- 17:20:50: the second deploy installed and confirmed at 17:21:43. Its last
  log line says the wrapper fell back, which is wrong. The STA came back as
  `wlan4` while the check looked for `wlan3`, and the STA runs
  `/usr/lib/wpa-roam/upstream/wpa_supplicant`.
- Fixed after those runs:
  - the `df` parsing;
  - the dead-man of a refused run, which would have reverted the next run
    once its flag file was cleared;
  - the STA name, which is now read on each check.
- Results: `evidence/first-roams-2026-12-02.md`. Upstream processes firmware
  roams (SAE external auth plus the roam+auth event). The driver still
  disconnects right after each roam, and the host stack then stays out of
  sync with a firmware link that keeps carrying traffic.
- 2026-12-03 10:23: still installed (`/proc/mounts` shows the bind mount;
  the router had been up 17 h 37 min). The overnight roam log has not been
  reviewed yet.
- 2026-12-03, three patched builds (table above). Desk roam tests, four
  roams each: `ceefc925` on the patched driver (2 of 80 probe pings failed)
  and `231e1219` (1 of 81). Walks: at 14:00 (`ceefc925`, stock driver) the
  46 s outage that led to `../wlan-driver-fix`; at 15:23 (`231e1219`,
  patched driver) the three roams took 1.0 to 1.3 s from the firmware's
  trigger to its result, scan and SAE included, and every SAE request
  reached the supplicant. The raw logs are not published.
