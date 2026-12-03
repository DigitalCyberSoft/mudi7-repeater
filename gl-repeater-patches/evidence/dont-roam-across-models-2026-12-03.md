# Is the "don't roam" branch on other GL.iNet models? (2026-12-03)

Questions:
- Is the branch in the Mudi 7's wpa_supplicant (`wpa_supplicant-dont-roam.md`)
  a deliberate change, or the platform's normal behaviour?
- Do GL's other routers ship it? One theory: dropping roams makes sense for a
  router that sits on a desk and never moves, so GL might use it everywhere.

Short answers:
- It was added recently, for this one platform. An older build of the same
  package does not have it.
- Of the seven other current firmware images checked, only the Slate 7 has
  a Wi-Fi stack that could use such a branch, and its supplicant does not
  have it. On the other six it would have nothing to act on: their Wi-Fi
  stacks never hand the supplicant a firmware roam.
- Separately, GL's repeater manager pins the uplink to one BSSID on the Mudi 7
  and on the Mudi V2. That part does look like a policy shared across models.

## Method

- **Firmware images:** links from GL's own download API,
  `https://firmware-api.gl-inet.com/cloud-api/model/info?model=<model>` (the
  backend of dl.gl-inet.com). The latest `RELEASE` image of each model was used.
- **Extraction:** no image was downloaded whole. `tools/firmware-probe/`
  reads the root squashfs with HTTP range requests and fetches only the files
  asked for. That came to 0.6 to 5.1 MB per image, against 22.9 to 121.4 MB
  for the images themselves.
  - `sqfs_range.py`: OpenWrt sysupgrade tar images.
  - `ubi_range.py`: QSDK FIT images that hold a UBI volume.
- **Checks:**
  - Supplicant binaries: string search, and for the Mudi 7 a disassembly
    with `aarch64-openwrt-linux-musl-objdump` from the OpenWrt 23.05.4
    toolchain.
  - Mudi V2 repeater: Lua 5.1 bytecode, read with
    `tools/firmware-probe/lua51_calls.py`.
- **Router:** package metadata read on the Mudi 7 itself (firmware 4.10.4).

## Two builds of the Mudi 7's supplicant

| | In firmware 4.10.4 (on the router) | In GL's package feed |
|---|---|---|
| Where | `/usr/sbin/wpa_supplicant` | `https://fw.gl-inet.com/releases/sdx72_v1.2/rg650v/packages/aarch64_cortex-a53/packages/wpa-supplicant-qcacld_1.0-1_aarch64_cortex-a53.ipk` (ipk sha256 `b261e379...`) |
| Package | `wpa-supplicant-qcacld` 1.0-1 | `wpa-supplicant-qcacld` 1.0-1 |
| `SourceDateEpoch` | 1774231631 (2026-03-23 02:07 UTC) | 1756989014 (2025-09-04 12:30 UTC) |
| Binary | 2,429,425 bytes, sha256 `f325582f...` | 2,429,425 bytes, sha256 `31ae2ed6...` |
| Version string | `wpa_supplicant v2.11-devel` | `wpa_supplicant v2.11-devel` |
| "Ignore connect event (cmd=%d) don't roam" | present | absent |
| Upstream "Ignore roam event (cmd=%d), device will use vendor event roam+auth" | present | present |
| After the SME test in `mlme_event_connect` | `cmp w22, #0x2f` (47, `NL80211_CMD_ROAM`), then "don't roam" and return | goes straight to `drv->connect_reassoc = 0` (`0x583810: tbz w1, #5, 0x583878`; `0x583878` clears the bitfield), as upstream |

The two binaries differ in about 2.05 million of their 2.43 million bytes, so
they are separate compilations, not one binary patched in place.

Both control files name the same source:
- `Source: quectel/owrt-qti-package/owrt-qti-wlan/feeds/wpa-supplicant-qcacld`;
- the router's copy adds
  `LOCAL_SRC: /work2/jenkins/workspace/router_e5800/quectel-rg650v/quectel/src/external/wpa_supplicant_8`.

