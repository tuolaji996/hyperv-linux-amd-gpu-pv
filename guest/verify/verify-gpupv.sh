#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (C) 2026 tuolaji996 and contributors
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
# The checks follow the verification procedure of mirage-gpupv (https://github.com/Speedstu/mirage-gpupv)
# and add VA-API hardware-encode and permission checks; no Mirage code is used here.
#
# Read-only GPU-PV verification for a Hyper-V Linux guest. Run as your normal desktop user (no sudo).
# Changes nothing, starts no GUI program, touches no service. GALLIUM_DRIVER / LIBVA_DRIVER_NAME are
# set only for the single probe commands, never exported to your session.
#
# Checks: dxgkrnl and vgem modules, DKMS state, /dev/dxg and render-node access for this user, the
# WSL D3D12 libraries, the AMD user-mode driver (amdxc64.so) and encoder library (libamdenc64.so),
# OpenGL through Mesa D3D12 (eglinfo, surfaceless), optional glxinfo -B, VA-API entrypoints of the
# Mesa d3d12 VA driver (vainfo, or a built-in libva query if vainfo is not installed).
#
# Interface (non-interactive):
#   verify-gpupv.sh [--amd-so-dir DIR] [--glx] [--quiet]
#     --amd-so-dir DIR  libamdenc64.so lives in DIR instead of the driver-store folder (the user-level
#                       layout used by encoder/helper/helper-bwrap.sh); VA-API is then probed inside
#                       a bubblewrap mount namespace with DIR bound over the driver-store folder, exactly
#                       like the helper. Default: AMD_SO_DIR from the environment, if set.
#     --glx             also run `glxinfo -B` against the current $DISPLAY (needs a running session).
#     --quiet           print only the summary line.
#   Exit codes: 0 all required checks pass; 1 at least one required check failed; 2 usage error.
#   Last line (machine-readable):
#     RESULT gpupv-verify pass=<n> warn=<n> fail=<n> opengl=<yes|no> vaapi_encode=<yes|no|unknown> status=<ok|fail>
set -u

AMD_SO_DIR_OPT=${AMD_SO_DIR:-}
GLX=0 QUIET=0
while [ $# -gt 0 ]; do
  case $1 in
    --amd-so-dir) [ $# -ge 2 ] || { echo "verify-gpupv.sh: --amd-so-dir needs a directory" >&2; exit 2; }
                  AMD_SO_DIR_OPT=$2; shift ;;
    --glx) GLX=1 ;;
    --quiet) QUIET=1 ;;
    -h|--help) sed -n '8,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "verify-gpupv.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

PASS=0 WARN=0 FAIL=0 OPENGL=no VAENC=unknown
out() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
pass() { PASS=$((PASS+1)); out "[PASS] $*"; }
warn() { WARN=$((WARN+1)); out "[WARN] $*"; }
fail() { FAIL=$((FAIL+1)); out "[FAIL] $*"; }
info() { out "[INFO] $*"; }

out "GPU-PV guest verification (read-only)"
info "kernel $(uname -r); $(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown distro}")"

# 1. Kernel modules
for m in dxgkrnl vgem; do
  if grep -q "^$m " /proc/modules 2>/dev/null; then pass "module $m loaded"
  else fail "module $m not loaded (sudo modprobe $m; see docs/troubleshooting.md)"; fi
done
if command -v modinfo >/dev/null; then
  info "dxgkrnl: $(modinfo -F filename dxgkrnl 2>/dev/null || echo 'not installed') version $(modinfo -F version dxgkrnl 2>/dev/null || echo '?')"
fi
if command -v dkms >/dev/null; then
  while IFS= read -r l; do [ -n "$l" ] && info "dkms: $l"; done <<EOF
$(dkms status 2>/dev/null | grep -E '^(dxgkrnl|vgem)/' || true)
EOF
fi

# 2. /dev/dxg and render node
if [ -e /dev/dxg ]; then
  if [ -r /dev/dxg ] && [ -w /dev/dxg ]; then pass "/dev/dxg present and read/write for $(id -un)"
  else fail "/dev/dxg present but not read/write for $(id -un): $(ls -l /dev/dxg)"; fi
else
  fail "/dev/dxg missing (dxgkrnl not loaded, or the VM has no GPU partition adapter)"
