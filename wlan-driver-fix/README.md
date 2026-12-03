# wlan driver fix: no fake disconnect after a roam

GL's `wlan.ko` on the Mudi 7 (firmware 4.10.4, sha256 `34439f45...`) reports
every completed roam to cfg80211 twice: first as a roam (`cfg80211_roamed`),
then as a disconnect from the AP with reason 2 (`cfg80211_disconnected`). The
firmware stays associated with the new AP. In `osif_connect_handler`:

```text
21d41c  bl   osif_indicate_reassoc_results   ; cfg80211_roamed()
21d438  mov  w2, #0x2                        ; reason 2, PREV_AUTH_NOT_VALID
21d43c  b    21d468
21d468  mov  w3, wzr                         ; locally_generated = false
21d478  bl   osif_cm_indicate_disconnect     ; cfg80211_disconnected()
```

Qualcomm's public qca-wifi-host-cmn (`os_if/linux/mlme/src/osif_cm_connect_rsp.c`,
`osif_connect_handler`, same in the GrapheneOS wcn7760, LineageOS sm8550,
Motorola sm8635 and QSDK copies) reports the roam only:

```c
	if (rsp->is_reassoc)
		osif_indicate_reassoc_results(vdev, osif_priv, rsp);
	else if (rsp->send_disconnect &&
		 QDF_IS_STATUS_ERROR(rsp->connect_status))
		osif_cm_indicate_disconnect(vdev, osif_priv->wdev->netdev,
					    WLAN_REASON_UNSPECIFIED,
					    false, NULL, 0, -1,
					    qdf_mem_malloc_flags());
	else
		osif_indcate_connect_results(vdev, osif_priv, rsp);
```

## What the extra disconnect breaks

cfg80211 believes the STA is disconnected while it is not (Linux 5.15.170 and
mainline):

- `__cfg80211_disconnected()` clears `wdev->conn_owner_nlportid`
  (5.15.170 `net/wireless/sme.c:1112`) and deletes the group keys.
- A firmware roam to an AP without a cached PMK needs SAE from the
  supplicant, requested with `cfg80211_external_auth_request()`. That returns
  `-EINVAL` without a connection owner (5.15.170 `net/wireless/nl80211.c:18211`).
  `wlan.ko` ignores the return value (`hdd_sme_roam_callback`, .text 0x2bf0)
  and the firmware waits for an SAE result that never comes. On the
  2026-12-03 14:00 walk two such roams hung until the driver's timeout and
  the link was dead for 46 s.
- The next roam's `cfg80211_roamed()` hits `WARN_ON` in `__cfg80211_roamed`
  and is dropped, so the supplicant never sees it.

The raw logs of that walk are not published (they name networks and
devices); the lines above are quoted from them.

## The patch

One branch: `.text+0x21d43c` `b 0x21d468` becomes `b 0x21d4f8`, so a roam
continues to `osif_cm_connect_comp_ind` as upstream does. One byte changes
(file offset 0x465f88, `0b` to `2f`); no relocation covers it. The module is
unsigned and the kernel does not check module signatures.

- `make-patch.sh` makes `out/wlan.ko` (sha256 `cfca1777...`) from
  `backup/wlan.ko-gl-4.10.4`, a copy of the router's module.
- `test/test.sh <shell>...` runs the sandbox tests (37 per shell). Put a
  copy of your router's stock module in `backup/wlan.ko-gl-4.10.4` first
  (`/lib/modules/5.15-perf/extra/wlan.ko`, sha256 `34439f45...`).

## On the router

- `push.sh` copies the module and `router/` to `/root/wlan-fix-20261203`.
- `router/apply.sh` installs `/usr/lib/wlan-fix/{wlan.ko,check.sh}` and the
  hook `/etc/init.d/wlan-fix` (S09), and sets mode `trial`. Nothing loads
  until the next boot.
- At boot the hook bind-mounts the patched module over
  `/lib/modules/5.15-perf/extra/wlan.ko` before cnss2 (S10) and the Wi-Fi
  bring-up load it. The stock file is never written.
- Trial: the first boot sets `trial-booted` before mounting, and `check.sh`
  sets `on` once the wlan module, an AP and the associated STA are up. If not
  within 420 s it sets `off` and reboots. A boot that finds `trial-booted`
  (crash, hang, power cut) sets `off`. `off` loads the stock module.
- `router/status.sh` shows the mode, the mount, `boot.log`, and which code
  the running module has at the patch site, read through a kprobe:
  `0x1400002f` patched, `0x1400000b` stock.
- `router/revert.sh [--reboot]` sets `off`; the stock module loads at the
  next boot.

## Deployed 2026-12-03

- Applied from `/root/wlan-fix-20261203`, then one reboot at about 14:40.
  `boot.log`: `20.13 boot: patched wlan.ko in place (mode trial)`, then
  `61.35 check: Wi-Fi up 40 s after S09 on the patched wlan.ko; mode on`.
- `status.sh` at 16:38: mode `on`, bind mount present, module file
  `cfca1777...`, running module `patched`.
- Desk roams right after:
  four roams, no `WARN_ON`, 2 of 80 probe pings failed.
- The 15:23 walk:
  the three roams took 1.0 to 1.3 s from the firmware's trigger to its
  result (scan and SAE included) and 0.3 to 0.7 s from the roam start to
  the roam report on the host, and every `cfg80211_external_auth_request()`
  returned 0 (kprobe `ext_auth_req_ret`).