The Mudi 7 is built on Quectel's RG650V 5G module: `DISTRIB_TARGET='sdx75/generic'`
and model string "SDXPINN IDP MBB". GL builds this supplicant from Quectel's
SDK; it is not GL's usual OpenWrt `wpad`.

The router's build also depends on `quectel-features-config`, which the feed
build does not. That package only installs version markers
(`/etc/quectel-project-version.RG650VEU00AD_VA_008M` and
`...RG650VNA01AC_VA_008M`), and neither binary contains a "quectel" string.
It gives no hint about who added the branch.

None of the E5800 release notes from 4.8.1 (2026-03-16) to 4.10.4
(2026-11-25) contains the word "roam". The images from that range were not
checked. They are Android-style OTA zips whose root filesystem
(`system.new.dat`, about 147 MB compressed) cannot be read with range
requests. The source date puts the first possible release at 4.8.2, which was
compiled 2026-03-27; 4.8.1 was compiled 2026-03-10.

## Other models

| Model | Firmware | OpenWrt target | Uplink Wi-Fi driver | Uplink supplicant | "don't roam" |
|---|---|---|---|---|---|
| GL-E5800 Mudi 7 (battery: `quec_battery`, `gl-sdk4-mcu`) | 4.10.4 | `sdx75/generic` | `kmod-qcacld32-ll` (qcacld, roams in firmware) | `wpa-supplicant-qcacld` | **yes** |
| GL-BE3600 Slate 7 | 4.10.3 | `ipq53xx/generic` (QSDK) | `kmod-qca-wifi-unified-profile` | `qca-hapd-supp`, wpa_supplicant v2.11-devel, sha256 `6ecdd05e...` | no; upstream's "device will use vendor event roam+auth" path is present, and debug strings are compiled in (707 `nl80211:` strings) |
| GL-AXT1800 Slate AX | 4.8.5 | `ipq60xx/generic` | `kmod-ath11k` (mac80211) | `wpad-openssl`, v2.10-devel, sha256 `f857f507...` | cannot hit it, see below |
| GL-A1300 Slate Plus | 4.5.24 | `ipq40xx/generic` | `kmod-ath10k-ct` (mac80211) | `wpad-openssl`, v2.10-devel, sha256 `06ecbabc...` | cannot hit it |
| GL-E750 / GL-E750V2 Mudi (`gl-sdk4-mcu`) | 4.3.31 | `ath79/nand` | `kmod-ath9k`, `kmod-ath10k-smallbuffers` (mac80211) | `wpad-openssl`, v2.10, sha256 `9b3f80a4...` | cannot hit it |
| GL-MT6000 Flint 2 | 4.11.3 | `mediatek/mt7986` | `kmod-mt_wifi` (MediaTek) | none for 2.4/5 GHz: no `wpa_supplicant` or `wpad` in the image (the `wpa_supplicant_s1g` it carries is Morse Micro's 802.11ah HaLow build) | n/a |
| GL-MT3000 Beryl AX | 4.11.3 | `mediatek/mt7981` | `kmod-mt_wifi` | none for 2.4/5 GHz (same HaLow-only `wpa_supplicant_s1g`) | n/a |
| GL-XE3000 Puli AX (`gl-sdk4-mcu`) | 4.8.5 | `mediatek/mt7981` | `kmod-mt_wifi` | none | n/a |

GL's product API names the `e750` firmware "GL-E750/GL-E750V2 Mudi", so the
row covers the Mudi V2.

"Cannot hit it" means the following:
- OpenWrt's `wpad` builds compile out debug messages. Even upstream's own
  "Ignore connect event ... when using userspace SME" is missing from them
  (86 to 88 `nl80211:` strings in total), so a string search cannot show
  whether the branch is there.
- It does not matter, because with these drivers the supplicant never acts
  on a driver roam event:
  - Upstream turns on its own SME when the driver supports authenticate
    (`src/drivers/driver_nl80211_capa.c:1634-1635` in hostap 2.12.1).
  - mac80211 provides that: `mac80211_config_ops` sets
    `.auth = ieee80211_auth` and `.assoc = ieee80211_assoc` and has no
    `.connect` (Linux `net/mac80211/cfg.c:6361-6362`, master on 2026-12-03).
  - With the SME flag set, `mlme_event_connect` returns before looking at
    the event:

    > `if (drv->capa.flags & WPA_DRIVER_FLAGS_SME) { ... "Ignore connect event (cmd=%d) when using userspace SME" ... return; }`
    > (hostap 2.12.1 `src/drivers/driver_nl80211_event.c:1015-1023`)
  - On those routers the supplicant makes the roaming decisions itself.

The MediaTek models have no 2.4/5 GHz wpa_supplicant at all, so there is
nothing to carry the branch.

## The battery theory

The rationale (a router that never moves only needs to roam when its AP
fades or fails) is not contradicted by anything here, and the stationary
overnight run supports it: 16 firmware roams in one night, 10 of them back
and forth between the same two APs (`../../README.md`, "Where things
stand"). The other half, that GL uses the branch everywhere, does not fit
what was found:
- The only device with the branch is the Mudi 7, a battery device.
- The battery-powered Puli AX (6400 mAh) and Mudi V2 (7000 mAh, both per
  GL's user guides) do not get this behaviour: their Wi-Fi stacks never hand
  the supplicant a firmware roam to drop.
- The Slate 7, a Qualcomm Wi-Fi 7 travel router without a battery, runs
  Qualcomm's own QSDK supplicant without it.
- On the Mudi 7, an older build of the same package does not have it.

## What the Mudi V2 does share: the BSSID pin

The Mudi V2's repeater (`/usr/sbin/repeater`, Lua 5.1 bytecode from
`gl-sdk4-repeater` git-2025.060.41488-4048449-1) sets up the uplink like this
(function 32, source lines 1448 to 1454):

```
:set('wireless', 'sta', 'mode', 'sta')
:set('wireless', 'sta', 'ssid', r2['ssid'])
:set('wireless', 'sta', 'bssid', r2['bssid'])      -- pc 178 to 183, no branch around it
:set('wireless', 'sta', 'macaddr', ...)
```

OpenWrt's generator then writes that as a hard pin
(`/lib/netifd/hostapd.sh:1509` in the same firmware):

```sh
[ -n "$bssid" ] && append network_data "bssid=$bssid" "$N$T"
```

The Mudi 7 does the same through Qualcomm's `/lib/wifi/wpa_supplicant.sh:507`
(fix 1 in `../README.md`). So the "stuck on one fading AP until the repeater
gives up and rescans" half of the problem should also apply to the Mudi V2.
That is inferred from the code and not tested on a V2. The other half (driver
roams dropped by the supplicant, then a driver disconnect) cannot happen
there, because ath9k and ath10k do not roam in firmware.

The repeater code of the other models was not checked.

## Reproduce

```sh
# firmware URL for a model
curl -s 'https://firmware-api.gl-inet.com/cloud-api/model/info?model=be3600' | python3 -m json.tool | less
# pull single files out of a remote image (tar images; use ubi_range.py for QSDK FIT images)
python3 -I tools/firmware-probe/sqfs_range.py <image-url> /tmp/fw /etc/openwrt_release /usr/sbin/wpa_supplicant /usr/lib/opkg/info/
strings -n 8 /tmp/fw/usr__sbin__wpad | grep -E "don't roam|Ignore roam event|^wpa_supplicant v"
# uci calls in a Lua 5.1 bytecode file
python3 -I tools/firmware-probe/lua51_calls.py /tmp/fw/usr__sbin__repeater set delete
```
