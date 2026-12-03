#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
case ${1:-} in
  --wayland)
    [ "$#" -eq 1 ] || exit 2
    exec wl-paste --list-types
    ;;
  --rdp-log)
    [ "$#" -eq 2 ] || exit 2
    formats=$(sed -n -e '/^SFORMATLIST /p' \
      -e 's/.*\[RDP\.CLIPRDR\] \(Client advertised .*\)/\1/p' -- "$2")
    if [ -z "$formats" ]; then
      echo 'No clipboard format advertisements found in the supplied test log' >&2
      exit 1
    fi
    printf '%s\n' "$formats"
    ;;
  *)
    echo 'Usage: list-formats.sh --wayland | --rdp-log FILE' >&2
    exit 2
    ;;
esac
