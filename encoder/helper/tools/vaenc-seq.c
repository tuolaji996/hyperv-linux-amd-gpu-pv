/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * vaenc-seq: encodes a test plan (plan.h) with the grd-vaenc-next encoder core.
 *
  * --dump-pairs F: write all source pairs (main+aux, source order) to F and exit.
 * usage: vaenc-seq --plan F --scheme N --src SPEC@PERIOD [--src ...] [--size WxH]
 *                  [--out F.h264] [--csv F.csv] [--upload-sync 0|1] [--provoke-race]
 *                  [--qp 22] [--fps 60]
 * GPL-2.0-or-later.
 */
#include "../vaenc-core.h"
#include "plan.h"
#include <math.h>
#include <time.h>
#include <unistd.h>

static double
now_ms_ext (void)
{
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

int
main (int argc, char **argv)
{
  const char *plan_path = NULL, *out_path = NULL, *csv_path = NULL, *dump_path = NULL;
  char *specs[8];
  int n_specs = 0, scheme = 0, fw = 1920, fh = 1080, qp = 22, fps = 60, upload_sync = 1, provoke = 0;

  for (int i = 1; i < argc; ++i)
    {
      const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : "";
      if (!strcmp (a, "--plan")) plan_path = v, ++i;
      else if (!strcmp (a, "--scheme")) scheme = atoi (v), ++i;
      else if (!strcmp (a, "--src") && n_specs < 8) specs[n_specs++] = (char *) v, ++i;
      else if (!strcmp (a, "--size")) sscanf (v, "%dx%d", &fw, &fh), ++i;
      else if (!strcmp (a, "--out")) out_path = v, ++i;
      else if (!strcmp (a, "--csv")) csv_path = v, ++i;
      else if (!strcmp (a, "--upload-sync")) upload_sync = atoi (v), ++i;
      else if (!strcmp (a, "--provoke-race")) provoke = 1;
      else if (!strcmp (a, "--dump-pairs")) dump_path = v, ++i;
      else if (!strcmp (a, "--qp")) qp = atoi (v), ++i;
      else if (!strcmp (a, "--fps")) fps = atoi (v), ++i;
      else { fprintf (stderr, "unknown option %s\n", a); return 2; }
    }
  Plan p;
  if (!plan_path || !n_specs || plan_load (&p, plan_path, specs, n_specs, fw, fh) < 0)
    return 2;
  int sw = (int) p.src[0].sw, sh = (int) p.src[0].sh;
  if (dump_path)
    {
      /* all main+aux pairs of all sources, in source order (helper protocol tests) */
      FILE *d = fopen (dump_path, "wb");
      for (int s = 0; s < p.n_src; ++s)
        for (int f = 0; f < p.period[s]; ++f)
          fwrite (src_get (&p.src[s], f), 1, 2 * p.src[s].pic_size, d);
      fclose (d);
      return 0;
    }

  Venc v;
  if (venc_open (&v, "/dev/dri/renderD128", sw, sh, fps, 2, qp, scheme) < 0)
    {
      fprintf (stderr, "venc_open: %s\n", v.error);
      return 1;
    }
  v.upload_sync = upload_sync;
  v.provoke_race = provoke;

  FILE *out = out_path ? fopen (out_path, "wb") : NULL;
  FILE *csv = csv_path ? fopen (csv_path, "w") : NULL;
  if (csv)
    fprintf (csv, "pic,src,frame,view,idr,frame_num,ref_view,ref_lt,own,n_mod,mod_idc,n_mmco,dpb,bytes,upload_ms,encode_ms\n");
  /* bytes by class: IDR, M<-M, M<-A, A<-A, A<-M */
  double sum[5] = { 0 };
  long cnt[5] = { 0 }, n_mod = 0;
  double t_start = now_ms_ext ();
  for (long i = 0; i < p.n_pics; ++i)
    {
      const PlanPic *pp = &p.pics[i];
      const uint8_t *pair = plan_pair (&p, pp);
      VencPicInfo pi;
      double t0 = now_ms_ext ();
      if (venc_upload (&v, pair + (size_t) pp->view * p.src[0].pic_size, sw) < 0)
        {
          fprintf (stderr, "upload failed at %ld: %s\n", i, v.error);
          return 1;
        }
      double up = now_ms_ext () - t0;
      if (venc_encode (&v, pp->view, pp->idr, &pi) < 0)
        {
          fprintf (stderr, "encode failed at picture %ld: %s\n", i, v.error);
          return 1;
        }
      if (!provoke)
        pi.upload_ms = up;
      if (out && fwrite (v.out, 1, v.out_len, out) != v.out_len)
        {
          fprintf (stderr, "write failed\n");
          return 1;
        }
      int cls = pi.is_idr ? 0 : pp->view == 0 ? (pi.ref_view == 0 ? 1 : 2) : (pi.ref_view == 1 ? 3 : 4);
      sum[cls] += v.out_len;
      cnt[cls]++;
      n_mod += pi.n_mod;
      if (csv)
        fprintf (csv, "%ld,%d,%d,%c,%d,%d,%c,%d,%d,%d,%d,%d,%d,%zu,%.3f,%.3f\n", i, pp->src, pp->frame,
                 pp->view ? 'A' : 'M', pi.is_idr, pi.frame_num,
                 pi.ref_view < 0 ? '-' : pi.ref_view ? 'A' : 'M', pi.ref_long_term, pi.ref_is_own_view,
                 pi.n_mod, pi.mod_idc, pi.n_mmco, pi.dpb_after, v.out_len, pi.upload_ms, pi.encode_ms);
      if (i % 10000 == 9999)
        fprintf (stderr, "%ld pictures\n", i + 1);
    }
  double dt = now_ms_ext () - t_start;
  static const char *cn[5] = { "IDR", "M<-M", "M<-A", "A<-A", "A<-M" };
  printf ("scheme=%d %dx%d level=%d pictures=%ld fps=%.1f list_modifications=%ld bytes:", scheme, sw, sh,
          v.level_idc, p.n_pics, p.n_pics * 1000.0 / dt, n_mod);
  for (int c = 0; c < 5; ++c)
    if (cnt[c])
      printf (" %s n=%ld avg=%.0f", cn[c], cnt[c], sum[c] / cnt[c]);
  printf (" total=%.0f\n", sum[0] + sum[1] + sum[2] + sum[3] + sum[4]);
  if (out)
    fclose (out);
  if (csv)
    fclose (csv);
  fflush (stdout);
  _exit (0);   /* no teardown: closing the D3D12 encoder can block on a GPU fence */
}
