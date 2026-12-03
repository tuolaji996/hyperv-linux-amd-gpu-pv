# Private Mesa D3D12 driver qualification

The RX 6900 XT reference VM used the same standalone helper, source,
AVC420 mode, 1920×1088 input and 10,000-picture plan with each driver.
There were no RDP connections during these runs. The two experimental
Mesa builds lived under private prefixes. `vainfo` was run with the
same AMD driver mount as the helper and confirmed each driver version.

## Resource results

All three 10,000-picture runs completed with no timeouts, hardware
errors or helper replacements. The descriptor and RSS rates below
are the change between the first and last out-of-process sample
normalised by the total picture count. See the
[measurement record](fd-rss.json) for the sampled bounds and the
helper's own reported descriptor maximum.

| Mesa | First → last sampled fds | Change per 1,000 pictures | First → last RSS | RSS change per 1,000 pictures |
|---|---:|---:|---:|---:|
| Ubuntu 26.0.8-1ubuntu0.3 | 37 → 10,011 | +997.4 fds | 136,808 → 137,464 KiB | +65.6 KiB |
| Private 26.1.8 | 18 → 18 | 0 fds | 81,936 → 100,588 KiB | +1865.2 KiB |
| Private main, 27.0.0-devel | 13 → 13 | 0 fds | 81,936 → 81,944 KiB | +0.8 KiB |

The two private builds showed no net descriptor growth in this sample.
RSS rose across the 26.1.8 run. The RSS result needs a longer test to
distinguish allocation warm-up from ongoing growth. Launchpad still
lists the Ubuntu backport as New. [Ubuntu Mesa backport](https://bugs.launchpad.net/ubuntu/+source/mesa/+bug/2178352)

The stand-alone 4K two-view 60 Hz probe from
[#30](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/30)
also failed on 26.1.8 and main. Both private builds stopped at an
assertion in `d3d12_video_encoder_begin_frame`. The warm-up produced no
bitstream. This probe is independent of the long-run fence hang test.

## Reproduce

Build the private candidates from the Mesa 26.1.8 release and
[upstream main at `7d6057af6ae6`](https://gitlab.freedesktop.org/mesa/mesa/-/commit/7d6057af6ae62711ec1d0f2fc895adc5e3857cd8).
Use a separate prefix and install only to that prefix. On the reference
guest, the EGL/DRI build enables the VA frontend's VGEM entry point,
which is necessary even though the helper itself opens VA over DRM.

```bash
meson setup "$build" "$source" --prefix "$prefix" -Dplatforms= \
  -Dgallium-drivers=d3d12 -Dvulkan-drivers= -Dglx=disabled \
  -Degl=enabled -Dgbm=enabled -Dglvnd=disabled -Dllvm=disabled \
  -Dmicrosoft-clc=disabled -Dgallium-d3d12-video=enabled \
  -Dgallium-d3d12-graphics=disabled -Dgallium-va=enabled \
  -Dvideo-codecs=h264enc -Dbuild-tests=false
ninja -C "$build" install
```

Use `encoder/helper/tools/mkplan.py fixed 1 10000 0` with the same
1080p source pairs for every driver. The standalone protocol driver
expects pre-generated `pairs_1080.bin` (not in the repository: generate the
static, scrolling, and box source sequence once with the helper tools and keep
it fixed for every driver). Check the resulting sample's loaded path locally.

`$GPUPV_HELPER_WRAPPER` is the helper wrapper of the work tree, e.g.
`$GPUPV_WORK/helper-next/helper-bwrap.sh` (see `tests/README.md`).

```bash
env LIBVA_DRIVERS_PATH="$prefix/lib/x86_64-linux-gnu/dri" \
    LD_LIBRARY_PATH="$prefix/lib/x86_64-linux-gnu" \
  tests/driver/sample-helper-resources.py "$sample_json" \
    python3 encoder/helper/tests/helper_test.py 1920x1088 "$pairs" "$plan" \
      --helper "$GPUPV_HELPER_WRAPPER" --scheme 0 --pictures 1 \
      --timeout 5 --csv "$picture_csv"
```

For the distro control, omit both private path variables. Keep the
environment local to this command. The resource sample contains a local
mapped library path for provenance. Sanitize it before sharing.

These runs screen for resource trends. They do not cover the separate
300,000-picture repeated hang stress and do not justify moving or
removing the current frame and descriptor recycling thresholds.
