#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Test plans for vaenc-seq / vaenc-check (see plan.h). Sources: 0 = static, 1 = scroll, 2 = box (as given
by the caller's --src order).
  mkplan.py fixed SRC N_FRAMES AUX_EVERY [--idr-at i,j]      aux view after the main view of every AUX_EVERY-th frame
  mkplan.py mixed N_PICTURES SEED [--idr-prob P]             random segments (see below)
Mixed: segments of main-only stretches, dual frames, aux-only stretches, random per-frame mixes, source switches,
forced IDRs on main and aux pictures."""
import random, sys
args = sys.argv[1:]
idr_at = set()
if '--idr-at' in args:
    k = args.index('--idr-at'); idr_at = {int(x) for x in args[k + 1].split(',') if x}; del args[k:k + 2]
idr_prob = 0.001
if '--idr-prob' in args:
    k = args.index('--idr-prob'); idr_prob = float(args[k + 1]); del args[k:k + 2]
out = []
def emit(src, frame, view, idr=0):
    n = len(out)
    out.append(f'{src} {frame} {view} {1 if (idr or n in idr_at) else 0}')
if args[0] == 'fixed':
    src, frames, every = int(args[1]), int(args[2]), int(args[3])
    for f in range(frames):
        emit(src, f, 0)
        if every > 0 and f % every == 0:
            emit(src, f, 1)
elif args[0] == 'mixed':
    total, seed = int(args[1]), int(args[2])
    rnd = random.Random(seed)
    frame = [0, 0, 0]
    src = 1
    while len(out) < total:
        if rnd.random() < 0.3:
            src = rnd.choice([0, 1, 1, 2, 2])
        kind = rnd.choice(['main', 'main', 'dual', 'dual', 'aux', 'mix', 'mix', 'every'])
        length = rnd.choice([1, 2, 3, 5, 8, 20, 60, 200, 300])
        every = rnd.choice([2, 5, 30, 60])
        for k in range(length):
            idr = lambda: rnd.random() < idr_prob
            if kind == 'aux':
                # aux-only: the aux view of the current frame, sometimes of a new frame
                if rnd.random() < 0.5: frame[src] += 1
                emit(src, frame[src], 1, idr())
                continue
            frame[src] += 1
            if kind == 'main':
                emit(src, frame[src], 0, idr())
            elif kind == 'dual':
                emit(src, frame[src], 0, idr()); emit(src, frame[src], 1, idr())
            elif kind == 'every':
                emit(src, frame[src], 0, idr())
                if k % every == 0: emit(src, frame[src], 1, idr())
            else:
                r = rnd.random()
                if r < 0.5: emit(src, frame[src], 0, idr())
                elif r < 0.85: emit(src, frame[src], 0, idr()); emit(src, frame[src], 1, idr())
                else: emit(src, frame[src], 1, idr())
    del out[total:]
print('\n'.join(out))
