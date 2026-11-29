from eng import *
import sys, time
def tot(r): return 1-r.get('fail',0)
RI=cfg_of(2,9,4,4,4); VA=cfg_of(2,9,4,4,3); DR=cfg_of(4,7,4,4,4); P1=cfg_of(2,9,1,4,4)
runs=[('Riley',RI,False,False),('Riley',RI,True,False),('Riley',RI,True,True),('Riley',RI,False,True),
('Variant',VA,False,False),('Variant',VA,True,False),('Variant',VA,True,True),
('Dreepy',DR,True,True),('Dreepy',DR,False,False),('Poffin1',P1,True,False)]
import json
out=[]
for name,cfg,sec,p2 in runs:
    t=time.time()
    rb,kb=methodB(cfg,7,6,8,sec,p2)
    ra,ka=methodA(cfg,7,6,8,sec,p2) if len(sys.argv)>1 else (rb,kb)
    agree = rb==ra and kb==ka
    print(name,'second' if sec else 'first','p2' if p2 else 'p1','keep',kb, 'goal',tot(rb),float(tot(rb)),'agree',agree,round(time.time()-t),flush=True)
    for k,v in sorted(rb.items()): print('   ',k,v,f"{float(v):.6f}")
