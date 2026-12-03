# Fault injection and recovery: hardware AVC444v2 helper in gnome-remote-desktop 50.2

Date 2026-11-28. Daemon under test: `<dev-tree>/build/grd444/src/gnome-remote-desktop-daemon` (branch
`grd-50.2-vaenc-avc444`, commit 30cb126, unmodified). Helper: `helper444/helper-ns.sh` -> `helper444/grd-vaenc-helper`
(protocol v3). Client: `prefix-freerdp/bin/sdl-freerdp` 3.32.2 with FFmpeg software H.264. All tests ran in private
`dbus-run-session` sessions on port 3391 (`wayland-pix*` desktops). The live session on port 3389 was never touched.
Both live services were `active` after every run.
Caveat: another engineer ran standalone encoder experiments at the same time, so the GPU and CPU were shared. Latencies
and fps below are not benchmarks. Gap timings, counters and pixel results are what count.

**Bottom line.** About 115 runs. In every run with a helper fault (freeze, crash, init failure, wrong protocol, freeze
during recycle, resize, reconnect or shutdown):
- the client stayed connected;
- once the screen was static, the picture was as correct as in the no-fault runs (region and worst-window PSNR inside
  the reference band; crops checked by eye);
- no helper process or shared memory was left behind.

The client-visible cost of a freeze is the 0.5 s watchdog (509-603 ms gap). A crash costs nothing visible (<=72 ms).
No colour corruption was seen in any screenshot.
The bugs found affect statistics, process hygiene, retry policy and bitrate (R1, R3, R4), not picture correctness.
See [Bugs and anomalies (ranked)](#bugs-and-anomalies-ranked).

## Method and tools
Everything is in `<dev-tree>/fault/`. These are copies of the original harnesses; `pix/` and `rdp4.sh` are
unchanged. The raw data for each run is in `<dev-tree>/results/fault/runs/<label>/`:

| file | content |
|---|---|
| `grd.log` | daemon log (`G_MESSAGES_DEBUG=all`) |
| `client.log` (`client2.log` after a reconnect) | rdpgfx TRACE: one timestamp per frame and the PDU sizes |
| `faults` | epoch time of every fault that was injected |
| `procs.log` | process tree under the test daemon every 0.2 s: pid, state, fd count, and the daemon's shared-memory memfds |
| `leftover` | descendants still alive 3 s after the daemon exited, and the zombies seen |
| `shutdown` | time the daemon took to exit after SIGTERM |
| `src-N.png` / `dec-N.png` | server desktop / client display, 0.3 s, 1.5 s and 4 s after motion stopped |
| `psnr.txt`, `ww.txt` | pixel comparison |
| `crop2-{text,pattern}-{src,dec}.png` | 3x crops |
| `summary.txt` | the above, condensed |

| tool | purpose |
|---|---|
| `fpix.sh` | copy of `pix/pixtest.sh`. Adds: `FAULTS="<t>:<SIG>[:oldest/newest]"` (only hits `grd-vaenc-helpe` processes that descend from the TEST daemon; no `pkill`), `FAULT_SCRIPT`, `ARM_AT` (fires the `tap.py` fault), `TERM_GRD_AT`, `RECONNECT="<t>:<gap>"`, `CLIENT2_RES` (the second client is windowed at another size), `RESIZE_AT` (changes the client's monitor with `gdctl`), `CLIENT_FLAGS`, `CHROME_FLAGS`, `PAGE`/`PAGE_Q`. Also: process monitor, Chrome restart after a reconnect, window alignment for windowed clients (`align.py`) |
| `frdp.sh` | copy of `rdp4.sh` (Chrome auto-scroll + GTK animation) with the process monitor and `FAULT_SCRIPT` |
| `tap.py` | transparent proxy set as `GRD_AVC_HW_HELPER`. It starts the real helper as its child (`PR_SET_PDEATHSIG=SIGKILL`), relays every message unchanged, and logs each request (`REQ M`/`REQ A`) and response with a timestamp (`tap.<pid>.log`). Optional exact fault, armed by a file: SIGSTOP the real helper right after forwarding the AUX request of a dual frame (`TAP_MODE=dual_aux`, AUX <= 5 ms after the MAIN response) or the AUX-only frame upgrade (`aux_only`, AUX > 30 ms after the last MAIN response). Adds about 1 ms per picture |
| `procmon.py` `summarize.py` `agg.py` `f4table.sh` `worstwin.py` `r1.py` `recycle_gaps.py` | monitoring and analysis |
| `freeze_each.sh` (F5, F10b) `alt_faults.sh` (F10) `recycle_fault.sh` (F7) `recycle_disconnect.sh` (F9b) `r2_stall.sh` (R2) | fault drivers |
| `h_sleep.sh` `h_sleep_fork.sh` `h_exit1.sh` `h_noexec.sh` | broken helpers for F6 |
| `r1.html` | R1 page: static content plus one small element that updates (solid square, grey square, coloured clock, or red-on-blue counter text; `bg=1` puts the static `testpage.html` behind it) |
| `batch.sh` `queue.sh` `specs*.txt` | the exact run lists (label + environment) |

How to read the numbers:
- Times: `t` = page loaded (motion starts), `m` = motion stopped, `f` = first fault.
- "Recovery to hw": time from the fault until the daemon logs `Hardware AVC helper started/recycled` again.
- "x264 key main": the number of x264 IDR main views. It is computed from the session-close statistics as
  frames - aux - P-main-after-main - P-main-after-aux. One of them is always the session start. Each further one means
  a hardware failure on a MAIN view, or a failure while no hardware frame was outstanding (see R4).

Pixel verdict: the PSNR per region of the LAST screenshot (4 s after motion stopped), compared with the no-fault
runs. The static regions of `testpage.html` never change during the test. A stale patch would most likely be where
the moving box was last: that content is revealed at the end and gets full chroma only from the final AUX-only
"frame upgrade". Such a patch would hardly change the region PSNR. `worstwin.py` therefore also reports the chroma
PSNR of the WORST 260x120 window (the size of the moving box) in each shot.
The no-fault reference band comes from 11 runs (R0_*, hardware and x264, plus the fault-free x264-only runs):
- text Cb/Cr: 34.5-35.2 / 35.0-35.6 dB;
- 1-px pattern Cb/Cr: 40.6-41.8 / 39.4-39.9 dB (hardware references), 38.1-41.5 dB Cb across all fault-free x264
  frames (see A4);
- worst window Cb/Cr: 32.6-33.4 / 33.2-34.1 dB.

## Summary table
PASS = client stayed connected, final pixels inside the no-fault band, no leftover process or shared memory, and the
behaviour matches the design. "Max gap" = the largest client frame-to-frame gap while motion ran. The no-fault
reference is 58-72 ms.

| case | runs | result | max client gap | recovery to hw | final PSNR vs reference (text Cb/Cr, pattern Cb/Cr, worst window Cb/Cr) | notes |
|---|---|---|---|---|---|---|
| R0 no-fault references | 11 | - | 65-72 ms | - | 34.5-34.7/35.0-35.2, 40.6-41.4/39.5-39.7, 32.6-33.0/33.2-33.7 | 6 s and 20/60 s motion, default and dual-unlimited, with and without `tap.py`, software x264 |
| F1 SIGSTOP during motion | 3 | PASS | 545-548 ms | 10.71-10.74 s | 34.5-34.6/35.1, 40.5-41.0/39.5, in band | timeout -> x264 IDR -> new helper 10 s later (IDR), no visible gap at the switch back |
| F2 SIGKILL during motion | 3 | PASS | 67-72 ms (no visible gap) | 10.23-10.27 s | 34.5-34.6/35.0-35.1, 39.8-41.4/39.4-39.6, in band | detected at once ("connection lost") |
| F3 failure between MAIN and AUX of a dual frame (`DUAL_FRAMES=1`) | 10 random + 3 exact | PASS | 538-581 ms | not reached in the 8 s window (10 s backoff) | 34.6-35.1/35.1-35.6, 40.3-41.4/39.4-39.8, in band | random SIGSTOP hit AUX 0/10 times (AUX = ~5% of requests); `tap.py` exact fault hit AUX 3/3, proven by the tap log and by x264 key main = 1 |
| F4 failure during the AUX-only frame upgrade | 9 sweep + 3 exact | PASS | 58-93 ms during motion; upgrade delayed by 0.5 s | - | worst window after the delayed upgrade 32.6-33.0/33.3-33.9 = reference | 5 runs hit the upgrade (3 exact + sweep +0.03 s, +0.12 s). Full chroma arrives 0.5 s late through x264. Before it arrives the revealed area is 4:2:0 (30.6 dB). No stale region |
| F5 freeze every new helper after 30 frames | 1 (190 s) | PASS | 562 ms | backoff 10.009 / 20.019 / 40.010 / 80.018 s | 35.0/35.4, 39.5/39.6, 33.1/33.7 | gives up at failure 5/5 ("No further helper"), nothing started in the remaining 28 s, 5 helper pids in total, none left, no lasting zombie |
| F6a helper that never becomes ready (`exec sleep`) | 3 | PASS | 74-86 ms | - | in band | init timeout 5 s (logged 6.4 s after spawn, at the next picture), retries 10/20 s. First frame 1.18-1.21 s after client start (no-fault 1.12-1.15 s, x264-only 1.24 s) |
| F6a2 same, but the script forks `sleep` | 1 | **FAIL (leak)** | 82 ms | - | in band | 2 orphaned `sleep` processes left, see B2 |
| F6b helper exits 1 | 3 | PASS | 70-86 ms | - | in band | "helper exited during initialization" 13 ms after spawn. Each later failure adds one x264 IDR (R4) |
| F6c AVC420 baseline helper (protocol v2) | 3 | PASS (with a remark) | 76-83 ms | - | in band | refused correctly ("speaks protocol version 2"), but retried 3 times, and each attempt initialises the GPU encoder first (B5) |
| F6d non-executable / missing path | 2 | PASS (with a remark) | 70-79 ms | - | in band | silent fallback to software x264 with unlimited dual frames, no log line (B6) |
| F7a recycle every 300 frames, 3 min `frdp.sh` | 1 | PASS | max 56 ms within +-1 s of each recycle; whole run p99 29 ms, max 56 ms | - | (no pixel harness) | 36 recycles, 0 failures, helper fds <= 327 (/proc) / 320 (helper's own count), 37 helper pids, none left |
| F7b SIGSTOP of the OLD helper at a recycle point | 3 | PASS | 509-593 ms | 0.50-0.52 s (the pending helper is switched in right after the timeout) | in band | the next recycle is delayed by the 10 s backoff (helper ran 600 frames instead of 300) |
| F7c SIGSTOP of the NEW (pending) helper before it is ready | 3 | PASS | 72-85 ms (no visible gap) | old helper keeps encoding; next recycle 15 s after the fault | in band | init timeout after 5 s, old helper continues to 1200 frames. Counted as "timeouts", not "init failures" (B4) |
| F7d SIGSTOP of the NEW helper 0.35 s later (already switched in) | 2 | PASS | 544-559 ms | 10.77-10.80 s | in band | |
| F8a resize 1920x1080 -> 1080x1920 while streaming (client monitor rotated, `+dynamic-resolution`) | 2 | PASS | 269-335 ms at the resize | new helper at 1088x1920 0.32 s after the layout PDU | pattern 41.2-41.3/40.4-40.6 at the new size | old encode session closed and old helper killed, new one started, 1 memfd |
| F8b resize 0.13 s after a SIGSTOP (during recovery) | 1 | PASS | 556 ms | new session's helper at once (no backoff carried over) | 40.8/40.6 | |
| F8c resize 1.0 s after a recycle (`RECYCLE_FRAMES=150`) | 1 | PASS | 255 ms | 0.26 s | 41.5/40.4 | recycling continues at the new size |
| F8d reconnect with a different size (second client windowed at 1280x720) | 1 | PASS | 206 ms (client 2) | helper at 1280x720 | 41.3/41.2 (after locating the window) | |
| F9a disconnect 0.1-0.25 s after a SIGSTOP (inside the watchdog window), reconnect 1-2 s later | 3 valid (+4 without workload) | PASS | 289 ms (client 2, at connect) | fresh helper in the new session | in band | session 1 closes after the watchdog expires; nothing left |
| F9a disconnect during the backoff after a SIGKILL | 1 valid (+1) | PASS | 146 ms | fresh helper in the new session (no backoff carried over) | in band | |
| F9b disconnect while a pending recycle helper exists | 2 valid (+2) | PASS | 259-263 ms (client 2) | - | in band | pending helper killed with the session; never reached comm `grd-vaenc-helpe` |
| F9c two successive sessions on one daemon | 2 valid (+2; one valid run with GPU Chrome + restart) | PASS | 117 ms | - | in band | |
| F9d SIGTERM to the test daemon while the helper is frozen | 3 busy + 1 idle + 1 pending | PASS | - | - | - | exit after 248-449 ms (busy: waits out the watchdog), 6 ms (idle), 42 ms (pending); no helper left |
| F10 fault every 7 s, STOP/KILL alternating, dual frames unlimited, 120 s | 1 | PASS (with a limitation) | 603 ms | 10.79 s | 35.1/35.4, 41.1/39.6, 33.1/33.9 | only 4 of 16 faults found a helper: the backoff keeps the session on x264 most of the time |
| F10b STOP/KILL alternating on every new helper (60 frames), dual unlimited, 190 s | 1 | PASS | 552 ms | as F5 | 35.0/35.4, 39.2/39.6, 32.9/34.0 | 10 decoder transitions (5 hw->x264, 5 x264->hw IDR); crops show no colour corruption |
| R1 dual-frame limiter efficacy | 17 | **CONFIRMED** for content with chroma detail | - | - | - | see R1 |
| R2 failure counter never resets with short recycling | 1 (7 min) | **CONFIRMED** | 557 ms | - | in band | see R2 |
| R3 `RECYCLE_FDS=1` storm | 1 | **CONFIRMED** | 109 ms in motion (239 ms at the end) | - | in band | see R3 |
| R4 extra x264 IDR per failed helper start | 1 + F6 | **CONFIRMED** | 73 ms | - | in band | see R4 |

"(+N without workload)": in the first F9 runs (labels without `_c`/`_r`) Chrome on the server desktop exited when the
RDP virtual monitor was replaced at the reconnect. Session 2 therefore had no motion (5 frames). Those runs still show
correct process cleanup, but they do not exercise recovery in session 2. They were repeated with a Chrome restart
(`fpix.sh` restarts it when it dies after a reconnect). Labels `_c*` use `--disable-gpu` Chrome; the restart is
active from F9a_reconnect_recovery_c3 onwards and in all `_r*` runs. See A3.

## Case details

### F1/F2: freeze and crash during continuous motion (default dual limit)
Command: `MOTION=20 FAULTS=3:STOP ./fpix.sh F1_stop_1` (fault times 3.0 / 4.2 / 2.3 s; `KILL` for F2).
Log of F1_stop_1 (`runs/F1_stop_1/grd.log`):
```
19:47:01.236 [RDP] Hardware AVC helper (pid 220800) failed during encoding after 464 frames (timeout), failure 1/5. Retrying in 10 s
19:47:11.245 [RDP] Starting hardware AVC helper (pid 221398, no helper)
19:47:11.450 [RDP] Hardware AVC helper started (pid 221398, 1920x1088, 2 pictures), switch 205.0 ms after spawn
AVC encode session closed (AVC444v2): 2 helper starts, 0 recycles, 0 init failures, 1 timeouts, 0 other failures, max 434 open fds in a helper
AVC x264: 620 frames (11 aux) ... x264 key main views = 2 (session start + failure)
```
Timeline relative to the SIGSTOP:
- the frame stalls 0.494 s (watchdog), then goes out through x264 as an IDR;
- client gap 545 ms;
- the next helper is spawned at +10.50 s and switched in at +10.71 s;
- no client gap > 100 ms around the switch back to hardware.

F2: "connection lost" 20 ms after the SIGKILL. The same picture is encoded by x264 at once, so there is no visible
gap. Recovery at +10.23-10.27 s. Final pixels for all 6 runs are in the reference band (table at the end).

### F3: failure exactly between the MAIN and the AUX subframe of a dual frame
With `GRD_AVC_HW_DUAL_FRAMES=1`, dual frames are still rare in this workload. The upstream framerate logic avoids
them, so only 23-28 of ~460-560 helper requests in 8 s were AUX. The daemon's failure message does not say which view
failed ("failed during encoding after N frames (timeout)"), so the logs alone cannot tell (B7). Two independent proofs
were used:
1. `tap.py` logs every request. When the helper is frozen, the unanswered request and its distance from the last
   MAIN response are known exactly.
2. The session statistics: x264 key main views = 1 means the x264 IDR that follows the failure was an AUX view.
   2 means it was a MAIN view.

Random SIGSTOP (`F3a_rand_1..10`, uniform 2-6 s, `HELPER=fault/tap.py MOTION=8 FAULTS=<t>:STOP
GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1`): **0 of 10 runs hit the AUX view** (all 10: unanswered MAIN request, x264 key main
= 2). This matches the ~5% share of AUX requests.
Exact fault (`F3b_det_1..3`, `ARM_AT=3 GRD_ENV='GRD_AVC_HW_DUAL_FRAMES=1 TAP_MODE=dual_aux'`): **3 of 3 hit the
AUX view of a dual frame**.

`runs/F3b_det_2/tap.272274.log` (end):
```
... RSP M status=0 size=... key=0
1795914241.936 REQ A
1795914241.936 FAULT SIGSTOP child=272276 during A request (0.2 ms after last MAIN response)
```
Summary for this run: "unanswered A request at t+3.285, 0.2 ms after last MAIN response", "x264: key main views = 1".
grd: `failed during encoding after 482 frames (timeout)`.

The MAIN view of that dual frame came from the hardware. The AUX view was encoded by x264 as an IDR (new SPS/PPS) and
went into the same PDU. The FreeRDP decoder accepted it: no client error, no disconnect, 555-568 ms gap. Final region
and worst-window PSNR were in the reference band. Pattern crops were checked by eye
(`runs/F3b_det_2/crop2-pattern-dec.png`).

| run | unanswered request when frozen | x264 key main |
|---|---|---|
| F3a_rand_1 | MAIN at t+3.925 (30.5 ms after the last MAIN response) | 2 |
| F3a_rand_10 | MAIN at t+5.048 (10.5 ms after the last MAIN response) | 2 |
| F3a_rand_2 | MAIN at t+5.011 (12.0 ms after the last MAIN response) | 2 |
| F3a_rand_3 | MAIN at t+5.200 (6.7 ms after the last MAIN response) | 2 |
| F3a_rand_4 | MAIN at t+6.030 (2.2 ms after the last MAIN response) | 2 |
| F3a_rand_5 | MAIN at t+4.623 (4.5 ms after the last MAIN response) | 2 |
| F3a_rand_6 | MAIN at t+3.633 (0.9 ms after the last MAIN response) | 2 |
| F3a_rand_7 | MAIN at t+5.803 (0.9 ms after the last MAIN response) | 2 |
| F3a_rand_8 | MAIN at t+5.530 (13.1 ms after the last MAIN response) | 2 |
| F3a_rand_9 | MAIN at t+2.305 (6.6 ms after the last MAIN response) | 2 |
| F3b_det_1 | **AUX** at t+3.095 (0.1 ms after the last MAIN response) | 1 |
| F3b_det_2 | **AUX** at t+3.285 (0.2 ms after the last MAIN response) | 1 |
| F3b_det_3 | **AUX** at t+3.103 (0.2 ms after the last MAIN response) | 1 |

### F4: failure during the AUX-only frame upgrade after motion stops (default dual limit)
`fpix.sh` with `HELPER=fault/tap.py MOTION=6`. Sweep: `FAULTS=<6+d>:STOP` for d = -0.2 ... +0.4 s. Exact:
`ARM_AT=5.5 GRD_ENV=TAP_MODE=aux_only`. The fault times below are the measured SIGSTOP times (m = relative to
the end of motion). Columns s0/s1/s2 give the worst-window PSNR at 0.3 / 1.5 / 4 s after motion stopped. For F4_det_* the second
column is the time the trigger was armed; the SIGSTOP itself happened at the time of the unanswered AUX request.

| run | SIGSTOP at | unanswered request | x264 key main | worst 260x120 window s0 / s1 / s2 |
|---|---|---|---|---|
| F4_det_1 | m-0.488 | unanswered A @t+6.129 f+0.618 m+0.129, 60.6 ms | 1 |  s0:Y=39.6Cb=30.6Cr=30.6dB s1:Y=39.1Cb=32.6Cr=33.6dB s2:Y=39.1Cb=32.6Cr=33.6dB |
| F4_det_2 | m-0.488 | unanswered A @t+6.134 f+0.623 m+0.134, 60.5 ms | 1 |  s0:Y=39.6Cb=30.6Cr=30.6dB s1:Y=38.9Cb=32.8Cr=33.3dB s2:Y=38.9Cb=32.8Cr=33.3dB |
| F4_det_3 | m-0.486 | unanswered A @t+6.136 f+0.622 m+0.136, 60.5 ms | 1 |  s0:Y=39.3Cb=30.7Cr=30.4dB s1:Y=39.1Cb=32.7Cr=33.5dB s2:Y=39.1Cb=32.7Cr=33.5dB |
| F4_sweep_+0.00 | m+0.085 | unanswered M @t+6.079 f-0.007 m+0.079, 11.1 ms | 2 |  s0:Y=4.8Cb=20.2Cr=13.1dB s1:Y=39.1Cb=32.7Cr=33.6dB s2:Y=39.1Cb=32.7Cr=33.6dB |
| F4_sweep_+0.03 | m+0.112 | unanswered A @t+6.148 f+0.036 m+0.148, 60.5 ms | 1 |  s0:Y=39.6Cb=30.6Cr=30.6dB s1:Y=38.6Cb=32.8Cr=33.3dB s2:Y=38.6Cb=32.8Cr=33.3dB |
| F4_sweep_-0.05 | m+0.028 | unanswered M @t+6.025 f-0.003 m+0.025, 27.3 ms | 2 |  s0:Y=4.9Cb=20.3Cr=13.2dB s1:Y=39.4Cb=33.0Cr=33.9dB s2:Y=39.4Cb=33.0Cr=33.9dB |
| F4_sweep_+0.06 | m+0.130 | unanswered M @t+10.518 f+4.388 m+4.518, 4459.4 ms | 2 |  s0:Y=38.7Cb=32.8Cr=33.8dB s1:Y=38.7Cb=32.8Cr=33.8dB s2:Y=38.7Cb=32.8Cr=33.8dB |
| F4_sweep_+0.09 | m+0.161 | unanswered M @t+10.515 f+4.354 m+4.515, 4451.1 ms | 2 |  s0:Y=39.4Cb=32.9Cr=33.9dB s1:Y=39.4Cb=32.9Cr=33.9dB s2:Y=39.4Cb=32.9Cr=33.9dB |
| F4_sweep_+0.12 | m+0.198 | unanswered A @t+6.327 f+0.130 m+0.327, 240.8 ms | 1 |  s0:Y=39.0Cb=32.8Cr=33.3dB s1:Y=39.0Cb=32.8Cr=33.3dB s2:Y=39.0Cb=32.8Cr=33.3dB |
| F4_sweep_+0.20 | m+0.266 | unanswered M @t+10.723 f+4.457 m+4.723, 4648.4 ms | 2 |  s0:Y=38.9Cb=32.7Cr=33.5dB s1:Y=38.9Cb=32.7Cr=33.5dB s2:Y=38.9Cb=32.7Cr=33.5dB |
| F4_sweep_-0.20 | m-0.121 | unanswered M @t+5.870 f-0.009 m-0.130, 6.2 ms | 2 |  s0:Y=10.5Cb=19.9Cr=12.8dB s1:Y=38.1Cb=33.0Cr=33.5dB s2:Y=38.1Cb=33.0Cr=33.5dB |
| F4_sweep_+0.40 | m+0.471 | unanswered M @t+10.518 f+4.047 m+4.518, 4459.4 ms | 2 |  s0:Y=37.6Cb=32.8Cr=33.3dB s1:Y=37.6Cb=32.8Cr=33.3dB s2:Y=37.6Cb=32.8Cr=33.3dB |

What the table shows:
- **AUX-only upgrade hit (5 runs: F4_det_1-3, sweep +0.03, +0.12).** The upgrade request times out. The same AUX
  picture is then encoded by x264 (IDR) and reaches the client 0.5 s late (client gap ~600 ms right after motion).
  At s0 the revealed area is still 4:2:0 (worst window 30.6 dB, the expected transient). At s1/s2 it is back at the
  reference value (32.6-33.0 / 33.3-33.9 vs 32.8 / 33.2-33.4). Full chroma arrived and no stale AUX region remains.
- **MAIN hit (sweep -0.2, -0.05, 0.00).** The last motion frames are delayed by 0.5 s, so the client still shows the
  box at s0. From s1 on everything is correct.
- **Helper frozen while idle (+0.06, +0.09, +0.2, +0.4).** Nothing happens until the next picture. That picture came
  at m+4.5 in every run (triggered by the screenshot tool on the server desktop) and stalled for 0.5 s. A frozen idle
  helper is only detected when the next update arrives. This is by design (per-picture watchdog), but it means the
  first update after an idle period can be 0.5 s late.

### F5: freeze every restarted helper until the daemon gives up
`MOTION=185 FAULT_SCRIPT=fault/freeze_each.sh` (N=30 frames per helper, counted by the helper's eventfd leak:
fd count = base + frames).

| failure | time | helper | next spawn after |
|---|---|---|---|
| 1/5 | 20:55:22.815 | 407660 (after 298 frames) | 10.009 s |
| 2/5 | 20:55:34.212 | 408777 (38 frames) | 20.019 s |
| 3/5 | 20:55:55.601 | 409799 (36 frames) | 40.010 s |
| 4/5 | 20:56:36.983 | 411771 (33 frames) | 80.018 s |
| 5/5 | 20:57:58.400 | 415044 (37 frames) | "No further helper will be started in this session" |

- After 5/5, no helper was spawned in the remaining 28 s of motion; the session continued on x264.
- The process monitor saw one zombie sample (a killed helper between SIGKILL and its reaping at the next picture);
  zombies did not accumulate. No descendant was left after exit.
- Pixels after 10,715 x264 frames: text 35.0/35.4, pattern 39.5/39.6, worst window 33.1/33.7 dB. The pattern Cb is
  at the low end of the band (A4). The crops look correct.

### F6: helpers that never become ready / fail init
`MOTION=30` (plus a 10 s repeat for a, b, c).
First frame after the client starts: 1.18-1.29 s. Hardware no-fault runs: 1.12-1.15 s; pure x264 runs: 1.21-1.24 s.
The first frames always come from x264 while the helper starts, so a broken helper does not delay the session start.
All runs had final pixels in the band.

| variant | what grd logs | time to detect | process outcome |
|---|---|---|---|
| (a) `exec sleep 100000` | `failed during initialization ... (initialization timed out)`, retries after 10 s and 20 s | 6.36 s after spawn (5 s init timeout, checked at the next picture) | clean |
| (a2) script that runs `sleep` as a child | same | same | **2 orphaned `sleep` processes, re-parented to the user manager** (B2) |
| (b) `exit 1` | `(helper exited during initialization)` | 13 ms | clean |
| (c) AVC420 baseline helper | `(helper speaks protocol version 2, version 3 required)` | 175-290 ms (after the v2 helper initialised the D3D12 encoder) | clean; retried 3 times in 30 s (B5) |
| (d) non-executable file / missing path | nothing about the helper; plain x264 encode session, dual frames unlimited | - | clean; silent (B6) |

### F7: recycling under load, and faults around a recycle point
**F7a** (`dbus-run-session -- fault/frdp.sh F7a_recycle300_3min` with `GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=300 DUR=180`;
Chrome auto-scroll + GTK animation):
- 36 recycles in 180 s, one every 5.2 s;
- each switch 222-264 ms after the spawn;
- the largest client gap within +-1 s of a recycle: 26-56 ms;
- whole run: 10,706 client frames, 59.5 fps, p99 29 ms, max 56 ms;
- helper fd count (/proc) never above 327;
- 0 failures; 37 helper pids, none left at the end.

**F7b**, SIGSTOP of the OLD helper the moment the pending one is spawned (`recycle_fault.sh WHICH=old`): the old
helper times out (0.49 s), the frame goes through x264 (IDR), and the pending helper is switched in 9-22 ms later
("Hardware AVC helper started ..., switch 560-604 ms after spawn"). Client gap 509-593 ms. The 10 s backoff then also
delays the next recycle (helper 2 ran 598-612 frames instead of 300), which does no harm.

**F7c**, SIGSTOP of the NEW pending helper before it is ready (`WHICH=new`): `failed during initialization after 0
frames (initialization timed out)` 5.0 s later. Meanwhile the old helper encodes on with no visible gap (max 72-85 ms).
Retry after 10 s, then a normal recycle (old helper at 1200-1220 frames). The statistics count this as "1 timeouts,
0 init failures" (B4).

**F7d**, SIGSTOP of the new helper 0.35 s after it appeared (already switched in): a normal encode timeout with
x264 fallback and a 10 s backoff; gap 544-559 ms.

### F8: resolution change
A dynamic resize has to come from the client, so this needs a way to make the headless client resize. Findings:
- The headless virtual monitor of the client's private gnome-shell has exactly one mode (`gdctl show --modes`).
- Its transform can be changed: `gdctl set --logical-monitor --primary --monitor Meta-0 --transform 90`.
- With `sdl-freerdp +f +dynamic-resolution`, the fullscreen window follows the rotated monitor and the client sends a
  DISP monitor layout of 1080x1920. grd resizes the virtual monitor:
  `Layout manager: Preparing virtual monitor with geometry [0, 0, 1080, 1920]`.

`fpix.sh` therefore has `RESIZE_AT='<t>:<gdctl set args>'`. The second method is a reconnect with another `/size`
(`RECONNECT=5:3 CLIENT2_RES=1280x720`, windowed). In that case `align.py` finds the window content in the client
screenshot (offset (320,182)) before `compare.py` runs.

Results:
- In every resize the old encode session closed with its statistics, the old helper was killed (`procs.log`), and a new
  helper started at the new aligned size ("1088x1920, 2 pictures" / "1280x720"). The daemon never held more than 1
  shared-memory memfd. No leftovers.
- Final pixels at 1080x1920: text 34.4-34.9/35.1-35.8, pattern 40.8-41.5/40.4-40.6. At 1280x720: text 34.5/34.8,
  pattern 41.3/41.2. The 1080-wide layout cuts the pattern block, so the pattern figure covers fewer pixels.
- F8b (resize 130 ms after a SIGSTOP): the timeout is logged first (21:40:29.210), then the layout change
  (.229) and the session close (.359). The new session starts a helper at once (.372 / ready .615); the failure
  counter and backoff are per encode session.
- F8c (resize 1.0 s after the third recycle, `RECYCLE_FRAMES=150`): session closed with "4 helper starts, 3 recycles",
  new helper 0.26 s later, and recycling continues at 1088x1920.
- The first shot after a rotation (s0, 0.3 s) did not match yet: the client shows the final frame only at m+0.82-0.86
  s. From s1 on it matches.

### F9: disconnect / reconnect / shutdown
- **F9a.** Disconnect 0.1-0.25 s after a SIGSTOP, i.e. while the encode thread waits out the watchdog. Session 1
  logs the timeout and then closes with "1 timeouts". The reconnecting client gets a new session with a fresh helper,
  ready after 0.4-0.5 s, with the full motion workload (Chrome restarted). Final pixels are in the band. Disconnect
  during the backoff after a SIGKILL (F9a_reconnect_backoff_c1): the new session starts a helper at once.
- **F9b.** The client is killed while two helpers exist (current + pending recycle). The session closes at once and
  both are killed. The pending one was so young that it never reached comm `grd-vaenc-helpe`. Nothing left
  (`leftover`).
- **F9c.** Two successive sessions on one daemon: both sessions use the hardware; statistics are logged per session.
- **F9d.** SIGTERM to the test daemon while the helper is frozen with a request in flight: the daemon exits after
  442 / 449 / 248 ms (it waits out the 0.5 s watchdog), and the helper is SIGKILLed and reaped. With a frozen idle
  helper: 6 ms. With a pending, never-ready helper (`h_sleep.sh`): 42 ms. No helper is left in any case.
- Every run's final `SIGTERM` exit took 5-78 ms.

### F10: decoder-state stress
**F10** (`MOTION=120 FAULT_SCRIPT=fault/alt_faults.sh GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1`, a fault every 7 s,
alternating STOP/KILL): only 4 of the 16 faults found a helper. The backoff (10/20/40 s) keeps the session on x264
for most of the 2 minutes, so a fault every 7 s cannot be applied to the hardware path. This is a limit of the design,
not of the test.
**F10b** therefore attacks every new helper 60 frames after it is switched in, alternating STOP/KILL
(`N=60 SIGSEQ='STOP KILL' FAULT_SCRIPT=fault/freeze_each.sh`, dual unlimited, 190 s). This gives 10 decoder state
transitions (hw P chain -> x264 IDR, x264 -> hw IDR) with dual frames in flight. The daemon gave up after 5/5.
Final pixels: text 35.0/35.4, pattern 39.2/39.6, worst window 32.9/34.0. **No persistent colour corruption** in
either run. Screenshots and crops: `runs/F10_alt_1/`, `runs/F10b_alt_each_helper/` (`crop2-*`, `ww2-worst-*`), all
checked by eye.

## Review cases R1-R4

### R1 dual-frame limiter efficacy: **CONFIRMED** (for updates with chroma detail; refuted for solid or grey updates)
Setup:
- `fpix.sh` with `PAGE=fault/r1.html MOTION=60`, 1920x1080 AVC444, otherwise default settings.
- Each run has 60 s with exactly one small element updating. The client-side window is t+5 .. t+60 s (55 s); the
  page and grd are in steady state there.
- Server numbers are whole-session totals from the close statistics (hardware + x264; about 1% are frames from
  session start and page load). Client numbers are all AVC PDUs (`bitmapDataLength`) received in the 55 s window.
  A dual frame is one PDU.
- Pages: `mode=color` = solid 48x48 square changing colour; `grey` = the same in grey; `clock` = 1 Hz coloured text
  clock on pink; `ctext` = 10 Hz red-on-blue counter text "progress NNN %"; `bg=1` = the full static
  `testpage.html` (terminal, code, swatches, patterns) behind the element, i.e. a busy desktop.

| run | pictures main/aux (server, whole session) | kB main/aux | avg B per main / per aux | client window: s, PDUs, PDU/s, kB, Mbit/s, avg B/PDU | client PDU size median / max |
|---|---|---|---|---|---|
| R1_color10_default | 701 / 6 | 393 / 133 | 560 / 22166 | 55 s, 550, 10.0, 88, 0.01, 160 | 162 / 162 |
| R1_color10_dual | 698 / 6 | 352 / 126 | 504 / 21000 | 55 s, 550, 10.0, 88, 0.01, 160 | 162 / 162 |
| R1_color10_avc420 | 699 / 0 | 215 / 0 | 307 / 0 | 55 s, 550, 10.0, 85, 0.01, 156 | 158 / 158 |
| R1_color10_x264 | 700 / 7 | 264 / 113 | 377 / 16142 | 55 s, 550, 10.0, 146, 0.02, 267 | 273 / 279 |
| R1_grey10_default | 699 / 5 | 287 / 101 | 410 / 20200 | 55 s, 550, 10.0, 68, 0.01, 123 | 122 / 130 |
| R1_grey10_dual | 700 / 7 | 329 / 136 | 470 / 19428 | 55 s, 550, 10.0, 68, 0.01, 123 | 122 / 130 |
| R1_grey10_avc420 | 700 / 0 | 190 / 0 | 271 / 0 | 55 s, 550, 10.0, 65, 0.01, 119 | 118 / 126 |
| R1_grey10_x264 | 700 / 6 | 233 / 103 | 332 / 17166 | 55 s, 550, 10.0, 123, 0.02, 225 | 226 / 229 |
| R1_clock1_default | 78 / 74 | 1798 / 1529 | 23051 / 20662 | 55 s, 81, 1.5, 2382, 0.35, 29412 | 22714 / 43432 |
| R1_clock1_dual | 77 / 74 | 1774 / 1526 | 23038 / 20621 | 55 s, 55, 1.0, 2379, 0.35, 43269 | 43268 / 43456 |
| R1_clock1_avc420 | 77 / 0 | 140 / 0 | 1818 / 0 | 55 s, 55, 1.0, 18, 0.00, 329 | 318 / 702 |
| R1_clock1_x264 | 79 / 76 | 181 / 187 | 2291 / 2460 | 55 s, 55, 1.0, 143, 0.02, 2617 | 2550 / 3520 |
| R1_ctext10_default | 700 / 690 | 15230 / 14049 | 21757 / 20360 | 55 s, 1060, 19.3, 23233, 3.38, 21918 | 21866 / 42272 |
| R1_ctext10_dual | 699 / 690 | 15129 / 14023 | 21643 / 20323 | 55 s, 1031, 18.7, 23233, 3.38, 22535 | 21866 / 42272 |
| R1_ctext10_avc420 | 700 / 0 | 289 / 0 | 412 / 0 | 55 s, 550, 10.0, 143, 0.02, 261 | 262 / 374 |
| R1_ctext10_x264 | 702 / 695 | 835 / 984 | 1189 / 1415 | 55 s, 1024, 18.6, 1255, 0.18, 1225 | 1141 / 2600 |
| R1_ctext10bg_default | 701 / 314 | 115699 / 96468 | 165048 / 307222 | 55 s, 798, 14.5, 169591, 24.67, 212521 | 310898 / 354626 |
| R1_ctext10bg_dual | 701 / 320 | 117435 / 98035 | 167524 / 306359 | 55 s, 796, 14.5, 169217, 24.61, 212585 | 310898 / 665520 |
| R1_ctext10bg_avc420 | 698 / 0 | 1113 / 0 | 1594 / 0 | 55 s, 550, 10.0, 515, 0.08, 937 | 934 / 1062 |
| R1_ctext10bg_x264 | 699 / 689 | 2152 / 2244 | 3078 / 3256 | 55 s, 1040, 18.9, 2847, 0.41, 2738 | 2630 / 5702 |
| R1_ctext1bg_default | 78 / 75 | 24994 / 21847 | 320435 / 291293 | 55 s, 80, 1.5, 36602, 5.32, 457528 | 354602 / 665512 |

Findings (measured):
1. **Updates with chroma detail (coloured text) switch view types on every update.** `ctext10`: 700 MAIN + 690 AUX
   pictures for 700 updates. The hardware statistics show it directly: "non-key main views: 7 after main,
   689 after aux". Each update is a MAIN view (predicted from the previous AUX picture). The AUX-only frame upgrade
   follows 60 ms later, because the updates are 100 ms apart. The dual-frame limiter never acts: default and
   `GRD_AVC_HW_DUAL_FRAMES=1` give identical bitrates (3.38 / 3.38 Mbit/s plain page; 24.67 / 24.61 Mbit/s busy page).
2. **Cost of a view switch = roughly an IDR, and it grows with the content of the WHOLE screen, not of the update.**
   - Plain page: MAIN after AUX 21.9 kB, AUX 20.4 kB.
   - Busy page: MAIN after AUX **352.6 kB**, AUX 307 kB. For comparison, an IDR of this screen is 357-372 kB (x264, R4), and a hardware IDR of the test page is 368 kB (`results/bitstream/README.txt`).
   - A 10 Hz counter on a busy desktop: **24.7 Mbit/s** with hardware AVC444v2, vs 0.41 Mbit/s with x264 AVC444v2
     (2 references) and 0.08 Mbit/s with hardware AVC420. That is 60x x264 and 300x AVC420.
   - A **1 Hz** counter on the busy desktop still costs 5.3 Mbit/s (MAIN after AUX 345.7 kB, AUX 291 kB per update).
   - On the busy page only 314 of 701 updates got an AUX upgrade. The rest were superseded before the 60 ms upgrade
     delay ran out, so there were fewer switches.
3. **Solid-colour or grey updates never need an AUX view** (5-7 AUX pictures per session, all at start or page
   load). There the bitrate is ~0.01 Mbit/s in every mode: about 160 B per update with hardware AVC444, 158 B with
   AVC420, 267 B with x264. The claim does not apply to updates without chroma detail.

Inference: the single shared reference picture (one DPB for both views) is the cause, as the reviewer said. Here are
the costs of the same three configurations (hardware AVC444v2 / x264 AVC444v2 / hardware AVC420), per busy-desktop
update:

| config | MAIN view | AUX view |
|---|---|---|
| hardware AVC444v2 | 352 kB | 307 kB |
| x264 AVC444v2 (2 references) | 2.5 kB | 3.3 kB |
| hardware AVC420 | 1.5 kB | - |

A scheme in which each view type predicts from the last picture of the same type is needed, unless small coloured
updates are routed to AVC420 or to MAIN-only. That would mean 2 references, long-term references, or a separate
encoder instance per view. The rate limiter cannot fix this, because the expensive pattern is MAIN, AUX-only, MAIN,
not dual frames.
Evidence: `runs/R1_*/grd.log` (close statistics), `runs/R1_*/client.log`, `fault/r1.py`.

### R2 failure counter never resets with short recycle intervals: **CONFIRMED**
Command: `MOTION=420 GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=1000 FAULT_SCRIPT=fault/r2_stall.sh ./fpix.sh
R2_recycle1000_stall60`. The script SIGSTOPs the active helper every 60 s; during a backoff it waits until a helper
has run for 20 s.
```
21:24:07.528 Hardware AVC helper recycled (pid 463248 -> 463994) after 1015 frames
21:24:24.446 ... recycled (463994 -> 464138) after 1014 frames
21:24:41.260 ... recycled (464138 -> 464189) after 1015 frames
21:24:55.729 Hardware AVC helper (pid 464189) failed during encoding after 833 frames (timeout), failure 1/5. Retrying in 10 s
21:25:22.844 / 21:25:39.629 recycled after 1015 / 1014 frames
21:25:55.784 ... (pid 464630) failed ... after 942 frames (timeout), failure 2/5. Retrying in 20 s
21:26:33.074 / 21:26:49.951 recycled after 1018 / 1013 frames
21:26:55.835 ... (pid 464840) failed ... after 321 frames (timeout), failure 3/5. Retrying in 40 s
21:27:52.968 recycled after 1015 frames
21:27:55.889 ... (pid 465031) failed ... after 145 frames (timeout), failure 4/5. Retrying in 80 s
21:29:33.095 recycled after 1014 frames
21:29:36.557 ... (pid 465954) failed ... after 178 frames (timeout), failure 5/5. No further helper will be started in this session
session close: 14 helper starts, 9 recycles, 0 init failures, 5 timeouts, 0 other failures
```
Between consecutive stalls the hardware encoded about 2,000-3,000 frames without a fault, yet the counter only went up.
Root cause (code): `hw_helper_encode_picture()` resets `hw_n_failures` only when ONE helper reaches exactly
`HW_HELPER_HEALTHY_FRAMES` (5000) frames, i.e. `grd_avc_hw_helper_get_n_frames (helper) == 5000`
(`grd-encode-session-x264.c:656`). With recycling below 5000 frames no helper gets there.
Inference: the same happens with the default settings when the fd-based recycle threshold is below ~5000. That
threshold is half the helper's `RLIMIT_NOFILE` hard limit, so a system with a hard limit <= 8192 is affected. Here the
hard limit is 524288, so default settings are not affected. The session stayed usable on x264 with correct pixels
(text 35.0/35.4, pattern 39.3/39.5).

### R3 recycle storm with `GRD_AVC_HW_RECYCLE_FDS=1`: **CONFIRMED**
Command: `MOTION=60 GRD_ENV=GRD_AVC_HW_RECYCLE_FDS=1 ./fpix.sh R3_recyclefds1`.

| | R3 (`RECYCLE_FDS=1`) | reference R0_ref_default_m60 |
|---|---|---|
| recycles | **275** in the session (~71 s), one every ~0.25 s (= the helper start time), each after 11-15 frames (mostly 13) | 0 |
| hardware keyframes (key main views) | **276** | 1 |
| bitrate in the 55 s window | **14.1 Mbit/s** | 6.6 Mbit/s |
| PDU rate | 54.9/s | 59.2/s |
| largest PDU | 678 kB | 355 kB |
| AUX pictures (dual frames, upgrades) | 10 | 67 |
| client gaps | p99 64 ms, max 109 ms in motion, 239 ms at the end | p99 65 ms, max 72 ms |

Failures: 0, and final pixels are in the band. The reported fd count is always >= the helper's baseline (~15), so any
`RECYCLE_FDS` below the baseline means "recycle after every picture". There is no lower bound and no minimum helper
lifetime.

### R4 extra x264 IDR per failed helper start: **CONFIRMED**
Command: `MOTION=60 GRD_ENV=GRD_AVC_HW_RENDER_NODE=/dev/null ./fpix.sh R4_rendernode_null`.
The helper reports `initialization failed with status -2` at 21:20:24.714 (session start), 21:20:34.748 (+10 s),
21:20:54.799 (+30 s) and 21:21:34.847 (+70 s). The x264 statistics show 4 key main views; no hardware frame was ever
sent. The client log shows a keyframe-sized PDU at each later failure, on top of the regular ~330 kB dual frames once
per second:

| failure | time | keyframe PDU |
|---|---|---|
| failure 2 | t-1.03 | t-1.016, **357,614 B** |
| failure 3 | t+19.02 | t+19.040, **372,217 B** |
| failure 4 | t+59.07 | t+59.086, **370,967 B** |

Failure 1 fell on the session's first frames, so its IDR coincides with the normal initial one. The same pattern
appears in F6a/b/c: 3-4 x264 key main views for 2-3 init failures.
Root cause: `hw_helper_note_failure()` sets `x264_needs_idr = TRUE` unconditionally (`grd-encode-session-x264.c:478`).
It does so even when the failing helper never produced a frame, in which case the client's decoder state still matches
x264. Impact: ~360 kB per failed start at 1080p, at most 4 per session (backoff); only cosmetic.
Side observation (code + R4 data): with the helper configured but never working, x264 still runs under the 1 s dual-frame
limit (the limit depends on the environment variable, not on whether a helper is active). That gives the ~330 kB
x264 AUX views once per second during motion (21 MB of 33 MB in R4) and differs from the plain x264 behaviour.

## Bugs and anomalies (ranked)
No bug found breaks picture correctness or the connection. The ranking is by user impact.

**B1. Hardware AVC444v2 bitrate explodes for small coloured updates (R1). Severity: high (performance /
bandwidth), not a recovery bug.**
- Repro: `PAGE=fault/r1.html PAGE_Q='hz=10&mode=ctext&bg=1' MOTION=60 ./fpix.sh X`.
- Expected: a 10 Hz counter costs about what x264 AVC444v2 (0.41 Mbit/s) or AVC420 (0.08 Mbit/s) costs.
- Actual: 24.7 Mbit/s. Every update is MAIN-after-AUX (352 kB) followed by an AUX-only upgrade (307 kB).
  `GRD_AVC_HW_DUAL_FRAMES` and the 1 s limit make no difference.
- Evidence: R1 table, `runs/R1_ctext10bg_default/grd.log`
  ("non-key main views: 385 after main (avg 14588 B), 312 after aux (avg 352552 B)").

**B2. A helper's child processes survive the kill (F6a2). Severity: medium (resource leak).**
- `grd_avc_hw_helper_terminate()` sends SIGKILL only to the helper's PID. It uses no process group and no
  `PR_SET_PDEATHSIG`.
- Repro: `HELPER=fault/h_sleep_fork.sh MOTION=30 ./fpix.sh X` (a wrapper that forks instead of exec'ing).
- Actual: after each init timeout, the wrapper is killed and its `sleep` child is re-parented to the user manager
  (pid 1783) and keeps running (`runs/F6a2_sleepfork_1/leftover`: "STILL ALIVE pid=377115 comm=sleep",
  "pid=377699"). I killed both.
- Expected: no process outlives its session.
- **Fixed** by encoder patch 0018 (process-group kill); rerun with no leftover in
  [validation/encoder-robustness](../../validation/encoder-robustness/README.md).
- The shipped `helper-ns.sh` exec's all the way down (`exec unshare` -> `sh -c '... && exec helper'`), so today
  the only extra process is the short-lived `mount` child. Any future wrapper that does not exec, and any
  child the helper itself forks, would leak per failure and per recycle (one every 100,000 frames, or every
  ~5 s with `RECYCLE_FRAMES=300`).

**B3. The failure counter never resets when helpers are recycled more often than every 5000 frames (R2).
Severity: medium.**
- After 5 well-separated stalls the session gives up on hardware for good, although every helper was healthy.
- `grd-encode-session-x264.c:656` checks `n_frames == HW_HELPER_HEALTHY_FRAMES` per helper. It should count frames
  since the last failure across helpers.
- Default settings are affected when the fd-based recycle threshold (RLIMIT_NOFILE hard limit / 2) is below ~5000.

**B4. No lower bound on `GRD_AVC_HW_RECYCLE_FDS` / `GRD_AVC_HW_RECYCLE_FRAMES`, so a recycle storm is possible (R3).
Severity: low (needs a bad configuration).**
- 275 recycles per minute, a keyframe each time, 2.1x the bitrate.
- Suggestion: a minimum helper lifetime, or ignore thresholds below the helper's baseline fd count.

**B5. An init failure costs one extra x264 IDR even when no hardware frame was sent (R4, F6).
Severity: low (~360 kB per failed start, at most 4 per session).**
- `hw_helper_note_failure()` sets `x264_needs_idr = TRUE` unconditionally.

**B6. Statistics misclassify init timeouts. Severity: low (diagnostics).**
- `hw_helper_note_failure()` checks for `GRD_AVC_HW_HELPER_ERROR_TIMEOUT` first. A helper that never became ready
  (F6a, F7c) is therefore counted in "timeouts", not "init failures"
  (F7c: `failed during initialization after 0 frames (initialization timed out)` -> close line "0 init failures,
  1 timeouts").
- Also, "max N open fds in a helper" only counts helpers that encoded at least one frame (F6: "max 0").

**B7. Permanent errors are retried. Severity: low.**
- A helper that speaks protocol v2 (F6c), lacks features, or exits with 127 (exec failure) is started again after
  10/20/40/80 s. Each v2 attempt even initialises the D3D12 encoder (~0.2 s GPU work) before it is refused.
- `GRD_AVC_HW_HELPER_ERROR_PROTOCOL` at init could disable hardware for the session at once.

**B8. Logging gaps. Severity: low (diagnosability).**
- (a) The failure message does not name the view (MAIN/AUX) or the request type (dual / AUX-only upgrade). F3 needed
  an external proxy to prove the ordering.
- (b) "Starting hardware AVC helper ... (no helper / recycling)" is `g_debug`, so the backoff schedule is invisible
  without `G_MESSAGES_DEBUG`.
- (c) A non-executable or missing `GRD_AVC_HW_HELPER` falls back to software silently (F6d), with no warning.

**B9. Killed helpers stay zombies until the next picture. Severity: very low.**
- A helper killed while the screen goes static (e.g. on a failure during the final AUX upgrade, F4) is reaped only
  at the next encoded picture: 3.4-3.8 s in F4 (the next picture came at m+4.5). On a desktop that stays static the
  zombie remains until the session ends. It is bounded: there is at most one, because no new helper starts without
  pictures.

**B10. Backoff and disable also stop recycling of a still-working helper (code + F7b/F7c). Severity: low (inference
for long sessions).**
- During a backoff `hw_helper_maintain()` returns before checking recycling, so the current helper runs past its
  recycle threshold (F7c: 1200 frames instead of 300).
- Inference from the code, not run (it would take hours): suppose a session reaches `hw_disabled` through 5 failures
  of PENDING helpers while the current helper still works. That helper is then never recycled again. It keeps
  leaking one eventfd per frame until `EMFILE` (524288 fds here, ~2.4 h at 60 fps), then fails, and the session ends
  up on x264.

Anomalies that are not bugs of the code under test:
- **A1. Pre-existing AVC444v2 artefact.** A grey 1-px column at the left edge of the magenta/cyan stripe block of the
  pattern (`crop2-pattern-dec.png`, x~838 in the 3x crop, rows ~45-145). It appears in no-fault hardware runs
  (R0_ref_dual_1, R0_ref_default_2), in the previous engineer's D2_sw444 (software x264) and D4 runs, and not with RFX.
  So it is not caused by faults, nor by the hardware encoder. It is an AVC444v2 view-combination issue (grd
  conversion or FreeRDP). Not investigated further.
- **A2.** `GLib-CRITICAL: g_close(fd:0) failed with EBADF` at every daemon start. Also present with the stock
  daemon (`pix/out/D1_rfx/grd.log`); comes from the failed EGL init path. Pre-existing.
- **A3. Test environment.** Chrome on the d3d12 server desktop exits when the RDP virtual monitor is replaced on a
  reconnect, with or without `--disable-gpu`. The first F9 runs therefore had no workload in session 2. `fpix.sh`
  now restarts Chrome; the `_c3`, `_r*` and later runs are the valid ones.
- **A4.** The 1-px pattern Cb PSNR varies between runs by up to ~3 dB (38.1-41.8), with and without faults, also in
  x264-only runs. The extra error sits in single stripe rows (codec quantisation of the AUX view), not in patches.
  The three longest runs (F5, F10b, R2: 190-430 s mostly x264) are at the low end (39.2-39.5). Their crops look
  correct.

## Not tested / limits
- **Real GPU hangs.** I simulated them with SIGSTOP (and SIGKILL). A real hang in an uninterruptible D3D12 fence wait
  could delay the reaping after SIGKILL. The reaper path that handles this (`grd_avc_hw_reaper_free`, the "did not
  exit after SIGKILL" warning) was never exercised: every SIGKILLed helper died at once.
- **Mid-stream resize by window resizing.** It is not possible headless with the dummy SDL driver. I used a monitor
  rotation in the client's private shell (dynamic resolution via the DISP channel) and a reconnect with a different
  size. Arbitrary sizes (e.g. 1366x768) were not tested.
- **Upgrade loss during long static periods with `DUAL_FRAMES=1`** was not run separately. F4 ran in the default
  mode only.
- **F10 at "a fault every 7 s"** cannot keep the hardware path busy because of the backoff (4 of 16 faults hit a
  helper). F10b covers 10 decoder transitions instead.
- The B10 long-session scenario (hours) was not run.
- Performance numbers are affected by the concurrent standalone encoder experiments.
- The client decoder is FFmpeg software only. A Windows mstsc client was not tested (it may react differently to
  an IDR with a new SPS inside an AUX view, which F3 produced).

## Exact commands
All from `<dev-tree>/fault`. Each spec file line is `LABEL VAR=value ...`, run as `env VAR=value ... ./fpix.sh
LABEL` by `batch.sh`. After every run: `rm -f /run/user/$UID/gnome-shell-disable-extensions
/run/user/$UID/wayland-gputest* /run/user/$UID/wayland-pix*`, and the live service state is logged.
```
./batch.sh specs1.txt    # R0 references, F1, F2
./queue.sh <pid> specs2.txt specs5.txt "frdp:F7a_recycle300_3min:GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=300 RES=1920x1080 DUR=180" specs3.txt specs4.txt
./queue.sh <pid> specs6.txt; ./queue.sh <pid> specs7.txt; ./queue.sh <pid> specs8.txt; ./queue.sh <pid> specs9.txt; ./queue.sh <pid> specs10.txt
#  specs2: F3a (random STOP with tap.py), F3b (exact dual_aux), F4 sweep + exact aux_only, tap references
#  specs3: F6a/a2/b/c/d, R0_ref_sw444, F10, F5          specs4: R1 (color/clock/grey), R3, R4, R0 60 s, R2
#  specs5: F7b/c/d, F9a/b/c/d, F8a (first try)          specs6: F9 and F8 with --disable-gpu Chrome
#  specs7: F10b    specs8: R1 ctext    specs9: F9 with Chrome restart    specs10: R1 ctext on the busy background
python3 agg.py 'F*' 'R*'          # per-run table below
./f4table.sh 'F4_*'               # F4 table
python3 r1.py R1_...              # R1 table
python3 recycle_gaps.py ../results/fault/runs/F7a_recycle300_3min
```
Examples of single runs:
```
MOTION=20 FAULTS=3:STOP ./fpix.sh F1_stop_1
HELPER=$PWD/tap.py MOTION=8 ARM_AT=3 GRD_ENV='GRD_AVC_HW_DUAL_FRAMES=1 TAP_MODE=dual_aux' ./fpix.sh F3b_det_1
HELPER=$PWD/tap.py MOTION=6 ARM_AT=5.5 GRD_ENV=TAP_MODE=aux_only ./fpix.sh F4_det_1
MOTION=185 FAULT_SCRIPT=$PWD/freeze_each.sh ./fpix.sh F5_freeze_each_1
MOTION=12 CLIENT_FLAGS=+dynamic-resolution RESIZE_AT='4:--logical-monitor --primary --monitor Meta-0 --transform 90' CHROME_FLAGS=--disable-gpu ./fpix.sh F8a_rotate_c1
MOTION=20 FAULTS=3:STOP RECONNECT=3.25:2 CHROME_FLAGS=--disable-gpu ./fpix.sh F9a_reconnect_recovery_r1
MOTION=10 FAULTS=3:STOP TERM_GRD_AT=3.2 ./fpix.sh F9d_term_frozen_busy_1
MOTION=60 PAGE=$PWD/r1.html PAGE_Q='hz=10&mode=ctext&bg=1' ./fpix.sh R1_ctext10bg_default
```

## Per-run table
"recovery to hw" = first `started/recycled` after the first fault. Zombies listed as "transient" were seen in a
single 0.2 s sample (a killed helper before its reaping at the next picture).

| run | faults | grd helper failures | recovery to hw | max gap in motion | client alive | x264 key main | text Cb/Cr | pattern Cb/Cr | screen Y/Cb/Cr | worst 260x120 Cb/Cr | leftovers/zombies |
|---|---|---|---|---|---|---|---|---|---|---|---|
| R0_ref_cpuchrome_reconnect | - | - | - | 68 ms | yes | 1 | 51.2/47.3 | 52.6/48.0 | 43.2/48.7/45.9 | 41.7/42.3 | transient zombie (1 samples, max 0.0 s) |
| R0_ref_default | - | - | - | 69 ms | yes | 1 | 34.7/35.1 | 41.4/39.6 | 41.1/37.6/37.8 | 32.8/33.3 | none |
| R0_ref_default_2 | - | - | - | 68 ms | yes | 1 | 34.6/35.1 | 40.9/39.5 | 41.0/37.6/37.8 | 32.8/33.4 | none |
| R0_ref_default_3 | - | - | - | 67 ms | yes | 1 | 34.6/35.2 | 41.1/39.5 | 41.0/37.6/37.8 | 32.8/33.3 | none |
| R0_ref_default_m20 | - | - | - | 72 ms | yes | 1 | 34.6/35.1 | 40.6/39.5 | 41.2/37.5/37.7 | 32.8/33.9 | none |
| R0_ref_default_m60 | - | - | - | 72 ms | yes | 1 | 34.6/35.0 | 40.8/39.5 | 41.2/37.5/37.8 | 32.6/33.6 | none |
| R0_ref_dual_1 | - | - | - | 68 ms | yes | 1 | 34.7/35.1 | 41.2/39.6 | 41.1/37.6/37.8 | 32.8/33.4 | none |
| R0_ref_dual_2 | - | - | - | 68 ms | yes | 1 | 34.5/35.0 | 40.9/39.5 | 40.9/37.6/37.8 | 32.7/33.3 | none |
| R0_ref_reconnect_respawn | - | - | - | 67 ms | yes | 1 | 34.6/35.1 | 41.1/39.7 | 41.0/37.5/37.8 | 32.8/33.2 | none |
| R0_ref_sw444 | - | - | - | 71 ms | yes | 1 | 35.1/35.5 | 41.1/39.7 | 41.6/37.9/38.0 | 33.4/34.1 | none |
| R0_ref_tap_default | - | - | - | 67 ms | yes | 1 | 34.6/35.1 | 41.4/39.6 | 40.9/37.6/37.8 | 32.8/33.2 | none |
| R0_ref_tap_dual | - | - | - | 65 ms | yes | 1 | 34.6/35.1 | 41.4/39.7 | 40.7/37.5/37.7 | 32.8/33.4 | none |
| F10_alt_1 | STOP@t+7.065 KILL@t+14.136 STOP@t+21.212 KILL@t+28.278 (+12) | encoding/timeout(1); encoding/timeout(2); encoding/connection lost(3); encoding/connection lost(4) | 10.79 s | 603 ms | yes | 5 | 35.1/35.4 | 41.1/39.6 | 40.9/37.9/38.0 | 33.1/33.9 | transient zombie (1 samples, max 0.0 s) |
| F10b_alt_each_helper | STOP@t+1.086 KILL@t+13.064 STOP@t+34.574 KILL@t+76.717 (+1) | encoding/timeout(1); encoding/connection lost(2); encoding/timeout(3); encoding/connection lost(4); encoding/timeout(5) GAVE UP | 10.78 s | 552 ms | yes | 6 | 35.0/35.4 | 39.2/39.6 | 41.4/37.8/38.0 | 32.9/34.0 | transient zombie (1 samples, max 0.0 s) |
| F1_stop_1 | STOP@t+3.067 | encoding/timeout(1) | 10.71 s | 545 ms | yes | 2 | 34.5/35.1 | 40.7/39.5 | 41.0/37.5/37.8 | 32.8/33.3 | transient zombie (1 samples, max 0.0 s) |
| F1_stop_2 | STOP@t+4.271 | encoding/timeout(1) | 10.73 s | 547 ms | yes | 2 | 34.6/35.1 | 40.5/39.5 | 41.1/37.5/37.7 | 32.7/33.5 | none |
| F1_stop_3 | STOP@t+2.368 | encoding/timeout(1) | 10.74 s | 548 ms | yes | 2 | 34.6/35.1 | 41.0/39.5 | 41.0/37.6/37.7 | 32.9/33.6 | none |
| F2_kill_1 | KILL@t+3.066 | encoding/connection lost(1) | 10.23 s | 69 ms | yes | 2 | 34.6/35.1 | 40.6/39.4 | 40.9/37.5/37.7 | 32.7/33.7 | none |
| F2_kill_2 | KILL@t+4.269 | encoding/connection lost(1) | 10.27 s | 72 ms | yes | 2 | 34.6/35.1 | 41.4/39.6 | 41.1/37.5/37.7 | 32.5/33.6 | none |
| F2_kill_3 | KILL@t+2.372 | encoding/connection lost(1) | 10.26 s | 67 ms | yes | 2 | 34.5/35.0 | 39.8/39.5 | 41.2/37.5/37.7 | 32.6/33.5 | none |
| F3a_rand_1 | STOP@t+3.917 | encoding/timeout(1) | - | 540 ms | yes | 2 | 34.9/35.3 | 41.4/39.6 | 41.0/37.8/38.0 | 33.0/33.8 | none |
| F3a_rand_10 | STOP@t+5.056 | encoding/timeout(1) | - | 549 ms | yes | 2 | 34.7/35.1 | 41.4/39.6 | 40.7/37.7/38.0 | 32.9/33.6 | none |
| F3a_rand_2 | STOP@t+5.017 | encoding/timeout(1) | - | 549 ms | yes | 2 | 34.7/35.2 | 41.3/39.4 | 40.9/37.7/38.0 | 32.6/33.6 | none |
| F3a_rand_3 | STOP@t+5.198 | encoding/timeout(1) | - | 546 ms | yes | 2 | 34.6/35.2 | 40.3/39.5 | 41.0/37.7/38.0 | 32.9/33.4 | none |
| F3a_rand_4 | STOP@t+6.037 | encoding/timeout(1) | - | 538 ms | yes | 2 | 34.6/35.2 | 40.9/39.6 | 41.1/37.7/37.9 | 33.0/33.8 | none |
| F3a_rand_5 | STOP@t+4.632 | encoding/timeout(1) | - | 581 ms | yes | 2 | 35.0/35.4 | 41.4/39.7 | 40.6/37.8/38.0 | 32.7/33.7 | none |
| F3a_rand_6 | STOP@t+3.640 | encoding/timeout(1) | - | 540 ms | yes | 2 | 35.0/35.5 | 41.3/39.7 | 41.2/37.8/38.0 | 33.0/33.9 | none |
| F3a_rand_7 | STOP@t+5.814 | encoding/timeout(1) | - | 539 ms | yes | 2 | 34.6/35.1 | 41.3/39.6 | 41.0/37.7/37.9 | 33.0/33.9 | none |
| F3a_rand_8 | STOP@t+5.541 | encoding/timeout(1) | - | 554 ms | yes | 2 | 34.7/35.1 | 41.3/39.4 | 40.9/37.8/38.0 | 33.1/34.1 | none |
| F3a_rand_9 | STOP@t+2.309 | encoding/timeout(1) | - | 544 ms | yes | 2 | 35.1/35.6 | 41.2/39.8 | 41.6/37.8/38.1 | 33.0/34.0 | none |
| F3b_det_1 | ARM@t+3.012 tap@t+3.095 | encoding/timeout(1) | - | 568 ms | yes | 1 | 35.0/35.4 | 41.3/39.8 | 41.6/37.8/38.1 | 33.0/33.8 | none |
| F3b_det_2 | ARM@t+3.013 tap@t+3.286 | encoding/timeout(1) | - | 555 ms | yes | 1 | 34.8/35.3 | 41.1/39.8 | 41.3/37.8/38.0 | 32.9/33.8 | none |
| F3b_det_3 | ARM@t+3.012 tap@t+3.104 | encoding/timeout(1) | - | 561 ms | yes | 1 | 34.8/35.4 | 41.0/39.8 | 41.1/37.8/38.1 | 32.7/33.9 | none |
| F4_det_1 | ARM@t+5.512 tap@t+6.129 | encoding/timeout(1) | - | 66 ms | yes | 1 | 34.6/35.1 | 41.4/39.7 | 41.1/37.6/37.8 | 32.6/33.6 | transient zombie (1 samples, max 3.8 s) |
| F4_det_2 | ARM@t+5.512 tap@t+6.135 | encoding/timeout(1) | - | 61 ms | yes | 1 | 34.5/35.1 | 41.4/39.7 | 40.8/37.6/37.8 | 32.8/33.3 | transient zombie (1 samples, max 3.6 s) |
| F4_det_3 | ARM@t+5.514 tap@t+6.137 | encoding/timeout(1) | - | 66 ms | yes | 1 | 34.5/35.0 | 41.8/39.7 | 41.1/37.6/37.8 | 32.7/33.5 | transient zombie (1 samples, max 3.8 s) |
| F4_sweep_+0.00 | STOP@t+6.085 | encoding/timeout(1) | - | 61 ms | yes | 2 | 34.5/35.1 | 41.1/39.6 | 41.1/37.6/37.8 | 32.7/33.6 | none |
| F4_sweep_+0.03 | STOP@t+6.112 | encoding/timeout(1) | - | 64 ms | yes | 1 | 34.6/35.1 | 41.6/39.6 | 40.9/37.6/37.8 | 32.8/33.3 | transient zombie (1 samples, max 3.6 s) |
| F4_sweep_+0.06 | STOP@t+6.130 | encoding/timeout(1) | - | 58 ms | yes | 2 | 34.6/35.0 | 41.2/39.6 | 41.1/37.6/37.8 | 32.8/33.8 | none |
| F4_sweep_+0.09 | STOP@t+6.161 | encoding/timeout(1) | - | 62 ms | yes | 2 | 34.6/35.2 | 40.9/39.5 | 41.0/37.6/37.8 | 32.9/33.9 | none |
| F4_sweep_+0.12 | STOP@t+6.198 | encoding/timeout(1) | - | 69 ms | yes | 1 | 34.6/35.1 | 40.9/39.6 | 41.1/37.6/37.8 | 32.8/33.3 | transient zombie (1 samples, max 3.4 s) |
| F4_sweep_+0.20 | STOP@t+6.266 | encoding/timeout(1) | - | 59 ms | yes | 2 | 34.4/35.0 | 40.7/39.7 | 40.9/37.5/37.8 | 32.7/33.5 | none |
| F4_sweep_+0.40 | STOP@t+6.471 | encoding/timeout(1) | - | 58 ms | yes | 2 | 34.5/35.1 | 41.5/39.4 | 41.2/37.5/37.8 | 32.8/33.3 | none |
| F4_sweep_-0.05 | STOP@t+6.028 | encoding/timeout(1) | - | 65 ms | yes | 2 | 34.5/35.0 | 41.2/39.6 | 41.2/37.6/37.8 | 33.0/33.9 | transient zombie (1 samples, max 0.0 s) |
| F4_sweep_-0.20 | STOP@t+5.879 | encoding/timeout(1) | - | 93 ms | yes | 2 | 34.6/35.1 | 41.3/39.7 | 40.8/37.6/37.8 | 33.0/33.5 | none |
| F5_freeze_each_1 | STOP@t+0.576 STOP@t+11.966 STOP@t+33.352 STOP@t+74.731 (+1) | encoding/timeout(1); encoding/timeout(2); encoding/timeout(3); encoding/timeout(4); encoding/timeout(5) GAVE UP | 10.74 s | 562 ms | yes | 6 | 35.0/35.4 | 39.5/39.6 | 40.9/37.8/38.0 | 33.1/33.7 | transient zombie (1 samples, max 0.0 s) |
| F6a2_sleepfork_1 | - | initialization/initialization timed out(1); initialization/initialization timed out(2) | - | 82 ms | yes | 3 | 35.0/35.3 | 38.1/39.6 | 41.0/37.7/38.0 | 33.0/34.0 | 2 alive  |
| F6a_sleep_1 | - | initialization/initialization timed out(1); initialization/initialization timed out(2) | - | 86 ms | yes | 3 | 35.0/35.4 | 39.0/39.4 | 41.3/37.8/38.1 | 33.1/33.9 | none |
| F6a_sleep_2 | - | initialization/initialization timed out(1); initialization/initialization timed out(2) | - | 74 ms | yes | 3 | 35.0/35.3 | 40.4/39.7 | 41.1/37.8/38.0 | 33.2/34.2 | none |
| F6a_sleep_3 | - | initialization/initialization timed out(1); initialization/initialization timed out(2) | - | 78 ms | yes | 3 | 35.2/35.6 | 41.2/39.7 | 41.6/37.9/38.1 | 32.9/33.8 | none |
| F6b_exit1_1 | - | initialization/helper exited during initialization(1); initialization/helper exited during initialization(2); initialization/helper exited during initialization(3) | - | 78 ms | yes | 3 | 35.1/35.4 | 39.5/39.8 | 41.1/37.8/38.0 | 33.2/33.7 | none |
| F6b_exit1_2 | - | initialization/helper exited during initialization(1); initialization/helper exited during initialization(2); initialization/helper exited during initialization(3) | - | 86 ms | yes | 3 | 35.0/35.3 | 39.9/39.6 | 41.0/37.8/38.0 | 32.9/33.8 | none |
| F6b_exit1_3 | - | initialization/helper exited during initialization(1); initialization/helper exited during initialization(2) | - | 70 ms | yes | 2 | 35.2/35.5 | 41.3/39.7 | 41.2/37.9/38.1 | 33.3/34.1 | none |
| F6c_v2helper_1 | - | initialization/helper speaks protocol version 2, version 3 required(1); initialization/helper speaks protocol version 2, version 3 required(2); initialization/helper speaks protocol version 2, version 3 required(3) | - | 76 ms | yes | 3 | 35.0/35.6 | 41.2/39.7 | 41.2/37.8/38.1 | 33.1/33.7 | none |
| F6c_v2helper_2 | - | initialization/helper speaks protocol version 2, version 3 required(1); initialization/helper speaks protocol version 2, version 3 required(2); initialization/helper speaks protocol version 2, version 3 required(3) | - | 83 ms | yes | 4 | 35.0/35.4 | 40.4/39.7 | 41.2/37.8/38.0 | 33.1/33.9 | transient zombie (1 samples, max 0.0 s) |
| F6c_v2helper_3 | - | initialization/helper speaks protocol version 2, version 3 required(1); initialization/helper speaks protocol version 2, version 3 required(2) | - | 79 ms | yes | 2 | 35.2/35.5 | 41.2/39.7 | 41.3/37.9/38.1 | 33.1/34.0 | none |
| F6d_noexec_1 | - | - | - | 70 ms | yes | 1 | 35.0/35.5 | 41.2/39.9 | 41.3/37.8/38.1 | 33.0/34.1 | none |
| F6d_noexec_2 | - | - | - | 79 ms | yes | 1 | 35.2/35.4 | 41.5/39.8 | 41.4/37.9/38.1 | 32.9/33.9 | none |
| F7a_recycle300_3min | - | - | - | 43 ms | ? | 1 | - | - | - | - | transient zombie (4 samples, max 0.0 s) |
| F7b_recycle_stopold_1 | STOP@t+0.373 | encoding/timeout(1) | 0.52 s | 593 ms | yes | 2 | 34.6/35.0 | 41.0/39.4 | 40.9/37.5/37.8 | 32.8/33.4 | none |
| F7b_recycle_stopold_2 | STOP@t+0.443 | encoding/timeout(1) | 0.50 s | 509 ms | yes | 2 | 34.6/35.0 | 40.8/39.5 | 41.1/37.5/37.8 | 32.6/33.5 | none |
| F7b_recycle_stopold_3 | STOP@t+0.694 | encoding/timeout(1) | 0.50 s | 539 ms | yes | 2 | 34.6/35.1 | 39.7/39.7 | 40.6/37.5/37.8 | 32.8/33.4 | none |
| F7c_recycle_stopnew_1 | STOP@t+0.396 | initialization/initialization timed out(1) | 15.35 s | 75 ms | yes | 1 | 34.5/35.0 | 40.8/39.5 | 41.2/37.5/37.8 | 32.8/33.8 | none |
| F7c_recycle_stopnew_2 | STOP@t+0.369 | initialization/initialization timed out(1) | 15.16 s | 72 ms | yes | 1 | 34.5/35.0 | 40.8/39.4 | 40.9/37.5/37.8 | 32.4/33.5 | none |
| F7c_recycle_stopnew_3 | STOP@t+0.709 | initialization/initialization timed out(1) | 15.23 s | 85 ms | yes | 1 | 34.5/35.1 | 41.0/39.5 | 41.0/37.5/37.7 | 32.7/33.8 | none |
| F7d_recycle_stopnew_late_1 | STOP@t+0.893 | encoding/timeout(1) | 10.77 s | 544 ms | yes | 2 | 34.5/35.0 | 41.2/39.5 | 40.5/37.5/37.8 | 32.8/33.4 | transient zombie (1 samples, max 0.0 s) |
| F7d_recycle_stopnew_late_2 | STOP@t+2.332 | encoding/timeout(1) | 10.80 s | 559 ms | yes | 2 | 34.7/35.1 | 40.6/39.6 | 41.1/37.6/37.8 | 32.9/33.3 | transient zombie (1 samples, max 0.0 s) |
| F8a_rotate_1 | RESIZE@t+4.007 | - | 0.82 s | 269 ms | yes | 1 | 34.4/35.1 | 41.2/40.4 | 40.4/36.5/36.8 | 32.5/33.7 | none |
| F8a_rotate_c1 | RESIZE@t+4.010 | - | 1.22 s | 335 ms | yes | 1 | 34.4/35.1 | 41.3/40.6 | 40.7/36.5/36.8 | 32.6/33.6 | none |
| F8b_rotate_recovery_c1 | STOP@t+4.074 RESIZE@t+4.205 | encoding/timeout(1) | 0.89 s | 556 ms | yes | 2 | 34.5/35.1 | 40.8/40.6 | 41.0/36.5/36.8 | 32.6/33.6 | transient zombie (1 samples, max 0.0 s) |
| F8c_rotate_after_recycle_c1 | RESIZE@t+4.011 | - | 1.05 s | 255 ms | yes | 1 | 34.9/35.8 | 41.5/40.4 | 40.9/36.6/37.0 | 32.7/33.5 | none |
| F8d_reconnect_1280_c1 | - | - | - | 71 ms | yes | 1 | 34.5/34.8 | 41.3/41.2 | 40.4/35.8/36.1 | 32.9/33.9 | none |
| F9a_reconnect_backoff_3 | KILL@t+3.080 | encoding/connection lost(1) | 4.88 s | 72 ms | yes | 2 | 51.3/47.3 | 52.4/48.0 | 44.3/48.6/45.9 | 43.2/44.1 | none |
| F9a_reconnect_backoff_c1 | KILL@t+3.078 | encoding/connection lost(1) | 4.93 s | 69 ms | yes | 2 | 34.5/35.1 | 41.5/39.5 | 41.0/37.5/37.7 | 32.7/33.4 | none |
| F9a_reconnect_recovery_1 | STOP@t+3.091 | encoding/timeout(1) | - | 552 ms | yes | 2 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | transient zombie (1 samples, max 0.0 s) |
| F9a_reconnect_recovery_2 | STOP@t+3.082 | encoding/timeout(1) | - | 549 ms | yes | 2 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9a_reconnect_recovery_c1 | STOP@t+3.078 | encoding/timeout(1) | - | 69 ms | yes | 2 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/45.9 | 43.3/44.2 | none |
| F9a_reconnect_recovery_c2 | STOP@t+3.075 | encoding/timeout(1) | - | 70 ms | yes | 2 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9a_reconnect_recovery_c3 | STOP@t+3.084 | encoding/timeout(1) | 2.15 s | 67 ms | yes | 2 | 34.6/35.2 | 40.9/39.5 | 40.8/37.5/37.7 | 32.6/33.7 | none |
| F9a_reconnect_recovery_r1 | STOP@t+3.087 | encoding/timeout(1) | 3.30 s | 59 ms | yes | 2 | 34.6/35.1 | 40.9/39.6 | 40.8/37.5/37.7 | 32.7/33.5 | none |
| F9a_reconnect_recovery_r2 | STOP@t+3.077 | encoding/timeout(1) | 3.14 s | 67 ms | yes | 2 | 34.6/35.1 | 41.2/39.7 | 40.8/37.5/37.8 | 32.7/33.6 | none |
| F9b_reconnect_recycle_1 | DISCONNECT@t+3.644 | - | - | 69 ms | yes | 1 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9b_reconnect_recycle_2 | DISCONNECT@t+3.647 | - | - | 65 ms | yes | 1 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9b_reconnect_recycle_c1 | DISCONNECT@t+3.429 | - | 7.66 s | 70 ms | yes | 1 | 34.5/35.0 | 41.5/39.5 | 41.2/37.7/37.9 | 32.8/33.8 | transient zombie (1 samples, max 0.0 s) |
| F9b_reconnect_recycle_c2 | DISCONNECT@t+3.485 | - | 7.58 s | 70 ms | yes | 1 | 34.6/35.1 | 41.0/39.5 | 41.2/37.6/37.8 | 32.8/33.3 | transient zombie (1 samples, max 0.0 s) |
| F9c_two_sessions_1 | - | - | - | 69 ms | yes | 1 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9c_two_sessions_2 | - | - | - | 69 ms | yes | 1 | 51.2/47.3 | 52.6/48.0 | 44.1/48.8/46.0 | 43.3/44.2 | none |
| F9c_two_sessions_c1 | - | - | - | 69 ms | yes | 1 | 34.6/35.1 | 41.0/39.5 | 41.1/37.5/37.8 | 32.6/33.7 | none |
| F9c_two_sessions_gpuchrome_r1 | - | - | - | 71 ms | yes | 1 | 34.5/35.0 | 41.5/39.6 | 41.2/37.6/37.8 | 32.9/33.4 | none |
| F9d_term_frozen_busy_1 | STOP@t+3.086 SIGTERM@t+3.208 | encoding/timeout(1) | - | 63 ms | no | 2 | - | - | - | - | transient zombie (1 samples, max 0.0 s) |
| F9d_term_frozen_busy_2 | STOP@t+3.091 SIGTERM@t+3.211 | encoding/timeout(1) | - | 62 ms | no | 2 | - | - | - | - | none |
| F9d_term_frozen_busy_3 | STOP@t+3.079 SIGTERM@t+3.411 | encoding/timeout(1) | - | 65 ms | no | 2 | - | - | - | - | none |
| F9d_term_frozen_idle_1 | STOP@t+7.066 SIGTERM@t+8.007 | - | - | 60 ms | yes | 1 | 34.5/35.1 | 41.3/39.5 | 40.9/37.6/37.8 | - | none |
| F9d_term_pending_sleep_1 | SIGTERM@t+1.010 | initialization/initialization timed out(1) | - | 60 ms | no | 2 | - | - | - | - | none |
| F10_alt_1 | STOP@t+7.065 KILL@t+14.136 STOP@t+21.212 KILL@t+28.278 (+12) | encoding/timeout(1); encoding/timeout(2); encoding/connection lost(3); encoding/connection lost(4) | 10.79 s | 603 ms | yes | 5 | 35.1/35.4 | 41.1/39.6 | 40.9/37.9/38.0 | 33.1/33.9 | transient zombie (1 samples, max 0.0 s) |
| F10b_alt_each_helper | STOP@t+1.086 KILL@t+13.064 STOP@t+34.574 KILL@t+76.717 (+1) | encoding/timeout(1); encoding/connection lost(2); encoding/timeout(3); encoding/connection lost(4); encoding/timeout(5) GAVE UP | 10.78 s | 552 ms | yes | 6 | 35.0/35.4 | 39.2/39.6 | 41.4/37.8/38.0 | 32.9/34.0 | transient zombie (1 samples, max 0.0 s) |
| R1_clock1_avc420 | - | - | - | 1010 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.8/42.0/41.4 | 28.9/28.1 | none |
| R1_clock1_default | - | - | - | 1007 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/45.7/45.5 | 34.8/34.6 | none |
| R1_clock1_dual | - | - | - | 1009 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/45.7/45.5 | 34.8/34.6 | transient zombie (1 samples, max 0.0 s) |
| R1_clock1_x264 | - | - | - | 1027 ms | yes | 1 | 48.1/47.8 | 48.1/48.1 | 42.0/45.9/45.7 | 35.3/35.2 | none |
| R1_color10_avc420 | - | - | - | 111 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/42.2/41.6 | 28.9/28.1 | none |
| R1_color10_default | - | - | - | 123 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/45.8/45.7 | 34.8/34.6 | none |
| R1_color10_dual | - | - | - | 129 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 36.5/40.4/40.7 | 23.6/24.1 | none |
| R1_color10_x264 | - | - | - | 108 ms | yes | 1 | 48.1/47.7 | 48.1/48.1 | 42.0/46.0/45.9 | 35.3/35.2 | none |
| R1_ctext10_avc420 | - | - | - | 116 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.8/41.8/41.1 | 28.9/28.1 | none |
| R1_ctext10_default | - | - | - | 93 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.8/45.4/45.1 | 37.7/36.0 | transient zombie (1 samples, max 0.0 s) |
| R1_ctext10_dual | - | - | - | 106 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.8/45.4/45.1 | 37.7/36.0 | none |
| R1_ctext10_x264 | - | - | - | 102 ms | yes | 1 | 48.1/47.8 | 48.1/48.1 | 41.9/45.6/45.4 | 37.7/36.8 | none |
| R1_ctext10bg_avc420 | - | - | - | 113 ms | yes | 1 | 22.8/23.7 | 11.0/9.6 | 33.7/22.8/21.7 | 9.4/10.1 | none |
| R1_ctext10bg_default | - | - | - | 116 ms | yes | 1 | 34.4/34.9 | 41.3/39.6 | 39.1/37.2/37.4 | 32.7/32.0 | none |
| R1_ctext10bg_dual | - | - | - | 114 ms | yes | 1 | 34.4/34.9 | 41.3/39.6 | 39.1/37.3/37.5 | 32.5/33.4 | none |
| R1_ctext10bg_x264 | - | - | - | 98 ms | yes | 1 | 35.4/35.8 | 41.8/39.9 | 39.4/38.2/38.4 | 34.8/33.8 | none |
| R1_ctext1bg_default | - | - | - | 1009 ms | yes | 1 | 34.4/34.9 | 41.3/39.6 | 39.0/37.4/37.6 | 32.5/33.4 | none |
| R1_grey10_avc420 | - | - | - | 111 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/42.2/41.6 | 28.9/28.1 | transient zombie (1 samples, max 0.0 s) |
| R1_grey10_default | - | - | - | 121 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 39.5/45.8/45.7 | 34.8/34.6 | none |
| R1_grey10_dual | - | - | - | 124 ms | yes | 1 | 48.1/48.1 | 48.1/48.1 | 41.9/45.8/45.7 | 34.8/34.6 | none |
| R1_grey10_x264 | - | - | - | 125 ms | yes | 1 | 48.3/48.1 | 48.1/48.1 | 42.0/46.0/45.9 | 35.3/35.2 | none |
| R2_recycle1000_stall60 | STOP@t+60.060 STOP@t+120.116 STOP@t+180.172 STOP@t+240.221 (+1) | encoding/timeout(1); encoding/timeout(2); encoding/timeout(3); encoding/timeout(4); encoding/timeout(5) GAVE UP | 10.75 s | 557 ms | yes | 6 | 35.0/35.4 | 39.3/39.5 | 41.0/37.8/38.0 | 33.1/33.9 | none |
| R3_recyclefds1 | - | - | - | 109 ms | yes | 1 | 34.5/35.1 | 40.7/39.5 | 40.3/37.6/37.9 | 33.1/33.4 | transient zombie (59 samples, max 0.0 s) |
| R4_rendernode_null | - | initialization/initialization failed with status -2(1); initialization/initialization failed with status -2(2); initialization/initialization failed with status -2(3); initialization/initialization failed with status -2(4) | - | 73 ms | yes | 4 | 35.0/35.4 | 41.7/39.6 | 41.5/37.9/38.1 | 33.0/33.9 | transient zombie (2 samples, max 0.0 s) |
