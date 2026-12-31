"""Original periodic procedural material tiles, no external input.
Run from any directory: python tools/generate_surface_textures.py
NumPy/SciPy/Pillow are authoring-only dependencies; no game dependency.
A tile is diffuse sRGB + RG tangent normals/B roughness (linear data).
"""
from pathlib import Path
import numpy as np
from scipy.ndimage import gaussian_filter
from PIL import Image

OUT=Path(__file__).resolve().parents[1]/"assets"/"surfaces"
OUT.mkdir(parents=True,exist_ok=True)
N=512

def noise(rng,sigma):
    raw=gaussian_filter(rng.standard_normal((N,N)),sigma,mode="wrap")
    return np.clip((raw-raw.mean())/(raw.std()+1e-9),-3.,3.)

def rgb(base,*layers):
    a=np.zeros((N,N,3),np.float32)+np.array(base,np.float32)
    for value,weights in layers:
        a+=value[...,None]*np.array(weights,np.float32)
    return a

def clamp01(v): return np.clip(v,0,1)

def emit(name,col,h,rough,period):
    # Physical slope of authored mm height; normal does not displace the
    # scene or change flat actual wheel contacts.
    dx=(np.roll(h,-1,1)-np.roll(h,1,1))/(2*period/N)
    dz=(np.roll(h,-1,0)-np.roll(h,1,0))/(2*period/N)
    length=np.sqrt(dx*dx+dz*dz+1.)
    detail=np.stack([(-dx/length*.5+.5),(-dz/length*.5+.5),clamp01(rough)],-1)
    Image.fromarray(np.uint8(np.clip(col,0,255)+.5)).save(OUT/f"{name}_diff.png",optimize=True)
    Image.fromarray(np.uint8(clamp01(detail)*255+.5)).save(OUT/f"{name}_detail.png",optimize=True)

def asphalt():
    rng=np.random.default_rng(3421)
    macro=noise(rng,21)
    grit=noise(rng,.60)
    pebbles=noise(rng,1.45)
    dust=np.clip(noise(rng,5.0)*.28+.5,0,1)
    pale=np.maximum(pebbles-1.12,0.)
    col=rgb((58,63,65),(macro,(3.0,3.1,3.2)),(grit,(4.8,4.9,4.8)),(pebbles,(3.0,3.2,3.0)),(pale,(8.0,7.6,6.8)),(dust,(3.5,3.,2.5)))
    h=(grit*.055+pebbles*.10+macro*.08)*.001
    rough=.88+.035*dust+.018*grit
    emit("asphalt",col,h,rough,.96)

def gravel():
    rng=np.random.default_rng(83412)
    broad=noise(rng,14);dust=noise(rng,2.4);micro=noise(rng,.55)
    col=rgb((102,97,87),(broad,(5.6,5.2,4.5)),(dust,(5.4,5.1,4.8)),(micro,(2.5,2.2,2.1)))
    h=(dust*.12+micro*.055+broad*.10)*.001
    top=np.zeros((N,N),np.float32)
    # Thousands of real-scale irregular coloured aggregate impressions.
    # Periodic wrapping means no seams at world-space UV repeat edges.
    palettes=np.array([[123,120,112],[139,132,118],[114,109,100],[150,142,126],[92,94,88],[131,124,112],[157,151,138]],np.float32)
    for k in range(6500):
        x=int(rng.integers(N));z=int(rng.integers(N))
        radius=float(rng.uniform(1.0,5.6))
        if rng.random()<.16: radius*=rng.uniform(1.0,1.35)
        ry=radius*rng.uniform(.50,1.02);theta=rng.uniform(0,2*np.pi)
        pad=int(np.ceil(max(radius,ry)*1.34))+1
        d=np.arange(-pad,pad+1,dtype=np.float32)
        u,v=np.meshgrid(d,d)
        ux=u*np.cos(theta)+v*np.sin(theta)
        vz=-u*np.sin(theta)+v*np.cos(theta)
        phi=np.arctan2(vz,ux)
        rho=np.sqrt((ux/radius)**2+(vz/ry)**2)
        irregular=1+.12*np.sin(phi*3+rng.uniform(0,6.28))+.07*np.sin(phi*5+rng.uniform(0,6.28))
        q=rho/irregular
        mask=q<1
        stone=np.maximum(1-q*q,0)**.60 * rng.uniform(.00045,.00205)*(radius/4)**.40
        iz=(z+d.astype(int))%N;ix=(x+d.astype(int))%N
        key=np.ix_(iz,ix);prev=top[key];replace=mask&(stone>prev)
        if not np.any(replace):continue
        top[key]=np.where(replace,stone,prev)
        shade=.78+.24*np.maximum(1-q*q,0)+.06*np.sin(phi+theta)
        c=palettes[int(rng.integers(len(palettes)))]
        c=c*(1+rng.uniform(-.11,.11))
        old=col[key]
        color=c[None,None,:]*shade[...,None]
        edge=np.clip((1-q)*2.2,0,1)[...,None]
        color=color*edge+old*(1-edge)
        col[key]=np.where(replace[...,None],color,old)
    h+=top
    col+=noise(rng,.65)[...,None]*np.array([3.3,3.1,3.1])
    rough=.91+.028*dust-.08*np.minimum(top/.002,1)
    emit("gravel",col,h,rough,1.25)

def snow():
    rng=np.random.default_rng(7632)
    broad=noise(rng,34);compressed=noise(rng,(13,5));granules=noise(rng,1.3);micro=noise(rng,.5)
    compact=clamp01(.58+.24*broad+.19*compressed)
    col=rgb((193,207,214),(compact,(-17,-12,-9)),(broad,(4.0,3.3,3.2)),(granules,(2.6,2.7,3.1)),(micro,(2.1,2.1,2.1)))
    # Compact snow patches catch cold light on small lumps; no tracks or
    # displaced driving geometry are baked into this material.
    h=(broad*.22+compressed*.40+granules*.12+micro*.032)*.001
    rough=.83-.18*compact+.027*granules
    emit("snow",col,h,rough,1.75)

def mud():
    rng=np.random.default_rng(5219)
    broad=noise(rng,26);clods=noise(rng,4.2);coarse=noise(rng,2.0);micro=noise(rng,.62)
    elongated=noise(rng,(11,2.3))
    wet=clamp01(.50-.23*broad-.16*clods+.12*elongated)
    wet=wet**1.28
    # Dark damp silty material plus coherent compressed clay clods.
    col=rgb((87,65,49),(wet,(-30,-25,-19)),(broad,(5.3,4.6,3.5)),(clods,(5.0,4.4,3.6)),(coarse,(3.4,2.9,2.4)),(micro,(1.9,1.7,1.5)))
    h=((broad*.50+clods*.52+coarse*.17+elongated*.23+micro*.035)*(1-.45*wet))*.001
    rough=np.clip(.79-.56*wet+.035*clods,.23,.88)
    emit("mud",col,h,rough,1.45)

if __name__=="__main__":
    asphalt();gravel();snow();mud()
    print("Generated",[(p.name,p.stat().st_size) for p in sorted(OUT.glob("*.png"))])
