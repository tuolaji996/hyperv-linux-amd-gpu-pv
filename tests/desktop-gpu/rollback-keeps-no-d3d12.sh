#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (C) 2026 tuolaji996 and contributors
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# Regression test: removing the GPU desktop switch must never remove the unrelated
# gnome-remote-desktop-headless.service.d/50-no-d3d12.conf override.
#
# Runs entirely in a throw-away HOME with a stub systemctl on PATH; it never touches the real
# home directory, the user's systemd manager or any running service. No GPU needed (runs in CI).
# Exit 0 = all cases pass.
set -u
repo=$(cd "$(dirname "$0")/../.." && pwd)
src="$repo/guest/desktop-gpu"
work=$(mktemp -d "${TMPDIR:-/tmp}/gpupv-rollback-test.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM
fails=0 cases=0

mkdir -p "$work/stub"
printf '#!/bin/sh\necho "systemctl $*" >> "%s/systemctl.log"\nexit 0\n' "$work" > "$work/stub/systemctl"
chmod +x "$work/stub/systemctl"

# Prepare a fresh fake home with the switch and the unrelated override installed.
setup() {
  h="$work/home-$1"; rm -rf "$h"
  mkdir -p "$h/.config/systemd/user/org.gnome.Shell@.service.d" \
           "$h/.config/systemd/user/gnome-remote-desktop-headless.service.d" "$h/.local/bin" "$h/run"
  echo '[Service]' > "$h/.config/systemd/user/org.gnome.Shell@.service.d/50-gpupv.conf"
  echo '# sentinel' > "$h/.config/systemd/user/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf"
  echo '[Service]' > "$h/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf"
  cp "$src/gpupv-rollback" "$src/gpupv-shell-env" "$h/.local/bin/"
  echo
}

# check <name> <home>: the switch is gone, both remote desktop overrides are untouched.
check() {
  cases=$((cases + 1)); h=$2; d="$h/.config/systemd/user"
  if [ -e "$d/org.gnome.Shell@.service.d/50-gpupv.conf" ]; then
    echo "FAIL $1: 50-gpupv.conf (the switch) was not removed"; fails=$((fails + 1)); return
  fi
  if [ "$(cat "$d/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf" 2>/dev/null)" != "# sentinel" ]; then
    echo "FAIL $1: 50-no-d3d12.conf was removed or changed"; fails=$((fails + 1)); return
  fi
  if [ ! -e "$d/gnome-remote-desktop-headless.service.d/60-gpupv.conf" ]; then
    echo "FAIL $1: 60-gpupv.conf was removed"; fails=$((fails + 1)); return
  fi
  echo "ok   $1"
}

run_as() { # run_as <home> <command...>
  h=$1; shift
  env -i HOME="$h" XDG_RUNTIME_DIR="$h/run" PATH="$work/stub:/usr/bin:/bin" "$@" > "$work/out.log" 2>&1
}

setup a >/dev/null; run_as "$work/home-a" sh "$work/home-a/.local/bin/gpupv-rollback"
check "gpupv-rollback" "$work/home-a"

setup b >/dev/null; run_as "$work/home-b" sh "$work/home-b/.local/bin/gpupv-rollback" --all
check "gpupv-rollback --all (option must not exist / be ignored)" "$work/home-b"

setup c >/dev/null; run_as "$work/home-c" sh "$src/install-desktop-gpu.sh" --uninstall
check "install-desktop-gpu.sh --uninstall" "$work/home-c"

# --all is no longer accepted by the installer: must be rejected with exit 1 and change nothing.
setup d >/dev/null; cases=$((cases + 1))
if run_as "$work/home-d" sh "$src/install-desktop-gpu.sh" --uninstall --all; then
  echo "FAIL install-desktop-gpu.sh --uninstall --all: accepted (expected usage error)"; fails=$((fails + 1))
elif [ ! -e "$work/home-d/.config/systemd/user/gnome-remote-desktop-headless.service.d/50-no-d3d12.conf" ]; then
  echo "FAIL install-desktop-gpu.sh --uninstall --all: removed 50-no-d3d12.conf"; fails=$((fails + 1))
else
  echo "ok   install-desktop-gpu.sh --uninstall --all is rejected"
fi

# Static guard: no shipped script may contain a command that deletes the override.
cases=$((cases + 1))
if find "$src" "$repo/setup.sh" -type f -exec grep -nHE '(rm|unlink)[^#]*50-no-d3d12' {} + > "$work/grep.log" 2>&1 \
   && [ -s "$work/grep.log" ]; then
  echo "FAIL a shipped script deletes 50-no-d3d12.conf:"; cat "$work/grep.log"; fails=$((fails + 1))
else
  echo "ok   no shipped script deletes 50-no-d3d12.conf"
fi

echo "$((cases - fails))/$cases passed"
[ "$fails" -eq 0 ]
