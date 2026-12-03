# Fixing the GNOME Remote Desktop RDP clipboard: Unicode text, images (PNG / CF_DIB), HTML and stalls

Ten patches for GNOME Remote Desktop 50.2 that fix copy and paste between Windows RDP clients and a GNOME
(Wayland) session: corrupted Chinese/emoji/accented text, images that cannot be pasted in either direction,
rich text (HTML) that always fails, 15-second empty pastes, and a session that freezes while a slow Linux
app reads the clipboard.

The clipboard series is **independent of the hardware encoder**: it touches only clipboard and session code,
can be applied without the encoder patches, and can be left out or reverted on its own.

## Symptoms this fixes

- Text copied from Windows arrives in Linux as `中` escapes instead of 中; emoji and accents are corrupted.
- Text with a literal `\u` sequence fails to paste from Linux to Windows.
- Screenshots or images copied in Linux (GNOME screenshot UI, browsers) cannot be pasted in Windows apps.
- Images copied with Snipping Tool cannot be pasted into Linux apps that only accept `image/png`
  (Firefox/Chromium-based apps); transparency is lost.
- Pasting rich text from Linux into Office/Outlook/browsers on Windows fails.
- Large clipboard contents over a slow link: the Linux app waits 15 s and receives an empty paste.
- The whole RDP session (video, input) freezes while a Linux app reads clipboard data slowly.
- Windows clipboard history (Win+V) receives stale content or a failure right after a Linux copy.

## Root causes (GNOME Remote Desktop 50.2, FreeRDP/WinPR 3.32.2, Mutter 50.1)

