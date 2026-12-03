"""AI upscale (Real-ESRGAN, x4) of the user's artwork; runs in .github/workflows/icon-hd.yml.
Usage: python upscale.py model.pth in.jpg out.png"""
import sys
import numpy as np, torch
from PIL import Image
from spandrel import ModelLoader

model = ModelLoader().load_from_file(sys.argv[1]).eval()
img = np.asarray(Image.open(sys.argv[2]).convert('RGB'), dtype=np.float32) / 255
x = torch.from_numpy(img).permute(2, 0, 1)[None]
T, P, s = 256, 16, model.scale  # tiles keep memory low on the CI runner
_, _, h, w = x.shape
out = torch.zeros(1, 3, h * s, w * s)
with torch.no_grad():
    for y0 in range(0, h, T):
        for x0 in range(0, w, T):
            ya, xa = max(0, y0 - P), max(0, x0 - P)
            yb, xb = min(h, y0 + T + P), min(w, x0 + T + P)
            r = model(x[:, :, ya:yb, xa:xb]).clamp(0, 1)
            ty, tx = (y0 - ya) * s, (x0 - xa) * s
            hh, ww = (min(h, y0 + T) - y0) * s, (min(w, x0 + T) - x0) * s
            out[:, :, y0 * s:y0 * s + hh, x0 * s:x0 * s + ww] = r[:, :, ty:ty + hh, tx:tx + ww]
Image.fromarray((out[0].permute(1, 2, 0).numpy() * 255).round().astype(np.uint8)).save(sys.argv[3])
