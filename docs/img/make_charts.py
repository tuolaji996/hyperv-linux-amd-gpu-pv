#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""Generate the benchmark charts (SVG) and the social-preview image (PNG) used by README.md
and docs/benchmarks.md.

Reproducible and dependency-light:
  * the SVG charts are written with the Python standard library only (no matplotlib);
  * the optional social-preview PNG needs Pillow and a DejaVu Sans font; it is skipped
    with a message if either is missing.

Data source
  The script reads benchmarks/final/summary.csv (relative to the repository root) if it
  exists. Expected columns (one row per encoder and resolution):
      encoder,res,enc_cpu_cores,fps_avg,fps_low1,enc_lat_med_ms,enc_lat_p99_ms,mbps,text_cb_db,text_cr_db
  encoder is one of rfx, x264, hw420, hw444v2; res is 1080p or 1440p; empty cells mean n/a.

  If the CSV is missing, the built-in table below is used. It is the final acceptance table
  of 2026-11-29 (docs/benchmarks.md), verified against the raw benchmark results:
    - encoder CPU, encode latency and Mbit/s: Part A means (3 interleaved runs each);
    - FPS avg / 1 % low: Part A means, except AVC444v2 1080p, which comes from the
      follow-up A2 runs (47.6 / 25.8; Part A gave 43.9 / 21.2 under CPU contention);
    - chroma: settled-picture PSNR of the coloured-text region (Part B).

Usage:  python3 docs/img/make_charts.py            (run from anywhere)
Output: docs/img/chart-encoder-cpu.svg, chart-bandwidth.svg, chart-fps.svg,
        chart-chroma-psnr.svg, social-preview.png
