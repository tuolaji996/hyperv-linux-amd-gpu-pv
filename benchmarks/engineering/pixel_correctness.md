# Pixel correctness: client display vs. server desktop (pix/pixtest.sh)

Date 2026-11-28. Server: private headless GNOME Shell on d3d12 + Chrome kiosk on `pix/testpage.html`
(moving gradient box until `MOTION`=6 s after `t_page`, then static). Client: sdl-freerdp fullscreen
in a second private headless Shell (`--virtual-monitor` = RES), `/gfx:AVC444:on`. Screenshots of both
monitors via Mutter ScreenCast at 0.3 s, 1.5 s and 4 s after the motion stopped, compared by
`pix/compare.py` (PSNR Y / Cb / Cr in dB, BT.601 YCbCr of the RGB screenshots).

## Harness fixes made before trusting any number
1. 2D canvas content (the 1-px chroma patterns) was not displayed by Chrome on the d3d12 desktop:
   patterns are now an embedded PNG (`testpage.html`, same pixels as the former canvas drawing).
2. `compare.py` used fixed screen-height fractions; at 1920x1080 the "1-px pattern" box was blank page
   below the patterns and the "gradients" box contained them. Regions now come from element boxes
   measured with headless Chrome at the same viewport (`pix/regions.sh` -> `regions_WxH.json`).
3. Motion ended ~1 s after `t_page` (page-relative timer vs. 5 s fixed load wait), so all "0.3 s" shots
   were really ~5 s after motion and `FAULT_AT=3` hit a static screen (no frame, fault not exercised).
   Motion now runs until an absolute wall-clock time (`testpage.html?until=`) = `t_page` + MOTION.
4. Alignment self-check added: luma PSNR at offsets -1..+1 px; every run below peaks at (0,0) with
   the next best offset ~17 dB lower, so the screenshots are 1:1 (same size, no scaling, no offset).
   RFX Progressive in grd is lossy (wavelet quantization; error concentrated on text edges and 64-px
   tile borders, see a diff heat map), so ~43 dB is its ceiling here, not a misalignment.
5. Client rdpgfx log level DEBUG -> TRACE (frame timestamps for gap analysis).
Results from before fixes 1-3 are kept in `pix/out/pre_timing_fix/` (not used below).

## Commands
```
cd <dev-tree>/pix
./regions.sh 1920x1080; ./regions.sh 2560x1440
./batch_d.sh rfx sw444 hw420 hw444 hw444dual hw420_1440 hw444_1440 sw444_1440 rfx_1440 hw444dual_1440 fault fault2 recycle
python3 table.py <labels>      # rows below;  python3 restore.py <labels>  # chroma restore timing
```
`batch_d.sh` calls `pixtest.sh <label>` with (NEW = build/grd444/src/gnome-remote-desktop-daemon,
H = helper444/helper-ns.sh):
| label | environment |
|---|---|
| D1_rfx | GRD_BIN=/usr/libexec/gnome-remote-desktop-daemon (stock) |
| D2_sw444 | GRD_BIN=NEW (no helper: x264, AVC444v2, 2 references) |
| D3_hw420 | GRD_BIN=NEW HELPER=H GRD_ENV=GRD_AVC_HW_AVC420=1 |
| D4_hw444 | GRD_BIN=NEW HELPER=H (final default: max. one dual frame per 1000 ms) |
| D4b_hw444_dual | GRD_BIN=NEW HELPER=H GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1 (unlimited dual frames, as handed over) |
| *_1440 | same + RES=2560x1440 |
| E1_fault_dual | as D4b + FAULT_AT=3 (SIGSTOP all helpers 3 s into the motion, dual frames active) |
| E2_fault | as D4 + FAULT_AT=3 |
| E3_recycle150 | as D4 + GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=150 |

