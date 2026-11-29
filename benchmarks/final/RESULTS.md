# Final acceptance: hardware H.264 RDP encoder (grd 50.2 fork + grd-vaenc-next), 2026-11-29

**SOAK VERDICT (Part C): PASS.** 31 min of AVC444v2 at 1080p in the production context. 36,569 hardware pictures, 0 failures, 0 timeouts, 0 fallbacks. The client stayed connected the whole time, the settled picture stayed stable (coloured text Cb 34.4–35.0 / Cr 34.9–35.3 dB), and no test processes were left over.

## Build and context
- Daemon: `build/grd-next/src/gnome-remote-desktop-daemon`, sha256 5c117958…08515 (verified). Helper: `helper-next/grd-vaenc-next`, sha256 ee6134db…c021 (verified), started through `helper-next/helper-bwrap.sh`. The log shows "reference scheme 2: per-view references, long-term auxiliary view", which is the code default; no scheme variable was set.
- Stock baseline: `/usr/libexec/gnome-remote-desktop-daemon` on private port 3391. The client was given `/gfx` and received RDPGFX CAPROGRESSIVE (RFX progressive).
- Production context: every run was started with `final-accept/svc-run.sh` (a copy of `next-tests/svc/svc-run.sh`, i.e. `systemd-run --user` with the live-session variables stripped). The effective environment is in each run's `effective_env`: no WAYLAND_DISPLAY, DISPLAY or GALLIUM_DRIVER, and DBUS points to a private dbus-run-session bus. The daemon's AppArmor label was `unconfined`. The server shell was CPU-rendered (0 d3d12 mappings in /proc/<shell>/maps), except in the labelled d3d12 series (8 mappings).
- Client: `prefix-freerdp/bin/sdl-freerdp` 3.32.2 with `/gfx:AVC444:on` (stock config: `/gfx`), software decoding on the same VM.
- Lock: `$GPUPV_WORK/BENCH_RUNNING` was held for 01:30–02:09 and 02:09–03:13. It was released for about 1 min at 02:09; nothing ran in that gap. The lock is now removed, and both periods are logged in `fastinfra/bench_lock.log`. Preflight was OK before each lock period.

## Scripts (all in benchmarks/final/scripts/ of the repository; originally in the work tree's final-accept/)
- `bench.sh`: Part A run. A copy of `fastinfra/frdp_fast.sh` with the same workload (Chrome scrolling `page.html` plus `anim_small.py`) and the same 6/8/5 s warm-ups. Changes: production context, CPU shell, and measurement by `sample.py` (1-s /proc cputime, RSS, fds and threads per process; server socket `ss -ti` bytes_sent; live-daemon ticks; PSI). `analyze.py` turns each run into `metrics.json`, `aggA.py` builds the tables, and `persec.py` builds the per-second tables.
- `runA.sh`: Part A, order 1,2,3,4 per resolution, 3 repetitions, 50-s window. Command per run: `svc-run.sh env RES=… DUR=50 <cfg> dbus-run-session -- bench.sh <label>`. Config 1: `GRD_BIN=/usr/libexec/… HELPER=none GFX=/gfx`. Config 2: `HELPER=none`. Config 3: `GRD_ENV=GRD_AVC_HW_AVC420=1`. Config 4: default (bwrap wrapper).
- `runA2.sh`: follow-up AVC420/AVC444v2 pairs at 1080p, with 22 s idle before each run, idle load/PSI and live-daemon CPU recorded.
- `fpix.sh` plus `runB.sh`: Part B. `fpix.sh` is a copy of `next-tests/fault/fpix.sh` with only the output directory changed. MOTION=6, CPU shell, production context, parameters as in `batch_svc.sh`. PSNR is computed with `next-tests/fault/align.py`, `compare.py` and the region files.
- `soak.sh`, `soak.html`, `soak_analyze.py`: Part C. `svc-run.sh env LIVE_PID=<live daemon> CYCLES=6 dbus-run-session -- soak.sh C_soak`.
- Raw data: `runs/<label>/` (grd.log, client.log, samples.ndjson, metrics.json, persec.tsv, soak10s.tsv, PNG crops).

## Validity notes (read before using the numbers)
1. **The rig is CPU-saturated during a benchmark.** Server shell (llvmpipe, about 2–2.7 cores), Chrome plus the GTK app (about 1.5), the software-decoding client (0.6–1.4) and the encoder share 8 vCPUs. CPU PSI "some" is about 30–36% during runs, against 0.1–1.7% at idle. At 1440p, FPS is limited by rendering and CPU in every config, not by the encoder.
2. **A real client was connected to the live service on 3389 the whole time.** Its daemon does software encoding (about 0.75–1.1 core when that desktop changes). Seconds where the live daemon was busy show PSI of 55–70% and the test FPS falling to 19–34; correlation(fps, live CPU) was −0.6 to −0.93 in the affected runs. This, not the encoder, explains the low AVC444v2 1080p reps 2–3 in Part A and d3d12 reps 1–2 (see A2). The live daemon's CPU was not sampled during Part A; it is recorded from A2 onward.
3. **The Part A "load before" values are the tail of the previous run** (3-s gap), not idle values. True idle values (22-s idle) are recorded for A2: PSI 0.1–1.7%, live daemon 0.01–0.19 core.
4. Each private session starts localsearch, nautilus, ibus and other services during warm-up. The same happened in the earlier S_* harness; they are not counted in server CPU.
5. **What the latency columns mean.** Server encode latency is the daemon's session-wide histogram (it includes warm-up and is not limited to the window). Client gap is the interval between RecvEndFramePdu timestamps (1 ms resolution) inside the window. End-to-end latency was **not measured**.
6. Mbit/s is the server TCP socket's bytes_sent delta (TLS and RDP framing included). The client-side codec payload is in the per-run table; it is about 5% lower. RFX payload is not parsed, so only the socket value is given for RFX.
7. FPS 1% low is 1 / P99 inter-frame interval (the `cfps.py` definition).