| # | Root cause | Where |
|---|---|---|
| 1 | **Text format contract change.** WinPR 3.32.2 treats the format `text/plain` as ASCII with `\uXXXX` escapes; UTF-8 is `text/plain;charset=utf-8`. grd 50.2 still used `text/plain`, so every non-ASCII character was escaped (Windows → Linux) and literal escapes were decoded or failed (Linux → Windows). | grd + FreeRDP |
| 2 | **Wrong image-format negotiation Linux → Windows.** PNG-only clipboards (GNOME screenshot UI, Chromium/Electron, and every image after its source app exits, because Mutter's clipboard manager then keeps a PNG copy) were announced only as a format *named* `image/png` (a FreeRDP-client convention). Windows apps look for `PNG` or `CF_DIB`, so nothing was pasteable. | grd |
| 3 | **Missing PNG/alpha formats Windows → Linux.** Windows' registered `PNG` format (and `CF_DIBV5`) were ignored; Linux apps saw only `image/bmp`, so `image/png`-only apps could not paste and alpha was lost. | grd |
| 4 | **Fixed 4 s transfer timeout.** grd aborted a client data request after 4 s regardless of size (a 1080p DIB over 20 Mbit/s already needs > 3 s). Mutter ignores the failure flag, so the Linux app waited 15 s for an empty paste; every client failure became the same 15 s empty paste. | grd + Mutter |
| 5 | **Rich text / HTML conversion failure.** WinPR 3.32.2's `HTML Format` synthesizer checks the wrong format id and always returns NULL, so every Windows request for `HTML Format` failed (fixed only in FreeRDP master at the time). | FreeRDP |
| 6 | **Blocking writes stall the session.** grd wrote the whole clipboard buffer with one blocking `write()` on its main thread; a slow Linux reader froze graphics, input and clipboard (measured 5.5 s freeze; unbounded if the reader hangs). | grd |

A further contributor: when a GTK app replaces its own clipboard, Mutter briefly hands ownership to its
clipboard manager, so grd sends two format lists a few milliseconds apart and a client that requests at once
gets old content or a failure.

## The patch series ([`patches/clipboard/`](../patches/clipboard/))

| Patch | Change | Origin |
|---|---|---|
| 0001 | Stop double-freeing a clip data entry on shutdown | upstream commit 487778f (MR !423), cherry-pick, Pascal Nowack |
| 0002 | Use the UTF-8 text format when converting with WinPR (root cause 1) | backport of upstream MR !455 (unmerged when backported), author preserved |
| 0003 | Send only the last of quick server clipboard changes (50 ms coalescing) | backport of upstream MR !440 (unmerged when backported), Cong Zhang |
| 0004 | Generate the `HTML Format` (CF_HTML) for the client in grd (root cause 5) | this project |
| 0005 | Exchange PNG images with Windows clients: announce `PNG`, synthesise `CF_DIB` for PNG-only clipboards, map Windows `PNG` to `image/png` (root causes 2, 3) | this project |
| 0006 | Write selection content asynchronously (root cause 6) | this project |
| 0007 | Finish failed SelectionTransfer requests immediately instead of leaving the app waiting 15 s (root cause 4) | this project |
| 0008 | Wait longer (14 s, below Mutter's 15 s) for the content of client formats (root cause 4) | this project |
| 0009 | Limit the size of PNG images converted to CF_DIB | this project (review finding) |
| 0010 | Convert 16-bit PNG images to CF_DIB as well | this project (review finding) |
| 0011 | Exchange CF_DIBV5 and synthesize PNG for DIB-only client copies | this project |

Extra hardening beyond the six root causes:

- **Double free** on shutdown fixed (0001).
- **Oversized PNG protection** (0009): before decoding, the PNG signature and IHDR width/height are read;
  images over **64 megapixels** (256 MiB of DIB) are refused before any allocation and the request is answered
  with a failure. The size is checked again after decoding (including stride ≥ width × 4), row offsets use
  `size_t`, and the DIB size cannot overflow. Before this fix a 4 MB PNG "bomb" of 32767 × 32767 pixels made
  the converter allocate about 8.4 GB and hit a signed integer overflow.
- **16-bit PNGs** (loaded by cairo as floating-point surfaces) are painted onto an ARGB32 surface first (0010).

## Validation

All tests used an isolated headless GNOME session on a private port, a GTK4 Wayland agent on the Linux side
and a scripted CLIPRDR client that emulates the format sets mstsc sends. The production service was not used.

| Build | Result |
|---|---|
| Stock 50.2 | 35 pass / 21 fail (earlier case set) |
| Clipboard series only | **62 pass / 6 fail** |
| Encoder + clipboard (deployed build) | **62 pass / 6 fail**, identical case by case |

- The historical combined build had five DIB-to-PNG failures and one failure for the plain `text/plain`
  MIME type. The extended matrix with patch 0011 passed 78 cases. Plain `text/plain` remains the single
  failure. See the [current scripted results](../benchmarks/validation/clipboard-dib/README.md).
- **200-operation stability**: 100 alternating copy/paste pairs; file descriptors constant (84), RSS growth
  about 2–4 MB (+3.8 MB clipboard-only, +1.9 MB combined).
- **Oversized PNG**: a 32767² PNG bomb was refused in 21 ms; the daemon stayed alive (RSS +4 MB) and the same
  image was still delivered intact through the `PNG` pass-through format. 8192 × 8192 (exactly 64 Mpx)
  converts; 8193 × 8192 is refused. Unit tests ran under ASan + UBSan without reports.
- Examples of fixed cases: Chinese + emoji text both ways; HTML Linux → Windows; PNG-only images to Windows via
  `PNG` and via `CF_DIB` (alpha exact); Snipping-Tool images as `image/png` in Linux; a 4K DIB over an
  emulated 50 Mbit/s link (5.9 s, previously an undecodable 15 s failure); a 10 MB text over 20 Mbit/s
  (8.0 s, previously truncated); grd stays responsive (51 ms) while a Linux app reads 4 MB slowly (previously
  a 5.5 s freeze).
- An independent code review checked the backports line by line against upstream, built every commit, and
  found no memory-safety problem in the text, HTML, async-write, coalescing or lock paths; its two findings
  became patches 0009 and 0010.
- **Encoder regression on the combined build**: 5 runs (hardware AVC444v2, AVC420, x264, helper freeze and
  helper kill), all with the client connected and colour quality in band (see [stability](stability.md)).

## Limitations

- **Not yet validated with native clients.** Every client-side result comes from the scripted client.
  Behaviour of real mstsc and the macOS Windows App with `PNG`, synthesised `CF_DIB`, large Linux → Windows
  DIBs and the 50 ms coalescing delay still needs to be checked.
- **Mutter limits remain.** An unanswered writer request expires at 15 s. The clipboard manager keeps one
  preferred representation after the source app closes, bounded to 4 MB for text. The
  [isolated Mutter probe](../tests/clipboard/mutter/README.md) covers expiry, failed writes and persistence.
- When a client exposes only CF_DIB or CF_DIBV5, the daemon offers Linux `image/png` and
  `image/bmp`. Native PNG is preferred. For DIB-only PNG synthesis, V5 takes priority when
  available because it can describe an alpha channel. Linux PNG is also offered to clients as
  CF_DIBV5 with an explicit alpha mask, alongside PNG and CF_DIB. The daemon advertises V5
  for any available PNG because pixel alpha is known only when the source is read.
- The converter supports uncompressed 16/24/32-bit rows and 16/32-bit bitfields. It validates
  dimensions, pixel offsets, colour-space declarations and masks before allocating an image.
  Embedded colour profiles are validated for bounds and left uninterpreted. V5 alpha is
  interpreted as straight alpha; an image whose alpha is 0 in every pixel (common for GDI and
  screenshot DIBs) is treated as opaque, as Windows does. Cairo premultiplication can round low-alpha channels;
  the emitted V5 data uses straight alpha. Source applications that provide premultiplied
  V5 pixels without a separate convention still need native-client validation.
- A Linux reader that asks only for plain `text/plain` gets nothing from Windows.
- A client that never answers now blocks the ordered request queue for up to 14 s per request instead of 4 s
  (accepted trade-off). The async write has no cancellable yet; PNG → DIB conversion still runs on the main
  thread (bounded by the 64 Mpx cap; an 8000² image takes about 1.6 s). grd still announces `CF_TEXT` next to
  `CF_UNICODETEXT`, so ANSI-only Windows apps receive escaped non-ASCII text.

## Applying, disabling and reverting the clipboard patches

The series was developed on plain GNOME Remote Desktop 50.2 and is shipped as a series on top of the encoder
series (its [`BASE`](../patches/clipboard/BASE) file records the exact base and the resulting tree).

```sh
git clone https://gitlab.gnome.org/GNOME/gnome-remote-desktop.git
cd gnome-remote-desktop
git checkout -b gpupv 50.2
# Encoder series (optional for the clipboard fixes):
git am /path/to/hyperv-linux-amd-gpu-pv/patches/gnome-remote-desktop/*.patch
# Clipboard series:
git am /path/to/hyperv-linux-amd-gpu-pv/patches/clipboard/*.patch
```

- **Clipboard fixes without the hardware encoder:** apply only `patches/clipboard/` on 50.2, build, and run
  the resulting daemon in place of the stock one (or use the software mode of the deployment kit).
- **Encoder without the clipboard fixes:** apply only `patches/gnome-remote-desktop/`.
- **Revert later:** rebuild without the series, or `git revert` the ten commits, and install the new snapshot.
  `gpupv-ctl rollback` always returns to the distribution's stock daemon, which has neither series.

Building and installing a snapshot is described in [installation](installation.md).

## Upstream status

0001 is already upstream (not in the 50.x branch at the time). 0002 and 0003 are backports of merge requests
that were still open when they were backported. The local fixes (0004–0010) could be proposed upstream once
native-client validation is done; nothing has been submitted yet. The `HTML Format` bug is fixed in FreeRDP
master; patch 0004 avoids depending on it.
