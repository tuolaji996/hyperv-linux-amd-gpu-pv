/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * grd-client-test: exercises gnome-remote-desktop's helper client (src/grd-avc-hw-helper.c of
 * src/grd-next, compiled in unchanged) against grd-vaenc-next without the RDP rig:
 * spawn, ready response and scheme verification, encoding, fds of the child, termination and
 * asynchronous reaping, unsupported sizes.
 * usage: grd-client-test <helper path> <test> [scheme]
 *   tests: encode | fds | kill-reap | unsupported | stop-reap
 * GPL-2.0-or-later.
 */
#include <fcntl.h>
#include <gio/gio.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include "grd-avc-hw-helper.h"

static char
proc_state (const char *pid)
{
  char path[64], buf[256];
  g_snprintf (path, sizeof path, "/proc/%s/stat", pid);
  FILE *f = fopen (path, "r");
  if (!f)
    return 0;
  size_t n = fread (buf, 1, sizeof buf - 1, f);
  fclose (f);
  buf[n] = 0;
  char *p = strrchr (buf, ')');
  return p && p[1] ? p[2] : '?';
}

static GrdAvcHwHelper *
start (const char *path, int shm, uint32_t w, uint32_t h, uint32_t scheme, GError **error)
{
  GrdAvcHwHelper *helper = grd_avc_hw_helper_spawn (path, shm, w, h, 60, 22, 2, scheme, error);
  if (!helper)
    return NULL;
  for (;;)
    {
      switch (grd_avc_hw_helper_poll_ready (helper, 100 * 1000, error))
        {
        case GRD_AVC_HW_HELPER_STARTING:
          continue;
        case GRD_AVC_HW_HELPER_READY:
          return helper;
        case GRD_AVC_HW_HELPER_FAILED:
          grd_avc_hw_helper_terminate (helper);
          return NULL;
        }
    }
}

int
main (int argc, char **argv)
{
  g_autoptr (GError) error = NULL;
  const char *path = argv[1], *test = argc > 2 ? argv[2] : "encode";
  uint32_t scheme = argc > 3 ? (uint32_t) atoi (argv[3]) : 2;
  uint32_t w = 1920, h = 1088;
  int shm;
  GrdAvcHwHelper *helper;

  if (!strcmp (test, "unsupported"))
    w = 8192, h = 4352;
  /* as grd: sealed memfd, the helper gets a read-only descriptor */
  int rw = memfd_create ("test", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (ftruncate (rw, (off_t) w * h * 3) < 0 ||
      fcntl (rw, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL) < 0)
    return 2;
  char ro_path[64];
  g_snprintf (ro_path, sizeof ro_path, "/proc/self/fd/%d", rw);
  shm = open (ro_path, O_RDONLY | O_CLOEXEC);

  /* an extra fd that must not leak into the helper */
  int leak = open ("/dev/null", O_RDONLY);
  (void) leak;

  int64_t t0 = g_get_monotonic_time ();
  helper = start (path, shm, w, h, scheme, &error);
  if (!helper)
    {
      printf ("start failed after %.0f ms: %s (domain helper: %d, code %d)\n",
              (g_get_monotonic_time () - t0) / 1000.0, error->message,
              error->domain == GRD_AVC_HW_HELPER_ERROR, error->code);
      return !strcmp (test, "unsupported") && error->code == GRD_AVC_HW_HELPER_ERROR_UNSUPPORTED ? 0 : 1;
    }
  char *pid = g_strdup (grd_avc_hw_helper_get_id (helper));
  printf ("ready after %.0f ms: pid %s scheme %u (%s)\n", (g_get_monotonic_time () - t0) / 1000.0, pid,
          grd_avc_hw_helper_get_ref_scheme (helper),
          grd_avc_hw_ref_scheme_to_string (grd_avc_hw_helper_get_ref_scheme (helper)));

  if (!strcmp (test, "fds") || !strcmp (test, "encode"))
    {
      /* the helper is the spawned process (exec wrapper) or its child (bwrap) */
      g_autofree char *cmd = g_strdup_printf ("for p in %s $(pgrep -P %s); do echo \"pid $p comm $(cat /proc/$p/comm) $(cat /proc/$p/attr/current 2>/dev/null)\"; ls -l /proc/$p/fd | awk 'NR>1{print $9, $11}' | tr '\\n' ' '; echo; grep -s flags /proc/$p/fdinfo/4; done; true", pid, pid);
      printf ("helper fds: ");
      fflush (stdout);
      if (system (cmd) != 0)
        return 1;
      printf ("\n");
    }
  for (int i = 0; i < 20; ++i)
    {
      uint8_t *data;
      uint32_t size;
      gboolean key;
      gboolean aux = i % 2, idr = i == 10;
      if (!grd_avc_hw_helper_encode (helper, aux, idr, G_USEC_PER_SEC, &data, &size, &key, &error))
        {
          printf ("encode %d failed: %s\n", i, error->message);
          return 1;
        }
      if (i < 2 || i == 10 || i == 11)
        printf ("picture %d (%s%s): %u bytes keyframe %d\n", i, aux ? "aux" : "main", idr ? ", force IDR" : "",
                size, key);
      g_free (data);
    }

  g_autofree char *child_cmd = g_strdup_printf ("pgrep -P %s", pid);
  g_autofree char *child_out = NULL;
  g_spawn_command_line_sync (child_cmd, &child_out, NULL, NULL, NULL);
  char *child = child_out && *child_out ? g_strstrip (child_out) : NULL;
  if (child)
    printf ("helper child of the spawned process: %s (%s)\n", child, proc_state (child) ? "alive" : "-");

  if (!strcmp (test, "hold"))
    {
      /* parent-death test: an external script stops the helper and kills this process */
      fflush (stdout);
      g_usleep (30 * G_USEC_PER_SEC);
    }
  if (!strcmp (test, "stop-reap") && child)
    {
      /* the real helper (bwrap's child) stops, as in a GPU hang */
      kill (atoi (child), SIGSTOP);
    }
  if (!strcmp (test, "stop-reap"))
    {
      /* a helper that does not react (SIGSTOP) is killed; SIGKILL works on stopped processes */
      kill (atoi (pid), SIGSTOP);
      uint8_t *data;
      uint32_t size;
      gboolean key;
      t0 = g_get_monotonic_time ();
      if (grd_avc_hw_helper_encode (helper, FALSE, FALSE, G_USEC_PER_SEC / 2, &data, &size, &key, &error))
        return 1;
      printf ("stopped helper: %s after %.0f ms\n", error->message, (g_get_monotonic_time () - t0) / 1000.0);
    }
  t0 = g_get_monotonic_time ();
  grd_avc_hw_helper_terminate (helper);
  printf ("terminate returned after %.3f ms, state %c\n", (g_get_monotonic_time () - t0) / 1000.0,
          proc_state (pid) ? proc_state (pid) : '-');
  for (int i = 0; i < 200 && proc_state (pid); ++i)
    g_usleep (10 * 1000);
  printf ("process %s %s after %.0f ms (no main loop running)\n", pid,
          proc_state (pid) ? "STILL PRESENT" : "reaped", (g_get_monotonic_time () - t0) / 1000.0);
  if (child)
    {
      for (int i = 0; i < 200 && proc_state (child); ++i)
        g_usleep (5 * 1000);
      printf ("helper child %s %s after %.0f ms\n", child, proc_state (child) ? "STILL PRESENT" : "gone",
              (g_get_monotonic_time () - t0) / 1000.0);
      if (proc_state (child))
        return 1;
    }
  return proc_state (pid) ? 1 : 0;
}
