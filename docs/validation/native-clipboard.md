# Native RDP clipboard validation

Use the isolated desktop and client configuration in
[native client validation](native-clients.md). In mstsc enable Clipboard on the
Local Resources tab. For Windows App on macOS, use bidirectional Clipboard in
Devices & Audio. Verify the selected direction before every run. See
[Microsoft's clipboard redirection guide](https://learn.microsoft.com/en-us/windows-app/device-audio-folder-redirection-teams?tabs=macos).

For each payload, copy once in each direction. Check the offered types before
pasting. In an isolated guest terminal, `tests/clipboard/list-formats.sh --wayland`
prints Wayland types using `wl-paste`. On a saved isolated daemon debug log,
`tests/clipboard/list-formats.sh --rdp-log FILE` extracts native-client format
advertisements. For a scripted FreeRDP control it extracts the `SFORMATLIST`
records emitted by `cliprobe`, which describe that connection's server offers.

| Case | Windows endpoint | macOS endpoint | Linux endpoint | Expected result |
|---|---|---|---|---|
| ASCII, CJK and emoji | Notepad | TextEdit in plain text mode | GNOME Text Editor | Exact characters, line breaks and literal backslashes |
| 1 MiB UTF‑8 text | Notepad | TextEdit in plain text mode | GNOME Text Editor | Entire verified payload, including the final marker |
| Formatted HTML | Edge and Word | Safari and Pages | Firefox and LibreOffice Writer | Retain links, bold text and table cells when both apps accept rich text |
| Screenshot and copied image | Snipping Tool and Edge | Screenshot and Safari | GNOME Screenshot and Chromium | Complete bitmap, correct dimensions and colours |
| Transparent PNG | Edge and GIMP | Safari and GIMP | Chromium and GIMP | Check transparent pixels over a checkerboard. Record advertised PNG, DIB and DIBV5 formats |
| 3840×2160 PNG | Edge and GIMP | Safari and GIMP | Chromium and GIMP | Correct dimensions, full image and alpha when offered |
| Approximately 20 MB image | Edge and GIMP | Safari and GIMP | Chromium and GIMP | Time paste and record corruption, truncation or timeout. Record advertised type and actual transfer size |
| Successive copies | Notepad | TextEdit | GNOME Text Editor | The last of three distinct clipboard strings replaces the earlier strings |
| Copy and close source | Notepad | TextEdit | GNOME Text Editor | Paste the small string, then test a larger payload and record any cache truncation |
| File list | File Explorer | Finder | Files | If the client offers files, compare the resulting file size and SHA-256 |

For a slow-link run use a separate test network or a client-side link conditioner.
Record its rate, direction, measured transfer time and actual payload size. At
20 Mbit/s, 20 MB takes at least 8 seconds before protocol overhead. Repeat
unthrottled as a control. Capture the existing test logs with payload text,
credentials, addresses and hostnames removed.

Record results for every direction in [the clipboard evidence table](../../benchmarks/validation/native-clipboard.md).
Classify failures using the [clipboard root-cause table](../clipboard.md#root-causes-gnome-remote-desktop-502-freerdpwinpr-3322-mutter-501)
or describe the new symptom. Native confirmation applies to the exact patch
behaviour exercised by a successful case on an identified client.
