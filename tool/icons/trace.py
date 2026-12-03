# Outline of the controller from a front photo on a white background:
# Fourier-smoothed, exactly symmetric; the top edge is drawn from the photo geometry.
# Usage: python3 tool/icons/trace.py photo.jpg [harmonics]  -> sil_f.txt (SVG path)
import cv2, numpy as np, sys
P=12
im=cv2.copyMakeBorder(cv2.imread(sys.argv[1]),0,0,P,P,cv2.BORDER_CONSTANT,value=(255,255,255)); h,w=im.shape[:2]
S=856/554; OX=72-P*S; OY=82; Y0=93
g=cv2.cvtColor(im,cv2.COLOR_BGR2GRAY)
m=(g<235).astype(np.uint8)*255
m=cv2.morphologyEx(m,cv2.MORPH_CLOSE,np.ones((7,7),np.uint8))
cs,_=cv2.findContours(m,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
m=np.zeros_like(m); cv2.drawContours(m,[max(cs,key=cv2.contourArea)],-1,255,-1)
c=w//2; m[:, w-c:]=m[:, :c][:, ::-1]
big=cv2.resize(m,(w*4,h*4),interpolation=cv2.INTER_LINEAR)
cs,_=cv2.findContours((big>127).astype(np.uint8),cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
pts=max(cs,key=cv2.contourArea)[:,0,:].astype(float)/4
# resample evenly
d=np.r_[0,np.cumsum(np.hypot(*np.diff(np.r_[pts,pts[:1]],axis=0).T))]
N=1024; t=np.linspace(0,d[-1],N,endpoint=False)
x=np.interp(t,d,np.r_[pts[:,0],pts[0,0]]); y=np.interp(t,d,np.r_[pts[:,1],pts[0,1]])
z0=x+1j*y; F0=np.fft.fft(z0); K=int(sys.argv[2]) if len(sys.argv)>2 else 40
F=F0.copy(); F[K+1:N-K]=0; z=np.fft.ifft(F)
F2=F0.copy(); F2[11:N-10]=0; z2=np.fft.ifft(F2)
xs=OX+z.real*S; ys=OY+(z.imag-Y0)*S
xs2=OX+z2.real*S; ys2=OY+(z2.imag-Y0)*S
# top edge: much smoother (blend towards the low-harmonic outline above y 170)
w=np.clip((170-ys)/50,0,1)
xs=xs*(1-w)+xs2*w; ys=ys*(1-w)+ys2*w
# between the two notches the top is one gentle arc (touchpad edge)
mid=np.abs(xs-500)<175
top=mid&(ys<140)
if top.any():
    yc=np.polyfit((xs[top]-500)**2, ys[top], 1)
    k=np.clip((175-np.abs(xs-500))/40,0,1)*top
    ys=ys*(1-k)+np.polyval(yc,(xs-500)**2)*k
# exact symmetry: mirror the left half

# symmetrize numerically: mirror about x=500 by averaging with flipped contour is complex; contour already symmetric-ish
i0=int(np.argmin(np.where(np.abs(xs-500)<60, ys, 1e9)))
xs=np.roll(xs,-i0); ys=np.roll(ys,-i0)
# left half: from top centre going left (pick direction with x decreasing)
if xs[5]>xs[0]: xs=xs[::-1].copy(); ys=ys[::-1].copy(); xs=np.roll(xs,1); ys=np.roll(ys,1)
j=int(np.argmax(np.where(np.abs(xs-500)<80, ys, -1e9)))
L=list(zip(xs[:j+1],ys[:j+1]))
Lx=[500.0]+[p[0] for p in L[1:-1]]+[500.0]; Ly=[p[1] for p in L]
step=8
left=[(Lx[i],Ly[i]) for i in range(0,len(Lx)-1,step)]+[(500.0,Ly[-1])]
# top drawn from the photo's geometry: flat touchpad top, small step, wing top
# sloping down towards a rounded outer corner (L1/R1 are drawn separately)
def cub(p0,p1,p2,p3,n=10):
    return [((1-t)**3*p0[0]+3*(1-t)**2*t*p1[0]+3*(1-t)*t*t*p2[0]+t**3*p3[0],
             (1-t)**3*p0[1]+3*(1-t)**2*t*p1[1]+3*(1-t)*t*t*p2[1]+t**3*p3[1]) for t in [i/n for i in range(n)]]
TOP=[((500,90),(430,89),(360,90),(310,93)),((310,93),(303,94),(299,98),(297,104)),
     ((297,104),(258,110),(222,115),(190,121)),((190,121),(172,124),(158,132),(153,146))]
hand=[]
for seg in TOP: hand+=cub(*seg, n=6 if seg[0][0]>300 else 8)
k=next(i for i,(a,b) in enumerate(left) if b>=158)
left=hand+left[k:]
right=[(1000-a,b) for a,b in left[-2:0:-1]]
pp=left+right
n=len(pp); dd=f'M{pp[0][0]:.1f} {pp[0][1]:.1f} '
for i in range(n):
    p0,p1,p2,p3=pp[i-1],pp[i],pp[(i+1)%n],pp[(i+2)%n]
    c1=(p1[0]+(p2[0]-p0[0])/6,p1[1]+(p2[1]-p0[1])/6); c2=(p2[0]-(p3[0]-p1[0])/6,p2[1]-(p3[1]-p1[1])/6)
    dd+=f'C{c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]:.1f} {p2[1]:.1f} '
open('sil_f.txt','w').write(dd+'Z')
print(min(xs),max(xs),min(ys),max(ys))
