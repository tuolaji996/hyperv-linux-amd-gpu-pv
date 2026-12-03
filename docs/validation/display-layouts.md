# 4K, multiple monitors and display scaling

Use a GNOME test target on a dedicated port. Record the client build, display
arrangement, scale and active codec for each result. Keep screenshots as PNG
and compare the guest and client captures at equal pixel dimensions.

## 3840×2160

The pixel comparison harness now has 4K regions generated with
`tests/pix/regions.sh 3840x2160`. Repeat the settled-picture workload three
times in software AVC444v2, hardware AVC420 and hardware AVC444v2. Record the
frame count during motion, negotiated profile and level where visible, helper
picture count, hardware encode time, peak helper RSS and open descriptors,
and region PSNR. Record any x264 fallback alongside the active codec.

## Multiple monitors

Start with two disjoint 1920×1080 displays. Repeat with a 2560×1440 display and
a 1920×1080 display side by side. Connect the FreeRDP client with `/multimon`,
then repeat the display layout in mstsc or Windows App. Capture layout PDUs,
GFX surface sizes and helper starts as windows move across the seam.

The pinned GRD code creates one renderer surface per target monitor in
`grd-rdp-layout-manager.c`. Each virtual surface has its own screen-cast
stream and output origin. Confirm those dimensions and the actual encoder
path on the wire. The 4096×4096 hardware limit applies to the individual
encoder input surface, so inspect each surface when the combined desktop is
wider than 4096 pixels.

For the recorded FreeRDP run, give the client-side headless GNOME Shell two
`--virtual-monitor WxH` arguments and connect with `/multimon:force`.
After the private RDP session brings up both guest outputs, start
`python3 tests/display/dual-monitor-motion.py` on that private guest
Wayland display. This needs GTK 4 and PyGObject. Read the two monitor
geometries, helper starts, and encode-session close summaries in the
isolated daemon log.

## HiDPI

Repeat with 150% and 200% client desktop scale. Where FreeRDP exposes the
settings, record the actual `/scale` and `/scale-desktop` values used by its
build. Use native client settings for the corresponding confirmation.
Record whether the session renders at a different size or the client
performs scaling. Compare unaffected 4:4:4 regions at 1:1 pixels and keep
scaled captures as a separate qualitative result.
