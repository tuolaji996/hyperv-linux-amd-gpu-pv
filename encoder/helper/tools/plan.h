/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * plan.h: test plans for vaenc-seq / vaenc-check.
 *
 * Plan file: one picture per line "<source> <frame> <view> <force_idr>", where
 * <source> indexes the --src list (each "SPEC@PERIOD"), <frame> is the frame of
 * that source (taken modulo PERIOD), <view> 0 = main, 1 = aux.
 * GPL-2.0-or-later.
 */
#pragma once
#include "rawva-src.h"

typedef struct { int src, frame, view, idr; } PlanPic;

typedef struct
{
  int n_src;
  Src src[8];
  int period[8];
  PlanPic *pics;
  long n_pics;
} Plan;

static int
plan_load (Plan *p, const char *plan_path, char **specs, int n_specs, int w, int h)
{
  memset (p, 0, sizeof *p);
  for (int i = 0; i < n_specs && i < 8; ++i)
    {
      char *spec = strdup (specs[i]), *at = strrchr (spec, '@');
      int period = 1;
      if (at)
        {
          *at = 0;
          period = atoi (at + 1);
        }
      if (src_open (&p->src[i], spec, period, w, h) < 0)
        {
          fprintf (stderr, "bad source %s\n", spec);
          return -1;
        }
      p->period[i] = period;
      p->n_src++;
      free (spec);
    }
  FILE *f = fopen (plan_path, "r");
  if (!f)
    {
      perror (plan_path);
      return -1;
    }
  long cap = 1024;
  p->pics = malloc (cap * sizeof *p->pics);
  PlanPic pp;
  while (fscanf (f, "%d %d %d %d", &pp.src, &pp.frame, &pp.view, &pp.idr) == 4)
    {
      if (pp.src < 0 || pp.src >= p->n_src)
        {
          fprintf (stderr, "plan: bad source %d\n", pp.src);
          return -1;
        }
      if (p->n_pics == cap)
        p->pics = realloc (p->pics, (cap *= 2) * sizeof *p->pics);
      p->pics[p->n_pics++] = pp;
    }
  fclose (f);
  return 0;
}

/* main + aux pair of plan picture i (cached per source frame) */
static const uint8_t *
plan_pair (Plan *p, const PlanPic *pp)
{
  return src_get (&p->src[pp->src], pp->frame % p->period[pp->src]);
}
