# Known limitations of AMD GPU-PV acceleration and hardware RDP encoding in Hyper-V Linux VMs

What this release candidate does not do, what was not validated, and which upstream problems it works
around instead of fixing. Read this before relying on it.

## Status and scope

- **Release candidate / technical preview (v1.0.0-rc.1).** Demonstrated on one reference machine:
  Ryzen 9 5900XT, Radeon RX 6900 XT, Windows 11 host, Ubuntu 26.04.1 guest, GNOME Remote Desktop 50.2. See
  [compatibility](compatibility.md) for what is verified and what is not.
- **Not a Microsoft-supported configuration.** Microsoft's GPU partitioning support targets specific
  data-centre GPUs and Windows Server. This project uses a consumer Radeon on Windows 11. It makes no claim of
  SR-IOV isolation, live migration, high availability, multi-tenancy, Azure certification or Radeon PRO V710
  compatibility.
- **Not a universal installer yet.** The deployment kit is user-level and repeatable on the reference
  machine, but a clean install on an independent machine has not been done. Paths to locally sourced driver
  files must be configured per machine.
- **The guided installers are experimental.** `setup.sh` (guest) and `host/Install-GpuPv.ps1` (host) have
  never been run end to end; only `setup.sh --help` / `--dry-run` were exercised. **None of the host
  PowerShell scripts in `host/` has been run on a real Windows host yet** (CI parses and lints them; the
  reference VM was configured with Mirage's host script). The manual steps in [installation](installation.md)
  are the validated reference.
- **APT dependency installation can affect a running desktop.** The apt build
  route passed in a clean Ubuntu 26.04 container. The reference VM builds with
  a private sysroot. Installing development packages through apt can upgrade
  the guest's PipeWire or desktop libraries. See [installation](installation.md#8-build-the-daemon-and-the-helper-user-level).
- **GPU desktop rendering is installed but not active** on the reference machine until its next reboot.
  The GPU-rendered desktop was tested in isolated sessions only (including with hardware encoding).

## GPU-PV and drivers

- **Proprietary files must come from your own host.** `libd3d12.so`, `libd3d12core.so`, `libdxcore.so`,
  `amdxc64.so` and `libamdenc64.so` are not distributed here. After a host driver update the DriverStore
  directory name changes and the files must be refreshed.
- **Hardware encode needs `libamdenc64.so`** in the D3D12 driver directory; without it the Mesa D3D12 VA-API
  driver offers decode only.
- **H.264 only.** HEVC encode hung on this stack; AV1 was not tested. RDP's AVC420/AVC444 modes are H.264.
- **Other Radeon generations, other driver versions, NVIDIA and Intel hosts are untested.**
- **OpenGL 4.6 is reported by Mesa D3D12**; that does not mean every OpenGL application works or that any
  professional application certification applies. Native Vulkan in the guest and ROCm were not evaluated.
- Never set `GALLIUM_DRIVER=d3d12` globally: gnome-remote-desktop crashes with it, and a console session on
  `hyperv_drm` cannot present with D3D12.

## Hardware encoder

- **Not zero-copy.** Frames go through CPU-accessible memory: capture, CPU colour conversion of damaged
  regions, shared memory, VA upload. Encoder CPU (daemon + helper) is still 0.41–0.65 cores in the benchmark,
  most of it in the daemon (0.32–0.55 cores).
- **AVC444v2 is two H.264 4:2:0 views**, not native 4:4:4 hardware encoding; the daemon splits YUV 4:4:4 on the
  CPU. RFX Progressive still has higher chroma fidelity (at 15–24× the bandwidth).
- **Higher per-picture encode latency than x264** on this rig (about 14 ms vs 6 ms at 1080p). End-to-end
  latency was not measured.
- **Driver issues are contained, not fixed in the shipped Mesa:** Mesa 26.0.x leaks one eventfd per encoded
  picture (handled by recycling the helper; fixed upstream from Mesa 26.1.0, [MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)), and the encoder occasionally hangs on a GPU fence (handled by the 0.5 s
  watchdog and x264 fallback). Each hang costs a ~0.5 s stall, an IDR bitrate spike and at least 10 s of
  software encoding; after 5 failures without a healthy helper the session stays on x264 until reconnect.
- A helper that is merely slow (> 0.5 s for one picture, e.g. under heavy host GPU load) is treated as hung.
- Surfaces larger than 4096 × 4096 are encoded with x264.
- Session statistics could count a helper connection lost during a service stop as a failure. The drop-in
  now sets `KillMode=mixed` to prevent it; this applies after the next `gpupv-ctl <mode>` and is not yet
  verified on a live stop (see [encoder robustness](../benchmarks/validation/encoder-robustness/README.md)).
- The helper isolation (separate process, bubblewrap, sealed read-only memfd) is for **resilience**, not a
  security boundary: the helper sees the whole file system and runs as the same user.
- Constant QP 22; no adaptive bitrate or latency tuning yet.

## Clients and validation

- Automated tests used the FreeRDP 3.32.2 SDL client with software decoding on the same VM.
- **mstsc and the macOS Windows App were not visually validated.** Three real Windows-client sessions at
  2560 × 1440 used the hardware AVC444v2 path without encoder failures (protocol-level evidence only). The
  long-term-reference structure (scheme 2) is standard H.264, but Microsoft decoders were not tested with it.
  See [the native results matrix](../benchmarks/validation/native-clients.md).
  `gpupv-ctl avc444` defaults to scheme 2. The scheme-0 option uses a single
  reference chain and can cost more bandwidth. See
  [the scheme guide](troubleshooting.md#avc444v2-client-shows-stale-or-smeared-regions).
  Use `gpupv-ctl avc420` for a client that cannot use AVC444v2.
- FreeRDP 4K ran in hardware AVC420 and software AVC444v2. At 4K, the default hardware AVC444v2
  helper failed its warm-up and the session switched to x264. The requested 150% and 200%
  desktop scales need further verification. See the [display results](../benchmarks/validation/display/README.md).
- Only FreeRDP was used for 4K, multi-monitor and scaling: native clients (mstsc, Windows App) at 4K, with
  several monitors and with HiDPI scaling, several GPU VMs at once, and multi-user use still need validation.
- Benchmarks are from one workload on one machine (see [benchmarks](benchmarks.md#validity-and-caveats)).
- The [regression suite](../tests/README.md) uses FreeRDP. The full tier needs local
  standalone encoder fixtures and reports historical evidence that needs the old
  builds or operator-led replay.
- The longest soak is 31 minutes; it is not evidence of unlimited uptime.

## Deployment

- `gpupv-ctl` was validated with an empty environment (`env -i`) but **not from a real SSH login**.
- A mode switch restarts the RDP daemon; connected clients must reconnect.
- `gpupv-ctl test-rollback` deliberately provokes a crash loop and interrupts RDP until the automatic
  rollback completes.
- Patched builds can read shader and CUDA data from the installed snapshot (`GPUPV_GRD_DATA_DIR`), but that
  path is not yet verified end to end (the sandboxed test could not initialise EGL). The installer still
  creates the symlink at the compiled-in data path as a fallback. Portable archives can be staged for validation.
  Archive-to-service installation, upgrade with rollback, uninstall, and second-VM portability validation
  remain on the roadmap. Snapshots require system libraries and the locally sourced AMD driver files.
- An optional AppArmor profile is provided for the namespace wrapper but is not needed with bubblewrap and was
  not part of the validated deployment.

## Clipboard

See [clipboard limitations](clipboard.md#limitations) for native-client verification of DIB and DIBV5,
Mutter's 15 s and 4 MB limits, and supported bitmap formats.
