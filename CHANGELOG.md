# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0-rc.3] — 2026-12-23 (release candidate)

- Include native RDP playback fixes by default in both build entry points. Use `--no-native-audio` to opt out. Existing `--native-audio` commands still work.
- Add [AI-assisted installation](docs/AI-INSTALL.md) with English and Chinese prompts, host and guest checks, and recovery steps.
- Adopt [MITNC-1.0](LICENSE) for independent project material. Retain GPL terms for the components listed in [NOTICE](NOTICE). Ask contributors to avoid Claude voluntarily.

## [1.0.0-rc.2] — 2026-12-23 (release candidate)

- Notify Windows of a successful credential-based headless sign-in. The tested mstsc client reused saved credentials on reconnect.
- Add opt-in `--native-audio` for RDP sink routing, monitor gain and Windows PCM testing. See [validation](docs/validation/rdp-audio.md).

- Encoder patch 0018: the hardware helper runs in its own process group, which is killed as a whole, so a
  wrapper or helper that forks leaves nothing behind (fault F6a2).
- `gpupv-ctl` drop-in: `KillMode=mixed`, so a service stop no longer races the helper and is not counted as a
  helper failure. Takes effect after the next `gpupv-ctl <mode>`.
- Add AVC444v2 scheme 0 selection, with scheme 2 as the default.
- Added GPU-free, GPU and full regression entry points and an isolated work-tree
  builder. GPU checks use thresholds recorded alongside their benchmark sources.
- Hardened test-mode port and path checks, including explicit probe arguments and
  symlinks to production GRD credential paths.
- Added a user-level tool to download and extract the Ubuntu build dependencies into a private sysroot.
- Add FreeRDP 4K result records and generated pixel comparison regions. Record the hardware
  AVC444v2 warm-up failure and measured x264 fallback at 3840×2160.
- Added native-client procedures for visual checks, clipboard, input-to-photon latency and RDP playback diagnosis.
- Exchange CF_DIBV5 with explicit alpha and synthesize Linux PNG from DIB-only client clipboard offers.
- Relocatable data directory: a freshly built daemon reads its Vulkan shaders and CUDA PTX files from the
  snapshot named in the service environment (`GPUPV_GRD_DATA_DIR`). Not yet exercised end to end: the
  sandboxed test could not initialise EGL, so shader and CUDA loading from the snapshot are unverified.
- Add local portable archive packaging, checksum verification and staging.

## [1.0.0-rc.1] — 2026-11-29 (release candidate / technical preview)

First public release candidate: AMD GPU-PV acceleration for a regular Hyper-V Ubuntu VM with hardware
H.264 AVC420/AVC444v2 RDP encoding for GNOME Remote Desktop 50.2. Demonstrated on one reference machine
(Ryzen 9 5900XT, Radeon RX 6900 XT, Windows 11, Ubuntu 26.04.1).

### Fixed (before the release was finalised)

- `gpupv-rollback` and `install-desktop-gpu.sh --uninstall` never remove the remote desktop service's
  `50-no-d3d12.conf` override any more (the `--all` option was removed). Regression test:
  `tests/desktop-gpu/rollback-keeps-no-d3d12.sh`, run in CI. Copies installed from an earlier version
  of these scripts may still delete it; re-install from this repository before using them.

### Added

- **GPU-PV guest integration**: host preflight and VM GPU-partition scripts (`host/`, experimental, not yet run
  on a real Windows host), guest provisioning
  derived from Mirage (`guest/provision/`), and documentation for obtaining the D3D12 runtime and AMD
  user-mode driver files (including `libamdenc64.so` for video encode) from the user's own host.
  Verified OpenGL 4.6 through Mesa D3D12.
- **Scoped GPU desktop rendering** for the headless GNOME Shell (`guest/desktop-gpu/`): per-start probe,
  crash-loop guard, kill switch, rollback; gnome-remote-desktop explicitly shielded from D3D12 variables.
  Installed but not yet active on the reference machine.
- **GNOME Remote Desktop 50.2 patch series** (`patches/gnome-remote-desktop/`, 16 patches): backport of the
  x264 software AVC encode session (MR !433, Cong Zhang) and an out-of-process hardware AVC helper client.
- **`grd-vaenc-next` encoder helper** (`encoder/helper/`): raw libva H.264 encoder core on Mesa D3D12 for AVC420
  and AVC444v2, protocol version 3, reference scheme 2 (per-view references, long-term auxiliary view) by
  default, frame_num wrap-around handling, per-picture slice-header self-check, H.264 level from the real
  picture rate, bubblewrap wrapper.
- **Fault tolerance**: 0.5 s per-picture watchdog, 5 s init timeout, SIGKILL and asynchronous reaping,
  x264 fallback with decoder-state-correct IDR, retry back-off (10/20/40/80 s, give up after 5 failures),
  verified IDR at every helper start, sealed memfd with a read-only descriptor for the helper, orphan
  prevention, output size limits.
- **Self-healing resources**: helper recycling at 100,000 pictures or half its fd limit, against the Mesa
  D3D12 one-eventfd-per-picture leak.
- **Deployment kit** (`deploy/`): user-level snapshots, `gpupv-ctl` (status, avc444, avc420, software,
  rollback, logs, test-rollback, install-units), health checks, atomic configuration, locking, automatic
  rollback after a crash loop, isolated test suite with production-refusal guards.
- **Clipboard patch series** (`patches/clipboard/`, 10 patches, separately reversible): UTF-8 text, PNG/CF_DIB
  image exchange, generated CF_HTML, asynchronous selection writes, immediate failure completion, longer client
  wait, format-list coalescing, double-free fix, 64-megapixel PNG limit, 16-bit PNG conversion.
- **Guided installers (experimental)**: `setup.sh` for the Ubuntu guest (phases check, provision, verify,
  deps, build, deploy, optional desktop-gpu, summary; `--dry-run`, `--uninstall`) and `host/Install-GpuPv.ps1`
  for the Windows host. Release candidates: never run end to end; the host scripts have not yet been run on a
  real Windows host. The manual steps in docs/installation.md remain the validated reference.
- **CI**: `.github/workflows/powershell.yml` parses every `host/*.ps1` and runs PSScriptAnalyzer (errors fail).
- **Benchmarks, fault-injection and clipboard test harnesses** with sanitised results (`benchmarks/`, `tests/`),
  reproducible charts (`docs/img/make_charts.py`).
- Documentation: architecture, installation, host and guest setup, compatibility, benchmarks, stability,
  clipboard, troubleshooting, rollback, known limitations, prior art; English and Simplified Chinese README.

### Validated

- 31-minute production-context soak, 36,569 hardware pictures, 0 failures/timeouts/fallbacks.
- Helper freeze (~540 ms stall) and kill (70 ms) on the deployed build without client disconnect.
- All four modes, manual rollback and automatic rollback exercised on the live reference system.
- Clipboard matrix 62 pass / 6 fail (remaining failures are known limitations shared with stock).

### Known issues

See [docs/known-limitations.md](docs/known-limitations.md). Most important: not a universal installer yet;
the guided installers and all host scripts are experimental and not yet run on a real Windows host / end to end;
mstsc / macOS Windows App visual validation outstanding; Mesa D3D12 fd leak and rare encoder hang are contained,
not fixed; one reference machine only.
