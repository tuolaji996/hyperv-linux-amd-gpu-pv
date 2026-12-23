# AMD GPU-PV for Hyper-V Linux VMs

Use an AMD Radeon GPU inside a regular Hyper-V Linux VM. This project combines Hyper-V GPU partitioning, Mesa D3D12, OpenGL, VA-API video encoding, and GNOME Remote Desktop.

The reference setup provides:

- OpenGL 4.6 acceleration in an Ubuntu guest
- AMD H.264 hardware encoding for GNOME Remote Desktop
- AVC420 and AVC444v2 RDP modes
- x264 software fallback when the hardware encoder is unavailable
- automatic helper recovery and rollback to the stock RDP service
- optional GPU rendering for the headless GNOME desktop
- optional clipboard fixes for text, images, HTML, and Unicode

**Status: v1.0.0-rc.2.** This is a technical preview, not a universal installer. The complete setup was demonstrated on one reference machine. Other GPUs, host versions, guests, and workloads are untested. See the [compatibility notes](docs/compatibility.md) before you begin.

[English](README.md) · [简体中文](README.zh-CN.md)

**On main, native RDP audio is enabled by default.** Existing installations need a rebuild
and deployment. Use `--no-native-audio` to keep upstream playback behavior. The
[RC2 release](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/releases/tag/v1.0.0-rc.2)
still needs `--native-audio`. Both builds notify Windows after headless sign-in
so saved credentials can be reused when policy permits.
[Silent playback? Check the Windows mixer.](docs/troubleshooting.md#rdp-audio-is-silent-on-the-client)

## Install with an AI assistant

Copy this prompt into a coding assistant with terminal access. It can work on either
machine and guide you through the other. [Read the installation steps](docs/AI-INSTALL.md).

```text
Install or upgrade AMD GPU-PV on my Hyper-V Ubuntu VM. Use main from
https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv and follow docs/AI-INSTALL.md
at the same commit. Run the steps you can, starting with read-only checks.
Confirm the VM and show rollback steps. Ask before privileged changes or downtime.
Keep native RDP audio enabled. Let me enter secrets locally. Verify GPU, encoding,
saved sign-in, playback and microphone separately. Report anything untested.
```

## Start here

| Question | Answer |
|---|---|
| Does this use a normal Hyper-V VM? | Yes. The guest is a Generation 2 Ubuntu VM, not WSL2. |
| Is this PCIe passthrough? | No. GPU-PV partitions the GPU, so Windows can keep using it. |
| Is consumer hardware officially supported by Microsoft or AMD? | No. This is a community configuration on consumer hardware. |
| What hardware was verified? | Windows 11 with an AMD Radeon RX 6900 XT and Ubuntu 26.04.1 LTS. |
| Can I use the host scripts safely? | They are experimental and have not yet been run on a real Windows host. Use `-WhatIf` first and read the host guide. |
| Can I use the guided installer? | It explains each step and supports a dry run, but it has not yet been run end to end on a fresh VM. The manual procedure is the validated reference. |

If you need a supported enterprise GPU partitioning deployment, use [Microsoft's documented hardware and operating systems](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning) instead. This project does not provide SR-IOV isolation, live migration, high availability, or vendor support.

## What the project does

The project has three independent parts:

1. **Guest GPU-PV.** The guest loads `dxgkrnl`, Mesa D3D12, and user-mode libraries copied from your own Windows installation. Applications can use the partitioned AMD GPU for OpenGL and VA-API.
2. **Remote desktop encoding.** A patched GNOME Remote Desktop sends frames to a separate VA-API encoder helper. The helper uses the AMD encoder through Mesa D3D12 and falls back to x264 if it fails.
3. **Optional desktop and clipboard improvements.** A scoped systemd configuration can render the headless GNOME Shell through D3D12. A separate patch series improves clipboard interoperability with Windows RDP clients.

Desktop rendering and RDP hardware encoding are independent. You can use either one without enabling the other.

## Verified reference machine

| Component | Reference value |
|---|---|
| CPU | AMD Ryzen 9 5900XT, 16 cores / 32 threads |
| GPU | AMD Radeon RX 6900 XT, 16 GB |
| Host | Windows 11, AMD driver 32.0.21045.29003 |
| VM | Hyper-V Generation 2, 8 vCPU, about 29 GB RAM |
| Guest | Ubuntu 26.04.1 LTS, kernel 7.0.0-44-generic |
| Graphics | Mesa 26.0.8 D3D12, OpenGL 4.6, renderer `D3D12 (AMD Radeon RX 6900 XT)` |
| Remote desktop | GNOME Remote Desktop 50.2, headless session |
| Encoding | AMD H.264 through Mesa D3D12 VA-API, tested with AVC420 and AVC444v2 |

The host and guest build numbers are reported separately and should not be treated as interchangeable. See [compatibility.md](docs/compatibility.md) for the complete matrix and reporting template.

## How it works

```mermaid
flowchart LR
  subgraph Host["Windows host"]
    G["AMD Radeon GPU"]
  end
  subgraph VM["Ubuntu Hyper-V VM"]
    S["GNOME Shell"] -->|"PipeWire frames"| D["GNOME Remote Desktop"]
    D -->|"shared-memory NV12 frames"| H["Encoder helper"]
    H -->|"VA-API"| M["Mesa D3D12"] --> X["/dev/dxg"]
    H -->|"H.264 AVC420 / AVC444v2"| D
    D -.->|"timeout or crash"| F["x264 fallback"]
  end
  X <-->|"GPU-PV over VMBus"| G
  D -->|"RDP"| C["RDP client"]
```

The encoder path is intentionally separate from GNOME Remote Desktop. It uses CPU-accessible shared-memory frames rather than a zero-copy GPU path. This avoids the GPU interop that is unreliable in a GPU-PV guest and lets the daemon contain a driver or helper failure.

## Before you start

You need:

- a Windows host with Hyper-V and a partitionable AMD GPU
- an Ubuntu Generation 2 guest
- administrator access to Windows
- `sudo` access in the guest
- a way to copy the host's WSL and AMD driver files into the guest
- a working GNOME headless session with `gnome-remote-desktop-headless.service`

The project does not distribute Microsoft or AMD driver files. You must copy those files from your own Windows installation. Do not commit or share them.

Read these pages in order:

1. [Compatibility](docs/compatibility.md)
2. [Windows host setup](docs/windows-host-setup.md)
3. [Linux guest setup](docs/linux-guest-setup.md)
4. [Installation and deployment](docs/installation.md)
5. [Troubleshooting](docs/troubleshooting.md)

## Quick start

The commands below describe the supported workflow. Read the linked guides before running them.

### 1. Prepare the Windows host

In an elevated PowerShell, enable the required Windows features and check whether Hyper-V exposes a partitionable GPU:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
# Restart Windows, then run:
Get-VMHostPartitionableGpu | Format-List *
```

Replace `Your VM` with the exact VM name. Run the host check, then preview GPU changes with the VM shut down.

```powershell
.\host\Test-GpuPvHost.ps1 -VMName "Your VM"
.\host\Set-GpuPvVm.ps1 -VMName "Your VM" -WhatIf
```

The host scripts are experimental. The manual sequence in [windows-host-setup.md](docs/windows-host-setup.md) is the reference procedure.

### 2. Provision the Linux guest

Copy the staged `wsl` directory from the host to `~/gpupv-payload/wsl` in the guest, then run the guest provisioning script as root:

```bash
sudo bash guest/provision/install.sh ~/gpupv-payload/wsl
```

Verify the GPU-PV device, OpenGL, and VA-API:

```bash
guest/verify/verify-gpupv.sh
GALLIUM_DRIVER=d3d12 glxinfo -B
LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 vainfo
```

The expected OpenGL renderer contains `D3D12 (AMD Radeon ...)`. `llvmpipe` means that command is using software rendering. For H.264 encoding, `vainfo` must report an `EncSlice` entrypoint. The AMD `libamdenc64.so` file must be present beside `amdxc64.so`.

Do not set `GALLIUM_DRIVER=d3d12` globally in `/etc/environment` or your desktop session. The guest guide explains the safe, scoped configuration.

### 3. Set up headless GNOME RDP

Configure a headless GNOME session and connect once with the stock daemon before deploying the patches. The exact commands depend on your certificate and credentials. Follow [section 7 of the Linux guest guide](docs/linux-guest-setup.md#7-gnome-headless-remote-login-needed-before-the-rdp-deployment).

### 4. Choose an installation path

#### Guided path

The guided installer shows each phase and supports a read-only dry run:

```bash
git clone https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv.git
cd hyperv-linux-amd-gpu-pv
./setup.sh --dry-run
./setup.sh
```

Run it as the desktop user, without `sudo`. The script calls `sudo` only for the phases that need root. It does not change SSH, firewall rules, network configuration, RDP credentials, or certificates.

The guided installer is an experimental release candidate. If it stops or a phase fails, read the printed message and re-run it after fixing the reported problem. The manual steps in [installation.md](docs/installation.md) remain the validated reference.

#### Manual path

The manual workflow is:

1. Build GNOME Remote Desktop 50.2 with `scripts/build-grd.sh`.
2. Build the encoder helper with `scripts/build-helper.sh`.
3. Deploy both builds with `deploy/install.sh`.
4. Select a mode with `gpupv-ctl`.

The complete commands, prerequisites, upgrade procedure, and rollback behaviour are in [installation.md](docs/installation.md).

### 5. Select an encoder mode

```bash
~/.local/bin/gpupv-ctl status
~/.local/bin/gpupv-ctl avc444   # recommended when the client supports AVC444
~/.local/bin/gpupv-ctl avc420   # lower colour fidelity, lower resource use
~/.local/bin/gpupv-ctl software # x264, no GPU encoder
~/.local/bin/gpupv-ctl rollback  # return to the stock daemon
```

`status` reports the configured mode and the encoder that is actually in use. Connect with an RDP client to port 3389. Clients that do not negotiate AVC444 use AVC420 or another supported mode.

### 6. Recover if a mode fails

Use SSH or another shell into the guest and switch modes:

```bash
~/.local/bin/gpupv-ctl avc420
~/.local/bin/gpupv-ctl software
~/.local/bin/gpupv-ctl rollback
```

`rollback` removes the project drop-in and starts the distribution's stock daemon. If `gpupv-ctl` is unavailable, the emergency systemd commands are in [troubleshooting.md](docs/troubleshooting.md).

## Encoder modes

| Mode | Command | When to use it |
|---|---|---|
| Hardware AVC444v2 | `gpupv-ctl avc444` | Best colour detail for text and UI when the client supports AVC444 |
| Hardware AVC420 | `gpupv-ctl avc420` | Lower colour detail and lower resource use |
| Software x264 | `gpupv-ctl software` | Hardware encoding is unavailable or you are diagnosing a GPU issue |
| Stock daemon | `gpupv-ctl rollback` | You want to return to the distribution's unmodified service |

AVC444v2 carries two H.264-compatible 4:2:0 views, a main view and an auxiliary view. It is not native 4:4:4 hardware encoding. The client recombines the views to preserve colour detail.

## Results on the reference machine

The benchmark used Chrome scrolling and a small animation, with three interleaved runs on an 8-vCPU guest. The FreeRDP client decoded in software on the same VM.

| Encoder | Resolution | Encoder CPU (cores) | Average FPS / 1% low | Encode latency median / P99 (ms) | Bandwidth (Mbit/s) |
|---|---:|---:|---:|---:|---:|
| RFX, stock | 1080p | 1.39 | 50.4 / 23.8 | n/a | 81.5 |
| x264 AVC444v2 | 1080p | 1.34 | 51.0 / 20.5 | 5.9 / 15.9 | 7.3 |
| Hardware AVC420 | 1080p | 0.41 | 50.7 / 31.6 | 13.6 / 21.6 | 3.7 |
| Hardware AVC444v2 | 1080p | 0.55 | 47.6 / 25.8 | 14.2 / 26.5 | 3.4 |
| RFX, stock | 1440p | 1.38 | 27.3 / 14.1 | n/a | 71.3 |
| x264 AVC444v2 | 1440p | 1.33 | 25.8 / 10.9 | 10.3 / 29.2 | 9.3 |
| Hardware AVC420 | 1440p | 0.41 | 28.4 / 16.9 | 22.4 / 33.1 | 4.6 |
| Hardware AVC444v2 | 1440p | 0.63 | 28.9 / 18.0 | 22.3 / 34.0 | 4.7 |

On this workload, hardware AVC444v2 used about 60% less encoder CPU at 1080p and 54% less at 1440p than stock RFX. It also used about 96% and 93% less bandwidth. These results are specific to the reference machine and workload. They do not predict performance on other systems.

See [benchmarks.md](docs/benchmarks.md) for the methodology, caveats, raw data, and charts.

## Reliability and recovery

The deployed build was tested with:

- a 31-minute AVC444v2 soak with 36,569 hardware pictures and no helper failures, timeouts, or fallbacks
- a 0.5-second watchdog for a frozen encoder helper
- x264 fallback after a helper crash, without dropping the RDP session
- automatic helper recycling to limit the Mesa 26.0.x eventfd leak
- automatic rollback to the stock service after a provoked crash loop

Mesa 26.0.x has an eventfd leak in this path and can rarely hang on a GPU fence. The helper contains both problems operationally. The upstream leak fix is in Mesa 26.1.0 and a related fence-wait fix landed in Mesa 26.1.8. Ubuntu's 26.0.8 package does not include those fixes. See [stability.md](docs/stability.md).

## Clipboard patches

The clipboard series is independent of the encoder series. It addresses Unicode text, image transfer, PNG and alpha handling, HTML or rich text, timeouts, blocking writes, and a double-free issue in GNOME Remote Desktop 50.2.

The updated series also offers CF_DIBV5 and synthesizes PNG on the Linux side for DIB-only client copies.

The original scripted-client matrix passed 62 of 68 cases with the patches, compared with 35 of 56 for the stock build. The remaining failures also occur with stock. Native `mstsc` and macOS Windows App validation is still outstanding. Details are in [clipboard.md](docs/clipboard.md).

## Useful commands

| Command | Purpose |
|---|---|
| `gpupv-ctl status` | Show the selected mode, active encoder, service state, clients, helper health, and recent failures |
| `gpupv-ctl avc444` / `avc420` / `software` | Switch modes with prerequisite checks, health checks, and automatic restoration on failure |
| `gpupv-ctl rollback` | Remove the project configuration and run the stock service |
| `gpupv-ctl logs [-n N] [-f] [-a]` | Show relevant journal lines and action history |
| `gpupv-ctl test-rollback` | Advanced test that deliberately interrupts RDP to verify automatic rollback |
| `gpupv-ctl install-units` | Advanced command to install or repair the auto-rollback unit |

The full command reference and exit codes are in [installation.md](docs/installation.md) and [rollback.md](docs/rollback.md).

For a decoder compatibility test, `gpupv-ctl avc444 --ref-scheme 0` selects a single-reference chain. See [the scheme guide](docs/troubleshooting.md#avc444v2-client-shows-stale-or-smeared-regions).

Native clients can use the [visual and clipboard validation guides](docs/validation/native-clients.md).

## Regression tests

Run `tests/run.sh ci` for GPU-free checks. The GPU tier checks settled image
quality, helper recovery and recycling, and a timed soak in isolated RDP sessions.
The [test guide](tests/README.md) lists the dependencies and every tier.

## Known limitations

The reference FreeRDP tests confirmed 4K hardware AVC420 and two-monitor hardware AVC444v2. At 4K the AVC444v2 helper fell back to x264. See the [display results](benchmarks/validation/display/README.md).

- Only the RX 6900 XT reference setup has been demonstrated end to end.
- The host and guided installer scripts are experimental release candidates.
- The project is not a universal installer.
- The encoder path is not zero-copy.
- AVC444v2 is two 4:2:0 views, not native 4:4:4 encoding.
- Hardware encode latency is higher than x264 in the reference benchmark.
- 4K, multi-monitor, multiple GPU VMs, other Radeon models, NVIDIA, Intel, and other host or guest versions are untested.
- The helper isolation improves resilience. It is not a security boundary.
- Native `mstsc` and macOS Windows App visual validation is incomplete.

See [known-limitations.md](docs/known-limitations.md) for the complete list.

## FAQ

### Does this require WSL2?

No. The guest is a regular Hyper-V VM. WSL components on the host can provide the D3D12 runtime libraries that the guest needs, but the Linux system does not run under WSL2.

### Is this GPU passthrough?

No. GPU-PV gives the VM a partition of the GPU while the host keeps using the device. DDA passes the entire PCIe device to one VM.

### Which GPUs are supported?

The only demonstrated GPU is the AMD Radeon RX 6900 XT. Other GPUs are untested. The encoder path also requires AMD's `libamdenc64.so`.

### Can I use the desktop GPU switch without hardware RDP encoding?

Yes. The scoped GNOME Shell configuration and the RDP encoder are separate. The desktop switch is installed with `guest/desktop-gpu/install-desktop-gpu.sh` and takes effect when the headless session starts again. See [the guest guide](docs/linux-guest-setup.md#6-optional-gnome-desktop-rendering-on-the-gpu-user-level).

### What happens when the encoder hangs?

The watchdog kills the helper after about 0.5 seconds. The current picture is re-encoded with x264, the RDP session remains connected, and a new helper is attempted after a back-off period.

### Can I use only the clipboard fixes?

Yes. The clipboard patches can be built and tested independently of the hardware encoder path.

## Contributions and prior art

GPU-PV, `dxgkrnl`, Mesa D3D12, VA-API, AVC444, and long-term reference coding all predate this repository. The project focuses on integrating those components on consumer AMD hardware in a regular Hyper-V Linux VM and documenting the deployment, recovery, and measurements.

The project builds on Mirage, `staralt/dxgkrnl-dkms`, the Microsoft WSL2 Linux kernel, GNOME Remote Desktop, Mesa, Mutter, PipeWire, FreeRDP, x264, FFmpeg, and related work. The complete attribution and licence details are in [NOTICE](NOTICE) and [docs/prior-art.md](docs/prior-art.md).

Compatibility reports, including failures, are especially useful. See [CONTRIBUTING.md](CONTRIBUTING.md). Use [GitHub Discussions](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/discussions) for setup questions and help requests. Use issues for bugs and compatibility reports. For security matters, see [SECURITY.md](SECURITY.md).

## Roadmap

The v1.1 plan focuses on wider validation, native clipboard testing, more GPUs and drivers, 4K and multi-monitor testing, end-to-end latency measurements, fewer copies, and a more portable installation. See [ROADMAP.md](ROADMAP.md) and [CHANGELOG.md](CHANGELOG.md).

## License

This repository uses multiple licenses. [MITNC-1.0](LICENSE) covers independent
project work and excludes Anthropic and the parties defined in section 2.
The GNOME patches, encoder and associated build and deployment files remain
**GPL-2.0-or-later**. Mirage-derived files remain **GPL-2.0-only**.
See [NOTICE](NOTICE) for the path-by-path scope and [LICENSES/](LICENSES/)
for the GPL texts. Previous releases retain their original terms.

Please [avoid Claude when contributing](CONTRIBUTING.md#request-to-contributors).
This request is voluntary. MITNC section 2(c) preserves independent users'
choice of tools. No additional restriction applies to the GPL components.
Proprietary AMD and Microsoft drivers are excluded from the repository.
