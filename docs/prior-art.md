# Prior art: Hyper-V GPU-PV on Linux, hardware AVC444 RDP encoding, and related projects

What already existed before this project, what it builds on, and what is (to our knowledge) new: GPU-PV for
Linux guests, Mesa D3D12 VA-API, GNOME Remote Desktop hardware encoding, other hardware AVC444 RDP servers,
long-term-reference coding, and clipboard fixes. All sources were accessed on 2026-11-29 unless noted.

"Not documented" below means we did not find public documentation; it does **not** mean the thing does not
exist. "Proven absent" is used only where the source itself says so.

## Our position (qualified)

> To the best of our knowledge, this is one of the first publicly documented end-to-end solutions for AMD
> Radeon GPU-PV acceleration with resilient hardware AVC444v2 encoding on GNOME Remote Desktop in a regular
> Hyper-V Linux VM.

This project does not claim ownership of GPU-PV, dxgkrnl, OpenGL on D3D12, VA-API, AVC444, shared-memory
encoding or long-term references. Each of these existed before; the contribution is combining them on
consumer AMD hardware in a regular Hyper-V VM, the out-of-process fault-tolerant encoder design for this
driver stack, its validation, the deployment/rollback tooling, and the clipboard fixes.

## GPU-PV in regular Hyper-V Linux VMs

