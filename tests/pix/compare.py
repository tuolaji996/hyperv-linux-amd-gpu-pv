#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""compare.py <source.png> <decoded.png> [crop-out-prefix]
Pixel comparison of what the client displays against the source desktop.
Reports PSNR for luma (Y) and both chroma planes (Cb, Cr), the share of pixels whose chroma is off by more
than 16 levels, and the same numbers for the 1-px chroma pattern area and the coloured-text area."""
import math, sys
from PIL import Image, ImageChops, ImageStat

src = Image.open(sys.argv[1]).convert('RGB')
dec = Image.open(sys.argv[2]).convert('RGB')
if src.size != dec.size:
    print('SIZE MISMATCH', src.size, dec.size); sys.exit(1)
W, H = src.size

def psnr(a, b):
    d = ImageChops.difference(a, b)
    h = d.histogram()
    n = a.size[0] * a.size[1]
    se = sum(c * (i * i) for i, c in enumerate(h))
    m = se / n
    return 99.0 if m == 0 else 10 * math.log10(255 * 255 / m)

def stats(box, label):
    a = src.crop(box).convert('YCbCr'); b = dec.crop(box).convert('YCbCr')
    ay, acb, acr = a.split(); by, bcb, bcr = b.split()
    n = a.size[0] * a.size[1]
    dcb = ImageChops.difference(acb, bcb); dcr = ImageChops.difference(acr, bcr)
    worst = ImageChops.lighter(dcb, dcr)
    hist = worst.histogram()
    bad = sum(hist[17:]) / n * 100
    mx = max(i for i, c in enumerate(hist) if c)
    print(f'{label:26s} PSNR  Y={psnr(ay, by):5.1f}  Cb={psnr(acb, bcb):5.1f}  Cr={psnr(acr, bcr):5.1f} dB   '
          f'chroma_off_by>16: {bad:6.2f}%   max_chroma_err={mx}')

import json, os
# Element boxes measured with regions.sh (headless Chrome at the same viewport size). The former fixed
# fractions of the screen height missed the pattern block entirely at 1920x1080.
rp = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'regions_%dx%d.json' % (W, H))
R = json.load(open(rp))
def inset(b, d=2): return (b[0] + d, b[1] + d, b[2] - d, b[3] - d)
# Harness self-check: the decoded screenshot must be aligned 1:1 with the source
def luma_psnr_at(dx, dy):
    a = src.convert('L').crop((20 + dx, 20 + dy, W - 20 + dx, H - 20 + dy)); b = dec.convert('L').crop((20, 20, W - 20, H - 20))
    return psnr(a, b)
off = {(dx, dy): luma_psnr_at(dx, dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)}
best = max(off, key=off.get)
print('alignment: best offset %s (Y PSNR %.1f dB, next best %.1f dB)%s' % (best, off[best], sorted(off.values())[-2],
      '' if best == (0, 0) else '   *** MISALIGNED ***'))
stats((0, 0, W, H), 'whole screen')
stats(inset(R['swatches']), 'coloured text swatches')
stats(inset(R['gradients']), 'gradients')
stats(inset(R['pattern']), '1-px chroma patterns')
stats(inset(R['terminal']), 'terminal text')
stats(inset(R['code']), 'code (syntax colours)')
if len(sys.argv) > 3:
    for key, tag in (('swatches', 'text'), ('pattern', 'pattern')):
        x, y = R[key][0], R[key][1]
        box = (x, y, x + 420, y + 150)
        for im, which in ((src, 'src'), (dec, 'dec')):
            im.crop(box).resize((1260, 450), Image.NEAREST).save(f'{sys.argv[3]}-{tag}-{which}.png')
