/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Drives vaenc-core's venc_encode with random AVC444 view plans (from results/review3/model, adapted: new
 * venc_open signature, self-check on). */
#include "../../vaenc-core.h"
#include <stdio.h>
#include <stdlib.h>
extern FILE *stub_log;
static unsigned long long rs = 88172645463325252ull;
static unsigned rnd (void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (unsigned) (rs >> 11); }
int main (int argc, char **argv)
{
  int scheme = atoi (argv[1]); long n = atol (argv[2]); rs += atoi (argv[3]);
  stub_log = stdout;
  Venc v; VencPicInfo info;
  if (venc_open (&v, "/dev/null", 64, 64, 60, 2, 22, scheme) < 0) { fprintf (stderr, "%s\n", v.error); return 1; }
  long i = 0;
  while (i < n)
    {
      static const int lens[] = { 1, 2, 3, 5, 8, 20, 60, 200, 254, 255, 256, 257, 300, 511, 600 };
      int kind = rnd () % 5, len = lens[rnd () % 15];
      for (int k = 0; k < len && i < n; ++k, ++i)
        {
          int view = kind == 0 ? 0 : kind == 1 ? 1 : kind == 2 ? (k & 1) : kind == 3 ? (rnd () & 1) : (k % 7 == 0);
          int idr = rnd () % 2000 == 0;
          printf ("PIC %ld view %d idr %d ", i, view, idr);
          if (venc_encode (&v, view, idr, &info) < 0) { printf ("\nFAIL %s\n", v.error); return 1; }
          printf (" INFO frame_num %d ref_view %d\n", info.frame_num, info.ref_view);
        }
    }
  return 0;
}
