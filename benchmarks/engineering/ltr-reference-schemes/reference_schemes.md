# AVC444v2 reference schemes on Mesa 26.0.8 d3d12 / AMD RX 6900 XT (rounds 2 and 3)

Core: `helper-next/vaenc-core.[ch]`. Schemes (all: one active L0 reference, POC type 2, every picture a reference
picture, log2_max_frame_num 8):

| scheme | DPB | main pictures | aux pictures | list modifications | marking |
|---|---|---|---|---|---|
| 0 single | 1 | ref = previous picture (any view) | same | none | MMCO 1 (= round 1 / libavcodec) |
| 1 short-term pair (E1) | last main + last aux, both short-term | own view, idc 1 "add" spelling when not default | same | every view switch | MMCO 1 for the view's previous picture (+ aging, below) |
| 2 aux long-term | last main short-term, last aux LongTermFrameIdx 0 | plain P: default list, sliding window | idc 2 (long_term_pic_num 0) | aux pictures only | aux: MMCO 1 (aging/extra ST only), MMCO 4 once per IDR period, MMCO 6 |
| 3 aux LT, no modification | as 2 | as 2 | default list = last main | none | as 2 |

Hard driver facts (research, re-confirmed by traces): two active references hang the encoder; idc 0 is dropped;
the IDR long_term_reference_flag is ignored; non-reference P pictures are not honoured; idc 1/2, MMCO 1/4/6 are
written as requested. Since round 3 the helper parses every coded picture's slice header (up to
dec_ref_pic_marking) and fails the picture if the driver wrote anything else than requested (`vaenc-core.c`
`check_output`, status -16).

## E2b 21.7 dB glitch (research run)
- Measured: not reproducible; deterministic replays of box N30 scheme 2 are clean and byte-identical between runs.
  In the research CSV, picture 6 (a plain main P picture, nothing special in the reference state) is 1,064 B where
  the deterministic encode gives 4,904 B; all later pictures differ slightly; only that picture was bad, so encoder
  and decoder agreed on it (no bitstream error).
- Inference: the encoder read a stale input picture. Mesa 26.0.8: `vlVaUnmapBuffer` of the derived image flushes the
  staging->surface copy without a fence; `d3d12_video_encoder_encode_bitstream` waits for the 3D context only if the
  current batch still references the surface. Mitigation in production: 16x16 `vaGetImage` after every upload.
  Not proven: 3,000 provoked pictures without the sync showed no race; the 100k with/without comparison is still
  queued (`stability/refs_summary.txt`, `race_*_fix2`).

## Conformance bugs found and fixed in round 2
- Scheme 1 (as in the research helper): an aux short-term reference kept through >= 255 main-only pictures gets the
  frame_num of a new picture. 70k run (seed 11): FFmpeg "illegal short term buffer state detected". Fix: MMCO 1 for a
  short-term reference of age MaxFrameNum-1; the next aux picture then predicts from the main view once.
- Schemes 2/3: the same for the main short-term reference during >= 255 aux-only pictures (caught by the encoder's
  model assertion at picture 12956 of the 100k plan). Fixed the same way.
- **Correction (round 3):** the round-2 draft said the pre-fix scheme-2 70k run "hit no aging case". That was false:
  the seed-11 plan has 4 aux-only stretches of >= 255 pictures (max 301), so the pre-fix scheme-2 stream contained
  frame_num reuse (7.4.3 violation). FFmpeg strict decoding reported 0 errors because the colliding picture is marked
  long-term by MMCO 6 and FFmpeg's short-term check never runs. **FFmpeg strict decode + PSNR is therefore not a
  conformance oracle for reference marking.** The evidence for conformance is:
  1. the reviewer's independent decoder model (`helper-next/tests/model/dpbcheck.py`, from H.264 7.3.3/7.4.3/8.2.4/
     8.2.5) run against the final core through a fake libva: **0 errors, schemes 0-3, 3 x 200,000 pictures each**,
     stretches of 254-600 pictures, random IDRs on both views, max short-term age 255 reached
     (`results/next/model_check.txt`); it also checks that the VA ReferenceFrames/RefPicList0[0] equal the decoder's;
  2. the per-picture self-check of the driver output (GPU runs: no false mismatch in 4 x 3,000 mixed pictures);
  3. the fixed-binary GPU reruns (below; partly still queued).

