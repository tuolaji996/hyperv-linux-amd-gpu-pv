# SPDX-License-Identifier: GPL-2.0-or-later
"""Deterministic test payloads and format encoders/decoders (Windows side and
Linux side), plus integrity checks."""
import hashlib, io, os, random, struct, zlib
from PIL import Image

CF_TEXT, CF_BITMAP, CF_OEMTEXT, CF_DIB, CF_UNICODETEXT, CF_LOCALE, CF_DIBV5 = 1, 2, 7, 8, 13, 16, 17
# registered format ids as mstsc would announce them (values are session specific on Windows)
ID_PNG, ID_HTML, ID_RTF = 0xC0A0, 0xC0A1, 0xC0A2


def sha(b):
    return hashlib.sha256(b).hexdigest()[:16]


# ------------------------------------------------------------------ text
def make_text(size, seed=1, multilingual=False):
    rnd = random.Random(seed)
    words = ["alpha", "beta", "gamma", "delta", "clipboard", "remote", "desktop", "C:\\users\\x",
             "path/to/file", "{json: 1}", "tab\there", "1234567890"]
    if multilingual:
        words += ["中文", "测试", "你好世界", "😀", "🚀", "👩‍💻", "café", "naïve", "Ünïcödé", "Ελληνικά",
                  "русский", "עברית", r"\u00e9", "\\uffff"]
    out, n = [], 0
    while n < size:
        line = " ".join(rnd.choice(words) for _ in range(rnd.randint(3, 12)))
        out.append(line)
        n += len(line.encode()) + 1
    s = "\n".join(out) + "\n"
    b = s.encode()
    # trim to size on a character boundary
    b = b[:size]
    while True:
        try:
            return b.decode()
        except UnicodeDecodeError:
            b = b[:-1]


def win_text_utf16(text):
    """What a Windows client puts on the wire for CF_UNICODETEXT: CRLF, UTF-16LE, NUL."""
    return text.replace("\n", "\r\n").encode("utf-16-le") + b"\0\0"


def norm_from_win(data):
    """Normalise CF_UNICODETEXT received by the client back to LF text."""
    s = data.decode("utf-16-le", errors="replace")
    s = s.split("\0", 1)[0]
    return s.replace("\r\n", "\n")


def norm_from_linux(data):
    s = data.decode("utf-8", errors="replace")
    s = s.split("\0", 1)[0]
    return s.replace("\r\n", "\n")


