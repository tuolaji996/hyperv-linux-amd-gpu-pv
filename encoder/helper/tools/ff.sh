#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# FFmpeg CLI used for strict decoding (analysis only). FFMPEG overrides the binary (default: ffmpeg in PATH);
# the reference runs used a private FFmpeg build, selected this way together with LD_LIBRARY_PATH.
exec "${FFMPEG:-ffmpeg}" -hide_banner "$@"
