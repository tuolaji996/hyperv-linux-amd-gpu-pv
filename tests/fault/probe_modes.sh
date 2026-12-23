#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
gnome-shell --headless --virtual-monitor 1920x1080 --wayland-display wayland-fprobe --no-x11 > /dev/null 2>&1 &
SP=$!
sleep 6
gdctl set --logical-monitor --primary --monitor Meta-0 --transform 90 2>&1 | head; gdctl show 2>&1 | grep -iE 'transform|position|Meta' | head
gdctl set --logical-monitor --primary --monitor Meta-0 --scale 2 2>&1 | head; gdctl show 2>&1 | grep -iE 'transform|scale' | head
kill $SP; wait 2>/dev/null
