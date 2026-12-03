# Patched upstream wpa_supplicant, first round (2026-12-03 13:28 to 13:51)

Swaps the STA's upstream wpa_supplicant 2.12.1 on the Mudi for a build with
the first 2026-12-03 patches and re-pushes the boot hook so it accepts the
new build. Superseded at 15:12 by `../roam-fixes-2`; kept because its
`revert.sh` and backups are the way back to the unpatched build.

| Piece | Before | Installed |
|---|---|---|
| Upstream wpa_supplicant | `380fde74...` (unpatched) or `75e366e7...` | `ceefc925...` (patches 0001-0002) |
| Boot hook `/etc/init.d/wpa-roam` | accepts `380fde74` (and `75e366e7`) | accepts all three |

- `push.sh` copies the build from
  `../wpa-supplicant-roam/backup/wpa_supplicant-2.12.1-patched-2` (since
  14:55 `out/` holds the later `231e1219`), the hook and `router/` to
  `/root/supplicant-fix-20261203`, and checks every file by sha256.
- `router/preflight.sh` (read-only); `router/deploy.sh` installs, restarts
  gl-repeater and keeps the build only if the APs, gl-repeater, the uplink
  and the STA on the new build come back within 420 s, else runs
  `router/revert.sh`; `router/apply.sh`.
- `test/apply-revert-test.sh <shell>...`: 27 checks per shell (81 with ash,
  dash and bash). It needs the builds in `../wpa-supplicant-roam/backup/`
  and GL's binary, which are not published.

Installed: `75e366e7` at 13:28:45 (confirmed 13:29:33), `ceefc925` at
13:50:57 (confirmed 13:51:45). The patch history is in
`../wpa-supplicant-roam/README.md`.
