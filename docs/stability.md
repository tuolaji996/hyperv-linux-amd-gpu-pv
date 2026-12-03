# Stability, fault recovery and resource recycling of the hardware RDP encoder

Soak test, fault-injection results, eventfd-leak recycling and the known driver hang of the AMD GPU-PV
hardware H.264 encoder for GNOME Remote Desktop, plus the remaining risks and a test-isolation incident
from development.

Short version: in a 31-minute production-context soak the encoder produced 36,569 hardware pictures with no
failure, timeout or fallback. When the helper is frozen or killed, the RDP client stays connected, the
session continues on x264 and the picture is correct afterwards. The underlying driver problems (an fd leak
and a rare hang) are **contained, not fixed**. A soak of 31 minutes is not proof of unlimited uptime.

## 1. Soak test (final acceptance, 2026-11-29)

Hardware AVC444v2, 1080p, deployed binaries, production service context (`systemd-run --user`, live-session
variables removed), one FreeRDP client connected throughout, default recycling settings.

Workload: 6 cycles of 300 s, then 60 s idle. Each cycle: page scroll 40 s, idle 30 s, test-page animation
40 s, idle 20 s, a 10 Hz red-on-blue counter on a busy background 40 s, a 1 Hz counter 40 s, a GTK animation
window over the page 30 s (window open/close), idle 60 s.

| Metric | Result |
|---|---|
| Duration | 1,860 s (31 min) |
| Hardware pictures encoded | 36,569 (3,512 auxiliary), 174 MB |
| x264 pictures | 5, all at session start before the helper was ready (by design) |
| Helper starts / recycles / failures / timeouts / fallbacks after start | 1 / 0 / 0 / 0 / 0 |
| Client | connected in every 10-s sample; 35,127 frames received, AVC444v2 only |
| Largest client frame gap during activity | 139 ms (idle excluded) |
| First frame after a page switch | 56–140 ms (23 transitions, includes page load) |
| Daemon RSS / fds / threads | 258 → 259 MB / 73 constant / 30 constant |
| Helper RSS / threads | 135 → 137 MB / 6 constant |
| Helper open fds | 1,524 → 36,586: exactly one eventfd per picture (the known leak); nothing else grows |
| Session encode latency | median 13.35, P95 21.5, P99 27.2, max 46.4 ms |
| Settled colour quality, 4 shots over 30 min | coloured text Cb 34.4–35.0 / Cr 34.9–35.3 dB, no drift |
| Shutdown | daemon exited 6 ms after SIGTERM; no leftover processes |

Notes:

- **Pictures are not displayed frames.** An AVC444v2 frame may consist of a main and an auxiliary picture;
  idle periods produce few or none.
- 36,569 pictures is below the 100,000-picture recycle threshold, so no natural recycle happened in this
  run. Recycling was exercised separately (section 3).
- Another RDP session was active on the same VM during the soak (mean 0.13 core).

Earlier, separately labelled soak runs on development builds: a 10-minute AVC444v2 run with 28,736 hardware
pictures and 0 failures (max gap 62 ms), and a 30-minute run of the first AVC420-only prototype with
97,249 hardware frames and 0 helper failures.

## 2. Fault injection

### On the deployed build (encoder + clipboard daemon, bubblewrap wrapper)

Five regression runs, 1080p, CPU-rendered shell, isolated session:

| Run | Fault | Largest gap during motion | Counters | Settled coloured-text chroma Cb/Cr | Client alive |
|---|---|---|---|---|---|
| Hardware AVC444v2 | none | 42 ms | 668 hw pictures, 0 failures | 35.7 / 36.2 dB (terminal text) | yes |
| Hardware AVC444v2, helper **frozen** (SIGSTOP) at 3 s | freeze | **540 ms** | 1 timeout, x264 continues | 35.9 / 36.5 dB | yes |
| Hardware AVC444v2, helper **killed** (SIGKILL) at 3 s | crash | **70 ms** | 1 other failure, x264 continues | 35.9 / 36.5 dB | yes |
| Hardware AVC420 | none | 39 ms | 571 hw pictures, 0 failures | (4:2:0 by design) | yes |
| x264 (software mode) | none | 122 ms | – | 35.8 / 36.4 dB | yes |

