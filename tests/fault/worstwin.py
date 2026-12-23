#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""worstwin.py <src.png> <dec.png> [crop prefix]: chroma PSNR of the WORST 260x120 window (size of the moving box of
testpage.html, 20-px grid). The static regions in compare.py never change, so a stale or 4:2:0-only patch where the
box was last (revealed content, restored by the final auxiliary-only 'frame upgrade') would hardly move the
region PSNRs. Prints window position, Y/Cb/Cr PSNR of that window and writes 3x crops of it (src/dec)."""
import math, sys
from PIL import Image, ImageChops
src = Image.open(sys.argv[1]).convert('RGB'); dec = Image.open(sys.argv[2]).convert('RGB')
W, H = src.size; G = 20; BW, BH = 13, 6
a = src.convert('YCbCr').split(); b = dec.convert('YCbCr').split()
def blocks(ch):
    d = ImageChops.difference(a[ch], b[ch])
    sq = d.point([min(255, i * i // 64) for i in range(256)])  # coarse squared error, only for ranking
    return sq.resize((W // G, H // G), Image.BOX)
bc = [blocks(1), blocks(2)]
gw, gh = W // G, H // G
px = [list(x.get_flattened_data() if hasattr(x, "get_flattened_data") else x.getdata()) for x in bc]
best = None
for y in range(gh - BH + 1):
    for x in range(gw - BW + 1):
        s = 0
        for ch in (0, 1):
            p = px[ch]
            for yy in range(y, y + BH): s += sum(p[yy * gw + x: yy * gw + x + BW])
        if best is None or s > best[0]: best = (s, x * G, y * G)
_, x0, y0 = best
box = (x0, y0, x0 + BW * G, y0 + BH * G)
def psnr(ch):
    d = ImageChops.difference(a[ch].crop(box), b[ch].crop(box)); h = d.histogram(); n = (box[2] - box[0]) * (box[3] - box[1])
    m = sum(c * i * i for i, c in enumerate(h)) / n
    return 99.0 if m == 0 else 10 * math.log10(255 * 255 / m)
print('worst 260x120 window at (%d,%d): PSNR Y=%.1f Cb=%.1f Cr=%.1f dB' % (x0, y0, psnr(0), psnr(1), psnr(2)))
if len(sys.argv) > 3:
    for im, w in ((src, 'src'), (dec, 'dec')):
        im.crop(box).resize((780, 360), Image.NEAREST).save('%s-worst-%s.png' % (sys.argv[3], w))
