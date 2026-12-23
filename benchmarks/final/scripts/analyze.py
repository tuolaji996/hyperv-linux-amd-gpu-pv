#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""analyze.py <run dir> : metrics of one bench.sh run -> metrics.json (+ text on stdout).
CPU: /proc utime+stime deltas between first and last sample of the window, in cores.
Client: rdpgfx RecvEndFramePdu timestamps (ms resolution) inside [T0, T1]; fps_avg = (n-1)/(t_last-t_first),
  low1 = 1 / P99 inter-frame interval (same definition as cfps.py); intervals median/P95/P99/max.
Bandwidth: server socket bytes_sent delta (ss -ti, TCP payload incl. TLS/RDP framing) and client-side sum of
  bitmapDataLength of RecvWireToSurface1Pdu (codec payload only) inside the window.
Encode latency: daemon's session-wide histogram lines (whole session incl. warm-up; hardware or x264)."""
import datetime, json, os, re, sys

O = sys.argv[1]
def rd(n):
    try: return open(os.path.join(O, n), errors='ignore').read()
    except OSError: return ''
w = json.load(open(os.path.join(O, 'window.json'))); T0, T1, HZ = w['T0'], w['T1'], w['hz']
S = [json.loads(l) for l in rd('samples.ndjson').splitlines() if l.strip()]
a, b = S[0], S[-1]; dt = b['t'] - a['t']
m = {'label': os.path.basename(O), 'window_s': round(dt, 2)}
for k in a['ticks']: m['cpu_' + k] = round((b['ticks'][k] - a['ticks'][k]) / HZ / dt, 3)
m['cpu_encoder'] = round(m['cpu_daemon'] + m['cpu_helper'] + m['cpu_bwrap'] + m['cpu_other_desc'], 3)
m['cpu_server_total'] = round(m['cpu_encoder'] + m['cpu_shell'], 3)
m['cpu_workload'] = round(m['cpu_chrome'] + m['cpu_app'], 3)
def roles(s, r): return {k: v for k, v in s['procs'].items() if k.startswith(r + ':')}
for r in ('daemon', 'helper'):
    for tag, s in (('start', a), ('end', b)):
        p = roles(s, r)
        m['rss_%s_%s' % (r, tag)] = sum(v['rss'] for v in p.values()) if p else None
        if r == 'helper': m['fds_helper_%s' % tag] = sum(v['fds'] for v in p.values()) if p else None
m['helper_pids'] = sorted({k for s in S for k in s['procs'] if k.startswith('helper:')})
m['mbit_socket'] = round((b['sock_sent'] - a['sock_sent']) * 8 / dt / 1e6, 3) if a['sock_sent'] >= 0 else None
m['nsock'] = b['nsock']
day = datetime.datetime.fromtimestamp(T0).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
ts = []; pay = 0; codecs = {}
for l in rd('client.log').splitlines():
    mm = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l)
    if not mm: continue
    t = day + int(mm[1]) * 3600 + int(mm[2]) * 60 + int(mm[3]) + int(mm[4]) / 1000
    if not (T0 <= t <= T1): continue
    if 'RecvEndFramePdu' in l: ts.append(t)
    elif 'RecvWireToSurface1Pdu' in l:
        x = re.search(r'bitmapDataLength: (\d+)', l); pay += int(x[1]) if x else 0
        c = re.search(r'codecId: RDPGFX_CODECID_(\w+)', l)
        if c: codecs[c[1]] = codecs.get(c[1], 0) + 1
    elif 'RDPGFX_CMDID_SURFACETOSURFACE' in l or 'SolidFill' in l: pass
m['codecs_in_window'] = codecs
m['mbit_client_payload'] = round(pay * 8 / dt / 1e6, 3)
if len(ts) > 2:
    d = sorted(y - x for x, y in zip(ts, ts[1:]))
    q = lambda p: d[min(len(d) - 1, max(0, int(round(len(d) * p)) - 1))]
    m.update(frames=len(ts), fps_avg=round((len(ts) - 1) / (ts[-1] - ts[0]), 2), fps_low1=round(1 / max(q(0.99), 1e-3), 2),
             gap_med_ms=round(q(0.5) * 1000, 1), gap_p95_ms=round(q(0.95) * 1000, 1), gap_p99_ms=round(q(0.99) * 1000, 1),
             gap_max_ms=round(d[-1] * 1000, 1))
g = rd('grd.log')
c = re.search(r'AVC encode session closed \((\w+), reference scheme (\d+)\): (\d+) hardware pictures \((\d+) aux, (\d+) kB\), (\d+) x264 pictures, (\d+) helper starts, (\d+) recycles, (\d+) init failures, (\d+) timeouts, (\d+) other failures, max (\d+) open fds', g)
if c:
    m['session'] = dict(zip(['mode', 'scheme', 'hw_pictures', 'hw_aux', 'hw_kB', 'x264_pictures', 'helper_starts', 'recycles',
                             'init_failures', 'timeouts', 'other_failures', 'max_helper_fds'], [c[1]] + [int(x) for x in c.groups()[1:]]))
for name in ('hardware', 'x264'):
    x = re.search(r'AVC %s encode latency over (\d+) pictures: median ([\d.]+) ms, p95 ([\d.]+) ms, p99 ([\d.]+) ms, max ([\d.]+) ms' % name, g)
    if x: m['enc_lat_' + name] = {'n': int(x[1]), 'med': float(x[2]), 'p95': float(x[3]), 'p99': float(x[4]), 'max': float(x[5])}
m['grd_warnings'] = len(re.findall(r'(WARNING|CRITICAL)', g))
m['helper_fail_lines'] = len(re.findall(r'Hardware AVC helper \(pid \S+\) (failed|is incompatible)|Failed to spawn hardware AVC helper', g))
m['x264_session_lines'] = len(re.findall(r'Created x264 encode session', g))
m['alive'] = rd('alive').strip(); m['leftover'] = [l for l in rd('leftover').splitlines() if l.startswith(('STILL', 'ZOMBIE'))]
m['shell_d3d12_maps'] = rd('shell_d3d12_maps').strip()
m['load_before'] = rd('load_before').split('\n')[0]; m['psi_before'] = rd('load_before').split('\n')[1] if '\n' in rd('load_before') else ''
s = m.get('session')
m['valid'] = bool(m.get('frames')) and 'client=y' in m['alive'] and not m['leftover'] and \
    (s is None or (s['init_failures'] + s['timeouts'] + s['other_failures'] == 0)) and m['helper_fail_lines'] == 0
json.dump(m, open(os.path.join(O, 'metrics.json'), 'w'), indent=1)
print(json.dumps(m, indent=1))