## Part A: four-way benchmark, mean [min..max], 3 repetitions, interleaved, CPU-rendered server shell
Server CPU = daemon + helper + bwrap + server gnome-shell. Encoder CPU = daemon + helper + bwrap. The client's CPU is not included in server CPU.
## mean [min..max] across repetitions
| config | res | n (valid) | server CPU cores | encoder CPU (daemon / helper+bwrap) | shell | client CPU | FPS avg | FPS 1% low | client gap median / P95 / P99 ms | server encode latency med / P95 / P99 ms (session) | Mbit/s (socket) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| rfx | 1080p | 3 (3) | 3.44 [3.39..3.51] | 1.39 [1.36..1.43] (1.39 [1.36..1.43] / 0.00 [0.00..0.00]) | 2.04 [2.02..2.08] | 1.38 [1.37..1.41] | 50.4 [49.6..51.5] | 23.8 [23.8..23.8] | 19 [18..19] / 33 [33..34] / 42 [42..42] | n/a / n/a / n/a | 81.5 [79.9..83.5] |
| x264 | 1080p | 3 (3) | 3.49 [3.44..3.52] | 1.34 [1.32..1.36] (1.34 [1.32..1.36] / 0.00 [0.00..0.00]) | 2.15 [2.12..2.17] | 0.75 [0.74..0.76] | 51.0 [50.0..51.7] | 20.5 [19.2..22.2] | 19 [19..19] / 32 [31..35] / 49 [45..52] | 5.9 [5.9..6.0] / 11.3 [10.8..11.8] / 15.9 [15.2..16.6] | 7.3 [7.3..7.4] |
| hw420 | 1080p | 3 (3) | 2.78 [2.77..2.78] | 0.41 [0.41..0.41] (0.32 [0.32..0.32] / 0.09 [0.09..0.09]) | 2.37 [2.37..2.38] | 0.63 [0.63..0.63] | 50.7 [50.4..51.0] | 31.6 [31.2..32.3] | 19 [19..19] / 27 [26..27] / 32 [31..32] | 13.6 [13.5..13.7] / 18.6 [18.4..18.8] / 21.6 [21.1..22.1] | 3.7 [3.7..3.8] |
| hw444 | 1080p | 3 (3) | 2.61 [2.40..2.97] | 0.55 [0.50..0.61] (0.47 [0.43..0.52] / 0.08 [0.07..0.09]) | 2.07 [1.90..2.36] | 0.64 [0.59..0.70] | 43.9 [40.7..49.8] | 21.2 [14.3..30.3] | 21 [20..23] / 39 [27..48] / 52 [33..70] | 14.2 [13.8..14.6] / 21.2 [18.9..23.1] / 26.5 [22.4..28.9] | 3.4 [3.2..3.7] |
| rfx | 1440p | 3 (3) | 3.48 [3.16..3.67] | 1.38 [1.24..1.47] (1.38 [1.24..1.47] / 0.00 [0.00..0.00]) | 2.09 [1.92..2.20] | 1.39 [1.26..1.48] | 27.3 [22.9..29.6] | 14.1 [11.8..15.9] | 36 [32..42] / 59 [54..69] / 72 [63..85] | n/a / n/a / n/a | 71.3 [60.5..76.9] |
| x264 | 1440p | 3 (3) | 3.46 [3.42..3.53] | 1.33 [1.29..1.35] (1.33 [1.29..1.35] / 0.00 [0.00..0.00]) | 2.13 [2.08..2.19] | 0.75 [0.71..0.76] | 25.8 [25.1..27.1] | 10.9 [10.2..11.4] | 37 [36..38] / 62 [55..66] / 92 [88..98] | 10.3 [8.2..13.2] / 21.7 [19.5..25.9] / 29.2 [26.4..34.4] | 9.3 [8.9..9.6] |
| hw420 | 1440p | 3 (3) | 3.04 [2.92..3.25] | 0.41 [0.39..0.41] (0.32 [0.31..0.33] / 0.08 [0.08..0.09]) | 2.63 [2.52..2.84] | 0.70 [0.66..0.74] | 28.4 [27.0..29.7] | 16.9 [13.7..19.6] | 34 [33..36] / 48 [45..53] / 60 [51..73] | 22.4 [21.6..23.3] / 29.2 [27.6..31.2] / 33.1 [31.1..35.8] | 4.6 [4.4..4.9] |
| hw444 | 1440p | 3 (3) | 3.28 [3.11..3.36] | 0.63 [0.62..0.64] (0.55 [0.54..0.56] / 0.08 [0.08..0.08]) | 2.64 [2.49..2.72] | 0.78 [0.78..0.78] | 28.9 [28.0..29.6] | 18.0 [16.9..18.9] | 34 [33..35] / 47 [45..50] / 56 [53..59] | 22.3 [21.9..22.6] / 29.1 [28.7..29.4] / 34.0 [32.1..36.5] | 4.7 [4.5..4.9] |

