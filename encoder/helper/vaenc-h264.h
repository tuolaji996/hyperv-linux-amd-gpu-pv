/* SPDX-License-Identifier: GPL-2.0-or-later
 * vaenc-h264.h: minimal H.264 bit writer and SPS / PPS / slice header writer for
 * grd-vaenc-next.
 *
 * Copyright (C) 2026 tuolaji996 and contributors
 *
 * The bit writer and the SPS/PPS/slice syntax follow gnome-remote-desktop's
 * src/grd-nal-writer.c (Copyright (C) 2022 Pascal Nowack, GPL-2.0-or-later),
 * extended with ref_pic_list_modification, adaptive dec_ref_pic_marking (MMCO)
 * and long-term marking.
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
 *
 * Note: on Mesa's d3d12 VA driver these packed headers are NOT copied into the
 * output. The VA frontend parses them (picture_h264_enc.c) into pipe
 * parameters, d3d12 writes its own SPS/PPS and the AMD D3D12 driver writes the
 * slice header from the D3D12 picture control data. They are the only way to
 * pass max_num_ref_frames, frame_num, list modifications and MMCOs.
 */
#pragma once

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct
{
  uint8_t buf[512];
  size_t bits;
  int overflow;
} VencBw;

static inline void
venc_bw_init (VencBw *b)
{
  memset (b, 0, sizeof *b);
}

static inline void
venc_bw_u (VencBw *b, uint32_t v, int n)
{
  for (int i = n - 1; i >= 0; --i)
    {
      if ((b->bits >> 3) >= sizeof b->buf)
        {
          b->overflow = 1;
          return;
        }
      if ((v >> i) & 1)
        b->buf[b->bits >> 3] |= 0x80 >> (b->bits & 7);
      b->bits++;
    }
}

static inline void
venc_bw_ue (VencBw *b, uint32_t v)
{
  uint64_t x = (uint64_t) v + 1;
  int n = 0;

  for (uint64_t t = x; t; t >>= 1)
    n++;
  venc_bw_u (b, 0, n - 1);
  venc_bw_u (b, (uint32_t) x, n);
}

static inline void
venc_bw_se (VencBw *b, int32_t v)
{
  venc_bw_ue (b, v <= 0 ? (uint32_t) (-v) * 2 : (uint32_t) v * 2 - 1);
}

static inline void
venc_bw_trailing (VencBw *b)
{
  venc_bw_u (b, 1, 1);
  while (b->bits & 7)
    venc_bw_u (b, 0, 1);
}

/*
 * Wraps the bits (NAL header byte first) as an Annex B NAL unit with emulation
 * prevention. out must hold 2 * sizeof (b->buf) + 8 bytes. Returns its length.
 */
static inline size_t
venc_nal_wrap (const VencBw *b, uint8_t *out)
{
  size_t n = (b->bits + 7) / 8, o = 0;
  int zeros = 0;

  out[o++] = 0; out[o++] = 0; out[o++] = 0; out[o++] = 1;
  out[o++] = b->buf[0];
  for (size_t i = 1; i < n; ++i)
    {
      if (zeros >= 2 && b->buf[i] <= 3)
        {
          out[o++] = 3;
          zeros = 0;
        }
      out[o++] = b->buf[i];
      zeros = b->buf[i] == 0 ? zeros + 1 : 0;
    }
  return o;
}

typedef struct
{
  int level_idc;
  int width_mbs, height_mbs;
  int max_num_ref_frames;
  int log2_max_frame_num;
  int fps;
} VencSps;

static inline void
venc_write_sps (VencBw *b, const VencSps *s)
{
  venc_bw_u (b, 0, 1); venc_bw_u (b, 3, 2); venc_bw_u (b, 7, 5);  /* NAL header */
  venc_bw_u (b, 100, 8);                                          /* High */
  venc_bw_u (b, 0, 4); venc_bw_u (b, 1, 1); venc_bw_u (b, 1, 1);  /* constraint_set4/5 */
  venc_bw_u (b, 0, 2);
  venc_bw_u (b, s->level_idc, 8);
  venc_bw_ue (b, 0);                                              /* sps id */
  venc_bw_ue (b, 1);                                              /* 4:2:0 */
  venc_bw_ue (b, 0); venc_bw_ue (b, 0);                           /* bit depths */
  venc_bw_u (b, 0, 1); venc_bw_u (b, 0, 1);                       /* bypass, scaling */
  venc_bw_ue (b, s->log2_max_frame_num - 4);
  venc_bw_ue (b, 2);                                              /* pic_order_cnt_type */
  venc_bw_ue (b, s->max_num_ref_frames);
  venc_bw_u (b, 0, 1);                                            /* no frame_num gaps */
  venc_bw_ue (b, s->width_mbs - 1); venc_bw_ue (b, s->height_mbs - 1);
  venc_bw_u (b, 1, 1);                                            /* frame_mbs_only */
  venc_bw_u (b, 1, 1);                                            /* direct_8x8_inference */
  venc_bw_u (b, 0, 1);                                            /* no cropping */
  venc_bw_u (b, 1, 1);                                            /* VUI */
  venc_bw_u (b, 0, 1);                                            /* aspect_ratio_info */
  venc_bw_u (b, 0, 1);                                            /* overscan */
  venc_bw_u (b, 1, 1); venc_bw_u (b, 5, 3); venc_bw_u (b, 1, 1);  /* format 5, full range */
  venc_bw_u (b, 1, 1);
  venc_bw_u (b, 1, 8); venc_bw_u (b, 1, 8); venc_bw_u (b, 1, 8);  /* BT.709 */
  venc_bw_u (b, 0, 1);                                            /* chroma loc */
  venc_bw_u (b, 1, 1); venc_bw_u (b, 1, 32); venc_bw_u (b, 2 * s->fps, 32);
  venc_bw_u (b, 0, 1);                                            /* no fixed frame rate */
  venc_bw_u (b, 0, 1); venc_bw_u (b, 0, 1);                       /* no HRD */
  venc_bw_u (b, 0, 1);                                            /* pic_struct_present */
  venc_bw_u (b, 1, 1);                                            /* bitstream_restriction */
  venc_bw_u (b, 1, 1); venc_bw_ue (b, 0); venc_bw_ue (b, 0);
  venc_bw_ue (b, 15); venc_bw_ue (b, 15);
  venc_bw_ue (b, 0);                                              /* max_num_reorder_frames */
  venc_bw_ue (b, s->max_num_ref_frames);                          /* max_dec_frame_buffering */
  venc_bw_trailing (b);
}

