# AMD GPU-PV Acceleration for Hyper-V Linux Virtual Workstations

**Enterprise-style GPU acceleration. Consumer-grade hardware.**

AMD Radeon GPU-PV for Hyper-V Linux VMs with OpenGL 4.6, resilient hardware AVC444v2 RDP encoding,
automatic recovery, and enhanced clipboard support. Hyper-V GPU partitioning in a regular Ubuntu VM (not
WSL2), Mesa D3D12 and VA-API, with hardware H.264 (AVC420 and AVC444v2) for GNOME Remote Desktop.

**Status: v1.0.0-rc.1 — release candidate / technical preview.** Demonstrated end to end on one reference
machine; not yet a universal installer. English | [简体中文](README.zh-CN.md)

---

## Contents

- [What this is](#what-this-is)
- [Consumer hardware vs Microsoft's supported GPU partitioning](#consumer-hardware-vs-microsofts-supported-gpu-partitioning)
- [Verified reference hardware](#verified-reference-hardware)
- [How it works](#how-it-works)
- [Hyper-V GPU partitioning on Ubuntu with an AMD Radeon GPU](#hyper-v-gpu-partitioning-on-ubuntu-with-an-amd-radeon-gpu)
- [Hardware-accelerated remote desktop (GNOME RDP) with AMD encoding](#hardware-accelerated-remote-desktop-gnome-rdp-with-amd-encoding)
- [Benchmarks](#benchmarks)
- [Stability and automatic recovery](#stability-and-automatic-recovery)
- [Fixing GNOME RDP clipboard (copy/paste images, Unicode)](#fixing-gnome-rdp-clipboard-copypaste-images-unicode)
- [gpupv-ctl command reference](#gpupv-ctl-command-reference)
- [Troubleshooting and emergency recovery](#troubleshooting-and-emergency-recovery)
- [Known limitations](#known-limitations)
- [FAQ](#faq)
- [Original contributions](#original-contributions) · [Prior art](#prior-art) · [Acknowledgements](#acknowledgements) · [Roadmap](#roadmap) · [Contributing](#contributing) · [License](#license)

## What this is

An end-to-end GPU-accelerated Linux virtual workstation for **regular Hyper-V VMs** — not just a GPU-PV
tutorial, and not a WSL2 desktop. It combines:

- **AMD GPU-PV in a Hyper-V Gen2 Ubuntu VM** (dxgkrnl + Mesa D3D12 + driver files sourced locally from your
  own Windows host), with **verified OpenGL 4.6 hardware acceleration** on a Radeon RX 6900 XT.
- **GPU-accelerated desktop rendering** for the headless GNOME session, scoped and probing, with its own
  rollback (installed on the reference machine, **not yet active** there until its next reboot).
- **AMD hardware H.264 encoding for GNOME Remote Desktop** through Mesa D3D12 VA-API, in **AVC420 and
  AVC444v2**, with per-view long-term references for AVC444v2.
- **Fault-tolerant encoder management**: a separate encoder process with a 0.5 s watchdog, automatic x264
  fallback without dropping the RDP session, bitstream verification and proactive recycling against a
  driver fd leak.
- **Clipboard fixes** for Windows RDP clients: Unicode text, images (PNG / CF_DIB), HTML, timeouts, stalls.
- **User-level deployment** with health checks, manual and automatic rollback to the stock service.

Desktop GPU rendering and RDP hardware encoding are **independent**: you can use either without the other.

**Who it is for:** owners of consumer Radeon GPUs, Hyper-V users who want a fast Linux desktop VM, Linux
developers and remote-workstation users, homelabs, and people exploring private-cloud/VDI ideas or GPU
virtualisation on hardware they already own.

## Consumer hardware vs Microsoft's supported GPU partitioning

Microsoft documents [GPU partitioning for Hyper-V](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning)
for Windows Server with specific data-centre GPUs (for example the AMD Radeon PRO V710 and supported NVIDIA
server GPUs). Live migration with GPU partitioning additionally needs supported server CPUs (for example AMD
EPYC 7003+ or 4th-gen Intel Xeon SP).

This project shows useful functionality outside that matrix:

| | Microsoft-supported GPU partitioning | This project (demonstrated) |
|---|---|---|
| GPU | listed data-centre GPUs | consumer AMD Radeon RX 6900 XT |
| Host | Windows Server 2025 | Windows 11 (client) |
| Guest | Windows, Ubuntu 18.04–22.04 | Ubuntu 26.04.1, regular Hyper-V Gen2 VM |
| GPU still usable by the host | yes | yes — **no PCIe passthrough (DDA)** |
| Enterprise GPU/CPU required | yes | **no** |
| SR-IOV isolation, live migration, HA, multi-tenancy, vendor support | yes | **no — not claimed** |

WSL components on the host may still be needed, but only as a source of the D3D12 runtime libraries; the
Linux system is a regular Hyper-V VM, not WSL. This is lower-cost workstation functionality, not certified
enterprise infrastructure, and not an official Microsoft or AMD configuration.

## Verified reference hardware

| Component | Reference machine |
|---|---|
| CPU | AMD Ryzen 9 5900XT (16 cores / 32 threads) |
| GPU | AMD Radeon RX 6900 XT 16 GB |
| Host | Windows 11, AMD driver 32.0.21045.29003. OS build **26300 as reported by the host owner**; the guest kernel separately reports **Hyper-V hypervisor build 10.0.26100.10068**. These are different identifiers and are not assumed to be equivalent; the host build could not be confirmed from the guest. |
| VM | Hyper-V Generation 2, 8 vCPU, ~29 GB RAM |
| Guest | Ubuntu 26.04.1 LTS, kernel 7.0.0-44-generic |
| Graphics | Mesa 26.0.8 D3D12: `OpenGL core profile version: 4.6`, renderer `D3D12 (AMD Radeon RX 6900 XT)` |
| Remote desktop | GNOME Remote Desktop 50.2 (headless session), FreeRDP 3.32.2 |
| Hardware encoding | AMD H.264 encoder via Mesa D3D12 VA-API: AVC420 and AVC444v2 at 1080p and 1440p |

Everything else is untested — see [docs/compatibility.md](docs/compatibility.md) and please send
[compatibility reports](CONTRIBUTING.md#compatibility-reports).

## How it works

```mermaid
flowchart LR
  subgraph Host["Windows 11 host"]
    G["AMD Radeon GPU<br/>+ Windows driver"]
  end
  subgraph VM["Ubuntu VM (Hyper-V Gen2)"]
    S["GNOME Shell<br/>(CPU or D3D12 rendered)"] -->|PipeWire frames| D["GNOME Remote Desktop<br/>(patched 50.2)"]
    D -->|"sealed shared memory<br/>NV12 pictures"| H["Encoder helper<br/>grd-vaenc-next"]
    H -->|VA-API| M["Mesa D3D12"] --> X["/dev/dxg (dxgkrnl)"]
    H -->|H.264 AVC420 / AVC444v2| D
    D -.->|"fallback on timeout / crash"| F["x264 (CPU)"]
  end
  X <-->|"GPU-PV over VMBus"| G
  D -->|RDP| C["RDP client<br/>(mstsc, Windows App, FreeRDP)"]
```

GNOME Remote Desktop's native hardware path needs Vulkan/dma-buf interop with the GPU, which a GPU-PV guest
does not provide reliably. This project instead takes CPU-accessible frames, converts damaged regions to NV12
in shared memory, and hands them to a **separate encoder process** that drives the AMD encoder through Mesa
D3D12 VA-API. It is **not zero-copy**, but it needs no GPU interop, so it works for both CPU- and GPU-rendered
desktops, and a driver hang can be contained by killing the helper. Details:
[docs/architecture.md](docs/architecture.md).

## Hyper-V GPU partitioning on Ubuntu with an AMD Radeon GPU

There are three separate privilege levels:

1. **Windows host (administrator):** Hyper-V, the AMD driver, and a GPU partition for the VM.
2. **Linux guest (root, one time):** dxgkrnl, Mesa D3D12, driver files copied from your own host.
3. **RDP deployment (normal user, no sudo):** daemon snapshot, encoder helper, `gpupv-ctl`.

### Windows host prerequisites (PowerShell)

Enable virtualisation (AMD SVM / Intel VT-x) in the firmware. In an **elevated** PowerShell:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
# restart Windows, then check that the GPU can be partitioned:
Get-VMHostPartitionableGpu | Format-List *
```

Which of these features are strictly required and which only serve to obtain the WSL runtime libraries is
explained in [docs/windows-host-setup.md](docs/windows-host-setup.md). The [`host/`](host/) folder contains a
guided wrapper (`Install-GpuPv.ps1`), a read-only host preflight (`Test-GpuPvHost.ps1`), the VM GPU-partition
configuration (`Set-GpuPvVm.ps1`), a driver-file copy helper and a rollback script; their behaviour and safety
checks are documented in the host setup guide. **All host scripts are experimental release candidates and have
not yet been run on a real Windows host** (CI only parses and lints them); the reference VM was configured with
Mirage's host script. The manual steps in the host setup guide describe the same settings and are the
recommended reference, but they too were applied through Mirage's script, not typed step by step.

### Linux guest setup and OpenGL verification

Guest provisioning (dxgkrnl via DKMS, Mesa D3D12, the D3D12 runtime and AMD user-mode driver files from your
own host) builds on [Mirage](https://github.com/Speedstu/mirage-gpupv); see
[docs/linux-guest-setup.md](docs/linux-guest-setup.md) and [`guest/provision/`](guest/provision/).
No proprietary AMD or Microsoft file is distributed by this repository.

Verify OpenGL on the GPU (do **not** set `GALLIUM_DRIVER=d3d12` globally):

```sh
ls -l /dev/dxg
GALLIUM_DRIVER=d3d12 glxinfo -B          # or: GALLIUM_DRIVER=d3d12 eglinfo -B -p surfaceless
# expect: OpenGL renderer string: D3D12 (AMD Radeon ...), OpenGL version 4.6; "llvmpipe" means CPU rendering
GALLIUM_DRIVER=d3d12 LIBVA_DRIVER_NAME=d3d12 vainfo
# expect VAProfileH264... : VAEntrypointEncSlice (needs libamdenc64.so next to amdxc64.so)
```

While encoding, the host's Task Manager shows activity on the GPU's *Video Encode* engine.

## Hardware-accelerated remote desktop (GNOME RDP) with AMD encoding

### Quick start

**Guided path (experimental).** `host/Install-GpuPv.ps1` and `setup.sh` are experimental release candidates:
neither has been run end to end, and the host scripts have not yet been run on a real Windows host. Every step
is shown and needs your Y/N; start with the dry run.

Host (Windows 11 Pro/Enterprise with an AMD Radeon GPU, **elevated** PowerShell in the repository folder):

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\host\Install-GpuPv.ps1
```

Guest (Ubuntu 26.04 with gnome-remote-desktop 50.2, as your normal user, preferably over SSH), after copying
the staged `wsl` folder to `~/gpupv-payload/wsl` as the host installer shows you:

```sh
git clone https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv.git
cd hyperv-linux-amd-gpu-pv
./setup.sh --dry-run     # shows every step and command, changes nothing
./setup.sh               # asks before each step; sudo only for driver provisioning and apt
```

Recovery at any time: `~/.local/bin/gpupv-ctl rollback` (stock RDP service). Remove the user-level parts:
`./setup.sh --uninstall`.

**Manual path (the validated reference).** The steps the guided installers wrap; each component was
validated on the reference machine:

1. Build GNOME Remote Desktop 50.2 with [`patches/gnome-remote-desktop/`](patches/gnome-remote-desktop/)
   (and optionally [`patches/clipboard/`](patches/clipboard/)) using `scripts/build-grd.sh`, and the helper
   in [`encoder/helper/`](encoder/helper/) using `scripts/build-helper.sh`.
2. Install a user-level snapshot with [`deploy/install.sh`](deploy/) (restarts nothing).
3. Switch the live RDP service: `gpupv-ctl avc444`, then `gpupv-ctl status`.

The full procedure, prerequisites and checks are in [docs/installation.md](docs/installation.md).
Compatibility checks before you start: [docs/compatibility.md](docs/compatibility.md).

### Connect

Connect with any RDP client to port 3389 of the VM (mstsc, Windows App, FreeRDP/Remmina). Clients that
support the RDP graphics pipeline with AVC444 get hardware AVC444v2; others negotiate AVC420 or fall back.
`gpupv-ctl status` shows the encoder **actually in use** (for example "hardware AVC444v2 via helper pid N",
or "x264 software FALLBACK").

### AVC444v2 in GNOME Remote Desktop: choosing an encoder

| Mode | Command | Use when |
|---|---|---|
| Hardware AVC444v2 (default, recommended) | `gpupv-ctl avc444` | full-colour text and UI with low CPU and bandwidth |
| Hardware AVC420 | `gpupv-ctl avc420` | lowest CPU; colour detail of 1-pixel features is lost (4:2:0) |
| Software x264 | `gpupv-ctl software` | no GPU involved; patched daemon with CPU encoding |
| Stock | `gpupv-ctl rollback` | the distribution's unmodified daemon (RFX Progressive) |

AVC444v2 sends two H.264-compatible 4:2:0 views (main + auxiliary) in one stream — it is not native 4:4:4
hardware encoding. Each view keeps its own reference (the auxiliary view as a long-term reference), so colour
updates do not cost an IDR-sized picture.

## Benchmarks

Same workload for every encoder (Chrome scrolling + small animation), mean of 3 interleaved runs, 8-vCPU
guest, FreeRDP client decoding in software on the same VM:

| Encoder | Res | Encoder CPU (cores) | FPS avg / 1 % low | Encode latency med / P99 (ms) | Mbit/s | Chroma Cb/Cr (dB) |
|---|---|---|---|---|---|---|
| RFX (stock) | 1080p | 1.39 | 50.4 / 23.8 | n/a | 81.5 | 41.7 / 42.0 |
| x264 AVC444v2 | 1080p | 1.34 | 51.0 / 20.5 | 5.9 / 15.9 | 7.3 | 35.1 / 35.5 |
| HW AVC420 | 1080p | 0.41 | 50.7 / 31.6 | 13.6 / 21.6 | 3.7 | 22.8 / 23.7 |
| HW AVC444v2 | 1080p | 0.55 | 47.6 / 25.8 ¹ | 14.2 / 26.5 | 3.4 | 35.1 / 35.4 |
| RFX (stock) | 1440p | 1.38 | 27.3 / 14.1 | n/a | 71.3 | 41.4 / 41.7 |
| x264 AVC444v2 | 1440p | 1.33 | 25.8 / 10.9 | 10.3 / 29.2 | 9.3 | 34.8 / 35.4 |
| HW AVC420 | 1440p | 0.41 | 28.4 / 16.9 | 22.4 / 33.1 | 4.6 | 22.3 / 23.0 |
| HW AVC444v2 | 1440p | 0.63 | 28.9 / 18.0 | 22.3 / 34.0 | 4.7 | 34.6 / 34.9 |

¹ From a follow-up series (original run 43.9 / 21.2 under CPU contention from another session; matched AVC420
in the follow-up: 48.5 fps, about 2 % apart). See [docs/benchmarks.md](docs/benchmarks.md).

On this workload, hardware AVC444v2 used **60.4 % (1080p) and 54.3 % (1440p) less encoder CPU**² than RFX
and **95.8 % / 93.4 % less bandwidth**; hardware AVC420 used about 70 % less encoder CPU. AVC444v2's colour
quality is close to software AVC444v2 (x264).

² Computed from the rounded table values; the unrounded data in
[`benchmarks/final/summary.csv`](benchmarks/final/summary.csv) gives −60.8 % / −54.1 %.

<p>
<img src="docs/img/chart-encoder-cpu.svg" width="49%" alt="Encoder CPU cores: 1080p RFX 1.39, x264 1.34, HW AVC420 0.41, HW AVC444v2 0.55; 1440p RFX 1.38, x264 1.33, HW AVC420 0.41, HW AVC444v2 0.63">
<img src="docs/img/chart-bandwidth.svg" width="49%" alt="Bandwidth in Mbit/s, log scale: 1080p RFX 81.5, x264 7.3, HW AVC420 3.7, HW AVC444v2 3.4; 1440p RFX 71.3, x264 9.3, HW AVC420 4.6, HW AVC444v2 4.7">
<img src="docs/img/chart-fps.svg" width="49%" alt="FPS average and 1% low: 1080p RFX 50.4/23.8, x264 51.0/20.5, HW AVC420 50.7/31.6, HW AVC444v2 47.6/25.8; 1440p RFX 27.3/14.1, x264 25.8/10.9, HW AVC420 28.4/16.9, HW AVC444v2 28.9/18.0">
<img src="docs/img/chart-chroma-psnr.svg" width="49%" alt="Coloured-text chroma PSNR Cb/Cr in dB: 1080p RFX 41.7/42.0, x264 35.1/35.5, HW AVC420 22.8/23.7, HW AVC444v2 35.1/35.4; 1440p RFX 41.4/41.7, x264 34.8/35.4, HW AVC420 22.3/23.0, HW AVC444v2 34.6/34.9">
</p>

**Read the caveats:** encoder CPU is not total CPU; the client decoded in software on the same VM; encode
latency is server-side only, and the hardware encoder's per-picture latency is **higher** than x264's; RFX
keeps the highest chroma PSNR; results are specific to this workload and machine and make no claim against
other projects. Methodology, raw data and earlier reference-scheme experiments:
[docs/benchmarks.md](docs/benchmarks.md), [`benchmarks/`](benchmarks/).

## Stability and automatic recovery

- **31-minute soak** (AVC444v2, 1080p, production context): 36,569 hardware pictures, **0 helper failures,
  timeouts or fallbacks**, client connected throughout, largest frame gap 139 ms, daemon RSS 258 → 259 MB,
  helper RSS 135 → 137 MB, stable colour quality. (Pictures are not displayed frames; 31 minutes is not proof
  of unlimited uptime.)
- **Faults on the deployed build:** a frozen helper costs one ~540 ms stall, a killed helper 70 ms; the
  session continues on x264 with an IDR and the picture is correct afterwards.
- **Fault campaigns:** about 115 runs on the first helper design and about 70 on the final architecture, plus
  5 regression runs on the deployed build; standalone runs of 70,000 mixed main/aux pictures and 30,000 AVC420
  pictures without hangs or decode errors, and 100,000 pictures with helper replacement.
- **Known driver problems, contained:** Mesa 26.0.x (shipped by Ubuntu 26.04) leaks one eventfd per encoded
  picture (the helper is recycled at 100,000 pictures or half its fd limit) and rarely hangs on a GPU fence
  (0.5 s watchdog). The leak is fixed upstream from Mesa 26.1.0 ([MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)); a possibly related
  fence-wait fix landed in Mesa 26.1.8 ([MR !43005](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43005)). Neither is in Ubuntu's 26.0.8 package.
- **Deployment:** all four modes and manual rollback exercised on the live system; a provoked crash loop rolled
  back to the stock service automatically about 13–14 s later.

Details, including a test-isolation incident during development and how it was fixed:
[docs/stability.md](docs/stability.md).

## Fixing GNOME RDP clipboard (copy/paste images, Unicode)

A separate, separately reversible series of ten patches fixes six root causes in GNOME Remote Desktop 50.2 with
Windows clients: corrupted non-ASCII text (FreeRDP's `text/plain` contract), images not pasteable from Linux to
Windows, missing PNG/alpha from Windows to Linux, a fixed 4 s timeout leading to 15 s empty pastes, failing
HTML/rich text, and blocking writes that froze the session. It also fixes a double free and refuses PNG
"bombs" over 64 megapixels before decoding. Scripted-client matrix: **62 pass / 6 fail** (stock: 35 / 21);
the 6 remaining failures also fail on stock. Native mstsc / macOS Windows App validation is still outstanding.
See [docs/clipboard.md](docs/clipboard.md).

## gpupv-ctl command reference

| Command | What it does |
|---|---|
| `gpupv-ctl status` | configured mode **and** the encoder actually in use, service state, uptime, restarts, port, clients, helper PID/RSS/fds, 24 h failure/fallback/recycle counts, snapshot, last auto-rollback |
| `gpupv-ctl avc444` / `avc420` / `software` | switch mode: lock, prerequisite check, atomic config, restart **only** the RDP daemon, health check, restore previous on failure (`--force` restarts even if already active) |
| `gpupv-ctl rollback` | remove the drop-in and run the stock daemon; works even if snapshots are gone |
| `gpupv-ctl logs [-n N] [-f] [-a]` | relevant journal lines and the action history |
| `gpupv-ctl test-rollback` | advanced: provokes a crash loop to prove the automatic rollback — **interrupts RDP** |
| `gpupv-ctl install-units` | advanced: (re)install the auto-rollback unit |

Exit codes: 0 ok, 1 usage, 2 no user manager, 3 prerequisites failed (nothing changed), 4 busy, 5 switch failed
and previous restored, 6 previous also failed / stock running, 7 service down. Full reference:
[docs/installation.md](docs/installation.md) and [docs/rollback.md](docs/rollback.md).

## Troubleshooting and emergency recovery

Black screen or no connection with the hardware encoder? Log in with SSH and run one of:

```sh
~/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444v2
~/.local/bin/gpupv-ctl software    # x264, no GPU involved
~/.local/bin/gpupv-ctl rollback    # stock service (always safe)
# last resort if gpupv-ctl is missing (plain systemd):
rm ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf \
  && systemctl --user daemon-reload \
  && systemctl --user restart gnome-remote-desktop-headless.service
```

Never delete `50-no-d3d12.conf` in that directory. Common problems — `Get-VMHostPartitionableGpu` returns
nothing, `/dev/dxg` not found, `llvmpipe` instead of D3D12, `vainfo` shows no encode entrypoint, status shows
"x264 software FALLBACK" — are covered in [docs/troubleshooting.md](docs/troubleshooting.md).

## Known limitations

Release candidate on one reference machine; no universal installer yet; not zero-copy; AVC444v2 is two 4:2:0
views, not native 4:4:4; hardware encode latency is higher than x264; driver leak and rare hang are worked
around, not fixed; mstsc and macOS Windows App not visually validated; 4K, multi-monitor, other GPUs, multiple
GPU VMs not validated; helper isolation is for resilience, not security. Full list:
[docs/known-limitations.md](docs/known-limitations.md).

## FAQ

**Can I use GPU-PV with an AMD Radeon in a Hyper-V Linux VM?**
Yes — this repository demonstrates it with an RX 6900 XT on Windows 11 and Ubuntu 26.04 (OpenGL 4.6 through
Mesa D3D12, plus hardware video encoding). Other Radeon models are untested; reports are welcome.

**Does this need WSL2?**
The Linux system is a regular Hyper-V VM, not WSL. The host's WSL installation is a convenient source of the
D3D12 runtime libraries the guest needs; see [docs/windows-host-setup.md](docs/windows-host-setup.md) for what is
strictly required.

**Is this the same as GPU passthrough (DDA)?**
No. GPU-PV partitions the GPU; the host keeps using it. Discrete Device Assignment would give the whole PCIe
device to one VM.

**Is it officially supported by Microsoft or AMD?**
No. Microsoft's supported GPU partitioning targets specific data-centre GPUs on Windows Server. This is a
community configuration on consumer hardware.

**Does it work with mstsc / the Windows App?**
Three real Windows-client sessions at 2560 × 1440 used hardware AVC444v2 without encoder failures, but visual
correctness was only verified with FreeRDP. mstsc and macOS Windows App visual validation is planned for v1.1.
If a client misbehaves, use `gpupv-ctl avc420`. In this release `gpupv-ctl avc444` always uses reference
scheme 2 (the validated one); other schemes are engineering options, and a selectable scheme is planned for
v1.1 (see [ROADMAP.md](ROADMAP.md)).

**Which GPUs are supported?**
Demonstrated: AMD Radeon RX 6900 XT only. The encoder path depends on AMD's `libamdenc64.so`; NVIDIA and Intel
hosts are untested.

**Is it zero-copy?**
No. Frames are staged through CPU memory and shared memory. That costs some CPU but avoids GPU interop that the
GPU-PV guest does not provide reliably.

**Is AVC444v2 real 4:4:4 hardware encoding?**
No. AVC444v2 carries full chroma as two H.264 4:2:0 pictures (main + auxiliary) that the client recombines.

**Does the desktop itself render on the GPU?**
Optionally. A scoped configuration renders the headless GNOME Shell with Mesa D3D12; on the reference machine
it is installed but becomes active only after the next reboot. Hardware encoding works with both CPU- and
GPU-rendered desktops.

**What happens if the GPU encoder hangs?**
After 0.5 s the helper is killed, the picture is re-encoded with x264 and the session continues; a new helper
is tried after 10 s.

**Can I use only the clipboard fixes?**
Yes. The clipboard series is independent of the encoder series.

## Original contributions

GPU-PV, dxgkrnl, OpenGL on D3D12, VA-API, AVC444 and long-term references all existed before (see
[Prior art](#prior-art)); this project claims none of them. What it adds:

- **Integration on consumer AMD hardware:** Radeon GPU-PV in a regular Hyper-V Linux VM, built on Mirage's
  guest provisioning and extended with the AMD encode library, with desktop GPU rendering and RDP hardware
  encoding controlled independently.
- **Hardware RDP encoding without GPU interop:** a shared-memory path from GNOME Remote Desktop to a separate
  VA-API encoder process on Mesa D3D12 that works for CPU- and GPU-rendered desktops (not zero-copy).
- **AVC444v2 on the AMD encoder:** main and auxiliary views with per-view long-term references (scheme 2), a
  verified IDR at every helper start and per-picture bitstream checks.
- **Fault tolerance:** 0.5 s watchdog, x264 fallback without dropping the RDP session, retry back-off, sealed
  read-only shared memory and a bubblewrap wrapper for the helper (resilience, not a security boundary).
- **Self-healing resources:** proactive helper recycling against the Mesa D3D12 eventfd leak.
- **Deployment and recovery tooling** (`gpupv-ctl`, automatic rollback) and **clipboard fixes** for Windows
  clients, plus the measurements and fault-injection results that back the claims above.

## Prior art

GPU-PV with OpenGL in regular Hyper-V Linux VMs, Mesa D3D12 VA-API, hardware AVC444 (including in GNOME Remote
Desktop on native GPUs and in xrdp-vaapi-encode) and long-term reference coding all existed before. To the best
of our knowledge, this is one of the first publicly documented end-to-end solutions for AMD Radeon GPU-PV
acceleration with resilient hardware AVC444v2 encoding on GNOME Remote Desktop in a regular Hyper-V Linux VM.
Sources and comparison: [docs/prior-art.md](docs/prior-art.md).

## Acknowledgements

This project stands on the work of others:

| Project / person | What we used |
|---|---|
| [Mirage (Speedstu/mirage-gpupv)](https://github.com/Speedstu/mirage-gpupv) — GPL-2.0-only | Guest GPU-PV provisioning approach and scripts that our host/guest provisioning is derived from |
| [staralt/dxgkrnl-dkms](https://github.com/staralt/dxgkrnl-dkms) — GPL-2.0 | DKMS packaging of dxgkrnl used by the Mirage guest install (pinned commit `02565c968e19af86d84fe074d9fba8f059af65a2`) |
| [Microsoft WSL2 Linux kernel](https://github.com/microsoft/WSL2-Linux-Kernel) — GPL-2.0 | The dxgkrnl driver (`/dev/dxg`) |
| [GNOME Remote Desktop](https://gitlab.gnome.org/GNOME/gnome-remote-desktop) — GPL-2.0-or-later | The RDP server we patch; Pascal Nowack's VA-API encode session and NAL writer are the model for the helper's encoder core; maintainers including Pascal Nowack and Jonas Ådahl |
| Cong Zhang — [GNOME Remote Desktop MR !433](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/merge_requests/433) | The x264 software AVC encode session we backport and use as fallback; also MR !440 in the clipboard series |
| Upstream clipboard authors: hkang4628 (MR !455), Pascal Nowack (commit 487778f) | Backported / cherry-picked clipboard fixes, authorship preserved |
| [Mesa](https://mesa3d.org/) D3D12 and VA-API developers — MIT | OpenGL 4.6 and the H.264 VA-API encoder on D3D12 |
| [Mutter](https://gitlab.gnome.org/GNOME/mutter) and [PipeWire](https://pipewire.org/) | Screen capture for the remote session |
| [FreeRDP](https://github.com/FreeRDP/FreeRDP) — Apache-2.0 | The RDP stack inside GNOME Remote Desktop and our test client |
| [x264](https://www.videolan.org/developers/x264.html) — GPL-2.0-or-later | Software fallback encoder |
| [FFmpeg](https://ffmpeg.org/) — LGPL/GPL | Software H.264 decoding in the test client and conformance checks in test tooling (not linked by the helper) |
| [xrdp-vaapi-encode](https://github.com/pletch/xrdp-vaapi-encode) — Apache-2.0 | Prior art for hardware AVC444 with per-view long-term references on VA-API (no code used) |
| [lamco-rdp-server](https://github.com/lamco-admin/lamco-rdp-server) — BSL-1.1 | Prior art for a Wayland RDP server with hardware AVC444 (no code used) |

Licences and notices: [NOTICE](NOTICE).

## Roadmap

v1.0 is done; v1.1 focuses on validation (mstsc/macOS visuals, native clipboard, more GPUs and drivers, 4K,
multi-monitor, end-to-end latency, GPU-rendered desktop benchmark), fewer copies, portable installation and
upstream reports. Roadmap items are plans, not features: [ROADMAP.md](ROADMAP.md). Changes:
[CHANGELOG.md](CHANGELOG.md).

## Contributing

Compatibility reports (including failures) are the most valuable contribution right now. See
[CONTRIBUTING.md](CONTRIBUTING.md) and the issue templates; for security matters see [SECURITY.md](SECURITY.md).
Setup questions and help requests go to
[GitHub Discussions](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/discussions), so issues stay focused
on bugs and compatibility reports.

## License

Source only — no binaries are distributed. The repository is licensed under **GPL-2.0-or-later**, except the
Mirage-derived host and guest provisioning files, which are **GPL-2.0-only** (marked by SPDX headers). Patches
keep their original authors. Proprietary AMD and Microsoft driver files are never included; you copy them from
your own Windows installation. See [LICENSE](LICENSE), [LICENSES/](LICENSES/) and [NOTICE](NOTICE).
