# tests/ — RDP-level test harnesses

These are the harnesses that produced the pixel-correctness, fault-injection, recovery and clipboard results.
They are research-grade scripts written for one reference machine; they are published so the results can
be traced and re-run, not as a turnkey test suite. The deployment kit's own tests are in `deploy/tests/`, the
helper's standalone encoder tests in `encoder/helper/tools` and `encoder/helper/tests`.

## Safety: they never touch production

- Every harness starts its **own** gnome-remote-desktop instance in a private headless GNOME Shell on a test
  port (3391; `fastinfra` instances 3401/3402; clipboard rig 3392) and connects a FreeRDP client to it.
  Nothing talks to `gnome-remote-desktop-headless.service` or port 3389; `systemctl --user` is used only for
  read-only `is-active` logging and `systemd-run --user` transient units (`svc/svc-run.sh`).
- Every harness that starts a daemon or client sources `lib/test-env.sh`, which refuses to run (exit 97)
  unless `GPUPV_WORK`, `RDP_TEST_PASSWORD_FILE` and `GRD_TEST_DATA_DIR` are set, refuses port 3389
  (`GPUPV_TEST_PORT`), refuses a `GRD_TEST_DATA_DIR` equal to your real `$XDG_DATA_HOME`, and refuses a
  password file inside the real grd data directory. `fastinfra/fpix_fast.sh` additionally refuses
  `PORT=3389/3392` (original guard).
- The clipboard rig's `setup-instance.sh` refuses to run unless the GSettings backend is `keyfile` and
  `XDG_DATA_HOME` is not the real data dir (it writes test credentials with `grdctl`).
- Fault injection signals only processes the harness started (descendants of the test daemon PID).

## Required environment

| Variable | Meaning |
|---|---|
| `GPUPV_WORK` | work tree with the builds and outputs, in the reference layout: `build/grd-next/` (patched daemon build), `helper-next/` (helper + wrappers + `helper-ns.conf`), `prefix-freerdp/` (FreeRDP 3 with `sdl-freerdp`), `results/`. |
| `GRD_TEST_DATA_DIR` | `XDG_DATA_HOME` of the test daemon: its `gnome-remote-desktop/` holds the **test** RDP credentials and TLS certificate (create with `grdctl --headless rdp set-credentials/set-tls-cert/set-tls-key` under that `XDG_DATA_HOME`). |
| `RDP_TEST_PASSWORD_FILE` | file with the test account's password |
| `RDP_TEST_USER` | test account name (default `gputest`) |
| `CLIP_TEST_ROOT` | clipboard rig work dir (`prefix-<variant>/`, `run/`, `config/`, `grd-test-data/`, `results/`, `tests/png2dib/` input images); `clipboard/harness/setup-instance.sh` creates the test credentials there |

Credentials, certificates and the original work trees are not part of the repository.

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
