# Traces the controller outlines from a front photo on a white background.
# Usage: python3 tool/icons/trace.py photo.jpg  -> writes paths.py (SILHOUETTE, CHASSIS)
import sys
import cv2, numpy as np
P=12
im=cv2.copyMakeBorder(cv2.imread(sys.argv[1]),0,0,P,P,cv2.BORDER_CONSTANT,value=(255,255,255)); h,w=im.shape[:2]
S=856/554; OX=72-P*856/554; OY=82; Y0=93
def T(x,y): return (round(OX+x*S,1), round(OY+(y-Y0)*S,1))
def sym(m):
    m=m.copy(); c=w//2
    left=m[:, :c]; m[:, w-c:]=left[:, ::-1]; return m
def smooth_path(mask):
    big=cv2.resize(mask,(w*4,h*4),interpolation=cv2.INTER_LINEAR)
    big=cv2.GaussianBlur(big,(0,0),10); big=(big>127).astype(np.uint8)*255
    cs,_=cv2.findContours(big,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
    c=max(cs,key=cv2.contourArea)
    a=cv2.approxPolyDP(c,4.0,True)[:,0,:]/4.0
    pts=[T(x,y) for x,y in a]; n=len(pts)
    d=f'M{pts[0][0]} {pts[0][1]} '
    for i in range(n):  # Catmull-Rom -> cubic
        p0,p1,p2,p3=pts[i-1],pts[i],pts[(i+1)%n],pts[(i+2)%n]
        c1=(p1[0]+(p2[0]-p0[0])/6,p1[1]+(p2[1]-p0[1])/6); c2=(p2[0]-(p3[0]-p1[0])/6,p2[1]-(p3[1]-p1[1])/6)
        d+=f'C{c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]} {p2[1]} '
    return d+'Z', n
g=cv2.cvtColor(im,cv2.COLOR_BGR2GRAY)
m=(g<235).astype(np.uint8)*255
m=cv2.morphologyEx(m,cv2.MORPH_CLOSE,np.ones((7,7),np.uint8))
cs,_=cv2.findContours(m,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
m=np.zeros_like(m); cv2.drawContours(m,[max(cs,key=cv2.contourArea)],-1,255,-1)
k=cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(15,15))
m=cv2.morphologyEx(cv2.morphologyEx(m,cv2.MORPH_CLOSE,k),cv2.MORPH_OPEN,k)
sil,n1=smooth_path(sym(m))
hsv=cv2.cvtColor(im,cv2.COLOR_BGR2HSV); H,Sa,V=cv2.split(hsv)
ch=((H>100)&(H<160)&(Sa>70)&(V>50)).astype(np.uint8)*255
ch=cv2.morphologyEx(ch,cv2.MORPH_CLOSE,np.ones((9,9),np.uint8))
ch[:213]=0
ch=sym(ch)
cs,_=cv2.findContours(ch,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
ch=np.zeros_like(ch); cv2.drawContours(ch,[max(cs,key=cv2.contourArea)],-1,255,-1)
# extend chassis outward beyond silhouette edge so the clip makes it flush
ch=ch | (cv2.dilate(ch,np.ones((17,17),np.uint8)) & ~cv2.erode(sym(m),np.ones((9,9),np.uint8)))
chs,n2=smooth_path(ch)
open('paths.py','w').write(f'SILHOUETTE = {sil!r}\nCHASSIS = {chs!r}\n')
print(n1,n2)
