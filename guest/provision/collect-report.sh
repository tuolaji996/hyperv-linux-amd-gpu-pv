#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only.
# Upstream file: guest/collect-report.sh at commit 6276c419293ddc9bf469ab911cfd292914063aa4 (Speedstu).
# Copied unchanged apart from this header. Additional header lines: Copyright (C) 2026 tuolaji996 and contributors.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
set -u

section() {
    printf '\n## %s\n' "$1"
}

section system
printf 'date: '; date -Is
printf 'kernel: '; uname -r
pretty_name="$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | head -n1 | tr -d '"')"
printf 'distro: %s\n' "${pretty_name:-unknown}"

section dxg
ls -l /dev/dxg 2>&1 || true
modinfo dxgkrnl 2>&1 | grep -E '^(filename|version|srcversion|vermagic):' || true
lsmod | grep -E '^(dxgkrnl|vgem)\b' || true

section userspace
for f in /usr/lib/wsl/lib/libdxcore.so /usr/lib/wsl/lib/libd3d12.so /usr/lib/wsl/lib/libd3d12core.so; do
    [[ -e "$f" ]] && stat -c '%n %s bytes' "$f" || echo "missing $f"
done
find /usr/lib/wsl/drivers -name amdxc64.so -type f -printf '%p %s bytes\n' 2>/dev/null || true

section mesa
GALLIUM_DRIVER=d3d12 EGL_PLATFORM=surfaceless eglinfo -B 2>&1 |
    grep -E 'EGL API version|vendor|renderer|version' | head -n 40 || true

section recent_dxg_dmesg
if sudo -n true 2>/dev/null; then
    sudo -n dmesg 2>/dev/null | grep -E 'dxg|dxgkrnl|field-spanning' | tail -n 80 || true
else
    dmesg 2>/dev/null | grep -E 'dxg|dxgkrnl|field-spanning' | tail -n 80 || true
fi

section smoke
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$script_dir/verify.sh" ]]; then
    bash "$script_dir/verify.sh" || true
elif [[ -f "$script_dir/../guest/verify.sh" ]]; then
    bash "$script_dir/../guest/verify.sh" || true
else
    echo 'verify.sh not found'
fi
