#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""aggA.py [prefix] : per-run table + mean [min..max] per config x resolution from runs/A_*/metrics.json"""
import glob, json, os, re, sys
FA = os.path.dirname(os.path.abspath(__file__)); pre = sys.argv[1] if len(sys.argv) > 1 else 'A_'
runs = []
for p in sorted(glob.glob(os.path.join(FA, 'runs', pre + '*', 'metrics.json'))):
    m = json.load(open(p)); runs.append(m)
def key(m):
    x = re.match(r'A2?_(\w+?)_(\d+)_r(\d+)(.*)', m['label']); return x[1] + x[4], x[2], int(x[3])
order = {'rfx': 1, 'x264': 2, 'hw420': 3, 'hw444': 4}
print('## per run')
print('| run | valid | server CPU | daemon | helper+bwrap | shell | chrome+app | client | fps avg/1%low | gap med/p95/p99/max ms | Mbit/s sock / payload | enc lat med/p95/p99 ms | RSS daemon s->e MB | RSS helper s->e MB | helper fds s->e | hw pics (aux) / x264 pics / fail | load1 before | PSI some avg10 |')
print('|' + '---|' * 18)
for m in sorted(runs, key=lambda m: (key(m)[1], order.get(key(m)[0].split('_')[0], 9), key(m)[0], key(m)[2])):
    s = m.get('session'); lat = m.get('enc_lat_hardware') or m.get('enc_lat_x264')
    print('| %s | %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %s/%s | %s/%s/%s/%s | %.2f / %.2f | %s | %s->%s | %s->%s | %s->%s | %s | %s | %s |' % (
        m['label'], 'yes' if m['valid'] else 'NO', m['cpu_server_total'], m['cpu_daemon'], m['cpu_helper'] + m['cpu_bwrap'], m['cpu_shell'],
        m['cpu_workload'], m['cpu_client'], m.get('fps_avg'), m.get('fps_low1'), m.get('gap_med_ms'), m.get('gap_p95_ms'), m.get('gap_p99_ms'),
        m.get('gap_max_ms'), m['mbit_socket'], m['mbit_client_payload'], '%s/%s/%s' % (lat['med'], lat['p95'], lat['p99']) if lat else 'n/a',
        m['rss_daemon_start'], m['rss_daemon_end'], m.get('rss_helper_start') or '-', m.get('rss_helper_end') or '-', m.get('fds_helper_start') or '-',
        m.get('fds_helper_end') or '-',
        '%d (%d) / %d / %d' % (s['hw_pictures'], s['hw_aux'], s['x264_pictures'], s['init_failures'] + s['timeouts'] + s['other_failures'] + m['helper_fail_lines']) if s else ('n/a (RFX)' if 'rfx' in m['label'] else 'n/a (no helper)'),
        m['load_before'].split()[0], m['psi_before'].split()[1].split('=')[1] if m['psi_before'] else '?'))
print()
groups = {}
for m in runs: c, r, _ = key(m); groups.setdefault((r, c), []).append(m)
def f(ms, k, fmt='%.2f'):
    v = [k(m) for m in ms]; v = [x for x in v if x is not None]
    if not v: return 'n/a'
    return (fmt + ' [' + fmt + '..' + fmt + ']') % (sum(v) / len(v), min(v), max(v))
print('## mean [min..max] across repetitions')
print('| config | res | n (valid) | server CPU cores | encoder CPU (daemon / helper+bwrap) | shell | client CPU | FPS avg | FPS 1% low | client gap median / P95 / P99 ms | server encode latency med / P95 / P99 ms (session) | Mbit/s (socket) |')
print('|' + '---|' * 12)
for (r, c), ms in sorted(groups.items(), key=lambda x: (x[0][0], order.get(x[0][1].split('_')[0], 9), x[0][1])):
    lat = lambda m, q: (m.get('enc_lat_hardware') or m.get('enc_lat_x264') or {}).get(q)
    print('| %s | %sp | %d (%d) | %s | %s (%s / %s) | %s | %s | %s | %s | %s / %s / %s | %s / %s / %s | %s |' % (
        c, r, len(ms), sum(m['valid'] for m in ms), f(ms, lambda m: m['cpu_server_total']), f(ms, lambda m: m['cpu_encoder']),
        f(ms, lambda m: m['cpu_daemon']), f(ms, lambda m: m['cpu_helper'] + m['cpu_bwrap']), f(ms, lambda m: m['cpu_shell']), f(ms, lambda m: m['cpu_client']),
        f(ms, lambda m: m.get('fps_avg'), '%.1f'), f(ms, lambda m: m.get('fps_low1'), '%.1f'),
        f(ms, lambda m: m.get('gap_med_ms'), '%.0f'), f(ms, lambda m: m.get('gap_p95_ms'), '%.0f'), f(ms, lambda m: m.get('gap_p99_ms'), '%.0f'),
        f(ms, lambda m: lat(m, 'med'), '%.1f'), f(ms, lambda m: lat(m, 'p95'), '%.1f'), f(ms, lambda m: lat(m, 'p99'), '%.1f'),
        f(ms, lambda m: m['mbit_socket'], '%.1f')))
