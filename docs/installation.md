# Installation: AMD GPU-PV and hardware-encoded GNOME Remote Desktop on a Hyper-V Ubuntu VM

End-to-end order for setting up AMD Radeon GPU-PV (Hyper-V GPU partitioning) in a regular
Ubuntu Hyper-V VM, OpenGL through Mesa D3D12, and GNOME Remote Desktop with hardware H.264
(AVC420 / AVC444v2) encoding through VA-API, including the user-level RDP deployment and its
rollback.

> **Technical preview (v1.0.0-rc.2).** This was built and validated on **one** reference machine
> (see [Compatibility](compatibility.md)). The host scripts are experimental and have not yet been
> run on a real Windows host, the
> guest provisioning was run through Mirage's own host script, and the RDP deployment kit still
> depends on a local build directory (see [Portability limits](#portability-limits)). It is not a
> universal installer. Read [Rollback](rollback.md) before you start.

## Guided path (experimental)

- **Host:** `host/Install-GpuPv.ps1` (elevated PowerShell) wraps the host steps below:
  preflight, VM configuration with backup, and staging of the driver files.
- **Guest:** `setup.sh` in the repository root wraps the guest steps below: driver provisioning
  (asks for `sudo`), verification, build dependencies, build, deployment and the optional desktop
  switch. Start with `./setup.sh --dry-run`.

> **Experimental release candidates.** Neither guided installer has been run end to end. The host
> scripts (`host/*.ps1`, including `Install-GpuPv.ps1`) have **not yet been run on a real Windows
> host**: CI only parses them and runs PSScriptAnalyzer. `setup.sh` has been exercised only with
> `--help` and `--dry-run`. The **manual steps below are the validated reference**: each component was
> validated on the reference machine. Follow them if a guided step fails or if you want to see every
> change.

## Overview

| # | Tier | Where / who | Step | Details |
|---|---|---|---|---|
| 1 | host | Windows, Administrator | firmware, Windows features, AMD driver, WSL | [Windows host setup 1-4](windows-host-setup.md#1-firmware-biosuefi-svm-and-iommu) |
| 2 | host | Windows, Administrator | read-only preflight | `host/Test-GpuPvHost.ps1` |
| 3 | host | Windows, Administrator | create a Gen 2 Ubuntu VM, shut it down | [Windows host setup 7](windows-host-setup.md#7-create-the-vm) |
| 4 | host | Windows, Administrator | attach the GPU partition, set VM options (backup first) | `host/Set-GpuPvVm.ps1 -VMName ... -WhatIf`, then without `-WhatIf` |
| 5 | host | Windows, Administrator | stage your own driver files | `host/Copy-GpuPvDrivers.ps1 -Destination ...` |
| 6 | guest | Linux, root | install payload, dxgkrnl/vgem DKMS | `sudo bash guest/provision/install.sh <payload>/wsl`, reboot if asked |
| 7 | guest | Linux, user | verify GPU-PV, OpenGL, VA-API | `guest/verify/verify-gpupv.sh` |
| 8 | guest | Linux, user | build the patched gnome-remote-desktop and the encoder helper | [Build](#8-build-the-daemon-and-the-helper-user-level) |
| 9 | guest | Linux, user | install the snapshot and switch the RDP service | `deploy/install.sh`, `gpupv-ctl avc444` |
| 10 | guest | Linux, user | optional: GPU-rendered desktop | `guest/desktop-gpu/install-desktop-gpu.sh`, reboot |

## Before you start (guest prerequisites)

- Ubuntu 26.04 with GNOME 50 and **gnome-remote-desktop 50.2** (the patches are against 50.2).
- Remote login through the **headless** GNOME session served by the user unit
  `gnome-remote-desktop-headless.service` (`grdctl --headless ...`), working with the stock
  daemon (RFX) first. Set this up and connect once before changing anything else: see
  [GNOME headless remote login](linux-guest-setup.md#7-gnome-headless-remote-login-needed-before-the-rdp-deployment).
  The system-wide "Remote Login" (GDM) daemon is a different service that this project does not change.
- SSH access to the guest. All mode switches restart only the RDP daemon, but SSH is your way
  back if the RDP connection does not come up.
- Build dependencies come from `apt` (see [step 8](#8-build-the-daemon-and-the-helper-user-level)).
  Installing them may **upgrade parts of the running desktop stack**: on the reference machine apt
  would have upgraded the running PipeWire, which can drop the live session. Prefer to install them
  before your first RDP use or on a fresh VM, from SSH, and reboot afterwards.

## 1-5. Host

Follow [Windows host setup](windows-host-setup.md). In short, elevated PowerShell:

```powershell
.\host\Test-GpuPvHost.ps1
.\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU" -WhatIf
.\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU"
.\host\Copy-GpuPvDrivers.ps1 -Destination "$env:USERPROFILE\gpupv-payload"
Start-VM -Name "Ubuntu-GPU"
# once the guest is up (it needs openssh-server): create the target first, then copy the wsl folder into it
ssh <user>@<guest> "mkdir -p ~/gpupv-payload"
scp -r "$env:USERPROFILE\gpupv-payload\wsl" <user>@<guest>:gpupv-payload/
```

The result in the guest is `~/gpupv-payload/wsl/{lib,drivers}` (the remote path is relative to your
home directory). Do not use `/tmp`: it is emptied at every reboot. Without the `mkdir`, `scp -r`
creates `~/gpupv-payload` *as* the copied folder and the files end up one level too high.

## 6-7. Guest drivers and verification

Follow [Linux guest setup](linux-guest-setup.md). In short:

```bash
sudo bash guest/provision/install.sh ~/gpupv-payload/wsl   # always pass the path (Mirage's default is /tmp/mirage/wsl)
# if it reports "/dev/dxg is still missing": sudo reboot, reconnect
guest/verify/verify-gpupv.sh
```

`install.sh` is Mirage's unchanged script and exits 1 for "reboot needed" as for any other error.
A reboot is needed when `modinfo dxgkrnl` succeeds but `/dev/dxg` is missing, or when
`/var/run/reboot-required` exists; `setup.sh` checks both and tells you.

Continue only when the summary line says `opengl=yes` and `status=ok`. For hardware encoding you
also need `vaapi_encode=yes` (with the user-level layout:
`guest/verify/verify-gpupv.sh --amd-so-dir "$HOME/amd-driver-so"`).

For the user-level encoder layout used on the reference machine, put your own `amdxc64.so` and
`libamdenc64.so` (from the same host driver folder) into a private directory:

```bash
mkdir -p "$HOME/amd-driver-so"
cp ~/gpupv-payload/wsl/drivers/*/*/amdxc64.so ~/gpupv-payload/wsl/drivers/*/*/libamdenc64.so "$HOME/amd-driver-so/"
chmod 0644 "$HOME/amd-driver-so/"*.so
```

## 8. Build the daemon and the helper (user level)

What gets built: gnome-remote-desktop 50.2 + the patch series in
[`patches/gnome-remote-desktop/`](../patches/gnome-remote-desktop/) and
[`patches/logon/`](../patches/logon/), with clipboard fixes enabled by default.
On main, both build entry points include the [native RDP playback changes](validation/rdp-audio.md)
by default. Pass `--no-native-audio` to skip them. RC2 requires `--native-audio` to enable them.
Rebuild and deploy existing installations to change the running daemon.
See [AI-assisted installation](AI-INSTALL.md) for a copyable prompt and verification steps.
The daemon is built by [`scripts/build-grd.sh`](../scripts/), and the encoder
helper `grd-vaenc-next` (links only libva, libva-drm and libc) by `scripts/build-helper.sh`. Both build
without root into directories you choose. Details: [`scripts/README.md`](../scripts/README.md).

**a) Build dependencies (root, apt).** CI verifies this route in a clean
Ubuntu 26.04 container. The reference machine uses a private sysroot created
by [`scripts/make-sysroot.sh`](../scripts/README.md#build-grdsh). Apt can upgrade
running desktop components such as PipeWire and interrupt an RDP session.
Choose a fresh VM or run the package installation before the first RDP use.
Simulate first:

```bash
deps="$(scripts/build-grd.sh --print-deps) $(scripts/build-helper.sh --print-deps) build-essential binutils python3 bubblewrap"
apt-get -s install $deps | grep '^Inst .*\['    # lines with [old version] are UPGRADES of installed packages
sudo apt-get install $deps
```

Some packages are in Ubuntu's `universe`/`multiverse` components (for example `libfdk-aac-dev`).

On a guest with the matching runtime libraries and current APT indexes, extract
the build dependencies into a private directory instead. Pass
`--sysroot "$HOME/gpupv-sysroot"` to both build commands in step (c).

```bash
scripts/make-sysroot.sh --out "$HOME/gpupv-sysroot"
```

**b) Helper configuration.** Copy
[`encoder/helper/helper-ns.conf.example`](../encoder/helper/helper-ns.conf.example) and set
`AMD_SO_DIR` (absolute path of a folder holding **both** `amdxc64.so` and `libamdenc64.so`, e.g.
`$HOME/amd-driver-so` written out) and `DRIVER_STORE_DIR` (the folder of `amdxc64.so`, from
`ls -d /usr/lib/wsl/drivers/*/*/`):

```bash
cp encoder/helper/helper-ns.conf.example ~/helper-ns.conf
nano ~/helper-ns.conf
```

**c) Build** (user level, several minutes, needs internet access for the upstream source). The prefix
must stay where it is while the daemon is in use (its data directory is compiled in):

```bash
B="$HOME/.local/share/gpupv-build"
scripts/build-grd.sh --prefix "$B/prefix" --work "$B/src"            # add --no-clipboard to leave out the clipboard series
scripts/build-helper.sh --out "$B/helper" --conf ~/helper-ns.conf
```

`build-grd.sh` ends with a line `RESULT build-grd status=ok build_dir=<dir> prefix=<dir>`;
`<dir>` after `build_dir=` is the `<grd build dir>` for step 9. `build-helper.sh` ends with
`RESULT build-helper status=ok helper_dir=<dir>`.

## 9. Deploy and switch the RDP service (user level, no sudo)

```bash
deploy/install.sh <grd build dir> "$B/helper"    # snapshot to ~/.local/lib/gpupv/<version>, installs gpupv-ctl
~/.local/bin/gpupv-ctl status                    # "Configured mode: stock" before the first switch
~/.local/bin/gpupv-ctl avc444                    # run it from SSH: the RDP connection drops for a few seconds
~/.local/bin/gpupv-ctl status
```

What happens (details in [`deploy/DEPLOY.md`](../deploy/DEPLOY.md)):

- `install.sh` copies a content-hashed snapshot to `~/.local/lib/gpupv/<version>/` and switches the
  `current`/`previous` symlinks. It restarts nothing and is idempotent.
- `gpupv-ctl <mode>` checks prerequisites **before** changing anything (exit 3 = nothing
  changed), writes `~/.config/gpupv/encoder.conf` and the drop-in
  `~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf` atomically,
  restarts **only** `gnome-remote-desktop-headless.service`, runs a health check (stable main
  PID, port 3389 owned by the unit, an unauthenticated RDP negotiation probe) and restores the
  previous configuration if it fails.
- The drop-in arms `gpupv-auto-rollback.service`: a custom daemon that fails to start 4 times
  (start limit) is replaced by the stock daemon automatically.
- The desktop session (GNOME Shell and your apps) is never restarted.
- The kit does not edit `~/.bashrc`. Over SSH, call the tool by its full path
  (`~/.local/bin/gpupv-ctl status`), which always works. Optionally, put `~/.local/bin` on `PATH`
  for non-interactive SSH by adding a line to `~/.bashrc` *above* its "If not running
  interactively" return (the reference machine did this by hand; see `deploy/DEPLOY.md` §4).

Modes: `avc444` (hardware AVC444v2, recommended), `avc420` (hardware AVC420), `software` (x264,
no GPU), `rollback` (stock daemon). Full CLI reference: [Rollback](rollback.md#gpupv-ctl-reference).

Check with a real client: connect, work a little, then `gpupv-ctl status` should show
`Encoder in use: hardware AVC444v2 via helper pid N`. On the Windows host, Task Manager's GPU
*Video Encode* graph should move (see [Linux guest setup](linux-guest-setup.md#4-verify)).

## 10. Optional: GPU-rendered desktop

```bash
guest/desktop-gpu/install-desktop-gpu.sh
sudo reboot    # when convenient; afterwards connect over RDP, not on the VM console
```

Installed but **not yet activated by a reboot on the reference machine**. See
[Linux guest setup, section 6](linux-guest-setup.md#6-optional-gnome-desktop-rendering-on-the-gpu-user-level).

## Portability limits

Be aware of these before relying on the deployment:

- **The snapshot is not fully self-contained.** gnome-remote-desktop compiles its data and shader
  directory (`GRD_DATA_DIR`) into the binary as an absolute path inside the build prefix and has
  no run-time override. `deploy/install.sh` therefore creates that path as a symlink to the
  snapshot when it does not exist. Keep the build prefix path stable, or rebuild.
- The daemon's RUNPATH points into the build sysroot (unused at run time: all libraries resolve
  from `/usr/lib`, which `install.sh` checks with `ldd`).
- Machine-specific values live only in `helper-ns.conf` (`AMD_SO_DIR`, `DRIVER_STORE_DIR`), which
  you write for your guest.
- The bubblewrap helper wrapper relies on Ubuntu's stock `bwrap-userns-restrict` AppArmor
  profile; plain `unshare` is denied under the systemd user manager on Ubuntu 26.04.
- Validated only on Ubuntu 26.04.1, GNOME 50, gnome-remote-desktop 50.2, Mesa 26.0.8 and one
  host. Other versions need the patches rebased and everything re-validated.
- A clean install on a second machine has not been done yet.

## Uninstall

See [Rollback](rollback.md): `gpupv-ctl rollback` returns the RDP service to stock;
`gpupv-rollback` removes the desktop switch; `host/Restore-GpuPvVm.ps1` restores the VM settings.
