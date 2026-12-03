# tests/ — RDP-level test harnesses

Run the regression suite from the repository root.

| Tier | Command | What it runs | Expected time |
|---|---|---|---|
| CI | `tests/run.sh ci` | GPU-free rollback and production-refusal checks, clipboard conversions, encoder reference model and the RDP/TLS probe against mock daemons | Seconds after dependencies are installed |
| GPU | `tests/run.sh gpu` | Software AVC444v2, hardware AVC420 and hardware AVC444v2 at 1080p and 1440p, SIGSTOP and SIGKILL recovery, helper recycling and a 10-minute workload followed by idle | Under 30 minutes on the reference VM |
| Full | `tests/run.sh full` | CI and GPU tiers, the long reference model, release throughput and RFX comparisons, the 31-minute soak and standalone latency and stability runs | Several hours on the reference VM |

Each named check prints a status and elapsed time. Any failure makes the tier exit
nonzero. A check that reports a missing optional prerequisite exits with a skipped
status. To accept that specific skip, pass `--allow-skip CHECK`. For example, the
original engineering driver-hang stress program and historical prototype builds were
never published, and the live-client and production-rollback captures need an
operator. The full tier reports those collectively as `historical-evidence`. Set
`GPUPV_HELPER_FIXTURES` to a local directory with the original `pairs_1080.bin` and
`pairs_1440.bin` input files to run `standalone-hardware`. The published [final](../benchmarks/final/RESULTS.md)
and [engineering](../benchmarks/engineering/README.md) reports list the source procedures
for the other historical experiments.

`thresholds.json` records the origin and margin for each PSNR, recovery, fd and RSS
bound. The pixel check uses the aligned screenshot four seconds after motion stops.
The fault check measures the return to hardware encoding from delivery of the signal.
The recycling check uses completed replacement helpers, which makes descriptor growth
comparable across drivers with and without the Mesa eventfd fix.

## CI dependencies

Install the packages listed in [the CI workflow](../.github/workflows/tests.yml)
on a build machine. The clipboard converter covers supported WinPR paths and uses
generated PNGs to exercise the patched daemon's PNG-to-DIB conversion code. It
reports known WinPR conversion limitations as `XFAIL` and exits nonzero for other
failures. The RDP probe runs both mocks on a private D-Bus session and binds to a
kernel-assigned loopback port.

## Prepare a GPU test work tree

