#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# regions.sh WxH: element boxes of testpage.html at this viewport size (headless Chrome, CPU raster),
# written to regions_WxH.json for compare.py. Layout is deterministic for a given size and font set.
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
P=$(cd "$(dirname "$0")" && pwd); R=$1; T=$(mktemp -d)
timeout 60 /opt/google/chrome/chrome --headless --disable-gpu --user-data-dir=$T --hide-scrollbars \
  --window-size=${R/x/,} --dump-dom "file://$TESTS_DIR/pix/testpage.html?rects=1" 2>/dev/null \
  | grep -o 'data-rects="[^"]*"' | sed -e 's/^data-rects="//' -e 's/"$//' -e 's/&quot;/"/g' > $P/regions_$R.json
rm -rf $T; cat $P/regions_$R.json; echo
