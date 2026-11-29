/* SPDX-License-Identifier: GPL-2.0-or-later */
/* cliprobe: scripted RDP clipboard (CLIPRDR) test client built on FreeRDP 3.
 *
 * Connects without graphics decoding, loads only the clipboard channel and is
 * driven line by line on stdin. All events/results are printed as single
 * lines on stdout, so a test orchestrator can emulate the clipboard
 * behaviour of real clients (format sets of mstsc / Windows App) exactly.
 *
 * usage: cliprobe <host> <port> <user> <password-file> [caps]
 *   caps: hex CLIPRDR general flags to advertise (default 0x1E = long names,
 *         stream fileclip, no file paths, can lock clipdata; same as mstsc
 *         + huge file 0x20 -> 0x3E)
 *
 * stdin commands:
 *   offer <fmt>=<file> ...     announce a new clipboard (CB_FORMAT_LIST) and
 *                              serve FormatDataRequests from the files.
 *                              <fmt> = <id> or <id>:<name> (registered format)
 *   offer                      announce an empty clipboard
 *   delay <ms_per_MiB> <fixed_ms>   delay our FormatDataResponses (link emulation)
 *   paste <id> <outfile>       send CB_FORMAT_DATA_REQUEST for <id>
 *   quit                       disconnect gracefully
 *   crash                      _exit() immediately (abrupt disconnect)
 * stdout events:
 *   READY | SFORMATLIST n id:name;... | SREQ id t_ms | SRESP id bytes t_ms
 *   PASTE id OK|FAIL bytes ms | OFFERED n | DISCONNECTED
 */
#include <freerdp/freerdp.h>
#include <freerdp/client.h>
#include <freerdp/client/channels.h>
#include <freerdp/client/cliprdr.h>
#include <freerdp/channels/channels.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/event.h>
#include <winpr/synch.h>
#include <winpr/thread.h>

#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct
{
  rdpClientContext common;
} ProbeContext;

typedef struct
{
  UINT32 id;
  char *name;
  BYTE *data;
  UINT32 size;
} Offer;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t out_lock = PTHREAD_MUTEX_INITIALIZER;
static CliprdrClientContext *clip;
static freerdp *g_instance;
static Offer offers[32];
static int n_offers;
static double delay_ms_per_mib, delay_fixed_ms;
static int fail_all;
static UINT32 caps_flags = 0x3E;

static UINT32 paste_id;
static char paste_out[4096];
static double paste_t0;
static int paste_pending;

