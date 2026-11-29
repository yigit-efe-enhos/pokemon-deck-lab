from eng import *
for cfg in [dict(T=1,B=2,P=1,D=1,L=1,X=4),dict(T=2,B=2,P=2,D=1,L=2,X=1),dict(T=2,B=1,P=1,D=2,L=1,X=3)]:
  for sec in (False,True):
    for p2 in (False,True):
      a=brute(cfg,3,2,3,sec,p2)[0]; b=methodB(cfg,3,2,3,sec,p2)[0]; c=methodA(cfg,3,2,3,sec,p2)[0]
      ks=set(a)|set(b)|set(c)
      ok=all(a.get(k,0)==b.get(k,0)==c.get(k,0) for k in ks)
      print(cfg,sec,p2,ok, 1-a.get('fail',0))
