"""Peak memory of `firth run` for an answer that a stand-in VM gives: peak.py <firth> <MiB> [shape...]"""
import subprocess,sys,os,time
D=os.path.dirname(os.path.abspath(__file__)); firth=sys.argv[1]; size=int(float(sys.argv[2])*2**20); want=sys.argv[3:]
REAL=os.path.abspath('src/runtime/vm/target/release/firth-vm')
def items(one,n): return '['+(one+',')*(n-1)+one+']'
def seq(e,v):
    if e in KIND: return f'{{"type":"{KIND[e]}","value":{v}}}'
    return f'{{"type":"seq","element":"{e}","value":{v}}}'
KIND={'Int':'seq-int','Bool':'seq-bool'}
def rep(e,one): return seq(e,items(one,size//(len(one.encode())+1)))
def pow2(e,one):
    # one more than a power of two: the array has just grown, and both copies were alive
    n=size//(len(one.encode())+1); return seq(e,items(one,(1<<(n.bit_length()-1))+1))
def nest(n,v): return '['*n+v+']'*n
def deepseq():
    e='Int'
    for _ in range(20): e=f'Seq({e})'
    return seq(e,items(nest(20,'0'),size//42))
S={
 'ints 0':lambda:rep('Int','0'),'ints 256':lambda:rep('Int','256'),'ints -1':lambda:rep('Int','-1'),
 'ints 64 bit':lambda:rep('Int','9223372036854775807'),
 'ints 0 pow2':lambda:pow2('Int','0'),'ints -1 pow2':lambda:pow2('Int','-1'),
 'seq-int 0':lambda:f'{{"type":"seq-int","value":{items("0",size//2)}}}',
 'seq-int -1':lambda:f'{{"type":"seq-int","value":{items("-1",size//3)}}}',
 'bools':lambda:rep('Bool','true'),'units':lambda:rep('Unit','null'),
 '[]':lambda:rep('Seq(Int)','[]'),'[] pow2':lambda:pow2('Seq(Int)','[]'),
 '[0]':lambda:rep('Seq(Int)','[0]'),'[0] pow2':lambda:pow2('Seq(Int)','[0]'),'[-1]':lambda:rep('Seq(Int)','[-1]'),'[-1] pow2':lambda:pow2('Seq(Int)','[-1]'),
 '[0,0,0,0,0]':lambda:rep('Seq(Int)','[0,0,0,0,0]'),'[[]]':lambda:rep('Seq(Seq(Int))','[[]]'),'[[0]]':lambda:rep('Seq(Seq(Int))','[[0]]'),
 '20 deep':deepseq,
 '""':lambda:rep('Text','""'),'"" pow2':lambda:pow2('Text','""'),'"a"':lambda:rep('Text','"a"'),'"\\n"':lambda:rep('Text','"\\n"'),
 'one text':lambda:'{"type":"text","value":"'+'a'*size+'"}','one text \\n':lambda:'{"type":"text","value":"'+'\\n'*(size//2)+'"}',
 'one text u0001':lambda:'{"type":"text","value":"'+'\\u0001'*(size//6)+'"}',
 'one text u0080':lambda:'{"type":"text","value":"'+'\u0080'*(size//2)+'"}',
 'one text u2028':lambda:'{"type":"text","value":"'+'\u2028'*(size//3)+'"}',
 'one bytes pow2':lambda:(lambda n:'{"type":"text","value":{"bytes":'+items('0',n)[:-1]+',255]}}')(1<<((size//2).bit_length()-1)),
 'one bytes':lambda:'{"type":"text","value":{"bytes":'+items('0',size//2)[:-1]+',255]}}',
 'many bytes':lambda:rep('Text','{"bytes":[255]}'),
 'bytes in a seq':lambda:seq('Text','[{"bytes":'+items('0',size//2)[:-1]+',255]}]'),
 'stop nodes':lambda:rep('Chain','{"stop":{}}'),
 'nest':lambda:'{"type":"node","name":"Nest","value":'+'{"k":['*(size//8)+'{"k":[]}'+']}'*(size//8)+'}',
 'many nests':lambda:'{"type":"node","name":"Nest","value":{"k":'+items('{"k":[]}',size//9)+'}}',
 'pairs':lambda:'{"type":"node","name":"Wa","value":{"p":'+items('{"a":0,"b":-1}',size//15)+'}}',
 'nest -> 2':lambda:'{"type":"node","name":"Nest","value":'+'{"k":[{"k":[]},'*(size//17)+'{"k":[]}'+']}'*(size//17)+'}',
 'variant':lambda:'{"type":"node","name":"Ta","value":'+'{"l":{"value":['*(size//18)+'{"n":{}}'+']}}'*(size//18)+'}',
 'm30':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'['*30)*(size//66)+'{"k":[]}'+(']'*30+'}')*(size//66)+'}',
 'm30 wide':lambda:'{"type":"node","name":"Mm","value":{"k":'+'['*29+items('{"k":[]}',size//9)+']'*29+'}}',
 'm30 two':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'[[],'*0+'['*29+'[],['*0+'['+'{"k":[]},')*(size//75)+'{"k":[]}'+(']'*30+'}')*(size//75)+'}',
 'm30 pairs':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'[[],'*29+'[')*(size//153)+'{"k":[]}'+(']'*30+'}')*(size//153)+'}',
 'v30':lambda:'{"type":"node","name":"Va","value":'+('{"c":{"value":'+'['*30)*(size//77)+'{"a":{}}'+(']'*30+'}}')*(size//77)+'}',
 'enums':lambda:'{"type":"node","name":"Va","value":{"c":{"value":'+'['*29+items('{"a":{}}',size//9)+']'*29+'}}}',
 't30':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'['*30)*(size//153)+'{"k":[]}'+(']'+',[]]'*29+'}')*(size//153)+'}',
 't30 bad':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'['*30)*(size//153)+'{"k":[7]}'+(']'+',[]]'*29+'}')*(size//153)+'}',
 'one text u007f':lambda:'{"type":"text","value":"'+'\x7f'*size+'"}',
 'm30 bad':lambda:'{"type":"node","name":"Mm","value":'+('{"k":'+'['*30)*(size//66)+'7'+(']'*30+'}')*(size//66)+'}',
 'chain':lambda:'{"type":"node","name":"Chain","value":'+'{"next":{"value":'*(size//19)+'{"stop":{}}'+'}}'*(size//19)+'}',
}
TAIL=',"cost":{"steps":46,"total":50,"kernel":46},"trap":null,"trap_subcode":null,"location":null,"fault_kernel_cost":null,"limit":null,"world_observation":{"states":[]},"verification":{"schema":"firth.vm-verification.v1","admission":"structural-digest-recheck","image_evidence":"legacy-content-identifiers-not-authenticated-proofs","refinements":"not-checked","patch_admission":"external-verifier-unauthenticated"}}'
vm=D+'/fake.sh'; ans=D+f'/fake.ans.{os.getpid()}'
open(vm,'w').write(f'#!/bin/sh\n[ "$1" != free-memory ] || exec {REAL} "$@"\ncat >/dev/null\nexec cat "$FAKE"\n'); os.chmod(vm,0o755)
def run(lit,pre=None):
    open(ans,'w').write('{"request_id":"run","executor":"production","status":"success","stack":[{"kind":"literal","literal":'+lit+'}]'+TAIL+'\n')
    n=os.path.getsize(ans); t=time.time(); name=D+f'/out.{os.getpid()}'
    with open(name,'wb') as out:
        p=subprocess.Popen([firth,'run',D+'/shapes.firth','--root',D,'--entry','chain','--stack','[3]','--vm',vm],stdout=out,stderr=subprocess.PIPE,env={**os.environ,'FAKE':ans},preexec_fn=pre)
        err=p.stderr.read(); _,st,ru=os.wait4(p.pid,0); p.returncode=0
    o=os.path.getsize(name); os.remove(name); os.remove(ans)
    return n,o,os.waitstatus_to_exitcode(st),ru.ru_maxrss*(1 if sys.platform=="darwin" else 1024),time.time()-t,err[-200:]
if __name__=='__main__':
    base=run('{"type":"int","value":0}')[3]; print(f'base {base/1e6:.0f} MB')
    for k in want or S:
        n,o,c,m,t,e=run(S[k]()); print(f'{k:16} answer {n/1e6:6.1f} MB out {o/1e6:6.1f} exit {c} peak {m/1e6:6.0f} MB  per byte {(m-base)/n:5.1f}  {t:4.1f}s {e if c else ""}',flush=True)
