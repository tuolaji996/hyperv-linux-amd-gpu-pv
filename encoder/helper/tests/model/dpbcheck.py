#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Independent H.264 (frames only, P/I, POC type 2) slice-header + DPB checker, written from
Rec. ITU-T H.264 7.3.3 / 7.4.3 / 8.2.4 / 8.2.5. Reads the stub log of drive.c."""
import sys
LOG2 = 8; MAXFN = 1 << LOG2
MAXREFS = int(sys.argv[1])

class R:
    def __init__(s, b):
        s.b = b; s.p = 0
    def u(s, n):
        v = 0
        for _ in range(n):
            v = (v << 1) | ((s.b[s.p >> 3] >> (7 - (s.p & 7))) & 1); s.p += 1
        return v
    def ue(s):
        z = 0
        while s.u(1) == 0: z += 1
        return (1 << z) - 1 + s.u(z)
    def se(s):
        k = s.ue(); return (k + 1) // 2 if k & 1 else -(k // 2)

def unescape(h):
    b = bytes.fromhex(h)
    assert b[:4] == b'\0\0\0\1'
    b = b[4:]; out = bytearray(); z = 0
    for x in b:
        if z >= 2 and x == 3: z = 0; continue
        out.append(x); z = z + 1 if x == 0 else 0
    return bytes(out)

def parse(h):
    r = R(unescape(h)); s = {}
    r.u(1); s['nri'] = r.u(2); s['nut'] = r.u(5)
    s['first_mb'] = r.ue(); s['st'] = r.ue() % 5; s['pps'] = r.ue(); s['fn'] = r.u(LOG2)
    s['idr'] = s['nut'] == 5
    if s['idr']: s['idr_pic_id'] = r.ue()
    s['mods'] = []; s['mmco'] = None
    if s['st'] == 0:
        s['override'] = r.u(1)
        assert not s['override']
        if r.u(1):
            while True:
                idc = r.ue()
                if idc == 3: break
                s['mods'].append((idc, r.ue()))
    if s['nri']:
        if s['idr']:
            r.u(1); s['ltrf'] = r.u(1)
        elif r.u(1):
            s['mmco'] = []
            while True:
                op = r.ue()
                if op == 0: break
                a = r.ue() if op in (1, 2, 3, 6, 4) else None
                b = r.ue() if op == 3 else None
                s['mmco'].append((op, a, b))
    return s

errs = 0
def err(i, m):
    global errs
    errs += 1
    if errs < 30: print(f'pic {i}: {m}')

dpb = []   # dicts: surf, fn, lt, ltidx, view
maxlt = None; prev_fn = None; prev_idr_id = None; prev_was_idr = False
stats = {'pics': 0, 'mods': 0, 'mmco': {}, 'own_view_ref': 0, 'aux': 0, 'max_age': 0}
for line in sys.stdin:
    if line.startswith('FAIL'):
        print('ENCODER', line.strip()); errs += 1; break
    if not line.startswith('PIC'): continue
    t = line.split()
    i = int(t[1]); view = int(t[3])
    cur = int(t[t.index('CUR') + 1]); cur_lt = int(t[t.index('CUR') + 2])
    refs = set(); k = t.index('REFS') + 1
    while t[k] != ';':
        refs.add(int(t[k].split(':')[0])); k += 1
    l0 = int(t[t.index('L0') + 1]); s = parse(t[t.index('HDR') + 1])
    stats['pics'] += 1
    if s['idr']:
        if s['fn'] != 0: err(i, 'IDR frame_num != 0')
        if prev_was_idr and s['idr_pic_id'] == prev_idr_id: err(i, 'consecutive IDRs with equal idr_pic_id')
        prev_idr_id = s['idr_pic_id']; dpb = []; maxlt = None
        if s['ltrf']: err(i, 'long_term_reference_flag set')
        dpb.append(dict(surf=cur, fn=0, lt=False, ltidx=None, view=view)); prev_fn = 0; prev_was_idr = True
        if cur_lt: err(i, 'VA CurrPic LT on IDR')
        continue
    prev_was_idr = False
    fn = s['fn']
    if fn != (prev_fn + 1) % MAXFN: err(i, f'frame_num gap {prev_fn}->{fn}')
    for f in dpb:
        if not f['lt'] and f['fn'] == fn: err(i, f'frame_num {fn} equals a short-term reference (7.4.3)')
    # 8.2.4.1
    for f in dpb:
        if not f['lt']:
            f['wrap'] = f['fn'] - MAXFN if f['fn'] > fn else f['fn']
            f['pn'] = f['wrap']
            stats['max_age'] = max(stats['max_age'], fn - f['wrap'])
        else:
            f['pn'] = f['ltidx']
    if {f['surf'] for f in dpb} != refs: err(i, f'VA ReferenceFrames {sorted(refs)} != DPB {sorted(f["surf"] for f in dpb)}')
    # 8.2.4.2.1
    st = sorted([f for f in dpb if not f['lt']], key=lambda f: -f['pn'])
    lt = sorted([f for f in dpb if f['lt']], key=lambda f: f['pn'])
    lst = (st + lt)[:1]
    # 8.2.4.3 with num_ref_idx_l0_active = 1
    pred = fn; ref_idx = 0
    for idc, val in s['mods']:
        stats['mods'] += 1
        if idc in (0, 1):
            if val > MAXFN - 1: err(i, 'abs_diff_pic_num_minus1 out of range')
            nw = pred - (val + 1) if idc == 0 else pred + (val + 1)
            if idc == 0 and nw < 0: nw += MAXFN
            if idc == 1 and nw >= MAXFN: nw -= MAXFN
            pred = nw
            pn = nw - MAXFN if nw > fn else nw
            c = [f for f in dpb if not f['lt'] and f['pn'] == pn]
        else:
            c = [f for f in dpb if f['lt'] and f['pn'] == val]
        if len(c) != 1: err(i, f'modification idc {idc} {val} selects {len(c)} pictures'); continue
        lst = (lst[:ref_idx] + [c[0]] + [x for x in lst[ref_idx:] if x is not c[0]])[:1]
        ref_idx += 1
    if not lst: err(i, 'empty RefPicList0')
    elif lst[0]['surf'] != l0: err(i, f'decoder RefPicList0[0]={lst[0]["surf"]} but encoder predicted from {l0}')
    else:
        stats['own_view_ref'] += lst[0]['view'] == view
    stats['aux'] += view
    # 8.2.5
    cur_marked_lt = None
    if s['mmco'] is None:
        if len(dpb) == max(MAXREFS, 1):
            sts = [f for f in dpb if not f['lt']]
            if not sts: err(i, 'sliding window with no short-term frame')
            else: dpb.remove(min(sts, key=lambda f: f['wrap']))
    else:
        for op, a, b in s['mmco']:
            stats['mmco'][op] = stats['mmco'].get(op, 0) + 1
            if op == 1:
                pn = fn - (a + 1)
                c = [f for f in dpb if not f['lt'] and f['pn'] == pn]
                if len(c) != 1: err(i, f'MMCO1 picNumX {pn} not a short-term frame'); continue
                dpb.remove(c[0])
            elif op == 2:
                c = [f for f in dpb if f['lt'] and f['ltidx'] == a]
                if len(c) != 1: err(i, 'MMCO2 bad'); continue
                dpb.remove(c[0])
            elif op == 4:
                maxlt = None if a == 0 else a - 1
                dpb = [f for f in dpb if not (f['lt'] and (maxlt is None or f['ltidx'] > maxlt))]
            elif op == 6:
                if maxlt is None or a > maxlt: err(i, f'MMCO6 idx {a} > MaxLongTermFrameIdx {maxlt}')
                dpb = [f for f in dpb if not (f['lt'] and f['ltidx'] == a)]
                cur_marked_lt = a
            else:
                err(i, f'MMCO {op} unexpected')
    if bool(cur_lt) != (cur_marked_lt is not None): err(i, 'VA CurrPic LT flag disagrees with MMCO6')
    dpb.append(dict(surf=cur, fn=fn, lt=cur_marked_lt is not None, ltidx=cur_marked_lt, view=view))
    if len(dpb) > max(MAXREFS, 1): err(i, f'{len(dpb)} reference frames > max_num_ref_frames')
    if len({f['surf'] for f in dpb}) != len(dpb): err(i, 'surface reused while still referenced')
    prev_fn = fn
if len(sys.argv) > 2 and stats['pics'] != int(sys.argv[2]):
    err(stats['pics'], f'expected {sys.argv[2]} pictures')
print('errors', errs, stats)
sys.exit(1 if errs else 0)
