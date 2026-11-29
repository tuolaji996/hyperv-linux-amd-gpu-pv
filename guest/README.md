# guest/ - Linux guest provisioning, verification and GPU desktop switch

| Folder | Runs as | Interface | Purpose |
|---|---|---|---|
| [`provision/`](provision/) | root | `sudo bash provision/install.sh <payload>/wsl` (exit 0 = installed and `/dev/dxg` present) | Mirage's guest installer: packages, `dxgkrnl`/`vgem` DKMS (staralt/dxgkrnl-dkms, pinned), FORTIFY fix, `/usr/lib/wsl` payload. Also `verify.sh` (pixel-readback smoke test), `collect-report.sh`, `gpupv_smoke.c`, `dxgkrnl-fortify.patch`. GPL-2.0-only, unchanged apart from headers. |
| [`verify/`](verify/) | your user | `verify/verify-gpupv.sh [--amd-so-dir DIR] [--glx] [--quiet]`; exit 0/1/2; last line `RESULT gpupv-verify ... status=ok\|fail` | read-only check of modules, `/dev/dxg`, render node, libraries, OpenGL and VA-API encode entrypoints |
| [`desktop-gpu/`](desktop-gpu/) | your user | `desktop-gpu/install-desktop-gpu.sh [--uninstall [--all]] [--dry-run]`; exit 0/1/2; last line `RESULT desktop-gpu ... ok` | scoped GNOME Shell rendering on the GPU in the headless session. **Installed but not yet activated by a reboot on the reference machine.** |

Payload: copy the host's staged `wsl` folder to `~/gpupv-payload/wsl` (not `/tmp`, which a reboot empties) and
always pass that path to `provision/install.sh`; without an argument Mirage's unchanged script uses
`/tmp/mirage/wsl`. That script exits 1 both on errors and when only a reboot is missing (`/dev/dxg` absent
after a fresh DKMS build); `setup.sh` tells the two apart.

`desktop-gpu/gpupv-rollback` keeps `50-no-d3d12.conf` (earlier copies deleted it, which is unsafe while a
GPU-rendered session runs). **If you installed an earlier copy, re-install from this repository before using
it** (`desktop-gpu/install-desktop-gpu.sh`).

Documentation: [Linux guest setup](../docs/linux-guest-setup.md), [Installation](../docs/installation.md),
[Troubleshooting](../docs/troubleshooting.md).
