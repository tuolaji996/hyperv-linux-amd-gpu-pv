# RDP playback diagnosis

[Issue #21](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/21)
describes silent mstsc playback with both AAC and PCM while the daemon sends traffic.
Check the client volume and server routing separately.

## Check the Windows mixer first

While audio plays on the remote desktop, open `ms-settings:apps-volume`
on the Windows PC. Check the output device and the volume for **Remote
Desktop Connection**. If the app shows zero, raise it gradually.

In a separate Windows test with the native audio patch, the active mstsc session
was unmuted but its volume read 0%. Its peak meter received signal in all
200 samples while the headset mix stayed silent. Raising just the app volume
restored audible YouTube playback. Microphone forwarding worked during an earlier native test.
It was absent on later connections, so verify recording redirection on each profile.
This test does not establish whether the stock build needs changes or
whether the original issue has the same cause.

## Native audio test

On main, build with `scripts/build-grd.sh` and the usual arguments. Both this script
and `setup.sh` enable the playback patch by default. Use `--no-native-audio` for
an upstream audio comparison. On the RC2 tag, add `--native-audio` to enable the patch.
The server cannot grant microphone access or override the Windows mixer. This test uses native RDP only. In mstsc, enable
**Play on this computer** and **Record from this computer** and reconnect. Use
`wpctl status -n` to verify that `grd_remote_audio_source` is present. Confirm
that the RDP playback stream receives both sink monitor channels even when
another source appears. Never use a microphone monitor as a substitute for
speaker output.

Windows clients that join rdpsnd use the static channel and prefer 44.1 kHz
stereo PCM (about 1.41 Mbit/s before framing). Set `GRD_RDP_AUDIO_COMPAT=0`
on the test daemon to retain the normal transport and codec preferences,
or `1` to exercise the Windows choices with FreeRDP. Check the first wave
send result and the first confirmation separately. Neither proves audible
output. Check the Windows mixer and ask the listener to confirm playback.

With a null sink, compare the amplitude of the same PCM test tone at 100%
and 52% volume. For a sink whose monitor applies channel gain, the ratio
should be close to 0.52 cubed, not its square. Repeat after more than five
seconds of silence and verify playback resumes without a PipeWire context
warning. Check mic input separately with a different generated tone on an
isolated client. No recording of user speech is required.

### Isolated results

A FreeRDP test used a separate PipeWire server at each end, a 547 Hz playback
tone and a 931 Hz microphone tone. At 52% sink volume, a 6000-peak test tone
produced a decoded peak of 118 before the monitor gain fix and 844 after it.
When a microphone appeared during playback the patched stream stayed on the
sink monitor. PCM resumed after 6.5 seconds of silence. This test used generated
signals and does not measure hardware latency or prove a Windows client is audible.

## Compare clients and daemons

1. Use the [isolated RDP target](native-clients.md#prepare-the-isolated-test-desktop).
   Enable remote audio playback on the client. In mstsc, select Local Resources,
   Remote audio Settings, then Play on this computer. In Windows App for macOS,
   select On this computer under Devices & Audio.
2. Play a test signal generated in the remote GNOME session. Compare audible
   playback and PipeWire state while the signal plays and after silence. Use
   `wpctl status -n` to identify the sink and capture stream. Verify both are
   unmuted and the stream has samples. Record the codec offered by the client
   and chosen by the daemon.
3. Repeat with FreeRDP redirected to the client-side PulseAudio-compatible
   server. Add `/sound:sys:pulse` and
   `/log-filters:com.freerdp.channels.rdpsnd.client:TRACE` to that test client.
   Use `G_MESSAGES_DEBUG=all` on the isolated daemon. Capture format list,
   training confirmation, sample submission and wave confirmations. The
   client trace and daemon debug output may expose different fields. Record
   what each source actually shows.
4. Repeat the sequence with the stock daemon in **the same isolated test
   target**. Record client and OS versions, daemon build, DVC or SVC, format
   index, codec, whether confirmations arrive, and audible output. Compare
   the test streams before changing codec preference.

A stream present in PipeWire and extra RDP traffic establish server-side
activity. Client confirmation PDUs and an audible result can distinguish
transport and playback outcomes. If both clients fail, verify samples are
non-silent immediately before encode and check the call context around
`pw_stream_set_active()`. The project's RDP encoder and clipboard patch series
leave the upstream audio source files unchanged at the base tag. Preserve the
smallest sanitised reproducer with any upstream report.
