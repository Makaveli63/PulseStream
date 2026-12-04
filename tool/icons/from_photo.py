"""Icons cut from the user's artwork (tool/icons/source/manettes.jpg):
left = white controller on light grey (icon), right = black controller on blue (icon_dark).
The picture shows two rounded icons on a grey backdrop: each one is cut just inside
its rim, and the rounded corners (grey backdrop) are refilled from the icon's own
background so the square works full-bleed (iOS and Android mask it themselves).
Writes assets/icon/icon*.png and build/icons/*, then run export.py."""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

# manettes_hd.jpg: the same artwork upscaled x4 by Real-ESRGAN (x4plus model) (.github/workflows/icon-hd.yml)
SRC = 'tool/icons/source/manettes_hd.jpg'
K = 4 if os.path.exists(SRC) else 1
if K == 1:
    SRC = 'tool/icons/source/manettes.jpg'
# outer edges of each icon in the 1376x768 artwork, inset past the bevelled rim
INSET = 11
CROPS = {'icon': (133, 128, 647, 641), 'icon_dark': (737, 128, 1248, 641)}
RADIUS = 100 # corner radius of the artwork's icons (1x pixels)
RIM = 12     # the bevelled rim curves further in at the corners
N = 2048
os.makedirs('build/icons', exist_ok=True)


def corner_mask(w, h, r):
    """255 where the pixel is the grey backdrop showing in a rounded corner."""
    m = Image.new('L', (w, h), 255)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=0)
    return np.asarray(m) > 0


def refill(img, hole):
    """Fills `hole` with a smooth extension of the surrounding pixels
    (normalised convolution at a few scales, the finest that has data wins)."""
    a = np.asarray(img, dtype=np.float32)
    keep = (~hole).astype(np.float32)
    out = a.copy()
    todo = hole.copy()
    for blur in (6 * K, 12 * K, 24 * K, 48 * K, 96 * K):
        num = np.asarray(Image.fromarray(np.uint8(np.clip(a * keep[..., None], 0, 255))).filter(ImageFilter.GaussianBlur(blur)), np.float32)
        den = np.asarray(Image.fromarray(np.uint8(keep * 255)).filter(ImageFilter.GaussianBlur(blur)), np.float32)[..., None] / 255
        ok = (den[..., 0] > 0.15) & todo
        out[ok] = (num[ok] / np.maximum(den[ok], 1e-3)).clip(0, 255)
        todo &= ~ok
    return Image.fromarray(np.uint8(out.round()))


def rounded(img):
    mask = Image.new('L', (N * 4, N * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, N * 4 - 1, N * 4 - 1), radius=230 * 2 * 4, fill=255)
    out = img.convert('RGBA')
    out.putalpha(mask.resize((N, N), Image.LANCZOS))
    return out


src = Image.open(SRC).convert('RGB')
for name, (x0, y0, x1, y1) in CROPS.items():
    box = tuple(v * K for v in (x0 + INSET, y0 + INSET, x1 - INSET, y1 - INSET))
    sq = src.crop(box)
    sq = refill(sq, corner_mask(sq.width, sq.height, (RADIUS - INSET + RIM) * K))
    sq = sq.resize((N, N), Image.LANCZOS).filter(ImageFilter.UnsharpMask(radius=2, percent=40, threshold=2))
    rounded(sq).save(f'assets/icon/{name}.png')
    sq.save(f'build/icons/{name}_square.png')
    # Android adaptive: artwork in the 72 % safe zone over its own background colour
    edge = np.asarray(sq.resize((32, 32), Image.BOX))
    rim = np.concatenate([edge[0], edge[-1], edge[:, 0], edge[:, -1]]).mean(0)
    bg = Image.new('RGB', (N, N), tuple(int(c) for c in rim))
    k = round(N * .72)
    bg.paste(sq.resize((k, k), Image.LANCZOS), ((N - k) // 2,) * 2, rounded(sq).resize((k, k), Image.LANCZOS))
    bg.save(f'build/icons/{name}_adaptive.png')
print('ok', SRC)