`tests/setup-work-tree.sh` uses the repository's two build scripts to create the
daemon and helper in a dedicated directory. It leaves service installation to the
deployment workflow. Use `--sysroot DIR` if you already have the user-level build
dependencies from [the installation guide](../docs/installation.md#8-build-the-daemon-and-the-helper-user-level).
Use `--source DIR` to clone a local upstream repository with the pinned tag.

```bash
export GPUPV_WORK="$HOME/gpupv-test-work"
tests/setup-work-tree.sh --work "$GPUPV_WORK" --helper-conf /path/to/test-helper-ns.conf
```

The helper configuration uses the paths to the AMD libraries already available
in your guest. See [the template](../encoder/helper/helper-ns.conf.example).
Install or point to an SDL FreeRDP 3 client, Chrome, GNOME Shell, PipeWire and the
GStreamer PipeWire plugin, plus Python's GI, Pillow and NumPy. The GPU tier uses
client packages and host-sourced libraries already available on the guest.

Create an isolated test account credential and let the runner generate a throwaway
TLS certificate in its private settings directory.

```bash
umask 077
export GRD_TEST_DATA_DIR="$GPUPV_WORK/test-data"
export RDP_TEST_PASSWORD_FILE="$GRD_TEST_DATA_DIR/password"
export RDP_TEST_USER=gputest
mkdir -p "$GRD_TEST_DATA_DIR" "$GPUPV_WORK/test-config"
openssl rand -hex 24 > "$RDP_TEST_PASSWORD_FILE"
env XDG_DATA_HOME="$GRD_TEST_DATA_DIR" XDG_CONFIG_HOME="$GPUPV_WORK/test-config" \
  GSETTINGS_BACKEND=keyfile grdctl --headless rdp set-credentials \
  "$RDP_TEST_USER" "$(cat "$RDP_TEST_PASSWORD_FILE")"
tests/run.sh gpu
```

The GPU runner keeps logs and measurements under `$GPUPV_WORK/results/regression.*`
with owner-only access. Sanitise these before sharing, especially any raw daemon
and client logs.

## Safety and environment

The automated RDP harnesses launch their own headless GNOME Shell and GRD processes,
check which daemon owns the test socket before connecting, and use a private D-Bus
session, Wayland runtime directory and keyfile settings. They refuse port 3389 and
production credential paths, including symlinks into those directories. Fault
injection targets helpers descended from the test daemon. Deployment tests require
`GPUPV_REQUIRE_TEST=1` and test-specific targets.

| Variable | Meaning |
|---|---|
| `GPUPV_WORK` | Absolute path to an isolated work tree with a `results/` directory. |
| `GRD_TEST_DATA_DIR` | Private `XDG_DATA_HOME` used by GRD for test account credentials. |
| `RDP_TEST_PASSWORD_FILE` | Absolute path to the test password file. |
| `RDP_TEST_USER` | Test account name, default `gputest`. |
| `GPUPV_TEST_PORT` | Isolated daemon port, default 3391. Port 3389 is refused. |
| `GPUPV_GRD_BIN` | Patched daemon, default `$GPUPV_WORK/build/grd-next/src/gnome-remote-desktop-daemon`. |
| `GPUPV_HELPER_WRAPPER` | Encoder launcher, default `$GPUPV_WORK/helper-next/helper-bwrap.sh`. |
| `GPUPV_FREERDP_BIN` | SDL FreeRDP executable, default `$GPUPV_WORK/prefix-freerdp/bin/sdl-freerdp`. |
| `GPUPV_FREERDP_LIB` | Private FreeRDP library directory, default `$GPUPV_WORK/prefix-freerdp/lib`. |
| `GPUPV_CHROME` | Chrome executable, default `/opt/google/chrome/chrome`. |
| `GPUPV_HELPER_FIXTURES` | Standalone encoder workload input pairs for the full tier. |
| `PIPEWIRE_RUNTIME_DIR` | PipeWire socket directory, default the user runtime directory. |
| `CLIP_TEST_ROOT` | Separate research clipboard rig directory for `clipboard/harness/`. |

The GPU harness still generates shell scripts from path values. Use absolute paths
containing only letters, digits, slashes, dots, underscores and hyphens. Individual
research harnesses retain their documented defaults, including the dedicated
clipboard port 3392 and fast-infrastructure ports 3401/3402.

## Contents

| Dir | What | Used for |
|---|---|---|
| `pix/` | `pixtest.sh` (two private sessions: GPU/CPU server shell + Chrome kiosk on `testpage.html`; client shell with FreeRDP fullscreen), `shot.py`, `compare.py` (per-region PSNR, alignment), `testpage.html`, `page.html`, `anim*.py`, `cfps.py`, region files | settled-picture PSNR (Part B), pixel correctness |
| `fault/` | `fpix.sh` (pixtest + scheduled faults: SIGSTOP/SIGKILL of the helper, fake helpers `h_*.sh`, `tap.py` protocol tap, recycle faults, reconnect, resize), `frdp.sh`, batch/queue runners, `specs*.txt` (the run lists), analysis (`summarize.py`, `agg.py`, `r1.py`, `worstwin.py`, `recycle_gaps.py`) | fault-injection campaign, recovery timing |
| `fastinfra/` | faster variants (readiness polling, parallel instances on 3401/3402), benchmark lock + preflight | the later correctness batches |
| `svc/` | `svc-run.sh` (run a command in the systemd user manager's context, as the service), bwrap parent-death checks | production-context runs |
| `driver/` | `longrun.py`, `hangtest.py`: FFmpeg VA-API encode loops with hang watchdog (private FFmpeg in `$GPUPV_WORK/ff/root`) | early evidence of the driver hang and fd leak |
| `clipboard/harness/` | clipboard rig: private shell + test grd (3392) + GTK4 agent + scripted CLIPRDR client (`cliprobe.c`), `matrix.py`, `smoke.py`, `payloads.py` | clipboard validation matrix |
| `clipboard/unit/` | WinPR conversion tests (`wconv.c`, `conv_tests.py`), PNG→DIB extraction test (`extract.c`) | clipboard unit checks (input PNGs not shipped) |
| `lib/test-env.sh` | the common guard (new in the repository copy) | — |

Changes relative to the original work trees (all recorded in the release review report): hard-coded home
paths replaced by `GPUPV_WORK` / `TESTS_DIR` / `CLIP_TEST_ROOT`; the RDP password file, the test data dir and
the user name come from the environment; temporary paths use `$TMPDIR`; the guard library was added.