A frozen helper costs one stall of about the 0.5 s watchdog plus the fallback; a crash is detected
immediately when the socket closes. In both cases the same picture is re-encoded by x264 as an IDR and the
session continues.

### On the final helper architecture (development rounds 2–3, isolated sessions)

About 70 run directories, including:

| Scenario | Result |
|---|---|
| SIGSTOP of the helper during motion (schemes 0/1/2) | max gap 514–539 ms; picture in band afterwards |
| SIGSTOP exactly during an auxiliary-view request (via a transparent protocol proxy) | 552–565 ms; picture in band |
| SIGKILL during motion | max gap 111 ms |
| Recycling every 150 pictures | 7–9 recycles per run, max gap 72–105 ms, 0 failures |
| Repeated stall every 60 s with recycling every 1,000 pictures (7 min) | each stall about 540 ms; 7 failures, 15 recycles, session alive |
| Disconnect/reconnect with a frozen helper; SIGTERM to the daemon while the helper is frozen | clean shutdown, no leftovers |
| Missing render node (helper init fails) | 4 init failures, x264 continues, picture in band |

### First campaign (earlier helper, round 1)

About 115 runs on the first AVC444v2 helper (libavcodec-based, single reference) covered freeze, crash,
init failure, wrong protocol, freeze during recycle, resize, reconnect and shutdown. In every faulted run the
client stayed connected, the settled picture was as correct as without faults, and no helper process or
shared memory was left behind. Freeze cost 509–603 ms; crash ≤ 72 ms. The campaign found statistics,
process-hygiene, retry-policy and bitrate issues (no picture-correctness issues); these were fixed in the
final architecture.

## 3. Self-healing resources: fd leak and recycling

**The leak.** Mesa 26.0.x's D3D12 video encoder leaks one fence including its eventfd per encoded picture
(confirmed by `strace` stack traces and by helper fd counts that rise exactly with the picture count). It is
fixed upstream in Mesa 26.1.0 and later (commit `9f4d3267c9c1`, [MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)) but not in the Mesa 26.0.8
package of Ubuntu 26.04, which this release targets; the recycling therefore stays on. A possibly related
fence-wait race fix (commit `42f636bee954`, [MR !43005](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43005)) is in Mesa 26.1.8 and later; its effect on the
rare hang has not been tested.

A private-build comparison encoded 10,000 standalone AVC420 pictures on the same VM
with 26.0.8, 26.1.8, and pinned Mesa main. The Ubuntu package added about one FD
per picture. Neither private build showed net descriptor growth in the sample.
The 26.1.8 run showed RSS growth, and repeated long-run fence testing is pending.
See the [measurements and method](../benchmarks/validation/mesa/README.md).

**The mitigation.** The helper reports its open-fd count and fd limit in every response, and raises its soft
fd limit towards the hard limit at start. The daemon replaces it:

- after **100,000 pictures** (default; `GRD_AVC_HW_RECYCLE_FRAMES`, minimum 100), or
- when its open fds reach **half of its fd limit** (`GRD_AVC_HW_RECYCLE_FDS` overrides, minimum 256).

The replacement starts in the background and is switched in on a main view with an IDR; the old helper
keeps encoding until then, so no x264 picture is needed. A recycle is also treated as proof of a healthy
helper (resets the failure counter).

**Validation.**

- In-daemon recycling with short intervals (150, 300, 1,000 pictures): up to 36 recycles in 3 minutes, no
  failures, client gaps around recycle points ≤ 105 ms.