| Source | What it is | Relation to this project |
|---|---|---|
| [Mirage (Speedstu/mirage-gpupv)](https://github.com/Speedstu/mirage-gpupv) | Scripts that enable AMD Radeon GPU-PV for standard Linux VMs on Hyper-V: dxgkrnl and vgem modules, WSL D3D12 libraries, AMD user-mode driver (`amdxc64.so`), Mesa/EGL; D3D12/OpenGL with a readback proof. GPL-2.0-only. Tested by its author on an RX 9060 XT; video encode/decode is stated as not tested; remote desktop is not covered. | **Foundation of this project's guest provisioning.** We added the encode library (`libamdenc64.so`) requirement, the encoder, RDP integration and the rest. Our host/guest provisioning files derived from Mirage keep its GPL-2.0-only licence. |
| [staralt/dxgkrnl-dkms](https://github.com/staralt/dxgkrnl-dkms) | DKMS packaging of Microsoft's dxgkrnl (from the WSL2 kernel `linux-msft-wsl-6.6.y` line) for Hyper-V Linux guests; supports Ubuntu 26.04 kernels 6.18–7.0. GPL-2.0. | Kernel driver used through Mirage's guest install (pinned commit). |
| [microsoft/WSL2-Linux-Kernel](https://github.com/microsoft/WSL2-Linux-Kernel) and the dxgkrnl upstreaming patch series ([v4 on LKML, 2026](https://lkml.iu.edu/2603.2/09609.html)) | The guest-side `/dev/dxg` driver for GPU paravirtualisation over VMBus; still out of tree. | Origin of dxgkrnl. |
| [Microsoft: GPU paravirtualization (WDDM)](https://learn.microsoft.com/windows-hardware/drivers/display/gpu-paravirtualization) and [DirectX ❤ Linux (2020)](https://devblogs.microsoft.com/directx/directx-heart-linux/) | Architecture of GPU-PV and the D3D12 stack in Linux guests. | Background. |
| Community guides, e.g. [a Hyper-V Ubuntu GPU-PV gist](https://gist.github.com/krzys-h/e2def49966aa42bbd3316dfb794f4d6a) and [Linux GPU-V scripts for Hyper-V](https://gitee.com/AlEX_2473/Linux-GPU-V-Scripts-for-Hyper-V) | Manual dxgkrnl + Mesa D3D12 setups in regular Hyper-V Ubuntu VMs, mostly OpenGL. | **GPU-PV with OpenGL in regular Hyper-V Linux VMs is prior art**, including on Radeon GPUs. Not documented in these sources: hardware video encoding or a remote-desktop integration. |

### Microsoft GPU partitioning documentation

[Partition and share GPUs with virtual machines on Hyper-V](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning)
(page dated 2025-07-18) describes the supported feature: Windows Server 2025 hosts, SR-IOV-based partitions,
a list of supported data-centre GPUs (NVIDIA A2/A10/A16/A40/L2/L4/L40/L40S/RTX Pro 6000 Blackwell Server Edition
and AMD Radeon PRO V710), supported Linux guests Ubuntu 18.04/20.04/22.04, and live migration that additionally
needs IOMMU DMA-bit-tracking CPUs (for example AMD EPYC 7003+ or 4th-gen Xeon SP).

This project is **outside** that support matrix: Windows 11 host, consumer RX 6900 XT, Ubuntu 26.04 guest. It
shows useful functionality on that hardware; it does not provide the isolation, live migration or support of
the certified configuration. The live-migration CPU requirements apply to live migration, not to GPU
partitioning in general.

## WSL and WSLg

[WSLg](https://github.com/microsoft/wslg) runs Linux GUI apps in WSL 2 through a Weston compositor whose RDP
backend uses FreeRDP; GPU rendering uses Mesa's d3d12 Gallium driver over `/dev/dxg`. Microsoft announced
[D3D12 video acceleration (VA-API) in WSL](https://devblogs.microsoft.com/commandline/d3d12-gpu-video-acceleration-in-the-windows-subsystem-for-linux-now-available/)
in February 2023. WSLg is WSL 2 only. This project targets a **regular Hyper-V VM with a full GNOME desktop**,
not WSL; the host's WSL installation is only a convenient source of the D3D12 runtime libraries.

## Mesa D3D12 and VA-API

- Microsoft's [D3D12 H.264 video encode/decode in Mesa (MR !16286)](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/16286)
  added VA-API entrypoints on top of D3D12 (Mesa 22.2+), later [HEVC](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/18328)
  and [AV1 encode](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/23811);
  [libva 2.18](https://www.phoronix.com/news/VA-API-libva-2.18) added WSL D3D12 support.
- This project uses that driver unchanged (Mesa 26.0.8). It found and works around two problems on this stack:
  one leaked fence/eventfd per encoded picture and a rare unbounded fence wait (see
  [stability](stability.md)). Neither has been reported upstream yet (roadmap item). Not documented elsewhere
  as far as we found: the requirement for AMD's `libamdenc64.so` next to `amdxc64.so` for encode in a GPU-PV guest.

## GNOME Remote Desktop and Mutter

From the GNOME Remote Desktop `NEWS` file (tag 50.2) and [the project repository](https://gitlab.gnome.org/GNOME/gnome-remote-desktop):

- **48.alpha / 48.beta**: preparation for, then zero-copy rendering with, Vulkan and VA-API (disabled by default).
- **48.rc**: "Add support for hardware encoded AVC444" (Pascal Nowack). **Upstream GNOME Remote Desktop already
  has hardware AVC444** through its Vulkan + VA-API path.
- **50.beta**: "Disable VA-API when using an AMD GPU" (!362), plus code preparation for Vulkan Video encode.
- **50.rc**: zero-copy Vulkan and VA-API rendering enabled by default (!384).
- **50.2**: "Fix and enable hardware acceleration for amdgpu" (!401); reported as part of the GNOME 50.3
  point release ([news coverage](https://www.linuxtoday.com/blog/gnome-50-3-enables-remote-desktop-hardware-acceleration-for-amd-gpus/)).
- Hardware encoding upstream requires a GPU that Mutter and grd can share through dma-buf, Vulkan and VA-API
  on the same render node (see also the GNOME Discourse thread on
  [minimum requirements for hardware-accelerated RDP](https://discourse.gnome.org/t/minimum-requirements-for-hardware-accelerated-rdp-in-mutter-gnome-remote-desktop-daemon/19043)).
  In a GPU-PV guest the GPU is only reachable as D3D12, so that path does not activate (our observation; see
  [architecture](architecture.md#why-not-the-stock-gnome-remote-desktop-hardware-path)).
- **Software AVC (x264) encode session**: [merge request !433](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/merge_requests/433)
  by Cong Zhang; not part of 50.2. This project backports it and uses it as the fallback encoder.
- grd's own VA-API encode session (Pascal Nowack, 2022) is the model for the helper's raw libva encoder core
  (`vaenc-core.c` follows `grd-encode-session-vaapi.c` and `grd-nal-writer.c`).

Not documented upstream, as far as we found: an out-of-process encoder with watchdog and per-picture fallback,
or a path for GPUs reachable only through D3D12.

## Other hardware AVC444 RDP servers

| Project | Hardware AVC444 | Notes |
|---|---|---|
| [xrdp-vaapi-encode (pletch)](https://github.com/pletch/xrdp-vaapi-encode) | **Yes, documented.** One H.264 sequence for main and auxiliary pictures, each view predicting from its own previous picture held as a **long-term reference** on its own `LongTermFrameIdx`; tested on AMD (Radeon Pro WX 5100, radeonsi) and Intel. Software fallback. Apache-2.0. | xrdp/X11 fork with a glamor dma-buf zero-copy path. **Per-view long-term references for AVC444 on VA-API predate this project.** Not documented there: GPU-PV/D3D12, GNOME Remote Desktop. Our scheme 2 differs in detail (main view short-term, only aux long-term) because of this driver's restrictions. |
| [lamco-rdp-server](https://github.com/lamco-admin/lamco-rdp-server) | **Claimed** ("AVC420 and AVC444"; VA-API and NVENC hardware encoding, hardware AVC444 on compatible systems). | Rust/IronRDP Wayland server using portals and PipeWire, GNOME 45+ and others. Business Source License 1.1 (source-available, not open source): mentioned as prior art only; no code used. Not documented there: GPU-PV/D3D12. |
| [FreeRDP](https://github.com/FreeRDP/FreeRDP) | H.264 encoding through OpenH264 or FFmpeg (the FFmpeg backend can use hardware contexts such as VAAPI); the codec library has AVC444 encode support used by its shadow server. | Whether its servers run hardware AVC444 on AMD is not documented as far as we found. FreeRDP 3.32.2 is the RDP stack inside GNOME Remote Desktop and our test client. |
| GNOME Remote Desktop ≥ 48.rc | Yes (Vulkan + VA-API) on GPUs it can share with Mutter. | See above. |

**Consequence for this project:** hardware AVC444 over VA-API, and per-view long-term references for it, are
prior art. Our claim is limited to the combination (AMD GPU-PV + Mesa D3D12 + GNOME Remote Desktop in a
regular Hyper-V VM) and to the resilience, validation and deployment work.

## Long-term reference coding

Long-term reference pictures (`long_term_reference_flag`, MMCO 4/6, `modification_of_pic_nums_idc 2`) are part of
H.264 since its first edition (ITU-T H.264, clauses 7.3.3, 7.4.3, 8.2.4, 8.2.5) and are widely used for error
resilience in real-time video (for example LTR in video-conferencing encoders). Using one reference per AVC444
view is also used by xrdp-vaapi-encode (above). This project's contribution is a scheme that works within the
AMD/D3D12 driver's restrictions (one active reference, ignored IDR long-term flag), its frame_num
wrap-around handling, a per-picture bitstream self-check, and its validation.

## Runtime encoder recovery

Process isolation of unreliable media components is a common pattern (for example browsers' GPU/media
processes). In RDP servers, software fallback when hardware encoding is unavailable is common (xrdp-vaapi-encode,
lamco-rdp-server, GNOME Remote Desktop's own fallbacks). Not documented in the projects reviewed: per-picture
watchdog with mid-session fallback, decoder-state-correct IDR handover, bitstream verification of the
hardware output, and proactive recycling against a driver fd leak.

## Clipboard

Upstream status (2026-11-29): GNOME Remote Desktop issue #389 and MR !455 (UTF-8 text format), MR !440
(coalescing format lists), issue #313 (CF_DIB not offered as `image/png`), #335 (mstsc request ordering), #344
(unresponsive client blocks local clipboard), and commit 487778f (double free, #355). FreeRDP master fixed the
`HTML Format` synthesizer after 3.33.1; FreeRDP issue #14112 tracks the text-format contract. Our series
backports !455 and !440 and adds local fixes; see [clipboard](clipboard.md).

## Tools used for testing

[FreeRDP](https://www.freerdp.com/) (`sdl-freerdp` 3.32.2 client), [FFmpeg](https://ffmpeg.org/) (software
H.264 decoding in the test client and conformance decoding in test tooling; not linked by the encoder helper),
[x264](https://www.videolan.org/developers/x264.html) (fallback encoder through the MR !433 backport).
