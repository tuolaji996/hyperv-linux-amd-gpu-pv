# Architecture: AMD GPU-PV, Mesa D3D12 VA-API hardware encoding and GNOME Remote Desktop in a Hyper-V Linux VM

How a regular Hyper-V Ubuntu VM gets AMD Radeon GPU acceleration through GPU-PV (GPU partitioning), how
GNOME Remote Desktop encodes RDP video as hardware H.264 (AVC420 and AVC444v2) through Mesa D3D12 VA-API,
and how the encoder is kept from taking the remote session down when the driver misbehaves.

The system has three independent layers. Each can be used, disabled or rolled back without the others:

1. **GPU-PV guest stack** (root, one-time): dxgkrnl, the Mesa D3D12 Gallium driver and user-mode driver
   files from the host. Gives OpenGL 4.6 and a VA-API encoder. See [linux-guest-setup](linux-guest-setup.md).
2. **GPU desktop rendering** (user-level, optional): GNOME Shell of the headless session rendered with
   Mesa D3D12. On the reference machine this is **installed but not active** until the next reboot.
3. **Hardware RDP encoding** (user-level): a patched GNOME Remote Desktop 50.2 daemon plus an
   out-of-process encoder helper, managed by `gpupv-ctl` with automatic rollback. See
   [installation](installation.md) and [rollback](rollback.md).

The clipboard fixes are a fourth, separately reversible patch series; see [clipboard](clipboard.md).

## 1. GPU-PV in a regular Hyper-V VM

```mermaid
flowchart LR
  subgraph Host["Windows 11 host (Hyper-V)"]
    GPU["AMD Radeon RX 6900 XT<br/>(also used by the host)"]
    KMD["AMD Windows driver<br/>+ dxgkrnl host side"]
    GPU --- KMD
  end
  subgraph Guest["Ubuntu 26.04 Hyper-V Gen2 VM"]
    DXG["/dev/dxg<br/>dxgkrnl (DKMS)"]
    RT["libd3d12 / libd3d12core / libdxcore<br/>(from the host's WSL runtime)"]
    UMD["amdxc64.so (3D)<br/>libamdenc64.so (video encode)<br/>(from the host's DriverStore)"]
    MESA["Mesa Gallium d3d12<br/>OpenGL 4.6 + VA-API"]
    APPS["GNOME Shell (optional), OpenGL apps,<br/>grd-vaenc-next encoder helper"]
    APPS --> MESA --> RT --> UMD --> DXG
  end
  DXG <-->|VMBus GPU paravirtualisation| KMD
```