static double
now_ms (void)
{
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

static void
emit (const char *fmt, ...)
{
  va_list ap;
  pthread_mutex_lock (&out_lock);
  va_start (ap, fmt);
  vprintf (fmt, ap);
  va_end (ap);
  printf ("\n");
  fflush (stdout);
  pthread_mutex_unlock (&out_lock);
}

static void
clear_offers (void)
{
  for (int i = 0; i < n_offers; i++)
    {
      free (offers[i].name);
      free (offers[i].data);
    }
  n_offers = 0;
}

static UINT
send_format_list (void)
{
  CLIPRDR_FORMAT fmts[32] = { 0 };
  CLIPRDR_FORMAT_LIST fl = { 0 };
  pthread_mutex_lock (&lock);
  for (int i = 0; i < n_offers; i++)
    {
      fmts[i].formatId = offers[i].id;
      fmts[i].formatName = offers[i].name;
    }
  fl.common.msgType = CB_FORMAT_LIST;
  fl.numFormats = n_offers;
  fl.formats = fmts;
  UINT rc = clip->ClientFormatList (clip, &fl);
  pthread_mutex_unlock (&lock);
  return rc;
}

static UINT
on_monitor_ready (CliprdrClientContext *ctx, const CLIPRDR_MONITOR_READY *mr)
{
  CLIPRDR_CAPABILITIES caps = { 0 };
  CLIPRDR_GENERAL_CAPABILITY_SET gen = { 0 };
  caps.cCapabilitiesSets = 1;
  caps.capabilitySets = (CLIPRDR_CAPABILITY_SET *) &gen;
  gen.capabilitySetType = CB_CAPSTYPE_GENERAL;
  gen.capabilitySetLength = 12;
  gen.version = CB_CAPS_VERSION_2;
  gen.generalFlags = caps_flags;
  UINT rc = ctx->ClientCapabilities (ctx, &caps);
  if (rc)
    return rc;
  rc = send_format_list ();
  emit ("READY");
  return rc;
}

static UINT
on_server_caps (CliprdrClientContext *ctx, const CLIPRDR_CAPABILITIES *c)
{
  return CHANNEL_RC_OK;
}

static UINT
on_server_format_list (CliprdrClientContext *ctx, const CLIPRDR_FORMAT_LIST *fl)
{
  char buf[8192] = { 0 };
  size_t o = 0;
  for (UINT32 i = 0; i < fl->numFormats && o < sizeof (buf) - 200; i++)
    o += snprintf (buf + o, sizeof (buf) - o, "%s0x%X:%s", i ? ";" : "",
                   fl->formats[i].formatId,
                   fl->formats[i].formatName ? fl->formats[i].formatName : "");
  CLIPRDR_FORMAT_LIST_RESPONSE r = { 0 };
  r.common.msgType = CB_FORMAT_LIST_RESPONSE;
  r.common.msgFlags = CB_RESPONSE_OK;
  UINT rc = ctx->ClientFormatListResponse (ctx, &r);
  emit ("SFORMATLIST %u %s", fl->numFormats, buf);
  return rc;
}

static UINT
on_server_format_list_response (CliprdrClientContext *ctx, const CLIPRDR_FORMAT_LIST_RESPONSE *r)
{
  emit ("SFLRESP %s", (r->common.msgFlags & CB_RESPONSE_OK) ? "OK" : "FAIL");
  return CHANNEL_RC_OK;
}

typedef struct
{
  UINT32 id;
  double t0;
} ReqJob;

static void *
respond_thread (void *arg)
{
  ReqJob *job = arg;
  CLIPRDR_FORMAT_DATA_RESPONSE resp = { 0 };
  BYTE *data = NULL;
  UINT32 size = 0;

  pthread_mutex_lock (&lock);
  for (int i = 0; i < n_offers; i++)
    if (offers[i].id == job->id)
      {
        size = offers[i].size;
        data = malloc (size ? size : 1);
        memcpy (data, offers[i].data, size);
      }
  double per_mib = delay_ms_per_mib, fixed = delay_fixed_ms;
  if (fail_all)
    {
      free (data);
      data = NULL;
    }
  pthread_mutex_unlock (&lock);

  double d = fixed + per_mib * size / 1048576.0;
  if (d > 0)
    usleep ((useconds_t) (d * 1000));

  resp.common.msgType = CB_FORMAT_DATA_RESPONSE;
  resp.common.msgFlags = data ? CB_RESPONSE_OK : CB_RESPONSE_FAIL;
  resp.common.dataLen = data ? size : 0;
  resp.requestedFormatData = data;
  UINT rc = clip->ClientFormatDataResponse (clip, &resp);
  emit ("SRESP 0x%X %u %.1f rc=%u", job->id, data ? size : 0, now_ms () - job->t0, rc);
  free (data);
  free (job);
  return NULL;
}

static UINT
on_server_format_data_request (CliprdrClientContext *ctx, const CLIPRDR_FORMAT_DATA_REQUEST *req)
{
  ReqJob *job = calloc (1, sizeof (*job));
  pthread_t th;
  job->id = req->requestedFormatId;
  job->t0 = now_ms ();
  emit ("SREQ 0x%X", job->id);
  pthread_create (&th, NULL, respond_thread, job);
  pthread_detach (th);
  return CHANNEL_RC_OK;
}

static UINT
on_server_format_data_response (CliprdrClientContext *ctx, const CLIPRDR_FORMAT_DATA_RESPONSE *r)
{
  int ok = (r->common.msgFlags & CB_RESPONSE_OK) && r->requestedFormatData;
  UINT32 len = ok ? r->common.dataLen : 0;
  pthread_mutex_lock (&lock);
  double t = now_ms () - paste_t0;
  int pending = paste_pending;
  paste_pending = 0;
  if (ok && pending)
    {
      FILE *f = fopen (paste_out, "wb");
      if (f)
        {
          fwrite (r->requestedFormatData, 1, len, f);
          fclose (f);
        }
    }
  UINT32 id = paste_id;
  pthread_mutex_unlock (&lock);
  emit ("PASTE 0x%X %s %u %.1f%s", id, ok ? "OK" : "FAIL", len, t,
        pending ? "" : " UNSOLICITED");
  return CHANNEL_RC_OK;
}

static UINT
on_server_lock (CliprdrClientContext *ctx, const CLIPRDR_LOCK_CLIPBOARD_DATA *l)
{
  emit ("SLOCK %u", l->clipDataId);
  return CHANNEL_RC_OK;
}

static UINT
on_server_unlock (CliprdrClientContext *ctx, const CLIPRDR_UNLOCK_CLIPBOARD_DATA *l)
{
  emit ("SUNLOCK %u", l->clipDataId);
  return CHANNEL_RC_OK;
}

static void
on_channel_connected (void *context, const ChannelConnectedEventArgs *e)
{
  if (strcmp (e->name, CLIPRDR_SVC_CHANNEL_NAME) == 0)
    {
      clip = (CliprdrClientContext *) e->pInterface;
      clip->custom = context;
      clip->MonitorReady = on_monitor_ready;
      clip->ServerCapabilities = on_server_caps;
      clip->ServerFormatList = on_server_format_list;
      clip->ServerFormatListResponse = on_server_format_list_response;
      clip->ServerFormatDataRequest = on_server_format_data_request;
      clip->ServerFormatDataResponse = on_server_format_data_response;
      clip->ServerLockClipboardData = on_server_lock;
      clip->ServerUnlockClipboardData = on_server_unlock;
      emit ("CHANNEL cliprdr");
    }
  else
    freerdp_client_OnChannelConnectedEventHandler (context, e);
}

static void
on_channel_disconnected (void *context, const ChannelDisconnectedEventArgs *e)
{
  if (strcmp (e->name, CLIPRDR_SVC_CHANNEL_NAME) == 0)
    clip = NULL;
  else
    freerdp_client_OnChannelDisconnectedEventHandler (context, e);
}

static BOOL
pre_connect (freerdp *instance)
{
  rdpSettings *s = instance->context->settings;
  freerdp_settings_set_uint32 (s, FreeRDP_OsMajorType, OSMAJORTYPE_WINDOWS);
  PubSub_SubscribeChannelConnected (instance->context->pubSub, on_channel_connected);
  PubSub_SubscribeChannelDisconnected (instance->context->pubSub, on_channel_disconnected);
  return TRUE;
}

static BOOL
desktop_resize (rdpContext *context)
{
  return gdi_resize (context->gdi,
                     freerdp_settings_get_uint32 (context->settings, FreeRDP_DesktopWidth),
                     freerdp_settings_get_uint32 (context->settings, FreeRDP_DesktopHeight));
}

static BOOL
post_connect (freerdp *instance)
{
  if (!gdi_init (instance, PIXEL_FORMAT_XRGB32))
    return FALSE;
  instance->context->update->DesktopResize = desktop_resize;
  freerdp_settings_set_bool (instance->context->settings, FreeRDP_DeactivateClientDecoding, TRUE);
  return TRUE;
}

static void
post_disconnect (freerdp *instance)
{
  gdi_free (instance);
}

static DWORD
verify_cert (freerdp *instance, const char *host, UINT16 port, const char *cn,
             const char *subject, const char *issuer, const char *fp, DWORD flags)
{
  return 2; /* accept for this session only (test certificate) */
}

static BOOL
client_new (freerdp *instance, rdpContext *context)
{
  instance->PreConnect = pre_connect;
  instance->PostConnect = post_connect;
  instance->PostDisconnect = post_disconnect;
  instance->VerifyCertificateEx = verify_cert;
  return TRUE;
}

static int
parse_offer (char *line)
{
  char *save = NULL;
  clear_offers ();
  for (char *tok = strtok_r (line, " \t\n", &save); tok; tok = strtok_r (NULL, " \t\n", &save))
    {
      char *eq = strchr (tok, '=');
      if (!eq || n_offers >= 32)
        return -1;
      *eq = 0;
      char *path = eq + 1;
      char *colon = strchr (tok, ':');
      Offer *o = &offers[n_offers];
      memset (o, 0, sizeof (*o));
      if (colon)
        {
          *colon = 0;
          o->name = strdup (colon + 1);
        }
      o->id = (UINT32) strtoul (tok, NULL, 0);
      FILE *f = fopen (path, "rb");
      if (!f)
        return -1;
      fseek (f, 0, SEEK_END);
      long n = ftell (f);
      fseek (f, 0, SEEK_SET);
      o->data = malloc (n ? n : 1);
      if (fread (o->data, 1, n, f) != (size_t) n)
        n = 0;
      fclose (f);
      o->size = (UINT32) n;
      n_offers++;
    }
  return n_offers;
}

static void *
stdin_thread (void *arg)
{
  char line[16384];
  while (fgets (line, sizeof (line), stdin))
    {
      if (!clip && strncmp (line, "quit", 4) && strncmp (line, "crash", 5))
        {
          emit ("ERROR no-channel");
          continue;
        }
      if (strncmp (line, "offer", 5) == 0)
        {
          pthread_mutex_lock (&lock);
          int n = parse_offer (line + 5);
          pthread_mutex_unlock (&lock);
          if (n < 0)
            {
              emit ("ERROR bad-offer");
              continue;
            }
          UINT rc = send_format_list ();
          emit ("OFFERED %d rc=%u", n, rc);
        }
      else if (strncmp (line, "delay", 5) == 0)
        {
          pthread_mutex_lock (&lock);
          sscanf (line + 5, "%lf %lf", &delay_ms_per_mib, &delay_fixed_ms);
          pthread_mutex_unlock (&lock);
          emit ("DELAY %.1f %.1f", delay_ms_per_mib, delay_fixed_ms);
        }
      else if (strncmp (line, "failall", 7) == 0)
        {
          pthread_mutex_lock (&lock);
          fail_all = atoi (line + 7);
          pthread_mutex_unlock (&lock);
          emit ("FAILALL %d", fail_all);
        }
      else if (strncmp (line, "paste", 5) == 0)
        {
          char out[4096];
          unsigned int id;
          if (sscanf (line + 5, "%i %4095s", &id, out) != 2)
            {
              emit ("ERROR bad-paste");
              continue;
            }
          CLIPRDR_FORMAT_DATA_REQUEST req = { 0 };
          pthread_mutex_lock (&lock);
          paste_id = id;
          strcpy (paste_out, out);
          paste_t0 = now_ms ();
          paste_pending = 1;
          pthread_mutex_unlock (&lock);
          req.common.msgType = CB_FORMAT_DATA_REQUEST;
          req.requestedFormatId = id;
          UINT rc = clip->ClientFormatDataRequest (clip, &req);
          if (rc)
            emit ("ERROR paste-send rc=%u", rc);
        }
      else if (strncmp (line, "crash", 5) == 0)
        {
          emit ("CRASHING");
          _exit (0);
        }
      else if (strncmp (line, "quit", 4) == 0)
        break;
    }
  freerdp_abort_connect_context (g_instance->context);
  return NULL;
}

int
main (int argc, char **argv)
{
  if (argc < 5)
    {
      fprintf (stderr, "usage: %s host port user pwfile [capsflags]\n", argv[0]);
      return 1;
    }
  if (argc > 5)
    caps_flags = (UINT32) strtoul (argv[5], NULL, 0);
  char pw[256] = { 0 };
  FILE *f = fopen (argv[4], "r");
  if (!f || !fgets (pw, sizeof (pw), f))
    return 1;
  fclose (f);
  pw[strcspn (pw, "\r\n")] = 0;

  RDP_CLIENT_ENTRY_POINTS ep = { 0 };
  ep.Version = RDP_CLIENT_INTERFACE_VERSION;
  ep.Size = sizeof (RDP_CLIENT_ENTRY_POINTS_V1);
  ep.ContextSize = sizeof (ProbeContext);
  ep.ClientNew = client_new;
  rdpContext *context = freerdp_client_context_new (&ep);
  if (!context)
    return 1;
  g_instance = context->instance;
  rdpSettings *s = context->settings;
  freerdp_settings_set_string (s, FreeRDP_ServerHostname, argv[1]);
  freerdp_settings_set_uint32 (s, FreeRDP_ServerPort, (UINT32) atoi (argv[2]));
  freerdp_settings_set_string (s, FreeRDP_Username, argv[3]);
  freerdp_settings_set_string (s, FreeRDP_Password, pw);
  memset (pw, 0, sizeof (pw));
  freerdp_settings_set_uint32 (s, FreeRDP_DesktopWidth, 800);
  freerdp_settings_set_uint32 (s, FreeRDP_DesktopHeight, 600);
  freerdp_settings_set_uint32 (s, FreeRDP_ColorDepth, 32);
  freerdp_settings_set_bool (s, FreeRDP_RemoteFxCodec, TRUE);
  freerdp_settings_set_bool (s, FreeRDP_SupportGraphicsPipeline, TRUE);
  freerdp_settings_set_bool (s, FreeRDP_GfxH264, FALSE);
  freerdp_settings_set_bool (s, FreeRDP_GfxAVC444, FALSE);
  freerdp_settings_set_bool (s, FreeRDP_GfxAVC444v2, FALSE);
  freerdp_settings_set_bool (s, FreeRDP_RedirectClipboard, TRUE);
  freerdp_settings_set_bool (s, FreeRDP_AudioPlayback, FALSE);
  freerdp_settings_set_bool (s, FreeRDP_DeviceRedirection, FALSE);
  freerdp_settings_set_bool (s, FreeRDP_IgnoreCertificate, TRUE);
  freerdp_settings_set_bool (s, FreeRDP_AutoReconnectionEnabled, FALSE);

  if (freerdp_client_start (context) != 0)
    return 1;
  if (!freerdp_connect (g_instance))
    {
      emit ("CONNECT_FAILED 0x%08X", freerdp_get_last_error (context));
      return 2;
    }
  emit ("CONNECTED");
  pthread_t th;
  pthread_create (&th, NULL, stdin_thread, NULL);

  HANDLE handles[MAXIMUM_WAIT_OBJECTS];
  while (!freerdp_shall_disconnect_context (context))
    {
      DWORD n = freerdp_get_event_handles (context, handles, ARRAYSIZE (handles));
      if (n == 0)
        break;
      if (WaitForMultipleObjects (n, handles, FALSE, 100) == WAIT_FAILED)
        break;
      if (!freerdp_check_event_handles (context))
        break;
    }
  emit ("DISCONNECTED");
  freerdp_disconnect (g_instance);
  freerdp_client_stop (context);
  freerdp_client_context_free (context);
  return 0;
}