## Results (Y / Cb / Cr PSNR, dB). The three shot times gave identical numbers in every run
(full chroma is back before the first shot, see "restore" below), so one row per run.
| run | codec negotiated (client: frames) | encoded | whole screen | coloured text | 1-px pattern | terminal | code |
|---|---|---|---|---|---|---|---|
|  D1_rfx  |  648×CAPROGRESSIVE  | n/a | 43.1 / 44.3 / 44.3 | 41.5 / 41.7 / 42.0 | 47.1 / 46.7 / 45.2 | 42.7 / 43.2 / 43.3 | 41.5 / 43.2 / 43.2 |
|  D2_sw444  |  628×AVC444v2  | 15414 kB, 48 aux | 41.4 / 37.9 / 38.1 | 40.0 / 35.1 / 35.5 | 42.2 / 40.7 / 39.7 | 41.6 / 35.9 / 36.4 | 41.4 / 38.0 / 37.8 |
|  D3_hw420  |  645×AVC420  | 2275 kB, 0 aux | 34.0 / 22.8 / 21.7 | 32.9 / 22.8 / 23.7 | 23.2 / 11.0 / 9.6 | 39.2 / 28.8 / 29.4 | 40.9 / 32.7 / 32.6 |
|  D4_hw444  |  639×AVC444v2  | 9606 kB, 15 aux | 41.3 / 37.6 / 37.8 | 39.2 / 34.5 / 35.1 | 42.6 / 40.9 / 39.7 | 41.7 / 35.7 / 36.2 | 41.2 / 37.7 / 37.5 |
|  D4b_hw444_dual  |  614×AVC444v2  | 23617 kB, 38 aux | 41.3 / 37.5 / 37.7 | 39.2 / 34.6 / 35.0 | 42.3 / 41.1 / 39.5 | 41.6 / 35.6 / 36.1 | 41.1 / 37.7 / 37.4 |
|  D1_rfx_1440  |  609×CAPROGRESSIVE  | n/a | 44.6 / 45.7 / 45.8 | 41.2 / 41.4 / 41.7 | 47.3 / 46.8 / 45.2 | 43.9 / 44.5 / 44.5 | 42.9 / 44.5 / 44.6 |
|  D2_sw444_1440  |  500×AVC444v2  | 14958 kB, 37 aux | 43.4 / 39.4 / 39.7 | 40.0 / 34.9 / 35.4 | 42.2 / 37.6 / 38.3 | 43.1 / 37.3 / 37.8 | 42.6 / 39.6 / 39.4 |
|  D3_hw420_1440  |  551×AVC420  | 1862 kB, 0 aux | 36.4 / 25.1 / 24.1 | 32.4 / 22.3 / 23.0 | 23.2 / 11.0 / 9.7 | 40.3 / 30.1 / 30.6 | 42.0 / 34.2 / 34.0 |
|  D4_hw444_1440  |  566×AVC444v2  | 2503 kB, 6 aux | 42.8 / 38.9 / 39.2 | 39.2 / 34.4 / 34.7 | 39.6 / 37.1 / 37.8 | 42.6 / 36.8 / 37.3 | 42.1 / 39.0 / 38.8 |
|  D4b_hw444_dual_1440  |  553×AVC444v2  | 3503 kB, 9 aux | 42.9 / 38.9 / 39.2 | 39.1 / 34.4 / 34.7 | 40.8 / 37.4 / 38.3 | 42.8 / 36.8 / 37.4 | 42.1 / 39.1 / 38.8 |
|  E1_fault_dual  |  601×AVC444v2  | 20630 kB, 38 aux | 41.6 / 37.8 / 38.1 | 40.0 / 35.0 / 35.4 | 42.8 / 41.3 / 39.8 | 42.0 / 35.9 / 36.5 | 41.3 / 37.9 / 37.7 |
|  E2_fault  |  626×AVC444v2  | 8542 kB, 16 aux | 41.4 / 37.9 / 38.1 | 39.4 / 34.8 / 35.3 | 42.1 / 41.3 / 39.8 | 42.0 / 35.9 / 36.5 | 41.6 / 38.2 / 37.9 |
|  E3_recycle150  |  644×AVC444v2  | 10700 kB, 16 aux | 41.0 / 37.6 / 37.9 | 39.3 / 34.5 / 35.1 | 42.9 / 40.8 / 39.7 | 42.1 / 35.7 / 36.3 | 41.5 / 37.8 / 37.6 |

`encoded` = hardware + x264 bytes for the whole run (~650 frames at 1080p, ~11 s of motion), from the grd log.

## Static-screen chroma: hardware AVC444v2 vs. AVC420 vs. software AVC444v2 (1920x1080)
| region | hw AVC420 Cb/Cr | hw AVC444v2 Cb/Cr | sw AVC444v2 Cb/Cr |
|---|---|---|---|
| coloured text | 22.8 / 23.7 | 34.5 / 35.1 | 35.1 / 35.5 |
| 1-px pattern | 11.0 / 9.6 | 40.9 / 39.7 | 40.7 / 39.7 |
(2560x1440: text 22.3/23.0 vs 34.4/34.7 vs 34.9/35.4; pattern 11.0/9.7 vs 37.1/37.8 vs 37.6/38.3.)

## How fast does full chroma come back (`restore.py`, client receive time relative to the end of motion)
The last frame of each AVC444 run is the frame upgrade (auxiliary view only, ~310 kB at 1080p,
~390 kB at 1440p): D2_sw444 +0.148 s, D4_hw444 +0.159 s, D4b +0.152 s, D4_hw444_1440 +0.291 s
(Chrome still drew until +0.195 s), E3 +0.159 s. grd sends it 60 ms after the last change
(FRAME_UPGRADE_DELAY_US). All 0.3 s shots already show full chroma.

## Visual inspection of the crops (`out/<run>/crop2-{text,pattern}-{src,dec}.png`)
- hw AVC444v2 (D4, D4b, E1-E3) and sw AVC444v2: coloured 9-14 px text on coloured backgrounds and
  the 1-px stripes/checkerboards look like the source; no stale or corrupted regions seen.
- hw AVC420: expected 4:2:0 damage: red/green 1-px stripes turn olive, blue/yellow turn grey/black,
  magenta/cyan turn lavender; coloured text has colour fringes and darker glyphs on saturated backgrounds.
- RFX: visually identical to the source at 3x; small ringing on glyph edges.

## Fault and recycle smoke tests
- E1/E2: SIGSTOP of the helper 3 s into the motion. grd: "failed during encoding after 470/466 frames
  (timeout), failure 1/5. Retrying in 10 s"; the same frame and the rest of the run were encoded with
  x264 (IDR first). Client-visible gap 509 ms / 544 ms (the 0.5 s watchdog). Session survived; final
  picture as good as without fault (table). The retry was outside the test window.
- E3: 3 recycles during motion (150 frames each): max client frame gap within 1 s of a recycle 73/68/70 ms
  (normal frame-to-frame gaps in this harness reach ~100 ms); final picture unchanged.

## Build provenance
D4_hw444, D4_hw444_1440, E1-E3: final daemon (commit 30cb126) + final helper
(sha256 8de9aab4...). D1-D3, D4b and the other 1440 runs were taken ~10 min earlier with commit
d4ff313 and the helper before the fd-count thread; the later changes only touch the dual-frame
rate limit (not active in D2/D3/D4b) and helper bookkeeping, not the encoded pictures.