- The GPU is **partitioned, not passed through**: the host keeps using it, and no PCIe device assignment
  (DDA) is involved. Microsoft's supported GPU partitioning targets specific data-centre GPUs on Windows
  Server; this project runs on a consumer Radeon under Windows 11 and is not a Microsoft-supported
  configuration (see [prior art](prior-art.md#microsoft-gpu-partitioning-documentation)).
- The guest kernel driver is dxgkrnl from Microsoft's WSL2 kernel, packaged as DKMS
  (staralt/dxgkrnl-dkms, as installed by Mirage). The proprietary user-mode files come from the user's own
  host and are never redistributed by this project.
- **Video encode needs `libamdenc64.so`.** With only `amdxc64.so` in the driver directory, the Mesa D3D12
  VA-API driver offers decode only. The helper therefore runs with `libamdenc64.so` bind-mounted into the
  D3D12 driver-store directory (see [Process model](#3-process-model-and-fault-handling)).
- **`GALLIUM_DRIVER=d3d12` is never set globally.** gnome-remote-desktop crashes when it inherits it, and a
  console session on `hyperv_drm` cannot present with D3D12. The variable is set only for the helper
  process and, optionally, for the headless GNOME Shell through a probing drop-in.

### Scoped GPU desktop rendering (optional)

A user drop-in for `org.gnome.Shell@.service` runs `gpupv-shell-env` before each Shell start. It writes
`GALLIUM_DRIVER=d3d12` into an environment file only if all of these hold: no kill-switch file, no seat
(console) session, `/dev/dxg` and the D3D12 runtime present, fewer than 2 Shell starts in the last 180 s,
and a live `eglinfo` probe reports a D3D12 renderer. Otherwise the file stays empty and the Shell renders
on the CPU as before. A separate drop-in (`50-no-d3d12.conf`) unsets the D3D12 variables for
gnome-remote-desktop. Files are in [`guest/desktop-gpu/`](../guest/desktop-gpu/).

## 2. Hardware RDP encoding data path

### Why not the stock GNOME Remote Desktop hardware path

Upstream GNOME Remote Desktop has its own hardware encoding (VA-API and Vulkan with dma-buf zero-copy;
hardware AVC444 since 48.rc; AMD re-enabled in 50.2). It needs a working EGL/Vulkan device on a render
node and dma-buf import of the screencast buffers on the same device. In this GPU-PV guest the render node
is `vgem`, the GPU is reachable only as D3D12 through `/dev/dxg`, grd crashes if it inherits
`GALLIUM_DRIVER=d3d12`, and without it grd's EGL initialisation fails. Stock grd 50.2 therefore receives
CPU-accessible (MemFd) frames and sends RFX Progressive. This is an observation on this stack, not a
statement about upstream on native GPUs.

### What this project does instead

```mermaid
flowchart TD
  M["Mutter / GNOME Shell<br/>(CPU- or GPU-rendered)"] -->|"PipeWire ScreenCast<br/>MemFd BGRX frames + damage"| V
  subgraph D["gnome-remote-desktop daemon (patched 50.2)"]
    V["Software view creator<br/>damaged regions: BGRX → YUV<br/>AVC444v2: split into main + aux 4:2:0 views"]
    SHM[("Sealed memfd<br/>persistent NV12 main + aux pictures")]
    ES["Encode session<br/>(x264 backport, MR !433)<br/>+ hardware helper client"]
    X["x264 (in-process)<br/>fallback encoder"]
    V -->|"writes in place"| SHM
    V --> ES
    ES -.->|"no helper / failure"| X
  end
  ES -->|"8-byte request over socketpair (fd 3)"| H
  SHM -->|"read-only fd (fd 4)"| H
  subgraph HB["bubblewrap (bind-mounts libamdenc64.so)"]
    H["grd-vaenc-next helper<br/>raw libva encoder core<br/>reference scheme 2, self-check"]
  end
  H -->|"VA-API"| MD["Mesa d3d12 VA driver"] --> DX["D3D12 → /dev/dxg → host AMD encoder"]
  H -->|"48-byte response + Annex B access unit"| ES
  ES --> RDP["RDPGFX AVC420 / AVC444v2<br/>→ RDP client"]
  X --> RDP
```

Key points:

- **Shared memory staging, not zero-copy.** The daemon converts damaged regions on the CPU into
  persistent NV12 pictures that already live in a memfd. The helper maps that memfd and uploads the picture
  to a VA surface. There is no extra per-frame copy between daemon and helper, but there are CPU copies
  (capture → YUV conversion → VA upload). No GPU graphics interop between Mutter, grd and the encoder is
  needed, which is why the same path works for CPU-rendered and GPU-rendered desktops.
- **One H.264 stream for both AVC444v2 views.** Main and auxiliary pictures go through the same encoder
  and form one stream; the RDP client decodes both with a single decoder. This is H.264-compatible 4:2:0
  coding of two views, not native 4:4:4 hardware encoding.
- **The D3D12 environment exists only in the helper.** `GALLIUM_DRIVER=d3d12` /
  `LIBVA_DRIVER_NAME=d3d12` are set for the helper process only.
- **Constant QP 22, no B-frames**, the same as grd's own VA-API session; the H.264 level is chosen from
  the real picture rate (5.1 / 5.2 for AVC444v2 at 1080p / 1440p).
- **Stream-level selection.** `gpupv-ctl avc444` enables AVC444v2 (hardware), `avc420` hardware AVC420
  only, `software` x264 only, `rollback` the stock daemon. The client still negotiates what it supports.

### Copy budget at 2560×1440

This table follows the software view path for CPU-accessible PipeWire MemFd
frames. Byte counts are image payloads before stride padding. They describe
a full update and omit time spent comparing frames for damage.

| Stage | Source and destination | Payload at 1440p | Executor | Scope |
|---|---|---:|---|---|
| Capture | Mutter render target to PipeWire BGRX MemFd | 14,745,600 bytes | Mutter | Whole frame |
| Wrap capture | Mapped PipeWire MemFd to daemon local-buffer view | 0 copied bytes | GRD | Shared mapping |
| Colour conversion | BGRX to the main NV12 picture and, in AVC444v2, the auxiliary NV12 picture in the sealed memfd | 5,529,600 bytes written per view | GRD | Damage regions |
| Hand off a picture | Daemon NV12 memfd to the read-only helper mapping | 0 copied bytes | GRD and helper | Shared mapping |
| VA upload | Helper NV12 mapping to the mapped VA image | 5,529,600 bytes per submitted picture | Helper | Full picture |
| Driver staging | Mapped image staging data to the encoder input surface during unmap | Driver-specific | Mesa | Measure on the target driver |
| Upload synchronisation | 16×16 surface readback to a VA image | 384 bytes of NV12 payload, excluding driver padding and synchronisation | Helper and Mesa | Readback region |
| Coded payload | VA coded segments to helper output buffer, then the helper socket to GRD | Encoded picture size | Helper, socket and GRD | Submitted picture |

The CPU capture wrapper, damage conversion and VA upload live in
`grd-local-buffer-wrapper-rdp.c`, `grd-encode-session-x264.c` and
[`vaenc-core.c`](../encoder/helper/vaenc-core.c). The current helper uses
`vaDeriveImage` and mapped writes. The NV12 conversion already targets
persistent shared pictures. A damage-limited VA upload requires the
destination surface to retain every unchanged pixel for the selected view.
Check that contract and preserve the synchronisation readback before testing
an upload change.

### Profiling procedure

Measure the isolated 1440p AVC444v2 target. Repeat scrolling text and video
three times each with the same renderer, settings, client and workload
duration. Profile the daemon and each helper with user-level `perf record`,
and record encode times and delivered FPS alongside the call graphs. A
recycled helper changes PID, so identify the sampled generation in the
capture. Compare the CPU share for conversion, upload, synchronisation and
encode before choosing a copy to remove.

The reference guest's user-level `perf stat -e task-clock -- true` probe was
denied with `perf_event_paranoid=4`. The table is derived from source. Stage
timing and any performance claim need a guest with working user-level
profiling.

### The helper protocol (version 3)

- `argv`: width, height, fps, QP, render node, pictures per frame (1 or 2), reference scheme.
- fd 3: stream socket. fd 4: **read-only** descriptor of the picture memfd (NV12 main, then NV12 aux).
- Request: `{magic, flags}`; flag bit 0 forces an IDR picture, bit 1 selects the auxiliary view.
- Response: 48-byte header (status, size, keyframe flag, open-fd count, fd limit, …) followed by the
  Annex B access unit with SPS/PPS before every IDR.
- The first response (size 0) is the ready message. It carries the protocol version, feature bits and the
  reference scheme actually in use, so the daemon can verify what the helper runs.

## 3. Process model and fault handling

The helper exists because the driver stack is unreliable in two measured ways:

- **Rare hang.** The D3D12 video encoder waits on GPU fences without a timeout. If a job is lost, the
  wait never returns (observed in 2 of 5 standalone 60,000-frame stress runs of an earlier helper; the root
  cause in Mesa, the AMD driver or the GPU-PV transport is not identified).
- **fd leak.** Mesa 26.0.x's d3d12 encoder leaks one fence and its eventfd per encoded picture (measured:
  helper fds grow exactly 1 per picture).

A thread inside grd that blocks in the driver cannot be interrupted; a child process can be killed.

```mermaid
stateDiagram-v2
  [*] --> X264Only: session starts
  X264Only --> Starting: spawn helper (async, never blocks)
  Starting --> Hardware: ready message verified, switch on a main view, first picture = verified IDR
  Starting --> Backoff: init failure / 5 s init timeout
  Starting --> Disabled: protocol mismatch or unsupported size
  Hardware --> Hardware: picture ≤ 0.5 s, output self-checked
  Hardware --> Recycling: 100,000 pictures or open fds ≥ ½ fd limit
  Recycling --> Hardware: new helper ready → switch on main view, old helper killed (no x264 picture needed)
  Hardware --> Backoff: timeout (0.5 s) / crash / bad output → SIGKILL helper, x264 IDR for the same picture
  Backoff --> Starting: retry after 10, 20, 40, 80 s
  Backoff --> Disabled: 5 failures without a healthy helper in between
  Disabled --> [*]: x264 for the rest of the session
  note right of Backoff: x264 encodes meanwhile; the RDP session stays connected
```

Mechanisms, as implemented (`grd-encode-session-x264.c`, `grd-avc-hw-helper.c`, `grd-vaenc-next.c`):

| Mechanism | Detail |
|---|---|
| Separate process | Spawned with `GSubprocess`; started asynchronously; x264 (or the previous helper during recycling) encodes until it is ready. |
| Watchdog | 0.5 s deadline per picture (main or aux); 5 s for initialisation. On expiry the helper is killed with SIGKILL. |
| Asynchronous reaping | Killing never blocks: GLib's child watch reaps the helper later, even if it is stuck in an uninterruptible driver call. |
| Orphan prevention | The helper sets `PR_SET_PDEATHSIG=SIGKILL` itself (bubblewrap's own die-with-parent does not cover a stopped helper); the daemon kills only the process it spawned, so the wrapper must `exec`. |
| Fallback with correct decoder state | The failed picture is re-encoded by x264 as an **IDR**, because the client's reference state no longer matches x264. Every new helper starts with an IDR. A helper that failed before delivering anything did not change the decoder state, so no extra IDR is forced. |
| IDR verification | The keyframe flag is what the helper requested, not proof. For a requested IDR the daemon requires an SPS and a first slice NAL unit of type 5; otherwise the helper is treated as broken. |
| Bitstream self-check | The helper parses every coded picture's slice header up to `dec_ref_pic_marking` and compares it with what it requested (frame_num, reference list modification, MMCO). A mismatch ends the helper (status −16) and triggers fallback. |
| Output limits | Pictures over 64 MiB, size 0 and protocol errors count as failures; surfaces above 4096×4096 are encoded with x264 from the start. |
| Retry policy | Back-off 10 s, 20 s, 40 s, 80 s; hardware encoding is disabled for the session after 5 failures without a healthy helper (5,000 pictures, or retired by recycling) in between. Initialisation failures never reset the counter. |
| Sealed shared memory | The picture memfd is sealed against shrink/grow (`F_SEAL_SHRINK`, `F_SEAL_GROW`, `F_SEAL_SEAL`) so a misbehaving helper cannot make the daemon take SIGBUS, and the helper receives a read-only descriptor reopened through `/proc/self/fd`, so it cannot write into the pictures. |
| Recycling | The helper reports its open-fd count; it is replaced at 100,000 pictures (default, `GRD_AVC_HW_RECYCLE_FRAMES`) or when its fds reach half its fd limit (`GRD_AVC_HW_RECYCLE_FDS` overrides). The new helper is started in the background and switched in on a main view; the old one keeps encoding until then. A helper that is no longer replaceable (hardware disabled) is retired at its threshold instead of leaking until it fails. |
| Upload race mitigation | After every upload the helper reads back a 16×16 block (`vaGetImage`) to force completion of the staging copy; an earlier glitch was traced to a probable unfenced copy in Mesa 26.0.8 (inferred, not proven). |

**Isolation is for resilience, not security.** bubblewrap is used to bind-mount `libamdenc64.so` without
root (Ubuntu allows unprivileged bubblewrap through its stock AppArmor profile, while plain `unshare -Urm`
is denied under the systemd user manager). The helper still sees the whole file system (`--dev-bind / /`).
The sealed, read-only memfd limits what a misbehaving helper can do to the daemon; it is not a sandbox and
must not be relied on as a security boundary.

### AVC444v2 reference management (scheme 2)

AVC444v2 sends a main view (luma + subsampled chroma) and, when colour detail changed, an auxiliary view
(the remaining chroma samples) as pictures of one H.264 stream. With a single reference (scheme 0, the
structure of grd's own VA-API session) a picture of one view must predict from the other view, which costs
about an IDR picture per view switch. Scheme 2 keeps one reference per view:

- **Main pictures** are plain P pictures that predict from the last main picture, a short-term reference,
  using the default reference list and sliding-window marking.
- **Aux pictures** predict from the last aux picture, kept as a **long-term** reference
  (`LongTermFrameIdx 0`): the aux slice carries a reference list modification (`idc 2`,
  `long_term_pic_num 0`) and marks itself long-term (MMCO 6; MMCO 4 once per IDR period).
- Only one active reference per picture: the driver hangs with two active references, ignores
  `idc 0` and the IDR `long_term_reference_flag`, and does not honour non-reference P pictures. These
  restrictions shaped the scheme.
- **frame_num wrap-around.** `log2_max_frame_num` is 8. If one view is idle for ≥ 255 pictures of the other
  view, its short-term reference would collide with a reused frame_num (an H.264 7.4.3 violation). The core
  unmarks such a reference (MMCO 1) at age MaxFrameNum − 1; the next picture of that view predicts once from
  the other view.
- **Safe IDR boundaries.** A new helper starts with an IDR and is only switched in on a main view, so the
  client never has to resynchronise on an auxiliary picture.

Long-term references and per-view prediction are well-known H.264 tools (and are used by other AVC444
encoders, see [prior art](prior-art.md)). The work here is the implementation for this driver and its
validation. In this release `gpupv-ctl avc444` always configures scheme 2 (`GRD_AVC_HW_REF_SCHEME=2` in its
managed `encoder.conf`); the other schemes in the code are engineering options, not a supported setting. A
selectable scheme is planned for V1.1 ([ROADMAP](../ROADMAP.md)); until then, use `gpupv-ctl avc420` if a
client mishandles AVC444v2.

### Optional helper confinement

The helper reads pixels from a sealed shared-memory file and responds on an
inherited control socket. It needs the local render node, `/dev/dxg`,
system libraries and the AMD and D3D12 libraries mounted by the wrapper.
Network connections, user files and debugger attachment are outside
its job. A confinement profile needs to retain inherited socket I/O
and the required device and library access while denying new network
connections, unrelated home-directory access and ptrace.

Bubblewrap keeps the AMD driver mount private to the helper and ties
the helper's lifetime to the daemon (bwrap stays its parent; the helper
also sets `PR_SET_PDEATHSIG`). The optional legacy AppArmor profile only permits the namespace
wrapper to create its user namespace. See the
[parser check and standalone trace](../benchmarks/validation/helper-confinement/README.md)
for the observed requirements and the remaining enforcement checks.

## 4. Deployment, mode switching and rollback

All of it is user-level (`systemctl --user`, no sudo). The live unit is changed only through `gpupv-ctl`,
which writes one drop-in (`60-gpupv.conf`) and `~/.config/gpupv/encoder.conf`. Snapshots of the daemon and
helper live in `~/.local/lib/gpupv/<version>` with atomic `current` / `previous` links. Unrelated drop-ins
such as `50-no-d3d12.conf` are preserved.

```mermaid
stateDiagram-v2
  [*] --> Stock
  Stock --> Checking: gpupv-ctl avc444 or avc420 or software
  Checking --> Stock: prerequisites fail (exit 3, nothing changed)
  Checking --> Switching: lock taken (a concurrent switch exits 4)
  Switching --> Custom: restart ONLY the grd unit, health check OK (exit 0)
  Switching --> Previous: health check fails → restore previous config (exit 5)
  Previous --> Stock: previous also fails → stock (exit 6)
  Custom --> Checking: another mode switch
  Custom --> Stock: gpupv-ctl rollback (manual)
  Custom --> CrashLoop: daemon fails to start repeatedly
  CrashLoop --> Stock: StartLimitBurst=4 reached → OnFailure=gpupv-auto-rollback.service
```

The health check after every switch requires: unit active and stable for 10 s with unchanged main PID and
restart count; port 3389 listening and owned by the unit; the process is the snapshot daemon; an
unauthenticated RDP X.224/TLS negotiation probe succeeds (no credentials are sent); no fatal journal lines.

Verified on the live reference machine: all four modes were switched, manual rollback worked, and a
provoked crash loop (`gpupv-ctl test-rollback`) ended with the stock daemon running about 13–14 s later.
`gpupv-ctl` was validated with an empty environment (`env -i`), as over a non-interactive SSH session; a real
SSH login was not tested. Command reference: [installation](installation.md) and
[rollback](rollback.md).

## 5. Source layout

| Path | Content |
|---|---|
| [`patches/gnome-remote-desktop/`](../patches/gnome-remote-desktop/) | Patch series against GNOME Remote Desktop 50.2: x264 encode session backport (MR !433, Cong Zhang) and the hardware helper client |
| [`patches/clipboard/`](../patches/clipboard/) | Ten clipboard commits, a separate series |
| [`encoder/helper/`](../encoder/helper/) | `grd-vaenc-next` helper, encoder core, wrappers, model checker and test tools |
| [`deploy/`](../deploy/) | `gpupv-ctl`, `install.sh`, preflight, auto-rollback unit, test suite |
| [`guest/`](../guest/) | Guest provisioning and scoped GPU desktop rendering |
| [`host/`](../host/) | Windows host preflight and VM GPU-partition configuration |
| [`tests/`](../tests/), [`benchmarks/`](../benchmarks/) | Harnesses and sanitised results |