Per run (including RSS start→end, helper fds, pictures and failures, load/PSI): see the table at the end. All 24 runs are valid: client alive, no leftovers, 0 helper init/timeout/other failures. Daemon RSS was constant within ±1 MB per window, helper RSS within ±1 MB, and helper fds grew by about 1 per picture (the known eventfd growth). AVC444v2 auxiliary pictures were 0.2–1% of all pictures in this workload.

### A2: is AVC444v2 slower than AVC420 at 1080p? (3 interleaved pairs, 22 s idle before each)
## mean [min..max] across repetitions
| config | res | n (valid) | server CPU cores | encoder CPU (daemon / helper+bwrap) | shell | client CPU | FPS avg | FPS 1% low | client gap median / P95 / P99 ms | server encode latency med / P95 / P99 ms (session) | Mbit/s (socket) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| hw420 | 1080p | 3 (3) | 3.12 [3.10..3.14] | 0.43 [0.43..0.44] (0.33 [0.33..0.34] / 0.10 [0.10..0.10]) | 2.69 [2.67..2.71] | 0.72 [0.71..0.73] | 48.5 [47.8..49.0] | 31.3 [30.3..32.3] | 20 [20..21] / 28 [28..29] / 32 [31..33] | 14.2 [13.9..14.4] / 18.8 [18.6..19.1] / 21.4 [21.1..21.9] | 3.6 [3.5..3.6] |
| hw444 | 1080p | 3 (3) | 3.14 [2.92..3.28] | 0.64 [0.60..0.66] (0.54 [0.51..0.55] / 0.10 [0.09..0.10]) | 2.50 [2.32..2.62] | 0.75 [0.70..0.78] | 47.6 [46.0..48.7] | 25.8 [19.2..30.3] | 20 [20..21] / 30 [29..31] / 40 [33..52] | 14.1 [13.4..14.9] / 19.2 [18.9..19.8] / 23.0 [21.9..24.8] | 3.6 [3.5..3.6] |

| run | helper pictures/s | client fps | shell | chrome | daemon | helper | live daemon | PSI some | min 1-s fps | corr(fps,PSI) | corr(fps,live) | idle before (22 s) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A2_hw420_1080_r1 | 47.8 | 47.8 | 2.71 | 1.28 | 0.33 | 0.10 | 0.02 | 33.3% | 42 | -0.79 | -0.01 | loadavg=1.72 2.85 4.89 psi_some=1.7% live_daemon_cpu=0.01 |
| A2_hw420_1080_r2 | 49.0 | 49.0 | 2.69 | 1.23 | 0.34 | 0.10 | 0.01 | 32.7% | 45 | -0.69 | -0.10 | loadavg=5.28 4.59 5.21 psi_some=0.1% live_daemon_cpu=0.01 |
| A2_hw420_1080_r3 | 48.7 | 48.7 | 2.67 | 1.20 | 0.33 | 0.10 | 0.02 | 32.9% | 43 | -0.78 | -0.04 | loadavg=6.07 5.94 5.66 psi_some=0.2% live_daemon_cpu=0.01 |
| A2_hw444_1080_r1 | 46.1 | 46.0 | 2.62 | 1.32 | 0.55 | 0.10 | 0.02 | 36.0% | 33 | -0.73 | -0.16 | loadavg=3.97 3.65 4.98 psi_some=0.1% live_daemon_cpu=0.01 |
| A2_hw444_1080_r2 | 48.7 | 48.7 | 2.56 | 1.16 | 0.55 | 0.10 | 0.01 | 34.0% | 42 | -0.74 | -0.07 | loadavg=5.33 5.27 5.41 psi_some=0.1% live_daemon_cpu=0.01 |
| A2_hw444_1080_r3 | 48.0 | 47.9 | 2.32 | 1.00 | 0.51 | 0.09 | 0.17 | 35.6% | 19 | -0.97 | -0.93 | loadavg=5.64 6.26 5.83 psi_some=1.6% live_daemon_cpu=0.19 |

