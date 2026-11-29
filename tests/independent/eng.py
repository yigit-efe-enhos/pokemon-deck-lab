from fractions import Fraction as F
from math import comb
from itertools import combinations, product
from functools import lru_cache
import sys

def cfg_of(T,B,P,D,L,total=60):
    return dict(T=T,B=B,P=P,D=D,L=L,X=total-T-B-P-D-L)

# classes after setup: (t,p,d,l,o)
def add(a,b): return tuple(x+y for x,y in zip(a,b))
def sub(a,b): return tuple(x-y for x,y in zip(a,b))

def mvh(pool, k):
    """enumerate multivariate hypergeometric draws of k from pool tuple -> (draw, prob)"""
    n=sum(pool); tot=comb(n,k)
    def rec(i,left):
        if i==len(pool)-1:
            if left<=pool[i]: yield (left,),comb(pool[i],left)
            return
        for a in range(min(left,pool[i])+1):
            for rest,w in rec(i+1,left-a):
                yield (a,)+rest, comb(pool[i],a)*w
    for d,w in rec(0,k): yield d,F(w,tot)

# ---------- shared procedure logic parameterised by a "lillie draw" distribution function ----------
def run_pass(h,dk,prof2,second_pass):
    """returns (route or None, h, dk)"""
    t,p,d,l,o=h
    tag='after' if second_pass else 'before'
    if t>0: return ('natural_'+tag,h,dk)
    if p>0:
        p-=1
        if dk[0]>0: return ('poffin_'+tag,(t,p,d,l,o),dk)
    if prof2 and d>0:
        d-=1
        if dk[0]>0: return ('pad_'+tag,(t,p,d,l,o),dk)
    return (None,(t,p,d,l,o),dk)

# ---------- Method B: multivariate hypergeometric enumeration ----------
@lru_cache(None)
def procB(h,dk,second,prof2,K):
    out={}
    def acc(r,w): out[r]=out.get(r,0)+w
    n=sum(dk)
    for c in range(5):
        if dk[c]==0: continue
        w=F(dk[c],n)
        e=[0]*5; e[c]=1; e=tuple(e)
        h1=add(h,e); d1=sub(dk,e)
        r,h2,d2=run_pass(h1,d1,prof2,False)
        if r: acc(r,w); continue
        if second and h2[3]>0:
            h3=list(h2); h3[3]-=1; h3=tuple(h3)
            pile=add(d2,h3)
            for dr,pw in mvh(pile,K):
                nd=sub(pile,dr)
                r2,_,_=run_pass(dr,nd,prof2,True)
                acc(r2 if r2 else 'fail',w*pw)
        else: acc('fail',w)
    return tuple(out.items())

def methodB(cfg,H,NP,K,second,prof2):
    T,B,P,D,L,X=[cfg[k] for k in 'TBPDLX']
    N=T+B+P+D+L+X
    if not prof2: X+=D; D=0   # Pad unused in profile 1 -> identical to X for process
    full=(T,B,P,D,L,X)
    res={}
    def acc(r,w): res[r]=res.get(r,0)+w
    keepw=F(0)
    tot=comb(N,H)
    for hand in product(*[range(min(c,H)+1) for c in full]):
        if sum(hand)!=H: continue
        t,b,p,d,l,x=hand
        if t+b==0: continue
        w=F(1)
        for hc,c in zip(hand,full): w*=comb(c,hc)
        w/=tot
        keepw+=w
        if t>0: acc('active',w); continue
        hl=(0,p,d,l,b+x-1)
        unseen=(T,P-p,D-d,L-l,B-b+X-x)
        assert sum(unseen)==N-H
        pt=comb(N-H,NP)
        for pr,pw in mvh(unseen,NP):
            dk=sub(unseen,pr)
            for r,rw in procB(hl,dk,second,prof2,K):
                acc(r,w*pw*rw)
    return {r:v/keepw for r,v in res.items()}, keepw

