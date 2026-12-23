#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""table.py <label>... : markdown rows (codec, PSNR Y/Cb/Cr per region and shot time) from pixtest summaries."""
import os, re, sys
regions = ['whole screen', 'coloured text swatches', '1-px chroma patterns', 'terminal text', 'code (syntax colours)']
short = {'whole screen': 'screen', 'coloured text swatches': 'col. text', '1-px chroma patterns': '1-px pattern',
         'terminal text': 'terminal', 'code (syntax colours)': 'code'}
for L in sys.argv[1:]:
    s = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out', f'{L}.summary'), errors='ignore').read()
    codecs = ' '.join('%s×%s' % (n, c.replace('RDPGFX_CODECID_', '')) for n, c in re.findall(r'(\d+) Got GFX (RDPGFX_CODECID_\w+)', s))
    shots = re.split(r'-- ([\d.]+)s after motion stopped', s)[1:]
    for t, body in zip(shots[::2], shots[1::2]):
        al = re.search(r'alignment: best offset (\(.*?\))', body)
        cells = []
        for r in regions:
            m = re.search(re.escape(r) + r'\s+PSNR\s+Y=\s*([\d.]+)\s+Cb=\s*([\d.]+)\s+Cr=\s*([\d.]+)', body)
            cells.append('%s / %s / %s' % m.groups() if m else 'n/a')
        print('| %s | %s | %s s | %s | %s |' % (L, codecs, t, al.group(1) if al else '?', ' | '.join(cells)))