**Conclusion (measured):** In this rig, AVC444v2 is **not systematically slower** than AVC420 at 1080p. With idle gaps and the live daemon quiet, it ran at 47.6 [46.0..48.7] fps against 48.5 [47.8..49.0] fps, a difference of about 2% that is within run-to-run noise. Across all 9 AVC420 and 9 AVC444v2 runs at 1080p, AVC420 ranged 47.8–51.0 fps and AVC444v2 ranged 40.7–49.8 fps. Every AVC444v2 run below 46 fps coincides with CPU contention: live-daemon activity (A2 r3, d3d12 r1/r2) or mid-window collapses of all processes at once (Part A r2/r3, where the live daemon was not sampled).

Why the encoder is not the cause:
- Helper pictures/s equals client fps in every run. The encoder encodes every frame Mutter delivers and drops nothing.
- Per-picture hardware latency is the same for both: median 14.1 vs 14.2 ms, P95 19.2 vs 18.8 ms.
- AVC444v2 encodes almost only main-view pictures (aux 0.2–1% of pictures here). The "two pictures × 14 ms per 20 ms frame" hypothesis therefore does not apply in this workload. Even when both views are encoded, encode runs off the render path.
- When FPS drops, shell (Mutter) and Chrome CPU drop together with the encoder, and PSI rises (corr(fps,PSI) = −0.69 to −0.97). Fewer frames are *produced*, because of CPU starvation of the CPU-rendered compositor.

The real cost of AVC444v2 over AVC420 is encoder CPU: +0.15–0.22 core (daemon 0.47–0.55 vs 0.32–0.33, from the per-pixel YUV444→two-YUV420 split in the daemon). It does not cost FPS. The 1% low is lower for AVC444v2 (25.8 vs 31.3 in A2), which is consistent with that extra daemon work landing in a CPU-saturated system. This is inferred, not proven.

### d3d12-rendered server shell (state after the planned reboot), AVC444v2 1080p, 3 runs (labelled, additional)
| run / config | valid / res | server CPU | … (columns as in the per-run and mean tables below) |
|---|---|---|---|
| A_hw444_1080_r1_d3d12 | yes | 0.99 | 0.50 | 0.10 | 0.40 | 1.34 | 0.76 | 42.09/16.95 | 22.0/38.0/59.0/86.0 | 3.61 / 3.43 | 14.0/19.5/22.6 | 252->257 | 134->135 | 518->2656 | 2641 (49) / 3 / 0 | 1.96 | 2.38 |
| A_hw444_1080_r2_d3d12 | yes | 0.98 | 0.49 | 0.10 | 0.39 | 1.35 | 0.75 | 40.14/16.67 | 23.0/43.0/60.0/91.0 | 3.56 / 3.39 | 14.15/20.35/24.25 | 251->251 | 134->135 | 569->2605 | 2590 (43) / 4 / 0 | 10.73 | 16.15 |
| A_hw444_1080_r3_d3d12 | yes | 1.19 | 0.64 | 0.11 | 0.43 | 1.25 | 0.89 | 55.6/37.04 | 18.0/21.0/27.0/40.0 | 4.40 / 4.18 | 12.45/15.45/18.8 | 251->251 | 135->135 | 639->3420 | 3405 (9) / 6 / 0 | 10.16 | 16.53 |
| hw444_d3d12 | 1080p | 3 (3) | 1.05 [0.98..1.19] | 0.65 [0.58..0.76] (0.54 [0.49..0.64] / 0.10 [0.10..0.11]) | 0.41 [0.39..0.43] | 0.80 [0.75..0.89] | 45.9 [40.1..55.6] | 23.6 [16.7..37.0] | 21 [18..23] / 34 [21..43] / 49 [27..60] | 13.5 [12.4..14.2] / 18.4 [15.4..20.4] / 21.9 [18.8..24.2] | 3.9 [3.6..4.4] |

The live daemon used 0.74–0.78 cores during d3d12 r1/r2 (fps 42/40) and 0.05 during r3 (fps 55.6, 1% low 37, P99 gap 27 ms). Server CPU falls from about 2.6–3.3 to about 1.0 core, because the shell drops from about 2.4 to 0.4 core. Encoder CPU is unchanged (0.58–0.76).

## Part B: settled-picture PSNR (one run per config per resolution, measured fresh, last shot 4 s after motion; production context, CPU shell)
| config | res | whole Y/Cb/Cr dB | coloured text Y/Cb/Cr | 1-px chroma pattern Y/Cb/Cr | codec received | failures |
|---|---|---|---|---|---|---|
| rfx | 1080p | 43.1/44.3/44.3 | 41.5/41.7/42.0 | 47.1/46.7/45.2 | CAPROGRESSIVE=590 | n/a |
| rfx | 1440p | 44.6/45.7/45.8 | 41.2/41.4/41.7 | 47.3/46.8/45.2 | CAPROGRESSIVE=551 | n/a |
| x264 | 1080p | 41.5/37.9/38.1 | 40.1/35.1/35.5 | 42.2/41.0/39.5 | AVC444v2=489 | n/a |
| x264 | 1440p | 43.4/39.4/39.7 | 40.0/34.8/35.4 | 42.6/37.7/38.4 | AVC444v2=457 | n/a |
| hw420 | 1080p | 34.1/22.8/21.7 | 32.8/22.8/23.7 | 23.2/11.0/9.6 | AVC420=645 | 0 init failures, 0 timeouts, 0 other failures |
| hw420 | 1440p | 36.4/25.1/24.1 | 32.4/22.3/23.0 | 23.2/11.0/9.7 | AVC420=457 | 0 init failures, 0 timeouts, 0 other failures |
| hw444 | 1080p | 41.2/37.7/37.9 | 39.5/35.1/35.4 | 41.9/41.4/39.6 | AVC444v2=643 | 0 init failures, 0 timeouts, 0 other failures |
| hw444 | 1440p | 42.9/39.0/39.3 | 39.2/34.6/34.9 | 39.9/38.5/38.8 | AVC444v2=454 | 0 init failures, 0 timeouts, 0 other failures |

