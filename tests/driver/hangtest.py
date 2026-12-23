#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""hangtest.py <n> <label> <out ext> [extra encoder args...] : repeated 1080p hw H.264 encodes; counts hangs."""
import os, subprocess, sys, time
B=os.environ['GPUPV_WORK']  # reference layout: private FFmpeg build in $GPUPV_WORK/ff/root; W='/dev/shm/gpupv-enc'
n=int(sys.argv[1]); label=sys.argv[2]; ext=sys.argv[3]; extra=sys.argv[4:]
env=dict(os.environ, GALLIUM_DRIVER='d3d12', LIBVA_DRIVER_NAME='d3d12', LD_LIBRARY_PATH=B+'/ff/root/usr/lib/x86_64-linux-gnu')
ok=hang=err=0; where=[]
for i in range(n):
    out=f'{W}/hang_{label}.{ext}'
    cmd=[B+'/ff/root/usr/bin/ffmpeg','-hide_banner','-loglevel','info','-stats','-y','-vaapi_device','/dev/dri/renderD128',
         '-f','rawvideo','-pix_fmt','nv12','-s','1920x1080','-r','60','-i',W+'/src1080.nv12','-vf','format=nv12,hwupload',
         '-c:v','h264_vaapi','-rc_mode','CBR','-b:v','12M','-maxrate','12M','-bf','0','-g','300']+extra+[out]
    p=subprocess.Popen(cmd,env=env,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
    try:
        _,e=p.communicate(timeout=15)
        if p.returncode==0: ok+=1
        else: err+=1
    except subprocess.TimeoutExpired:
        p.kill(); _,e=p.communicate(); hang+=1
        fr=[l for l in e.decode(errors='ignore').replace('\r','\n').split('\n') if l.startswith('frame=')]
        where.append(fr[-1].split('fps')[0].strip() if fr else 'frame=0')
print(f'{label:28s} ok={ok} hang={hang} err={err} of {n}  hang_at={where}', flush=True)