- Standalone helper: 100,000 mixed AVC444v2 pictures with the helper replaced every 25,000 pictures, 0 hangs,
  0 errors; 30,000 AVC420 pictures, 0 hangs, 0 errors.
- Standalone conformance: a 70,000-picture mixed main/aux sequence and a 20,000-picture 1440p sequence decoded
  with 0 decoder errors and no picture below 30 dB.
- The default 100,000-picture threshold itself was not reached in an RDP session during the tests.

## 4. The rare hang (contained, not fixed)

In standalone stress tests of an earlier helper at about 270–300 pictures/s, 2 of 5 runs of 60,000 frames
hung inside the driver (after 13,658 and 22,066 frames); the other 3 completed. The hang is a wait on a GPU
fence that never completes. Whether Mesa, the AMD driver or the GPU-PV transport is at fault is not known.
No natural hang occurred in the final soak or the final long runs.

What the user sees if it happens: one stall of about 0.5 s, then software encoding for at least 10 s (higher
CPU, one IDR bitrate spike), then a new hardware helper. After 5 failures without a healthy helper in between,
the session stays on x264 until reconnect. A helper that is merely slow for more than 0.5 s on one picture
(e.g. heavy host GPU load) is treated the same as a hang.

## 5. Deployment robustness

- All four modes (`avc444`, `avc420`, `software`, `rollback`) were switched on the live reference machine.
- A provoked crash loop ended in an automatic rollback: the custom unit hit `StartLimitBurst=4`,
  `gpupv-auto-rollback.service` removed the drop-in and the stock daemon was running about 13–14 s after the
  test started.
- A second concurrent mode switch is refused with exit code 4.
- `gpupv-ctl` works with an empty environment (`env -i`), as in a non-interactive SSH command. A real SSH
  login session was not tested.

## 6. Test-isolation incident and remediation

During development, the first run of the deployment test suite changed the **production** RDP service
instead of its test units:

- **What happened.** The suite's setup step failed silently (an unmatched shell glob made an install step
  exit under `set -e -o pipefail`), the suite did not check the setup's exit status, the test variables were
  never loaded, and the management tool fell back to its production defaults. It then ran several mode
  switches against the live service, restarting the live daemon and disconnecting a connected RDP client.
  Hardware modes were refused by the prerequisite check, so no experimental encoder ran in production.
- **Fixes (fail closed):**
  - `gpupv-ctl` refuses any unit not named `gpupv-test-*` when `GPUPV_REQUIRE_TEST=1`, which the suite exports
    first.
  - Before every call, the suite independently asserts: test unit name, a test port that is not 3389, a test
    drop-in directory that is not the live one, and mandatory test mode. Any mismatch aborts.
  - A setup failure aborts the suite; the resolved target is written to a transcript first.
  - The suite uses the kit's own copy of `gpupv-ctl`, never the installed one; MainPID lookups can never
    yield 0 or 1.
  - The production daemon's PID is recorded read-only before and after the run. In the corrected suite run it
    was unchanged.
- **Rule for contributors:** every public test tool in this repository must refuse production targets
  (unit name, port, drop-in directory). See [`tests/`](../tests/) and [`deploy/tests/`](../deploy/tests/).

## 7. Honest limits of this evidence

- One host, one GPU, one driver version, one guest; the longest RDP soak is 31 minutes.
- The client in all automated tests was FreeRDP with software decoding. Three real Windows client sessions
  at 2560×1440 on the production service used the hardware AVC444v2 path without an encoder failure while
  connected, but that is protocol-level evidence only: visual correctness on mstsc and the Windows App was
  not observed. (One of those sessions' close statistics counts "1 other failure": the helper connection was
  lost while the service itself was being stopped for a mode switch. The session counters do not yet
  distinguish shutdown from a real failure.)
- The leak and the hang are upstream driver issues; this project works around them.
- Picture correctness after faults was checked by PSNR of settled pictures and by eye on crops, not
  frame-by-frame.
