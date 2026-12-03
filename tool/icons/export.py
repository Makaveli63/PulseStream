#!/usr/bin/env python3
# Exports the rendered icons (see make_icons.py) to every platform.
# Run from the repository root after render.js.
import glob
import os
from PIL import Image

A = 'assets/icon/'
B = 'build/icons/'
RES = 'android/app/src/main/res/'
DPI = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
# variant -> (svg name, android suffix, app asset name)
V = {'light': ('icon', ''), 'sunset': ('icon_sunset', '_sunset'), 'dark': ('icon_dark', '_dark')}

for var, (name, suf) in V.items():
    rounded = Image.open(A + name + '.png').convert('RGBA')
    square = Image.open(B + name + '_square.png').convert('RGB')
    adaptive = Image.open(B + name + '_adaptive.png').convert('RGB')
    for d, k in DPI.items():
        rounded.resize((round(48 * k),) * 2, Image.LANCZOS).save(f'{RES}mipmap-{d}/ic_launcher{suf}.png')
        adaptive.resize((round(108 * k),) * 2, Image.LANCZOS).save(f'{RES}mipmap-{d}/ic_launcher{suf}_background.png')
    small = rounded.resize((512, 512), Image.LANCZOS)
    small.save(f'{A}app_icon_{var}.png')
    rounded.resize((256, 256), Image.LANCZOS).save(f'{A}app_icon_{var}.ico', sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    if var == 'light':
        rounded.resize((1024, 1024), Image.LANCZOS).save(A + 'app_icon.png')
        rounded.resize((256, 256), Image.LANCZOS).save('windows/runner/resources/app_icon.ico',
                     sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
        for f in glob.glob('ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png'):
            sz = Image.open(f).size
            square.resize(sz, Image.LANCZOS).save(f)
    else:
        cat = 'AppIconDark' if var == 'dark' else 'AppIconSunset'
        square.resize((1024, 1024), Image.LANCZOS).save(f'ios/Runner/Assets.xcassets/{cat}.appiconset/icon-1024.png')
for f in glob.glob(A + 'icon*.png'):
    os.remove(f)
print('ok')
