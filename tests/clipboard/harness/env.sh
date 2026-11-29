# SPDX-License-Identifier: GPL-2.0-or-later
# Environment of the isolated test grd instance (sourced). Never used for the live service.
# CLIP_TEST_ROOT: work directory of the clipboard rig (see ../README in tests/README.md).
: "${CLIP_TEST_ROOT:?set CLIP_TEST_ROOT (clipboard rig work directory)}"
export XDG_DATA_HOME=$CLIP_TEST_ROOT/grd-test-data
export XDG_CONFIG_HOME=$CLIP_TEST_ROOT/config
export GSETTINGS_BACKEND=keyfile
