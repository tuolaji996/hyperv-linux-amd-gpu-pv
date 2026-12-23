# SPDX-License-Identifier: LicenseRef-MITNC-1.0
import sys,re
ts=[]
for l in open(sys.argv[1],errors='ignore'):
    if 'rdpgfx_recv_end_frame_pdu' in l:
        m=re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]',l)
        if m: h,mi,s,ms=map(int,m.groups()); ts.append(h*3600+mi*60+s+ms/1000)
if len(ts)<50: print('client_frames=%d (too few)'%len(ts)); sys.exit()
end=ts[-1]-0.5; ts=[t for t in ts if end-float(sys.argv[2])<=t<=end]   # last 10s = animation phase
d=sorted(b-a for a,b in zip(ts,ts[1:])); p99=d[int(len(d)*0.99)-1]
print('client: frames=%d avg_fps=%.1f low1pct_fps=%.1f median_ms=%.1f p99_ms=%.1f max_ms=%.1f'%(len(ts),(len(ts)-1)/(ts[-1]-ts[0]),1/max(p99,1e-4),d[len(d)//2]*1000,p99*1000,d[-1]*1000))
