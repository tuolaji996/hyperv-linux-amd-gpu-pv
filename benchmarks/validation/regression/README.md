# Reference VM regression acceptance

The isolated run used the fresh GRD 50.2 build and the built encoder helper.
The listener was on test port 3405. The commands, formats and resource floors
are described in [the test guide](../../../tests/README.md).

| Check | Result |
|---|---|
| 1920×1080 and 2560×1440 pixel comparisons | All six passed using the published steady-state floors and the measured software gradient margin |
| SIGKILL | Hardware encoding resumed in 10.447 s |
| SIGSTOP | Hardware encoding resumed in 10.927 s |
| Recycling | Five recycles. Replacement helper peak 881.2 fds per 1,000 pictures |
| Soak | Two 300-second workload cycles plus the final idle period. 11,779 hardware pictures, zero helper failures, client connected through completion |
| Peak sampled daemon resources | 73 descriptors and 235 MiB RSS |
| Peak sampled helper resources | 11,796 descriptors and 135 MiB RSS |

The original run reported two narrow gradient luma failures. The
[gradient record](gradients.md) compares both captures and gives the basis
for the updated margins. The final checker passed on all of the recorded
runs. The prior attempt on the same guest encountered a hardware watchdog
timeout followed by failed initialization, which the soak guard rejects.
