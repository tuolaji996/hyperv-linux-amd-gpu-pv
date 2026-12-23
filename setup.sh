#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# setup.sh - guided installer for the Ubuntu guest (run it as your normal desktop user, not root).
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE. This script is an orchestrator of components that were validated
# one by one on the reference machine (guest provisioning derived from Mirage, deploy/install.sh, gpupv-ctl,
# guest/desktop-gpu). The guided installer itself has NOT been run end-to-end on a fresh VM; only
# --help, --dry-run and static checks have been exercised. The manual steps in docs/installation.md are
# the validated reference. Please report what happens on your machine.
#
# Phases (each is explained and needs your confirmation; --step runs one of them):
#   check        detect OS / GNOME / gnome-remote-desktop, refuse unsupported combinations
#   provision    guest driver provisioning (root, via sudo) - only if /dev/dxg or libraries are missing
#   verify       /dev/dxg, render node, Mesa D3D12 (OpenGL), VA-API encode, libamdenc64.so
#   deps         build dependencies (sudo apt-get install)
#   build        patched gnome-remote-desktop 50.2 + hardware encoder helper (user prefix, no root)
#   deploy       deploy/install.sh (user level) + `gpupv-ctl <mode>` (health check, automatic restore)
#   desktop-gpu  optional: GNOME Shell rendering on the GPU (effective after the next reboot)
#   summary      status, emergency recovery commands, documentation
#
# Safety: never stores or asks for your password (sudo asks for it itself), never sets GALLIUM_DRIVER
# globally, never touches SSH, network configuration, firewall or RDP credentials, opens no new port.
# Every phase can be re-run (already-done work is detected and skipped). A failed check stops the script
# before the step it guards; steps completed earlier stay in place and are listed by --uninstall.
set -euo pipefail
set -E
umask 022

PROG=setup.sh
REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
DOCS=$REPO/docs
SUPPORTED_OS_ID=ubuntu
SUPPORTED_OS_VER=26.04
SUPPORTED_GRD=50.2

STEPS="check provision verify deps build deploy desktop-gpu summary"
DRY=0 YES=0 STEP="" MODE=avc444 SKIP_DESKTOP=0 UNINSTALL=0 CLIPBOARD=ask NATIVE_AUDIO=yes ALLOW_UNSUPPORTED=0 PAYLOAD="" AMD_SO_DIR_OPT=""
WORK=${GPUPV_WORK_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/gpupv-build}

LIB=$HOME/.local/lib/gpupv
BIN=$HOME/.local/bin
CTL=$BIN/gpupv-ctl
CONF_DIR=$HOME/.config/gpupv
UNIT_DIR=$HOME/.config/systemd/user
GRD_UNIT=gnome-remote-desktop-headless.service
SHELL_DROPIN_DIR=$UNIT_DIR/org.gnome.Shell@.service.d
GRD_DROPIN_DIR=$UNIT_DIR/$GRD_UNIT.d
RENDER_NODE=/dev/dri/renderD128     # the node gpupv-ctl and the helper use
WSL_LIB=/usr/lib/wsl/lib
WSL_DRIVERS=/usr/lib/wsl/drivers

# Fallback only; the real lists come from scripts/build-grd.sh / scripts/build-helper.sh --print-deps
BUILD_DEPS_FALLBACK="build-essential git python3 binutils meson ninja-build pkg-config glslc spirv-tools
libcairo2-dev libdrm-dev libepoxy-dev libglib2.0-dev libei-dev libnotify-dev libsecret-1-dev
libsystemd-dev libkrb5-dev libpipewire-0.3-dev systemd-dev libtss2-dev libxkbcommon-dev
libffmpeg-nvenc-dev libfdk-aac-dev freerdp3-dev libwinpr3-dev libfuse3-dev libva-dev libopus-dev
libpolkit-gobject-1-dev libvulkan-dev libx264-dev libdbus-1-dev bubblewrap"
# needed by deploy/install.sh (readelf, strings, python3), the helper wrapper (bwrap) and the build (libc headers)
RUNTIME_DEPS="build-essential binutils python3 bubblewrap"

usage() {
  cat <<EOF
Usage: ./$PROG [options]

Guided installer (EXPERIMENTAL release candidate, never run end to end) for AMD GPU-PV
hardware-accelerated GNOME Remote Desktop in an Ubuntu Hyper-V guest. Run it as your normal desktop user.
Prepare the Windows host first (host/Install-GpuPv.ps1, also experimental) and set up GNOME headless remote
login (docs/linux-guest-setup.md, section 7). The manual steps in docs/installation.md are the validated
reference.

Options:
  --dry-run            show the full plan and every command; change nothing (read-only checks still run)
  --yes                answer "yes" to every question (non-interactive)
  --step <name>        run only one phase: ${STEPS// /, }
                       (the "check" phase always runs first)
  --mode <m>           encoder mode for the deploy phase: avc444 (default), avc420, software
  --payload <dir>      the "wsl" folder copied from the host (default: ~/gpupv-payload/wsl); used only
                       if driver provisioning is needed
  --amd-so-dir <dir>   no-root layout: a private copy of the driver directory holding YOUR amdxc64.so AND
                       libamdenc64.so; the helper bind-mounts it over the driver directory (default:
                       libamdenc64.so installed next to amdxc64.so by the provision phase)
  --clipboard          build with the clipboard patch series (default when not asked)
  --no-clipboard       build without the clipboard patch series
  --native-audio       include native RDP playback changes (default)
  --no-native-audio    use upstream RDP audio behavior instead
  --skip-desktop-gpu   do not offer the optional GNOME Shell GPU rendering
  --work-dir <dir>     source/build directory (default: ${XDG_DATA_HOME:-$HOME/.local/share}/gpupv-build)
  --allow-unsupported  continue on an OS / GNOME Remote Desktop version that was never demonstrated
  --uninstall          roll back to the stock RDP service and remove the user-level files
  -h, --help           this text

Only Ubuntu $SUPPORTED_OS_VER with gnome-remote-desktop $SUPPORTED_GRD has been demonstrated.
Documentation: docs/installation.md, docs/troubleshooting.md, docs/rollback.md
EOF
}

# ------------------------------------------------------------------------------------------------
# Output helpers (colours only on a terminal; NO_COLOR disables them)
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_B=$'\033[1m' C_R=$'\033[31m' C_G=$'\033[32m' C_Y=$'\033[33m' C_C=$'\033[36m' C_N=$'\033[0m'
else
  C_B="" C_R="" C_G="" C_Y="" C_C="" C_N=""
fi
say()  { printf '%s\n' "$*"; }
ok()   { printf '  %s[ OK ]%s %s\n' "$C_G" "$C_N" "$*"; }
warn() { printf '  %s[WARN]%s %s\n' "$C_Y" "$C_N" "$*"; }
bad()  { printf '  %s[FAIL]%s %s\n' "$C_R" "$C_N" "$*"; }
note() { printf '         %s\n' "$*"; }
err()  { printf '%s%s: ERROR:%s %s\n' "$C_R" "$PROG" "$C_N" "$*" >&2; }
die()  { err "$*"; exit 1; }
phase() { printf '\n%s== %s ==%s\n' "$C_B$C_C" "$*" "$C_N"; }

trap 'rc=$?; err "unexpected failure (exit $rc) at line $LINENO: $BASH_COMMAND. Nothing after this point was done; re-run ./$PROG when fixed."' ERR

BLOCKERS=()
ATTENTION=()   # dry run: questions a real run would ask with default "no"
# blocker <message>: a real run stops here; a dry run records it and keeps showing the plan.
blocker() {
  if [ "$DRY" = 1 ]; then
    bad "$*"
    note "(dry-run: a real run would STOP here; continuing to show the rest of the plan)"
    BLOCKERS+=("$*")
    return 0
  fi
  err "$*"
  exit 1
}

show_cmd() {  # print a command the way it will be executed
  local s="" a
  for a in "$@"; do s+="$(printf '%q' "$a") "; done
  printf '    %s$ %s%s\n' "$C_B" "${s% }" "$C_N"
}
run() {       # run <cmd...>: print, then execute (or not, in a dry run)
  show_cmd "$@"
  if [ "$DRY" = 1 ]; then note "(dry-run: not executed)"; return 0; fi
  "$@"
}
run_sudo() {  # run_sudo <cmd...>: root command; sudo itself asks for YOUR password
  show_cmd sudo "$@"
  if [ "$DRY" = 1 ]; then note "(dry-run: not executed)"; return 0; fi
  note "sudo may ask for your password. This script never sees or stores it."
  sudo "$@"
}
confirm() {   # confirm <question> [default y|n]
  local q=$1 def=${2:-n} a hint="[y/N]"
  [ "$def" = y ] && hint="[Y/n]"
  if [ "$DRY" = 1 ]; then say "  ? $q (dry-run: assumed yes)"; return 0; fi
  if [ "$YES" = 1 ]; then say "  ? $q (--yes)"; return 0; fi
  [ -t 0 ] || die "no terminal to ask \"$q\". Run interactively or pass --yes."
  read -r -p "  ? $q $hint " a || a=""
  [ -z "$a" ] && a=$def
  case $a in [Yy]|[Yy][Ee][Ss]) return 0 ;; *) return 1 ;; esac
}
have() { command -v "$1" >/dev/null 2>&1; }
want() { [ -z "$STEP" ] || [ "$STEP" = "$1" ]; }
pkg_installed() { [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" = installed ]; }
under_home() { case $1 in "$HOME"/?*) return 0 ;; *) return 1 ;; esac; }

