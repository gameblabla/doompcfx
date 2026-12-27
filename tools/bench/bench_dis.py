# bench_dis.py NAME MAP _func: disassembly with the costs of each 32-byte block.
import os
R=os.environ.get("BENCH_DIR","/tmp/doom-bench")+"/r/"
LLVM=os.environ.get("V810_LLVM",os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../../pcfx_toolchain/toolchain/v810-llvm"))+"/bin/"
import sys,csv,subprocess,collections
S=R; N=LLVM
n,m,f=sys.argv[1:4]
fr=sum(1 for _ in open(f'{S}{n}/{m}.fr'))
H={int(r['addr'],16):r for r in csv.DictReader(open(f'{S}{n}/{m}.csv'))}
P={int(r['addr'],16):r for r in csv.DictReader(open(f'{S}{n}/{m}.pen')) if r['kind']=='B'}
last=None
for l in subprocess.check_output([N+'llvm-objdump','-d','--no-show-raw-insn',f'--disassemble-symbols={f}',f'{S}{n}/{m}.elf'],text=True).splitlines():
    p=l.strip().split(':',1)
    try: a=int(p[0],16)
    except: continue
    b=a&~31
    if b!=last:
        last=b; r=H.get(b); q=P.get(b)
        if r: print(f"--- {b:05x} cnt {int(r['count'])/fr:7.0f} cyc {int(r['cycles'])/fr:7.0f} miss {int(r['misses'])/fr:6.0f} cpg {int(q['code_pen_cyc'])/fr if q else 0:5.0f} dpg {int(q['data_pen_cyc'])/fr if q else 0:5.0f} kw {int(q['kram_latch_wait'])/fr if q else 0:5.0f}")
        else: print(f'--- {b:05x} -')
    print('  ',l.strip())
