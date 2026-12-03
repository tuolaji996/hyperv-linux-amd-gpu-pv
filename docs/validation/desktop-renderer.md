# Desktop renderer comparison

Measure the same 2560×1440 AVC444v2 session under the GPU renderer and
llvmpipe for three runs each. This procedure needs an operator-controlled
desktop restart for each renderer change.

> **Production warning.** The renderer switch is per user account (`org.gnome.Shell@` drop-in and the
> kill switch in `~/.config/gpupv`), and restarting the headless desktop ends every RDP session on it.
> Do not run this on the account or VM people are working on; use a separate test guest or a
> maintenance window agreed with its users. Apply the guest's existing
[desktop GPU configuration](../linux-guest-setup.md) on the chosen test guest.
Verify the active renderer in the test desktop before collecting data.

Start a local GTK workload with `python3 tests/pix/anim.py`. In Chrome, open
`tests/pix/page.html` beside the animation. Repeat the same window moves,
resizes and overview transitions at the same times. Keep browser, window
sizes, client, resolution and connection settings fixed.

From a separate shell, use the PIDs for the two test processes. The sampler
reads CPU and memory once per second for five minutes, records the compositor's
driver environment and checks the daemon for renderer overrides every time.

```sh
tests/desktop-gpu/bench-desktop.sh \
  --shell-pid "$test_shell_pid" --grd-pid "$test_grd_pid" --out renderer.csv
```

An unset compositor environment does not identify its renderer. Record a
renderer query from the same desktop session beside the CSV. Collect RDP frame
counts from the client and the session's encoder timing from the test daemon.
Record GPU usage or frame-clock data if the guest exports them. Keep missing
counters explicit. Report CPU, RSS, frame rate and encoder timings per run,
including any regressions. The existing isolated 1080p comparison is in
[the benchmark report](../../benchmarks/final/RESULTS.md).
