# Display validation on the reference VM

The isolated FreeRDP test used the RX 6900 XT VM, D3D12 VA-API from Mesa
26.0.8-1ubuntu0.3 and patched GNOME Remote Desktop 50.2. Each 4K mode ran
three times on the same test page with six seconds of motion. The
[display procedure](../../../docs/validation/display-layouts.md) describes
the captures. The per-run numeric records are in [runs/](runs/).
Each record includes negotiated codec, active encoder pictures, encode
latency by encoder, sampled helper RSS and descriptors, and per-region
PSNR. Delivered motion FPS is the number of decoded frames during the
six-second interval divided by six. **Checks** counts the runs in which every
region's settled Y, Cb and Cr PSNR is at or above the floor for that mode in
[`tests/thresholds.json`](../../../tests/thresholds.json) (`settled_psnr_db`);
the AVC444v2 column also counts whether hardware pictures were encoded.

| Requested 3840×2160 mode | Negotiated codec and observed encoder | Checks | Motion FPS | Median encode ms | Helper peak RSS / descriptors |
|---|---|---:|---:|---:|---|
| Hardware AVC420 | AVC420, hardware after startup | 3/3 | 16.33–19.50 | 41.95–48.05 hardware | 140.6 MiB / 188–222 |
| Hardware AVC444v2, scheme 2 | AVC444v2, x264 after initialization failure | 0/3 hardware | 13.17–13.67 | 20.80–22.60 x264 | Up to 159.2 MiB / 11 during failed starts |
| Software | AVC444v2, x264 | 3/3 | 13.17–13.50 | 19.70–24.70 x264 | No helper |

The AVC420 helper gained 181, 183 and 211 descriptors from the lowest to
highest sampled points in each short run. Each 4K AVC444v2 run recorded
two warm-up failures and zero hardware pictures. The dimensions were
3840×2160 in the server logs, within the advertised 4096×4096 limit.
The standalone helper reproduced the failure at 60 Hz with two views for
both schemes 0 and 2. Both schemes sent two pictures at 30 Hz, and the AVC420
control sent a picture at 60 Hz. The successful SPS was High profile, level
5.2. The two-view 60 Hz path requests level 6.0 and produced no SPS.
The driver condition and RDP pacing fix are tracked in [#30](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/30).

## Scaling

The test client accepted `/scale-desktop:150` and `/scale-desktop:200`.
Hardware AVC444v2 stayed active and GRD reported the original 1920×1080
surface for both connections. Against the same floors, the gradient chroma failed at both requested
scales (150 %: Cb 35.6 < 36, Cr 35.9 < 37; 200 %: Cr 36.6 < 37), and at
150 % the 1-px pattern luma also missed (35.3 < 36). The run did not independently establish the effective
guest UI scale or pixel-exact rendering, which still needs client-side
validation. See the per-run numeric records for the other regions.

## Multiple monitors

SDL FreeRDP used `/multimon:force` with two virtual outputs. The isolated
server displayed independent motion on both monitors using
[the GTK workload](../../../tests/display/dual-monitor-motion.py).

| Arrangement | Combined width | Hardware helper inputs | Hardware pictures across the two sessions |
|---|---:|---|---|
| 1920×1080 + 1920×1080 | 3840 | 1920×1088 and 1920×1088 | 257 and 267 |
| 2560×1440 + 1920×1080 | 4480 | 2560×1440 and 1920×1088 | 252 and 253 |

Each output had its own encode session and hardware helper while there
was motion on both screens. The 1080-line surfaces were padded to
1088 for encoding. The mixed layout exceeded 4096 pixels in aggregate
and still used two smaller hardware sessions. Window movement across
the seam and native Windows or macOS client behavior remain unverified.
