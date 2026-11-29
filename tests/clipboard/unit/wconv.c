/* SPDX-License-Identifier: GPL-2.0-or-later */
/* wconv: run one WinPR clipboard conversion exactly like gnome-remote-desktop
 * does (ClipboardSetData(src) + ClipboardGetData(dst)) with the system
 * libwinpr3, so conversion behaviour can be tested without RDP.
 *
 * usage: wconv <src-format> <dst-format> <infile> <outfile>
 *   format = numeric id (8=CF_DIB, 13=CF_UNICODETEXT, 17=CF_DIBV5, 1=CF_TEXT)
 *            or a format name ("text/plain", "image/bmp", "HTML Format", ...)
 * exit 0 and writes outfile on success, exit 2 if conversion failed.
 */
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>
#include <winpr/clipboard.h>
#include <winpr/user.h>

static UINT32
fmt (wClipboard *c, const char *s)
{
  if (isdigit ((unsigned char) s[0]))
    return (UINT32) strtoul (s, NULL, 0);
  return ClipboardRegisterFormat (c, s);
}

int
main (int argc, char **argv)
{
  if (argc != 5)
    {
      fprintf (stderr, "usage: %s src dst in out\n", argv[0]);
      return 1;
    }
  FILE *f = fopen (argv[3], "rb");
  if (!f)
    return 1;
  fseek (f, 0, SEEK_END);
  long n = ftell (f);
  fseek (f, 0, SEEK_SET);
  unsigned char *buf = malloc (n ? n : 1);
  if (fread (buf, 1, n, f) != (size_t) n)
    return 1;
  fclose (f);

  wClipboard *c = ClipboardCreate ();
  UINT32 src = fmt (c, argv[1]);
  UINT32 dst = fmt (c, argv[2]);
  if (!ClipboardSetData (c, src, buf, (UINT32) n))
    {
      printf ("SETDATA_FAILED\n");
      return 2;
    }
  UINT32 size = 0;
  void *out = ClipboardGetData (c, dst, &size);
  if (!out)
    {
      printf ("GETDATA_FAILED\n");
      return 2;
    }
  f = fopen (argv[4], "wb");
  fwrite (out, 1, size, f);
  fclose (f);
  printf ("OK %u\n", size);
  free (out);
  ClipboardDestroy (c);
  return 0;
}
