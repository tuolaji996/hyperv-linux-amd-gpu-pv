#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
# Builds the GPU-free decoder-model driver: vaenc-core.c linked against the fake libva (vastub.c).
# No build script existed for this tool in the original work tree; this command was reconstructed
# from the sources (drive.c + vastub.c + ../../vaenc-core.c). SYSROOT as in ../../build.sh.
# Optional first argument: absolute path of the compiled driver.
set -e
cd "$(dirname "$0")"
gcc -O2 -g -Wall -Wno-unused-function -Wno-sign-compare ${SYSROOT:+-I"$SYSROOT/usr/include"} \
  -o "${1:-drive}" drive.c vastub.c ../../vaenc-core.c
echo built
