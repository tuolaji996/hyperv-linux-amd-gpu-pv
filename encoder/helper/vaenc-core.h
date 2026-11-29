/* SPDX-License-Identifier: GPL-2.0-or-later
 * vaenc-core.h: raw libva H.264 encoder with per-view reference management for
 * AVC444v2 (main and auxiliary view through one encoder, one H.264 stream).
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
 *
 * Reference schemes (all: one active L0 reference, POC type 2, no B pictures;
 * the Mesa d3d12 / AMD stack hangs with two active references, drops
 * modification_of_pic_nums_idc 0 and ignores the IDR long_term_reference_flag):
 *
 *   VENC_SCHEME_SINGLE (0)  max_num_ref_frames 1: every P picture references
 *       the previous picture, whatever its view (round-1 helper / libavcodec,
 *       same marking: MMCO 1 unmarks the previous picture).
 *   VENC_SCHEME_ST_PAIR (1) max_num_ref_frames 2, last main and last aux kept
 *       as short-term references. A picture whose own view is not the default
 *       RefPicList0[0] selects it with modification_of_pic_nums_idc 1 (the
 *       "add" spelling modulo MaxPicNum). MMCO 1 unmarks the view's previous
 *       picture.
 *   VENC_SCHEME_AUX_LT (2)  max_num_ref_frames 2, main pictures short-term,
 *       the last aux picture long-term (LongTermFrameIdx 0: MMCO 4 once per
 *       IDR period, then MMCO 6). Main pictures are plain P pictures: default
 *       list, sliding window marking. Aux pictures select the long-term aux
 *       with modification_of_pic_nums_idc 2.
 *   VENC_SCHEME_AUX_LT_NOMOD (3) like 2, but aux pictures reference the
 *       default RefPicList0[0] (the last main picture): no list modification
 *       at all. Only main-after-aux becomes cheap.
 */
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <va/va.h>

#include "vaenc-h264.h"

enum
{
  VENC_SCHEME_SINGLE = 0,
  VENC_SCHEME_ST_PAIR = 1,
  VENC_SCHEME_AUX_LT = 2,
  VENC_SCHEME_AUX_LT_NOMOD = 3,
  VENC_N_SCHEMES
};

enum { VENC_VIEW_MAIN = 0, VENC_VIEW_AUX = 1 };

/* Upload synchronization, see do_upload () in vaenc-core.c (tests only) */
enum
{
  VENC_UPLOAD_SYNC_NONE = 0,     /* Mesa default behaviour (racy, see vaenc-core.c) */
  VENC_UPLOAD_SYNC_GETIMAGE = 1, /* read back 16x16 pixels: waits for the copy */
};

#define VENC_LOG2_MAX_FRAME_NUM 8
#define VENC_N_RECON 4
#define VENC_MAX_REFS 3        /* 2 + the current picture during marking */

typedef struct
{
  int valid;
  VASurfaceID surface;
  int frame_num;
  int poc;
  int view;
  int long_term;
  int long_term_frame_idx;
} VencRef;

typedef struct
{
  int is_idr;
  int view;
  int frame_num;
  int ref_view;           /* -1 for IDR */
  int ref_long_term;
  int ref_is_own_view;
  int n_mod, mod_idc;     /* mod_idc of the first modification */
  int n_mmco;
  int dpb_after;          /* number of reference pictures after marking */
  double upload_ms, encode_ms;
} VencPicInfo;

typedef struct
{
  int drm_fd;
  VADisplay dpy;
  VAConfigID config;
  VAContextID context;
  int width, height;       /* coded size, multiples of 16 */
  int fps, n_views, qp, scheme, level_idc, max_refs;
#ifdef VENC_TESTING
  int upload_sync;         /* tests: VENC_UPLOAD_SYNC_NONE disables the copy wait */
#endif
  int self_check;          /* compare the driver's slice header with the request (default on) */
  long n_encoded;
#ifdef VENC_TESTING
  int provoke_race;        /* tests: upload right before vaBeginPicture */
#endif
  VASurfaceID src_surface;
  VASurfaceID recon[VENC_N_RECON];
  VAImage sync_image;
  int have_sync_image;
  VABufferID coded;
  size_t coded_size;

  /* Decoder-equivalent reference state */
  VencRef dpb[VENC_MAX_REFS];
  int max_long_term_frame_idx;   /* -1: "no long-term frame indices" */
  int started, prev_ref_frame_num, abs_frame_num, idr_pic_id;

#ifdef VENC_TESTING
  /* Pending upload (provoke_race) */
  const uint8_t *pending_src;
  int pending_stride;
#endif

  uint8_t *out;
  size_t out_len, out_cap;
  char error[256];
} Venc;

const char *venc_scheme_name (int scheme);

/* Returns 0 or a negative value; v->error describes the failure */
/*
 * n_views: pictures per frame (2 for AVC444v2: main and auxiliary view go
 * through this one stream), so the stream carries up to fps * n_views
 * pictures per second; the level is chosen for that picture rate.
 */
int venc_open (Venc *v, const char *render_node, int width, int height, int fps,
               int n_views, int qp, int scheme);

/* Driver limits (after venc_open's vaInitialize) */
int venc_query_max_size (Venc *v, int *max_width, int *max_height);

/*
 * Copies an NV12 picture (Y plane, then interleaved UV plane, both with
 * `stride`) into the encoder's source surface. Returns 0 or < 0.
 */
int venc_upload (Venc *v, const uint8_t *nv12, int stride);

/* Encodes the uploaded picture. Output in v->out / v->out_len. Returns 0 or < 0. */
int venc_encode (Venc *v, int view, int force_idr, VencPicInfo *info);
