# Linux guest setup: dxgkrnl, /dev/dxg, Mesa D3D12 OpenGL and VA-API on an Ubuntu Hyper-V VM

How to provision an Ubuntu Generation 2 Hyper-V VM for AMD Radeon GPU-PV (Hyper-V GPU
partitioning): build `dxgkrnl` with DKMS, install the Microsoft D3D12 and AMD user-mode
libraries from your own host, and verify OpenGL 4.6 and VA-API hardware encoding through Mesa
D3D12.

This is step 2 of 3. Before: [Windows host setup](windows-host-setup.md). After:
[Installation](installation.md) (RDP deployment).

The guest driver procedure comes from [mirage-gpupv](https://github.com/Speedstu/mirage-gpupv)
("Mirage", GPL-2.0-only). [`guest/provision/`](../guest/provision/) contains Mirage's guest
scripts unchanged apart from their headers. Mirage builds `dxgkrnl` with
[staralt/dxgkrnl-dkms](https://github.com/staralt/dxgkrnl-dkms), pinned to commit
`02565c968e19af86d84fe074d9fba8f059af65a2`.

## Contents

- [Three privilege tiers](#three-privilege-tiers)
- [Reference guest](#reference-guest)
- [What the guest needs](#what-the-guest-needs)
- [1. Kernel, dxgkrnl and DKMS (root)](#1-kernel-dxgkrnl-and-dkms-root)
- [2. Install the payload (root)](#2-install-the-payload-root)
- [3. The encoder library libamdenc64.so](#3-the-encoder-library-libamdenc64so)
- [4. Verify](#4-verify)
- [5. Why GALLIUM_DRIVER=d3d12 must not be set globally](#5-why-gallium_driverd3d12-must-not-be-set-globally)
- [6. Optional: GNOME desktop rendering on the GPU (user level)](#6-optional-gnome-desktop-rendering-on-the-gpu-user-level)
- [7. GNOME headless remote login (needed before the RDP deployment)](#7-gnome-headless-remote-login-needed-before-the-rdp-deployment)

## Three privilege tiers

| Tier | Where | Who | What | Files |
|---|---|---|---|---|
| 1. Host provisioning | Windows | Administrator | Hyper-V, GPU partition adapter, VM settings, collecting the driver files | [`host/`](../host/), [Windows host setup](windows-host-setup.md) |
| 2. Guest driver provisioning | Linux guest | root (`sudo`) | packages, `dxgkrnl`/`vgem` via DKMS, `/usr/lib/wsl` | [`guest/provision/`](../guest/provision/) (this page) |
| 3. User-level deployment | Linux guest | your normal user, **no sudo** | GPU desktop switch, hardware-encoding RDP daemon, `gpupv-ctl` | [`guest/desktop-gpu/`](../guest/desktop-gpu/), [`deploy/`](../deploy/), [Installation](installation.md) |

Tier 3 never needs root once tiers 1 and 2 are done. Everything in tier 3 can be undone by the
user (see [Rollback](rollback.md)).

## Reference guest

Everything in this table was verified on the reference guest itself.

| Item | Value |
|---|---|
| Distribution | Ubuntu 26.04.1 LTS |
| Kernel | 7.0.0-44-generic |
| dxgkrnl | DKMS `dxgkrnl/6.18-4ee82e228` (staralt), module version 2.0.3, installed in `/lib/modules/<kernel>/updates/dkms/`; Mirage's FORTIFY fix applied |
| vgem | DKMS `vgem/6.18-4ee82e228` (provides `/dev/dri/renderD128`) |
| DKMS | 3.2.2 |
| Mesa | 26.0.8 (`libgl1-mesa-dri 26.0.8-1ubuntu0.3`); VA driver `d3d12_drv_video.so` from package `mesa-libgallium` |
| libva | 2.23 |
| OpenGL | `D3D12 (AMD Radeon RX 6900 XT)`, OpenGL 4.6 core and compatibility profile, OpenGL ES 3.1 |
| VA-API | H.264 (Constrained Baseline, Main, High) and HEVC Main/Main10 `EncSlice` **only with `libamdenc64.so` present**; decode-only (`VLD`) without it |
| vCPU / RAM | 8 / about 29 GB |

## What the guest needs

```text
application (OpenGL / VA-API)
  -> Mesa Gallium d3d12 driver (d3d12_dri.so, d3d12_drv_video.so)    Ubuntu packages
  -> libd3d12.so, libd3d12core.so, libdxcore.so  in /usr/lib/wsl/lib   from your host's WSL
  -> amdxc64.so (+ libamdenc64.so)  in /usr/lib/wsl/drivers/<package>/<subfolder>/   from your host's AMD driver
  -> /dev/dxg  (dxgkrnl kernel module, DKMS)
  -> Hyper-V VMBus -> Windows AMD driver -> Radeon
```

The AMD files must sit in a folder whose name mirrors the host DriverStore path
(`<package>.inf_amd64_<hash>/<subfolder>`), because the host tells the guest where to load the
user-mode driver from. Mirage's author found this by comparing the guest with native WSL (see
Mirage's `docs/internals.md`).

## 1. Kernel, dxgkrnl and DKMS (root)

`dxgkrnl` is the Microsoft GPU-PV kernel driver from the WSL2 kernel tree. Ubuntu's kernel does
not ship it, so it is built as a DKMS module. Mirage's `install.sh` does this for you:

- installs `git dkms build-essential python3 linux-headers-$(uname -r)` and the Mesa EGL/GLES
  development and DRI packages and `mesa-utils` with `apt`;
- clones staralt/dxgkrnl-dkms at the pinned commit and runs its installer, which builds
  `dxgkrnl` and `vgem`;
- applies the FORTIFY fix (`dxgkrnl-fortify.patch`): newer kernels report a
  `memcpy: detected field-spanning write` in `dxgvmb_send_wait_sync_object_gpu`; the patch
  computes the copy destination from the whole VMBus message buffer;
- loads `dxgkrnl` and `vgem` at boot (`/etc/modules-load.d/mirage.conf`).

Kernel compatibility: the reference guest runs 7.0.0-44-generic; Mirage was tested on
6.17.0-1022-azure. DKMS rebuilds the modules for new kernels automatically, but a new kernel can
break the build; check `dkms status` after kernel updates. Secure Boot guests may need the DKMS
signing key enrolled (MOK), which was not needed or tested here.

## 2. Install the payload (root)

Copy the `wsl` folder produced by `host/Copy-GpuPvDrivers.ps1` to `~/gpupv-payload/wsl` in the
guest. Use your home directory, not `/tmp`: `/tmp` is emptied at every reboot, and provisioning may
ask for one. From the Windows host (PowerShell, OpenSSH client; the guest needs `openssh-server`):

```powershell
ssh <user>@<guest> "mkdir -p ~/gpupv-payload"
scp -r "$env:USERPROFILE\gpupv-payload\wsl" <user>@<guest>:gpupv-payload/
```

Create the folder first: if `~/gpupv-payload` does not exist, `scp -r` creates it *as* the copied
`wsl` folder and the files end up one level too high. The remote path `gpupv-payload/` is relative to
your home directory in the guest, so the result is `~/gpupv-payload/wsl/lib` and
`~/gpupv-payload/wsl/drivers`. Then, in the guest:

```bash
sudo bash guest/provision/install.sh ~/gpupv-payload/wsl
```

Always pass the payload path: without an argument the unchanged Mirage script falls back to its own
default `/tmp/mirage/wsl`. `setup.sh` passes it for you (it looks in `~/gpupv-payload/wsl` first).

What it does (Mirage behaviour): copies `wsl/lib/*` to `/usr/lib/wsl/lib`, `wsl/drivers/*` to
`/usr/lib/wsl/drivers`, adds the `libD3D12Core.so` symlink and `/etc/ld.so.conf.d/mirage-wsl.conf`,
runs `ldconfig`, builds and loads the modules. It needs network access (apt, git).

If it ends with `/dev/dxg is still missing`, reboot the guest once and continue with
[Verify](#4-verify). The script exits 1 in that case as for any other error (it is Mirage's file,
kept unchanged), so `setup.sh` checks the state itself after a failed run: when the `dxgkrnl` module
is installed (`modinfo dxgkrnl` succeeds) but `/dev/dxg` is absent, or `/var/run/reboot-required`
exists, it tells you to reboot and re-run it.

Mirage's script ends by suggesting `/tmp/mirage/verify.sh`; in this repository the equivalents are
`guest/verify/verify-gpupv.sh` (full check) and `guest/provision/verify.sh` (pixel smoke test).

> On the reference machine the guest was provisioned by Mirage's own host script, which runs the
> same `install.sh`. Running `guest/provision/install.sh` from this repository on a fresh guest
> has not been repeated.

## 3. The encoder library libamdenc64.so

OpenGL needs only `amdxc64.so`. **Hardware video encoding needs `libamdenc64.so` in the same
folder.** Without it the Mesa d3d12 VA-API driver reports decode entrypoints only, which is
exactly what we saw first on the reference guest; Mirage's default payload copies only
`amdxc64.so`.

Two ways to provide it:

| Layout | How | Status |
|---|---|---|
| **User-level (reference machine)** | Keep `amdxc64.so` + `libamdenc64.so` in a private folder, e.g. `$HOME/amd-driver-so`. The encoder helper runs under bubblewrap, which bind-mounts that folder over the driver folder for the helper process only (`encoder/helper/helper-bwrap.sh`, configured by `helper-ns.conf`). No root, nothing system-wide changes. | Verified (this is what runs on the reference machine) |
| System-wide | `Copy-GpuPvDrivers.ps1` stages `libamdenc64.so` next to `amdxc64.so`, so `install.sh` installs both to `/usr/lib/wsl/drivers/...`. Every VA-API user on the guest then sees the encode entrypoints. | Expected to be equivalent (the driver only looks at the folder content), **not exercised** on the reference machine |

The two files must come from the same host driver folder. After a host driver update, refresh both.

## 4. Verify

All of these are read-only and run as your normal user.

**One script for everything:**

```bash
guest/verify/verify-gpupv.sh                                   # system-wide layout
guest/verify/verify-gpupv.sh --amd-so-dir "$HOME/amd-driver-so" # user-level encoder layout
```

It checks the modules, DKMS, `/dev/dxg`, render-node access, the libraries, OpenGL (surfaceless
EGL, no window) and the VA-API entrypoints, and ends with a machine-readable line, e.g. on the
reference guest:

```text
RESULT gpupv-verify pass=12 warn=0 fail=0 opengl=yes vaapi_encode=yes status=ok
```

Exit code 0 means no required check failed. Mirage's pixel-readback smoke test is also available:
`bash guest/provision/verify.sh` (needs a C compiler; prints `PIXEL=64,128,191,255 GLERR=0x0`
and `[mirage] PASS` when GPU commands really complete).

**The individual checks, by hand:**

```bash
ls -l /dev/dxg                       # crw-rw-rw- ... 10, 263 ... /dev/dxg
lsmod | grep -E '^(dxgkrnl|vgem)'
dkms status
ls -l /usr/lib/wsl/lib/ /usr/lib/wsl/drivers/*/*/
ls -l /dev/dri/                      # renderD128 is the vgem node
getfacl /dev/dri/renderD128          # your user needs rw (ACL from your login session, or the render group)
```

OpenGL (variable set for this one command only):

```bash
GALLIUM_DRIVER=d3d12 eglinfo -B -p surfaceless | grep -E 'renderer|version'
GALLIUM_DRIVER=d3d12 glxinfo -B      # needs a running desktop session ($DISPLAY)
```

Expected on the reference guest: `OpenGL core profile renderer: D3D12 (AMD Radeon RX 6900 XT)`
and `4.6 (Core Profile) Mesa 26.0.8-1ubuntu0.3`. `llvmpipe` means software rendering: GPU-PV is
not in use.

VA-API (install the `vainfo` package if you want the tool; the verify script has a built-in
fallback):

```bash
LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 vainfo --display drm --device /dev/dri/renderD128
```

Look for `VAProfileH264High : VAEntrypointEncSlice`. Only `VAEntrypointVLD` means decode-only:
`libamdenc64.so` is missing from the driver folder. With the user-level layout, run the same
command inside the helper's namespace:

```bash
D=$(dirname /usr/lib/wsl/drivers/*/*/amdxc64.so)
bwrap --dev-bind / / --bind "$HOME/amd-driver-so" "$D" -- \
  env LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 vainfo --display drm --device /dev/dri/renderD128
```

**Host side, "Video Encode" in Task Manager:** on the Windows host open *Task Manager >
Performance > GPU*. Set one of the small graphs to *Video Encode*. While an RDP client is
connected to the guest with a hardware mode (`gpupv-ctl avc444` or `avc420`) and the screen
changes, that graph should show activity; with `software` or `rollback` it should not. This
check is not possible from inside the guest. It was not recorded on the reference machine;
there, hardware encoding was confirmed from the guest side (`gpupv-ctl status`: "Encoder in use:
hardware AVC444v2 via helper") and by the benchmark logs.

## 5. Why GALLIUM_DRIVER=d3d12 must not be set globally

Mesa does not pick the d3d12 driver by itself here, so it has to be selected with
`GALLIUM_DRIVER=d3d12`. It is tempting to put that into `~/.config/environment.d/`,
`/etc/environment` or a profile file for the whole session. **Do not.** On the reference machine
this was tried through `~/.config/environment.d/` and caused (from the host owner's record and the
system's crash reports):

- `gbm_surface_lock_front_buffer failed` on `hyperv_drm`: GNOME Shell could not present
  finished frames on the VM's console display;
- `gnome-remote-desktop-daemon --headless` crashing repeatedly with SIGSEGV (a crash report for
  it exists from the minute the setting was active);
- Mesa's Zink driver failing to select a Vulkan physical device.

Removing the global variable and rebooting restored normal operation while GPU-PV stayed usable.
Our understanding of why (not root-caused in detail): the console display (`hyperv_drm`) is a
separate, display-only device; D3D12 renders on the GPU partition but cannot present on that
display, and gnome-remote-desktop's own graphics initialisation does not work with the d3d12
driver. Without the variable, Mesa on the reference guest picks `llvmpipe` (software).

What to do instead:

- **Single programs:** `GALLIUM_DRIVER=d3d12 <program>`, or export it in your interactive shell
  profile so that programs started from a terminal use the GPU (the reference user does this in
  `~/.bashrc`; it does not reach systemd services or the desktop session).
- **The whole headless desktop:** the scoped switch in [section 6](#6-optional-gnome-desktop-rendering-on-the-gpu-user-level),
  which applies the variable only to GNOME Shell in the headless session and explicitly keeps it
  away from gnome-remote-desktop (`50-no-d3d12.conf`).
- **The encoder helper** gets the variables from the RDP daemon for its own process only.

## 6. Optional: GNOME desktop rendering on the GPU (user level)

[`guest/desktop-gpu/`](../guest/desktop-gpu/) makes GNOME Shell in the **headless** session (and
the apps it starts) render through Mesa D3D12:

| File | Installed to | Role |
|---|---|---|
| `gpupv-shell-env` | `~/.local/bin/` | runs before each Shell start; writes `GALLIUM_DRIVER=d3d12` to `$XDG_RUNTIME_DIR/gpupv-shell.env` only if: no kill switch, no console (seat) session, `/dev/dxg` and the libraries present, fewer than 3 starts in 3 minutes, and a live `eglinfo` probe reports D3D12. Otherwise the file stays empty: CPU rendering. |
| `systemd/org.gnome.Shell@.service.d/50-gpupv.conf` | `~/.config/systemd/user/...` | runs the probe (`ExecStartPre=-`, failures ignored) and loads the file (`EnvironmentFile=-`) |
| `systemd/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf` | `~/.config/systemd/user/...` | `UnsetEnvironment=GALLIUM_DRIVER GSK_RENDERER LIBVA_DRIVER_NAME MESA_LOADER_DRIVER_OVERRIDE` for the RDP daemon. Keep it even if you do not use the switch. |
| `gpupv-rollback` | `~/.local/bin/` | removes the switch |

```bash
guest/desktop-gpu/install-desktop-gpu.sh --dry-run
guest/desktop-gpu/install-desktop-gpu.sh
```

It restarts nothing; the switch takes effect at the next start of the headless session, normally
the next reboot. Afterwards, connect over RDP (do not log in on the VM console, which also forces
CPU rendering) and check `cat "$XDG_RUNTIME_DIR/gpupv-shell.env"` and
`journalctl --user -b | grep 'gpupv:'`.

> **Status:** on the reference machine these files are **installed but not yet activated**: the
> machine has not been rebooted since. GPU-rendered GNOME Shell with hardware encoding was tested
> only in isolated test sessions (see [benchmarks](benchmarks.md)). Kill switch:
> `mkdir -p ~/.config/gpupv && touch ~/.config/gpupv/disabled`. Removal: `~/.local/bin/gpupv-rollback`.
> Both take effect at the next session start. The repository's `gpupv-rollback` keeps
> `50-no-d3d12.conf`; earlier copies deleted it. If you installed an earlier copy, re-install from this
> repository before using it (see [Rollback](rollback.md#remove-the-gpu-desktop-switch)).

## 7. GNOME headless remote login (needed before the RDP deployment)

Everything in [Installation](installation.md) from step 9 on changes one systemd **user** unit:
`gnome-remote-desktop-headless.service`, the RDP daemon of a *headless* GNOME session of your user.
Set that up and connect to it once with the stock daemon before deploying anything.

Ubuntu 26.04 offers two different remote-login setups. Commands below were checked against the
installed `grdctl --help` (GNOME Remote Desktop 50.2):

| Setup | How it is enabled | RDP daemon | Used by this project? |
|---|---|---|---|
| System "Remote Login" (log in at a GDM screen over RDP) | Settings > System > Remote Desktop > Remote Login, or `sudo grdctl --system rdp enable`, `sudo grdctl --system rdp set-credentials`, check with `sudo grdctl --system status` | system unit `gnome-remote-desktop.service` | **No.** `gpupv-ctl` does not touch this daemon. On the reference machine it is disabled. |
| Headless session of one user | a headless GNOME session started at boot + `grdctl --headless ...` | user unit `gnome-remote-desktop-headless.service` | **Yes.** This is what the reference machine runs and what `gpupv-ctl` switches. |

How the reference machine is set up (host names, user names, addresses and credentials omitted):

1. **Free port 3389 from the system daemon** (only if you had enabled Remote Login before):

   ```bash
   sudo grdctl --system rdp disable
   sudo systemctl disable --now gnome-remote-desktop.service
   ```

2. **Start a headless GNOME session for your user at boot** (root, unit from the `gdm3` package):

   ```bash
   sudo systemctl enable --now gnome-headless-session@<user>.service
   ```

   On the reference machine the stock unit (`DynamicUser=true`) kept losing its system-bus
   connection ("The connection is closed"). Only if you see that, add a drop-in with
   `sudo systemctl edit gnome-headless-session@.service`:

   ```ini
   [Unit]
   StartLimitIntervalSec=0

   [Service]
   DynamicUser=no
   User=gdm
   RestartSec=1
   ```

3. **Configure the headless RDP daemon** as your normal user (no sudo). It needs a TLS certificate
   and key; the reference machine keeps them in `~/.local/share/gnome-remote-desktop/` as
   `rdp-headless.crt` / `rdp-headless.key`:

   ```bash
   grdctl --headless rdp set-tls-cert ~/.local/share/gnome-remote-desktop/rdp-headless.crt
   grdctl --headless rdp set-tls-key  ~/.local/share/gnome-remote-desktop/rdp-headless.key
   grdctl --headless rdp set-credentials        # asks for user name and password
   grdctl --headless rdp disable-port-negotiation
   grdctl --headless rdp enable
   systemctl --user enable --now gnome-remote-desktop-headless.service
   grdctl --headless status                     # without --show-credentials
   ```

   `set-credentials` without arguments prompts for both values, which keeps the password out of
   your shell history. To create a self-signed certificate:
   `openssl req -new -newkey rsa:4096 -days 720 -nodes -x509 -subj "/CN=$(hostname)" -keyout ~/.local/share/gnome-remote-desktop/rdp-headless.key -out ~/.local/share/gnome-remote-desktop/rdp-headless.crt`.
   Keep the certificate stable: on the reference machine, a newly generated certificate made a
   Windows client that had trusted the old one fail (error 0x907) until the previous certificate was
   restored.

4. **Connect once** with an RDP client to `<guest-ip>:3389` and check that you get your desktop.
   Do not log in as the same user on the VM console as well: one GNOME session per user, and a
   console login ends the headless session.

`setup.sh` checks that `gnome-remote-desktop-headless.service` exists and stops before the deploy
phase if it does not. It never reads or changes RDP credentials, certificates or the system daemon.
