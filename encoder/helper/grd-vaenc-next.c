/* SPDX-License-Identifier: GPL-2.0-or-later
 * grd-vaenc-next: out-of-process H.264 hardware encoder for gnome-remote-desktop
 * (raw libva encoder core with per-view references for AVC444v2).
 *
 * Copyright (C) 2026 tuolaji996 and contributors
 *
 * The encoder core (vaenc-core.c, vaenc-h264.h) follows gnome-remote-desktop's
 * src/grd-encode-session-vaapi.c (Copyright (C) 2024 Pascal Nowack) and src/grd-nal-writer.c
 * (Copyright (C) 2022 Pascal Nowack), both GPL-2.0-or-later. The process protocol is the one of the
 * round-1 helper grd-vaenc-helper.c.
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
 * Why a separate process:
 *  - The Mesa D3D12 VA-API driver needs GALLIUM_DRIVER=d3d12 / LIBVA_DRIVER_NAME=d3d12, which
 *    must never be set inside gnome-remote-desktop itself.
 *  - The D3D12 video encoder waits on GPU fences without a timeout. If the GPU-PV host loses a
 *    job, the wait never returns. The parent kills a helper that does not answer in time and
 *    falls back to software encoding instead of freezing the session.
 *  - Mesa 26.0.x's d3d12 encoder leaks one fence (and its eventfd) per encoded picture. The
 *    parent replaces the helper periodically; the helper reports its open fd count.
 *
 * Interface, protocol version 3 (all little endian, fixed size structs):
 *   argv: <width> <height> <fps> <qp> <render node> <pictures: 1 or 2> <reference scheme>
 *         width and height are multiples of 16 (gnome-remote-desktop's AVC surface size);
 *         reference scheme: 0 single reference, 1 per-view short-term pair, 2 per-view with a
 *         long-term aux reference, 3 long-term aux without list modification (vaenc-core.h).
 *   fd 3: stream socket to the parent.   fd 4: shared memory holding the NV12 main picture
 *         (Y plane width*height bytes, then interleaved UV plane, strides == width), directly
 *         followed by the NV12 auxiliary picture (AVC444v2) if the picture count is 2.
 *   parent -> helper:  struct req  { magic, flags }   flags bit0 = force an IDR picture
 *                                                     flags bit1 = encode the auxiliary picture
 *                                                     other bits must be 0
 *   Both pictures go through the SAME encoder and form ONE H.264 stream; the RDP client
 *   decodes both AVC444 subframes with a single decoder.
 *   helper -> parent:  struct resp (48 bytes) followed by <size> bytes of Annex B H.264
 *                      (SPS/PPS in-band before every IDR picture).
 *   Every coded picture is checked against the request (slice header up to
 *   dec_ref_pic_marking, see vaenc-core.c); a mismatch ends the helper with status -16.
 *   On start the helper sends one resp with size 0: status 0 = encoder ready, < 0 = init failed
 *   (HELPER_STATUS_UNSUPPORTED: the size exceeds the encoder's limits; retrying is pointless).
 *   The ready response carries the protocol version, the number of pictures, feature bits and,
 *   with FEATURE_REF_SCHEME, the reference scheme in use (ref_scheme), so that the parent can
 *   verify what the helper actually runs. n_open_fds is refreshed every few seconds.
 *   The first 16 bytes of a response have the same layout as in protocol version 2 ("VAH2").
 *
 * Link dependencies: libva, libva-drm, libc (pthread). No libavcodec.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

#include "vaenc-core.h"

#define MAGIC 0x56414833u /* "VAH3" */
#define PROTOCOL_VERSION 3
#define SOCK_FD 3
#define SHM_FD 4

#define REQ_FLAG_FORCE_IDR (1 << 0)
#define REQ_FLAG_AUX_VIEW (1 << 1)
#define REQ_FLAGS_KNOWN (REQ_FLAG_FORCE_IDR | REQ_FLAG_AUX_VIEW)

#define RESP_FLAG_KEYFRAME (1 << 0)

