import csv,json,random,re,glob,os,collections
random.seed(1); R='data/ei/annotations/'
abst={}
for f in glob.glob(R+'abstracts/*.abst'):
    t=open(f).read(); abst[re.sub(r'\D','',os.path.basename(f))]=re.sub(r'\s+',' ',re.sub(r'<[^>]+>','',t.replace('ABSTRACT.',''))).strip()
pr={r['PromptID']:r for r in csv.DictReader(open(R+'prompts_merged.csv'))}
votes=collections.defaultdict(list); 
for r in csv.DictReader(open(R+'annotations_merged.csv')):
    if r['Valid Label']=='True': votes[r['PromptID']].append((int(r['Label Code']),r['In Abstract']=='True'))
sp={}
for s in('train','validation','test'):
    for i in open(R+f'splits/{s}_article_ids.txt').read().split(): sp[re.sub(r'\D','',i)]=s
out=collections.defaultdict(list); byart=collections.defaultdict(list)
L={1:'raised',-1:'lowered',0:'noDifference'}
for pid,v in votes.items():
    p=pr[pid]; a=p['PMCID']; c=collections.Counter(x[0] for x in v).most_common()
    if a not in abst or a not in sp or len(abst[a])<300 or len(c)>1 and c[0][1]==c[1][1]: continue
    inab=sum(x[1] for x in v)*2>=len(v)
    byart[a].append((p['Intervention'].strip(),p['Comparator'].strip(),p['Outcome'].strip(),c[0][0],inab))
outs=[(a,q[2]) for a,x in byart.items() for q in x]
for a,x in byart.items():
    s=sp[a]
    def add(i,o,l): out[s].append(dict(t=i[:160],o=o[:160],a=abst[a],l=l,art=a))
    for i,c,o,l,inab in x:
        if not inab: continue
        add(i,o,L[l])
        # the app only knows the treatment's name, so swap sides too: direction must follow it
        if s=='train' and random.random()<.35 and not re.search(r'(?i)placebo|control|usual|saline|baseline',c) and len(c)>3: add(c,o,L[-l])
        if random.random()<.45: 
            b,oo=random.choice(outs)
            if b!=a and oo.lower()[:12] not in abst[a].lower(): add(i,oo,'notReported')
        if random.random()<.15:
            b=random.choice(list(byart)); i2=random.choice(byart[b])[0]
            if b!=a and not any(w in abst[a].lower() for w in re.findall(r'[a-z]{5,}',i2.lower())): add(i2,o,'notReported')
    # measured, but the abstract doesn't give the result
    na=[q for q in x if not q[4]]
    if na and random.random()<.35: q=random.choice(na); add(q[0],q[2],'notReported')
for s in out: random.shuffle(out[s]); print(s,len(out[s]),collections.Counter(r['l'] for r in out[s]))
json.dump(out,open('ei.json','w'))