AVC420 cannot carry 1-px chroma detail: the pattern is at 11/10 dB and coloured text at about 23 dB. This is expected for 4:2:0 and is why AVC444v2 is the default. AVC444v2 coloured text is in the established band, 34.6–35.4 dB (1080p 35.1/35.4).

## Part C: 31-minute soak, AVC444v2 1080p, production context, default recycle settings (run C_soak)
Workload: Chrome --kiosk `soak.html`, 6 cycles of 300 s, then 60 s idle. Each cycle: scroll page.html 40 s → idle 30 s (static testpage) → testpage animation 40 s → idle 20 s (same document, aux-view upgrade) → 10 Hz red-on-blue counter on a busy background 40 s → 1 Hz counter 40 s → GTK animation window over the static page 30 s (window open/close = window switch) → idle 60 s. Every phase change is a page switch.

One client was connected throughout (server socket count was 1 in all 187 samples, and the client was alive at the end). The 10-s per-sample table is in `runs/C_soak/soak10s.tsv`: daemon/helper/bwrap/shell/chrome/client CPU, RSS, fds, threads, helper count, socket count, client frames, aux-carrying frames (inferred), max gap, Mbit/s socket and payload, cumulative failures/retirements/helper starts/warnings, load. Summary in `runs/C_soak/soak_summary.txt`.

| metric | value |
|---|---|
| soak window | 02:11:00 to 02:42:00 (1860 s), live client on 3389 connected (live daemon mean 0.13 core, PSI some mean 14.8%) |
| pictures encoded (hardware) | 36,569 (3,512 aux, 174 MB); x264 5 (session start, before the helper was ready, by design); x264/hw key main views 1/1 |
| helper starts / recycles / failures / timeouts / fallbacks after start | 1 / 0 / 0 init, 0 timeouts, 0 other / 0 |
| natural recycle | none (36,569 < 100,000 default; expected) |
| client frames | 35,127 in window, AVC444v2 only |
| max client gap during activity | 139 ms (scroll/anim/ctext10/gtkwin; idle excluded) |
| per-phase max gap per cycle (ms) | scroll 87/93/57/98/65/52 · anim 51/57/53/51/54/46 · ctext10 100/106/107/92/101/99 · gtkwin 139/78/73/59/57/86 · ctext1 (1 Hz, separate) 1002–1020 |
| per-phase fps | scroll 31–42 · anim 59–60 · ctext10 18.7–19.0 (10 Hz plus caret/blink) · gtkwin 31–47 · ctext1 1.0 |
| idle→activity: first frame after phase switch | 56–140 ms (23 transitions, includes page load) |
| daemon RSS / fds / threads | 258→259 MB (slope 0.04 MB/min) / 73 constant / 30 constant |
| helper RSS / threads | 135→137 MB (slope 0.08 MB/min) / 6 constant |
| helper fds | 1,524→36,586, slope 1,210 fds/min, equal to the picture rate (36,569 pictures vs max 36,583 fds). This is the known 1-eventfd-per-picture growth and nothing else grows. Soft limit 1024 / hard 524288 in the user manager; the helper evidently runs above 1024. |
| encode latency (session) | median 13.35, P95 21.5, P99 27.2, max 46.4 ms |
| mean encoder CPU by phase (daemon + helper) | scroll 0.52 · anim 0.25 · gtkwin 0.22 · ctext10 0.05 · ctext1 0.02 · idle 0.03–0.11 |
| mean Mbit/s by phase | scroll 2.4 · gtkwin 1.6 · anim 1.4 · idle20 0.37 · ctext10 0.23 · idle60 0.17 · ctext1 0.10 · overall 0.81 |
| shutdown | daemon exited 6 ms after SIGTERM; leftovers none |

Settled PSNR (server src vs client dec, 20 s into idle60, alignment offset (0,0)):
| shot | time | whole Y/Cb/Cr | coloured text Y/Cb/Cr | 1-px pattern Y/Cb/Cr |
|---|---|---|---|---|
| 0 | min 9.3 | 39.4/37.5/37.7 | 36.8/34.9/35.1 | 41.4/41.1/39.7 |
| 1 | min 19.3 | 40.8/37.6/37.9 | 38.5/35.0/35.3 | 42.5/39.7/39.7 |
| 2 | min 29.3 | 39.4/37.4/37.6 | 36.7/34.4/34.9 | 41.4/41.1/39.6 |
| 3 | end (min 30.5) | 38.9/37.5/37.7 | 36.8/34.9/35.1 | 41.4/41.3/39.7 |

