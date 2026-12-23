#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""align.py <src.png> <dec.png> <out.png>: the client shows the (smaller) remote desktop in a window somewhere on its
monitor. Finds the offset where dec matches src best (luma, exhaustive over the window bounding box) and writes the
matching crop of dec, same size as src, for compare.py."""
import sys
from PIL import Image, ImageChops, ImageStat
src = Image.open(sys.argv[1]).convert('RGB'); dec = Image.open(sys.argv[2]).convert('RGB')
W, H = src.size; DW, DH = dec.size
if (W, H) == (DW, DH): dec.save(sys.argv[3]); print('same size'); sys.exit()
sl = src.convert('L'); dl = dec.convert('L')
# coarse: whole src vs. candidate window, both downscaled 4x, every 4 px (a small central patch matched repetitive
# terminal text at a wrong offset); then exact on full resolution around the best candidate
ss = sl.resize((W // 4, H // 4))
def cerr(ox, oy):
    return sum(ImageStat.Stat(ImageChops.difference(dl.crop((ox, oy, ox + W, oy + H)).resize((W // 4, H // 4)), ss)).sum)
best = min(((cerr(ox, oy), ox, oy) for ox in range(0, DW - W + 1, 4) for oy in range(0, DH - H + 1, 4)))
_, bx, by = best
def ferr(ox, oy):
    return sum(ImageStat.Stat(ImageChops.difference(dl.crop((ox, oy, ox + W, oy + H)), sl)).sum)
best = min(((ferr(ox, oy), ox, oy) for ox in range(max(0, bx - 4), min(DW - W, bx + 4) + 1) for oy in range(max(0, by - 4), min(DH - H, by + 4) + 1)))
_, bx, by = best
dec.crop((bx, by, bx + W, by + H)).save(sys.argv[3]); print('window content at offset (%d, %d)' % (bx, by))
