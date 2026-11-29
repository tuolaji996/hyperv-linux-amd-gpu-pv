/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * rawva-src.h: AVC444v2 test pictures (main + auxiliary NV12 views) built from a BGRX
 * screenshot with gnome-remote-desktop's own converter grd_avc_sw_convert_region()
 * (src/grd444/src/grd-avc-sw-utils.c, linked unchanged; GPL-2.0-or-later).
 *
 * Source spec:
 *   png:<file.png>:static               the screenshot, unchanged every frame
 *   png:<file.png>:scroll:<px>          left two thirds scrolled up px per frame (like
 *                                       helper444/tools/png2avc444), right third static
 *   png:<file.png>:box:<px>             a 384x256 box (a crop of the screenshot) moving
 *                                       px per frame over the static screenshot
 *   avc444:<file>                       pre-converted main+aux pairs (png2avc444 output);
 *                                       needs --size
 * Surface size: width aligned to 32, height aligned to 16 (grd's AVC surface size).
 */
#pragma once
#include <cairo/cairo.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "grd-avc-sw-utils.h"

typedef struct
{
  int mode;                 /* 0 static, 1 scroll, 2 box, 3 file */
  int px;
  uint32_t w, h, sw, sh, stride;
  uint8_t *img, *frame;
  FILE *file; long nfile;
  size_t pic_size;          /* one NV12 view */
  int cache_n; uint8_t **cache;   /* main+aux pairs cached by frame index (period cache_n) */
} Src;

static uint32_t src_align (uint32_t v, uint32_t a) { return v + (v % a ? a - v % a : 0); }

static int src_open (Src *s, const char *spec, int period, int file_w, int file_h)
{
  memset (s, 0, sizeof *s);
  char *dup = strdup (spec), *kind = strtok (dup, ":"), *path = strtok (NULL, ":");
  char *mode = strtok (NULL, ":"), *px = strtok (NULL, ":");
  if (!kind || !path) return -1;
  if (!strcmp (kind, "avc444"))
    {
      s->mode = 3; s->w = file_w; s->h = file_h;
      s->sw = src_align (file_w, 32); s->sh = src_align (file_h, 16);
      s->pic_size = (size_t) s->sw * s->sh * 3 / 2;
      s->file = fopen (path, "rb");
      if (!s->file) return -1;
      fseek (s->file, 0, SEEK_END);
      s->nfile = ftell (s->file) / (long) (2 * s->pic_size);
    }
  else
    {
      cairo_surface_t *png = cairo_image_surface_create_from_png (path);
      if (cairo_surface_status (png) != CAIRO_STATUS_SUCCESS) return -1;
      s->w = cairo_image_surface_get_width (png);
      s->h = cairo_image_surface_get_height (png);
      s->stride = cairo_image_surface_get_stride (png);
      s->img = malloc ((size_t) s->stride * s->h);
      memcpy (s->img, cairo_image_surface_get_data (png), (size_t) s->stride * s->h);
      s->frame = malloc ((size_t) s->stride * s->h);
      s->sw = src_align (s->w, 32); s->sh = src_align (s->h, 16);
      s->pic_size = (size_t) s->sw * s->sh * 3 / 2;
      s->mode = !mode || !strcmp (mode, "static") ? 0 : !strcmp (mode, "scroll") ? 1 : 2;
      s->px = px ? atoi (px) : 3;
    }
  s->cache_n = period > 0 ? period : 1;
  s->cache = calloc (s->cache_n, sizeof (uint8_t *));
  free (dup);
  return 0;
}

static void src_render (Src *s, int i)
{
  uint32_t y;
  memcpy (s->frame, s->img, (size_t) s->stride * s->h);
  if (s->mode == 1)
    {
      uint32_t left = (s->w * 2 / 3) * 4;
      for (y = 0; y < s->h; ++y)
        memcpy (s->frame + (size_t) y * s->stride,
                s->img + (size_t) ((y + (uint32_t) i * s->px) % s->h) * s->stride, left);
    }
  else if (s->mode == 2)
    {
      const uint32_t bw = 384, bh = 256;
      uint32_t range_x = s->w - bw, range_y = s->h - bh;
      uint32_t tx = (uint32_t) i * s->px % (2 * range_x), ty = (uint32_t) i * s->px / 2 % (2 * range_y);
      uint32_t bx = tx < range_x ? tx : 2 * range_x - tx, by = ty < range_y ? ty : 2 * range_y - ty;
      /* box content: the region at (1290, 280) (colour patches / gradients in the test shots) */
      for (y = 0; y < bh; ++y)
        memcpy (s->frame + (size_t) (by + y) * s->stride + bx * 4,
                s->img + (size_t) (280 + y) * s->stride + 1290 * 4, bw * 4);
    }
}

/* Render frame i (main view, then aux view at + pic_size) into pair. */
static void src_make (Src *s, int i, uint8_t *pair)
{
  if (s->mode == 3)
    {
      fseek (s->file, (long) (i % s->nfile) * 2 * (long) s->pic_size, SEEK_SET);
      if (fread (pair, 1, 2 * s->pic_size, s->file) != 2 * s->pic_size) fprintf (stderr, "short read\n");
      return;
    }
  GrdAvcSwNV12View mv = { pair, pair + (size_t) s->sw * s->sh, s->sw, s->sw };
  uint8_t *aux = pair + s->pic_size;
  GrdAvcSwNV12View av = { aux, aux + (size_t) s->sw * s->sh, s->sw, s->sw };
  cairo_rectangle_int_t all = { 0, 0, (int) s->w, (int) s->h };
  cairo_region_t *region = cairo_region_create_rectangle (&all);
  memset (pair, 0, 2 * s->pic_size);
  grd_avc_sw_init_views (&mv, &av, s->sh);
  src_render (s, i);
  grd_avc_sw_convert_region (s->frame, s->stride, s->w, s->h, s->sw, region, &mv, &av);
  cairo_region_destroy (region);
}

/* Frame i of a source with period cache_n (cached). Main view; aux view at + pic_size. */
static const uint8_t *src_get (Src *s, int i)
{
  int k = i % s->cache_n;
  if (!s->cache[k])
    {
      s->cache[k] = malloc (2 * s->pic_size);
      src_make (s, k, s->cache[k]);
    }
  return s->cache[k];
}
