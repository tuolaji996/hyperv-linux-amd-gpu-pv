/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * vaenc-check: compares decoded NV12 pictures (stdin, e.g. from
 *   ffmpeg -i x.h264 -f rawvideo -pix_fmt nv12 -) with the source pictures of a plan.
 * usage: vaenc-check --plan F --src SPEC@PERIOD [...] [--size WxH] [--csv F] [--every N]
 *   --every N: write every N-th picture (and every picture below 35 dB) to the CSV.
 * A picture below 30 dB (Y) is "bad"; for a bad picture the PSNR against the source of
 * the preceding picture of the same view is reported too ("stale" if that one is >= 35 dB).
 * Exit status 1 if any picture is bad or the decoder output does not match the plan.
 * GPL-2.0-or-later.
 */
#include "plan.h"
#include <math.h>

static double
psnr (const uint8_t *a, const uint8_t *b, size_t n)
{
  uint64_t se = 0;
  for (size_t i = 0; i < n; ++i)
    {
      int d = a[i] - b[i];
      se += (uint64_t) (d * d);
    }
  if (se == 0)
    return 99.0;
  return 10 * log10 (255.0 * 255.0 * n / (double) se);
}

int
main (int argc, char **argv)
{
  const char *plan_path = NULL, *csv_path = NULL;
  char *specs[8];
  int n_specs = 0, fw = 1920, fh = 1080, every = 1000;

  for (int i = 1; i < argc; ++i)
    {
      const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : "";
      if (!strcmp (a, "--plan")) plan_path = v, ++i;
      else if (!strcmp (a, "--src") && n_specs < 8) specs[n_specs++] = (char *) v, ++i;
      else if (!strcmp (a, "--size")) sscanf (v, "%dx%d", &fw, &fh), ++i;
      else if (!strcmp (a, "--csv")) csv_path = v, ++i;
      else if (!strcmp (a, "--every")) every = atoi (v), ++i;
      else { fprintf (stderr, "unknown option %s\n", a); return 2; }
    }
  Plan p;
  if (!plan_path || !n_specs || plan_load (&p, plan_path, specs, n_specs, fw, fh) < 0)
    return 2;
  size_t pic_size = p.src[0].pic_size, ny = (size_t) p.src[0].sw * p.src[0].sh;
  uint8_t *dec = malloc (pic_size);
  FILE *csv = csv_path ? fopen (csv_path, "w") : NULL;
  if (csv)
    fprintf (csv, "pic,src,frame,view,idr,psnr_y,psnr_uv,psnr_y_prev\n");
  double sum[2] = { 0 }, sum_uv[2] = { 0 }, mn[2] = { 99, 99 };
  long n[2] = { 0 }, bad = 0, stale = 0, i;
  long last_of_view[2] = { -1, -1 };
  int short_output = 0;
  for (i = 0; i < p.n_pics; ++i)
    {
      const PlanPic *pp = &p.pics[i];
      if (fread (dec, 1, pic_size, stdin) != pic_size)
        {
          fprintf (stderr, "decoder output ends at picture %ld of %ld\n", i, p.n_pics);
          short_output = 1;
          break;
        }
      const uint8_t *src = plan_pair (&p, pp) + (size_t) pp->view * pic_size;
      double py = psnr (src, dec, ny), puv = psnr (src + ny, dec + ny, ny / 2), pprev = -1;
      if (py < 30)
        {
          bad++;
          long j = last_of_view[pp->view];
          if (j >= 0)
            {
              const uint8_t *prev = plan_pair (&p, &p.pics[j]) + (size_t) pp->view * pic_size;
              pprev = psnr (prev, dec, ny);
              if (pprev >= 35)
                stale++;
            }
          fprintf (stderr, "BAD picture %ld (src %d frame %d view %d idr %d): Y %.2f dB UV %.2f dB, vs previous "
                   "source of the view %.2f dB\n", i, pp->src, pp->frame, pp->view, pp->idr, py, puv, pprev);
        }
      if (csv && (i % every == 0 || py < 35))
        fprintf (csv, "%ld,%d,%d,%d,%d,%.2f,%.2f,%.2f\n", i, pp->src, pp->frame, pp->view, pp->idr, py, puv, pprev);
      sum[pp->view] += py;
      sum_uv[pp->view] += puv;
      n[pp->view]++;
      if (py < mn[pp->view])
        mn[pp->view] = py;
      last_of_view[pp->view] = i;
    }
  size_t extra = 0;
  while (fread (dec, 1, pic_size, stdin) == pic_size)
    extra++;
  printf ("pictures=%ld main: n=%ld avg_y=%.2f avg_uv=%.2f min_y=%.2f  aux: n=%ld avg_y=%.2f avg_uv=%.2f "
          "min_y=%.2f  below30dB=%ld stale=%ld extra_decoded=%zu%s\n", i, n[0], n[0] ? sum[0] / n[0] : 0,
          n[0] ? sum_uv[0] / n[0] : 0, mn[0], n[1], n[1] ? sum[1] / n[1] : 0, n[1] ? sum_uv[1] / n[1] : 0,
          mn[1], bad, stale, extra, short_output ? " SHORT_OUTPUT" : "");
  if (csv)
    fclose (csv);
  return bad || short_output || extra ? 1 : 0;
}
