/* SPDX-License-Identifier: GPL-2.0-or-later
 * vaenc-core.c: raw libva H.264 encoder with per-view reference management for
 * AVC444v2. See vaenc-core.h for the reference schemes.
 *
 * Copyright (C) 2026 tuolaji996 and contributors
 *
 * The VA parameter buffer setup follows gnome-remote-desktop's
 * src/grd-encode-session-vaapi.c (Copyright (C) 2024 Pascal Nowack,
 * GPL-2.0-or-later).
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the Free
 * Software Foundation; either version 2 of the License, or (at your option)
 * any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
 * more details.
 */
#define _GNU_SOURCE
#include "vaenc-core.h"

#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <va/va_drm.h>
#include <va/va_enc_h264.h>

#define MAX_FRAME_NUM (1 << VENC_LOG2_MAX_FRAME_NUM)

static double
now_ms (void)
{
  struct timespec ts;

  clock_gettime (CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

static int
fail (Venc *v, int code, const char *fmt, ...)
{
  va_list ap;

  va_start (ap, fmt);
  vsnprintf (v->error, sizeof v->error, fmt, ap);
  va_end (ap);
  return code;
}

#define VA_TRY(v, call, code) \
  do { \
    VAStatus _s = (call); \
    if (_s != VA_STATUS_SUCCESS) \
      return fail ((v), (code), "%s: %s (%d)", #call, vaErrorStr (_s), _s); \
  } while (0)

const char *
venc_scheme_name (int scheme)
{
  switch (scheme)
    {
    case VENC_SCHEME_SINGLE: return "single reference";
    case VENC_SCHEME_ST_PAIR: return "per-view, two short-term references";
    case VENC_SCHEME_AUX_LT: return "per-view, aux long-term reference";
    case VENC_SCHEME_AUX_LT_NOMOD: return "aux long-term, no list modification";
    }
  return "unknown";
}

/* Rec. ITU-T H.264 Table A-1: MaxMBPS, MaxFS, MaxDpbMbs */
static const struct { int level, max_mbps, max_fs, max_dpb_mbs; } level_limits[] = {
  { 30, 40500, 1620, 8100 }, { 31, 108000, 3600, 18000 }, { 32, 216000, 5120, 20480 },
  { 40, 245760, 8192, 32768 }, { 42, 522240, 8704, 34816 }, { 50, 589824, 22080, 110400 },
  { 51, 983040, 36864, 184320 }, { 52, 2073600, 36864, 184320 },
  { 60, 4177920, 139264, 696320 }, { 61, 8355840, 139264, 696320 },
  { 62, 16711680, 139264, 696320 },
};

static int
choose_level (int width_mbs, int height_mbs, int fps, int max_refs)
{
  long fs = (long) width_mbs * height_mbs;

  for (size_t i = 0; i < sizeof level_limits / sizeof level_limits[0]; ++i)
    {
      long max_dim = 1;

      while ((max_dim + 1) * (max_dim + 1) <= 8L * level_limits[i].max_fs)
        max_dim++;
      if (fs * fps <= level_limits[i].max_mbps && fs <= level_limits[i].max_fs &&
          width_mbs <= max_dim && height_mbs <= max_dim &&
          fs * max_refs <= level_limits[i].max_dpb_mbs)
        return level_limits[i].level;
    }
  return 0;
}

int
venc_open (Venc *v, const char *render_node, int width, int height, int fps,
           int n_views, int qp, int scheme)
{
  VASurfaceID all[1 + VENC_N_RECON];
  int major, minor;

  memset (v, 0, sizeof *v);
  v->drm_fd = -1;
  v->width = width;
  v->height = height;
  v->fps = fps > 0 ? fps : 60;
  v->n_views = n_views == 2 ? 2 : 1;
  v->qp = qp;
  v->scheme = scheme;
  v->max_long_term_frame_idx = -1;
#ifdef VENC_TESTING
  v->upload_sync = VENC_UPLOAD_SYNC_GETIMAGE;
#endif
  v->self_check = 1;

  if (scheme < 0 || scheme >= VENC_N_SCHEMES)
    return fail (v, -1, "unknown reference scheme %d", scheme);
  if (width < 16 || height < 16 || width % 16 || height % 16)
    return fail (v, -1, "size %dx%d is not a multiple of 16", width, height);
  v->max_refs = scheme == VENC_SCHEME_SINGLE ? 1 : 2;
  /*
   * Picture rate = fps * views: 1920x1088 at 60 Hz with AVC444v2 needs
   * 8160 MBs * 120 = 979,200 MB/s -> level 5.1 (AVC420: 489,600 -> 4.2);
   * 2560x1440: 1,728,000 -> 5.2 (AVC420: 864,000 -> 5.1). MaxDpbMbs is far
   * above 2 frames at these levels.
   */
  v->level_idc = choose_level (width / 16, height / 16, v->fps * v->n_views, v->max_refs);
  if (!v->level_idc)
    return fail (v, -20, "no H.264 level for %dx%d at %d pictures/s", width, height,
                 v->fps * v->n_views);

  v->drm_fd = open (render_node, O_RDWR | O_CLOEXEC);
  if (v->drm_fd < 0)
    return fail (v, -2, "open %s: %m", render_node);
  v->dpy = vaGetDisplayDRM (v->drm_fd);
  if (!v->dpy)
    return fail (v, -2, "vaGetDisplayDRM failed");
  VA_TRY (v, vaInitialize (v->dpy, &major, &minor), -2);

  int max_w = 0, max_h = 0;
  if (venc_query_max_size (v, &max_w, &max_h) == 0 && (width > max_w || height > max_h))
    return fail (v, -20, "size %dx%d exceeds the encoder limit %dx%d", width, height, max_w, max_h);

  VAConfigAttrib attr[3] = {
    { VAConfigAttribRTFormat, VA_RT_FORMAT_YUV420 },
    { VAConfigAttribRateControl, VA_RC_CQP },
    { VAConfigAttribEncPackedHeaders,
      VA_ENC_PACKED_HEADER_SEQUENCE | VA_ENC_PACKED_HEADER_PICTURE | VA_ENC_PACKED_HEADER_SLICE },
  };
  VA_TRY (v, vaCreateConfig (v->dpy, VAProfileH264High, VAEntrypointEncSlice, attr, 3,
                             &v->config), -3);

  VASurfaceAttrib sa = {
    .type = VASurfaceAttribPixelFormat, .flags = VA_SURFACE_ATTRIB_SETTABLE,
    .value = { .type = VAGenericValueTypeInteger, .value.i = VA_FOURCC_NV12 },
  };
  VA_TRY (v, vaCreateSurfaces (v->dpy, VA_RT_FORMAT_YUV420, width, height, all,
                               1 + VENC_N_RECON, &sa, 1), -4);
  v->src_surface = all[0];
  memcpy (v->recon, all + 1, sizeof v->recon);
  VA_TRY (v, vaCreateContext (v->dpy, v->config, width, height, VA_PROGRESSIVE, all,
                              1 + VENC_N_RECON, &v->context), -5);
  v->coded_size = (size_t) (width / 16) * (height / 16) * 400 + 4096;
  VA_TRY (v, vaCreateBuffer (v->dpy, v->context, VAEncCodedBufferType, v->coded_size, 1,
                             NULL, &v->coded), -6);

  VAImageFormat fmt = { .fourcc = VA_FOURCC_NV12, .byte_order = VA_LSB_FIRST, .bits_per_pixel = 12 };
  VA_TRY (v, vaCreateImage (v->dpy, &fmt, 16, 16, &v->sync_image), -7);
  v->have_sync_image = 1;

  v->out_cap = v->coded_size;
  v->out = malloc (v->out_cap);
  if (!v->out)
    return fail (v, -7, "out of memory");
  return 0;
}

int
venc_query_max_size (Venc *v, int *max_width, int *max_height)
{
  VAConfigAttrib a[2] = { { VAConfigAttribMaxPictureWidth, 0 }, { VAConfigAttribMaxPictureHeight, 0 } };

  if (vaGetConfigAttributes (v->dpy, VAProfileH264High, VAEntrypointEncSlice, a, 2) !=
      VA_STATUS_SUCCESS ||
      a[0].value == VA_ATTRIB_NOT_SUPPORTED || a[1].value == VA_ATTRIB_NOT_SUPPORTED)
    return -1;
  *max_width = (int) a[0].value;
  *max_height = (int) a[1].value;
  return 0;
}

static int
do_upload (Venc *v, const uint8_t *nv12, int stride)
{
  VAImage img;
  void *p;
  uint8_t *dst;

  VA_TRY (v, vaDeriveImage (v->dpy, v->src_surface, &img), -11);
  if (vaMapBuffer (v->dpy, img.buf, &p) != VA_STATUS_SUCCESS)
    {
      vaDestroyImage (v->dpy, img.image_id);
      return fail (v, -11, "vaMapBuffer (derived image) failed");
    }
  dst = p;
  for (int y = 0; y < v->height; ++y)
    memcpy (dst + img.offsets[0] + (size_t) y * img.pitches[0], nv12 + (size_t) y * stride, v->width);
  const uint8_t *uv = nv12 + (size_t) stride * v->height;
  for (int y = 0; y < v->height / 2; ++y)
    memcpy (dst + img.offsets[1] + (size_t) y * img.pitches[1], uv + (size_t) y * stride, v->width);
  VAStatus s1 = vaUnmapBuffer (v->dpy, img.buf);
  VAStatus s2 = vaDestroyImage (v->dpy, img.image_id);
  if (s1 != VA_STATUS_SUCCESS || s2 != VA_STATUS_SUCCESS)
    return fail (v, -11, "unmapping the derived image failed");

  /*
   * Mesa 26.0.x: vaUnmapBuffer of a derived image copies the staging data into
   * the surface on the 3D/copy queue and flushes it without a fence. The d3d12
   * encoder only makes its queue wait for that context when the current batch
   * still references the source surface, which it no longer does after the
   * flush. The encoder can therefore read the surface before the copy landed
   * (a stale input picture; Mesa 26.0.8 src/gallium/frontends/va/buffer.c
   * vlVaUnmapBuffer and d3d12_video_enc.cpp d3d12_video_encoder_encode_bitstream,
   * inferred from the source, not reproduced). Reading back a few pixels maps
   * the surface for reading, which waits until the copy has completed.
   */
#ifdef VENC_TESTING
  if (v->upload_sync == VENC_UPLOAD_SYNC_GETIMAGE)
#endif
    VA_TRY (v, vaGetImage (v->dpy, v->src_surface, 0, 0, 16, 16, v->sync_image.image_id), -12);
  return 0;
}

int
venc_upload (Venc *v, const uint8_t *nv12, int stride)
{
#ifdef VENC_TESTING
  if (v->provoke_race)
    {
      v->pending_src = nv12;
      v->pending_stride = stride;
      return 0;
    }
#endif
  return do_upload (v, nv12, stride);
}

/* ---- reference model (Rec. ITU-T H.264 8.2.4 / 8.2.5, frames only) ---- */

static int
pic_num (const VencRef *r, int cur_frame_num)
{
  if (r->long_term)
    return r->long_term_frame_idx;
  return r->frame_num > cur_frame_num ? r->frame_num - MAX_FRAME_NUM : r->frame_num;
}

static int
n_refs (const Venc *v)
{
  int n = 0;

  for (int i = 0; i < VENC_MAX_REFS; ++i)
    n += v->dpb[i].valid;
  return n;
}

/* Initial RefPicList0 of a P slice: short-term by descending PicNum, then long-term ascending */
static int
default_list0 (const Venc *v, int cur_frame_num, int *list)
{
  int n = 0;

  for (int pass = 0; pass < 2; ++pass)
    {
      int start = n;

      for (int i = 0; i < VENC_MAX_REFS; ++i)
        if (v->dpb[i].valid && v->dpb[i].long_term == pass)
          list[n++] = i;
      for (int a = start; a < n; ++a)
        for (int b = a + 1; b < n; ++b)
          {
            int pa = pic_num (&v->dpb[list[a]], cur_frame_num);
            int pb = pic_num (&v->dpb[list[b]], cur_frame_num);
            if (pass == 0 ? pb > pa : pb < pa)
              {
                int t = list[a];
                list[a] = list[b];
                list[b] = t;
              }
          }
    }
  return n;
}

static int
find_short_term (const Venc *v, int pic_num_x, int cur_frame_num)
{
  for (int i = 0; i < VENC_MAX_REFS; ++i)
    if (v->dpb[i].valid && !v->dpb[i].long_term && pic_num (&v->dpb[i], cur_frame_num) == pic_num_x)
      return i;
  return -1;
}

static int
find_long_term (const Venc *v, int idx)
{
  for (int i = 0; i < VENC_MAX_REFS; ++i)
    if (v->dpb[i].valid && v->dpb[i].long_term && v->dpb[i].long_term_frame_idx == idx)
      return i;
  return -1;
}

/* Applies the marking of a non-IDR reference picture exactly as a decoder does */
static int
apply_marking (Venc *v, const VencSlice *s, VencRef cur)
{
  int cur_frame_num = s->frame_num;
  int i;

  if (s->n_mmco == 0)
    {
      int n_st = 0, n_lt = 0, oldest = -1;

      for (i = 0; i < VENC_MAX_REFS; ++i)
        {
          if (!v->dpb[i].valid)
            continue;
          if (v->dpb[i].long_term)
            n_lt++;
          else
            {
              n_st++;
              if (oldest < 0 || pic_num (&v->dpb[i], cur_frame_num) < pic_num (&v->dpb[oldest], cur_frame_num))
                oldest = i;
            }
        }
      if (n_st + n_lt == v->max_refs)
        {
          if (oldest < 0)
            return fail (v, -30, "sliding window without short-term picture");
          v->dpb[oldest].valid = 0;
        }
    }
  for (int k = 0; k < s->n_mmco; ++k)
    {
      const VencMmco *m = &s->mmco[k];

      switch (m->op)
        {
        case 1:
          i = find_short_term (v, cur_frame_num - (int) (m->a + 1), cur_frame_num);
          if (i < 0)
            return fail (v, -31, "MMCO 1: no short-term picture");
          v->dpb[i].valid = 0;
          break;
        case 2:
          i = find_long_term (v, (int) m->a);
          if (i < 0)
            return fail (v, -31, "MMCO 2: no long-term picture");
          v->dpb[i].valid = 0;
          break;
        case 4:
          v->max_long_term_frame_idx = (int) m->a - 1;
          for (i = 0; i < VENC_MAX_REFS; ++i)
            if (v->dpb[i].valid && v->dpb[i].long_term &&
                v->dpb[i].long_term_frame_idx > v->max_long_term_frame_idx)
              v->dpb[i].valid = 0;
          break;
        case 6:
          if ((int) m->a > v->max_long_term_frame_idx)
            return fail (v, -31, "MMCO 6: index above MaxLongTermFrameIdx");
          i = find_long_term (v, (int) m->a);
          if (i >= 0)
            v->dpb[i].valid = 0;
          cur.long_term = 1;
          cur.long_term_frame_idx = (int) m->a;
          break;
        default:
          return fail (v, -31, "MMCO %d not modelled", m->op);
        }
    }
  for (i = 0; i < VENC_MAX_REFS && v->dpb[i].valid; ++i)
    ;
  if (i == VENC_MAX_REFS)
    return fail (v, -32, "reference model overflow");
  v->dpb[i] = cur;
  for (int k = 0; k < VENC_MAX_REFS; ++k)
    if (k != i && v->dpb[k].valid && !v->dpb[k].long_term &&
        cur_frame_num - pic_num (&v->dpb[k], cur_frame_num) >= MAX_FRAME_NUM - 1)
      return fail (v, -32, "short-term picture frame_num %d would be reused (current %d)",
                   v->dpb[k].frame_num, cur_frame_num);
  if (n_refs (v) > v->max_refs)
    return fail (v, -32, "%d reference frames exceed max_num_ref_frames %d", n_refs (v), v->max_refs);
  return 0;
}

/* ---- self-check of the slice header the driver wrote ---- */

typedef struct
{
  uint8_t buf[192];
  size_t n, bit;
  int overrun;
} VencBr;

static uint32_t
br_u (VencBr *b, int bits)
{
  uint32_t v = 0;

  for (int i = 0; i < bits; ++i)
    {
      if (b->bit >= b->n * 8)
        {
          b->overrun = 1;
          return 0;
        }
      v = (v << 1) | ((b->buf[b->bit >> 3] >> (7 - (b->bit & 7))) & 1);
      b->bit++;
    }
  return v;
}

static uint32_t
br_ue (VencBr *b)
{
  int zeros = 0;

  while (!b->overrun && br_u (b, 1) == 0)
    if (++zeros > 31)
      {
        b->overrun = 1;
        return 0;
      }
  return (uint32_t) ((1ull << zeros) - 1 + br_u (b, zeros));
}

/*
 * The AMD D3D12 driver writes the slice header itself from what Mesa parsed
 * out of the packed header (it silently dropped modification_of_pic_nums_idc
 * 0, for example). Parse the header of the coded picture up to
 * dec_ref_pic_marking and compare it with what was requested, so that a
 * driver that drops or changes reference syntax fails the picture instead of
 * producing a stream that decodes against the wrong reference. Cost: one scan
 * for start codes and ~20 bytes of bit reading per picture.
 */
static int
check_output (Venc *v, const VencSlice *si, int expect_frame_num)
{
  const uint8_t *o = v->out;
  size_t len = v->out_len, i = 0;
  int have_sps = 0;

  while (i + 3 < len)
    {
      if (!(o[i] == 0 && o[i + 1] == 0 && o[i + 2] == 1))
        {
          i++;
          continue;
        }
      i += 3;
      int nri = (o[i] >> 5) & 3, type = o[i] & 0x1f;
      if (type == 7)
        have_sps = 1;
      if (type != 1 && type != 5)
        continue;

      VencBr b = { .n = 0 };
      int zeros = 0;
      for (size_t k = i + 1; k < len && b.n < sizeof b.buf; ++k)
        {
          if (zeros >= 2 && o[k] == 3)
            {
              zeros = 0;
              continue;
            }
          b.buf[b.n++] = o[k];
          zeros = o[k] == 0 ? zeros + 1 : 0;
        }

#define CHECK(cond, ...) do { if (!(cond)) return fail (v, -18, "self-check: " __VA_ARGS__); } while (0)
      CHECK (type == (si->idr ? 5 : 1), "nal_unit_type %d, IDR %d requested", type, si->idr);
      CHECK (!si->idr || have_sps, "IDR picture without SPS");
      CHECK ((nri != 0) == (si->nal_ref_idc != 0), "nal_ref_idc %d", nri);
      CHECK (br_ue (&b) == 0, "first_mb_in_slice");
      uint32_t slice_type = br_ue (&b) % 5;
      CHECK ((int) slice_type == si->slice_type, "slice_type %u, %d requested", slice_type, si->slice_type);
      br_ue (&b);                                                  /* pps id */
      uint32_t frame_num = br_u (&b, si->log2_max_frame_num);
      CHECK ((int) frame_num == expect_frame_num, "frame_num %u, %d requested", frame_num, expect_frame_num);
      if (si->idr)
        br_ue (&b);                                                /* idr_pic_id */
      if (si->slice_type == 0)
        {
          if (br_u (&b, 1))
            CHECK (br_ue (&b) == 0, "more than one active reference");
          int n_mod = 0;
          if (br_u (&b, 1))
            for (;;)
              {
                uint32_t idc = br_ue (&b);
                if (idc == 3 || b.overrun)
                  break;
                uint32_t value = br_ue (&b);
                CHECK (n_mod < si->n_mod && si->mod[n_mod].idc == (int) idc && si->mod[n_mod].value == value,
                       "list modification %d: idc %u value %u differs", n_mod, idc, value);
                n_mod++;
              }
          CHECK (n_mod == si->n_mod, "%d list modifications, %d requested", n_mod, si->n_mod);
        }
      if (nri)
        {
          if (si->idr)
            {
              br_u (&b, 1);                                        /* no_output_of_prior_pics */
              CHECK (br_u (&b, 1) == 0, "long_term_reference_flag set");
            }
          else
            {
              int n_mmco = 0;
              if (br_u (&b, 1))
                for (;;)
                  {
                    uint32_t op = br_ue (&b), a = 0, c = 0;
                    if (op == 0 || b.overrun)
                      break;
                    if (op == 1 || op == 2 || op == 3 || op == 4 || op == 6)
                      a = br_ue (&b);
                    if (op == 3)
                      c = br_ue (&b);
                    CHECK (n_mmco < si->n_mmco && si->mmco[n_mmco].op == (int) op &&
                           si->mmco[n_mmco].a == a && (op != 3 || si->mmco[n_mmco].b == c),
                           "MMCO %d: op %u value %u differs", n_mmco, op, a);
                    n_mmco++;
                  }
              CHECK (n_mmco == si->n_mmco, "%d MMCOs, %d requested", n_mmco, si->n_mmco);
            }
        }
      CHECK (!b.overrun, "slice header truncated");
#undef CHECK
      return 0;
    }
  return fail (v, -18, "self-check: no slice NAL unit in the output");
}

static void
fill_va_picture (VAPictureH264 *p, const VencRef *r)
{
  p->picture_id = r->surface;
  p->frame_idx = r->long_term ? r->long_term_frame_idx : r->frame_num;
  p->flags = r->long_term ? VA_PICTURE_H264_LONG_TERM_REFERENCE : VA_PICTURE_H264_SHORT_TERM_REFERENCE;
  p->TopFieldOrderCnt = p->BottomFieldOrderCnt = r->poc;
}

static int
add_buffer (Venc *v, VABufferID *ids, int *n, VABufferType type, unsigned size, void *data)
{
  VA_TRY (v, vaCreateBuffer (v->dpy, v->context, type, size, 1, data, &ids[*n]), -13);
  (*n)++;
  return 0;
}

static int
add_packed (Venc *v, VABufferID *ids, int *n, VAEncPackedHeaderType type, const VencBw *b)
{
  uint8_t tmp[2 * sizeof b->buf + 8];
  size_t len;
  int ret;

  if (b->overflow)
    return fail (v, -14, "packed header too long");
  len = venc_nal_wrap (b, tmp);
  VAEncPackedHeaderParameterBuffer ph = {
    .type = type, .bit_length = (uint32_t) len * 8, .has_emulation_bytes = 1,
  };
  ret = add_buffer (v, ids, n, VAEncPackedHeaderParameterBufferType, sizeof ph, &ph);
  if (!ret)
    ret = add_buffer (v, ids, n, VAEncPackedHeaderDataBufferType, (unsigned) len, tmp);
  return ret;
}

/* Reference selection and marking of a P picture (see vaenc-core.h) */
static int
plan_p_picture (Venc *v, int view, VencSlice *si, int *target)
{
  int list[VENC_MAX_REFS], n = default_list0 (v, si->frame_num, list);
  int cur_pic_num = si->frame_num;
  int t = -1, i;

  if (n == 0)
    return fail (v, -33, "P picture without reference");

  switch (v->scheme)
    {
    case VENC_SCHEME_SINGLE:
    case VENC_SCHEME_AUX_LT_NOMOD:
      t = list[0];
      break;
    case VENC_SCHEME_ST_PAIR:
      for (i = 0; i < n; ++i)
        if (v->dpb[list[i]].view == view)
          {
            t = list[i];   /* list order: the most recent picture of the view first */
            break;
          }
      if (t < 0)
        t = list[0];
      break;
    case VENC_SCHEME_AUX_LT:
      t = list[0];
      if (view == VENC_VIEW_AUX)
        for (i = 0; i < n; ++i)
          if (v->dpb[list[i]].long_term && v->dpb[list[i]].view == VENC_VIEW_AUX)
            t = list[i];
      break;
    }

  if (t != list[0])
    {
      const VencRef *r = &v->dpb[t];

      if (r->long_term)
        si->mod[si->n_mod++] = (VencListMod) { 2, (uint32_t) r->long_term_frame_idx };
      else
        {
          /*
           * picNumL0NoWrap = CurrPicNum + abs_diff_pic_num_minus1 + 1 - MaxPicNum
           * = PicNum (8.2.4.3.1). Mesa/AMD drop the subtracting form (idc 0).
           */
          int d = cur_pic_num - pic_num (r, si->frame_num);
          si->mod[si->n_mod++] = (VencListMod) { 1, (uint32_t) (MAX_FRAME_NUM - d - 1) };
        }
    }
  *target = t;

  /* Marking */
  switch (v->scheme)
    {
    case VENC_SCHEME_SINGLE:
      for (i = 0; i < VENC_MAX_REFS; ++i)
        if (v->dpb[i].valid && !v->dpb[i].long_term)
          si->mmco[si->n_mmco++] =
            (VencMmco) { 1, (uint32_t) (cur_pic_num - pic_num (&v->dpb[i], si->frame_num) - 1), 0 };
      break;
    case VENC_SCHEME_ST_PAIR:
      /*
       * Unmark the view's previous picture, and a short-term picture of the
       * other view that would otherwise stay longer than MaxFrameNum - 1
       * pictures: its frame_num would then equal the frame_num of a later
       * picture (FrameNumWrap ambiguity, FFmpeg: "illegal short term buffer
       * state"). After a main-only stretch of 255 pictures the next aux
       * picture therefore predicts from the main view once.
       */
      for (i = 0; i < VENC_MAX_REFS; ++i)
        if (v->dpb[i].valid && !v->dpb[i].long_term &&
            (v->dpb[i].view == view ||
             cur_pic_num - pic_num (&v->dpb[i], si->frame_num) >= MAX_FRAME_NUM - 1))
          si->mmco[si->n_mmco++] =
            (VencMmco) { 1, (uint32_t) (cur_pic_num - pic_num (&v->dpb[i], si->frame_num) - 1), 0 };
      if (si->n_mmco == 0 && n_refs (v) >= v->max_refs)
        {
          /* Cannot happen (one picture per view); keep the model conforming anyway */
          int oldest = list[n - 1];
          si->mmco[si->n_mmco++] =
            (VencMmco) { 1, (uint32_t) (cur_pic_num - pic_num (&v->dpb[oldest], si->frame_num) - 1), 0 };
        }
      break;
    case VENC_SCHEME_AUX_LT:
    case VENC_SCHEME_AUX_LT_NOMOD:
      if (view == VENC_VIEW_MAIN)
        break;   /* sliding window */
      /*
       * Keep only the most recent short-term picture (the last main), unless
       * it would stay longer than MaxFrameNum - 1 pictures (a stretch of 255
       * aux pictures without a main picture): its frame_num would be reused.
       */
      for (i = 0; i < VENC_MAX_REFS; ++i)
        {
          int newest = list[0];
          if (v->dpb[i].valid && !v->dpb[i].long_term &&
              (i != newest ||
               cur_pic_num - pic_num (&v->dpb[i], si->frame_num) >= MAX_FRAME_NUM - 1))
            si->mmco[si->n_mmco++] =
              (VencMmco) { 1, (uint32_t) (cur_pic_num - pic_num (&v->dpb[i], si->frame_num) - 1), 0 };
        }
      if (v->max_long_term_frame_idx < 0)
        si->mmco[si->n_mmco++] = (VencMmco) { 4, 1, 0 };
      si->mmco[si->n_mmco++] = (VencMmco) { 6, 0, 0 };
      break;
    }
  return 0;
}

int
venc_encode (Venc *v, int view, int force_idr, VencPicInfo *info)
{
  VABufferID ids[16];
  int n = 0, ret = 0, target = -1;
  int idr = force_idr || !v->started;
  VencSlice si = { 0 };
  VAStatus s;

  memset (info, 0, sizeof *info);
  info->view = view;
  info->ref_view = -1;
  v->out_len = 0;

  if (idr)
    {
      memset (v->dpb, 0, sizeof v->dpb);
      v->max_long_term_frame_idx = -1;
      v->abs_frame_num = 0;
    }
  int frame_num = idr ? 0 : (v->prev_ref_frame_num + 1) % MAX_FRAME_NUM;
  int abs_frame_num = idr ? 0 : v->abs_frame_num + 1;
  VencRef cur = { .valid = 1, .frame_num = frame_num, .poc = 2 * abs_frame_num, .view = view };

  si.idr = idr;
  si.nal_ref_idc = idr ? 3 : 2;
  si.slice_type = idr ? 2 : 0;
  si.frame_num = frame_num;
  si.log2_max_frame_num = VENC_LOG2_MAX_FRAME_NUM;
  si.idr_pic_id = v->idr_pic_id;
  si.slice_qp_delta = v->qp - 26;

  if (!idr && (ret = plan_p_picture (v, view, &si, &target)) < 0)
    return ret;

  /* the reconstructed picture goes to a surface that holds no reference */
  cur.surface = VA_INVALID_SURFACE;
  for (int i = 0; i < VENC_N_RECON && cur.surface == VA_INVALID_SURFACE; ++i)
    {
      int used = 0;
      for (int k = 0; k < VENC_MAX_REFS; ++k)
        used |= v->dpb[k].valid && v->dpb[k].surface == v->recon[i];
      if (!used)
        cur.surface = v->recon[i];
    }
  /* the current picture is flagged as it will be marked (as in the research encoder) */
  VencRef cur_flags = cur;
  for (int k = 0; k < si.n_mmco; ++k)
    if (si.mmco[k].op == 6)
      {
        cur_flags.long_term = 1;
        cur_flags.long_term_frame_idx = (int) si.mmco[k].a;
      }

  if (idr)
    {
      VAEncSequenceParameterBufferH264 sp = { 0 };
      VencBw b;
      VencSps sps = { v->level_idc, v->width / 16, v->height / 16, v->max_refs,
                      VENC_LOG2_MAX_FRAME_NUM, v->fps * v->n_views };

      sp.seq_parameter_set_id = 0;
      sp.level_idc = (uint8_t) v->level_idc;
      sp.intra_period = sp.intra_idr_period = 0;
      sp.ip_period = 1;
      sp.max_num_ref_frames = (uint32_t) v->max_refs;
      sp.picture_width_in_mbs = (uint16_t) (v->width / 16);
      sp.picture_height_in_mbs = (uint16_t) (v->height / 16);
      sp.seq_fields.bits.chroma_format_idc = 1;
      sp.seq_fields.bits.frame_mbs_only_flag = 1;
      sp.seq_fields.bits.direct_8x8_inference_flag = 1;
      sp.seq_fields.bits.log2_max_frame_num_minus4 = VENC_LOG2_MAX_FRAME_NUM - 4;
      sp.seq_fields.bits.pic_order_cnt_type = 2;
      sp.vui_parameters_present_flag = 1;
      sp.vui_fields.bits.timing_info_present_flag = 1;
      sp.vui_fields.bits.bitstream_restriction_flag = 1;
      sp.vui_fields.bits.log2_max_mv_length_horizontal = 15;
      sp.vui_fields.bits.log2_max_mv_length_vertical = 15;
      sp.num_units_in_tick = 1;
      /* a clock, not a frame rate: RDP delivers pictures at a variable rate */
      sp.time_scale = (uint32_t) (2 * v->fps * v->n_views);
      if ((ret = add_buffer (v, ids, &n, VAEncSequenceParameterBufferType, sizeof sp, &sp)))
        goto out;
      venc_bw_init (&b);
      venc_write_sps (&b, &sps);
      if ((ret = add_packed (v, ids, &n, VAEncPackedHeaderSequence, &b)))
        goto out;
    }

  VAEncPictureParameterBufferH264 pp = { 0 };
  fill_va_picture (&pp.CurrPic, &cur_flags);
  for (int i = 0; i < 16; ++i)
    {
      pp.ReferenceFrames[i].picture_id = VA_INVALID_SURFACE;
      pp.ReferenceFrames[i].flags = VA_PICTURE_H264_INVALID;
    }
  if (!idr)
    {
      int nr = 0;
      for (int k = 0; k < VENC_MAX_REFS; ++k)
        if (v->dpb[k].valid)
          fill_va_picture (&pp.ReferenceFrames[nr++], &v->dpb[k]);
    }
  pp.coded_buf = v->coded;
  pp.frame_num = (uint16_t) frame_num;
  pp.pic_init_qp = 26;
  pp.num_ref_idx_l0_active_minus1 = 0;
  pp.pic_fields.bits.idr_pic_flag = idr;
  pp.pic_fields.bits.reference_pic_flag = 1;
  pp.pic_fields.bits.entropy_coding_mode_flag = 1;
  pp.pic_fields.bits.deblocking_filter_control_present_flag = 1;
  if ((ret = add_buffer (v, ids, &n, VAEncPictureParameterBufferType, sizeof pp, &pp)))
    goto out;
  if (idr)
    {
      VencBw b;
      venc_bw_init (&b);
      venc_write_pps (&b);
      if ((ret = add_packed (v, ids, &n, VAEncPackedHeaderPicture, &b)))
        goto out;
    }

  VAEncSliceParameterBufferH264 sl = { 0 };
  sl.macroblock_address = 0;
  sl.num_macroblocks = (uint32_t) ((v->width / 16) * (v->height / 16));
  sl.macroblock_info = VA_INVALID_ID;
  sl.slice_type = (uint8_t) (idr ? 2 : 0);
  sl.idr_pic_id = (uint16_t) v->idr_pic_id;
  for (int i = 0; i < 32; ++i)
    {
      sl.RefPicList0[i].picture_id = sl.RefPicList1[i].picture_id = VA_INVALID_SURFACE;
      sl.RefPicList0[i].flags = sl.RefPicList1[i].flags = VA_PICTURE_H264_INVALID;
    }
  if (target >= 0)
    fill_va_picture (&sl.RefPicList0[0], &v->dpb[target]);
  sl.slice_qp_delta = (int8_t) (v->qp - 26);
  if ((ret = add_buffer (v, ids, &n, VAEncSliceParameterBufferType, sizeof sl, &sl)))
    goto out;
  {
    VencBw b;
    venc_bw_init (&b);
    venc_write_slice_header (&b, &si);
    if ((ret = add_packed (v, ids, &n, VAEncPackedHeaderSlice, &b)))
      goto out;
  }

#ifdef VENC_TESTING
  if (v->provoke_race && v->pending_src)
    {
      double t = now_ms ();
      if ((ret = do_upload (v, v->pending_src, v->pending_stride)) < 0)
        goto out;
      v->pending_src = NULL;
      info->upload_ms = now_ms () - t;
    }
#endif

  double t0 = now_ms ();
  if ((s = vaBeginPicture (v->dpy, v->context, v->src_surface)) != VA_STATUS_SUCCESS ||
      (s = vaRenderPicture (v->dpy, v->context, ids, n)) != VA_STATUS_SUCCESS ||
      (s = vaEndPicture (v->dpy, v->context)) != VA_STATUS_SUCCESS ||
      (s = vaSyncSurface (v->dpy, v->src_surface)) != VA_STATUS_SUCCESS)
    {
      ret = fail (v, -15, "encode: %s (%d)", vaErrorStr (s), s);
      goto out;
    }
  VACodedBufferSegment *seg;
  if ((s = vaMapBuffer (v->dpy, v->coded, (void **) &seg)) != VA_STATUS_SUCCESS)
    {
      ret = fail (v, -16, "map coded buffer: %s", vaErrorStr (s));
      goto out;
    }
  for (; seg; seg = seg->next)
    {
      if (seg->status & VA_CODED_BUF_STATUS_SLICE_OVERFLOW_MASK)
        {
          vaUnmapBuffer (v->dpy, v->coded);
          ret = fail (v, -17, "coded buffer overflow");
          goto out;
        }
      if (v->out_len + seg->size > v->out_cap)
        {
          size_t cap = (v->out_len + seg->size) * 2;
          uint8_t *p = realloc (v->out, cap);
          if (!p)
            {
              vaUnmapBuffer (v->dpy, v->coded);
              ret = fail (v, -17, "out of memory");
              goto out;
            }
          v->out = p;
          v->out_cap = cap;
        }
      memcpy (v->out + v->out_len, seg->buf, seg->size);
      v->out_len += seg->size;
    }
  vaUnmapBuffer (v->dpy, v->coded);
  info->encode_ms = now_ms () - t0;

  {
    int expect_frame_num = frame_num;
#ifdef VENC_TESTING
    /* tests: VENC_TEST_SELFCHECK_FAIL_AT=n makes the check of picture n fail */
    const char *fail_at = getenv ("VENC_TEST_SELFCHECK_FAIL_AT");
    if (fail_at && atol (fail_at) == v->n_encoded)
      expect_frame_num ^= 1;
#endif
    v->n_encoded++;
    if (v->self_check && (ret = check_output (v, &si, expect_frame_num)) < 0)
      goto out;
  }

  /* Reference state: mirrors what a decoder does with the slice header */
  info->is_idr = idr;
  info->frame_num = frame_num;
  info->n_mod = si.n_mod;
  info->mod_idc = si.n_mod ? si.mod[0].idc : -1;
  info->n_mmco = si.n_mmco;
  if (target >= 0)
    {
      info->ref_view = v->dpb[target].view;
      info->ref_long_term = v->dpb[target].long_term;
      info->ref_is_own_view = v->dpb[target].view == view;
    }
  if (idr)
    {
      v->dpb[0] = cur;
      v->idr_pic_id = (v->idr_pic_id + 1) % 65536;
    }
  else if ((ret = apply_marking (v, &si, cur)) < 0)
    goto out;
  info->dpb_after = n_refs (v);
  v->started = 1;
  v->prev_ref_frame_num = frame_num;
  v->abs_frame_num = abs_frame_num;

out:
  for (int i = 0; i < n; ++i)
    vaDestroyBuffer (v->dpy, ids[i]);
  if (ret < 0)
    v->started = 0;   /* the next picture is an IDR */
  return ret;
}
