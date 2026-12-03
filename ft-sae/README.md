# 802.11r (FT-SAE) for the Mudi's uplink (2026-12-03)

With 802.11r the firmware roams with a Fast BSS Transition instead of a new
SAE handshake. The uplink network offers it: all seven BSSes seen from the
desk advertise one mobility domain, FT over the air only, and the AKMs SAE
(8) and FT-SAE (9), most also PSK (2).

## What was checked first

- **Supplicant.** The upstream build has `CONFIG_IEEE80211R=y`. hostap
  2.12.1 `wpa_supplicant.c` prefers FT-SAE over SAE when both are
  configured (lines 2190-2195) and drops FT AKMs unless the driver supports
  supplicant SME or `UPDATE_FT_IES` (lines 2101-2104); `wlan.ko` implements
  `wlan_hdd_cfg80211_update_ft_ies`.
- **Firmware.** `cm_akm_roam_allowed` in `wlan.ko` refuses firmware roaming
  for FT-SAE unless bit 0 of `fw_akm_bitmap` (offset 2136 of the psoc MLME
  object) is set. A temporary kretprobe on `wlan_psoc_mlme_get_ext_hdl` read
  it as 127 (0x7f: FT-SAE, FT-Suite-B, FT-FILS, SAE, OWE, Suite-B, SAE-ext).
- **GL's generator.** Qualcomm's `/lib/wifi/wpa_supplicant.sh` reads an
  `ieee80211r` option on the STA section, but for SAE it then writes
  `key_mgmt=FT-SAE` alone (`sae_str=FT-SAE`), which would stop the Mudi from
  joining WPA3 networks without 802.11r.
- **gl-repeater** removes a `wireless.sta.ieee80211r` option when it
  restarts (first deploy, below), although no module mentions the option.

## The change

- `wpa_supplicant.sh.ft-sae.diff`, two hunks on fix 1's script (v1,
  `b25bd5b6...`, see `../gl-repeater-patches`):
  - `ieee80211r` counts as 1 when the flag file `/etc/mudi7/ft-sae` exists
    (`MUDI7_FT_SAE_FLAG` moves the flag for the offline tests only);
  - `sae_str="FT-SAE SAE"`: SAE stays next to FT-SAE.
- `make-script.sh` makes v2 (`630d26cd...`) in `out/` (ignored by git:
  Qualcomm's code) from fix 1's script, which
  `../gl-repeater-patches/wpa_supplicant.sh.diff` makes from the file on
  your router.
- The flag file `/etc/mudi7/ft-sae`.

GL then writes `key_mgmt=FT-SAE SAE` for a WPA3 network; the supplicant uses
FT-SAE where the AP offers it and SAE elsewhere. PSK networks get FT-PSK next
to WPA-PSK. Turning it off: `revert.sh` (or delete the flag and let
gl-repeater reconnect).

## Tests

- `test/config-test.sh`: GL's own generator and the upstream binary
  (`../wpa-supplicant-roam/test/parse-gl-configs.sh`, which now takes
  `CASES=` and checks AKMs). v2 passes the 14 UCI-option cases and the 7
  flag cases; v1 fails exactly the three SAE cases with the option (SAE
  lost) and the four flag cases that expect FT AKMs (flag ignored). Known
  exception, unchanged by this patch: for a WPA2/WPA3 transition config
  Qualcomm's generator also makes PMF required with 802.11r and drops
  WPA-PSK-SHA256.
- `test/apply-revert-test.sh <shell>...`: 18 checks per shell (54 with ash,
  dash and bash): apply, repeat, revert, a flag that existed before, three
  refusals that change nothing, a failure after the script was installed
  undone by revert, and changes made after apply.

## Runtime trial (not persistent), 16:56

`../diag/ft-trial.sh on`: `key_mgmt` "SAE FT-SAE" on the running network,
disconnect, reconnect. COMPLETED on FT-SAE after 4 s; about 8 s without
uplink (5 of 14 probe pings failed). Two firmware roams with `FASTREASSOC`:
the supplicant got the QCA roam+auth event with `FT: GTK`/`FT: IGTK` and
no SAE exchange; the firmware reported the result 425 ms and 348 ms after
its trigger; 1 of 33 probe pings failed.

## Deployed 2026-12-03 (`deploy.log` on the router)

- 17:04:04, first version (the UCI option `wireless.sta.ieee80211r=1`
  instead of the flag): after the gl-repeater restart the option was gone
  and GL wrote `key_mgmt=SAE`. The STA, APs and uplink were healthy; the
  deploy and its dead-man were stopped by hand at 17:06:01 and the script
  put back to v1 without a second restart.
- 17:08:05, this version: gl-repeater [23458] connected and the STA was on
  FT-SAE at 17:08:37 (about 32 s without uplink); confirmed 17:08:58. The
  config GL wrote: `key_mgmt=FT-SAE SAE`.
- 17:09:24 and 17:09:35, two firmware roams on that config: 362 ms and
  321 ms trigger to result, no SAE exchange, 0 of 27 probe pings failed.

## Steps

1. `./push.sh`: v2 and `router/` to `/root/ft-sae-20261203`, hashes checked.
2. `../tools/mudi-ssh.sh 'sh /root/ft-sae-20261203/preflight.sh'` (read-only).
3. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/ft-sae-deploy.pid -x /bin/sh -- /root/ft-sae-20261203/deploy.sh'`,
   then read `deploy.log` there. One gl-repeater restart; a 420 s dead-man
   reverts unless the APs, gl-repeater, the uplink, and the STA on FT-SAE
   with "FT-SAE SAE" in its config come back.
4. Revert: `sh /root/ft-sae-20261203/revert.sh manual` removes the flag,
   puts v1 back and restarts gl-repeater. Run it before
   `../gl-repeater-patches/router/revert.sh`, which only knows v1.

Router-only backups in `/root/ft-sae-20261203/backup/`: v1 of the script
and whether the flag existed. The first version's backup of
`/etc/config/wireless` (Wi-Fi keys, mode 600) and its option record are
there too.
