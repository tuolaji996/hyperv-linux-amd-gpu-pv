# Troubleshooting AMD GPU-PV, Mesa D3D12 and hardware RDP encoding in Hyper-V Linux VMs

Symptoms, real error messages and fixes for Hyper-V GPU partitioning with an AMD Radeon in an
Ubuntu guest: `dxgkrnl` and `/dev/dxg`, Mesa D3D12 OpenGL, VA-API encode entrypoints, and
GNOME Remote Desktop with the hardware AVC420/AVC444v2 encoder helper.

Only causes that are known from the reference machine, from [mirage-gpupv](https://github.com/Speedstu/mirage-gpupv)'s
documentation or from the code are listed. If your problem is not here, run
`guest/verify/verify-gpupv.sh` and `guest/provision/collect-report.sh`, and open an issue with
their output (remove host names and addresses first).

First aid for a broken remote desktop: [Black screen or no connection after connecting](#black-screen-or-no-connection-after-connecting).

## Contents

Host
- [Get-VMHostPartitionableGpu returns nothing](#get-vmhostpartitionablegpu-returns-nothing)
- [Set-VMGpuPartitionAdapter fails / StrictMode .Count error](#set-vmgpupartitionadapter-fails--strictmode-count-error)
- [Copied DriverStore path is mangled (\u0206 ...)](#copied-driverstore-path-is-mangled-u0206-)
- [Driver update broke the guest](#driver-update-broke-the-guest)

Guest drivers
- [/dev/dxg: No such file or directory](#devdxg-no-such-file-or-directory)
- [memcpy: detected field-spanning write (dxgkrnl)](#memcpy-detected-field-spanning-write-dxgkrnl)
- [glxinfo or eglinfo shows llvmpipe instead of D3D12](#glxinfo-or-eglinfo-shows-llvmpipe-instead-of-d3d12)
- [vainfo shows only VAEntrypointVLD, no VAEntrypointEncSlice](#vainfo-shows-only-vaentrypointvld-no-vaentrypointencslice)
- [vainfo: no d3d12 VA driver](#vainfo-no-d3d12-va-driver)
- [libEGL warning: failed to open /dev/dri/card1: Permission denied](#libegl-warning-failed-to-open-devdricard1-permission-denied)
- [QueryAdapterInfo / dxgkio ... Ioctl failed: -22 in the kernel log](#queryadapterinfo--dxgkio--ioctl-failed--22-in-the-kernel-log)

Desktop and remote desktop
- [GNOME Shell does not start or present with GALLIUM_DRIVER=d3d12](#gnome-shell-does-not-start-or-present-with-gallium_driverd3d12)
- [gnome-remote-desktop crashes with SIGSEGV](#gnome-remote-desktop-crashes-with-sigsegv)
- [Black screen or no connection after connecting](#black-screen-or-no-connection-after-connecting)
- [gpupv-ctl status shows "x264 software FALLBACK"](#gpupv-ctl-status-shows-x264-software-fallback)
- ["Hardware AVC helper (pid N) failed during encoding ... Next helper in 10 s"](#hardware-avc-helper-pid-n-failed-during-encoding--next-helper-in-10-s)
- ["Hardware encoding disabled for this session"](#hardware-encoding-disabled-for-this-session)
- [apparmor="DENIED" profile="unprivileged_userns" comm="unshare"](#apparmordenied-profileunprivileged_userns-communshare)
- [gpupv-ctl exits with code 3, 4, 5, 6 or 7](#gpupv-ctl-exits-with-code-3-4-5-6-or-7)
- [systemctl --user over SSH: Failed to connect to bus](#systemctl---user-over-ssh-failed-to-connect-to-bus)
- [The helper's open file descriptors keep growing](#the-helpers-open-file-descriptors-keep-growing)

---

## Get-VMHostPartitionableGpu returns nothing

The host does not offer any GPU for partitioning.

- Hyper-V not enabled, or Windows not restarted after enabling it: `Test-GpuPvHost.ps1` shows
  the feature state and whether a hypervisor is running.
- An outdated or generic (Microsoft Basic Display Adapter) driver: install the current AMD
  driver and restart (Mirage gives the same advice).
- The GPU or driver does not support GPU-PV. Only the RX 6900 XT (this project) and RX 9060 XT
  (Mirage) are known to work; see [Compatibility](compatibility.md).
- On older Windows 10 builds the cmdlet is called `Get-VMPartitionableGpu`.

## Set-VMGpuPartitionAdapter fails / StrictMode .Count error

**Symptom:** running Mirage's `host/mirage.ps1` stopped with a PowerShell error about the
`Count` property, before any `Set-VMGpuPartitionAdapter` call. Windows PowerShell 5.1 reports
this kind of error as *"The property 'Count' cannot be found on this object. Verify that the
property exists."* (`PropertyNotFoundStrict`).

**Cause:** the script runs under `Set-StrictMode -Version Latest`. When a pipeline returns
exactly one object, PowerShell does not return an array but the object itself. Under strict mode
in Windows PowerShell 5.1, reading `.Count` on such a single object can throw, and `[0]` on a
single string returns its first character instead of the string. The host owner hit this
during the Mirage installation on the reference host; the exact message and line were not kept.
Reading Mirage's script (commit `6276c41`), the one place where the `@()` wraps only the
pipeline input instead of the whole pipeline is:

```powershell
$openGlPaths = @($openGlName) | Where-Object { $_ -and (Test-Path $_) }
if ($openGlPaths.Count -eq 0) {
```

With one valid `OpenGLDriverName` (the normal case), `$openGlPaths` is a single string.

**Fix:** wrap the whole pipeline in `@(...)`, so the result is always an array:

```powershell
$openGlPaths = @(@($openGlName) | Where-Object { $_ -and (Test-Path $_) })
```

The scripts in [`host/`](../host/) use this pattern everywhere a result is counted or indexed
(`@(Get-VMHostPartitionableGpu)`, `@(Get-VMGpuPartitionAdapter ...)`, ...). If you hit the error
in Mirage itself, apply the one-line fix above or run the script in PowerShell 7, and consider
reporting it upstream.

Other `Set-VMGpuPartitionAdapter` / `Add-VMGpuPartitionAdapter` failures: the VM must be off,
must be Generation 2, and the instance path must be one printed by `Get-VMHostPartitionableGpu`.

## Copied DriverStore path is mangled (\u0206 ...)

A DriverStore folder name such as `u0206089.inf_amd64_<hash>` contains `\u0206` when written as a
Windows path. Some tools and scripting languages read `\u0206` as a Unicode escape and turn the
path into garbage. Do not paste full DriverStore paths into such tools; change into the folder
with a wildcard (`cd C:\Windows\System32\DriverStore\FileRepository\*0206089*`) or use
`host/Copy-GpuPvDrivers.ps1`, which never handles the name as text.

## Driver update broke the guest

A Windows AMD driver update installs a new DriverStore package with a new folder name. The guest
still has the old `amdxc64.so` (and `libamdenc64.so`) under the old name, and Mesa fails or
falls back to `llvmpipe`. Shut the guest down, run `host/Copy-GpuPvDrivers.ps1` again, install the
new payload in the guest (`guest/provision/install.sh`), and update `DRIVER_STORE_DIR` and the
files in `AMD_SO_DIR` for the encoder helper. Do not mix files from different driver folders.

## /dev/dxg: No such file or directory

```bash
lsmod | grep dxgkrnl
modinfo dxgkrnl | grep -E 'filename|version|vermagic'
dkms status
```

- Module not built for the running kernel (e.g. after a kernel update): `dkms status` shows it
  missing for `$(uname -r)`; rebuild with `sudo dkms autoinstall` or re-run
  `guest/provision/install.sh`.
- Module built but not loaded: `sudo modprobe dxgkrnl`. If it was just rebuilt and the old one is
  busy, reboot the guest once (Mirage's installer says so).
- The VM has no GPU partition adapter: on the host, `Get-VMGpuPartitionAdapter -VMName <name>`.

## memcpy: detected field-spanning write (dxgkrnl)

Kernel warning from `dxgvmb_send_wait_sync_object_gpu` on newer kernels. Mirage's installer
patches the DKMS source (`guest/provision/dxgkrnl-fortify.patch`) and rebuilds; check that the
patched module is loaded (`modinfo dxgkrnl`, `dmesg | grep field-spanning`), and reboot if the old
module could not be unloaded.

## glxinfo or eglinfo shows llvmpipe instead of D3D12

- `GALLIUM_DRIVER=d3d12` not set for that command. Mesa does not select d3d12 by itself here:
  on the reference guest `eglinfo -B -p surfaceless` without it reports `llvmpipe`. Test with
  `GALLIUM_DRIVER=d3d12 eglinfo -B -p surfaceless`.
- `/dev/dxg` missing, see above.
- The Microsoft libraries or `amdxc64.so` missing or in the wrong folder (it must mirror the host
  DriverStore folder name, see [Linux guest setup](linux-guest-setup.md#what-the-guest-needs)).
  Mirage's author found `amdxc64.so` to be the file most easily missed.
- After a host driver update: see [Driver update broke the guest](#driver-update-broke-the-guest).

Do not fix this by exporting `GALLIUM_DRIVER=d3d12` for the whole session; see
[GNOME Shell does not start or present](#gnome-shell-does-not-start-or-present-with-gallium_driverd3d12).

## vainfo shows only VAEntrypointVLD, no VAEntrypointEncSlice

VA-API through Mesa d3d12 is decode-only because AMD's encoder library is not in the driver
folder. Put `libamdenc64.so` from the **same** host driver folder next to `amdxc64.so`
(system-wide), or keep both in a private folder and let the helper bind-mount it
(user-level, as on the reference machine). Check either layout with
`guest/verify/verify-gpupv.sh [--amd-so-dir DIR]`; it must report `vaapi_encode=yes`. On the
reference guest the same `vainfo`-equivalent query lists `EncSlice` for H.264 and HEVC only with
the library present.

## vainfo: no d3d12 VA driver

`libva` cannot open `d3d12_drv_video.so`. On Ubuntu 26.04 it comes from the package
`mesa-libgallium` (`dpkg -S d3d12_drv_video.so`); select it explicitly with
`LIBVA_DRIVER_NAME=d3d12` and give `vainfo` the render node
(`--display drm --device /dev/dri/renderD128`).

## libEGL warning: failed to open /dev/dri/card1: Permission denied

Printed by `eglinfo`/the smoke test on the reference guest while D3D12 rendering works:
`card1` is the `vgem` card node, which only the `video` group may open. Harmless as long as the
renderer is D3D12. What matters is read/write access to `/dev/dxg` and the render node
(`renderD128`), which the verify script checks.

## QueryAdapterInfo / dxgkio ... Ioctl failed: -22 in the kernel log

Mirage's author observed `dxgkio_query_adapter_info: Ioctl failed: -22` (and `-2`) in a working
guest and in native WSL alike. Not a root cause by itself; check the renderer string instead.

## GNOME Shell does not start or present with GALLIUM_DRIVER=d3d12

Seen on the reference machine when `GALLIUM_DRIVER=d3d12` was set for the whole session in
`~/.config/environment.d/`: `gbm_surface_lock_front_buffer failed` on `hyperv_drm`, GNOME Shell
could not present frames, gnome-remote-desktop crashed with SIGSEGV, and Zink failed to select a
Vulkan device. Fix: remove the variable from `environment.d` / `/etc/environment` and reboot. To
render the headless desktop on the GPU, use the scoped switch in
[`guest/desktop-gpu/`](../guest/desktop-gpu/), which never applies to a console (`hyperv_drm`)
session. Background: [Linux guest setup, section 5](linux-guest-setup.md#5-why-gallium_driverd3d12-must-not-be-set-globally).

## gnome-remote-desktop crashes with SIGSEGV

`/var/crash/_usr_libexec_gnome-remote-desktop-daemon.*.crash` or `journalctl --user -u
gnome-remote-desktop-headless.service` shows the daemon dying with signal 11. The known cause on
GPU-PV guests is the daemon inheriting `GALLIUM_DRIVER=d3d12`. Check its environment:

```bash
systemctl --user show gnome-remote-desktop-headless.service -p Environment
systemctl --user show-environment | grep -E 'GALLIUM|LIBVA|GSK_RENDERER|MESA_LOADER'
ls ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/   # 50-no-d3d12.conf must be there
```

Restore `50-no-d3d12.conf` from [`guest/desktop-gpu/systemd/`](../guest/desktop-gpu/systemd/)
and remove any global `GALLIUM_DRIVER` setting. If the crashing daemon is the custom one,
`gpupv-ctl rollback` returns to stock (the auto-rollback does this by itself after 4 failed starts).

## Black screen or no connection after connecting

Log in with SSH and run, from mildest to safest:

```bash
~/.local/bin/gpupv-ctl status
~/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444v2
~/.local/bin/gpupv-ctl software    # x264, no GPU involved
~/.local/bin/gpupv-ctl rollback    # stock daemon, always safe
```

Reconnect the client after each. If `gpupv-ctl` is gone: [Rollback, last resort](rollback.md#last-resort-plain-systemd).
Then look at `gpupv-ctl logs -n 100` for the helper messages below. Also check that you are not
logged in on the VM console as the same user: that ends the headless session.

## AVC444v2 client shows stale or smeared regions

Record the client version and try `gpupv-ctl avc444 --ref-scheme 0` on the
isolated test target. Scheme 0 uses a single prediction chain. Scheme 2, the
default, keeps a separate long-term auxiliary reference. Check the running
scheme and codec with `gpupv-ctl status`. Use `gpupv-ctl avc444` for scheme 2.

The [isolated FreeRDP comparison](../benchmarks/validation/reference-schemes.md)
measured 3.493 Mbit/s for scheme 0 and 3.383 Mbit/s for scheme 2 on the same
1080p workload. At 1440p the one-pixel pattern measured 37.2/38.2 dB Cb/Cr with
scheme 0 and 38.5/39.0 dB with scheme 2. Native-client compatibility is pending.

In the published 10 Hz text-counter experiment, the stream used 5.61 Mbit/s
with scheme 0 and 0.14 Mbit/s with scheme 2. The settled text and one-pixel
chroma measurements in that run were the same. Results depend on content and
client capabilities. See the [reference-scheme experiments](../benchmarks/engineering/ltr-reference-schemes/T4.md).

## gpupv-ctl status shows "x264 software FALLBACK"

The configured mode is a hardware mode, but the current RDP session is being encoded with x264.
The client keeps working; this is the fallback doing its job. `Last encoder event` and
`gpupv-ctl logs` show why (one of the two messages below). A new session (reconnect) tries the
hardware helper again. Persistent fallbacks: run `guest/verify/verify-gpupv.sh --amd-so-dir <dir>`
and check `vaapi_encode=yes`.

## "Hardware AVC helper (pid N) failed during encoding ... Next helper in 10 s"

Real example from the reference machine's journal:

```text
[RDP] Hardware AVC helper (pid N) failed during encoding after 1075 pictures (connection lost, main view), failure 1/5. Next helper in 10 s
```

The helper process ended, hung past the watchdog or returned invalid output. The daemon encodes
with x264 in the meantime and starts a new helper after a back-off; the session continues. Up to
5 failures per session are retried; after that hardware encoding is disabled for the session.
Occasional single failures are expected (the AMD/Mesa encode path rarely hangs on a GPU fence;
see [Known limitations](known-limitations.md)). Frequent failures: check `gpupv-ctl logs` for the
reason in parentheses.

## "Hardware encoding disabled for this session"

Printed when the helper failed 5 times in one session, when it reports the resolution or format
as unsupported, or when it is incompatible with the daemon (protocol mismatch). Normally a helper that reaches
its recycle threshold (default 100,000 pictures) is replaced by a fresh one; only if replacement
helpers already failed is the old one retired with "Retiring hardware AVC helper ... at its recycle
threshold: hardware encoding is disabled for this session". The session
continues with x264. Reconnect to start a new session; if it repeats, use `gpupv-ctl avc420` or
`software` and report the log lines.

## apparmor="DENIED" profile="unprivileged_userns" comm="unshare"

Ubuntu 26.04 restricts unprivileged user namespaces (`kernel.apparmor_restrict_unprivileged_userns=1`).
The namespace wrapper `helper-ns.sh` (`unshare -Urm`) is therefore denied under the systemd user
manager, i.e. where the RDP daemon runs, even if it works in your terminal. Use
`helper-bwrap.sh` (bubblewrap is allowed by Ubuntu's stock `bwrap-userns-restrict` profile);
`gpupv-ctl` prefers it automatically. The optional AppArmor profile in `deploy/apparmor/` (needs
root) is only for `helper-ns.sh`.

## gpupv-ctl exits with code 3, 4, 5, 6 or 7

| Code | Meaning | What to do |
|---|---|---|
| 3 | prerequisites failed, nothing changed | read the message: snapshot, helper, AMD library, `/dev/dxg`, render node, or no wrapper works under systemd |
| 4 | another switch is running (lock) | wait and retry |
| 5 | switch failed, previous configuration restored | `gpupv-ctl logs -n 100` |
| 6 | previous configuration also failed, stock daemon running | `gpupv-ctl logs -n 100`; the desktop is reachable through the stock daemon |
| 7 | service down | `systemctl --user status gnome-remote-desktop-headless.service`, then `gpupv-ctl rollback` |

(1 = usage error, 2 = no user manager reachable.)

## systemctl --user over SSH: Failed to connect to bus

In a non-login SSH command the user bus address may be missing. Prefix with
`XDG_RUNTIME_DIR=/run/user/$(id -u)`. `gpupv-ctl` sets this itself.

## The helper's open file descriptors keep growing

Expected: the Mesa/AMD encode path leaks about one eventfd per encoded picture. The daemon
replaces the helper with a fresh one at 100,000 pictures (default recycle threshold in the patches). `gpupv-ctl status` shows the current count. Not fixed
upstream; see [Known limitations](known-limitations.md).

## Windows keeps prompting for the RDP password

RC2 and later send a [plain logon notification](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdpbcgr/3061e2df-ae7c-41fe-8743-650a9cb70365)
after a successful credential-based connection to the headless desktop.
It carries no password. Authentication, Windows storage policy, Kerberos,
remote login and handover are unchanged.

1. Rebuild and deploy the daemon. Updating the checkout alone leaves the running service unchanged.
2. On a trusted Windows PC, use the same destination and username for both attempts.
   Enable **Remember my credentials**, sign in and wait for the desktop.
3. Disconnect without signing out and open the same connection again.
   The reference mstsc client reconnected without a second password prompt.
4. Check the server log for `Sent plain logon notification`. If Windows still prompts,
   check the matching entry in Windows Credential Manager and your organization's
   [credential delegation policy](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-credssp).
   Keep passwords out of connection files and bug reports.

## RDP audio is silent on the client

While playing sound in the guest, run `ms-settings:apps-volume` on Windows.
Check the output device and app volume for **Remote Desktop Connection**.
An unmuted app set to 0% was silent even with an active audio meter.

In mstsc select **Local Resources → Remote audio → Settings → Play on this computer**.
For microphone input, also select **Record from this computer**, allow redirection
and reconnect. Check for `grd_remote_audio_source` in `wpctl status -n`.

Verify that the RDP sink and capture stream
are active and unmuted in the guest. Compare the advertised codec, chosen
codec and client wave confirmations while playing a test tone. Follow the
[isolated audio procedure](validation/rdp-audio.md) to compare mstsc and FreeRDP
against both daemon builds.
