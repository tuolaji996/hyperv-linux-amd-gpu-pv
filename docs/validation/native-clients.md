# Native RDP client visual validation

Use Windows 11 Remote Desktop Connection (mstsc) and Windows App on macOS.
Record the operating system build, client version, display resolution and scale
before testing. Use the same guest and test inputs for both clients. Enter each
result in [the results matrix](../../benchmarks/validation/native-clients.md).

## Prepare the isolated test desktop

1. A native client needs a real GNOME desktop behind the RDP service. The
   `gpupv-test-*` units of [the deployment tests](../../deploy/DEPLOY.md#6-validation-evidence)
   (port 3393) run a mock daemon or a stock daemon with a fake Mutter, so they
   show no desktop and cannot be used here. Use one of:
   - a **separate test guest** set up like the reference VM (preferred), or
   - the **production service in an agreed maintenance window**: every
     `gpupv-ctl avc444|avc420|software` restarts the RDP service and drops all
     connected clients for a few seconds. Note the starting mode and return to it
     at the end.
2. Keep a separate shell (SSH) into the guest for changing modes. Run
   `gpupv-ctl status` before and after each switch and record the encoder it
   reports.
3. Choose one monitor and 100% scaling. Start with 1920×1080, then repeat at
   2560×1440. Turn off smart sizing or automatic resizing so the capture matches
   the desktop pixels. In Windows App check the connection's Display settings.
   In mstsc check the Display tab before connecting. See
   [Microsoft's display settings guide](https://learn.microsoft.com/en-us/windows-app/display-settings?tabs=macos).

## Run each codec and observe the picture

1. Select the mode, reconnect to the test address, and run
   `deploy/gpupv-ctl status` against the test unit after motion appears. Record
   configured mode, active codec and whether a helper is present. The expected
   hardware AVC444v2 setting uses scheme 2. For the control, x264 sends AVC444v2
   without a helper. Mark codec mismatches as failed negotiation and keep the
   observed codec in the notes.
2. Open [the pixel test page](../../tests/pix/testpage.html) full screen in the
   guest. Compare fine coloured text, gradients, one-pixel chroma patterns, and
   neutral edges with the guest capture. Discuss visible fringing and loss of
   fine detail using the AVC420 control's expected chroma subsampling.
3. Scroll text, play the same local test clip, drag a window across the page,
   and switch a full-screen window. Look for stale regions, smearing and blocks.
   Reconnect and repeat the static comparison.
4. While moving a window in either hardware mode, ask the guest operator to
   stop only the encoder helper belonging to the isolated test daemon. Check
   the tracked helper PID from `status` against the test unit's MainPID and
   process tree using `ps -eo pid,ppid,comm` before sending `SIGKILL`. Confirm the
   active codec during fallback and after recovery. Record any corruption and
   whether the client stayed connected. Mark this cell as not applicable for x264.

## Record aligned screenshots

Make the scene static and capture the remote image as PNG. Use a rectangular
capture in Windows Snipping Tool or macOS Screenshot. Include the whole remote
canvas and exclude client window chrome. From a terminal in the isolated
GNOME session, capture the same unchanged scene and compare it with the client
PNG using the existing tools from the repo root.

```sh
python3 tests/pix/shot.py /tmp/gpupv-native-server 0
python3 tests/pix/compare.py /tmp/gpupv-native-server-0.png /path/to/client.png
```

Use equal capture dimensions, 1:1 pixels and matching content. Mark captures
that cannot be aligned and keep their qualitative results. On failure, retain
only the relevant, sanitised lines from `journalctl --user -u "$GPUPV_UNIT"`,
the screenshots and the observed codec. Record whether an independently tested
scheme-0 session clears the problem and link the evidence to
[#9](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/9).
