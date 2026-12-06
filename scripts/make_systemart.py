# Détoure les images de manettes de Kacem (artwork/systemart/<console>.png, fond blanc) vers assets/systemart :
# fond presque blanc retiré, ombre grise sous la manette changée en ombre noire translucide.
# Usage : python3 -I scripts/make_systemart.py <console> [seuil_objet]
import sys
from PIL import Image; import numpy as np
from collections import deque
name=sys.argv[1]; SOLID=int(sys.argv[2]) if len(sys.argv)>2 else 185
src=f'/home/claude/retrova/artwork/systemart/{name}.png'
im=Image.open(src).convert('RGB'); a=np.asarray(im).astype(int); h,w,_=a.shape
lum=(a[...,0]*299+a[...,1]*587+a[...,2]*114)//1000; sat=a.max(2)-a.min(2)
neutral=sat<=20
bg=(lum>=244)&neutral; vis=np.zeros((h,w),bool); q=deque()
for x in range(w): q.append((0,x)); q.append((h-1,x))
for y in range(h): q.append((y,0)); q.append((y,w-1))
while q:
  y,x=q.pop()
  if vis[y,x] or not bg[y,x]: continue
  vis[y,x]=True
  if x>0:q.append((y,x-1))
  if x<w-1:q.append((y,x+1))
  if y>0:q.append((y-1,x))
  if y<h-1:q.append((y+1,x))
# ombre : sous le dernier pixel franchement « objet » de chaque colonne
solid=(lum<SOLID)|(~neutral)
rows=np.arange(h)[:,None]
has=solid.any(0)
lowest=np.where(has, h-1-np.argmax(solid[::-1],0), h)
shadow=(rows>lowest[None,:]+2)&neutral&(lum>=170)&~vis
alpha=np.full((h,w),255.0)
alpha[vis]=0
alpha[shadow]=np.clip((248-lum[shadow])/78,0,1)*0.55*255
rgb=a.copy(); rgb[vis|shadow]=0
out=Image.fromarray(np.dstack([rgb.astype(np.uint8),alpha.astype(np.uint8)]),'RGBA')
out=out.crop(out.getbbox()); out.thumbnail((768,768),Image.LANCZOS); out.save(f'/home/claude/retrova/assets/systemart/{name}.png',optimize=True)
b=Image.new('RGBA',out.size,(55,55,55,255)); b.alpha_composite(out); b.convert('RGB').resize((out.width//3,out.height//3)).save(f'/tmp/prev_{name}.png')
