#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the system libwinpr3 conversions with exactly the format ids and
NUL handling that gnome-remote-desktop 50.2 uses (grd-clipboard-rdp.c).

server->client text : SetData("text/plain", utf8 + NUL) -> GetData(CF_UNICODETEXT)
                      (grd-clipboard-rdp.c:1609-1615, 827-851)
client->server text : SetData(CF_UNICODETEXT, utf16) -> GetData("text/plain"),
                      then cut at first NUL (grd-clipboard-rdp.c:1824-1829, 1852-1886)
server->client image: SetData("image/bmp", bmp) -> GetData(CF_DIB) (1625-1630)
client->server image: SetData(CF_DIB, dib) -> GetData("image/bmp") (1837-1840)
"""
import os, struct, subprocess, sys, tempfile
from pathlib import Path

import gi
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, GLib

HERE = os.path.dirname(os.path.abspath(__file__))
WCONV = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "wconv")
EXTRACT = sys.argv[2] if len(sys.argv) > 2 else None
CF_TEXT, CF_DIB, CF_UNICODETEXT, CF_DIBV5 = 1, 8, 13, 17
results = []


def conv(src, dst, data):
    with tempfile.TemporaryDirectory() as d:
        i, o = os.path.join(d, "in"), os.path.join(d, "out")
        open(i, "wb").write(data)
        p = subprocess.run([WCONV, str(src), str(dst), i, o], capture_output=True, text=True)
        if p.returncode == 2:
            return None
        p.check_returncode()
        return open(o, "rb").read()


def report(name, ok, detail="", known_limitation=False):
    status = "PASS" if ok else "XFAIL" if known_limitation else "FAIL"
    results.append(status)
    print(f"{status}  {name}  {detail}")


# ---------------------------------------------------------------- text
TEXTS = {
    "ascii": "hello world",
    "lf_multiline": "line1\nline2\n",
    "windows_path_backslash_u": r"C:\users\user\file.txt",
    "literal_escape_u00e9": r'printf("\u00e9");',
    "literal_lone_surrogate_escape": r"see \ud83d in docs",
    "chinese": "中文测试，你好",
    "emoji_surrogates": "smile 😀 rocket 🚀",
    "latin1": "café naïve Ünïcödé",
}


def s2c(name, text):
    """server (Linux UTF-8, LF) -> client (CF_UNICODETEXT, CRLF, NUL)"""
    raw = text.encode() + b"\0"
    out = conv("text/plain", CF_UNICODETEXT, raw)
    if out is None:
        return report(f"text s2c {name}", False, "legacy WinPR rejects a literal surrogate escape",
                      known_limitation=name == "literal_lone_surrogate_escape")
    got = out.decode("utf-16-le").split("\0")[0].replace("\r\n", "\n")
    legacy_unescape = name == "literal_escape_u00e9" and got == 'printf("é");'
    report(f"text s2c {name}", got == text, "" if got == text else f"got {got!r}", legacy_unescape)


def c2s(name, text, dst="text/plain"):
    """client (CF_UNICODETEXT CRLF + NUL) -> server UTF-8"""
    raw = text.replace("\n", "\r\n").encode("utf-16-le") + b"\0\0"
    out = conv(CF_UNICODETEXT, dst, raw)
    if out is None:
        return report(f"text c2s[{dst}] {name}", False, "conversion failed")
    out = out.split(b"\0")[0]
    try:
        got = out.decode()
    except UnicodeDecodeError:
        got = repr(out)
    words = [word for (word,) in struct.iter_unpack("<H", text.encode("utf-16-le"))]
    # The legacy text/plain route escapes non-ASCII UTF-16 units. Some WinPR
    # builds also escape backslashes. GRD's UTF-8 route must preserve both.
    legacy_outputs = {
        "".join(f"\\u{word:04x}" if word >= 128 or (escape_slash and word == 92) else chr(word)
                for word in words)
        for escape_slash in (False, True)
    }
    legacy_escape = dst == "text/plain" and got in legacy_outputs
    report(f"text c2s[{dst}] {name}", got == text, "" if got == text else f"got {got!r}", legacy_escape)


for n, t in TEXTS.items():
    s2c(n, t)
for n, t in TEXTS.items():
    c2s(n, t)
for n, t in TEXTS.items():
    c2s(n, t, "text/plain;charset=utf-8")
for n, t in TEXTS.items():
    raw = t.encode() + b"\0"
    out = conv("text/plain;charset=utf-8", CF_UNICODETEXT, raw)
    got = None if out is None else out.decode("utf-16-le").split("\0")[0].replace("\r\n", "\n")
    report(f"text s2c[src=text/plain;charset=utf-8] {n}", got == t, "" if got == t else f"got {got!r}")


# ---------------------------------------------------------------- images
def make_pixels(w, h):
    px = []
    for y in range(h):
        for x in range(w):
            px.append(((x * 37) & 255, (y * 59) & 255, ((x + y) * 13) & 255, 255 if (x + y) % 3 else 128))
    return px  # RGBA, top-down


def dib(w, h, px, bpp=32, compression=0, topdown=False, v5=False):
    stride = ((w * bpp + 31) // 32) * 4
    rows = []
    for y in range(h):
        r = bytearray()
        for x in range(w):
            R, G, B, A = px[y * w + x]
            r += bytes((B, G, R, A)) if bpp == 32 else bytes((B, G, R))
        r += b"\0" * (stride - len(r))
        rows.append(bytes(r))
    if not topdown:
        rows.reverse()
    bits = b"".join(rows)
    hh = -h if topdown else h
    if v5:
        hdr = struct.pack("<IiiHHIIiiII", 124, w, hh, 1, bpp, compression, len(bits), 2835, 2835, 0, 0)
        hdr += struct.pack("<IIII", 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000)
        hdr += b"sRGB"[::-1] + b"\0" * 36 + struct.pack("<IIII", 0, 0, 0, 0) + b"\0" * 4 * 1
        hdr = hdr[:124].ljust(124, b"\0")
        return hdr + bits
    hdr = struct.pack("<IiiHHIIiiII", 40, w, hh, 1, bpp, compression, len(bits), 2835, 2835, 0, 0)
    masks = struct.pack("<III", 0x00FF0000, 0x0000FF00, 0x000000FF) if compression == 3 else b""
    return hdr + masks + bits


def parse_bmp_or_dib(data, is_file):
    off = 0
    bfoff = None
    if is_file:
        if data[:2] != b"BM":
            return None, "no BM magic"
        bfoff = struct.unpack_from("<I", data, 10)[0]
        off = 14
    size, w, h, planes, bpp, comp = struct.unpack_from("<IiiHHI", data, off)
    topdown = h < 0
    h = abs(h)
    masks = 12 if (comp == 3 and size == 40) else 0
    pix_off = bfoff if is_file else off + size + masks
    stride = ((w * bpp + 31) // 32) * 4
    px = []
    for y in range(h):
        sy = y if topdown else h - 1 - y
        row = data[pix_off + sy * stride: pix_off + (sy + 1) * stride]
        for x in range(w):
            if bpp == 32:
                B, G, R, A = row[x * 4:x * 4 + 4]
            elif bpp == 24:
                B, G, R = row[x * 3:x * 3 + 3]
                A = 255
            else:
                return None, f"bpp {bpp}"
            px.append((R, G, B, A))
    return (w, h, bpp, comp, size, px), ""


def cmp_px(a, b, alpha=True):
    bad = 0
    for p, q in zip(a, b):
        if p[:3] != q[:3] or (alpha and p[3] != q[3]):
            bad += 1
    return bad + abs(len(a) - len(b))


W, H = 5, 3   # odd width -> 24bpp rows need padding
PX = make_pixels(W, H)
for label, kw in [("32bpp BI_RGB bottom-up", dict(bpp=32)),
                  ("32bpp BI_BITFIELDS bottom-up", dict(bpp=32, compression=3)),
                  ("24bpp BI_RGB bottom-up (padded rows)", dict(bpp=24)),
                  ("32bpp BI_RGB top-down", dict(bpp=32, topdown=True))]:
    d = dib(W, H, PX, **kw)
    out = conv(CF_DIB, "image/bmp", d)
    if out is None:
        report(f"image c2s CF_DIB->image/bmp {label}", False, "conversion failed")
        continue
    parsed, err = parse_bmp_or_dib(out, True)
    if not parsed:
        report(f"image c2s CF_DIB->image/bmp {label}", False, err)
        continue
    w, h, bpp, comp, hsz, px = parsed
    bad_rgb = cmp_px(PX, px, alpha=False)
    bad_a = cmp_px(PX, px, alpha=True)
    report(f"image c2s CF_DIB->image/bmp {label}", bad_rgb == 0,
           f"out {w}x{h} {bpp}bpp comp={comp} hdr={hsz}; rgb-mismatch={bad_rgb} alpha-mismatch={bad_a - bad_rgb if bad_a>=bad_rgb else bad_a}")

d = dib(W, H, PX, bpp=32, compression=3, v5=True)
out = conv(CF_DIBV5, "image/bmp", d)
if out is None:
    report("image c2s CF_DIBV5->image/bmp", False, "WinPR has no DIBV5 synthesizer", True)
else:
    parsed, error = parse_bmp_or_dib(out, True)
    report("image c2s CF_DIBV5->image/bmp", bool(parsed) and cmp_px(PX, parsed[-1], alpha=False) == 0, error)

# server -> client: image/bmp as written by gdk-pixbuf (what GTK apps offer)
for alpha in (False, True):
    pb = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, alpha, 8, W, H)
    pix = bytearray(pb.get_pixels())
    rs, nc = pb.get_rowstride(), pb.get_n_channels()
    for y in range(H):
        for x in range(W):
            R, G, B, A = PX[y * W + x]
            pix[y * rs + x * nc:y * rs + x * nc + 3] = bytes((R, G, B))
            if alpha:
                pix[y * rs + x * nc + 3] = A
    pb = GdkPixbuf.Pixbuf.new_from_bytes(GLib.Bytes.new(bytes(pix)), GdkPixbuf.Colorspace.RGB, alpha, 8, W, H, rs)
    ok, bmp = pb.save_to_bufferv("bmp", [], [])
    out = conv("image/bmp", CF_DIB, bytes(bmp))
    if out is None:
        report(f"image s2c image/bmp(gdk-pixbuf alpha={alpha})->CF_DIB", False, "conversion failed")
        continue
    parsed, err = parse_bmp_or_dib(out, False)
    w, h, bpp, comp, hsz, px = parsed
    report(f"image s2c image/bmp(gdk-pixbuf alpha={alpha})->CF_DIB", cmp_px(PX, px, alpha=False) == 0,
           f"src bmp {len(bmp)}B ({struct.unpack_from('<H', bytes(bmp), 28)[0]}bpp) -> DIB {w}x{h} {bpp}bpp comp={comp} hdr={hsz}")
    ok, png = pb.save_to_bufferv("png", [], [])
    out = conv("image/png", CF_DIB, bytes(png))
    name = f"image s2c image/png->CF_DIB (alpha={alpha})"
    if out is None:
        report(name, False, "WinPR has no PNG synthesizer; GRD uses its own converter", True)
    else:
        parsed, error = parse_bmp_or_dib(out, False)
        report(name, bool(parsed) and cmp_px(PX, parsed[-1], alpha=False) == 0, error)

    if EXTRACT:
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "input.png"
            result = Path(directory) / "output.dib"
            source.write_bytes(bytes(png))
            subprocess.run([EXTRACT, source, result], check=True)
            parsed, error = parse_bmp_or_dib(result.read_bytes(), False)
            expected = [(r, g, b, a if alpha else 255) for r, g, b, a in PX]
            # Cairo premultiplies alpha, so unpremultiplication can round RGB by one.
            pixels_ok = bool(parsed) and parsed[:2] == (W, H) and all(
                max(abs(a - b) for a, b in zip(want[:3], got[:3])) <= 1 and want[3] == got[3]
                for want, got in zip(expected, parsed[-1], strict=True)
            )
            report(f"GRD PNG->DIB alpha={alpha}", pixels_ok, error)
            result.unlink()
            source.write_bytes(bytes(png)[:24])
            rejected = subprocess.run([EXTRACT, source, result], capture_output=True, check=True)
            report(f"GRD rejects truncated PNG alpha={alpha}",
                   b"FAIL(clean)" in rejected.stdout and not result.exists())

# ---------------------------------------------------------------- html
html = "<b>bold</b> 中文 😀"
out = conv("text/html", "HTML Format", html.encode() + b"\0")
report("html s2c text/html->HTML Format", out is not None and b"StartFragment" in out,
       (out or b"")[:60].decode(errors="replace").replace("\r\n", " | "),
       known_limitation=out is None)
if out:
    back = conv("HTML Format", "text/html", out)
    got = back.split(b"\0")[0].decode(errors="replace") if back else None
    report("html c2s HTML Format->text/html (roundtrip)", got is not None and html in got, repr(got)[:120])

print()
print(f"{results.count('PASS')} passed, {results.count('XFAIL')} known WinPR limitations, {results.count('FAIL')} failed")
sys.exit("FAIL" in results)
