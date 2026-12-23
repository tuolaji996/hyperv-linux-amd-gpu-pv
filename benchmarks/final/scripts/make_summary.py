#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (C) 2026 tuolaji996 and contributors
"""make_summary.py [runs dir] > summary.csv

Builds the 8-row headline table (4 encoders x 1080p/1440p) from the per-run raw data:
  runs/A_<cfg>_<res>_r{1,2,3}/metrics.json   Part A (interleaved, 3 repetitions, CPU-rendered server shell)
  runs/A2_<cfg>_1080_r{1,2,3}/metrics.json   A2 follow-up pairs (hw420/hw444 at 1080p, 22 s idle before each)
  runs/B_pix_<cfg>_<res>/summary.txt         Part B settled-picture PSNR (last shot), "coloured text swatches"
Values are means over the repetitions. The AVC444v2 1080p FPS is taken from the A2 follow-up runs (Part A
r2/r3 were disturbed, see RESULTS.md); every other value of that row comes from Part A. The source of each
row is in the last column; nothing is mixed silently.
"""
import csv, json, os, re, sys

R = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'runs')
NAMES = {'rfx': 'rfx', 'x264': 'x264', 'hw420': 'hw420', 'hw444': 'hw444v2'}   # stock RFX, software x264 AVC444v2, hardware AVC420 / AVC444v2


def runs(prefix, cfg, res):
    out = []
    for i in (1, 2, 3):
        p = os.path.join(R, f'{prefix}_{cfg}_{res}_r{i}', 'metrics.json')
        m = json.load(open(p))
        assert m['valid'], p
        out.append(m)
    return out


def mean(xs):
    return sum(xs) / len(xs)


def chroma(cfg, res):
    s = open(os.path.join(R, f'B_pix_{cfg}_{res}', 'summary.txt'), errors='replace').read()
    m = re.findall(r'coloured text swatches\s+PSNR\s+Y=\s*([\d.]+)\s+Cb=\s*([\d.]+)\s+Cr=\s*([\d.]+)', s)
    return m[-1][1], m[-1][2]   # last shot


w = csv.writer(sys.stdout, lineterminator='\n')
# Column names as read by docs/img/make_charts.py. Values are means of the unrounded per-run values, given to
# 3 (CPU) / 2 (others) decimals; RESULTS.md rounds the same means to 2 / 1 decimals.
w.writerow(['encoder', 'res', 'enc_cpu_cores', 'fps_avg', 'fps_low1', 'enc_lat_med_ms', 'enc_lat_p99_ms', 'mbps',
            'text_cb_db', 'text_cr_db', 'series', 'source'])
for res in ('1080', '1440'):
    for cfg in ('rfx', 'x264', 'hw420', 'hw444'):
        A = runs('A', cfg, res)
        fps_runs, src, series = A, f'Part A runs A_{cfg}_{res}_r1-3', 'A'
        if cfg == 'hw444' and res == '1080':
            series = 'A (fps_avg/fps_low1 from A2 follow-up)'
            fps_runs = runs('A2', cfg, res)
            src += f'; FPS from follow-up runs A2_{cfg}_{res}_r1-3 (Part A FPS mean was ' \
                   f'{mean([m["fps_avg"] for m in A]):.1f}/{mean([m["fps_low1"] for m in A]):.1f})'
        lat_key = {'x264': 'enc_lat_x264', 'hw420': 'enc_lat_hardware', 'hw444': 'enc_lat_hardware'}.get(cfg)
        lat_med = f'{mean([m[lat_key]["med"] for m in A]):.2f}' if lat_key else 'n/a'
        lat_p99 = f'{mean([m[lat_key]["p99"] for m in A]):.2f}' if lat_key else 'n/a'
        cb, cr = chroma(cfg, res)
        w.writerow([NAMES[cfg], res + 'p', f'{mean([m["cpu_encoder"] for m in A]):.3f}',
                    f'{mean([m["fps_avg"] for m in fps_runs]):.2f}', f'{mean([m["fps_low1"] for m in fps_runs]):.2f}',
                    lat_med, lat_p99, f'{mean([m["mbit_socket"] for m in A]):.3f}', cb, cr, series,
                    src + f'; chroma from B_pix_{cfg}_{res} (coloured text, last shot)'])