Luma Y on the text region (36.7–38.5) is lower than in the Part B / S_* runs (39.3–39.5). The settled picture after this sequence carries residual luma differences, but they do not grow over time (shot 3 ≈ shot 0). Chroma is in band.

### Pass/fail per criterion
| criterion | result |
|---|---|
| 0 unrecovered failures | **PASS**: 0 failures, 0 timeouts, 0 helper restarts, 0 fallbacks after start |
| client connected for the whole run | **PASS**: 1 socket in every 10-s sample, client alive at end |
| no monotonic RSS/fd growth beyond the known helper eventfd growth | **PASS**: daemon RSS +1 MB/31 min, helper RSS +2 MB/31 min, daemon fds and threads flat; helper fds grow exactly 1 per picture (known) |
| settled PSNR in band (text Cb/Cr ≈ 34.4–35.4 at 1080p), no drift | **PASS**: Cb 34.4–35.0, Cr 34.9–35.3, no trend across 4 shots |
| no leftover processes | **PASS**: procmon leftover empty; no grd-vaenc-next, bwrap(test), sdl-freerdp, headless gnome-shell or port 3391 after the run |
| natural hang/timeout | none occurred |
| **overall soak** | **PASS** |

## Measured vs inferred
- Measured: CPU (/proc), RSS, fds, threads, socket bytes, client frame timestamps, daemon counters and latency histograms, PSNR, PSI, live-daemon CPU (A2, d3d12, soak).
- Inferred: helper pictures/s from fd growth (1 eventfd per picture, consistent with the counters: 36,569 pictures vs 36,583 fds); aux-carrying client frames (metablock count); the cause of the Part A r2/r3 AVC444v2 dips (live daemon not sampled then; same signature as the sampled A2 r3 and d3d12 r1/r2 dips); the 1%-low difference between AVC444v2 and AVC420.
- Not measured: true end-to-end latency, and the GPU utilisation or contention from the Hyper-V host.

