# Settled gradient PSNR on the isolated reference VM

These runs use the pixel workload in `tests/run.sh gpu`. The comparison uses
the aligned screenshot pair four seconds after motion stops. Values are in dB.

| 1920×1080 case | Run 1 Y / Cb / Cr | Run 2 Y / Cb / Cr |
|---|---|---|
| x264 steady-state | 37.1 / 39.8 / 39.7 | 35.8 / 39.9 / 39.9 |
| AVC444v2 after helper SIGKILL | 34.4 / 39.7 / 40.0 | 33.0 / 39.5 / 40.0 |
| AVC444v2 after helper SIGSTOP | 33.4 / 39.6 / 40.2 | 33.7 / 39.9 / 39.7 |

The source gradient crops were byte-identical between the two runs for each
case. Both fault rows resumed hardware encoding before the settled comparison.
The largest change across matched runs was 1.4 dB in luma and 0.5 dB in chroma.
The suite adds a luma margin for the software gradient and applies the same
post-recovery gradient floor to both injected faults. Other region floors and
the requirements to recover to hardware and keep the client connected still
apply.
