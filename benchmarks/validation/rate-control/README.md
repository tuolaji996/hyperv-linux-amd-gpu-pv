# D3D12 H.264 rate-control baseline

Reference RX 6900 XT, Mesa 26.0.8-1ubuntu0.3, D3D12 VA-API in the helper's
driver namespace. `vainfo -a` advertised CQP, CBR, VBR and QVBR for H.264
High encode, and `VAConfigAttribMaxFrameSize` reported single-pass
support. FFmpeg's H.264 VA-API encoder used synthetic 1920×1080
`testsrc2` at 60 Hz, 180 frames, High profile, no B frames and
a 120-picture GOP. Each file contained 180 packets and decoded with
`ffmpeg -v error -xerror` without decode errors.

The table summarises those runs; their raw `ffprobe` and `vainfo` output was
not committed, so the numbers can only be checked by repeating the commands
under [Reproduce](#reproduce).

| Selection | FFmpeg arguments after common options | Whole-stream Mbit/s | Largest access unit |
|---|---|---:|---:|
| CQP | `-rc_mode CQP -qp 22` | 22.83 | 65,415 B |
| CBR | `-rc_mode CBR -b:v 4M -maxrate 4M -bufsize 8M` | 5.18 | 40,016 B |
| VBR | `-rc_mode VBR -b:v 4M -maxrate 6M -bufsize 8M` | 5.13 | 40,016 B |
| QVBR | `-rc_mode QVBR -global_quality 22 -b:v 4M -maxrate 6M -bufsize 8M` | 15.66 | 78,411 B |
| VBR with a frame-size request | VBR arguments above plus `-max_frame_size 15000` | 4.76 | 30,176 B |

The sample is three seconds of one synthetic source at each setting. It
establishes that all four modes can produce a decodable stream on the
reference driver. The 15,000-byte frame-size request still produced a
30,176-byte access unit, including among non-key frames. Treat the request
as advisory until longer tests establish its behavior. No mode met its
rate target on this source: CBR produced 5.18 Mbit/s for a 4 Mbit/s target
(about 30 % over), VBR 5.13 Mbit/s for a 4 Mbit/s average, and QVBR 15.66
Mbit/s against a 6 Mbit/s maximum. Three seconds is short for rate control to
settle, so these are first observations, not a characterisation.

## Reproduce

Use a standalone FFmpeg build with `h264_vaapi`, inside the same
AMD driver mount as the helper. Set the paths to your local build and
configuration. Run each table row with its array of arguments.

```bash
env LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 \
  NEXT_HELPER_BIN="$FFMPEG" \
  "$GPUPV_HELPER_WRAPPER" -hide_banner -vaapi_device /dev/dri/renderD128 \
  -f lavfi -i 'testsrc2=size=1920x1080:rate=60' -frames:v 180 \
  -vf format=nv12,hwupload -c:v h264_vaapi -profile:v high -g 120 -bf 0 \
  "${rate_control_args[@]}" -f h264 "$output"
ffprobe -v error -show_packets -show_entries packet=size,flags -of json "$output"
ffmpeg -v error -xerror -i "$output" -f null -
```

The shipped helper continues to use constant QP. This baseline does not
exercise runtime QP changes, AVC444v2 main/auxiliary reference handling
under adaptation, or a throttled RDP link.
