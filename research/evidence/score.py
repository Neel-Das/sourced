import json,sys,collections
G={k:v[0] for k,v in json.load(open('gold.json')).items()}; GOOD={'sleep':1,'memory or thinking':1}
def score(P,name,conf=None,ts=(0,)):
    # P: n -> label; a "mixed" gold accepts nothing shown as firm except is counted separately
    for t in ts:
        sh=[k for k in G if P.get(k,'notReported')not in('notReported','ERR') and (conf is None or conf[k]>=t)]
        sc=[k for k in sh if G[k]!='mixed']; ok=sum(P[k]==G[k] for k in sc); opp=sum({P[k],G[k]}=={'raised','lowered'} for k in sc); nr=sum(G[k]=='notReported' for k in sc)
        tested=[k for k in G if G[k]!='notReported']; got=sum(P.get(k)==G[k] and k in sh for k in tested)
        print(f"{name} @{t}: shown {len(sh)}, right {ok}/{len(sc)} = {ok/max(1,len(sc)):.0%} (wrong way {opp}, not really tested {nr}) | found {got}/{len(tested)} of tested trials")
if __name__=='__main__':
    T={str(x['n']):x for x in json.load(open('test200.json'))}; A=json.load(open('apple.json')); m={}
    for k,v in A.items():
        v=v.upper(); y=T[k]['outcome']; m[k]='raised' if 'UP' in v else 'lowered' if 'DOWN' in v else 'noDifference' if 'SAME' in v else 'notReported'
        # "up" was asked as "more or better", so better on a bad outcome comes out as up
    score(m,'Apple raw'); f=dict(m)
    for k in f:
        if y_bad:=T[k]['outcome'] not in GOOD:
            if f[k]=='raised': f[k]='lowered'
    score(f,'Apple, up=better')
    print(collections.Counter(A.values()))