fi
RENDER_NODE=
for n in /dev/dri/renderD*; do
  [ -e "$n" ] || continue
  drv=$(basename "$(readlink -f "/sys/class/drm/$(basename "$n")/device/driver" 2>/dev/null)" 2>/dev/null)
  if [ -r "$n" ] && [ -w "$n" ]; then
    pass "render node $n (driver ${drv:-?}) read/write for $(id -un)"; [ -n "$RENDER_NODE" ] || RENDER_NODE=$n
  else
    warn "render node $n (driver ${drv:-?}) not read/write for $(id -un) (needs the render group or a logind seat/headless session ACL)"
  fi
done
[ -n "$RENDER_NODE" ] || fail "no usable /dev/dri/renderD* node (vgem provides it on GPU-PV guests)"

# 3. User-mode libraries
for f in libdxcore.so libd3d12.so libd3d12core.so; do
  if [ -f "/usr/lib/wsl/lib/$f" ]; then pass "/usr/lib/wsl/lib/$f"; else fail "/usr/lib/wsl/lib/$f missing"; fi
done
UMDS=$(find /usr/lib/wsl/drivers -name amdxc64.so -type f 2>/dev/null)
N_UMD=$(printf '%s' "$UMDS" | grep -c . || true)
DRIVER_DIR=
if [ "$N_UMD" -eq 1 ]; then
  DRIVER_DIR=$(dirname "$UMDS"); pass "amdxc64.so in $DRIVER_DIR"
elif [ "$N_UMD" -eq 0 ]; then
  fail "amdxc64.so not found under /usr/lib/wsl/drivers (copy it from the host's active AMD DriverStore package)"
else
  warn "$N_UMD copies of amdxc64.so under /usr/lib/wsl/drivers; only the one matching the host's active driver is used"
  DRIVER_DIR=$(dirname "$(printf '%s\n' "$UMDS" | head -n1)")
fi
ENC_MODE=none
if [ -n "$DRIVER_DIR" ] && [ -f "$DRIVER_DIR/libamdenc64.so" ]; then
  ENC_MODE=system; pass "libamdenc64.so next to amdxc64.so (system-wide layout)"
elif [ -n "$AMD_SO_DIR_OPT" ] && [ -f "$AMD_SO_DIR_OPT/libamdenc64.so" ]; then
  ENC_MODE=bind; pass "libamdenc64.so in $AMD_SO_DIR_OPT (user-level layout, bind-mounted for the encoder helper)"
  [ -f "$AMD_SO_DIR_OPT/amdxc64.so" ] || warn "$AMD_SO_DIR_OPT has no amdxc64.so: binding it over the driver folder would hide the UMD"
else
  warn "libamdenc64.so not found: OpenGL can work, hardware video encoding will not (pass --amd-so-dir DIR if you keep it elsewhere)"
fi

# 4. OpenGL through Mesa D3D12 (surfaceless EGL: no window, no display server)
if command -v eglinfo >/dev/null; then
  EGL=$(GALLIUM_DRIVER=d3d12 timeout 20 eglinfo -B -p surfaceless 2>/dev/null)
  R=$(printf '%s\n' "$EGL" | grep -m1 'OpenGL core profile renderer' | sed 's/.*renderer: //')
  V=$(printf '%s\n' "$EGL" | grep -m1 'OpenGL core profile version' | sed 's/.*version: //')
  case $R in
    *D3D12*) OPENGL=yes; pass "OpenGL renderer: $R, $V" ;;
    "") fail "eglinfo returned no OpenGL renderer with GALLIUM_DRIVER=d3d12" ;;
    *) fail "OpenGL renderer is '$R' (llvmpipe/software means GPU-PV is not used)" ;;
  esac
else
  warn "eglinfo not installed (package mesa-utils-bin / mesa-utils); OpenGL not checked"
fi
if [ "$GLX" = 1 ]; then
  if [ -n "${DISPLAY:-}" ] && command -v glxinfo >/dev/null; then
    G=$(GALLIUM_DRIVER=d3d12 timeout 20 glxinfo -B 2>/dev/null | grep -m1 'OpenGL renderer string' | sed 's/.*string: //')
    case $G in *D3D12*) pass "glxinfo -B renderer: $G" ;; *) warn "glxinfo -B renderer: ${G:-none}" ;; esac
  else
    warn "--glx: needs \$DISPLAY and glxinfo"
  fi
fi

