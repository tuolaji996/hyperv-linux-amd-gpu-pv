# encoder/ — out-of-process hardware H.264 helper (`grd-vaenc-next`)

`encoder/helper/` is the helper process that the patched gnome-remote-desktop (see
`patches/gnome-remote-desktop/`) starts for hardware AVC420 / AVC444v2 encoding through Mesa's D3D12 VA-API
driver. The daemon-side client (`src/grd-avc-hw-helper.c`, `src/grd-encode-session-x264.c`) lives in the
patch series; this directory holds the helper, its wrappers, and its standalone test tools.

The helper is a **separate process for resilience** (a hung or crashing driver cannot take the RDP session
down; the daemon falls back to x264). It is not a security boundary. Frames reach it through a sealed
shared-memory buffer the helper maps read-only; this is CPU staging, not zero-copy.

## Layout

| Path | What |
|---|---|
| `helper/grd-vaenc-next.c` | process main: protocol v3, fd counting, watchdog-friendly request loop |
| `helper/vaenc-core.[ch]` | raw libva H.264 encoder, per-view reference schemes 0–3, bitstream self-check |
| `helper/vaenc-h264.h` | SPS/PPS/slice-header writer (ref-list modification, MMCO, long-term marking) |
| `helper/build.sh` | builds `grd-vaenc-next` and `grd-vaenc-next-testing` (`--out DIR`, `--sysroot DIR`, `--print-deps`) |
| `helper/helper-bwrap.sh` | production wrapper: bubblewrap bind-mounts the locally sourced `libamdenc64.so` into the D3D12 driver-store dir |
| `helper/helper-ns.sh` | alternative wrapper (`unshare -Urm`); denied under `systemd --user` on stock Ubuntu 26.04 unless an AppArmor profile allows it (`deploy/apparmor/`) |
| `helper/helper-ns.conf.example` | template for the machine-specific `helper-ns.conf` (`AMD_SO_DIR`, `DRIVER_STORE_DIR`) — must be filled in per machine |
| `helper/tools/` | `vaenc-seq` / `vaenc-check` (encode a plan, decode with FFmpeg in strict mode, compare every picture), plan generator, long-run and matrix scripts |
| `helper/tests/` | `helper_test.py` (drives the helper through the real process protocol, as grd does), `grd-client-test.c` (grd's unchanged client code against the helper), `model/` (GPU-free decoder-model regression test of the reference logic) |
| `helper/data/testpage_*.png` | synthetic test pages (headless-Chromium renderings of `tests/pix/testpage.html`; no desktop content) used as encoder input by the tools |

No binaries, no proprietary libraries and no machine-specific configuration are shipped.

## Build

```
encoder/helper/build.sh --out "$OUT"                    # needs gcc + libva-dev (build.sh --print-deps)
encoder/helper/build.sh --out "$OUT" --sysroot "$SR"    # headers from extracted -dev packages (reference build)
cp encoder/helper/helper-ns.conf.example "$OUT/helper-ns.conf" && $EDITOR "$OUT/helper-ns.conf"
```
`$OUT` then is a complete helper directory for `deploy/install.sh`.

Verified (see the release review report): building the repository copy out of tree produces a
`grd-vaenc-next` whose stripped image (`objcopy --strip-all --remove-section=.note.gnu.build-id`) is
byte-identical to the deployed helper (sha256 of the unstripped deployed file `ee6134db…c021`); the
`-testing` variant likewise matches. Only comments, paths in build scripts and the copyright/SPDX header
lines differ from the deployed source tree.

Test tools: `GRD_SRC=<patched grd>/src helper/tools/build.sh`, `GRD_SRC=… GRD_BUILD=<meson build dir>
helper/tests/build-client-test.sh`, `helper/tests/model/build.sh && helper/tests/model/run_model.sh 20000 1`
(the model test needs no GPU). The GPU tools need the helper namespace (`tools/ns.sh` + `helper-ns.conf`) and
an FFmpeg CLI (`FFMPEG=…`); results go to `$RESULTS_DIR` (default `encoder/helper/results/`). The pairs files
`data/pairs_*.bin` used by `helper_test.py` are not shipped (0.7–1.3 GB); regenerate them with
`vaenc-seq --dump-pairs`.

## Thresholds and constants (from the code)

Daemon side — file paths are inside the patched gnome-remote-desktop tree (tag 50.2 + `patches/gnome-remote-desktop/`,
line numbers identical with and without `patches/clipboard/`):

| Constant | Value | Where | Meaning |
|---|---|---|---|
| `HW_HELPER_PICTURE_TIMEOUT_US` | 0.5 s | `src/grd-encode-session-x264.c:93` (used :819) | watchdog: deadline for one picture (main or aux view); on expiry the helper is killed and the picture is encoded with x264 |
| `HW_HELPER_RETRY_DELAY_US` | 10 s | `src/grd-encode-session-x264.c:95` | first retry delay after a helper failure; doubled per failure (`<< MIN(n-1, 4)`, :498) → 10 s, 20 s, 40 s, 80 s |
| `HW_HELPER_MAX_FAILURES` | 5 | `src/grd-encode-session-x264.c:96` (used :492) | the 5th consecutive failure disables the helper for the session (x264 from then on) |
| `HW_HELPER_HEALTHY_PICTURES` | 5,000 | `src/grd-encode-session-x264.c:101` (used :832) | a helper that encoded this many pictures (or is retired by recycling) resets the failure counter |
| `HW_HELPER_DEFAULT_RECYCLE_PICTURES` | 100,000 | `src/grd-encode-session-x264.c:109` (used :1347) | proactive helper replacement after this many pictures (override `GRD_AVC_HW_RECYCLE_FRAMES`) |
| `HW_HELPER_MIN_RECYCLE_PICTURES` | 100 | `src/grd-encode-session-x264.c:110` | lower bound for the override |
| recycle fd threshold | `fd_limit / 2` | `src/grd-encode-session-x264.c:672-675` | recycle when the helper's open fds reach half its `RLIMIT_NOFILE` soft limit (override `GRD_AVC_HW_RECYCLE_FDS`) |
| `HW_HELPER_MIN_RECYCLE_FDS` | 256 | `src/grd-encode-session-x264.c:111` | lower bound for the fd override |
| `HW_HELPER_MAX_SURFACE_SIZE` | 4096 | `src/grd-encode-session-x264.c:113` (used :616) | larger surfaces are not sent to the helper (D3D12 encoder `EncMaxPictureWidth/Height`) |
| `HW_HELPER_DEFAULT_DUAL_FRAME_INTERVAL_MS` | 1000 ms | `src/grd-encode-session-x264.c:91` (used :1261-1270) | with reference scheme 0 only: at most one aux-carrying frame per interval (`GRD_AVC_HW_DUAL_FRAME_INTERVAL_MS`; `GRD_AVC_HW_DUAL_FRAMES=1` disables the limit) |
| `HW_HELPER_DEFAULT_REF_SCHEME` | 2 (per-view refs, long-term aux) | `src/grd-encode-session-x264.c:90` | `GRD_AVC_HW_REF_SCHEME=0..3`; AVC420 always uses scheme 0 |
| `CONSTANT_QP` | 22 | `src/grd-encode-session-x264.c:54` | constant QP (same as upstream's VA-API session) |
| `N_SRC_SURFACES` | 8 | `src/grd-encode-session-x264.c:48` | up to four AVC444 frames in flight |
| latency histogram | 50 µs buckets to 50 ms, 1 ms buckets to 2 s | `src/grd-encode-session-x264.c:119-122` | constant-memory per-session encode-latency statistics |
| `HELPER_INIT_TIMEOUT_US` | 5 s | `src/grd-avc-hw-helper.c:60` (used :441) | helper must send its ready response within 5 s of spawn |
| `HELPER_MAX_PICTURE_SIZE` | 64 MiB | `src/grd-avc-hw-helper.c:61` (used :563) | a response with size 0 or above 64 MiB is rejected as a protocol error |
| `HELPER_STATUS_UNSUPPORTED` | −20 | `src/grd-avc-hw-helper.c:53` | init status "size exceeds encoder limits": no retry |

Environment switches read by the daemon: `GRD_AVC_HW_HELPER` (helper/wrapper path; unset = x264 only),
`GRD_AVC_HW_AVC420`, `GRD_AVC_HW_REF_SCHEME`, `GRD_AVC_HW_RECYCLE_FRAMES`, `GRD_AVC_HW_RECYCLE_FDS`,
`GRD_AVC_HW_DUAL_FRAMES`, `GRD_AVC_HW_DUAL_FRAME_INTERVAL_MS`, `GRD_AVC_HW_RENDER_NODE`
(`src/grd-encode-session-x264.c:73-79`, `src/grd-avc-hw-helper.c`).

Helper side (this directory):

| Constant | Value | Where | Meaning |
|---|---|---|---|
| `FD_COUNT_INTERVAL_S` | 5 s | `helper/grd-vaenc-next.c:107` (thread :196) | open-fd count refresh, reported in every response (`n_open_fds`) |
| fd soft limit | raised to the hard limit | `helper/grd-vaenc-next.c:207-220` | so the known per-picture eventfd growth does not hit the soft limit before the daemon recycles at half of it |
| `GRD_VAENC_DIE_WITH_PARENT` | `PR_SET_PDEATHSIG=SIGKILL` | `helper/grd-vaenc-next.c:276-285` | set by `helper-bwrap.sh`; the helper dies with its wrapper even when stopped |
| shared memory | mapped `PROT_READ` | `helper/grd-vaenc-next.c:317` | the daemon passes a sealed memfd, read-only for the helper |
| `HELPER_STATUS_SELF_CHECK` | −16 | `helper/grd-vaenc-next.c:98` | the driver's slice header differs from the requested one → helper exits, daemon falls back |
| `qp` / `fps` argument range | 0–51 / 0–1000 | `helper/grd-vaenc-next.c:297` | argument validation |
| `VENC_LOG2_MAX_FRAME_NUM` | 8 (frame_num wraps at 256) | `helper/vaenc-core.h:68` | frame_num wrap-around handling in schemes 1–3 |
| `VENC_N_RECON` / `VENC_MAX_REFS` | 4 / 3 | `helper/vaenc-core.h:69-70` | reconstructed surfaces / references incl. the current picture |
| `VENC_MAX_MODS` / `VENC_MAX_MMCOS` | 2 / 6 | `helper/vaenc-h264.h:188-189` | ref-list modifications / MMCO operations per slice header |
| coded buffer | `mbs * 400 + 4096` bytes | `helper/vaenc-core.c:172` | per-picture coded buffer size |

Not in this repository's code but relevant: the 64-megapixel clipboard limit is
`MAX_PNG_TO_DIB_PIXELS = 64 * 1024 * 1024` pixels in `src/grd-clipboard-rdp.c:898` (clipboard series), and the
client-format wait was raised to `MAX_FORMAT_DATA_WAIT_TIME_MS = 14000` (`src/grd-clipboard-rdp.c:39`, used
:767; upstream 50.2 waits `MAX_WAIT_TIME_MS = 4000`). Service-level thresholds (start limit, port wait, health
check) are documented in `deploy/README.md`.

## Known driver issues the helper works around

- Mesa 26.0.x's d3d12 video encoder leaks one fence and its eventfd per encoded picture → fd monitoring and
  proactive recycling (above). Fixed upstream in Mesa 26.1.0 and later by commit `9f4d3267c9c1`
  ("d3d12: Fix video fence leak and double assign", [MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)); not in the 26.0 branch that
  Ubuntu 26.04 ships, so recycling stays on.
- The d3d12 encoder waits on GPU fences without a timeout; a rare lost job would hang the encoder → the
  0.5 s per-picture watchdog, kill, x264 fallback, retry with back-off. Commit `42f636bee954`
  ("d3d12/video: Don't reset batches in fence_wait", [MR !43005](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43005), Mesa 26.1.8 and later) fixes a race
  in that wait; whether it also removes the hang seen here has not been tested.
