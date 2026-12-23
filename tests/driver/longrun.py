#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""longrun.py <label> <frames> <env KEY=VAL,...|-> [extra ffmpeg encoder args...]
Continuous 1080p hardware H.264 encode (looped source, unpaced, output discarded).
Watchdog: if no new frame is reported for 15 s the run is declared hung and killed.
Run inside the namespace that has libamdenc64.so in the AMD driver dir."""
import os, re, subprocess, sys, threading, time
B = os.environ['GPUPV_WORK']  # reference layout: private FFmpeg build in $GPUPV_WORK/ff/root; W = '/dev/shm/gpupv-enc'
label, frames, envs = sys.argv[1], int(sys.argv[2]), sys.argv[3]
extra = sys.argv[4:]
env = dict(os.environ, GALLIUM_DRIVER='d3d12', LIBVA_DRIVER_NAME='d3d12', LD_LIBRARY_PATH=B + '/ff/root/usr/lib/x86_64-linux-gnu')
if envs != '-':
    env.update(kv.split('=', 1) for kv in envs.split(','))
cmd = [B + '/ff/root/usr/bin/ffmpeg', '-hide_banner', '-loglevel', 'info', '-stats', '-y', '-vaapi_device', '/dev/dri/renderD128',
       '-stream_loop', '-1', '-f', 'rawvideo', '-pix_fmt', 'nv12', '-s', '1920x1080', '-r', '60', '-i', W + '/src1080.nv12',
       '-frames:v', str(frames), '-vf', 'format=nv12,hwupload', '-c:v', 'h264_vaapi', '-profile:v', 'high',
       '-rc_mode', 'CBR', '-b:v', '12M', '-maxrate', '12M', '-bf', '0', '-g', '300'] + extra + ['-f', 'h264', '/dev/null']
p = subprocess.Popen(cmd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
state = {'frame': 0, 't': time.time(), 'rss': 0}
def reader():
    buf = b''
    while True:
        c = p.stderr.read(256)
        if not c: break
        buf = (buf + c)[-2000:]
        m = re.findall(rb'frame=\s*(\d+)', buf)
        if m:
            f = int(m[-1])
            if f != state['frame']: state['frame'] = f; state['t'] = time.time()
threading.Thread(target=reader, daemon=True).start()
t0 = time.time(); rss0 = None; hung = False
def rss():
    try: return int(open(f'/proc/{p.pid}/statm').read().split()[1]) * 4 // 1024
    except Exception: return 0
while p.poll() is None:
    time.sleep(1)
    if rss0 is None and time.time() - t0 > 5: rss0 = rss()
    state['rss'] = rss() or state['rss']
    if time.time() - state['t'] > 15:
        hung = True; p.kill(); break
p.wait(); dt = time.time() - t0
print(f"{label:24s} {'HUNG' if hung else 'ok  '} frames_done={state['frame']}/{frames} rc={p.returncode} "
      f"time={dt:.0f}s avg_fps={state['frame']/max(dt - (15 if hung else 0), 1):.0f} rss_mb={rss0}->{state['rss']}", flush=True)
