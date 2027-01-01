import sys,json,random,time,re
base,tag,mins,lr=sys.argv[1],sys.argv[2],float(sys.argv[3]),sys.argv[4]; sys.argv=['x',base,tag,str(mins),'4','16',lr,'288']
exec(open('train.py').read().split("if __name__=='__main__':")[0])
import os
def soft(z,T): p=np.exp(z/T-(z/T).max(1,keepdims=True)); return p/p.sum(1,keepdims=True)
N=[]
for s in 'AB':
    if not os.path.exists(f'tune{s}_labels.json'): continue
    g=json.load(open(f'tune{s}_labels.json'))
    N+=[dict(t=x['treatment'],o=x['outcome'],a=x['abstract'],l=g[str(x['n'])]) for x in json.load(open(f'tune{s}.json')) if g.get(str(x['n'])) in L]
tops=sorted({(r['t'],r['o']) for r in N}); random.seed(11); hold=set(random.sample(tops,5)); ho=[r for r in N if (r['t'],r['o']) in hold]; tu=[r for r in N if (r['t'],r['o']) not in hold]
print('tune',len(tu),'held',len(ho),hold)
T2=[dict(t=x['treatment'],o=x['outcome'],a=x['abstract'],l='raised',n=str(x['n'])) for x in json.load(open('test200.json'))]
from score import score
def test(name,T):
    p=soft(logits(T2),T); lab={r['n']:L[i] for r,i in zip(T2,p.argmax(1))}; cf={r['n']:float(c) for r,c in zip(T2,p.max(1))}; score(lab,name,cf,(0,.7,.8,.85,.9,.95)); json.dump([lab,cf],open(f'pred-{tag}.json','w'))
print('BEFORE held',rep(ho,logits(ho))); test('before',1)
t0=time.time(); ps=[p for p in m.parameters() if p.requires_grad]; opt=torch.optim.AdamW(ps,lr=float(lr),weight_decay=.01); step=0
def stream():
    while True:
        x=tu+random.sample(D['train'],2*len(tu)); random.shuffle(x)
        for i in range(0,len(x)-15,16): yield x[i:i+16]
for b in stream():
    f=(time.time()-t0)/(mins*60)
    if f>=1: break
    for g in opt.param_groups: g['lr']=float(lr)*min(1,f/.05)*(1-f)
    with torch.autocast('mps',dtype=torch.float16): z=m(**enc(b)).logits
    l=torch.nn.functional.cross_entropy(z.float(),torch.tensor([L.index(r['l']) for r in b]).to('mps'),label_smoothing=.05); l.backward(); torch.nn.utils.clip_grad_norm_(ps,1.); opt.step(); opt.zero_grad(); step+=1
    if step%100==0: print('step',step,round(time.time()-t0),'s loss',round(l.item(),3),flush=True)
print('steps',step,'passes over tuning',step*16/3/len(tu)); m.save_pretrained('m-'+tag); tk.save_pretrained('m-'+tag)
z=logits(ho); nll=lambda T:-np.mean([np.log(soft(v[None],T)[0][L.index(r['l'])]+1e-9) for v,r in zip(z,ho)]); T=float(min(np.arange(.6,3,.05),key=nll)); json.dump(dict(T=T),open(f'm-{tag}/temp.json','w'))
print('AFTER T',T,'held',rep(ho,z,T)); print('EI test',rep(D['test'][:400],logits(D['test'][:400]),T)); test('after',T)
