# bench_prof.py NAME "maps" [top]: per function and frame, time, misses, DRAM page and KRAM waits.
import os
R=os.environ.get("BENCH_DIR","/tmp/doom-bench")+"/r/"
LLVM=os.environ.get("V810_LLVM",os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../../pcfx_toolchain/toolchain/v810-llvm"))+"/bin/"
import sys,csv,subprocess,bisect
S=R
NM=LLVM+'llvm-nm'
n=sys.argv[1]; maps=sys.argv[2].split(); top=int(sys.argv[3]) if len(sys.argv)>3 else 30
A={}
for m in maps:
    sy=[]
    for l in subprocess.check_output([NM,'-nS',f'{S}{n}/{m}.elf'],text=True).splitlines():
        p=l.split()
        if len(p) in(3,4) and p[-2] in 'tT': sy.append((int(p[0],16),p[-1]))
    ad=[x[0] for x in sy]; fr=sum(1 for _ in open(f'{S}{n}/{m}.fr'))
    def nm(a):
        i=bisect.bisect_right(ad,a+31)-1   # bucket straddles: take the last symbol starting in it
        i0=bisect.bisect_right(ad,a)-1
        return sy[i0][1] if i0>=0 else '?'
    for r in csv.DictReader(open(f'{S}{n}/{m}.csv')):
        e=A.setdefault(nm(int(r['addr'],16)),[0]*7); e[0]+=int(r['cycles'])/fr; e[1]+=int(r['misses'])/fr; e[2]+=int(r['count'])/fr
    for r in csv.DictReader(open(f'{S}{n}/{m}.pen')):
        if r['kind']!='B': continue
        e=A.setdefault(nm(int(r['addr'],16)),[0]*7); e[3]+=int(r['code_pen_cyc'])/fr; e[4]+=int(r['data_pen_cyc'])/fr; e[5]+=int(r['kram_latch_wait'])/fr
k=len(maps); T=[sum(e[i] for e in A.values()) for i in range(6)]
print(f"{'function':32s} {'ms/fr':>7s} {'%':>5s} {'instr':>7s} {'miss':>6s} {'codepg':>7s} {'datapg':>7s} {'kramwait':>8s}")
for f,e in [('TOTAL',T)]+sorted(A.items(),key=lambda x:-x[1][0])[:top]:
    print(f"{f[:32]:32s} {e[0]/k/21477.27:7.3f} {100*e[0]/T[0]:5.1f} {e[2]/k:7.0f} {e[1]/k:6.0f} {e[3]/k:7.0f} {e[4]/k:7.0f} {e[5]/k:8.0f}")
