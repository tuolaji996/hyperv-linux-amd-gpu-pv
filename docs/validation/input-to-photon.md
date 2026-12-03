# Native input-to-photon measurement

Open [the luminance test page](../../tests/pix/latency.html) full screen inside
the isolated remote desktop. Use the [native test setup](native-clients.md)
to switch encoder modes between trials. Confirm the actual encoder in each
record. Use the same keyboard, screen refresh rate, browser window, resolution,
network and client settings for all modes.

## Camera measurement

1. Frame the client display and keyboard together with a high-speed camera.
   Record its actual frame rate. Prefer a keyboard with an input indicator
   visible to the camera so the first input frame can be identified repeatedly.
2. Focus the browser. Press Space once per trial and wait for each full-field
   transition before the next press. Collect at least 30 trials per codec,
   resolution and client combination. Alternate dark-to-light and light-to-dark.
3. For each trial mark the first camera frame that shows the key press or LED
   and the first frame that shows the luminance change at the centre of the
   client display. Calculate `(display frame - input frame) × 1000 / camera fps`.
   At 240 fps one frame is approximately 4.17 ms. Record the marker and any
   other uncertainty separately.
4. Save rows with client and OS version, encoder, resolution, direction,
   camera fps, input frame, display frame and calculated milliseconds.
   Keep camera-based results separate from frame-age and encoder execution time
   supplied by the daemon. State the method resolution alongside median,
   nearest-rank p95 and maximum for each group.

A photodiode and a wired key signal can replace the camera. Report the
sampling rate and threshold used for the input and display pulses. Treat codec
differences smaller than the measurement resolution as unresolved.