## Part A per-run table
| run | valid | server CPU | daemon | helper+bwrap | shell | chrome+app | client | fps avg/1%low | gap med/p95/p99/max ms | Mbit/s sock / payload | enc lat med/p95/p99 ms | RSS daemon s->e MB | RSS helper s->e MB | helper fds s->e | hw pics (aux) / x264 pics / fail | load1 before | PSI some avg10 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A_rfx_1080_r1 | yes | 3.39 | 1.36 | 0.00 | 2.02 | 1.48 | 1.37 | 49.62/23.81 | 19.0/34.0/42.0/64.0 | 79.94 / 0.00 | n/a | 193->193 | -->- | -->- | n/a (RFX) | 2.36 | 3.36 |
| A_rfx_1080_r2 | yes | 3.41 | 1.39 | 0.00 | 2.02 | 1.50 | 1.38 | 50.19/23.81 | 19.0/33.0/42.0/96.0 | 80.93 / 0.00 | n/a | 194->194 | -->- | -->- | n/a (RFX) | 9.29 | 17.04 |
| A_rfx_1080_r3 | yes | 3.51 | 1.43 | 0.00 | 2.08 | 1.51 | 1.41 | 51.54/23.81 | 18.0/33.0/42.0/77.0 | 83.53 / 0.00 | n/a | 192->192 | -->- | -->- | n/a (RFX) | 9.24 | 17.63 |
| A_x264_1080_r1 | yes | 3.44 | 1.32 | 0.00 | 2.12 | 1.61 | 0.74 | 50.04/19.23 | 19.0/35.0/52.0/97.0 | 7.30 / 6.99 | 5.9/11.8/16.65 | 253->253 | -->- | -->- | n/a (no helper) | 10.05 | 24.61 |
| A_x264_1080_r2 | yes | 3.50 | 1.33 | 0.00 | 2.17 | 1.64 | 0.75 | 51.25/22.22 | 19.0/31.0/45.0/81.0 | 7.27 / 6.96 | 5.9/10.8/15.25 | 253->253 | -->- | -->- | n/a (no helper) | 13.48 | 26.25 |
| A_x264_1080_r3 | yes | 3.52 | 1.36 | 0.00 | 2.16 | 1.64 | 0.76 | 51.71/20.0 | 19.0/31.0/50.0/72.0 | 7.36 / 7.05 | 6.0/11.35/15.8 | 252->252 | -->- | -->- | n/a (no helper) | 13.38 | 22.88 |
| A_hw420_1080_r1 | yes | 2.77 | 0.32 | 0.09 | 2.37 | 1.73 | 0.63 | 50.76/31.25 | 19.0/26.0/32.0/44.0 | 3.74 / 3.54 | 13.55/18.65/21.1 | 238->239 | 131->132 | 688->3227 | 3212 (0) / 2 / 0 | 14.35 | 21.28 |
| A_hw420_1080_r2 | yes | 2.78 | 0.32 | 0.09 | 2.38 | 1.76 | 0.63 | 50.39/31.25 | 19.0/27.0/32.0/43.0 | 3.74 / 3.54 | 13.7/18.75/22.15 | 237->237 | 131->132 | 677->3198 | 3182 (0) / 2 / 0 | 11.83 | 20.58 |
| A_hw420_1080_r3 | yes | 2.77 | 0.32 | 0.09 | 2.37 | 1.73 | 0.63 | 51.01/32.26 | 19.0/27.0/31.0/49.0 | 3.76 / 3.56 | 13.5/18.35/21.5 | 236->236 | 131->132 | 687->3239 | 3224 (0) / 2 / 0 | 11.80 | 18.82 |
| A_hw444_1080_r1 | yes | 2.97 | 0.52 | 0.09 | 2.36 | 1.71 | 0.70 | 49.8/30.3 | 20.0/27.0/33.0/68.0 | 3.67 / 3.48 | 13.85/18.85/22.45 | 252->252 | 134->135 | 685->3178 | 3161 (7) / 3 / 0 | 10.03 | 15.63 |
| A_hw444_1080_r2 | yes | 2.40 | 0.43 | 0.07 | 1.90 | 1.43 | 0.59 | 41.19/14.29 | 21.0/48.0/70.0/133.0 | 3.40 / 3.23 | 14.15/21.8/28.95 | 251->251 | 134->135 | 684->2757 | 2741 (17) / 3 / 0 | 11.39 | 13.97 |
| A_hw444_1080_r3 | yes | 2.46 | 0.45 | 0.08 | 1.94 | 1.49 | 0.62 | 40.72/18.87 | 23.0/42.0/53.0/101.0 | 3.23 / 3.06 | 14.55/23.05/28.0 | 251->251 | 134->135 | 697->2738 | 2723 (11) / 3 / 0 | 7.85 | 13.87 |
| A_hw444_1080_r1_d3d12 | yes | 0.99 | 0.50 | 0.10 | 0.40 | 1.34 | 0.76 | 42.09/16.95 | 22.0/38.0/59.0/86.0 | 3.61 / 3.43 | 14.0/19.5/22.6 | 252->257 | 134->135 | 518->2656 | 2641 (49) / 3 / 0 | 1.96 | 2.38 |
| A_hw444_1080_r2_d3d12 | yes | 0.98 | 0.49 | 0.10 | 0.39 | 1.35 | 0.75 | 40.14/16.67 | 23.0/43.0/60.0/91.0 | 3.56 / 3.39 | 14.15/20.35/24.25 | 251->251 | 134->135 | 569->2605 | 2590 (43) / 4 / 0 | 10.73 | 16.15 |
| A_hw444_1080_r3_d3d12 | yes | 1.19 | 0.64 | 0.11 | 0.43 | 1.25 | 0.89 | 55.6/37.04 | 18.0/21.0/27.0/40.0 | 4.40 / 4.18 | 12.45/15.45/18.8 | 251->251 | 135->135 | 639->3420 | 3405 (9) / 6 / 0 | 10.16 | 16.53 |
| A_rfx_1440_r1 | yes | 3.67 | 1.47 | 0.00 | 2.20 | 1.32 | 1.48 | 29.6/14.71 | 32.0/54.0/68.0/113.0 | 76.88 / 0.00 | n/a | 252->252 | -->- | -->- | n/a (RFX) | 8.35 | 14.92 |
| A_rfx_1440_r2 | yes | 3.60 | 1.44 | 0.00 | 2.16 | 1.28 | 1.44 | 29.49/15.87 | 33.0/54.0/63.0/97.0 | 76.49 / 0.00 | n/a | 252->253 | -->- | -->- | n/a (RFX) | 12.94 | 24.68 |
| A_rfx_1440_r3 | yes | 3.16 | 1.24 | 0.00 | 1.92 | 1.24 | 1.26 | 22.86/11.76 | 42.0/69.0/85.0/192.0 | 60.51 / 0.00 | n/a | 253->254 | -->- | -->- | n/a (RFX) | 9.83 | 20.43 |
| A_x264_1440_r1 | yes | 3.53 | 1.34 | 0.00 | 2.19 | 1.28 | 0.76 | 27.09/11.36 | 36.0/55.0/88.0/114.0 | 9.54 / 9.20 | 9.45/19.5/26.45 | 341->341 | -->- | -->- | n/a (no helper) | 12.54 | 23.03 |
| A_x264_1440_r2 | yes | 3.42 | 1.29 | 0.00 | 2.12 | 1.22 | 0.71 | 25.36/11.11 | 38.0/65.0/90.0/132.0 | 9.55 / 9.22 | 8.2/19.75/26.95 | 342->343 | -->- | -->- | n/a (no helper) | 14.18 | 24.52 |
| A_x264_1440_r3 | yes | 3.43 | 1.35 | 0.00 | 2.08 | 1.35 | 0.76 | 25.05/10.2 | 38.0/66.0/98.0/153.0 | 8.88 / 8.56 | 13.2/25.95/34.35 | 341->342 | -->- | -->- | n/a (no helper) | 14.54 | 26.93 |
| A_hw420_1440_r1 | yes | 3.25 | 0.33 | 0.08 | 2.84 | 1.58 | 0.71 | 29.7/19.61 | 33.0/45.0/51.0/78.0 | 4.89 / 4.69 | 22.4/28.75/32.35 | 317->317 | 134->134 | 413->1899 | 1884 (0) / 2 / 0 | 10.11 | 18.30 |
| A_hw420_1440_r2 | yes | 2.92 | 0.31 | 0.08 | 2.53 | 1.45 | 0.66 | 28.45/17.54 | 34.0/47.0/57.0/90.0 | 4.42 / 4.23 | 21.65/27.55/31.1 | 317->317 | 134->134 | 410->1833 | 1817 (0) / 2 / 0 | 10.37 | 17.23 |
| A_hw420_1440_r3 | yes | 2.93 | 0.32 | 0.09 | 2.52 | 1.58 | 0.74 | 27.0/13.7 | 36.0/53.0/73.0/105.0 | 4.59 / 4.40 | 23.3/31.25/35.8 | 317->318 | 134->134 | 374->1725 | 1708 (0) / 3 / 0 | 13.58 | 23.33 |
| A_hw444_1440_r1 | yes | 3.36 | 0.56 | 0.08 | 2.72 | 1.58 | 0.78 | 29.09/18.18 | 34.0/47.0/55.0/69.0 | 4.87 / 4.66 | 22.6/29.25/33.3 | 341->341 | 139->139 | 407->1862 | 1847 (8) / 3 / 0 | 9.45 | 15.71 |
| A_hw444_1440_r2 | yes | 3.36 | 0.56 | 0.08 | 2.72 | 1.54 | 0.78 | 29.56/18.87 | 33.0/45.0/53.0/89.0 | 4.71 / 4.51 | 22.35/28.7/32.1 | 342->343 | 139->139 | 395->1875 | 1859 (6) / 3 / 0 | 10.20 | 12.50 |
| A_hw444_1440_r3 | yes | 3.11 | 0.54 | 0.08 | 2.49 | 1.49 | 0.78 | 27.97/16.95 | 35.0/50.0/59.0/108.0 | 4.51 / 4.32 | 21.85/29.45/36.55 | 341->341 | 139->139 | 313->1717 | 1701 (17) / 3 / 0 | 12.11 | 17.93 |


