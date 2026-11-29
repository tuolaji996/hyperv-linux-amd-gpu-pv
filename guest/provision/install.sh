#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only.
# Upstream file: guest/install.sh at commit 6276c419293ddc9bf469ab911cfd292914063aa4 (Speedstu).
# Copied unchanged apart from this header. Additional header lines: Copyright (C) 2026 tuolaji996 and contributors.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# Runs as root. Installs Mesa/build packages with apt, copies the payload staged by host/Copy-GpuPvDrivers.ps1
# (or by Mirage's host script) to /usr/lib/wsl, and builds dxgkrnl + vgem with DKMS from
# staralt/dxgkrnl-dkms (https://github.com/staralt/dxgkrnl-dkms, GPL-2.0) pinned to commit
# 02565c968e19af86d84fe074d9fba8f059af65a2, then applies the FORTIFY fix (dxgkrnl-fortify.patch).
# Interface: sudo bash install.sh <payload>/wsl   (non-interactive; <payload>/wsl must contain lib/ and drivers/)
#   Exit 0: installed and /dev/dxg present. Non-zero: error ("[mirage] error:" on stderr, or the failing command's code).
#   Exit 1 with "/dev/dxg is still missing" after a fresh DKMS build usually means: reboot the guest once,
#   then run ../verify/verify-gpupv.sh. Needs network (apt, git clone). See docs/linux-guest-setup.md.
set -euo pipefail

payload="${1:-/tmp/mirage/wsl}"
kernel="$(uname -r)"
staralt_commit="02565c968e19af86d84fe074d9fba8f059af65a2"

log() {
    printf '[mirage] %s\n' "$*"
}

fail() {
    printf '[mirage] error: %s\n' "$*" >&2
    exit 1
}

[[ $EUID -eq 0 ]] || fail 'run this script as root'
[[ -d "$payload/lib" ]] || fail "missing payload: $payload/lib"
[[ -d "$payload/drivers" ]] || fail "missing payload: $payload/drivers"

log "guest kernel: $kernel"

if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    log 'installing build and Mesa dependencies'
    apt-get update -qq
    apt-get install -y -qq \
        git dkms build-essential python3 \
        "linux-headers-$kernel" \
        libegl1-mesa-dev libgles2-mesa-dev libgl1-mesa-dri mesa-utils
else
    fail 'only Debian/Ubuntu guests are wired up right now'
fi

log 'installing WSL graphics userspace'
install -d -m 0755 /usr/lib/wsl/lib /usr/lib/wsl/drivers
cp -a "$payload/lib/." /usr/lib/wsl/lib/
cp -a "$payload/drivers/." /usr/lib/wsl/drivers/
chmod -R a+rX /usr/lib/wsl
chown -R root:root /usr/lib/wsl

ln -sfn /usr/lib/wsl/lib/libd3d12core.so /usr/lib/wsl/lib/libD3D12Core.so
printf '%s\n' '/usr/lib/wsl/lib' > /etc/ld.so.conf.d/mirage-wsl.conf
ldconfig

if ! modinfo dxgkrnl >/dev/null 2>&1 || ! modinfo vgem >/dev/null 2>&1; then
    log 'installing dxgkrnl DKMS'
    work=/tmp/mirage-dxgkrnl
    rm -rf "$work"
    git clone -q https://github.com/staralt/dxgkrnl-dkms.git "$work"
    git -C "$work" checkout -q "$staralt_commit"
    bash "$work/install.sh" -g -f
else
    log 'dxgkrnl + vgem already installed'
fi

# Pick the DKMS source installed for this kernel. staralt names it dxgkrnl/<branch>-<wsl commit>.
dkms_line="$(dkms status dxgkrnl -k "$kernel" 2>/dev/null | grep -m1 'installed' || true)"
if [[ -n "$dkms_line" ]]; then
    version="$(sed -E 's#^dxgkrnl/([^,]+),.*#\1#' <<<"$dkms_line")"
    source_dir="/usr/src/dxgkrnl-$version"
else
    source_dir="$(find /usr/src -maxdepth 1 -type d -name 'dxgkrnl-*' | sort | tail -n1)"
    version="${source_dir##*/dxgkrnl-}"
fi

if [[ -n "${source_dir:-}" && -f "$source_dir/dxgvmbus.c" ]]; then
    old='current_pos = (u8 *) command->fence_values;'
    if grep -Fq "$old" "$source_dir/dxgvmbus.c"; then
        log 'applying the dxgkrnl FORTIFY fix'
        cp -a "$source_dir/dxgvmbus.c" "$source_dir/dxgvmbus.c.mirage-backup"
        SOURCE_FILE="$source_dir/dxgvmbus.c" python3 <<'PY'
from pathlib import Path
import os

p = Path(os.environ['SOURCE_FILE'])
s = p.read_text()
old = '\tcurrent_pos = (u8 *) command->fence_values;'
new = ('\tcurrent_pos = (u8 *)msg.msg +\n'
       '\t      offsetof(struct dxgkvmb_command_waitforsyncobjectfromgpu,\n'
       '\t               fence_values);')
if old not in s:
    raise SystemExit('expected dxgvmbus.c line not found')
p.write_text(s.replace(old, new, 1))
PY
        dkms build "dxgkrnl/$version" -k "$kernel" --force
        dkms install "dxgkrnl/$version" -k "$kernel" --force
    else
        log 'FORTIFY source pattern is already fixed or changed upstream'
    fi
else
    log 'warning: dxgkrnl source directory not found; skipping FORTIFY patch'
fi

printf '%s\n' dxgkrnl vgem > /etc/modules-load.d/mirage.conf

# Reload when possible so a fresh install can be tested immediately. If the module is busy,
# the newly installed build will be picked up on the next reboot.
if lsmod | grep -q '^dxgkrnl '; then
    modprobe -r dxgkrnl 2>/dev/null || true
fi
modprobe vgem 2>/dev/null || true
modprobe dxgkrnl 2>/dev/null || true

if [[ ! -e /dev/dxg ]]; then
    fail '/dev/dxg is still missing. Reboot the guest once, then run /tmp/mirage/verify.sh'
fi

log 'guest install complete'
