#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
set -uo pipefail
repo=$(realpath "$(dirname "$0")/..")
tier=${1:-}
case $tier in
  ci|gpu|full) shift ;;
  *) echo "Usage: tests/run.sh {ci|gpu|full} [--allow-skip CHECK ...]" >&2; exit 2 ;;
esac
allowed=()
while (( $# )); do
  if [[ $1 != --allow-skip || -z ${2:-} ]]; then
    echo "Expected --allow-skip CHECK" >&2
    exit 2
  fi
  allowed+=("$2")
  shift 2
done

umask 077
scratch=$(mktemp -d) || exit 1
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
checks=() results=() durations=()
failures=0

run() {
  local name=$1 status skip rc=0 start=$SECONDS
  shift
  printf '\n--- %s ---\n' "$name"
  "$@" || rc=$?
  case $rc in
    0) status=PASS ;;
    77)
      status='SKIP (required)'
      for skip in "${allowed[@]}"; do
        if [[ $skip == "$name" ]]; then status=SKIP; break; fi
      done
      ;;
    *) status="FAIL ($rc)" ;;
  esac
  case $status in PASS|SKIP) ;; *) failures=$((failures + 1));; esac
  checks+=("$name")
  results+=("$status")
  durations+=("$((SECONDS - start))s")
}

clipboard() {
  local -a winpr cairo
  local winpr_flags cairo_flags
  winpr_flags=$(pkg-config --cflags --libs winpr3) || return
  cairo_flags=$(pkg-config --cflags --libs cairo glib-2.0) || return
  read -r -a winpr <<< "$winpr_flags"
  read -r -a cairo <<< "$cairo_flags"
  local unit=$repo/tests/clipboard/unit
  gcc -O2 "$unit/wconv.c" "${winpr[@]}" -o "$scratch/wconv" || return
  gcc -O2 "$unit/extract.c" "${cairo[@]}" -o "$scratch/extract" || return
  /usr/bin/python3 -I "$unit/conv_tests.py" "$scratch/wconv" "$scratch/extract"
}

model() {
  local model=$repo/encoder/helper/tests/model
  "$model/build.sh" "$scratch/drive" &&
    MODEL_DRIVER=$scratch/drive "$model/run_model.sh" 12000 1 2 3
}

run_ci() {
  run desktop-rollback sh "$repo/tests/desktop-gpu/rollback-keeps-no-d3d12.sh"
  run deployment-guard bash "$repo/deploy/tests/guard-selftest.sh" "$scratch/deploy-guard"
  run rdp-guard bash "$repo/tests/lib/guard-selftest.sh" "$scratch/rdp-guard"
  run clipboard-converters clipboard
  run encoder-model model
  run deployment-mocks timeout 25 dbus-run-session -- "$repo/deploy/tests/mock-probe.sh" "$scratch/mock"
}

cd "$repo" || exit 1
case $tier in
  ci) run_ci ;;
  gpu|full)
    # shellcheck source=tests/lib/gpu-suite.sh
    source "$repo/tests/lib/gpu-suite.sh"
    if [[ $tier == full ]]; then run_full; else run_gpu; fi
    ;;

esac

printf '\n%-28s %-18s %s\n' 'Check' 'Result' 'Time'
for index in "${!checks[@]}"; do
  printf '%-28s %-18s %s\n' "${checks[index]}" "${results[index]}" "${durations[index]}"
done
(( failures == 0 ))
