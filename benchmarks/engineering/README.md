# benchmarks/engineering/ — engineering evidence (separately labelled; not the headline results)

Earlier experiments and deployment records that back statements in the documentation. They were measured on
intermediate builds and partly in an interactive development shell rather than the service context; use them
as engineering evidence, not as release benchmarks. The headline results are in [`../final/`](../final/).

All excerpts are sanitised: host names, user names, home directories and client addresses removed, process
ids replaced by placeholders, journal and history timestamps converted to UTC. Where only some lines of a
source were kept, the file header says which. Nothing else was changed.

| Path | What |
|---|---|
| [`driver-hang/encoder_stress_300k.txt`](driver-hang/encoder_stress_300k.txt) | the rare driver hang: 5 standalone stress runs of 60,000 frames each of an earlier helper (`mesa_async1` = `D3D12_VIDEO_ENC_ASYNC_DEPTH=1`); runs 3 and 5 `HUNG` after 13,658 and 22,066 frames (killed, `rc=-9`), runs 1, 2, 4 completed; average 268–297 frames/s across the five runs. Raw result file; the run driver is not included |
| [`avc420-soak/avc420_soak30.txt`](avc420-soak/avc420_soak30.txt), [`avc420_soak30.grd.log`](avc420-soak/avc420_soak30.grd.log) | 30-minute RDP soak of the first AVC420-only helper prototype at 1920×1088: helper started 18:12:28, session closed 18:42:47 with `97249 hardware frames, 0 x264 frames, 0 helper failures`; summary line with CPU, memory, network and client frame statistics; the complete daemon log of the run (pids replaced) |
| [`deployment/history-excerpt.txt`](deployment/history-excerpt.txt) | the complete gpupv-ctl history log of the reference machine: the test-suite incident, then the live deployment (all four modes, test-rollback, final snapshot) |
| [`deployment/auto-rollback.txt`](deployment/auto-rollback.txt) | the live auto-rollback test: history log + journal of the crash loop, start-limit hit, OnFailure and stock restart; stock daemon serving 13–14 s after the provoked failure |
| [`deployment/real-client-sessions.txt`](deployment/real-client-sessions.txt) | journal lines of the real client sessions at 2560×1440 on the production service (hardware AVC444v2, scheme 2; three closed sessions with their close statistics, one still open at extraction) |
| [`deploy-history.md`](deploy-history.md) | how the deployment kit was brought onto the reference machine: the incident and its guards, wrapper choice, compiled-in data-dir link, test-suite reference run, live validation summary |
| [`ltr-reference-schemes/`](ltr-reference-schemes/) `reference_schemes.md`, `T4.md`, `matrix.txt` | development of the per-view / long-term-reference schemes 0–3: bitrate effect of view switches, decoder-model and FFmpeg validation, matrix of research sequences through the production core |
| [`helper-standalone/`](helper-standalone/) `long_summary.txt`, `final_summary.txt`, `refs_summary.txt` | standalone helper runs (70k-picture mixed plans at 1080p, 20k at 1440p, 100k stability with recycling every 25k, 30k AVC420, reference encodes), produced by `encoder/helper/tools` and `encoder/helper/tests` |
| [`fault-injection/`](fault-injection/) `REPORT.md`, `r1_table.md`, `pixel_summary.txt` | fault-injection campaign report and tables (produced with `tests/fault`) |
| [`pixel_correctness.md`](pixel_correctness.md) | first pixel-correctness study (produced with `tests/pix`) |

Statements backed by these files: the rare hang and the AVC420 soak in `docs/stability.md`; the live
auto-rollback time and the real-client sessions in `README.md` and `docs/stability.md`.
