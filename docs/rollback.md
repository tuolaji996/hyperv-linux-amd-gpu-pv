# Rollback and emergency recovery: GNOME Remote Desktop hardware encoding, GPU desktop, Hyper-V GPU-PV

How to undo every part of the AMD GPU-PV / hardware-encoded GNOME Remote Desktop setup on a
Hyper-V Ubuntu VM: switch the RDP encoder back to AVC420, software x264 or the stock daemon with
`gpupv-ctl`, recover without `gpupv-ctl`, remove the GPU desktop switch, revert to the
encoder-only build without the clipboard patches, and remove the GPU partition from the VM.

## Contents

- [Emergency: no RDP picture or no connection](#emergency-no-rdp-picture-or-no-connection)
- [gpupv-ctl reference](#gpupv-ctl-reference)
- [What has been exercised on the reference machine](#what-has-been-exercised-on-the-reference-machine)
- [Last resort: plain systemd](#last-resort-plain-systemd)
- [Revert to the encoder-only build (without the clipboard patches)](#revert-to-the-encoder-only-build-without-the-clipboard-patches)
- [Remove the GPU desktop switch](#remove-the-gpu-desktop-switch)
- [Remove the snapshots and gpupv-ctl completely](#remove-the-snapshots-and-gpupv-ctl-completely)
- [Guest drivers (root)](#guest-drivers-root)
- [Hyper-V VM settings (host)](#hyper-v-vm-settings-host)

## Emergency: no RDP picture or no connection

Log in to the VM with SSH (or on the VM console, see the note below) and run, from mildest to
safest:

```bash
~/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444v2
~/.local/bin/gpupv-ctl software    # patched daemon, software x264, no GPU involved
~/.local/bin/gpupv-ctl rollback    # the original stock daemon (RFX); needs nothing from the snapshot
```

Each command restarts only `gnome-remote-desktop-headless.service`; reconnect the RDP client
afterwards. Your desktop session and apps keep running. `rollback` works even when the custom
daemon crash-loops or `~/.local/lib/gpupv` has been deleted.

Note: logging in on the VM console as the same user ends the headless session (one session per
user), and the GPU desktop switch then chooses CPU rendering. Prefer SSH.

If the custom daemon keeps failing to start, you do not need to act at all: after 4 failed starts
`gpupv-auto-rollback.service` starts the stock daemon by itself.

## gpupv-ctl reference

Installed by `deploy/install.sh` to `~/.local/bin/gpupv-ctl`; source in
[`deploy/gpupv-ctl`](../deploy/gpupv-ctl). Output of `gpupv-ctl --help` (home directory shown as
`$HOME`):

```text
gpupv-ctl 1.0 - encoder mode control for gnome-remote-desktop-headless.service (RDP, port 3389)

USAGE
  gpupv-ctl <command> [options]

COMMANDS
  status              Configured mode AND the encoder actually in use, service state, uptime, restarts,
                      port, clients, helper pid/RSS/fds, daemon RSS/CPU, 24 h failure/fallback/recycle
                      counts, snapshot, last auto-rollback.
  avc444 [--ref-scheme 0|2]
                      Custom daemon + hardware AVC444v2 helper. Default: scheme 2.
  avc420              Custom daemon + hardware AVC420 helper (no AVC444).
  software            Custom daemon, x264 software encoding, no helper (does not need the GPU).
  rollback            Remove the gpupv drop-in and restart the STOCK daemon (RFX). Needs nothing from
                      the snapshot; works when the custom daemon crash-loops or ~/.local/lib/gpupv is gone.
  logs [-n N] [-f] [-a]
                      Relevant journal lines (encoder/helper/fallback/recycle/errors) and the history log.
                      -n N lines (default 50), -f/--follow, -a/--all (unfiltered).
  help, -h, --help    This text.
  Advanced: test-rollback (provoke a crash loop to prove the auto-rollback; custom mode only),
            install-units (re)install gpupv-auto-rollback.service.
  Mode switches accept --force (restart even if the mode is already active).

WHAT A MODE SWITCH DOES
  1. takes an exclusive lock (a second concurrent switch exits with code 4, nothing changed)
  2. checks prerequisites BEFORE changing anything (snapshot, helper, AMD libs, /dev/dxg, render node,
     helper wrapper tested under systemd --user, i.e. where the daemon runs; helper-bwrap.sh is
     preferred, helper-ns.sh only if it works there)
  3. saves the previous configuration, writes ~/.config/gpupv/encoder.conf and the drop-in
     $HOME/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf atomically, daemon-reload
  4. restarts ONLY gnome-remote-desktop-headless.service. Connected RDP clients are disconnected for a few seconds and must
     reconnect; the desktop session (gnome-shell, apps) is never touched.
  5. health check: active and stable 10s with unchanged main PID, port listening and owned by the
     unit, an unauthenticated RDP X.224/TLS negotiation probe (no credentials sent), no fatal journal lines
  6. on failure: restores the previous configuration (also "stock"), restarts, re-checks, reports loudly.
  Exit codes: 0 ok, 1 usage, 2 no user manager, 3 prerequisites failed (nothing changed), 4 busy (lock),
              5 switch failed / previous restored, 6 previous also failed / stock running, 7 service down.

SELF-HEALING
  The drop-in adds ExecStartPre= (preflight), ExecStartPost= (port check), StartLimitBurst=4 in
  1200s and OnFailure=gpupv-auto-rollback.service: a crash-looping custom daemon ends with the stock
  service running, also after a reboot with nobody logged in.

EXAMPLES
  gpupv-ctl status
  gpupv-ctl avc444
  gpupv-ctl logs -n 100
  gpupv-ctl logs -f
  ssh <user>@<vm> ~/.local/bin/gpupv-ctl status

EMERGENCY RECOVERY OVER SSH
  Black screen / no connection with the hardware encoder? Log in with SSH and run one of:
    $HOME/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444
    $HOME/.local/bin/gpupv-ctl software    # custom daemon, software x264 (no GPU involved)
    $HOME/.local/bin/gpupv-ctl rollback    # back to the original stock service (always safe)
  If gpupv-ctl itself is gone or broken (last resort, plain systemd):
    rm ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf && systemctl --user daemon-reload && systemctl --user restart gnome-remote-desktop-headless.service
  If systemctl --user complains about the bus over SSH, prefix: XDG_RUNTIME_DIR=/run/user/$(id -u)
  (gpupv-ctl sets this itself). Never delete 50-no-d3d12.conf in that directory.

FILES
  $HOME/.config/gpupv/encoder.conf   mode + derived environment
  $HOME/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf
  $HOME/.config/systemd/user/gpupv-auto-rollback.service
  $HOME/.local/lib/gpupv/{current,previous,<version>}   snapshots (install.sh)
  $HOME/.local/state/gpupv/history.log   history of every action
```

Notes:

- **Configured vs actual encoder.** `status` shows both the mode written in `encoder.conf` and
  the encoder really in use for the connected client (e.g. `hardware AVC444v2 via helper pid N`,
  or `x264 software FALLBACK` after a helper failure). A temporary fallback to x264 for one
  session is expected behaviour, not a reason to roll back; the next session retries hardware.
- `status` also shows helper RSS and open fds (the fd count grows by about one per picture
  because of a Mesa/AMD eventfd leak; the helper is recycled every 100,000 pictures), service
  uptime and restart count, the snapshot, 24 h counters and the last auto-rollback.
- **`test-rollback`** deliberately provokes a crash loop to prove the auto-rollback. It
  **interrupts RDP** for about 15 s and ends on the stock daemon. Only in a custom mode.
- **`install-units`** re-installs `gpupv-auto-rollback.service`.
- **`--force`** restarts even if the requested mode is already active.
- **Locking:** a second concurrent switch exits with code 4 and changes nothing.
- **Atomic config:** `encoder.conf` and the drop-in are written atomically; the previous
  configuration is saved and restored on a failed health check (exit 5) or, if that fails too,
  the stock daemon is started (exit 6).
- Unrelated drop-ins in the same directory, in particular `50-no-d3d12.conf`, are never touched.
- Over SSH it sets `XDG_RUNTIME_DIR` and the user bus address itself.

## What has been exercised on the reference machine

From `~/.local/state/gpupv/history.log` on the reference machine and the deployment record
([`deploy/DEPLOY.md`](../deploy/DEPLOY.md)):

- all four modes (`avc444`, `avc420`, `software`, `rollback`) switched on the live service;
- manual `rollback` to the stock daemon;
- `test-rollback`: crash loop provoked at 03:17:09, auto-rollback triggered and the stock daemon
  running at 03:17:23 (about 14 s);
- a concurrent switch rejected with exit code 4;
- non-interactive use validated with `env -i` (no session variables). **A real SSH login session
  was not tested.**
- The plain-systemd last resort and the inline fallback of the auto-rollback unit were tested on
  isolated test units, not on the live unit.

## Last resort: plain systemd

If `gpupv-ctl` itself is missing or broken:

```bash
rm ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf
systemctl --user daemon-reload
systemctl --user restart gnome-remote-desktop-headless.service
```

Over SSH, if `systemctl --user` cannot reach the bus, prefix the commands with
`XDG_RUNTIME_DIR=/run/user/$(id -u)`. **Never delete `50-no-d3d12.conf`** in that directory: it
keeps the Mesa D3D12 selection away from the RDP daemon, which crashes with it.

## Revert to the encoder-only build (without the clipboard patches)

The clipboard fixes are a separate patch series ([`patches/clipboard/`](../patches/clipboard/))
on top of the encoder series, so they can be removed independently.

From an installed snapshot (fast): list the snapshots, activate the encoder-only one, re-apply the
mode:

```bash
deploy/install.sh --list
deploy/install.sh --activate <encoder-only version>
~/.local/bin/gpupv-ctl avc444
```

On the reference machine the encoder-only snapshot is `20261129-031518-g6f7b478` (currently
`previous`) and the running encoder + clipboard snapshot is `20261129-032201-ge515c8a`. The
encoder-only snapshot ran on the live service before the clipboard build was deployed; switching
back with `--activate` was not separately exercised on the live service.

From source: build gnome-remote-desktop with only the `patches/gnome-remote-desktop/` series (do
not apply `patches/clipboard/`), then `deploy/install.sh <build dir> <helper dir>` and
`gpupv-ctl <mode>`.

## Remove the GPU desktop switch

```bash
~/.local/bin/gpupv-rollback          # or: guest/desktop-gpu/install-desktop-gpu.sh --uninstall
```

Takes effect at the next desktop session start (reboot). It never removes `50-no-d3d12.conf`:
that override belongs to the remote desktop service, not to the desktop switch, and the
hardware-encoding deployment relies on it. (A regression test,
`tests/desktop-gpu/rollback-keeps-no-d3d12.sh`, checks this.)

Temporary disable, keeping the files: `mkdir -p ~/.config/gpupv && touch ~/.config/gpupv/disabled`,
then reboot. `gpupv-shell-env` also falls back to CPU rendering by itself when its probe fails,
on a console session, or after 3 Shell starts within 3 minutes.

> **If you installed an earlier copy, re-install from this repository before using it.** Earlier
> copies of `gpupv-rollback` (including the one first installed on the reference machine) also delete
> `50-no-d3d12.conf`, which exposes the RDP daemon to `GALLIUM_DRIVER=d3d12` while a GPU-rendered
> session is still running. The repository version never removes it. Re-install with `guest/desktop-gpu/install-desktop-gpu.sh`, or check first:
> `grep -n 'rm .*no-d3d12' ~/.local/bin/gpupv-rollback` must print nothing.

## Remove the snapshots and gpupv-ctl completely

First `gpupv-ctl rollback` (the service is then stock and the drop-in is gone). Then, if you want
to remove everything the kit created (list in [`deploy/DEPLOY.md`](../deploy/DEPLOY.md), section 4):

```bash
systemctl --user disable gpupv-auto-rollback.service 2>/dev/null
rm -f ~/.config/systemd/user/gpupv-auto-rollback.service ~/.local/bin/gpupv-ctl
rm -rf ~/.local/lib/gpupv ~/.config/gpupv/encoder.conf ~/.local/state/gpupv
systemctl --user daemon-reload
```

The kit also inserted two `PATH` lines into `~/.bashrc`; the original is saved as
`~/.local/state/gpupv/bashrc.before-gpupv` (copy it back before deleting `~/.local/state/gpupv`
if you want the exact original). Your `helper-ns.conf` and `$HOME/amd-driver-so` are yours to
delete.

## Guest drivers (root)

To remove GPU-PV from the guest (this also disables OpenGL acceleration):

```bash
sudo rm /etc/modules-load.d/mirage.conf /etc/ld.so.conf.d/mirage-wsl.conf
sudo ldconfig
dkms status                                   # note the dxgkrnl/vgem versions
sudo dkms remove dxgkrnl/<version> --all
sudo dkms remove vgem/<version> --all
sudo rm -rf /usr/lib/wsl                      # removes your copies of the proprietary libraries
sudo reboot
```

This reverses what `guest/provision/install.sh` installs; it was not run on the reference
machine. The apt packages it installed are left in place.

## Hyper-V VM settings (host)

Shut the VM down cleanly, then in an elevated PowerShell:

```powershell
.\host\Restore-GpuPvVm.ps1 -BackupPath "<path printed by Set-GpuPvVm.ps1>" -WhatIf
.\host\Restore-GpuPvVm.ps1 -BackupPath "<path printed by Set-GpuPvVm.ps1>"
# or only remove the GPU partition:
Remove-VMGpuPartitionAdapter -VMName "Ubuntu-GPU"
```

`Restore-GpuPvVm.ps1` is experimental and has not yet been run on a real Windows host (see
[Windows host setup](windows-host-setup.md)).
If the VM was configured with Mirage, there is no backup: remove the adapter as above and set
`GuestControlledCacheTypes`, MMIO and checkpoint settings back by hand with `Set-VM` if you need
the previous values.