## Measured, GPU, FFmpeg strict decode + per-picture PSNR against the source (1920x1088 unless noted, CQP 22)

Research sequences (`matrix/matrix.txt`, round-2 binary after the aging fixes): 11 sequences (static N1/N5, scroll
N1/N2/N5/N30/N60, box N1/N5/N30, scroll N1 with forced IDRs on an aux (101) and a main (200) picture) x 4 schemes:
**44/44 with 0 decode errors, 0 pictures below 30 dB.** Bytes (total):

| sequence | s0 | s1 | s2 | s3 |
|---|---|---|---|---|
| static N1 (240 pics) | 79.6 MB | 0.86 MB | 0.86 MB | 37.6 MB |
| scroll N1 (480) | 159.4 MB | 26.6 MB | 26.6 MB | 82.1 MB |
| scroll N30 (248) | 13.2 MB | 8.7 MB | 8.7 MB | 10.2 MB |
| box N1 (480) | 153.5 MB | 1.93 MB | 1.93 MB | 72.8 MB |

Scheme 0 is the round-1 structure (headers identical in a trace diff; scroll N1 368,208 / 354,347 / 309,747 B per
IDR / main / aux vs round 1 368,208 / 354,359 / 309,766). Schemes 1 and 2 give the same bytes; scheme 2 needs half
the list modifications (only aux pictures).

Long mixed plans (random main-only / aux-only / dual / mixed stretches up to 300 pictures, static/scroll/box
sources, forced IDRs ~0.1 % on both views; `long/summary.txt`):

| run | binary | decode errors | <30 dB | main / aux avg Y dB | total bytes |
|---|---|---|---|---|---|
| s0 1080 70k (26,762 aux, 72 IDR, 17 on aux) | round 2 | 0 | 0 | 41.56 / 43.81 | 13.69 GB |
| s1 1080 70k | pre-aging-fix | **FAILED** (frame_num reuse) | - | - | 1.32 GB |
| s2 1080 70k | pre-aging-fix (aging case present but undetected, see correction) | 0 | 0 | 43.48 / 45.04 | 1.32 GB |
| s3 1080 70k | pre-scheme-2/3-fix | 0 | 0 | 43.51 / 43.55 | 8.58 GB |
| s0 1440 20k (7,817 aux, 26 IDR, 10 on aux) | after aging fixes | 0 | 0 | 45.41 / 45.17 | |
| s1 1440 20k | after aging fixes | 0 | 0 | 47.50 / 46.63 | |
| s2 1440 20k | after aging fixes | 0 | 0 | 47.50 / 46.51 | |

Final build (helper 39e63d7 core + self-check + level 5.1/5.2, scheme 2; `final/summary.txt`), measured:
- s2 1080 70k (same seed-11 plan): 0 decoder errors, 70,000/70,000 pictures, 0 below 30 dB, main/aux 43.51/45.04 dB.
- s2 1440 20k: 0 decoder errors, 0 below 30 dB, 47.50/46.51 dB.
- Model checker: 4 schemes x 200k, 0 errors.
- Helper stability, scheme 2: 100,000 mixed pictures, helper replaced every 25k, 0 hangs, 0 errors, latency median 9.3 / p95 12.3 / p99 18.0 ms.
- Helper stability, AVC420 (1 picture per frame, single reference): 30,000 pictures, 0 hangs, 0 errors.
- Protocol latency at 60 fps pacing, 2400 requests:

| size, pattern | median | p95 | p99 ms |
|---|---|---|---|
| 1080p M/A | 11.5 | 12.2 | 13.4 |
| 1080p M | 11.2 | 11.8 | 13.5 |
| 1440p M/A | 18.2 | 18.9 | 20.8 |
| 1440p M | 17.8 | 18.4 | 20.9 |
| AVC420 1080p | 11.3 | 13.8 | 18.8 |

Harness note: without fixed_frame_rate_flag the ffmpeg CLI drops frames when writing raw video. The first "final" long runs were therefore invalid (`final/summary.txt` note). All decodes now use `-fps_mode passthrough`. The only remaining ffmpeg messages are rawvideo muxer dts warnings, with 0 decoder messages.

The following were dropped at the feature freeze (V1.1 backlog): the scheme 1/3 GPU reruns on the fixed binary, the upload-race comparison, and the 100k helper stability runs for schemes 0/1/3. Before the freeze, the plan was: (standalone, `tools/queue2.sh`, `queue3.sh`, `tests/run_t2.sh`): fixed-binary
70k reruns of schemes 1, 2, 3 (`*_fix1`, `*_fix2`), 100k references and the upload-race comparison, T2 latency
(1080p/1440p, 2400 requests at 60 fps) and 100k-picture helper stability per scheme. The round-3 level/VUI change and
the self-check were built into the tools while these queues ran, so the later runs use the final core. The T2
latency runs share the GPU with the rig runs and are not benchmarks.

## Cost of the one cross-view picture (reviewer m5)
In schemes 2/3 a main picture after an aux-only stretch of >= 255 pictures (main reference aged out) or after an aux
IDR predicts from the aux view: measured 354,640 B average for those main pictures (scheme 2, 300-picture aux-only
stretches, `age2` test) and 346,808 B ("M<-A", 40 pictures in the 100k scheme-2 reference). Scheme 1 has the same
once-per-event cost after >= 255 main-only pictures. Both are rare in grd (aux-only pictures are frame upgrades).

## Can per-view references avoid list modifications altogether?
No, not without knowing the next view: the default RefPicList0[0] depends only on the DPB state, and after a main
picture the next picture may be either view. H.264 has no long-term -> short-term conversion, and ordering by
LongTermFrameIdx would need unbounded indices. Scheme 2 is the minimum: main pictures (the dominant main-only case
and aux->main) use the default list; only aux pictures need idc 2. Scheme 3 needs no modification, but its aux
pictures cost as much as with scheme 0.

## End to end (rig, FreeRDP 3.32.2 + FFmpeg, `T4.md`)
R1 (10 Hz coloured counter on a busy desktop): scheme 2 0.14 Mbit/s, scheme 1 0.14, x264 0.41, hw AVC420 0.08,
scheme 0 5.61 (24.67 in round 1). 1 Hz: scheme 2 0.01-0.02, scheme 0 5.28. Continuous motion: scheme 2 1.56,
scheme 0 6.55 Mbit/s. Settled pictures of all AVC444 runs in the round-1 band. SIGSTOP, recycle and an exact aux-view
fault on scheme 2 recover (x264 IDR, back to hardware with a verified IDR after 10 s).

## Recommendation
- **Default: scheme 2** (grd-next 6f7b478). Measured: same settled quality, 40x less bandwidth than scheme 0 for
  small coloured updates and 4x less in motion; main pictures are plain P pictures; aux pictures use the standard
  long-term syntax (idc 2, MMCO 4/6); every picture is self-checked against the driver output; conformant by the
  independent model over 600k pictures.
- Inferred, not tested: Microsoft decoders (mstsc / Windows App: Media Foundation + DXVA; macOS VideoToolbox).
  Long-term references with MMCO 4/6 are a well-used path in Media Foundation (Lync/Teams LTR). Before release a
  short visual test with both clients is needed; `GRD_AVC_HW_REF_SCHEME=0` is the fallback.
- Scheme 1 is equivalent in bytes but uses the rare idc-1 wrap-around spelling on every view switch: no advantage.
  Scheme 3 is only useful for a decoder that mishandles list modifications but handles long-term marking.