# The single AMD user-mode driver directory under /usr/lib/wsl/drivers (empty if none or ambiguous).
DRIVER_DIR="" DRIVER_COUNT=0
find_driver_dir() {
  local list
  DRIVER_DIR="" DRIVER_COUNT=0
  [ -d "$WSL_DRIVERS" ] || return 0
  list=$(find "$WSL_DRIVERS" -name amdxc64.so -type f 2>/dev/null || true)
  [ -n "$list" ] || return 0
  DRIVER_COUNT=$(printf '%s\n' "$list" | grep -c .)
  [ "$DRIVER_COUNT" -eq 1 ] && DRIVER_DIR=$(dirname "$list")
  return 0
}
# Directory holding libamdenc64.so: --amd-so-dir, else the driver directory (empty if not found).
enc_dir() {
  if [ -n "$AMD_SO_DIR_OPT" ]; then
    [ -f "$AMD_SO_DIR_OPT/libamdenc64.so" ] && printf '%s' "$AMD_SO_DIR_OPT"
  elif [ -n "$DRIVER_DIR" ] && [ -f "$DRIVER_DIR/libamdenc64.so" ]; then
    printf '%s' "$DRIVER_DIR"
  fi
  return 0
}
wsl_libs_ok() { [ -e "$WSL_LIB/libdxcore.so" ] && [ -e "$WSL_LIB/libd3d12.so" ] && [ -e "$WSL_LIB/libd3d12core.so" ]; }

# ------------------------------------------------------------------------------------------------
# Arguments
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY=1 ;;
    --yes|-y) YES=1 ;;
    --step) [ $# -ge 2 ] || die "--step needs a name"; STEP=$2; shift ;;
    --step=*) STEP=${1#*=} ;;
    --mode) [ $# -ge 2 ] || die "--mode needs a value"; MODE=$2; shift ;;
    --mode=*) MODE=${1#*=} ;;
    --payload) [ $# -ge 2 ] || die "--payload needs a directory"; PAYLOAD=$2; shift ;;
    --payload=*) PAYLOAD=${1#*=} ;;
    --amd-so-dir) [ $# -ge 2 ] || die "--amd-so-dir needs a directory"; AMD_SO_DIR_OPT=$2; shift ;;
    --amd-so-dir=*) AMD_SO_DIR_OPT=${1#*=} ;;
    --work-dir) [ $# -ge 2 ] || die "--work-dir needs a directory"; WORK=$2; shift ;;
    --work-dir=*) WORK=${1#*=} ;;
    --clipboard) CLIPBOARD=yes ;;
    --no-clipboard) CLIPBOARD=no ;;
    --native-audio) NATIVE_AUDIO=yes ;;
    --no-native-audio) NATIVE_AUDIO=no ;;
    --skip-desktop-gpu) SKIP_DESKTOP=1 ;;
    --allow-unsupported) ALLOW_UNSUPPORTED=1 ;;
    --uninstall) UNINSTALL=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
  shift
done
case $MODE in avc444|avc420|software) ;; *) die "--mode must be avc444, avc420 or software (got '$MODE')" ;; esac
if [ -n "$STEP" ]; then
  case " $STEPS " in *" $STEP "*) ;; *) die "unknown --step '$STEP' (one of: $STEPS)" ;; esac
fi
WORK=$(readlink -m "$WORK")
under_home "$WORK" || die "--work-dir must be inside your home directory ($WORK)"
if [ -n "$AMD_SO_DIR_OPT" ]; then
  AMD_SO_DIR_OPT=$(readlink -m "$AMD_SO_DIR_OPT")
  [ -f "$AMD_SO_DIR_OPT/libamdenc64.so" ] && [ -f "$AMD_SO_DIR_OPT/amdxc64.so" ] || \
    die "--amd-so-dir $AMD_SO_DIR_OPT must contain both amdxc64.so and libamdenc64.so (it replaces the driver directory for the helper)"
fi
PREFIX=$WORK/prefix          # compiled-in data dir of the build: keep it while the daemon is in use
SRC_WORK=$WORK/src
HELPER_DIR=$WORK/helper
STAMP=$WORK/setup-build.stamp

# ------------------------------------------------------------------------------------------------
# Never as root: everything user-level must belong to the desktop user; root steps use sudo.
if [ "$(id -u)" -eq 0 ]; then
  die "do not run $PROG as root or with sudo. Run it as the user who logs in to the desktop; it calls sudo itself only for the steps that need root."
