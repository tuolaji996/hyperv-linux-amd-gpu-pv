# AVC444v2 reference scheme validation

Reference VM, patched GNOME Remote Desktop 50.2, RX 6900 XT, and SDL FreeRDP.
The daemon and client ran in private D-Bus/Wayland sessions and used isolated
listeners. The scheme-2 pixel and fault results are from the standard GPU
regression capture. Scheme 0 repeated those tests with
`GRD_AVC_HW_REF_SCHEME=0`. Both throughput runs used the same 1080p 50-second
workload. The capture scripts are [fpix.sh](../final/scripts/fpix.sh) and
[bench.sh](../final/scripts/bench.sh).

| Scheme | 1080p whole Y/Cb/Cr (dB) | 1440p whole Y/Cb/Cr (dB) | 1080p 1-px pattern Cb/Cr (dB) | 1440p 1-px pattern Cb/Cr (dB) |
|---|---|---|---|---|
| 0 | 41.4/37.6/37.8 | 43.0/38.9/39.2 | 41.5/39.7 | 37.2/38.2 |
| 2 | 40.9/37.7/37.9 | 43.0/39.0/39.3 | 41.3/39.5 | 38.5/39.0 |

All four captures passed the regression pixel checks. The client negotiated
AVC444v2 in both configurations.

| Scheme | Delivered fps | Socket Mbit/s | Hardware pictures | SIGKILL recovery | SIGSTOP recovery | Recycles | Peak replacement fds per 1,000 pictures |
|---|---:|---:|---:|---:|---:|---:|---:|
| 0 | 44.22 | 3.493 | 2,784 | 10.485 s | 10.922 s | 5 | 937.3 |
| 2 | 41.94 | 3.383 | 2,680 | 10.447 s | 10.927 s | 5 | 881.2 |

The helper's hardware slice-header self-check ran for both schemes. The
throughput runs reported zero helper initialization failures, timeouts,
and encode failures. The recovery tests kept the RDP client connected
through the forced hardware failure and fallback. The recycle test used
`GRD_AVC_HW_RECYCLE_FRAMES=300` to exercise replacements in a short run.

During the throughput measurements host load varied between runs. Use the
numbers to compare the observed captures. For the separate sparse text
workload see the [earlier reference-scheme experiment](../engineering/ltr-reference-schemes/T4.md).
Windows mstsc and macOS Windows App still need native-client validation.
Schemes 1 and 3 remain engineering options and were outside this GPU matrix.