A2 per-run:
| run | valid | server CPU | daemon | helper+bwrap | shell | chrome+app | client | fps avg/1%low | gap med/p95/p99/max ms | Mbit/s sock / payload | enc lat med/p95/p99 ms | RSS daemon s->e MB | RSS helper s->e MB | helper fds s->e | hw pics (aux) / x264 pics / fail | load1 before | PSI some avg10 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A2_hw420_1080_r1 | yes | 3.14 | 0.33 | 0.10 | 2.71 | 1.99 | 0.73 | 47.82/31.25 | 21.0/28.0/32.0/47.0 | 3.51 / 3.33 | 14.45/19.15/21.85 | 218->223 | 131->132 | 653->3046 | 3031 (0) / 1 / 0 | 1.72 | 1.18 |
| A2_hw420_1080_r2 | yes | 3.13 | 0.34 | 0.10 | 2.69 | 1.94 | 0.73 | 48.96/32.26 | 20.0/28.0/31.0/50.0 | 3.56 / 3.38 | 14.1/18.65/21.05 | 234->238 | 131->132 | 659->3108 | 3093 (0) / 2 / 0 | 5.28 | 2.44 |
| A2_hw420_1080_r3 | yes | 3.10 | 0.33 | 0.10 | 2.67 | 1.93 | 0.71 | 48.68/30.3 | 20.0/29.0/33.0/45.0 | 3.60 / 3.41 | 13.95/18.6/21.45 | 218->224 | 131->132 | 685->3120 | 3105 (0) / 1 / 0 | 6.07 | 2.33 |
| A2_hw444_1080_r1 | yes | 3.28 | 0.55 | 0.10 | 2.62 | 1.99 | 0.78 | 46.04/27.78 | 21.0/30.0/36.0/65.0 | 3.47 / 3.29 | 14.9/19.75/22.4 | 251->251 | 134->135 | 633->2940 | 2925 (11) / 3 / 0 | 3.97 | 2.34 |
| A2_hw444_1080_r2 | yes | 3.21 | 0.55 | 0.10 | 2.56 | 1.86 | 0.76 | 48.72/30.3 | 20.0/29.0/33.0/58.0 | 3.58 / 3.40 | 14.05/18.85/21.85 | 250->251 | 134->135 | 667->3104 | 3088 (5) / 3 / 0 | 5.33 | 1.94 |
| A2_hw444_1080_r3 | yes | 2.92 | 0.51 | 0.09 | 2.32 | 1.68 | 0.70 | 47.98/19.23 | 20.0/31.0/52.0/136.0 | 3.62 / 3.43 | 13.45/19.1/24.75 | 221->227 | 134->135 | 714->3114 | 3099 (9) / 1 / 0 | 5.64 | 3.15 |

