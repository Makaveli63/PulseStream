# Outline of the controller from a front photo on a white background:
# Fourier-smoothed, symmetric. Usage: python3 tool/icons/trace.py photo.jpg [harmonics]
# Prints the bounds and writes sil_f.txt (SVG path, icon coordinates).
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
z=x+1j*y; F=np.fft.fft(z); K=int(sys.argv[2]) if len(sys.argv)>2 else 40
F[K+1:N-K]=0; z=np.fft.ifft(F)
xs=OX+z.real*S; ys=OY+(z.imag-Y0)*S
# symmetrize numerically: mirror about x=500 by averaging with flipped contour is complex; contour already symmetric-ish
step=8
pp=[(xs[i],ys[i]) for i in range(0,N,step)]
n=len(pp); dd=f'M{pp[0][0]:.1f} {pp[0][1]:.1f} '
for i in range(n):
    p0,p1,p2,p3=pp[i-1],pp[i],pp[(i+1)%n],pp[(i+2)%n]
    c1=(p1[0]+(p2[0]-p0[0])/6,p1[1]+(p2[1]-p0[1])/6); c2=(p2[0]-(p3[0]-p1[0])/6,p2[1]-(p3[1]-p1[1])/6)
    dd+=f'C{c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]:.1f} {p2[1]:.1f} '
open('sil_f.txt','w').write(dd+'Z')
print(min(xs),max(xs),min(ys),max(ys))