#define FEATURE_AUX_VIEW (1 << 0)     /* encodes the auxiliary picture on REQ_FLAG_AUX_VIEW */
#define FEATURE_FD_COUNT (1 << 1)     /* n_open_fds / fd_limit are filled in */
#define FEATURE_FORCE_IDR (1 << 2)    /* honours REQ_FLAG_FORCE_IDR */
#define FEATURE_REF_SCHEME (1 << 3)   /* ready response: ref_scheme is valid */

#define HELPER_STATUS_INVALID_ARGS -1
#define HELPER_STATUS_DEVICE -2
#define HELPER_STATUS_ENCODER -3
#define HELPER_STATUS_WARMUP -8
#define HELPER_STATUS_THREAD -9
#define HELPER_STATUS_BAD_MAGIC -10
#define HELPER_STATUS_UPLOAD -11
#define HELPER_STATUS_ENCODE -12
#define HELPER_STATUS_SELF_CHECK -16   /* the driver's slice header differs from the request */
#define HELPER_STATUS_NO_AUX -14
#define HELPER_STATUS_BAD_FLAGS -15
#define HELPER_STATUS_UNSUPPORTED -20

/*
 * Counting /proc/self/fd is expensive with many fds (177 ms for 100k fds, measured), so it
 * runs in a separate thread every FD_COUNT_INTERVAL_S seconds, never in the picture path.
 */
#define FD_COUNT_INTERVAL_S 5

struct req { uint32_t magic; uint32_t flags; };
struct resp
{
  /* Same layout as protocol version 2 */
  uint32_t magic;
  int32_t status;
  uint32_t size;
  uint32_t flags;
  /* Protocol version 3 */
  uint32_t version;       /* ready response only */
  uint32_t n_pictures;    /* ready response only */
  uint32_t features;      /* ready response only */
  uint32_t n_open_fds;    /* refreshed every FD_COUNT_INTERVAL_S seconds */
  uint32_t fd_limit;      /* RLIMIT_NOFILE soft limit */
  uint32_t ref_scheme;    /* ready response only, with FEATURE_REF_SCHEME */
  uint32_t reserved[2];
};
_Static_assert (sizeof (struct resp) == 48, "response layout");

static uint32_t n_open_fds;   /* atomic: written by the fd count thread */
static uint32_t fd_limit;

static int
read_full (int fd, void *buf, size_t len)
{
  uint8_t *p = buf;

  while (len > 0)
    {
      ssize_t n = read (fd, p, len);
      if (n == 0)
        return -1;
      if (n < 0)
        {
          if (errno == EINTR)
            continue;
          return -1;
        }
      p += n;
      len -= (size_t) n;
    }
  return 0;
}

static int
write_full (int fd, const void *buf, size_t len)
{
  const uint8_t *p = buf;

  while (len > 0)
    {
      ssize_t n = write (fd, p, len);
      if (n < 0)
        {
          if (errno == EINTR)
            continue;
          return -1;
        }
      p += n;
      len -= (size_t) n;
    }
  return 0;
}

static uint32_t
count_open_fds (void)
{
  DIR *dir = opendir ("/proc/self/fd");
  struct dirent *entry;
  uint32_t n = 0;

  if (!dir)
    return 0;
  while ((entry = readdir (dir)))
    if (entry->d_name[0] != '.')
      ++n;
  closedir (dir);

  return n > 0 ? n - 1 : 0;   /* minus the directory fd itself */
}

static void *
fd_count_thread (void *data)
{
  (void) data;
  for (;;)
    {
      sleep (FD_COUNT_INTERVAL_S);
      __atomic_store_n (&n_open_fds, count_open_fds (), __ATOMIC_RELAXED);
    }
  return NULL;
}

/*
 * The leaked eventfds must not hit the soft limit before the parent recycles the helper.
 * Raise the soft limit to the hard limit; the parent recycles at half the limit.
 */
