/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <glib.h>
#include <cairo.h>
#include <string.h>
#include <stdint.h>
typedef struct
{
  const uint8_t *data;
  uint32_t size;
  uint32_t offset;
} PngReadContext;

static cairo_status_t
read_png_from_memory (void          *user_data,
                      unsigned char *data,
                      unsigned int   length)
{
  PngReadContext *ctx = user_data;

  if (length > ctx->size - ctx->offset)
    return CAIRO_STATUS_READ_ERROR;

  memcpy (data, ctx->data + ctx->offset, length);
  ctx->offset += length;

  return CAIRO_STATUS_SUCCESS;
}

/* Largest image converted to CF_DIB: 64 Mpx, i.e. 256 MiB of 32 bpp data */
#define MAX_PNG_TO_DIB_PIXELS (64 * 1024 * 1024)

static gboolean
png_size_is_acceptable (const uint8_t *src_data,
                        uint32_t       src_size)
{
  static const uint8_t png_signature[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
  uint32_t width;
  uint32_t height;

  /* Signature, then the IHDR chunk: length, "IHDR", width, height (big endian) */
  if (src_size < 24 ||
      memcmp (src_data, png_signature, sizeof (png_signature)) != 0 ||
      memcmp (src_data + 12, "IHDR", 4) != 0)
    return FALSE;

  memcpy (&width, src_data + 16, sizeof (width));
  memcpy (&height, src_data + 20, sizeof (height));
  width = GUINT32_FROM_BE (width);
  height = GUINT32_FROM_BE (height);

  return width > 0 && height > 0 &&
         (uint64_t) width * height <= MAX_PNG_TO_DIB_PIXELS;
}

/**
 * Decodes PNG data and returns it as CF_DIB: a BITMAPINFOHEADER followed by
 * bottom-up 32 bpp BI_RGB rows (BGRA, not premultiplied).
 */
static uint8_t *
convert_png_to_dib (const uint8_t *src_data,
                    uint32_t       src_size,
                    uint32_t      *dst_size)
{
  PngReadContext ctx = { .data = src_data, .size = src_size };
  cairo_surface_t *surface;
  cairo_format_t format;
  const uint8_t *src_pixels;
  uint8_t *dst_data;
  uint8_t *dst;
  int width, height, src_stride;
  uint64_t image_size;
  int x, y;

  *dst_size = 0;

  /* Check the dimensions before cairo allocates the decoded image */
  if (!png_size_is_acceptable (src_data, src_size))
    return NULL;

  surface = cairo_image_surface_create_from_png_stream (read_png_from_memory,
                                                        &ctx);
  if (cairo_surface_status (surface) != CAIRO_STATUS_SUCCESS)
    {
      cairo_surface_destroy (surface);
      return NULL;
    }

  format = cairo_image_surface_get_format (surface);
  if (format != CAIRO_FORMAT_ARGB32 && format != CAIRO_FORMAT_RGB24)
    {
      /* E.g. 16 bit PNGs, which cairo loads as floating point formats */
      cairo_surface_t *argb32_surface;
      cairo_t *cr;

      argb32_surface = cairo_image_surface_create (
        CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width (surface),
        cairo_image_surface_get_height (surface));
      cr = cairo_create (argb32_surface);
      cairo_set_operator (cr, CAIRO_OPERATOR_SOURCE);
      cairo_set_source_surface (cr, surface, 0, 0);
      cairo_paint (cr);
      cairo_destroy (cr);
      cairo_surface_destroy (surface);
      surface = argb32_surface;
      format = CAIRO_FORMAT_ARGB32;
    }

  cairo_surface_flush (surface);
  width = cairo_image_surface_get_width (surface);
  height = cairo_image_surface_get_height (surface);
  src_stride = cairo_image_surface_get_stride (surface);
  src_pixels = cairo_image_surface_get_data (surface);

  if (cairo_surface_status (surface) != CAIRO_STATUS_SUCCESS ||
      !src_pixels || width <= 0 || height <= 0 ||
      (uint64_t) width * height > MAX_PNG_TO_DIB_PIXELS)
    {
      cairo_surface_destroy (surface);
      return NULL;
    }
  /* At most 256 MiB, so this and 40 + image_size fit into uint32_t */
  image_size = (uint64_t) width * height * 4;
  if ((size_t) src_stride < (size_t) width * 4)
    {
      cairo_surface_destroy (surface);
      return NULL;
    }

  dst_data = g_malloc0 (40 + image_size);
  dst = dst_data;
  /* BITMAPINFOHEADER */
  *(uint32_t *) (dst + 0) = GUINT32_TO_LE (40);
  *(int32_t *) (dst + 4) = GINT32_TO_LE (width);
  *(int32_t *) (dst + 8) = GINT32_TO_LE (height);
  *(uint16_t *) (dst + 12) = GUINT16_TO_LE (1);
  *(uint16_t *) (dst + 14) = GUINT16_TO_LE (32);
  *(uint32_t *) (dst + 16) = GUINT32_TO_LE (0); /* BI_RGB */
  *(uint32_t *) (dst + 20) = GUINT32_TO_LE ((uint32_t) image_size);
  *(int32_t *) (dst + 24) = GINT32_TO_LE (2835);
  *(int32_t *) (dst + 28) = GINT32_TO_LE (2835);
  dst += 40;

  for (y = height - 1; y >= 0; --y)
    {
      const uint32_t *src_row = (const uint32_t *) (src_pixels + (size_t) y * src_stride);

      for (x = 0; x < width; ++x)
        {
          uint32_t pixel = src_row[x];
          uint8_t a = format == CAIRO_FORMAT_ARGB32 ? pixel >> 24 : 0xFF;
          uint8_t r = pixel >> 16;
          uint8_t g = pixel >> 8;
          uint8_t b = pixel;

          if (a != 0xFF && a != 0)
            {
              r = (r * 255 + a / 2) / a;
              g = (g * 255 + a / 2) / a;
              b = (b * 255 + a / 2) / a;
            }

          *dst++ = b;
          *dst++ = g;
          *dst++ = r;
          *dst++ = a;
        }
    }

  cairo_surface_destroy (surface);
  *dst_size = 40 + (uint32_t) image_size;

  return dst_data;
}


#include <stdio.h>
int main (int argc, char **argv)
{
  gchar *data; gsize len; uint32_t out = 0;
  g_file_get_contents (argv[1], &data, &len, NULL);
  uint8_t *dib = convert_png_to_dib ((uint8_t *) data, len, &out);
  printf ("%s -> %s %u bytes\n", argv[1], dib ? "OK" : "FAIL(clean)", out);
  if (dib && argc > 2) g_file_set_contents (argv[2], (char *) dib, out, NULL);
  g_free (dib); g_free (data);
  return 0;
}
