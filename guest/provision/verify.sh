#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only.
# Upstream file: guest/verify.sh at commit 6276c419293ddc9bf469ab911cfd292914063aa4 (Speedstu).
# Copied unchanged apart from this header. Additional header lines: Copyright (C) 2026 tuolaji996 and contributors.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
# Interface: bash verify.sh (any user; needs cc and the EGL/GLES development headers; writes /tmp/mirage-gpupv-smoke)
#   Exit 0 PASS; 1 /dev/dxg or smoke source missing / smoke binary failed; 2 renderer is not AMD via D3D12;
#   3 first pixel readback wrong; 4 final pixel readback wrong. Broader checks: ../verify/verify-gpupv.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$root/gpupv_smoke.c" ]]; then
    source_file="$root/gpupv_smoke.c"
elif [[ -f "$root/../smoke/gpupv_smoke.c" ]]; then
    source_file="$root/../smoke/gpupv_smoke.c"
else
    echo '[mirage] gpupv_smoke.c not found' >&2
    exit 1
fi

binary="/tmp/mirage-gpupv-smoke"

if [[ ! -e /dev/dxg ]]; then
    echo '[mirage] /dev/dxg is missing' >&2
    exit 1
fi

export GALLIUM_DRIVER=d3d12
export EGL_PLATFORM=surfaceless

cc -O2 -Wall -Wextra "$source_file" -o "$binary" -lEGL -lGLESv2
set +e
output="$($binary 2>&1)"
rc=$?
set -e
printf '%s\n' "$output"

if (( rc != 0 )); then
    echo "[mirage] smoke binary exited with code $rc" >&2
    exit "$rc"
fi
if ! grep -q '^RENDERER=D3D12 (AMD Radeon' <<<"$output"; then
    echo '[mirage] renderer is not an AMD Radeon through Mesa D3D12' >&2
    exit 2
fi
if ! grep -q '^PIXEL=64,128,191,255 GLERR=0x0$' <<<"$output"; then
    echo '[mirage] first GPU pixel readback did not match' >&2
    exit 3
fi
if ! grep -q '^FINAL_PIXEL=135,120,84,255 GLERR=0x0$' <<<"$output"; then
    echo '[mirage] final GPU pixel readback did not match' >&2
    exit 4
fi

echo '[mirage] PASS: GPU commands + synchronization + pixel readback'
