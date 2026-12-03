# Compatibility: AMD Radeon GPU-PV and hardware RDP encoding in Hyper-V Ubuntu VMs

Which hardware, Windows, driver, Ubuntu and client versions AMD GPU-PV (Hyper-V GPU
partitioning) with Mesa D3D12 OpenGL and GNOME Remote Desktop hardware AVC420/AVC444v2 encoding
has been demonstrated on, and what has not been validated.

Everything in the **Demonstrated** table was shown on **one** reference machine. "Demonstrated"
means it worked there; it does not mean support, certification or that it works elsewhere.

## Demonstrated

| Area | Item | Evidence |
|---|---|---|
| Host CPU | AMD Ryzen 9 5900XT (16 cores / 32 threads) | as reported by the host owner; model string visible in the guest |
| GPU | AMD Radeon RX 6900 XT, 16 GB | renderer string `D3D12 (AMD Radeon RX 6900 XT)` and 16337 MB dedicated video memory reported in the guest |
| Windows | Windows 11 (Enterprise), build 26300 | as reported by the host owner (the guest sees hypervisor build string 10.0.26100.10068) |
| AMD driver | 32.0.21045.29003 | as reported by the host owner |
| VM | Hyper-V Generation 2, 8 vCPU, about 29 GB RAM, dynamic memory | vCPU/RAM and UEFI (Generation 2) firmware verified in the guest; dynamic memory as reported by the host owner |
| VM configuration | Mirage `host/mirage.ps1` settings (see [Windows host setup](windows-host-setup.md#9-every-vm-setting-explained)) | as reported by the host owner |
| Guest OS | Ubuntu 26.04.1 LTS, kernel 7.0.0-44-generic | verified in the guest |
| Kernel driver | dxgkrnl from staralt/dxgkrnl-dkms (DKMS `6.18-4ee82e228`, module 2.0.3) + Mirage FORTIFY fix, vgem | verified in the guest |
| Mesa | 26.0.8 (Ubuntu `26.0.8-1ubuntu0.3`), Gallium d3d12 + d3d12 VA driver, libva 2.23 | verified in the guest |
| OpenGL | OpenGL 4.6 core and compatibility profile, OpenGL ES 3.1, hardware accelerated through D3D12 | `eglinfo`/`glxinfo -B` in the guest; Mirage pixel-readback smoke test passes |
| VA-API | H.264 `EncSlice` (Constrained Baseline/Main/High) with `libamdenc64.so` in the driver folder | libva entrypoint query in the guest |
| Desktop | GNOME 50, headless remote-login session, GNOME Remote Desktop **50.2** | reference guest |
| Encoding | hardware AVC420 and AVC444v2 at **1080p and 1440p** | benchmark runs (see [Benchmarks](benchmarks.md)) |
| Desktop rendering | CPU-rendered GNOME Shell + hardware encoding | benchmark runs and the deployed service |
| Desktop rendering | GPU-rendered (D3D12) GNOME Shell + hardware AVC444v2 at 1080p, **in isolated test sessions** | 3 labelled benchmark runs; the GPU desktop switch is installed but **not yet active** on the deployed system (awaiting a reboot) |
| Client | FreeRDP 3.32.2 (SDL client, software decoding, same VM): protocol and visual (PSNR) validation | benchmark and soak runs |
| Client | real Windows client sessions at 2560x1440 on the deployed service: **protocol level only** (AVC444v2 negotiated, hardware helper running, no encoder failure); the picture was not inspected | final delivery report; daemon journal |

## Not fully validated

| Item | Status |
|---|---|
| Microsoft Remote Desktop Connection (mstsc), visual correctness | not validated (protocol-level sessions only, see above) |
| Windows App on macOS, visual correctness | not validated |
| Clipboard with native Windows / macOS clients | not validated (tested with FreeRDP) |
| Other Radeon generations (RDNA1, RDNA3, RDNA4, integrated Radeon) | not tested here; Mirage's author reports OpenGL on an RX 9060 XT, without video encode |
| Other AMD driver versions, other Windows builds | not tested |
| AMD Radeon PRO V710 or other data-centre GPUs | not tested; no compatibility claim |
| NVIDIA or Intel GPUs | not tested; the encoder path depends on AMD's `libamdenc64.so` |
| Azure or other public clouds | not tested |
| Several GPU-PV VMs at the same time on one GPU | not tested |
| Multi-tenancy, isolation between tenants | not claimed; GPU-PV on client Windows is not presented as a security boundary |
| 4K resolution | not tested |
| Multiple monitors, HiDPI | not tested |
| Native Vulkan in the guest | not tested (no Vulkan device was available to GNOME Remote Desktop's own Vulkan/VA-API path, which is why this project encodes from shared memory) |
| ROCm / compute | not tested |
| HEVC encoding | not usable: HEVC encode hung on this stack; RDP uses H.264 |
| AV1 encoding | not tested |
| Zero-copy capture-to-encoder | not implemented (frames are staged through shared memory) |
| Other distributions, Ubuntu releases, GNOME / gnome-remote-desktop versions | not tested; patches are against gnome-remote-desktop 50.2 |
| Windows host scripts in `host/` (incl. the guided `Install-GpuPv.ps1`) | experimental release candidate, not yet run on a real Windows host (CI only parses and lints them) |
| Guided guest installer `setup.sh` | experimental release candidate: `--help` and `--dry-run` exercised on the reference VM; never run for real / end to end |
| Build against Ubuntu `-dev` packages installed with apt | not verified (the reference build used a private sysroot of extracted packages) |
| `guest/provision/install.sh` on a fresh guest from this repository | not repeated (the reference guest was provisioned through Mirage's host script, which runs the same file) |

Reporting "OpenGL 4.6" means Mesa exposes that version through D3D12. It does not mean that every
OpenGL application works or that any professional application certification applies.

## Report your configuration

Include audio playback results, the client and codec, and whether playback was audible.

Results from other GPUs, drivers, Windows builds, guests and clients are very welcome, including
failures. Use the compatibility report issue template and attach:

- `host/Test-GpuPvHost.ps1 -VMName <vm>` output (host),
- `guest/verify/verify-gpupv.sh` output and `guest/provision/collect-report.sh` output (guest),
- `~/.local/bin/gpupv-ctl status` if you deployed the RDP encoder.

Remove host names, user names and addresses before posting.