# ------------------------------------------------------------------ images
def make_image(w, h, alpha=False, seed=2):
    """Screenshot-like content: gradients, flat rectangles, some noise, text-like strokes."""
    rnd = random.Random(seed)
    img = Image.new("RGBA", (w, h))
    px = bytearray(w * h * 4)
    for y in range(h):
        for x in range(0, w):
            i = (y * w + x) * 4
            px[i] = (x * 255 // max(1, w - 1)) & 255
            px[i + 1] = (y * 255 // max(1, h - 1)) & 255
            px[i + 2] = ((x ^ y) & 255)
            px[i + 3] = 255 if not alpha else ((x * 3 + y) % 256)
    img = Image.frombytes("RGBA", (w, h), bytes(px))
    from PIL import ImageDraw
    d = ImageDraw.Draw(img)
    for _ in range(40):
        x0, y0 = rnd.randrange(w), rnd.randrange(h)
        x1, y1 = min(w - 1, x0 + rnd.randrange(w // 4 + 1)), min(h - 1, y0 + rnd.randrange(h // 4 + 1))
        c = (rnd.randrange(256), rnd.randrange(256), rnd.randrange(256), 255 if not alpha else rnd.randrange(256))
        d.rectangle([x0, y0, x1, y1], fill=c)
    for i in range(0, h, 23):
        d.text((5, i), "The quick brown fox 0123456789 clipboard test", fill=(0, 0, 0, 255))
    if not alpha:
        img = img.convert("RGB").convert("RGBA")
    return img


def png_bytes(img):
    b = io.BytesIO()
    img.save(b, "PNG")
    return b.getvalue()


def dib_bytes(img, bpp=32, bitfields=False, v5=False, top_down=False):
    """Make packed CF_DIB or CF_DIBV5, with straight alpha in V5."""
    w, h = img.size
    raw = img.convert("RGBA").tobytes()
    stride = ((w * bpp + 31) // 32) * 4
    rows = []
    row_order = range(h) if top_down else range(h - 1, -1, -1)
    for y in row_order:
        r = raw[y * w * 4:(y + 1) * w * 4]
        if bpp == 32:
            row = bytearray(len(r))
            row[0::4], row[1::4], row[2::4], row[3::4] = r[2::4], r[1::4], r[0::4], r[3::4]
        else:
            row = bytearray(w * 3)
            row[0::3], row[1::3], row[2::3] = r[2::4], r[1::4], r[0::4]
        row += b"\0" * (stride - len(row))
        rows.append(bytes(row))
    bits = b"".join(rows)
    height = -h if top_down else h
    comp = 3 if (bitfields or v5) else 0
    if v5:
        hdr = struct.pack("<IiiHHIIiiII", 124, w, height, 1, bpp, comp, len(bits), 2835, 2835, 0, 0)
        hdr += struct.pack("<IIII", 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000)
        hdr += struct.pack("<I", 0x73524742)  # LCS_sRGB
        hdr += b"\0" * 36 + struct.pack("<III", 0, 0, 0)  # endpoints + gamma
        hdr += struct.pack("<IIII", 4, 0, 0, 0)  # intent, profile data/size, reserved
        assert len(hdr) == 124
        return hdr + bits
    hdr = struct.pack("<IiiHHIIiiII", 40, w, height, 1, bpp, comp, len(bits), 2835, 2835, 0, 0)
    masks = struct.pack("<III", 0x00FF0000, 0x0000FF00, 0x000000FF) if bitfields else b""
    return hdr + masks + bits


def decode_dib(data, is_file=False):
    """Strict decoder for BMP/DIB 24/32bpp BI_RGB/BI_BITFIELDS -> (w, h, rgba bytes, has_alpha_semantics)."""
    off, bfoff = 0, None
    if is_file:
        if data[:2] != b"BM":
            raise ValueError("no BM magic")
        bfoff = struct.unpack_from("<I", data, 10)[0]
        off = 14
    size, w, h, planes, bpp, comp = struct.unpack_from("<IiiHHI", data, off)
    topdown = h < 0
    h = abs(h)
    alpha_mask = 0
    masks = (0x00FF0000, 0x0000FF00, 0x000000FF)
    extra = 0
    if comp == 3:
        if size == 40:
            masks = struct.unpack_from("<III", data, off + 40)
            extra = 12
        else:
            masks = struct.unpack_from("<III", data, off + 40)
            alpha_mask = struct.unpack_from("<I", data, off + 52)[0]
    elif size >= 56 and comp == 0:
        pass
    pix_off = bfoff if is_file else off + size + extra
    stride = ((w * bpp + 31) // 32) * 4
    out = bytearray(w * h * 4)
    for y in range(h):
        sy = y if topdown else h - 1 - y
        row = data[pix_off + sy * stride: pix_off + sy * stride + w * (bpp // 8)]
        if len(row) < w * (bpp // 8):
            raise ValueError("truncated pixel data")
        o = y * w * 4
        if bpp == 32:
            out[o + 0:o + w * 4:4] = row[2::4]
            out[o + 1:o + w * 4:4] = row[1::4]
            out[o + 2:o + w * 4:4] = row[0::4]
            out[o + 3:o + w * 4:4] = row[3::4]
        elif bpp == 24:
            out[o + 0:o + w * 4:4] = row[2::3]
            out[o + 1:o + w * 4:4] = row[1::3]
            out[o + 2:o + w * 4:4] = row[0::3]
            out[o + 3:o + w * 4:4] = b"\xff" * w
        else:
            raise ValueError(f"bpp {bpp}")
    return w, h, bytes(out), dict(bpp=bpp, comp=comp, hdr=size, alpha_mask=alpha_mask)


def decode_any(data):
    """Decode received image bytes (BMP/DIB/PNG/TIFF) to RGBA via the strict DIB decoder or PIL."""
    if data[:2] == b"BM":
        w, h, rgba, info = decode_dib(data, True)
        return w, h, rgba, info
    if data[:8] == b"\x89PNG\r\n\x1a\n" or data[:4] in (b"II*\0", b"MM\0*"):
        im = Image.open(io.BytesIO(data)).convert("RGBA")
        return im.size[0], im.size[1], im.tobytes(), dict(fmt=Image.open(io.BytesIO(data)).format)
    # raw DIB
    w, h, rgba, info = decode_dib(data, False)
    return w, h, rgba, info


def compare_rgba(ref_img, w, h, rgba, check_alpha):
    ref = ref_img.convert("RGBA")
    if (w, h) != ref.size:
        return False, f"size {w}x{h} != {ref.size[0]}x{ref.size[1]}"
    r = ref.tobytes()
    if check_alpha:
        bad = sum(1 for i in range(0, len(r), 4) if r[i:i + 4] != rgba[i:i + 4])
    else:
        bad = sum(1 for i in range(0, len(r), 4) if r[i:i + 3] != rgba[i:i + 3])
    return bad == 0, f"{bad} px differ" + (" (rgba)" if check_alpha else " (rgb)")


# ------------------------------------------------------------------ HTML
def cf_html(fragment):
    """Windows CF_HTML ("HTML Format") as browsers/Office put it on the clipboard."""
    pre = "<html><body>\r\n<!--StartFragment-->"
    post = "<!--EndFragment-->\r\n</body></html>"
    hdr_tmpl = "Version:0.9\r\nStartHTML:{:010d}\r\nEndHTML:{:010d}\r\nStartFragment:{:010d}\r\nEndFragment:{:010d}\r\n"
    hlen = len(hdr_tmpl.format(0, 0, 0, 0))
    fb = fragment.encode()
    sh = hlen
    sf = sh + len(pre.encode())
    ef = sf + len(fb)
    eh = ef + len(post.encode())
    return hdr_tmpl.format(sh, eh, sf, ef).encode() + pre.encode() + fb + post.encode() + b"\0"


def parse_cf_html(data):
    s = data.split(b"\0", 1)[0]
    hdr = {}
    for line in s.split(b"\r\n")[:6]:
        if b":" in line:
            k, v = line.split(b":", 1)
            hdr[k.decode(errors="replace")] = v
    sf, ef = int(hdr["StartFragment"]), int(hdr["EndFragment"])
    return s[sf:ef].decode("utf-8", errors="replace")


def compare_rgba_premul_tolerant(ref_img, w, h, rgba):
    """For CF_DIB synthesized from PNG via a premultiplied decoder: alpha and
    opaque pixels must be exact, translucent colour channels within one
    premultiplied quantisation step (ceil(255/alpha))."""
    ref = ref_img.convert("RGBA").tobytes()
    if (w, h) != ref_img.size:
        return False, "size differs"
    bad = 0
    for i in range(0, len(ref), 4):
        a = ref[i + 3]
        if rgba[i + 3] != a:
            bad += 1
            continue
        if a == 0:
            continue
        tol = 0 if a == 255 else (255 + a - 1) // a
        if max(abs(ref[i + k] - rgba[i + k]) for k in range(3)) > tol:
            bad += 1
    return bad == 0, f"{bad} px outside premultiplication tolerance (alpha exact)"