fi

# Log (real runs only) and single-instance lock
LOG=""
if [ "$DRY" = 0 ]; then
  LOG_DIR=${XDG_STATE_HOME:-$HOME/.local/state}/gpupv
  mkdir -p "$LOG_DIR"
  LOG=$LOG_DIR/setup-$(date +%Y%m%d-%H%M%S).log
  exec > >(tee -a "$LOG") 2>&1
  LOCK=${XDG_RUNTIME_DIR:-/tmp}/gpupv-setup.$(id -u).lock
  exec 8>"$LOCK"
  flock -n 8 || die "another $PROG is already running"
fi

say "${C_B}hyperv-linux-amd-gpu-pv guest setup${C_N} (EXPERIMENTAL release candidate; see the header of $PROG)"
[ "$DRY" = 1 ] && say "${C_Y}DRY RUN: nothing will be changed. Read-only checks still run.${C_N}"
[ -n "$LOG" ] && say "Log: $LOG"

# ------------------------------------------------------------------------------------------------
# Phase 0: check (always)
OS_ID="" OS_VER="" GRD_VER="" SHELL_VER=""
phase_check() {
  phase "0/7 check: system, versions, compatibility"
  say "Only one combination has been demonstrated end to end (see docs/compatibility.md):"
  say "  Ubuntu 26.04.1 LTS, kernel 7.0 generic, GNOME 50, gnome-remote-desktop 50.2, Hyper-V Gen2 guest,"
  say "  AMD Radeon RX 6900 XT on a Windows 11 host. Anything else is untested."
  local f
  for f in deploy/install.sh deploy/gpupv-ctl deploy/gpupv-preflight guest/provision/install.sh \
           guest/verify/verify-gpupv.sh scripts/build-grd.sh scripts/build-helper.sh encoder/helper/build.sh \
           encoder/helper/helper-bwrap.sh patches/gnome-remote-desktop/series patches/clipboard/series patches/logon/series patches/audio/series; do
    [ -e "$REPO/$f" ] || die "this checkout is incomplete: $REPO/$f is missing"
  done

  if [ -r /etc/os-release ]; then
    OS_ID=$(. /etc/os-release && printf '%s' "${ID:-}")
    OS_VER=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
    ok "OS: $(. /etc/os-release && printf '%s' "${PRETTY_NAME:-$OS_ID $OS_VER}"), kernel $(uname -r)"
  else
    bad "/etc/os-release not readable"
  fi
  local virt
  virt=$(systemd-detect-virt 2>/dev/null || true)
  if [ "$virt" = microsoft ]; then ok "running in a Hyper-V guest"
  else warn "systemd-detect-virt says '${virt:-none}', not 'microsoft' (Hyper-V). GPU-PV needs a Hyper-V guest."; fi

  GRD_VER=$(dpkg-query -W -f='${Version}' gnome-remote-desktop 2>/dev/null || true)
  GRD_VER=${GRD_VER#*:}; GRD_VER=${GRD_VER%%-*}; GRD_VER=${GRD_VER%%+*}
  SHELL_VER=$(dpkg-query -W -f='${Version}' gnome-shell 2>/dev/null || true)
  SHELL_VER=${SHELL_VER#*:}; SHELL_VER=${SHELL_VER%%-*}
  if [ -n "$GRD_VER" ]; then ok "gnome-remote-desktop $GRD_VER (system package)"; else bad "gnome-remote-desktop is not installed"; fi
  if [ -n "$SHELL_VER" ]; then ok "GNOME Shell $SHELL_VER"; else warn "gnome-shell package not found"; fi

  local supported=1
  [ "$OS_ID" = "$SUPPORTED_OS_ID" ] && [ "$OS_VER" = "$SUPPORTED_OS_VER" ] || supported=0
  [ "$GRD_VER" = "$SUPPORTED_GRD" ] || supported=0
  if [ "$supported" = 1 ]; then
    ok "supported combination (Ubuntu $SUPPORTED_OS_VER + gnome-remote-desktop $SUPPORTED_GRD)"
  elif [ "$ALLOW_UNSUPPORTED" = 1 ]; then
    warn "UNSUPPORTED: ${OS_ID:-?} ${OS_VER:-?} / gnome-remote-desktop ${GRD_VER:-?}. Continuing because of --allow-unsupported."
    note "The patch series is against gnome-remote-desktop $SUPPORTED_GRD; the build or the deployed daemon may fail."
  else
    blocker "unsupported: ${OS_ID:-?} ${OS_VER:-?} with gnome-remote-desktop ${GRD_VER:-?}. Demonstrated only on Ubuntu $SUPPORTED_OS_VER with gnome-remote-desktop $SUPPORTED_GRD. The patched daemon replaces the system one at run time and must match its version. Experts: --allow-unsupported."
  fi

  local load
  load=$(systemctl --user show -p LoadState --value "$GRD_UNIT" 2>/dev/null || true)
  if [ "$load" = loaded ]; then
    ok "user unit $GRD_UNIT exists ($(systemctl --user is-enabled "$GRD_UNIT" 2>/dev/null || echo unknown), $(systemctl --user is-active "$GRD_UNIT" 2>/dev/null || echo unknown))"
  elif [ -z "$load" ]; then
    warn "cannot reach your systemd user manager (are you logged in, e.g. over SSH as this user?)"
  elif want deploy; then
    blocker "$GRD_UNIT: LoadState=$load. Set up GNOME headless remote login first and connect once with the stock daemon: $DOCS/linux-guest-setup.md, section 7."
  else
    warn "$GRD_UNIT: LoadState=$load. Set up GNOME headless remote login before the deploy phase ($DOCS/linux-guest-setup.md, section 7)."
  fi
  note "RDP credentials are yours to manage (grdctl --headless ...). This script never reads or changes them."

  if [ -x "$CTL" ]; then
    ok "existing installation found: $CTL (status below, read-only)"
    "$CTL" status 2>&1 | sed 's/^/           /' || true
  else
    note "no existing installation in $LIB"
  fi
}

# ------------------------------------------------------------------------------------------------
# Phase 1: guest driver provisioning (root)
resolve_payload() {
  if [ -n "$PAYLOAD" ]; then printf '%s' "$PAYLOAD"; return 0; fi
  if [ -d "$HOME/gpupv-payload/wsl" ]; then printf '%s' "$HOME/gpupv-payload/wsl"; return 0; fi
  # scp -r without a prior "mkdir -p ~/gpupv-payload" puts lib/ and drivers/ directly into ~/gpupv-payload
  if [ -d "$HOME/gpupv-payload/lib" ] && [ -d "$HOME/gpupv-payload/drivers" ]; then printf '%s' "$HOME/gpupv-payload"; return 0; fi
  return 0
}
# Mirage's install.sh (kept unchanged) exits 1 for errors and for "reboot needed" alike, so detect the
# latter here: the dxgkrnl module is installed but /dev/dxg is absent, or Ubuntu asks for a reboot.
reboot_pending() {
  [ -e /var/run/reboot-required ] && return 0
  [ ! -e /dev/dxg ] && modinfo dxgkrnl >/dev/null 2>&1 && return 0
  return 1
}
reboot_hint() {
  local why=""
  [ ! -e /dev/dxg ] && modinfo dxgkrnl >/dev/null 2>&1 && why="the dxgkrnl module is installed but /dev/dxg is missing"
  if [ -e /var/run/reboot-required ]; then why="${why:+$why; }/var/run/reboot-required exists"; fi
  printf 'REBOOT NEEDED (%s): run "sudo reboot", reconnect and re-run ./%s' "$why" "$PROG"
}
phase_provision() {
  phase "1/7 provision: GPU-PV guest drivers (needs root)"
  say "Installs the Mesa/DKMS packages, copies the driver files from YOUR host into /usr/lib/wsl and"
  say "builds the dxgkrnl kernel module (staralt/dxgkrnl-dkms, pinned commit) with DKMS."
  say "Script: guest/provision/install.sh (derived from Mirage, https://github.com/Speedstu/mirage-gpupv)."
  find_driver_dir
  local need=() p p_
  [ -e /dev/dxg ] || need+=("/dev/dxg missing")
  wsl_libs_ok || need+=("D3D12 libraries missing in $WSL_LIB")
  [ "$DRIVER_COUNT" -ge 1 ] || need+=("amdxc64.so missing in $WSL_DRIVERS")
  p=$(resolve_payload)
  if [ "$MODE" != software ] && [ -n "$DRIVER_DIR" ] && [ -z "$(enc_dir)" ] && \
     [ -n "$p" ] && [ -n "$(find "$p/drivers" -name libamdenc64.so 2>/dev/null | head -n 1)" ]; then
    need+=("libamdenc64.so missing next to amdxc64.so, but present in the payload $p")
  fi
  if [ ${#need[@]} -eq 0 ] && [ "$STEP" != provision ]; then
    ok "already provisioned (/dev/dxg, D3D12 libraries and amdxc64.so present): nothing to do"
    [ -e /var/run/reboot-required ] && warn "Ubuntu reports that a reboot is pending (/var/run/reboot-required); reboot when convenient"
    return 0
  fi
  if [ "$STEP" != provision ] && [ ! -e /dev/dxg ] && wsl_libs_ok && [ "$DRIVER_COUNT" -ge 1 ] && \
     modinfo dxgkrnl >/dev/null 2>&1; then
    blocker "provisioning is already done, only the reboot is missing. $(reboot_hint)"
    return 0
  fi
  for p_ in "${need[@]}"; do warn "$p_"; done
  [ "$STEP" = provision ] && [ ${#need[@]} -eq 0 ] && note "re-running provisioning because --step provision was given"

  if [ -z "$p" ] || [ ! -d "$p" ]; then
    blocker "no driver payload found (looked in ${PAYLOAD:-$HOME/gpupv-payload/wsl}). On the Windows host run host/Install-GpuPv.ps1 (or host/Copy-GpuPvDrivers.ps1) and copy its 'wsl' folder into this guest: ssh <user>@<guest> \"mkdir -p ~/gpupv-payload\" then scp -r <staging>\\wsl <user>@<guest>:gpupv-payload/ . Then re-run. See $DOCS/linux-guest-setup.md, section 2."
    return 0
  fi
  if [ ! -d "$p/lib" ] || [ ! -d "$p/drivers" ]; then
    blocker "$p is not a payload 'wsl' folder (needs lib/ and drivers/ inside)"
    return 0
  fi
  local missing=0 n
  for n in libdxcore.so libd3d12.so libd3d12core.so; do [ -e "$p/lib/$n" ] || { bad "payload lacks lib/$n"; missing=1; }; done
  [ -n "$(find "$p/drivers" -name amdxc64.so 2>/dev/null | head -n 1)" ] || { bad "payload lacks drivers/.../amdxc64.so"; missing=1; }
  if [ "$missing" = 1 ]; then blocker "incomplete payload in $p"; return 0; fi
  ok "payload: $p"
  [ -n "$(find "$p/drivers" -name libamdenc64.so 2>/dev/null | head -n 1)" ] || \
    warn "the payload has no libamdenc64.so: OpenGL will work, hardware encoding will not (use --mode software)"
  note "These files are proprietary (Microsoft/AMD), licensed to you with Windows and the AMD driver. Never share them."
  note "Needs internet access (apt, and git clone of https://github.com/staralt/dxgkrnl-dkms)."
  if ! confirm "Run the guest provisioning as root now?"; then
    blocker "provisioning declined. Without it there is no GPU in this guest."
    return 0
  fi
  # The payload path is always passed explicitly (Mirage's script would otherwise default to /tmp/mirage/wsl).
  if ! run_sudo bash "$REPO/guest/provision/install.sh" "$p"; then
    if reboot_pending; then
      blocker "guest provisioning installed the driver, but the guest must be restarted. $(reboot_hint)"
    else
      blocker "guest provisioning failed (see the messages above). Help: $DOCS/troubleshooting.md, $DOCS/linux-guest-setup.md"
    fi
    return 0
  fi
  ok "provisioning finished"
  if [ "$DRY" = 0 ] && reboot_pending; then
    warn "$(reboot_hint)"
    [ -e /dev/dxg ] || { blocker "no /dev/dxg yet. $(reboot_hint)"; return 0; }
  fi
}

# ------------------------------------------------------------------------------------------------
# Phase 2: verify the GPU (read-only checks, guest/verify/verify-gpupv.sh)
ENC_OK=0
phase_verify() {
  phase "2/7 verify: GPU-PV device, OpenGL through Mesa D3D12, hardware encoder"
  say "Read-only checks (guest/verify/verify-gpupv.sh). GALLIUM_DRIVER / LIBVA_DRIVER_NAME are set only for"
  say "the single probe commands, never for your session."
  if ! have eglinfo; then
    warn "eglinfo is not installed (package mesa-utils); it is needed for the OpenGL check and for desktop-gpu"
    if confirm "Install mesa-utils with apt now?" y; then
      run_sudo apt-get install -y mesa-utils || blocker "apt-get install mesa-utils failed"
    fi
  fi
  local args=() out rc=0 res
  [ -n "$AMD_SO_DIR_OPT" ] && args+=(--amd-so-dir "$AMD_SO_DIR_OPT")
  [ -n "${DISPLAY:-}" ] && args+=(--glx)
  show_cmd "$REPO/guest/verify/verify-gpupv.sh" "${args[@]}"
  out=$("$REPO/guest/verify/verify-gpupv.sh" "${args[@]}" 2>&1) || rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  res=$(printf '%s\n' "$out" | grep '^RESULT gpupv-verify ' | tail -n 1 || true)
  [ -n "$res" ] || res="RESULT gpupv-verify status=fail (no result line, exit $rc)"

  local hard=0 soft=0
  [ "$rc" -eq 0 ] || hard=1
  case " $res " in *" opengl=yes "*) ;; *) hard=1 ;; esac
  case " $res " in *" vaapi_encode=yes "*) ;; *) soft=1 ;; esac
  # gpupv-ctl and the helper use this node
  if [ -r "$RENDER_NODE" ] && [ -w "$RENDER_NODE" ]; then ok "$RENDER_NODE (used by gpupv-ctl and the helper) is read/write for you"
  else
    bad "$RENDER_NODE is not read/write for you; gpupv-ctl's hardware modes need it"
    note "fix (system change, do it yourself): sudo usermod -aG render \"\$USER\" ; then log out and in again"
    [ "$MODE" = software ] || hard=1
  fi
  find_driver_dir
  if [ "$DRIVER_COUNT" -gt 1 ]; then bad "$DRIVER_COUNT copies of amdxc64.so under $WSL_DRIVERS; the helper needs exactly one"; hard=1; fi
  if [ -f /usr/include/EGL/egl.h ] && [ -f /usr/include/GLES2/gl2.h ] && have cc; then
    say "  Mirage GPU smoke test (guest/provision/verify.sh: builds a tiny EGL program in /tmp, reads pixels back):"
    if [ "$DRY" = 1 ]; then show_cmd bash "$REPO/guest/provision/verify.sh"; note "(dry-run: not executed)"
    elif bash "$REPO/guest/provision/verify.sh" 2>&1 | sed 's/^/      /'; then ok "smoke test passed"
    else bad "smoke test failed"; hard=1; fi
  fi

  if [ "$hard" = 1 ]; then
    if [ "$DRY" = 0 ] && reboot_pending; then warn "$(reboot_hint)"; fi
    blocker "the GPU is not usable in this guest ($res). Troubleshooting: $DOCS/troubleshooting.md, $DOCS/linux-guest-setup.md (Mirage: https://github.com/Speedstu/mirage-gpupv)"
    return 0
  fi
  if [ "$soft" = 1 ]; then
    if [ "$MODE" = software ]; then
      warn "hardware encoding is not available; that is fine for --mode software"
    else
      blocker "hardware encoding is not available, but --mode $MODE needs it. Stage libamdenc64.so on the host (host/Copy-GpuPvDrivers.ps1) and re-run with --step provision, or pass --amd-so-dir, or use --mode software. See $DOCS/troubleshooting.md"
      return 0
    fi
  else
    ENC_OK=1
  fi
  ok "GPU checks passed"
}

# ------------------------------------------------------------------------------------------------
# Phase 3: build dependencies (root, apt)
build_deps() {  # the build scripts own their dependency lists; plus what install.sh / the helper need at run time
  local d
  d="$("$REPO/scripts/build-grd.sh" --print-deps 2>/dev/null || true) $("$REPO/scripts/build-helper.sh" --print-deps 2>/dev/null || true)"
  [ -n "${d// /}" ] || d=$BUILD_DEPS_FALLBACK
  printf '%s\n' $d $RUNTIME_DEPS | awk 'NF && !seen[$0]++'
}
phase_deps() {
  phase "3/7 deps: build dependencies (sudo apt-get install)"
  local missing=() p
  for p in $(build_deps); do pkg_installed "$p" || missing+=("$p"); done
  if [ ${#missing[@]} -eq 0 ]; then ok "all build dependencies are installed"; return 0; fi
  say "Missing packages (${#missing[@]}), from scripts/build-grd.sh --print-deps and scripts/build-helper.sh --print-deps:"
  printf '%s\n' "${missing[@]}" | paste -sd' ' | fold -s -w 96 | sed 's/^/    /'
  note "Some are in Ubuntu's 'universe'/'multiverse' components (e.g. libfdk-aac-dev); enable them if apt cannot find a package."
  # apt may also UPGRADE installed runtime packages (it would have upgraded PipeWire on the reference machine).
  local upg def=y
  upg=$(apt-get -s install "${missing[@]}" 2>/dev/null | awk '/^Inst [^ ]+ \[/ {print $2}' | paste -sd' ' || true)
  if [ -n "$upg" ]; then
    warn "apt would also UPGRADE these installed packages: $upg"
    if grep -Eq '(^| )(pipewire|libpipewire|libspa|wireplumber|mutter|libmutter|gnome-shell|gnome-remote-desktop|libfreerdp|libwinpr)' <<<"$upg"; then
      warn "that includes parts of the running desktop/RDP stack. Upgrading them under a live session can drop"
      note "the session (on the reference machine apt would have upgraded the running PipeWire). Run this phase from SSH and reboot afterwards,"
      note "or build without installing packages: scripts/build-grd.sh --sysroot (advanced, see scripts/README.md)."
      note "Building against apt-installed -dev packages was not verified on the reference machine (it used a private sysroot)."
      def=n
      [ "$DRY" = 1 ] && ATTENTION+=("deps: apt would upgrade parts of the running desktop/RDP stack; a real run asks with default NO (and --yes refuses)")
      if [ "$YES" = 1 ] && [ "$DRY" = 0 ]; then
        blocker "not upgrading the running desktop stack unattended (--yes). Re-run ./$PROG --step deps interactively, or install the packages yourself."
        return 0
      fi
    fi
  else
    note "apt simulation: only new packages, no upgrades of installed ones."
  fi
  if ! confirm "Install them with apt now?" "$def"; then
    blocker "build dependencies missing; install them yourself or re-run and accept"
    return 0
  fi
  run_sudo apt-get update || blocker "apt-get update failed"
  run_sudo apt-get install -y "${missing[@]}" || blocker "apt-get install failed (see above)"
}

# ------------------------------------------------------------------------------------------------
# Phase 4: build (user level, scripts/build-grd.sh + scripts/build-helper.sh)
write_helper_conf() {  # write_helper_conf <file>: AMD_SO_DIR / DRIVER_STORE_DIR for the helper wrappers
  local f=$1 amd
  find_driver_dir
  if [ -z "$DRIVER_DIR" ]; then
    if [ "$DRY" = 1 ]; then
      note "(dry-run) would write $f from the single directory under $WSL_DRIVERS that holds amdxc64.so"
      return 0
    fi
    die "cannot write $f: no unique amdxc64.so under $WSL_DRIVERS (run ./$PROG --step verify)"
  fi
  # Default: libamdenc64.so was installed next to amdxc64.so by the provisioning, so the wrapper's bind
  # mount of AMD_SO_DIR onto DRIVER_STORE_DIR binds the directory onto itself. With --amd-so-dir (the
  # no-root layout of the reference machine) the wrapper overlays the driver directory with that copy.
  amd=$(enc_dir)
  if [ -z "$amd" ]; then
    [ "$MODE" = software ] || blocker "libamdenc64.so not found; cannot configure the hardware helper"
    amd=$DRIVER_DIR
  fi
  say "  helper-ns.conf: AMD_SO_DIR=$amd"
  say "                  DRIVER_STORE_DIR=$DRIVER_DIR"
  if [ "$amd" = "$DRIVER_DIR" ] && [ "$MODE" != software ]; then
    note "This system-wide layout (libamdenc64.so next to amdxc64.so) was not exercised on the reference machine;"
    note "the validated layout is a private copy of both files passed with --amd-so-dir (docs/linux-guest-setup.md, section 3)."
  fi
  if [ "$DRY" = 1 ]; then note "(dry-run: $f not written)"; return 0; fi
  mkdir -p "$(dirname "$f")"
  printf '# written by setup.sh %s\nAMD_SO_DIR=%s\nDRIVER_STORE_DIR=%s\n' "$(date -Is)" "$amd" "$DRIVER_DIR" > "$f.tmp"
  mv -f "$f.tmp" "$f"
}
# result_field <RESULT line> <key>: value of key=value; the value runs up to the next " key=" or the end,
# so directory names with spaces survive. Empty if the key is absent.
result_field() {
  printf '%s\n' "$1" | sed -n "s/.* $2=\(.*\)/\1/p" | sed 's/ [a-z_][a-z_0-9]*=.*//'
}
build_dir() {  # the meson build dir of the last successful build (input of deploy/install.sh)
  local b
  [ -f "$STAMP" ] || return 0
  b=$(sed -n 's/^build=//p' "$STAMP" | tail -n 1)
  [ -n "$b" ] && [ -x "$b/src/gnome-remote-desktop-daemon" ] && printf '%s' "$b"
  return 0
}
inputs_id() {  # identifies the build inputs: patch series + choice + build scripts
  local clip=$1
  { printf 'clip=%s\n' "$clip"
    cat "$REPO"/patches/gnome-remote-desktop/* "$REPO"/patches/logon/* "$REPO/scripts/build-grd.sh"
    printf 'native-audio=%s\n' "$NATIVE_AUDIO"
    if [ "$NATIVE_AUDIO" = yes ]; then cat "$REPO"/patches/audio/*; fi
    if [ "$clip" = yes ]; then cat "$REPO"/patches/clipboard/*; fi
    true
  } 2>/dev/null | sha256sum | cut -c1-16
}
phase_build() {
  phase "4/7 build: patched gnome-remote-desktop $SUPPORTED_GRD + hardware encoder helper (no root)"
  say "scripts/build-grd.sh clones upstream gnome-remote-desktop $SUPPORTED_GRD (pinned commit), applies"
  say "the encoder and headless logon patches plus selected clipboard and audio patches,"
  say "verifies the resulting source tree hash and builds into $WORK."
  say "scripts/build-helper.sh builds the hardware encoder helper. Nothing is installed system-wide."
  local clip=$CLIPBOARD
  if [ "$clip" = ask ]; then
    if confirm "Include the clipboard fixes (recommended; the reference deployment uses them)?" y; then clip=yes; else clip=no; fi
  fi
  say "  clipboard series: $clip, native audio patch: $NATIVE_AUDIO"
  local id b
  id=$(inputs_id "$clip")
  b=$(build_dir)
  if [ -n "$b" ] && grep -qx "inputs=$id" "$STAMP" 2>/dev/null && [ -x "$HELPER_DIR/grd-vaenc-next" ] && [ "$STEP" != build ]; then
    ok "already built from the same inputs: $b (force a rebuild with --step build)"
    write_helper_conf "$HELPER_DIR/helper-ns.conf"
    return 0
  fi
  if ! confirm "Build now (several minutes; needs internet access for the upstream source)?" y; then
    blocker "build declined"
    return 0
  fi
  local args=(--prefix "$PREFIX" --work "$SRC_WORK")
  [ "$clip" = no ] && args+=(--no-clipboard)
  if [ "$NATIVE_AUDIO" = yes ]; then args+=(--native-audio); else args+=(--no-native-audio); fi
  local tmp rc=0 res rp hd
  show_cmd "$REPO/scripts/build-grd.sh" "${args[@]}"
  if [ "$DRY" = 1 ]; then
    note "(dry-run: not executed)"
  else
    mkdir -p "$WORK"
    tmp=$WORK/.build-grd.out
    "$REPO/scripts/build-grd.sh" "${args[@]}" 2>&1 | tee "$tmp" || rc=$?
    if [ "$rc" -ne 0 ]; then
      case $rc in
        2) blocker "build-grd.sh: dependency or checkout problem (exit 2): run ./$PROG --step deps, check internet access" ;;
        3) blocker "build-grd.sh: a patch did not apply or the source tree differs (exit 3): this checkout may be incomplete" ;;
        *) blocker "build-grd.sh failed (exit $rc); see above${LOG:+ and $LOG}" ;;
      esac
    fi
    # Fail closed: only the machine-readable last line counts, and it must say status=ok.
    res=$(grep '^RESULT build-grd ' "$tmp" | tail -n 1 || true)
    [ -n "$res" ] || die "build-grd.sh exited 0 but printed no 'RESULT build-grd' line; not deploying an unverified build"
    [ "$(result_field "$res" status)" = ok ] || die "build-grd.sh reported: $res"
    b=$(result_field "$res" build_dir)
    rp=$(result_field "$res" prefix)
    [ -n "$b" ] && [ -x "$b/src/gnome-remote-desktop-daemon" ] || die "build-grd.sh reported build_dir='$b', which has no src/gnome-remote-desktop-daemon"
    [ -n "$rp" ] && [ "$(readlink -f "$rp")" = "$(readlink -f "$PREFIX")" ] || die "build-grd.sh reported prefix='$rp', expected $PREFIX"
  fi
  show_cmd "$REPO/scripts/build-helper.sh" --out "$HELPER_DIR"
  if [ "$DRY" = 1 ]; then
    note "(dry-run: not executed)"
  else
    rc=0
    tmp=$WORK/.build-helper.out
    "$REPO/scripts/build-helper.sh" --out "$HELPER_DIR" 2>&1 | tee "$tmp" || rc=$?
    [ "$rc" -eq 0 ] || blocker "building the encoder helper failed (exit $rc); see above${LOG:+ and $LOG}"
    res=$(grep '^RESULT build-helper ' "$tmp" | tail -n 1 || true)
    [ -n "$res" ] || die "build-helper.sh exited 0 but printed no 'RESULT build-helper' line"
    [ "$(result_field "$res" status)" = ok ] || die "build-helper.sh reported: $res"
    hd=$(result_field "$res" helper_dir)
    [ -n "$hd" ] && [ "$(readlink -f "$hd")" = "$(readlink -f "$HELPER_DIR")" ] || die "build-helper.sh reported helper_dir='$hd', expected $HELPER_DIR"
    [ -x "$HELPER_DIR/grd-vaenc-next" ] || die "build-helper.sh reported success, but $HELPER_DIR/grd-vaenc-next is missing"
  fi
  write_helper_conf "$HELPER_DIR/helper-ns.conf"
  if [ "$DRY" = 0 ]; then
    printf 'inputs=%s\nbuild=%s\nprefix=%s\nclipboard=%s\nnative_audio=%s\nbuilt=%s\n' "$id" "$b" "$PREFIX" "$clip" "$NATIVE_AUDIO" "$(date -Is)" > "$STAMP.tmp"
    mv -f "$STAMP.tmp" "$STAMP"
    ok "built: $b (daemon), $HELPER_DIR (helper)"
  fi
  return 0
}

# ------------------------------------------------------------------------------------------------
# Phase 5: deploy (user level) + mode switch
ctl_explain() {  # ctl_explain <exit code>
  case $1 in
    0) ok "gpupv-ctl $MODE: switched and healthy" ;;
    1) bad "gpupv-ctl: usage error" ;;
    2) bad "gpupv-ctl: no systemd user manager (log in as this user, or over SSH with lingering enabled)" ;;
    3) bad "gpupv-ctl: prerequisites failed - NOTHING was changed (see the list above)" ;;
    4) bad "gpupv-ctl: another mode switch is running - nothing changed; try again in a minute" ;;
    5) bad "gpupv-ctl: the switch failed its health check; the previous configuration was restored" ;;
    6) bad "gpupv-ctl: the previous configuration also failed; the STOCK service is running" ;;
    7) bad "gpupv-ctl: the RDP service is down. Run: $CTL rollback" ;;
    *) bad "gpupv-ctl: exit code $1" ;;
  esac
}
phase_deploy() {
  phase "5/7 deploy: user-level install + encoder mode '$MODE'"
  say "a) deploy/install.sh copies a self-contained snapshot to ~/.local/lib/gpupv/<version>, installs"
  say "   ~/.local/bin/gpupv-ctl and the gpupv-auto-rollback.service user unit. It restarts nothing."
  say "b) gpupv-ctl $MODE checks prerequisites first (nothing changes if they fail), writes one drop-in for"
  say "   $GRD_UNIT and restarts ONLY that service: RDP clients are disconnected for a few"
  say "   seconds and reconnect; your desktop session and apps keep running. A health check follows; on"
  say "   failure the previous configuration is restored automatically. Running this from SSH is safest."
  if [ "$MODE" != software ] && [ "$ENC_OK" != 1 ] && [ "$DRY" = 0 ] && want verify; then
    blocker "hardware encoding was not verified; use --mode software or fix the verify phase first"
    return 0
  fi
  local b
  b=$(build_dir)
  if [ -z "$b" ]; then
    if [ "$DRY" = 1 ]; then b="<build_dir from the RESULT build-grd line>"
    else blocker "no finished build in $WORK: run the build phase first (./$PROG --step build)"; return 0; fi
  fi
  if ! confirm "Install the snapshot (no service restart)?" y; then blocker "deploy declined"; return 0; fi
  run "$REPO/deploy/install.sh" "$b" "$HELPER_DIR" || blocker "deploy/install.sh failed (nothing was restarted)"
  if ! confirm "Switch the RDP service to '$MODE' now (restarts $GRD_UNIT)?" y; then
    warn "not switched. Later: $CTL $MODE"
    return 0
  fi
  local rc=0
  run "$CTL" "$MODE" || rc=$?
  [ "$DRY" = 1 ] && return 0
  ctl_explain "$rc"
  if [ "$rc" -ne 0 ]; then
    blocker "the encoder mode switch did not succeed (exit $rc). Recovery and details: $DOCS/rollback.md, $DOCS/troubleshooting.md"
  fi
}

# ------------------------------------------------------------------------------------------------
# Phase 6: optional GNOME Shell GPU rendering
DESKTOP_GPU=$REPO/guest/desktop-gpu/install-desktop-gpu.sh
run_desktop_gpu() {  # run_desktop_gpu [--uninstall]: guest/desktop-gpu/install-desktop-gpu.sh (non-interactive)
  show_cmd "$DESKTOP_GPU" "$@"
  if [ "$DRY" = 1 ]; then
    note "(dry-run: running its own --dry-run, which only prints)"
    "$DESKTOP_GPU" "$@" --dry-run 2>&1 | sed 's/^/      /'
    return 0
  fi
  "$DESKTOP_GPU" "$@"
}
phase_desktop_gpu() {
  phase "6/7 desktop-gpu (optional): GNOME Shell rendering on the GPU"
  if [ "$SKIP_DESKTOP" = 1 ]; then note "skipped (--skip-desktop-gpu)"; return 0; fi
  say "Lets GNOME Shell of the headless remote session (and the apps it starts) render with Mesa D3D12 on"
  say "the GPU. GALLIUM_DRIVER=d3d12 is set ONLY for org.gnome.Shell@.service, and only if a live probe"
  say "succeeds at each start (gpupv-shell-env); a crash-loop guard falls back to CPU rendering. The RDP"
  say "daemon is kept free of it (50-no-d3d12.conf; it crashes with D3D12). Console sessions are excluded."
  say "${C_Y}EXPERIMENTAL:${C_N} installed on the reference machine but not yet validated by a reboot there."
  say "Takes effect only after the next reboot (or restart of the desktop session). Undo:"
  say "  touch ~/.config/gpupv/disabled   (keeps files; reboot)   or   ./$PROG --uninstall"
  if [ ! -x "$DESKTOP_GPU" ]; then
    warn "guest/desktop-gpu/install-desktop-gpu.sh is missing in this checkout; skipping"
    return 0
  fi
  if ! have eglinfo && [ "$DRY" = 0 ]; then warn "eglinfo (mesa-utils) is missing; gpupv-shell-env needs it. Skipping."; return 0; fi
  if ! confirm "Install the GPU desktop rendering switch (active after the next reboot)?" n; then
    note "not installed. Re-run later with: ./$PROG --step desktop-gpu"
    return 0
  fi
  say "  Installs ~/.local/bin/gpupv-shell-env, ~/.local/bin/gpupv-rollback, the org.gnome.Shell@ drop-in"
  say "  50-gpupv.conf and the RDP drop-in 50-no-d3d12.conf, then systemctl --user daemon-reload. No restart."
  local rc=0
  run_desktop_gpu || rc=$?
  if [ "$rc" -ne 0 ]; then
    blocker "install-desktop-gpu.sh failed (exit $rc). Undo partial files: ~/.local/bin/gpupv-rollback"
    return 0
  fi
  [ "$DRY" = 1 ] || ok "installed; inactive until the next reboot. After it: cat \"\$XDG_RUNTIME_DIR/gpupv-shell.env\" ; journalctl --user -b | grep 'gpupv:'"
  return 0
}

# ------------------------------------------------------------------------------------------------
# Phase 7: summary
emergency_text() {
  cat <<EOF
  Emergency recovery over SSH (black screen / no RDP connection):
    ~/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444
    ~/.local/bin/gpupv-ctl software    # software x264, no GPU involved
    ~/.local/bin/gpupv-ctl rollback    # back to the original stock service (always safe)
  Last resort if gpupv-ctl itself is broken (plain systemd):
    rm ~/.config/systemd/user/$GRD_UNIT.d/60-gpupv.conf && systemctl --user daemon-reload && systemctl --user restart $GRD_UNIT
  Over SSH, if systemctl --user cannot reach the bus, prefix: XDG_RUNTIME_DIR=/run/user/\$(id -u)
  Never delete 50-no-d3d12.conf in that directory.
EOF
}
phase_summary() {
  phase "7/7 summary"
  if [ "$DRY" = 0 ] && [ -x "$CTL" ]; then
    "$CTL" status 2>&1 | sed 's/^/  /' || true
  elif [ "$DRY" = 1 ]; then
    note "(dry-run) a real run prints: $CTL status"
  fi
  say ""
  say "  Connect with any RDP client to <guest-ip>:3389 using the credentials of GNOME headless remote login."
  say "  Change the encoder any time: gpupv-ctl avc444 | avc420 | software | rollback ; logs: gpupv-ctl logs"
  say ""
  emergency_text
  say ""
  say "  Documentation: $DOCS/installation.md, $DOCS/troubleshooting.md, $DOCS/rollback.md,"
  say "                 $DOCS/compatibility.md, $DOCS/known-limitations.md"
  say "  Remove everything user-level: ./$PROG --uninstall"
  if [ -n "$LOG" ]; then say "  Log of this run: $LOG"; fi
  return 0
}

# ------------------------------------------------------------------------------------------------
# --uninstall
uninstall() {
  phase "uninstall: back to the stock RDP service, remove user-level files"
  say "Will do, in this order:"
  say "  1. gpupv-ctl rollback: remove the 60-gpupv.conf drop-in and restart the STOCK $GRD_UNIT"
  say "     (RDP clients reconnect after a few seconds)"
  say "  2. remove gpupv-auto-rollback.service, ~/.local/bin/gpupv-ctl, ~/.local/lib/gpupv (snapshots),"
  say "     ~/.config/gpupv (encoder config and kill switch), the build's data-dir link"
  say "  3. remove the GPU desktop switch: gpupv-shell-env, gpupv-rollback, org.gnome.Shell@ 50-gpupv.conf"
  say "  4. optionally the build directory $WORK"
  under_home "$LIB" && under_home "$CONF_DIR" && under_home "$UNIT_DIR" || die "unexpected paths outside \$HOME"
  if ! confirm "Uninstall now?" n; then say "nothing changed"; return 0; fi

  local dropin=$GRD_DROPIN_DIR/60-gpupv.conf
  if [ -f "$dropin" ]; then
    if [ -x "$CTL" ]; then
      local rc=0
      run "$CTL" rollback || rc=$?
      if [ "$rc" -ne 0 ]; then
        emergency_text
        die "gpupv-ctl rollback failed (exit $rc); nothing else was removed. Use the recovery commands above."
      fi
    else
      warn "gpupv-ctl missing but the drop-in exists: plain-systemd rollback"
      run rm -f "$dropin"
      run systemctl --user daemon-reload
      run systemctl --user restart "$GRD_UNIT"
    fi
  else
    ok "no gpupv drop-in: the stock service is configured"
  fi

  local m d seen=" "
  for m in "$LIB"/*/MANIFEST; do
    [ -f "$m" ] && [ ! -L "$(dirname "$m")" ] || continue
    d=$(sed -n 's/^grd_data_dir=//p' "$m" | tail -n 1)
    case $seen in *" $d "*) continue ;; esac
    seen="$seen$d "
    if [ -n "$d" ] && [ -L "$d" ]; then
      case $(readlink "$d") in */gpupv/current/share/gnome-remote-desktop) run rm -f "$d" ;; esac
    fi
  done
  local f
  f=$UNIT_DIR/gpupv-auto-rollback.service
  if [ -f "$f" ] && grep -q 'gpupv-ctl' "$f"; then run rm -f "$f"; fi
  [ -e "$CTL" ] && run rm -f "$CTL"
  if [ -d "$LIB" ]; then run chmod -R u+w "$LIB"; run rm -rf "$LIB"; fi
  [ -d "$CONF_DIR" ] && run rm -rf "$CONF_DIR"
  if [ -e "$SHELL_DROPIN_DIR/50-gpupv.conf" ] || [ -e "$BIN/gpupv-shell-env" ] || [ -e "$BIN/gpupv-rollback" ]; then
    if [ -x "$DESKTOP_GPU" ]; then
      # never removes 50-no-d3d12.conf (see below)
      run_desktop_gpu --uninstall || warn "install-desktop-gpu.sh --uninstall failed; remove the files listed in step 3 by hand"
    else
      for f in "$SHELL_DROPIN_DIR/50-gpupv.conf" "$BIN/gpupv-shell-env" "$BIN/gpupv-rollback"; do
        [ -e "$f" ] && run rm -f "$f"
      done
    fi
  fi
  run systemctl --user daemon-reload || true
  if [ -d "$WORK" ] && confirm "Also delete the build directory $WORK (sources and build output)?" n; then
    run rm -rf "$WORK"
  fi
  if [ "$DRY" = 1 ]; then note "(dry-run: nothing was removed)"; else ok "user-level files removed"; fi
  say ""
  say "Left in place on purpose (remove manually if you want, see $DOCS/rollback.md):"
  say "  - $GRD_DROPIN_DIR/50-no-d3d12.conf: keeps GALLIUM_DRIVER away from the RDP daemon;"
  say "    harmless without this project, and needed while a GPU-rendered desktop still runs (until reboot)."
  say "  - ~/.local/state/gpupv/ (history and setup logs)"
  say "  - packages installed with apt (build dependencies, mesa-utils)"
  say "  - root-level GPU-PV provisioning: /usr/lib/wsl, the dxgkrnl DKMS module,"
  say "    /etc/ld.so.conf.d/mirage-wsl.conf, /etc/modules-load.d/mirage.conf"
  say "  - the Hyper-V VM settings on the host (undo with host/Restore-GpuPvVm.ps1 and your backup file)"
  say "  - this repository checkout and your RDP credentials"
}

# ------------------------------------------------------------------------------------------------
if [ "$UNINSTALL" = 1 ]; then
  uninstall
else
  phase_check
  if [ ${#BLOCKERS[@]} -gt 0 ] && [ "$DRY" = 0 ]; then exit 1; fi
  want provision && phase_provision
  want verify && phase_verify
  want deps && phase_deps
  want build && phase_build
  want deploy && phase_deploy
  want desktop-gpu && phase_desktop_gpu
  want summary && phase_summary
fi

if [ "$DRY" = 1 ]; then
  say ""
  if [ ${#BLOCKERS[@]} -gt 0 ]; then
    say "${C_Y}Dry run finished. A real run would have stopped at:${C_N}"
    printf '  - %s\n' "${BLOCKERS[@]}"
  else
    say "${C_G}Dry run finished. No blockers found; nothing was changed.${C_N}"
  fi
  if [ ${#ATTENTION[@]} -gt 0 ]; then
    say "${C_Y}A real run would also ask these questions with the default answer NO (it stops there unless you say yes):${C_N}"
    printf '  - %s\n' "${ATTENTION[@]}"
  fi
fi
exit 0
