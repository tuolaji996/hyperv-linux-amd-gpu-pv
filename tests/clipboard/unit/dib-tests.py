#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the patched GRD DIB converter loaded as a shared library."""

import ctypes
import io
import struct
import sys
import unittest
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "harness"))
from payloads import dib_bytes


library = ctypes.CDLL(sys.argv.pop(1))
library.g_free.argtypes = (ctypes.c_void_p,)
library.g_free.restype = None
for name in ("grd_clipboard_dib_to_png", "grd_clipboard_dib_to_bmp"):
    function = getattr(library, name)
    function.argtypes = (ctypes.c_char_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32))
    function.restype = ctypes.c_void_p


def convert(raw, extension="png"):
    size = ctypes.c_uint32()
    data = getattr(library, f"grd_clipboard_dib_to_{extension}")(raw, len(raw), ctypes.byref(size))
    if data is None:
        if size.value != 0:
            raise AssertionError("Rejection left a nonzero result size")
        return None
    try:
        return ctypes.string_at(data, size.value)
    finally:
        library.g_free(data)


def bitmap16(masks, pixel):
    compression = 3 if masks else 0
    header = struct.pack("<IiiHHIIiiII", 40, 1, 1, 1, 16, compression, 4, 0, 0, 0, 0)
    if masks:
        header += struct.pack("<III", *masks)
    return header + struct.pack("<HH", pixel, 0)


class DIBTests(unittest.TestCase):
    @staticmethod
    def decoded(raw):
        return Image.open(io.BytesIO(convert(raw))).convert("RGBA")

    def test_padding_and_row_order(self):
        image = Image.new("RGBA", (3, 2))
        image.putdata([(1, 2, 3, 255), (4, 5, 6, 255), (7, 8, 9, 255),
                       (10, 11, 12, 255), (13, 14, 15, 255), (16, 17, 18, 255)])
        for bpp in (24, 32):
            for top_down in (False, True):
                with self.subTest(bpp=bpp, top_down=top_down):
                    raw = dib_bytes(image, bpp, top_down=top_down)
                    self.assertEqual(self.decoded(raw).tobytes(), image.tobytes())

    def test_v5_alpha_and_bmp_header(self):
        image = Image.new("RGBA", (2, 1))
        image.putdata([(255, 127, 0, 128), (255, 255, 255, 0)])
        raw = dib_bytes(image, v5=True)
        output = self.decoded(raw)
        self.assertEqual(output.getpixel((0, 0)), (255, 128, 0, 128))
        self.assertEqual(output.getpixel((1, 0)), (0, 0, 0, 0))
        self.assertEqual(self.decoded(dib_bytes(image)).getpixel((0, 0)), (255, 127, 0, 255))
        bmp = convert(raw, "bmp")
        self.assertEqual(bmp[:2], b"BM")
        self.assertEqual(struct.unpack_from("<I", bmp, 10)[0], 14 + 124)
        self.assertEqual(bmp[14:], raw)

    def test_bi_rgb_v5_srgb_alpha(self):
        image = Image.new("RGBA", (1, 1), (255, 127, 0, 128))
        raw = bytearray(dib_bytes(image, v5=True))
        struct.pack_into("<I", raw, 16, 0)
        self.assertEqual(self.decoded(bytes(raw)).getpixel((0, 0)), (255, 128, 0, 128))

    def test_all_zero_alpha_is_opaque(self):
        # GDI and screenshot DIBs leave the fourth byte at 0: must not become transparent.
        image = Image.new("RGBA", (2, 1))
        image.putdata([(255, 127, 0, 0), (10, 20, 30, 0)])
        for compression in (0, 3):  # BI_RGB with sRGB colour space, BI_BITFIELDS with an alpha mask
            with self.subTest(compression=compression):
                raw = bytearray(dib_bytes(image, v5=True))
                struct.pack_into("<I", raw, 16, compression)
                output = self.decoded(bytes(raw))
                self.assertEqual(output.getpixel((0, 0)), (255, 127, 0, 255))
                self.assertEqual(output.getpixel((1, 0)), (10, 20, 30, 255))

    def test_size_image_may_be_over_reported(self):
        raw = bytearray(dib_bytes(Image.new("RGB", (3, 1), (1, 2, 3)), 24))
        struct.pack_into("<I", raw, 20, 64)  # biSizeImage larger than the 12 pixel bytes
        self.assertEqual(self.decoded(bytes(raw)).getpixel((0, 0)), (1, 2, 3, 255))

    def test_rgb_565_and_555(self):
        cases = [
            ((0xF800, 0x07E0, 0x001F), 0x07E0, (0, 255, 0, 255)),
            ((0x7C00, 0x03E0, 0x001F), 0x7C00, (255, 0, 0, 255)),
            (None, 0x001F, (0, 0, 255, 255)),
        ]
        for masks, pixel, expected in cases:
            with self.subTest(masks=masks):
                self.assertEqual(self.decoded(bitmap16(masks, pixel)).getpixel((0, 0)), expected)

    def test_reject_invalid_headers(self):
        good = dib_bytes(Image.new("RGB", (3, 1)), v5=True)
        invalid = [good[:39], good[:-1], bitmap16((0xF800, 0x07E0, 0x07FF), 0)]
        for offset, value in [(0, 256), (4, 0x7fffffff), (8, 0x80000000), (16, 1),
                              (20, 1), (32, 0xffffffff), (40, 0x5), (56, 0xffffffff),
                              (108, 16), (112, 1), (116, 0xffffffff), (120, 1)]:
            raw = bytearray(good)
            struct.pack_into("<I", raw, offset, value)
            invalid.append(bytes(raw))
        for i, raw in enumerate(invalid):
            with self.subTest(i=i):
                self.assertIsNone(convert(raw))
                self.assertIsNone(convert(raw, "bmp"))

    def test_4k(self):
        image = Image.new("RGBA", (3840, 2160), (32, 64, 128, 255))
        output = self.decoded(dib_bytes(image, v5=True, top_down=True))
        self.assertEqual(output.size, image.size)
        self.assertEqual(output.getpixel((3839, 2159)), (32, 64, 128, 255))


if __name__ == "__main__":
    unittest.main()
