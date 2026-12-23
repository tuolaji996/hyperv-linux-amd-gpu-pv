#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Sourced by tests/run.sh. The research harnesses generate shell scripts from paths,
# so this entry point validates paths before forwarding them.
# shellcheck disable=SC2154
gpu_environment() {
  local path binary tool service
  if [[ ! -c /dev/dxg ]]; then echo 'GPU-PV device /dev/dxg is absent'; return 77; fi
  gpu_user=${RDP_TEST_USER:-gputest}
  gpu_port=${GPUPV_TEST_PORT:-3391}
  # shellcheck source=tests/lib/test-env.sh
  (source "$repo/tests/lib/test-env.sh") || return
  export GPUPV_GRD_BIN=${GPUPV_GRD_BIN:-$GPUPV_WORK/build/grd-next/src/gnome-remote-desktop-daemon}
  export GPUPV_HELPER_WRAPPER=${GPUPV_HELPER_WRAPPER:-$GPUPV_WORK/helper-next/helper-bwrap.sh}
  export GPUPV_FREERDP_BIN=${GPUPV_FREERDP_BIN:-$GPUPV_WORK/prefix-freerdp/bin/sdl-freerdp}
  export GPUPV_FREERDP_LIB=${GPUPV_FREERDP_LIB:-$GPUPV_WORK/prefix-freerdp/lib}
  export GPUPV_CHROME=${GPUPV_CHROME:-/opt/google/chrome/chrome}
  export PIPEWIRE_RUNTIME_DIR=${PIPEWIRE_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$UID}}
  final=$repo/benchmarks/final/scripts
  for path in "$repo" "$scratch" "$GPUPV_WORK" "$GRD_TEST_DATA_DIR" "$RDP_TEST_PASSWORD_FILE" \
      "$GPUPV_GRD_BIN" "$GPUPV_HELPER_WRAPPER" "$GPUPV_FREERDP_BIN" "$GPUPV_FREERDP_LIB" "$GPUPV_CHROME"; do
    if [[ $path != /* || $path =~ [^${gpu_path_chars}] ]]; then
      printf 'GPU harness requires an absolute path with simple characters, got %s\n' "$path" >&2
      return 1
    fi
  done
  if [[ ! $gpu_user =~ ^[a-zA-Z0-9_.-]+$ ]]; then echo 'Invalid RDP_TEST_USER'; return 1; fi
  for binary in "$GPUPV_GRD_BIN" "$GPUPV_HELPER_WRAPPER" "$GPUPV_FREERDP_BIN" "$GPUPV_CHROME"; do
    if [[ ! -x $binary ]]; then printf 'Missing executable %s\n' "$binary"; return 1; fi
  done
  for tool in gnome-shell dbus-run-session gst-launch-1.0 gst-inspect-1.0 ss flock gsettings systemd-run openssl findmnt fusermount3; do
    if ! command -v "$tool" >/dev/null; then printf 'Missing tool %s\n' "$tool"; return 1; fi
  done
  python3 -c 'import gi, numpy; from PIL import Image' || return 1
  gst-inspect-1.0 pipewiresrc >/dev/null || return 1
  exec {gpu_lock}>"$GPUPV_WORK/regression.lock" || return 1
  flock -n "$gpu_lock" || { echo 'An isolated regression suite is already running'; return 1; }
  if [[ -e $GPUPV_WORK/BENCH_RUNNING ]]; then echo 'A research benchmark owns BENCH_RUNNING'; return 1; fi

  BENCH_OUT=$(mktemp -d "$GPUPV_WORK/results/regression.XXXXXX") || return 1
  export BENCH_OUT
  export GPUPV_TEST_RUNTIME_DIR=$scratch/runtime
  mkdir -p "$GPUPV_TEST_RUNTIME_DIR" "$scratch/config" "$scratch/cache" "$scratch/data" || return 1
  # Use a private bus with just the services used by the harness. In particular,
  # document and desktop portals would start FUSE mounts outside the measured workload.
  mkdir -p "$scratch/dbus-services" || return 1
  for service in org.a11y.Bus org.freedesktop.impl.portal.PermissionStore \
      org.gnome.Shell.CalendarServer org.gnome.Shell.Screencast; do
    if [[ -f /usr/share/dbus-1/services/$service.service ]]; then
      ln -s "/usr/share/dbus-1/services/$service.service" "$scratch/dbus-services/" || return 1
    fi
  done
  cat > "$scratch/session.conf" <<DBUS || return 1
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <keep_umask/>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <servicedir>$scratch/dbus-services</servicedir>
  <policy context="default">
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
    <allow own="*"/>
  </policy>
</busconfig>
DBUS
  # GNOME settings are private. The isolated daemon reads its test credentials from GRD_TEST_DATA_DIR.
  openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=gpupv-test -days 1 \
    -keyout "$scratch/test.key" -out "$scratch/test.crt" > "$scratch/openssl.log" 2>&1 || return 1
  test_setting headless negotiate-port false || return 1
  test_setting headless enable true || return 1
  test_setting common tls-cert "$scratch/test.crt" || return 1
  test_setting common tls-key "$scratch/test.key" || return 1
  printf 'Run output: %s\n' "$BENCH_OUT"
}

test_setting() {
  local schema=org.gnome.desktop.remote-desktop.rdp
  if [[ $1 == headless ]]; then schema+=.headless; fi
  XDG_CONFIG_HOME=$scratch/config GSETTINGS_BACKEND=keyfile gsettings set "$schema" "$2" "$3"
}

gpu_exec() {
  local rc=0 mountpoint
  "$final/svc-run.sh" env \
    GPUPV_WORK="$GPUPV_WORK" GRD_TEST_DATA_DIR="$GRD_TEST_DATA_DIR" \
    RDP_TEST_PASSWORD_FILE="$RDP_TEST_PASSWORD_FILE" RDP_TEST_USER="$gpu_user" \
    GPUPV_TEST_PORT="$gpu_port" BENCH_OUT="$BENCH_OUT" \
    GPUPV_TEST_RUNTIME_DIR="$GPUPV_TEST_RUNTIME_DIR" PIPEWIRE_RUNTIME_DIR="$PIPEWIRE_RUNTIME_DIR" \
    GPUPV_DBUS_CONFIG="$scratch/session.conf" \
    GPUPV_GRD_BIN="$GPUPV_GRD_BIN" GPUPV_HELPER_WRAPPER="$GPUPV_HELPER_WRAPPER" \
    GPUPV_FREERDP_BIN="$GPUPV_FREERDP_BIN" GPUPV_FREERDP_LIB="$GPUPV_FREERDP_LIB" GPUPV_CHROME="$GPUPV_CHROME" \
    PYTHONPATH="${PYTHONPATH:-}" XDG_CONFIG_HOME="$scratch/config" XDG_CACHE_HOME="$scratch/cache" \
    XDG_DATA_HOME="$scratch/data" GSETTINGS_BACKEND=keyfile GIO_USE_VFS=local \
    GRD_ENV= SERVER_G='-u GALLIUM_DRIVER' "$@" || rc=$?
  for mountpoint in "$GPUPV_TEST_RUNTIME_DIR"/{doc,gvfs}; do
    if findmnt -n --mountpoint "$mountpoint" >/dev/null; then fusermount3 -uz -- "$mountpoint" || return 1; fi
  done
  return "$rc"
}

gpu_pixel() {
  local label=$1 mode=$2 resolution=$3 motion=${4:-6}
  shift 4
  local envs=()
  case $mode in
    sw) envs+=(HELPER=none) ;;
    hw420) envs+=(GRD_ENV=GRD_AVC_HW_AVC420=1) ;;
    rfx) envs+=(HELPER=none GRD_BIN=/usr/libexec/gnome-remote-desktop-daemon GFX=/gfx) ;;
  esac
  gpu_exec "${envs[@]}" RES="$resolution" MOTION="$motion" "$@" "$final/fpix.sh" "$label" || return
  python3 "$repo/tests/lib/check-results.py" "$BENCH_OUT/runs/$label" "$mode" "$label"
}

gpu_soak() {
  local label=$1 cycles=$2
  gpu_exec CYCLES="$cycles" "$final/soak.sh" "$label" || return
  python3 "$repo/tests/lib/check-results.py" "$BENCH_OUT/runs/$label" hw444 soak "$cycles"
}

run_gpu() {
  gpu_path_chars='a-zA-Z0-9_/.-'
  run gpu-environment gpu_environment
  [[ ${results[-1]} == PASS ]] || return 0
  gpu_ready=1
  local mode resolution
  for resolution in 1920x1080 2560x1440; do
    for mode in sw hw420 hw444; do
      run "pixel-$mode-$resolution" gpu_pixel "pixel-$mode-$resolution" "$mode" "$resolution" 6
    done
  done
  run fault-kill gpu_pixel fault-kill hw444 1920x1080 22 FAULTS=3:KILL
  run fault-stop gpu_pixel fault-stop hw444 1920x1080 22 FAULTS=3:STOP
  run recycle gpu_pixel recycle hw444 1920x1080 27 GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=300
  run soak-10m gpu_soak soak-10m 2
}

gpu_benchmark() {
  local label=$1 mode=$2 resolution=$3
  shift 3
  local envs=()
  case $mode in
    sw) envs+=(HELPER=none) ;;
    hw420) envs+=(GRD_ENV=GRD_AVC_HW_AVC420=1) ;;
    rfx) envs+=(HELPER=none GRD_BIN=/usr/libexec/gnome-remote-desktop-daemon GFX=/gfx) ;;
  esac
  gpu_exec "${envs[@]}" RES="$resolution" DUR=50 "$@" \
    dbus-run-session --config-file="$scratch/session.conf" -- "$final/bench.sh" "$label" || return
  python3 "$repo/tests/lib/check-results.py" "$BENCH_OUT/runs/$label" "$mode" throughput
}

full_benchmarks() {
  local repetition resolution mode label
  for repetition in 1 2 3; do
    for resolution in 1920x1080 2560x1440; do
      for mode in rfx sw hw420 hw444; do
        label="throughput-$mode-$resolution-$repetition"
        run "$label" gpu_benchmark "$label" "$mode" "$resolution"
        sleep 3
      done
    done
  done
  for repetition in 1 2 3; do
    for mode in hw420 hw444; do
      sleep 22
      label="interleaved-$mode-$repetition"
      run "$label" gpu_benchmark "$label" "$mode" 1920x1080
    done
    label="gpu-desktop-$repetition"
    run "$label" gpu_benchmark "$label" hw444 1920x1080 SERVER_G=GALLIUM_DRIVER=d3d12
  done
  for resolution in 1920x1080 2560x1440; do
    run "pixel-rfx-$resolution" gpu_pixel "pixel-rfx-$resolution" rfx "$resolution" 6
  done
  run soak-30m gpu_soak soak-30m 6
}

full_model() {
  local model_dir=$repo/encoder/helper/tests/model
  "$model_dir/build.sh" "$scratch/full-drive" &&
    MODEL_DRIVER=$scratch/full-drive "$model_dir/run_model.sh" 200000 7
}

full_standalone() (
  # The published standalone workloads used generated device-independent NV12
  # pairs. The source PNGs and raw pairs were not committed.
  local fixtures=${GPUPV_HELPER_FIXTURES:-}
  if [[ -z $fixtures || ! -r $fixtures/pairs_1080.bin || ! -r $fixtures/pairs_1440.bin ]]; then
    echo 'Set GPUPV_HELPER_FIXTURES to the directory with pairs_1080.bin and pairs_1440.bin'
    return 77
  fi
  local driver=$repo/encoder/helper/tests/helper_test.py plan=$scratch/standalone.plan
  local tool=$repo/encoder/helper/tools/mkplan.py resolution pictures scheme pair_file output
  for resolution in 1920x1088 2560x1440; do
    pair_file=$fixtures/pairs_1080.bin
    if [[ $resolution == 2560x1440 ]]; then pair_file=$fixtures/pairs_1440.bin; fi
    for scheme in 0 2; do
      pictures=2
      if [[ $scheme == 0 ]]; then pictures=1; fi
      python3 "$tool" fixed 1 2400 0 > "$plan" || return
      output=$BENCH_OUT/helper-${resolution}-${scheme}.txt
      timeout 180 python3 "$driver" "$resolution" "$pair_file" "$plan" \
        --helper "$GPUPV_HELPER_WRAPPER" --scheme "$scheme" --pictures "$pictures" --pace 60 > "$output" 2>&1 || return
      grep -F 'pictures=2400 hangs=0 errors=0' "$output" || return
    done
  done
  for scheme in 2 0; do
    pictures=2
    if [[ $scheme == 2 ]]; then
      python3 "$tool" mixed 100000 21 > "$plan" || return
    else
      pictures=1
      python3 "$tool" fixed 1 30000 0 > "$plan" || return
    fi
    output=$BENCH_OUT/helper-stability-${scheme}.txt
    timeout 3600 python3 "$driver" 1920x1088 "$fixtures/pairs_1080.bin" "$plan" \
      --helper "$GPUPV_HELPER_WRAPPER" --scheme "$scheme" --pictures "$pictures" \
      --restart-every 25000 > "$output" 2>&1 || return
    grep -F "pictures=$(wc -l < "$plan") hangs=0 errors=0" "$output" || return
  done
)

full_historical_evidence() {
  echo 'The original older-driver stress driver and builds are absent from the repository.'
  echo 'Live-client sessions and production rollback evidence require operator-led validation.'
  return 77
}

run_full() {
  run_ci
  run long-reference-model full_model
  run_gpu
  if [[ ${gpu_ready:-0} == 1 ]]; then
    full_benchmarks
    run standalone-hardware full_standalone
  fi
  run historical-evidence full_historical_evidence
}
