# RDP playback diagnosis

The reference report records silent playback in Windows mstsc with both AAC
and PCM while the daemon sends traffic. The client-side rendering stage and
the effect of PipeWire's wrong-context warning remain open. See
[issue #21](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/21) (this project's tracker; nothing has been reported upstream yet).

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