static void
raise_fd_limit (void)
{
  struct rlimit rl;

  if (getrlimit (RLIMIT_NOFILE, &rl) < 0)
    return;
  if (rl.rlim_cur < rl.rlim_max)
    {
      rl.rlim_cur = rl.rlim_max;
      setrlimit (RLIMIT_NOFILE, &rl);
      getrlimit (RLIMIT_NOFILE, &rl);
    }
  fd_limit = rl.rlim_cur > UINT32_MAX ? UINT32_MAX : (uint32_t) rl.rlim_cur;
}

static int
send_resp (int32_t status, const uint8_t *data, uint32_t size, uint32_t flags)
{
  struct resp r = {
    .magic = MAGIC, .status = status, .size = size, .flags = flags,
    .n_open_fds = __atomic_load_n (&n_open_fds, __ATOMIC_RELAXED), .fd_limit = fd_limit,
  };

  if (write_full (SOCK_FD, &r, sizeof r) < 0)
    return -1;
  if (size > 0 && write_full (SOCK_FD, data, size) < 0)
    return -1;
  return 0;
}

static int
send_ready (uint32_t n_pictures, uint32_t scheme)
{
  struct resp r = {
    .magic = MAGIC, .status = 0, .size = 0, .flags = 0,
    .version = PROTOCOL_VERSION, .n_pictures = n_pictures,
    .features = FEATURE_AUX_VIEW | FEATURE_FD_COUNT | FEATURE_FORCE_IDR | FEATURE_REF_SCHEME,
    .n_open_fds = __atomic_load_n (&n_open_fds, __ATOMIC_RELAXED), .fd_limit = fd_limit,
    .ref_scheme = scheme,
  };

  return write_full (SOCK_FD, &r, sizeof r);
}

static int
parse_int (const char *s, int min, int max)
{
  char *end;
  long v;

  errno = 0;
  v = strtol (s, &end, 10);
  if (*s == '\0' || *end != '\0' || errno || v < min || v > max)
    return -1;
  return (int) v;
}

static int
init_failed (int32_t status, const char *message)
{
  fprintf (stderr, "grd-vaenc-next: %s\n", message);
  send_resp (status, NULL, 0, 0);
  return 1;
}

