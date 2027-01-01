import json,sys
from score import score,G
T={str(x['n']):x for x in json.load(open('test200.json'))}; GOOD={'sleep','memory or thinking'}
ap={}
for k,v in json.load(open('apple.json')).items():
    v=v.upper(); ap[k]=('raised' if T[k]['outcome'] in GOOD else 'lowered') if 'UP' in v else 'lowered' if 'DOWN' in v else 'noDifference' if 'SAME' in v else 'notReported'
ru=json.load(open('rules.json')); N='notReported'
def both(a,b): return {k:a[k] if a[k]==b[k] else N for k in G}
score(both(ap,ru),'Apple+rules agree')
if len(sys.argv)>1:
    m,c=json.load(open(sys.argv[1])); c={k:float(v) for k,v in c.items()}; ts=(0,.5,.6,.7,.8,.9)
    score(m,'model',c,ts); score(both(m,ru),'model+rules agree',c,ts); score(both(m,ap),'model+Apple agree',c,ts)
    score({k:m[k] if m[k] in(ap[k],ru[k]) else N for k in G},'model+either',c,ts)
