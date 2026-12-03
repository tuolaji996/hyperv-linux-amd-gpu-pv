# Roadmap

Roadmap items are **plans, not features**. Nothing below is implemented unless it is listed under V1.0.
Priorities may change with compatibility reports.

## V1.0 (done, v1.0.0-rc.1)

- AMD GPU-PV integration in a regular Hyper-V Ubuntu VM; OpenGL 4.6 through Mesa D3D12.
- Scoped GNOME GPU desktop rendering configuration (installed; on the reference machine inactive until its
  next reboot).
- Hardware AVC420 and AVC444v2 RDP encoding for GNOME Remote Desktop 50.2; per-view long-term references
  (scheme 2).
- Software (x264) fallback, watchdog recovery, helper recycling, bitstream and IDR validation.
- User-level deployment, management over SSH (`gpupv-ctl`), manual and automatic rollback.
- Clipboard fixes as a separate patch series.
- 1080p and 1440p validation with FreeRDP; protocol-level sessions with a real Windows client.

## V1.1 (planned)

Validation
- Use the [native client procedure](docs/validation/native-clients.md) to validate AVC444v2 (scheme 2) and AVC420 on mstsc and Windows App for macOS.
- Record the [native clipboard matrix](docs/validation/native-clipboard.md) for PNG, CF_DIB, HTML and large transfers.
- More AMD GPUs and driver versions; community compatibility reports.
- Native-client validation of 4K, multiple monitors and HiDPI. Track the reference 4K AVC444v2 helper failure in [#30](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/30).
- Collect [input-to-photon latency measurements](docs/validation/input-to-photon.md) on native clients.
- GPU-rendered desktop benchmark after the reference machine's reboot.
- The [regression runner](tests/README.md) provides CI, GPU and full tiers. Track
  reference-VM acceptance and the remaining historical benchmark replays in
  [issue #8](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/8).

Encoder
- Select scheme 0 or 2 with `gpupv-ctl avc444 --ref-scheme`. Scheme 2 is the
  default. Track test evidence in [issue #9](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/9).
- Fewer CPU/GPU copies on the capture → encode path.
- Adaptive encoding (bitrate/QP) and latency tuning.
- Helper process-group kill and `KillMode=mixed` for clean stops: done ([record](benchmarks/validation/encoder-robustness/README.md));
  the `KillMode=mixed` stop still needs one check on a live service stop.

Deployment
- Run the experimental guided installers (`setup.sh`, `host/Install-GpuPv.ps1`) end to end on a fresh VM and
  a real Windows host; first real run of every `host/*.ps1` script.
- [Build sysroot creation](scripts/README.md#build-grdsh) extracts Ubuntu build dependencies under the current user.
- Portable release archives, installer upgrades and a clean-VM portability check for relocatable snapshots.
- Optional AppArmor profile for the helper.

Clipboard
- `CF_DIBV5` conversion and `image/png` for DIB-only Windows copies.
- Work around or upstream Mutter's clipboard limits.

Upstream
- Eventfd leak: already fixed upstream in Mesa 26.1.0 ([MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)); backport to 26.04's Mesa 26.0.8
  requested in [Launchpad bug #2178352](https://bugs.launchpad.net/ubuntu/+source/mesa/+bug/2178352) (New). In the [10,000-picture comparison](benchmarks/validation/mesa/README.md), private 26.1.8 and main showed no descriptor growth; 26.1.8's helper RSS still grew by about 18 MiB over the run. Repeated long runs are pending before relaxing recycling.
- Fence hang: retest on Mesa 26.1.8 or later (contains [MR !43005](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43005)); report upstream with a backtrace
  only if it still occurs.
- Propose the clipboard fixes to GNOME Remote Desktop / FreeRDP after native-client validation.

## V2.0 (research)

- Zero-copy capture-to-encode where the platform allows it.
- Other GPU vendors.
- HEVC and AV1.
- Validation on enterprise GPUs.
- Private-cloud scenarios and multi-VM GPU management.