static inline void
venc_write_pps (VencBw *b)
{
  venc_bw_u (b, 0, 1); venc_bw_u (b, 3, 2); venc_bw_u (b, 8, 5);
  venc_bw_ue (b, 0); venc_bw_ue (b, 0);
  venc_bw_u (b, 1, 1);                                            /* CABAC */
  venc_bw_u (b, 0, 1);
  venc_bw_ue (b, 0);                                              /* slice groups */
  venc_bw_ue (b, 0); venc_bw_ue (b, 0);                           /* one active reference */
  venc_bw_u (b, 0, 1); venc_bw_u (b, 0, 2);                       /* weighted prediction */
  venc_bw_se (b, 0); venc_bw_se (b, 0); venc_bw_se (b, 0);        /* pic_init_qp 26 */
  venc_bw_u (b, 1, 1);                                            /* deblocking control */
  venc_bw_u (b, 0, 1); venc_bw_u (b, 0, 1);
  venc_bw_u (b, 0, 1);                                            /* transform_8x8_mode */
  venc_bw_u (b, 0, 1);
  venc_bw_se (b, 0);
  venc_bw_trailing (b);
}

/* modification_of_pic_nums_idc 0/1: value = abs_diff_pic_num_minus1; 2: long_term_pic_num */
typedef struct { int idc; uint32_t value; } VencListMod;
/* op 1: a = difference_of_pic_nums_minus1; 2: a = long_term_pic_num;
 * 3: a = difference_of_pic_nums_minus1, b = long_term_frame_idx;
 * 4: a = max_long_term_frame_idx_plus1; 6: a = long_term_frame_idx */
typedef struct { int op; uint32_t a, b; } VencMmco;

#define VENC_MAX_MODS 2
#define VENC_MAX_MMCOS 6

typedef struct
{
  int idr, nal_ref_idc, slice_type;     /* slice_type 0 = P, 2 = I */
  int frame_num, log2_max_frame_num, idr_pic_id;
  int n_mod;
  VencListMod mod[VENC_MAX_MODS];
  int n_mmco;                           /* 0: sliding window */
  VencMmco mmco[VENC_MAX_MMCOS];
  int slice_qp_delta;
} VencSlice;

static inline void
venc_write_slice_header (VencBw *b, const VencSlice *s)
{
  venc_bw_u (b, 0, 1); venc_bw_u (b, s->nal_ref_idc, 2); venc_bw_u (b, s->idr ? 5 : 1, 5);
  venc_bw_ue (b, 0);                                              /* first_mb_in_slice */
  venc_bw_ue (b, s->slice_type + 5);
  venc_bw_ue (b, 0);                                              /* pps id */
  venc_bw_u (b, s->frame_num, s->log2_max_frame_num);
  if (s->idr)
    venc_bw_ue (b, s->idr_pic_id);
  if (s->slice_type == 0)
    {
      venc_bw_u (b, 0, 1);                                        /* no num_ref_idx override */
      venc_bw_u (b, s->n_mod > 0, 1);
      for (int i = 0; i < s->n_mod; ++i)
        {
          venc_bw_ue (b, s->mod[i].idc);
          venc_bw_ue (b, s->mod[i].value);
        }
      if (s->n_mod > 0)
        venc_bw_ue (b, 3);
    }
  if (s->nal_ref_idc)
    {
      if (s->idr)
        {
          venc_bw_u (b, 0, 1);                                    /* no_output_of_prior_pics */
          venc_bw_u (b, 0, 1);                                    /* long_term_reference_flag */
        }
      else
        {
          venc_bw_u (b, s->n_mmco > 0, 1);
          for (int i = 0; i < s->n_mmco; ++i)
            {
              const VencMmco *m = &s->mmco[i];

              venc_bw_ue (b, m->op);
              if (m->op == 1 || m->op == 3)
                venc_bw_ue (b, m->a);
              if (m->op == 2)
                venc_bw_ue (b, m->a);
              if (m->op == 3)
                venc_bw_ue (b, m->b);
              if (m->op == 6 || m->op == 4)
                venc_bw_ue (b, m->a);
            }
          if (s->n_mmco > 0)
            venc_bw_ue (b, 0);
        }
    }
  if (s->slice_type != 2)
    venc_bw_ue (b, 0);                                            /* cabac_init_idc */
  venc_bw_se (b, s->slice_qp_delta);
  venc_bw_ue (b, 0); venc_bw_se (b, 0); venc_bw_se (b, 0);        /* deblocking */
  /* no trailing bits: slice data follows (as in grd-nal-writer.c) */
}
