# Tools

| File | What it is |
|---|---|
| `mudi-ssh.sh` + `mudi-askpass.sh` | run a command on the Mudi over one shared SSH connection; the password comes from `$MUDI_PASS_FILE` (default `/tmp/mudi.txt`); the host key is pinned in `known_hosts` (not published: pin your own router's key); `MUDI_HOST=<address>` reaches it another way |
| `bindproxy.py` | SSH ProxyCommand that binds the connection to `wlan0` when a Tailscale exit node would route `192.168.8.1` into the tunnel |
| `qcacld-drvcmd.c` | sends an Android-style private driver command (`SETROAMTRIGGER -70`, `GETROAMSCANPERIOD`, `FASTREASSOC <bssid> <channel>`, ...) to the Mudi's `wlan.ko` and prints the reply; static aarch64 build command in its header |
| `secret-scan.sh` | pre-push check: does any file contain the router password, or a Wi-Fi key configured on the Mudi (checked on the router, so the keys never leave it)? Prints file names only |
| `aarch64_adrp_xref.py` | finds the ADRP + ADD pairs in `objdump -d` output that build given addresses (which code uses a string or table) |
| `firmware-probe/` | pulls single files out of GL firmware images over HTTP range requests |

Accepted ranges of the roam commands in GL's `wlan.ko` (disassembly,
2026-12-03): `SETROAMTRIGGER` -100 to -50 dBm, `SETROAMSCANPERIOD` 0 to 60 s,
`SETROAMDELTA` 0 to 100 dB.
