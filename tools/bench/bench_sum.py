# bench_sum.py NAME [BASE]: ms per phase of each map, and frames whose pixels differ from BASE.
import os
R=os.environ.get("BENCH_DIR","/tmp/doom-bench")+"/r/"
LLVM=os.environ.get("V810_LLVM",os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../../pcfx_toolchain/toolchain/v810-llvm"))+"/bin/"
import sys,glob,os
S=R
n=sys.argv[1]; b=sys.argv[2] if len(sys.argv)>2 else None
def rd(n,m):
    L=[l.split() for l in open(S+n+'/'+m+'.fr')]
    return [l[0] for l in L],[list(map(int,l[1:])) for l in L]
K=21477.27
print('map  frames |  tics  setup    bsp  planes masked   hud+   busy(ms/frame) | total incl wait')
tot=0;btot=0
for f in sorted(glob.glob(S+n+'/*.fr')):
    m=os.path.basename(f)[:-3]; h,c=rd(n,m); N=len(c)
    if not N: print(m,'no frames'); continue
    a=[sum(r[i] for r in c)/N/K for i in range(16)]
    # 0 loop,1 display,2 bsp,3 planes,4 masked,5 render_end,6 flushed,15 frame(flush spin)
    busy=a[0]+a[1]+a[2]+a[3]+a[4]+a[5]+a[6]
    s=f'E1M{m} {N:6d} | {a[0]:6.2f} {a[1]:6.2f} {a[2]:6.2f} {a[3]:6.2f} {a[4]:6.2f} {a[5]+a[6]:6.2f} {busy:7.3f} | {busy+a[15]:7.3f}'
    tot+=busy
    if b and os.path.exists(S+b+'/'+m+'.fr'):
        h2,c2=rd(b,m); k=min(N,len(c2)); d=sum(x!=y for x,y in zip(h[:k],h2[:k]))
        first=next((i for i in range(k) if h[i]!=h2[i]),None)
        bb=sum(sum(r[:7]) for r in c2)/len(c2)/K; btot+=bb
        s+=f'  vs {b}: {100*(busy/bb-1):+.2f}%  diff frames {d}/{k} first {first}'
    print(s)
print(f'sum busy {tot:.3f}'+(f'  base {btot:.3f}  {100*(tot/btot-1):+.2f}%' if btot else ''))