# ---------- Method A: card-by-card sequential dict DP ----------
def seq_draw(dist_pool_states, steps):
    """states: dict {(drawn_tuple, pool_tuple): prob}; draw 'steps' single cards."""
    cur=dist_pool_states
    for _ in range(steps):
        nxt={}
        for (dr,pool),pr in cur.items():
            n=sum(pool)
            for c,cnt in enumerate(pool):
                if cnt==0: continue
                dr2=list(dr); dr2[c]+=1; p2=list(pool); p2[c]-=1
                key=(tuple(dr2),tuple(p2))
                nxt[key]=nxt.get(key,0)+pr*F(cnt,n)
        cur=nxt
    return cur

def methodA(cfg,H,NP,K,second,prof2):
    T,B,P,D,L,X=[cfg[k] for k in 'TBPDLX']
    N=T+B+P+D+L+X
    if not prof2: X+=D; D=0
    full=(T,B,P,D,L,X)
    hands=seq_draw({((0,)*6,full):F(1)},H)
    res={}; keepw=F(0)
    def acc(r,w): res[r]=res.get(r,0)+w
    lump={}
    for (hd,pool),w in hands.items():
        t,b,p,d,l,x=hd
        if t+b==0: continue
        keepw+=w
        if t>0: acc('active',w); continue
        key=((0,p,d,l,b+x-1),(T,P-p,D-d,L-l,B-b+X-x))
        lump[key]=lump.get(key,0)+w
    for (hl,unseen),w in lump.items():
        prz=seq_draw({((0,)*5,unseen):F(1)},NP)
        for (pr,deck),pw in prz.items():
            # turn draw
            dd=seq_draw({((0,)*5,deck):F(1)},1)
            for (dc,rest),dw in dd.items():
                hand=add(hl,dc)
                r,h2,d2=run_pass(hand,rest,prof2,False)
                ww=w*pw*dw
                if r: acc(r,ww); continue
                if second and h2[3]>0:
                    h3=list(h2); h3[3]-=1; h3=tuple(h3)
                    pile=add(d2,h3)
                    lil=seq_draw({((0,)*5,pile):F(1)},K)
                    for (drw,nd),lw in lil.items():
                        r2,_,_=run_pass(drw,nd,prof2,True)
                        acc(r2 if r2 else 'fail',ww*lw)
                else: acc('fail',ww)
    return {r:v/keepw for r,v in res.items()}, keepw

# ---------- brute force on labeled cards ----------
def brute(cfg,H,NP,K,second,prof2):
    cards=[]
    for k in 'TBPDLX': cards+= [k]*cfg[k]
    N=len(cards); idx=range(N)
    res={}; keep=0; tot=0
    def acc(r,w): res[r]=res.get(r,0)+w
    for hs in combinations(idx,H):
        hand=[cards[i] for i in hs]
        if 'T' not in hand and 'B' not in hand: continue
        un=[i for i in idx if i not in hs]
        for ps in combinations(un,NP):
            deckidx=[i for i in un if i not in ps]
            for top in deckidx:
                keep+=1
                if 'T' in hand: acc('active',1); continue
                h=list(hand)+[cards[top]]; h.remove('B')
                deck=[cards[i] for i in deckidx if i!=top]
                def do_pass(h,deck,sp):
                    tag='after' if sp else 'before'
                    if 'T' in h: return 'natural_'+tag
                    if 'P' in h:
                        h.remove('P')
                        if 'T' in deck: return 'poffin_'+tag
                    if prof2 and 'D' in h:
                        h.remove('D')
                        if 'T' in deck: return 'pad_'+tag
                    return None
                r=do_pass(h,deck,False)
                if r: acc(r,1); continue
                if second and 'L' in h:
                    h.remove('L')
                    pile=h+deck
                    subs=list(combinations(range(len(pile)),K))
                    for sidx in subs:
                        nh=[pile[i] for i in sidx]
                        nd=[pile[i] for i in range(len(pile)) if i not in sidx]
                        r2=do_pass(nh,nd,True)
                        # weight 1/len(subs): scale by using fractions
                        acc(r2 or 'fail',F(1,len(subs)))
                else: acc('fail',1)
    return {r:F(v)/keep for r,v in res.items()}, None
