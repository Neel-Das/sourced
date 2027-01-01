import json,sys,time,torch,random,numpy as np,re
from transformers import AutoTokenizer,AutoModelForSequenceClassification as M,get_linear_schedule_with_warmup as S
name,tag,mins,freeze,bs,lr,ML=sys.argv[1],sys.argv[2],float(sys.argv[3]),int(sys.argv[4]),int(sys.argv[5]),float(sys.argv[6]),int(sys.argv[7])
D=json.load(open('ei.json')); extra=json.load(open(sys.argv[8])) if len(sys.argv)>8 else []
L=['raised','lowered','noDifference','notReported']; random.seed(0); torch.manual_seed(0)
tk=AutoTokenizer.from_pretrained(name); m=M.from_pretrained(name,num_labels=4,ignore_mismatched_sizes=True).to('mps')
if freeze:
    for n,p in m.named_parameters():
        k=re.search(r'layer\.(\d+)\.',n)
        if 'embeddings' in n or k and int(k[1])<freeze: p.requires_grad=False
def enc(b):
    q=[f"{r['t']} ; {r['o']}" for r in b]
    # keep the end: that's where results are
    o=[]
    for s,r in zip(q,b):
        qi=tk.encode(s,add_special_tokens=False)[:60]; ai=tk.encode(r['a'],add_special_tokens=False); ai=ai[-(ML-len(qi)-3):]
        o.append((qi,ai))
    n=max(len(x)+len(y)+3 for x,y in o); n=min(ML,(n+31)//32*32); I=torch.zeros(len(o),n,dtype=torch.long)+tk.pad_token_id; A=torch.zeros(len(o),n,dtype=torch.long); T=torch.zeros(len(o),n,dtype=torch.long)
    for k,(x,y) in enumerate(o):
        z=[tk.cls_token_id]+x+[tk.sep_token_id]+y+[tk.sep_token_id]; I[k,:len(z)]=torch.tensor(z); A[k,:len(z)]=1; T[k,len(x)+2:len(z)]=1
    return dict(input_ids=I.to('mps'),attention_mask=A.to('mps'),token_type_ids=T.to('mps'))
def logits(rows,bs=32):
    m.eval(); o=[None]*len(rows); ix=sorted(range(len(rows)),key=lambda i:len(rows[i]['a']))
    with torch.no_grad():
        for i in range(0,len(ix),bs):
            z=m(**enc([rows[j] for j in ix[i:i+bs]])).logits.float().cpu().numpy()
            for j,v in zip(ix[i:i+bs],z): o[j]=v
    m.train(); return np.array(o)
def rep(rows,z,T=1):
    y=np.array([L.index(r['l']) for r in rows]); p=np.exp(z/T-(z/T).max(1,keepdims=True)); p/=p.sum(1,keepdims=True); h=p.argmax(1); c=p.max(1)
    from sklearn.metrics import f1_score
    s=f"acc {np.mean(h==y):.3f} F1 {f1_score(y,h,average='macro'):.3f}"
    for t in(.8,.9,.95): k=(c>=t)&(h!=3); s+=f" | @{t}: shown {k.sum()/max(1,(y!=3).sum()):.2f} right {np.mean(h[k]==y[k]) if k.any() else 0:.3f}"
    return s
if __name__=='__main__':
    tr=D['train']+extra; val=D['validation']; steps=None; t0=time.time(); ps=[p for p in m.parameters() if p.requires_grad]
    opt=torch.optim.AdamW(ps,lr=lr,weight_decay=.01); W=torch.tensor([1.,1.,1.,1.]).to('mps'); step=0; order=[]; losses=[]
    def batches():
        while True:
            x=tr[:]; random.shuffle(x)
            for i in range(0,len(x),bs*40):
                c=sorted(x[i:i+bs*40],key=lambda r:len(r['a'])); b=[c[j:j+bs] for j in range(0,len(c),bs)]; random.shuffle(b); yield from b
    for b in batches():
        f=(time.time()-t0)/(mins*60)
        if f>=1: break
        for g in opt.param_groups: g['lr']=lr*min(1,f/.06)*(1-f)
        with torch.autocast('mps',dtype=torch.float16): z=m(**enc(b)).logits
        l=torch.nn.functional.cross_entropy(z.float(),torch.tensor([L.index(r['l']) for r in b]).to('mps'),label_smoothing=.03); l.backward(); torch.nn.utils.clip_grad_norm_(ps,1.); opt.step(); opt.zero_grad(); losses.append(l.item()); step+=1
        if step in(20,100) or step%300==0: print(step,f"{step*bs/(time.time()-t0):.1f} ex/s epoch {step*bs/len(tr):.2f} loss {np.mean(losses[-100:]):.3f}",flush=True)
    m.save_pretrained('m-'+tag); tk.save_pretrained('m-'+tag)
    zv=logits(val); best=min(np.arange(.6,3,.05),key=lambda T:-np.mean([ (v/T-np.log(np.exp(v/T-(v/T).max()).sum())-(v/T).max())[L.index(r['l'])] for v,r in zip(zv,val)]))
    json.dump(dict(T=float(best)),open(f'm-{tag}/temp.json','w')); print('T',best,'VAL',rep(val,zv,best)); print('TEST',rep(D['test'],logits(D['test']),best),f"total {(time.time()-t0)/60:.1f}m")
