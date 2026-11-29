#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
cd "$(dirname "$0")"
for sc in 2 1 0 3; do ./run_long.sh $sc 70000 11 1080; done
for sc in 2 1 0; do ./run_long.sh $sc 20000 12 1440; done
