# Mutter clipboard limits without RDP

Run `tests/clipboard/mutter/run.sh` with GNOME Shell, D-Bus and PyGObject.
The runner starts a headless compositor on its own session bus, checks
the Mutter service belongs to that compositor, and reports three JSON
records. The test uses D-Bus selection operations directly. It does not
start a remote desktop daemon or touch clipboard contents in the current
desktop session.

In the [Ubuntu 26.04 Mutter 50.1 capture](mutter-50.1-reference.json), a receiver waiting for a selection
that never started got an empty result after 15.017 seconds. The writer
then found its serial had expired. When the writer reported failure before
opening the stream, Mutter acknowledged the D-Bus call after 2 ms and the
reader still spent 15.018 seconds waiting. When a source offered UTF-8
text and PNG, the clipboard manager fetched only the text. Only text was
readable after the source stopped.

The source review used Mutter 50.1 and upstream commit
[`d444f1eb79a3`](https://gitlab.gnome.org/GNOME/mutter/-/commit/d444f1eb79a3cb434f76b61cf1789c1daed901b1).
On that main commit the pending-transfer cleanup remains 15 seconds,
the RemoteDesktop handler still ignores the failed acknowledgement
arguments, and the clipboard manager keeps one preferred MIME
representation. The pending-transfer timer covers the wait for the
writer to open its pipe. The probe does not measure how long copying
from an already-open pipe can take.

## Maintainer drafts

- **Failed transfer, existing [issue #5199](https://gitlab.gnome.org/GNOME/mutter/-/work_items/5199)
  and [MR !5469](https://gitlab.gnome.org/GNOME/mutter/-/merge_requests/5469).**
  “The problem is reproducible on an isolated headless Mutter session with
  no RDP or Windows dependency. Offer a synthetic clipboard MIME type from
  one RemoteDesktop session, request it from a second session, and
  acknowledge the transfer with `SelectionWriteDone(serial, false)`
  before calling `SelectionWrite`. The first session should promptly
  release the pending read. The probe currently observes EOF after about
  15 seconds. I can use the same probe as a regression case for !5469.”

- **Pending writer timeout.** “A RemoteDesktop clipboard transfer is
  cancelled after roughly 15 seconds if its writer has yet to open the
  pipe. This can cut off a slow remote clipboard source before the
  compositor begins receiving bytes. Could the clipboard API expose a
  bounded, per-transfer progress or deadline mechanism? The attached
  two-session probe shows the reader EOF and the expired write serial.
  As a control, leave a silent owner bounded by a finite timeout.”

- **Multiple formats after owner exit, existing
  [MR !3525](https://gitlab.gnome.org/GNOME/mutter/-/merge_requests/3525).**
  “On the 50.1 headless test, offer UTF-8 text and PNG and stop the source
  after the clipboard manager fetches its preferred format. The receiver
  can read the saved text and has lost PNG. Please include this case in
  the multi-format work and preserve a bounded total cache size.”

The probes ran against the installed 50.1 package. A private build of the
upstream changes and post-fix measurements are still pending. The
existing GNOME Remote Desktop workaround remains appropriate for the
installed version.
