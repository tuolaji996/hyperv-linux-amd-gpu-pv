/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Minimal fake libva for running vaenc-core.c's reference logic without a GPU.
 * From the decoder model written during the independent code review; changed: the "coded" output is the packed SPS (on IDR)
 * plus the packed slice header, as the driver would write them, so the helper self-check runs too. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <va/va.h>
#include <va/va_drm.h>
#include <va/va_enc_h264.h>

FILE *stub_log;
typedef struct { VABufferType type; unsigned size; void *data; } Buf;
static Buf bufs[4096];
static VABufferID next_buf = 1;
static VASurfaceID next_surf = 100;
static uint8_t img[16 * 16 * 2];
static VACodedBufferSegment seg;
static uint8_t coded[4096];
static unsigned coded_len;

VADisplay vaGetDisplayDRM (int fd) { (void) fd; return (VADisplay) 1; }
VAStatus vaInitialize (VADisplay d, int *a, int *b) { (void) d; *a = 1; *b = 23; return 0; }
const char *vaErrorStr (VAStatus s) { (void) s; return "stub"; }
VAStatus vaGetConfigAttributes (VADisplay d, VAProfile p, VAEntrypoint e, VAConfigAttrib *a, int n)
{ (void) d; (void) p; (void) e; for (int i = 0; i < n; ++i) a[i].value = 8192; return 0; }
VAStatus vaCreateConfig (VADisplay d, VAProfile p, VAEntrypoint e, VAConfigAttrib *a, int n, VAConfigID *c)
{ (void) d; (void) p; (void) e; (void) a; (void) n; *c = 1; return 0; }
VAStatus vaCreateSurfaces (VADisplay d, unsigned f, unsigned w, unsigned h, VASurfaceID *s, unsigned n,
                           VASurfaceAttrib *a, unsigned na)
{ (void) d; (void) f; (void) w; (void) h; (void) a; (void) na; for (unsigned i = 0; i < n; ++i) s[i] = next_surf++; return 0; }
VAStatus vaCreateContext (VADisplay d, VAConfigID c, int w, int h, int f, VASurfaceID *s, int n, VAContextID *ctx)
{ (void) d; (void) c; (void) w; (void) h; (void) f; (void) s; (void) n; *ctx = 1; return 0; }
VAStatus vaCreateBuffer (VADisplay d, VAContextID c, VABufferType t, unsigned size, unsigned n, void *data, VABufferID *id)
{
  (void) d; (void) c; (void) n;
  VABufferID b = next_buf++ % 4096;
  if (!b) b = next_buf++ % 4096;
  free (bufs[b].data);
  bufs[b].type = t; bufs[b].size = size; bufs[b].data = calloc (1, size);
  if (data) memcpy (bufs[b].data, data, size);
  *id = b;
  return 0;
}
VAStatus vaDestroyBuffer (VADisplay d, VABufferID b) { (void) d; free (bufs[b].data); bufs[b].data = NULL; return 0; }
VAStatus vaCreateImage (VADisplay d, VAImageFormat *f, int w, int h, VAImage *i)
{ (void) d; (void) f; (void) w; (void) h; memset (i, 0, sizeof *i); return 0; }
VAStatus vaDeriveImage (VADisplay d, VASurfaceID s, VAImage *i)
{ (void) d; (void) s; memset (i, 0, sizeof *i); i->buf = 0; return 0; }
VAStatus vaMapBuffer (VADisplay d, VABufferID b, void **p)
{
  (void) d;
  if (b == 0) { *p = NULL; return 0; }   /* derived image: upload is skipped by the driver program */
  seg.size = coded_len ? coded_len : 16; seg.buf = coded; seg.next = NULL; seg.status = 0;
  *p = &seg; return 0;
}
VAStatus vaUnmapBuffer (VADisplay d, VABufferID b) { (void) d; (void) b; return 0; }
VAStatus vaDestroyImage (VADisplay d, VAImageID i) { (void) d; (void) i; return 0; }
VAStatus vaGetImage (VADisplay d, VASurfaceID s, int x, int y, unsigned w, unsigned h, VAImageID i)
{ (void) d; (void) s; (void) x; (void) y; (void) w; (void) h; (void) i; return 0; }
VAStatus vaBeginPicture (VADisplay d, VAContextID c, VASurfaceID s) { (void) d; (void) c; (void) s; return 0; }
VAStatus vaEndPicture (VADisplay d, VAContextID c) { (void) d; (void) c; return 0; }
VAStatus vaSyncSurface (VADisplay d, VASurfaceID s) { (void) d; (void) s; return 0; }

/* Logs per picture: CUR <surf> <lt> <ltidx> | REFS s:lt:idx ... | L0 surf | SLICEHDR hex */
VAStatus vaRenderPicture (VADisplay d, VAContextID c, VABufferID *ids, int n)
{
  (void) d; (void) c;
  int next_is_slice_hdr = 0, next_type = 0;
  coded_len = 0;
  for (int i = 0; i < n; ++i)
    {
      Buf *b = &bufs[ids[i]];
      if (b->type == VAEncPictureParameterBufferType)
        {
          VAEncPictureParameterBufferH264 *pp = b->data;
          fprintf (stub_log, "CUR %u %d %u REFS", pp->CurrPic.picture_id,
                   !!(pp->CurrPic.flags & VA_PICTURE_H264_LONG_TERM_REFERENCE), pp->CurrPic.frame_idx);
          for (int k = 0; k < 16; ++k)
            if (pp->ReferenceFrames[k].picture_id != VA_INVALID_SURFACE)
              fprintf (stub_log, " %u:%d:%u", pp->ReferenceFrames[k].picture_id,
                       !!(pp->ReferenceFrames[k].flags & VA_PICTURE_H264_LONG_TERM_REFERENCE),
                       pp->ReferenceFrames[k].frame_idx);
          fprintf (stub_log, " ;");
        }
      else if (b->type == VAEncSliceParameterBufferType)
        {
          VAEncSliceParameterBufferH264 *sl = b->data;
          fprintf (stub_log, " L0 %d ;", sl->RefPicList0[0].picture_id == VA_INVALID_SURFACE ? -1 :
                   (int) sl->RefPicList0[0].picture_id);
        }
      else if (b->type == VAEncPackedHeaderParameterBufferType)
        {
          next_type = ((VAEncPackedHeaderParameterBuffer *) b->data)->type;
          next_is_slice_hdr = next_type == VAEncPackedHeaderSlice;
        }
      if (b->type == VAEncPackedHeaderDataBufferType && (next_type == VAEncPackedHeaderSequence || next_is_slice_hdr) &&
          coded_len + b->size + 8 <= sizeof coded)
        {
          memcpy (coded + coded_len, b->data, b->size);
          coded_len += b->size;
          if (next_is_slice_hdr)   /* slice data stand-in */
            { memset (coded + coded_len, 0x55, 8); coded_len += 8; }
        }
      if (b->type == VAEncPackedHeaderDataBufferType && next_is_slice_hdr)
        {
          fprintf (stub_log, " HDR ");
          for (unsigned k = 0; k < b->size; ++k)
            fprintf (stub_log, "%02x", ((uint8_t *) b->data)[k]);
          next_is_slice_hdr = 0;
        }
    }
  return 0;
}