"""
import csv
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
CSV_PATH = os.path.join(ROOT, "benchmarks", "final", "summary.csv")

ENCODERS = ["rfx", "x264", "hw420", "hw444v2"]
LABELS = {
    "rfx": "RFX Progressive (stock, CPU)",
    "x264": "x264 AVC444v2 (CPU)",
    "hw420": "Hardware AVC420 (AMD)",
    "hw444v2": "Hardware AVC444v2 (AMD)",
}
SHORT = {"rfx": "RFX", "x264": "x264", "hw420": "HW AVC420", "hw444v2": "HW AVC444v2"}
# Neutral, colour-blind friendly palette that reads on white; every chart has its own
# white background so it renders identically in GitHub light and dark themes.
COLORS = {"rfx": "#8a8a8a", "x264": "#3b75af", "hw420": "#e1812c", "hw444v2": "#3a923a"}
RESOLUTIONS = ["1080p", "1440p"]

# encoder, res: enc_cpu, fps_avg, fps_low1, lat_med, lat_p99, mbps, text_cb, text_cr
BUILTIN = {
    ("rfx", "1080p"): (1.39, 50.4, 23.8, None, None, 81.5, 41.7, 42.0),
    ("x264", "1080p"): (1.34, 51.0, 20.5, 5.9, 15.9, 7.3, 35.1, 35.5),
    ("hw420", "1080p"): (0.41, 50.7, 31.6, 13.6, 21.6, 3.7, 22.8, 23.7),
    ("hw444v2", "1080p"): (0.55, 47.6, 25.8, 14.2, 26.5, 3.4, 35.1, 35.4),
    ("rfx", "1440p"): (1.38, 27.3, 14.1, None, None, 71.3, 41.4, 41.7),
    ("x264", "1440p"): (1.33, 25.8, 10.9, 10.3, 29.2, 9.3, 34.8, 35.4),
    ("hw420", "1440p"): (0.41, 28.4, 16.9, 22.4, 33.1, 4.6, 22.3, 23.0),
    ("hw444v2", "1440p"): (0.63, 28.9, 18.0, 22.3, 34.0, 4.7, 34.6, 34.9),
}
FIELDS = ["enc_cpu_cores", "fps_avg", "fps_low1", "enc_lat_med_ms", "enc_lat_p99_ms", "mbps",
          "text_cb_db", "text_cr_db"]


def load():
    if not os.path.exists(CSV_PATH):
        print("note: %s not found, using the built-in verified table" % CSV_PATH)
        return BUILTIN, "built-in table (docs/img/make_charts.py)"
    data = {}
    with open(CSV_PATH, newline="") as f:
        for row in csv.DictReader(f):
            key = (row["encoder"].strip(), row["res"].strip())
            vals = []
            for fld in FIELDS:
                v = (row.get(fld) or "").strip()
                vals.append(float(v) if v not in ("", "n/a", "NA") else None)
            data[key] = tuple(vals)
    missing = [k for k in BUILTIN if k not in data]
    if missing:
        sys.exit("summary.csv lacks rows: %s" % missing)
    return data, "benchmarks/final/summary.csv"


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Svg:
    def __init__(self, w, h, title, desc):
        self.w, self.h = w, h
        self.parts = [
            '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" '
            'role="img" aria-labelledby="t d" font-family="DejaVu Sans, Helvetica, Arial, sans-serif">'
            % (w, h, w, h),
            '<title id="t">%s</title><desc id="d">%s</desc>' % (esc(title), esc(desc)),
            '<rect x="0" y="0" width="%d" height="%d" fill="#ffffff" rx="6"/>' % (w, h),
        ]

    def text(self, x, y, s, size=13, anchor="start", weight="normal", fill="#222222", rotate=None):
        tr = ' transform="rotate(%d %.1f %.1f)"' % (rotate, x, y) if rotate else ""
        self.parts.append('<text x="%.1f" y="%.1f" font-size="%d" text-anchor="%s" font-weight="%s" '
                          'fill="%s"%s>%s</text>' % (x, y, size, anchor, weight, fill, tr, esc(s)))

    def line(self, x1, y1, x2, y2, stroke="#cccccc", width=1, dash=None):
        d = ' stroke-dasharray="%s"' % dash if dash else ""
        self.parts.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="%s"%s/>'
                          % (x1, y1, x2, y2, stroke, width, d))

    def rect(self, x, y, w, h, fill, stroke=None):
        s = ' stroke="%s" stroke-width="1.5"' % stroke if stroke else ""
        self.parts.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s"%s/>'
                          % (x, y, w, h, fill, s))

    def save(self, name):
        path = os.path.join(HERE, name)
        with open(path, "w") as f:
            f.write("\n".join(self.parts + ["</svg>"]) + "\n")
        print("wrote", os.path.relpath(path, ROOT))


def grouped_bars(name, title, subtitle, ylabel, series, value_fmt, ymax, ticks,
                 log=False, footnote=None, hatch_second=False, second_label=None):
    """series: list of (group label, [(encoder, value, value2_or_None)])"""
    W, H = 860, 450
    left, right, top, bottom = 78, 20, 78, 112
    pw, ph = W - left - right, H - top - bottom
    svg = Svg(W, H, title, subtitle)
    svg.text(left, 28, title, 17, weight="bold")
    svg.text(left, 50, subtitle, 12, fill="#555555")

    def ypos(v):
        if log:
            lo, hi = math.log10(ticks[0]), math.log10(ymax)
            return top + ph - (math.log10(max(v, ticks[0])) - lo) / (hi - lo) * ph
        return top + ph - v / ymax * ph

    for t in ticks:
        y = ypos(t)
        svg.line(left, y, left + pw, y, "#e3e3e3")
        svg.text(left - 8, y + 4, value_fmt(t, tick=True), 11, "end", fill="#555555")
    svg.line(left, top + ph, left + pw, top + ph, "#888888")
    svg.text(18, top + ph / 2, ylabel, 12, "middle", fill="#333333", rotate=-90)

    ngroups = len(series)
    gw = pw / ngroups
    nbars = len(series[0][1])
    bw = min(46, gw * 0.8 / nbars)
    for gi, (glabel, bars) in enumerate(series):
        gx = left + gi * gw + (gw - bw * nbars) / 2
        svg.text(left + gi * gw + gw / 2, top + ph + 22, glabel, 13, "middle", "bold")
        for bi, (enc, v, v2) in enumerate(bars):
            x = gx + bi * bw
            if v is None:
                svg.text(x + bw / 2, top + ph - 6, "n/a", 11, "middle", fill="#777777")
                continue
            y = ypos(v)
            if v2 is None:
                svg.rect(x + 2, y, bw - 4, top + ph - y, COLORS[enc])
                svg.text(x + bw / 2, y - 5, value_fmt(v), 11, "middle", fill="#222222")
            else:
                # two adjacent half-width bars: filled = first value, outlined = second value
                hw = (bw - 4) / 2
                svg.rect(x + 2, y, hw, top + ph - y, COLORS[enc])
                svg.text(x + 2 + hw / 2, y - 4, value_fmt(v), 9, "middle", fill="#222222")
                y2 = ypos(v2)
                svg.rect(x + 2 + hw, y2, hw, top + ph - y2, "#ffffff", stroke=COLORS[enc])
                svg.text(x + 2 + 1.5 * hw, y2 - 4 - (10 if abs(y2 - y) < 12 else 0),
                         value_fmt(v2), 9, "middle", fill="#222222")
    # legend: two rows of two entries (fits 860 px), optional marker for the inner bar
    for i, enc in enumerate(ENCODERS):
        lx = left + (i % 2) * 260
        ly = H - 50 + (i // 2) * 18
        svg.rect(lx, ly - 10, 12, 12, COLORS[enc])
        svg.text(lx + 17, ly, LABELS[enc], 11, fill="#333333")
    if second_label:
        lx, ly = left + 540, H - 50
        svg.rect(lx, ly - 10, 12, 12, "#ffffff", stroke="#222222")
        svg.text(lx + 17, ly, second_label, 11, fill="#333333")
    if footnote:
        svg.text(left, H - 14, footnote, 10, fill="#666666")
    svg.save(name)


def main():
    data, source = load()
    get = lambda enc, res, i: data[(enc, res)][i]

    grouped_bars(
        "chart-encoder-cpu.svg",
        "Encoder CPU (lower is better)",
        "Daemon + helper + bwrap CPU cores, mean of 3 runs, 8-vCPU guest. Not total system CPU.",
        "CPU cores",
        [(r, [(e, get(e, r, 0), None) for e in ENCODERS]) for r in RESOLUTIONS],
        lambda v, tick=False: ("%.1f" % v) if tick else ("%.2f" % v),
        1.6, [0, 0.4, 0.8, 1.2, 1.6],
        footnote="Source: %s. Workload: Chrome scrolling + small animation, CPU-rendered GNOME Shell." % source)

    grouped_bars(
        "chart-bandwidth.svg",
        "Network bandwidth (log scale, lower is better)",
        "Server TCP socket Mbit/s incl. TLS/RDP framing, mean of 3 runs, same workload for every encoder.",
        "Mbit/s (log scale)",
        [(r, [(e, get(e, r, 5), None) for e in ENCODERS]) for r in RESOLUTIONS],
        lambda v, tick=False: ("%g" % v) if tick else ("%.1f" % v),
        200, [1, 2, 5, 10, 20, 50, 100, 200], log=True,
        footnote="Source: %s. Bandwidth depends strongly on content; this is one scrolling workload." % source)

    grouped_bars(
        "chart-fps.svg",
        "Client frame rate: average and 1 % low (higher is better)",
        "Filled bar = average, outlined bar = 1 % low (1 / P99 frame interval). Client decodes in software.",
        "frames per second",
        [(r, [(e, get(e, r, 1), get(e, r, 2)) for e in ENCODERS]) for r in RESOLUTIONS],
        lambda v, tick=False: ("%d" % v) if tick else ("%.1f" % v),
        60, [0, 10, 20, 30, 40, 50, 60], second_label="1 % low",
        footnote="HW AVC444v2 1080p FPS is from follow-up runs (A2), see docs/benchmarks.md. FPS here is CPU/render-limited.")

    # chroma: Cb (filled) and Cr (outlined) side by side per encoder
    grouped_bars(
        "chart-chroma-psnr.svg",
        "Colour detail: chroma PSNR of coloured text (higher is better)",
        "Settled picture, server source vs client decode. Filled bar = Cb, outlined bar = Cr.",
        "PSNR (dB)",
        [(r, [(e, get(e, r, 6), get(e, r, 7)) for e in ENCODERS]) for r in RESOLUTIONS],
        lambda v, tick=False: ("%d" % v) if tick else ("%.1f" % v),
        50, [0, 10, 20, 30, 40, 50], second_label="Cr",
        footnote="AVC420 (4:2:0) cannot carry 1-pixel chroma detail; AVC444v2 restores it. RFX scores highest, at 15-24x the bandwidth of AVC444v2.")

    social_preview()


def social_preview():
    try:
        from PIL import Image, ImageDraw, ImageFont
    except ImportError:
        print("note: Pillow not installed, social-preview.png skipped")
        return
    fonts = ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
             "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"]
    if not all(os.path.exists(f) for f in fonts):
        print("note: DejaVu fonts not found, social-preview.png skipped")
        return
    bold = lambda s: ImageFont.truetype(fonts[0], s)
    reg = lambda s: ImageFont.truetype(fonts[1], s)
    W, H = 1280, 640
    img = Image.new("RGB", (W, H), "#14181f")
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, W, 10], fill="#e1812c")
    d.text((70, 70), "hyperv-linux-amd-gpu-pv", font=reg(30), fill="#9aa4b2")
    d.text((70, 125), "AMD GPU-PV Acceleration for", font=bold(56), fill="#ffffff")
    d.text((70, 195), "Hyper-V Linux Virtual Workstations", font=bold(56), fill="#ffffff")
    d.text((70, 285), "Enterprise-style GPU acceleration. Consumer-grade hardware.", font=reg(32),
           fill="#e1812c")
    items = ["AMD Radeon GPU-PV in a regular Hyper-V Ubuntu VM, OpenGL 4.6 (Mesa D3D12)",
             "Hardware H.264 AVC420 / AVC444v2 RDP encoding for GNOME Remote Desktop",
             "Out-of-process encoder with watchdog, x264 fallback and recycling",
             "Clipboard fixes · user-level deploy · automatic rollback"]
    y = 370
    for it in items:
        d.ellipse([74, y + 12, 86, y + 24], fill="#3a923a")
        d.text((104, y), it, font=reg(26), fill="#d8dee9")
        y += 48
    d.text((70, H - 55), "v1.0.0-rc.1 · release candidate / technical preview", font=reg(24),
           fill="#9aa4b2")
    path = os.path.join(HERE, "social-preview.png")
    img.save(path, optimize=True)
    print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()
