# SPDX-License-Identifier: GPL-2.0-or-later
# source list used by all T1 runs (order = plan source index)
P=${TESTPAGE_1080:-../data/testpage_1920x1080.png}
SRCS="--src png:$P:static@1 --src png:$P:scroll:3@60 --src png:$P:box:8@60"
