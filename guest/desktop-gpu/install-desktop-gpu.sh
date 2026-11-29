#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# User-level installer for the GPU desktop switch (no sudo, never run as root). Copies four files
# into your home directory and runs `systemctl --user daemon-reload`. It restarts nothing; the
# switch takes effect at the next start of the headless GNOME session (normally the next reboot).
#
# Status: the same files are installed on the reference machine but NOT yet activated or validated
# by a reboot there. This installer itself has not been run on the reference machine (the files
# there were installed by hand).
#
# Interface (non-interactive):
#   install-desktop-gpu.sh [--dry-run]               install / update (idempotent)
#   install-desktop-gpu.sh --uninstall [--all] [--dry-run]
#                                                    remove the switch (same as gpupv-rollback);
#                                                    --all also removes 50-no-d3d12.conf
#   Exit codes: 0 ok, 1 usage error or run as root, 2 a file operation or daemon-reload failed.
#   Last line of output: "RESULT desktop-gpu <installed|uninstalled|dry-run> ok" on success.
set -u
src=$(dirname "$(readlink -f "$0")")
dry= action=install all=
for a in "$@"; do
  case $a in
    --dry-run) dry=echo ;;
    --uninstall) action=uninstall ;;
    --all) all=--all ;;
    -h|--help) sed -n '5,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install-desktop-gpu.sh: unknown argument: $a" >&2; exit 1 ;;
  esac
done
[ "$(id -u)" -ne 0 ] || { echo "install-desktop-gpu.sh: run as your normal user, not root" >&2; exit 1; }

unit_dir="$HOME/.config/systemd/user"
run() { $dry "$@" || { echo "install-desktop-gpu.sh: failed: $*" >&2; exit 2; }; }

if [ "$action" = uninstall ]; then
  run rm -f "$unit_dir/org.gnome.Shell@.service.d/50-gpupv.conf"
  [ -n "$dry" ] || rmdir "$unit_dir/org.gnome.Shell@.service.d" 2>/dev/null
  if [ -n "$all" ]; then
    run rm -f "$unit_dir/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf"
    [ -n "$dry" ] || rmdir "$unit_dir/gnome-remote-desktop-headless.service.d" 2>/dev/null
  fi
  run rm -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gpupv-shell.env"
  run rm -f "$HOME/.local/bin/gpupv-shell-env" "$HOME/.local/bin/gpupv-rollback"
  run systemctl --user daemon-reload
  echo "GPU desktop switch removed. Reboot to return to CPU rendering."
  if [ -n "$dry" ]; then echo "RESULT desktop-gpu dry-run ok"; else echo "RESULT desktop-gpu uninstalled ok"; fi
  exit 0
fi

[ -e /dev/dxg ] || echo "install-desktop-gpu.sh: WARNING: /dev/dxg missing; gpupv-shell-env will choose CPU rendering until GPU-PV works" >&2
run install -D -m 0755 "$src/gpupv-shell-env" "$HOME/.local/bin/gpupv-shell-env"
run install -D -m 0755 "$src/gpupv-rollback"  "$HOME/.local/bin/gpupv-rollback"
run install -D -m 0644 "$src/systemd/org.gnome.Shell@.service.d/50-gpupv.conf" \
  "$unit_dir/org.gnome.Shell@.service.d/50-gpupv.conf"
run install -D -m 0644 "$src/systemd/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf" \
  "$unit_dir/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf"
run systemctl --user daemon-reload

echo "Installed. Nothing was restarted. Takes effect at the next desktop session start (reboot)."
echo "After the reboot, connect over RDP (do not log in on the VM console) and check:"
echo "  cat \"\$XDG_RUNTIME_DIR/gpupv-shell.env\"      # GALLIUM_DRIVER=d3d12, or empty = CPU rendering"
echo "  journalctl --user -b | grep 'gpupv:'          # reason for the decision"
echo "Disable without removing: mkdir -p ~/.config/gpupv && touch ~/.config/gpupv/disabled (then reboot)"
echo "Remove: ~/.local/bin/gpupv-rollback (then reboot)"
if [ -n "$dry" ]; then echo "RESULT desktop-gpu dry-run ok"; else echo "RESULT desktop-gpu installed ok"; fi