# 5. VA-API (Mesa d3d12 VA driver) - encode entrypoints need libamdenc64.so in the driver folder
VA_DRV=$(ls /usr/lib/*/dri/d3d12_drv_video.so 2>/dev/null | head -n1)
if [ -z "$VA_DRV" ]; then
  fail "d3d12_drv_video.so not found (Ubuntu package mesa-va-drivers / mesa-libgallium)"
elif [ -n "$RENDER_NODE" ]; then
  pass "VA-API driver $VA_DRV"
  probe() {
    if command -v vainfo >/dev/null; then
      vainfo --display drm --device "$RENDER_NODE" 2>/dev/null
    else
      python3 -I - "$RENDER_NODE" 2>/dev/null <<'PY'
import ctypes, os, sys
va = ctypes.CDLL("libva.so.2"); vadrm = ctypes.CDLL("libva-drm.so.2")
vadrm.vaGetDisplayDRM.restype = ctypes.c_void_p
fd = os.open(sys.argv[1], os.O_RDWR)
dpy = ctypes.c_void_p(vadrm.vaGetDisplayDRM(fd))
ma, mi = ctypes.c_int(), ctypes.c_int()
if va.vaInitialize(dpy, ctypes.byref(ma), ctypes.byref(mi)) != 0: sys.exit(1)
va.vaQueryVendorString.restype = ctypes.c_char_p
print("vendor:", va.vaQueryVendorString(dpy).decode())
names = {6: "VAProfileH264Main", 7: "VAProfileH264High", 13: "VAProfileH264ConstrainedBaseline", 17: "VAProfileHEVCMain"}
eps = {1: "VAEntrypointVLD", 6: "VAEntrypointEncSlice", 8: "VAEntrypointEncSliceLP"}
n = va.vaMaxNumProfiles(dpy); profs = (ctypes.c_int * n)(); cnt = ctypes.c_int()
va.vaQueryConfigProfiles(dpy, profs, ctypes.byref(cnt))
for p in list(profs)[:cnt.value]:
    if p not in names: continue
    m = va.vaMaxNumEntrypoints(dpy); e = (ctypes.c_int * m)(); ec = ctypes.c_int()
    va.vaQueryConfigEntrypoints(dpy, p, e, ctypes.byref(ec))
    for x in list(e)[:ec.value]:
        print("      %s\t: %s" % (names[p], eps.get(x, str(x))))
va.vaTerminate(dpy)
PY
    fi
  }
  if [ "$ENC_MODE" = bind ] && [ -n "$DRIVER_DIR" ]; then
    if command -v bwrap >/dev/null; then
      VA=$(export GALLIUM_DRIVER=d3d12 LIBVA_DRIVER_NAME=d3d12 RENDER_NODE; \
           timeout 30 bwrap --dev-bind / / --bind "$AMD_SO_DIR_OPT" "$DRIVER_DIR" -- \
           bash -c "$(declare -f probe); probe" 2>/dev/null)
    else
      VA=; warn "bwrap not installed: cannot probe the user-level libamdenc64.so layout"
    fi
  else
    VA=$(GALLIUM_DRIVER=d3d12 LIBVA_DRIVER_NAME=d3d12 timeout 30 bash -c "RENDER_NODE=$RENDER_NODE; $(declare -f probe); probe" 2>/dev/null)
  fi
  if [ -z "$VA" ]; then
    fail "VA-API initialisation with the d3d12 driver failed"
  else
    info "$(printf '%s\n' "$VA" | grep -m1 -i 'vendor' | sed 's/^ *//')"
    if printf '%s\n' "$VA" | grep -q 'H264.*EncSlice'; then
      VAENC=yes; pass "VA-API H.264 encode entrypoint (EncSlice) available"
    else
      VAENC=no
      if printf '%s\n' "$VA" | grep -q 'VLD'; then
        warn "VA-API is decode-only: no H.264 EncSlice (libamdenc64.so missing from the driver folder)"
      else
        fail "VA-API reported no H.264 entrypoints"
      fi
    fi
  fi
fi

out ""
out "Host side: open Task Manager > Performance > GPU on the Windows host; while an RDP client is connected"
out "with hardware encoding, the 'Video Encode' graph should show activity (not checkable from the guest)."
STATUS=ok; [ "$FAIL" -eq 0 ] || STATUS=fail
echo "RESULT gpupv-verify pass=$PASS warn=$WARN fail=$FAIL opengl=$OPENGL vaapi_encode=$VAENC status=$STATUS"
[ "$FAIL" -eq 0 ]