int
main (int argc, char **argv)
{
  /*
   * GRD_VAENC_DIE_WITH_PARENT=1 (set by helper-bwrap.sh): die with the
   * wrapper process. grd kills the process it spawned; with bubblewrap that is
   * bwrap, and bwrap's own --die-with-parent does not survive its credential
   * change, so a stopped or hung helper would stay behind (measured).
   */
  if (getenv ("GRD_VAENC_DIE_WITH_PARENT"))
    {
      pid_t parent = getppid ();

      if (prctl (PR_SET_PDEATHSIG, SIGKILL) < 0 || getppid () != parent)
        _exit (1);
    }

  if (argc != 8)
    {
      fprintf (stderr, "usage: %s <width> <height> <fps> <qp> <render node> <pictures> <reference scheme>\n",
               argv[0]);
      send_resp (HELPER_STATUS_INVALID_ARGS, NULL, 0, 0);
      return 2;
    }
  int width = parse_int (argv[1], 16, 16384), height = parse_int (argv[2], 16, 16384);
  int fps = parse_int (argv[3], 0, 1000), qp = parse_int (argv[4], 0, 51);
  const char *node = argv[5];
  int n_pictures = parse_int (argv[6], 1, 2);
  int scheme = parse_int (argv[7], 0, VENC_N_SCHEMES - 1);
  if (width < 0 || height < 0 || fps < 0 || qp < 0 || n_pictures < 0 || scheme < 0 ||
      width % 16 || height % 16 || node[0] != '/')
    return init_failed (HELPER_STATUS_INVALID_ARGS, "invalid arguments");

  size_t pic_size = (size_t) width * height * 3 / 2;
  size_t map_size = pic_size * (size_t) n_pictures;
  struct stat st;
  Venc v;
  VencPicInfo info;
  int ret;

  raise_fd_limit ();

  /* The parent sizes the memfd; never map (and later read) beyond its end */
  if (fstat (SHM_FD, &st) < 0 || (size_t) st.st_size < map_size)
    return init_failed (HELPER_STATUS_INVALID_ARGS, "shared memory too small");
  uint8_t *pic = mmap (NULL, map_size, PROT_READ, MAP_SHARED, SHM_FD, 0);
  if (pic == MAP_FAILED)
    return init_failed (HELPER_STATUS_INVALID_ARGS, "mmap failed");

  ret = venc_open (&v, node, width, height, fps, n_pictures, qp, scheme);
  if (ret < 0)
    {
      fprintf (stderr, "grd-vaenc-next: %s\n", v.error);
      send_resp (ret == -20 ? HELPER_STATUS_UNSUPPORTED :
                 ret == -2 ? HELPER_STATUS_DEVICE : HELPER_STATUS_ENCODER, NULL, 0, 0);
      return 1;
    }

  /*
   * Warm-up: the first picture of a new encoder takes 30-45 ms longer than later ones (lazy
   * allocations in the driver). Encode one grey picture before reporting ready, so that a
   * helper that replaces another one does not stall the session, and so that an encoder that
   * cannot encode at all fails during initialization. Its output is discarded; the first
   * real picture is an IDR picture again.
   */
  uint8_t *grey = malloc (pic_size);
  if (!grey)
    return init_failed (HELPER_STATUS_WARMUP, "out of memory");
  memset (grey, 128, pic_size);
  if (venc_upload (&v, grey, width) < 0 || venc_encode (&v, VENC_VIEW_MAIN, 1, &info) < 0)
    {
      fprintf (stderr, "grd-vaenc-next: warm-up: %s\n", v.error);
      send_resp (HELPER_STATUS_WARMUP, NULL, 0, 0);
      return 1;
    }
  free (grey);
  int force_idr = 1;

  n_open_fds = count_open_fds ();
  pthread_t thread;
  if (pthread_create (&thread, NULL, fd_count_thread, NULL) != 0)
    return init_failed (HELPER_STATUS_THREAD, "pthread_create failed");
  if (send_ready ((uint32_t) n_pictures, (uint32_t) scheme) < 0)
    return 1;

  for (;;)
    {
      struct req rq;

      if (read_full (SOCK_FD, &rq, sizeof rq) < 0)
        break;   /* parent closed: exit quietly */
      if (rq.magic != MAGIC)
        {
          send_resp (HELPER_STATUS_BAD_MAGIC, NULL, 0, 0);
          break;
        }
      if (rq.flags & ~REQ_FLAGS_KNOWN)
        {
          send_resp (HELPER_STATUS_BAD_FLAGS, NULL, 0, 0);
          break;
        }
      if ((rq.flags & REQ_FLAG_AUX_VIEW) && n_pictures != 2)
        {
          send_resp (HELPER_STATUS_NO_AUX, NULL, 0, 0);
          break;
        }

      int view = (rq.flags & REQ_FLAG_AUX_VIEW) ? VENC_VIEW_AUX : VENC_VIEW_MAIN;
      const uint8_t *base = view == VENC_VIEW_AUX ? pic + pic_size : pic;
      if (venc_upload (&v, base, width) < 0)
        {
          fprintf (stderr, "grd-vaenc-next: %s\n", v.error);
          send_resp (HELPER_STATUS_UPLOAD, NULL, 0, 0);
          break;
        }
      if (force_idr)
        rq.flags |= REQ_FLAG_FORCE_IDR;
      force_idr = 0;
      ret = venc_encode (&v, view, (rq.flags & REQ_FLAG_FORCE_IDR) != 0, &info);
      if (ret < 0)
        {
          fprintf (stderr, "grd-vaenc-next: %s\n", v.error);
          send_resp (ret == -18 ? HELPER_STATUS_SELF_CHECK : HELPER_STATUS_ENCODE, NULL, 0, 0);
          break;
        }
      if (send_resp (0, v.out, (uint32_t) v.out_len, info.is_idr ? RESP_FLAG_KEYFRAME : 0) < 0)
        break;
    }

  /* No orderly teardown on purpose: closing the D3D12 encoder can block on a GPU fence. */
  _exit (0);
}
