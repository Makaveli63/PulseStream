"""Icons cut straight from the user's artwork (tool/icons/source/manettes.jpg):
left half = black controller (icon), right half = white controller (icon_dark).
Writes the same files make_icons.py + render.js produce, then run export.py."""
from PIL import Image, ImageDraw, ImageFilter

import os
# manettes_hd.jpg: the same artwork upscaled x4 by Real-ESRGAN (anime model, .github/workflows/icon-hd.yml)
SRC = 'tool/icons/source/manettes_hd.jpg'
K = 4 if os.path.exists(SRC) else 1
if K == 1: SRC = 'tool/icons/source/manettes.jpg'
CROPS = {'icon': (0, 40, 688, 728), 'icon_dark': (688, 40, 1376, 728)}
N = 2048


def rounded(img):
    mask = Image.new('L', (N * 4, N * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, N * 4 - 1, N * 4 - 1), radius=230 * 2 * 4, fill=255)
    out = img.convert('RGBA'); out.putalpha(mask.resize((N, N), Image.LANCZOS)); return out


src = Image.open(SRC).convert('RGB')
for name, box in CROPS.items():
    sq = src.crop(tuple(v * K for v in box)).resize((N, N), Image.LANCZOS)
    rounded(sq).save(f'assets/icon/{name}.png')
    sq.save(f'build/icons/{name}_square.png')
    # Android adaptive: artwork in the 70 % safe zone over a blurred copy of itself
    bg = sq.resize((64, 64)).filter(ImageFilter.GaussianBlur(6)).resize((N, N), Image.BICUBIC)
    k = round(N * .7); bg.paste(sq.resize((k, k), Image.LANCZOS), ((N - k) // 2,) * 2)
    bg.save(f'build/icons/{name}_adaptive.png')
