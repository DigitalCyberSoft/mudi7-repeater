# The "don't roam" branch in the Mudi's wpa_supplicant

Binary: `/usr/sbin/wpa_supplicant` on the Mudi 7. Package `wpa-supplicant-qcacld` 1.0-1, 2,429,425 bytes, sha256 `f325582fdb0b982867a94dcae3ed1a8bbc06839da1a2204df8a5fb354ae57508`; reports "wpa_supplicant v2.11-devel". The file is `sstrip`ped (no section headers, no symbols). It was disassembled as raw AArch64 at its load address with GNU objdump 2.46.1 (Fedora `binutils-aarch64-linux-gnu`):

```sh
readelf -l    # first LOAD: file offset 0 -> vaddr 0x400000, R E, 0x237d8c bytes
objdump -D -b binary -m aarch64 --adjust-vma=0x400000 text.bin
```

## Strings and their references

| String | Address | Referenced at |
|---|---|---|
| `nl80211: Key management roam+auth vendor event received` | 0x5fade2 | 0x581218 |
| `nl80211: Ignore connect event (cmd=%d) when using userspace SME` | 0x5fae47 | 0x5812c0, 0x583964 |
| `nl80211: Ignore connect event (cmd=%d) don't roam` | 0x5fae87 | 0x5812f8, 0x5839c4 |

Upstream hostap 2.11 has the first two strings, not the third
(`src/drivers/driver_nl80211_event.c:931` is the SME message).

## mlme_event_connect (general copy, from 0x583900)

```asm
58392c: ldr  x1, [x19, #176]   // x19 = drv: drv->capa.flags
583934: tbz  w1, #5, 0x58399c  // bit 5 = WPA_DRIVER_FLAGS_SME (0x20, driver.h:2148)
...                            // set: print "...when using userspace SME", return
58399c: cmp  w22, #0x2f        // w22 = cmd; 0x2f = 47 = NL80211_CMD_ROAM
5839a0: b.ne 0x5839d0          // not a roam: continue as upstream
5839c0: adrp x1, 0x5fa000
5839c4: add  x1, x1, #0xe87    // "...don't roam"
5839c8: mov  w2, w22
5839cc: b    0x58396c          // wpa_printf(MSG_DEBUG, ...) and return
5839d0: ldr  x1, [x19, #1152]  // drv->connect_reassoc = 0; upstream code from here
```

Reconstructed (C, inferred from the above):

```c
if (drv->capa.flags & WPA_DRIVER_FLAGS_SME) {
        wpa_printf(MSG_DEBUG, "nl80211: Ignore connect event (cmd=%d) when using userspace SME", cmd);
        return;
}
if (cmd == NL80211_CMD_ROAM) {                     /* not in upstream */
        wpa_printf(MSG_DEBUG, "nl80211: Ignore connect event (cmd=%d) don't roam", cmd);
        return;
}
```

The only input to the added test is `cmd`. No config field, driver
capability or runtime state is read before it.

## qca_nl80211_key_mgmt_auth (0x5811d8 to 0x58130c)

This handles the Qualcomm roam+auth vendor event that qcacld sends after a
firmware roam with key-management offload. Upstream it checks the attributes,
logs the roam BSSID, and calls `mlme_event_connect(drv, NL80211_CMD_ROAM,
true, ...)`. In this binary, `mlme_event_connect` is inlined there with
`cmd = 47`, so the compiler kept only the two "Ignore connect event" exits:
after logging "  * roam BSSID", the function returns on either branch. No code
that would process the roam exists in this copy.

## Consequence

Every roam indication is dropped:
- `NL80211_CMD_ROAM` from cfg80211;
- the Qualcomm roam+auth vendor event, which is what this driver uses with
  key-management offload.

The supplicant never updates its BSSID, BSS entry or keys after a firmware
roam. On 2026-12-01 at 14:40:36 the driver reported "Roam ... is SUCCESS",
the supplicant logged "don't roam", and the driver then disconnected with
`src 9`. In the public qcacld `enum wlan_cm_source` (qca-wifi-host-cmn,
`wlan_cm_public_struct.h`), 9 is `CM_ROAM_DISCONNECT`, "Disconnect req due to
HO failure". The Mudi's driver is v5.2.1.110D; the enum order there was not
verified.

## Where it comes from

No public source or commit message was found:
- the QSDK hostap repository on CodeLinaro redirects to a login page;
- GitHub code search has no copy of the string;
- web search found nothing.

What the binaries show (checked 2026-12-03, details in
`dont-roam-across-models-2026-12-03.md`):
- The package is built by GL from Quectel's SDK for the RG650V module:
  its control file has `Source: quectel/owrt-qti-package/owrt-qti-wlan/feeds/wpa-supplicant-qcacld`
  and `LOCAL_SRC: .../quectel-rg650v/quectel/src/external/wpa_supplicant_8`.
- GL's public package feed for this router has an older build of the same
  package (`wpa-supplicant-qcacld` 1.0-1, `SourceDateEpoch` 2025-09-04).
  It has no "don't roam" string, and its `mlme_event_connect` goes from the
  SME test straight to upstream's `drv->connect_reassoc = 0` with no
  `cmd == 47` test. The build in firmware 4.10.4 has `SourceDateEpoch`
  2026-03-23. So the branch was added to this source between those dates.
- Who added it (Qualcomm, Quectel or GL.iNet) cannot be told from the
  binaries. No E5800 release note from 4.8.1 to 4.10.4 mentions roaming.

The following is interpretation, not documented fact. The branch matches
the rest of the same vendor stack: `DisableFwTriggerRoamingByDefault=1` in
the qcacld ini, and gl-repeater pinning the BSSID. All three keep the
station on the AP that the connection manager chose. On this hardware the
Mudi's own AP shares the radio with the uplink, so an uplink move to another
channel forces that AP to move too. At 14:40:36 the 5 GHz AP went from
channel 48 to 157 during the roam. The 2.4 GHz AP went from 6 to 1 when the
uplink then rejoined on 2.4 GHz channel 1. Only whoever added the branch
can confirm the reason.
