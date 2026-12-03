# Roaming fixes, second round (2026-12-03 afternoon)

Installs two changes with one gl-repeater restart (about 27 s without
uplink):

| Piece | Running before | Installed |
|---|---|---|
| Upstream wpa_supplicant 2.12.1 | `ceefc925...` (patches 0001-0002) | `231e1219...` (patches 0001-0003) |
| Boot hook `/etc/init.d/wpa-roam` | `2bd36e1a...` (accepts three builds) | `7f3331d6...` (accepts four) |
| `/usr/local/lib/lua/5.4/gl/repeater.lua` | `5a767077...` (fixes 2-5) | `66e9c334...` (fixes 2-6) |

`repeater-vendor.lua` stays at fixes 2-5 (`4e111925...`).

## What changed

- **Patch 0001** (`../wpa-supplicant-roam/patches/`): a pending QCA roam+auth
  event now counts as a roam indication. Without it, a post-roam disconnect
  that arrived 34 ms after a pending event was acted on (walk, 14:02:36) and
  gl-repeater rebuilt the STA. With `../wlan-driver-fix` loaded the driver no
  longer sends that disconnect; the patch covers the stock module.
- **Patch 0003** (new): ignore 802.11 retransmissions of external
  authentication frames. The driver passed an AP's retransmitted SAE confirm
  up twice (desk test 14:43:03), and the supplicant reported each to the
  driver as a failed authentication.
- **gl-repeater fix 6** (`../gl-repeater-patches/patch_glrepeater.py
  --keep-ap --gw-count`): the gateway check counts the checks that find no
  wwan gateway, logs "The connection inactivity check: no wwan gateway N /
  limit iface X", and reconnects at the limit like a failed ARP probe (walk
  12:49:57 to 12:55:47: stuck 6 min with wwan down).

The build is reproducible: two runs of `build.sh` gave `231e1219...`.

## Tests

- `test/apply-revert-test.sh <shell>...`: apply, repeat, revert, eight
  refusals that change nothing, a failure at the last step undone by
  revert, and `restore_aps`; 25 checks per shell (ash, dash, bash: 75).
- `../gl-repeater-patches/tests/run-tests.sh`: 64 behaviour tests under
  stock Lua 5.4 (14 for fix 6).
- `../supplicant-fix/test/apply-revert-test.sh` and
  `../stationary-roam/test/apply-revert-test.sh` still pass (81 and 57 with
  ash, dash and bash).

## Steps

1. `./push.sh`: payload (the patcher regenerates `repeater.lua`) to
   `/root/roam-fixes-2-20261203`, hashes checked.
2. `../tools/mudi-ssh.sh 'sh /root/roam-fixes-2-20261203/preflight.sh'`
   (read-only).
3. `../tools/mudi-ssh.sh 'start-stop-daemon -S -b -m -p /tmp/roam-fixes-2-deploy.pid -x /bin/sh -- /root/roam-fixes-2-20261203/deploy.sh'`,
   then read `deploy.log` there. A 420 s dead-man reverts unless the APs,
   gl-repeater, the uplink and the STA on the new build come back.
4. Revert: `sh /root/roam-fixes-2-20261203/revert.sh manual` puts
   `ceefc925` and fixes 2-5 back from `backup/` and restarts gl-repeater.
   The hook stays (it accepts both builds). Further back:
   `../supplicant-fix` (unpatched build), then `../stationary-roam`.

Not published: the builds and GL's files the tests and `push.sh` use
(`../wpa-supplicant-roam/out/`, `../wpa-supplicant-roam/backup/`,
`../gl-repeater-patches/orig/`); copy GL's from your router and build the
supplicant with `build.sh`. Laptop backups here:
`../wpa-supplicant-roam/backup/wpa_supplicant-2.12.1-patched-2` (`ceefc925`), `test/fixtures/wpa-roam.init.three-builds` (`2bd36e1a`, taken
from the router), and v2 from the patcher (`--keep-ap`).

## Deployed 2026-12-03 (`deploy.log` on the router)

- 15:01:22, first run: installed, restarted gl-repeater at 15:01:23, not
  healthy within 240 s, reverted at 15:05:25 (done 15:09:28). The cause was
  GL's restart race: the 5 GHz AP (`wlan1`) did not come back after the
  gl-repeater restart. `/sbin/wifi multi_up wifi1 wlan1` brought it back
  (it exits 1 even when it works).
- `lib.sh` got `restore_aps`: after each gl-repeater restart it brings up
  every enabled AP section of `wireless` that is not in AP mode
  (`test/fixtures/uci-wireless.txt` is the router's layout).
- 15:12:06, second run: gl-repeater [6552] connected and the APs, the uplink
  and the STA on the new build were up at 15:12:39; confirmed 15:13:00.
