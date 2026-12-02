# Clipboard DIB regression matrix

The final combined GNOME Remote Desktop 50.2 build ran through the
full clipboard matrix with a scripted FreeRDP client, a private GNOME
session and a disposable daemon on port 3392. The
[sanitized per-case record](matrix.json) contains results and timings.

The final run passed 78 cases. The pre-existing failure was the request
for plain `text/plain` without a charset. All five prior DIB-to-PNG
failures now pass. No overlapping case that previously passed failed
in the new run. The larger matrix adds V5 and top-down cases, so its
total differs from the original combined matrix in the clipboard guide.

Six focused converter tests and 10,000 AddressSanitizer/UndefinedBehaviorSanitizer
libFuzzer iterations passed. Tests covered 24/32-bit row layout, V5
straight alpha, 16-bit 565/555, malformed headers, oversized dimensions
and 3840×2160 images. Native Windows applications still need acceptance.
