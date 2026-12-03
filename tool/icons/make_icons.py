#!/usr/bin/env python3
# Generates the PulseStream app icons (SVG): a front view of a controller in
# 3D (lit shell with engraved palm leaves, iridescent blue-to-violet centre,
# concave sticks, raised buttons, light bars) casting a shadow underneath.
# Original drawing, no third-party logo.
# Usage (repository root): python3 tool/icons/make_icons.py
#   then: cd tool/icons && node render.js ../../assets/icon/*.svg ../../build/icons/*.svg
#   then (root): python3 tool/icons/export.py   (Android, iOS, Windows, app assets)
# The outlines come from tool/icons/trace.py (front photo of the controller).
import math
import os

ROOT = 'assets/icon/'
OUT = 'build/icons/'
FONT = open(ROOT + 'font.svgfrag').read()


def mirror(pts):
    """Left half (list of path commands with x,y pairs, from top centre going
    left and down to bottom centre) -> full symmetric closed path."""
    left = pts
    d = f'M{left[0][1][0]} {left[0][1][1]} '
    for cmd, *xy in left[1:]:
        d += cmd + ' ' + ' '.join(f'{x} {y}' for x, y in xy) + ' '
    # right half: walk back up, mirrored (x -> 1000 - x), reversing curves
    segs = left[1:]
    prev = [left[0][1]] + [s[-1] for s in segs]
    for i in range(len(segs) - 1, -1, -1):
        cmd, *xy = segs[i]
        start = prev[i]
        if cmd == 'C':
            c1, c2, _ = xy
            d += 'C ' + ' '.join(f'{1000 - x} {y}' for x, y in (c2, c1, start)) + ' '
        else:
            d += f'L {1000 - start[0]} {start[1]} '
    return d + 'Z'


# Outlines traced from a front photo of the controller (tool/icons/trace.py),
# made symmetric and smoothed.
SILHOUETTE = 'M159.7 131.4 C153.8 140.7 147.4 154.2 138.8 175.5 C130.2 196.8 117.0 230.7 108.3 259.3 C99.6 287.9 92.2 319.9 86.7 347.0 C81.2 374.1 77.5 396.6 75.1 421.9 C72.6 447.2 71.4 475.2 72.0 498.8 C72.6 522.4 75.8 547.2 78.6 563.7 C81.4 580.2 84.3 587.4 89.0 598.1 C93.7 608.8 99.9 620.8 106.8 627.8 C113.7 634.8 117.6 636.7 130.3 640.2 C143.0 643.7 172.4 647.7 183.2 648.7 C193.9 649.7 188.3 655.7 194.8 646.4 C201.3 637.1 210.7 619.4 222.3 592.7 C233.9 566.0 254.9 506.8 264.4 486.1 C273.8 465.4 274.4 473.5 279.0 468.7 C283.6 463.9 284.8 460.9 292.2 457.5 C299.6 454.1 311.8 448.9 323.5 448.2 C335.2 447.5 310.2 452.4 362.5 453.2 C414.8 454.0 586.1 454.0 637.1 453.2 C688.1 452.4 659.1 448.4 668.4 448.2 C677.7 447.9 685.5 449.4 693.1 451.7 C700.7 454.0 706.8 456.1 714.0 462.1 C721.2 468.2 725.8 466.2 736.4 488.0 C747.0 509.8 766.0 566.3 777.4 592.7 C788.8 619.1 798.3 637.1 804.8 646.4 C811.3 655.7 805.6 649.7 816.4 648.7 C827.1 647.7 856.0 644.2 869.3 640.2 C882.5 636.2 888.2 633.9 895.9 624.7 C903.6 615.6 910.8 599.8 915.6 585.3 C920.4 570.8 922.5 557.9 924.5 537.4 C926.5 516.9 928.2 486.3 927.6 462.1 C927.0 437.9 925.0 418.3 921.0 392.2 C917.0 366.1 910.9 334.2 903.7 305.3 C896.5 276.4 888.2 247.3 877.8 218.7 C867.4 190.1 850.3 150.3 841.5 133.8 C832.7 117.3 828.7 124.0 825.2 119.9 C821.7 115.8 822.5 112.3 820.6 109.4 C818.7 106.5 819.6 105.8 814.0 102.5 C808.4 99.2 797.7 93.1 787.0 89.7 C776.3 86.3 761.5 82.8 749.9 82.0 C738.3 81.2 724.1 83.5 717.5 84.7 C710.9 85.9 712.8 87.0 710.5 89.3 C708.2 91.6 706.5 96.5 704.0 98.6 C701.5 100.7 709.5 102.7 695.8 101.7 C682.1 100.7 644.6 94.8 621.7 92.8 C598.8 90.8 595.1 90.0 558.3 89.7 C521.5 89.5 443.5 89.3 401.1 91.3 C358.7 93.3 321.4 100.5 303.8 101.7 C286.2 102.9 298.1 100.7 295.7 98.6 C293.2 96.5 291.4 91.6 289.1 89.3 C286.8 87.0 288.7 85.9 282.1 84.7 C275.5 83.5 259.6 81.7 249.7 82.0 C239.8 82.3 232.1 84.0 222.6 86.6 C213.1 89.2 199.8 94.4 192.9 97.8 C186.0 101.2 184.0 103.0 180.9 106.7 C177.8 110.4 177.9 115.8 174.4 119.9 C170.9 124.0 165.6 122.1 159.7 131.4 Z'
CHASSIS = 'M139.2 639.0 C139.1 640.9 140.2 645.0 142.3 647.1 C144.4 649.2 148.0 650.4 152.0 651.4 C156.0 652.4 159.4 653.0 166.3 653.3 C173.2 653.5 187.4 654.2 193.7 652.9 C200.0 651.6 199.2 654.8 204.1 645.6 C209.0 636.4 218.6 607.4 223.0 597.7 C227.4 588.0 228.7 591.3 230.4 587.6 C232.1 583.9 231.6 579.2 233.1 575.7 C234.6 572.2 238.0 570.1 239.3 566.8 C240.6 563.4 239.0 561.5 240.8 555.6 C242.6 549.7 243.8 542.6 250.1 531.6 C256.4 520.6 273.2 499.3 278.7 489.5 C284.2 479.7 278.3 478.6 283.3 472.9 C288.3 467.2 302.2 458.9 308.8 455.5 C315.4 452.1 314.9 452.1 323.1 452.4 C331.3 452.7 346.6 456.5 357.8 457.1 C369.0 457.8 378.5 455.5 390.3 456.3 C402.1 457.1 398.8 460.8 428.9 461.7 C459.0 462.6 540.6 462.6 570.7 461.7 C600.8 460.8 597.4 457.1 609.3 456.3 C621.1 455.5 629.9 457.8 641.8 457.1 C653.6 456.5 671.5 452.3 680.4 452.4 C689.3 452.5 689.1 454.1 695.1 457.5 C701.1 460.9 712.0 467.6 716.3 472.9 C720.6 478.2 715.2 479.2 721.0 489.5 C726.8 499.8 745.8 525.5 751.1 534.7 C756.4 543.9 751.7 541.3 753.0 544.8 C754.3 548.3 757.6 551.9 758.8 555.6 C760.0 559.3 759.1 563.4 760.4 566.8 C761.7 570.1 765.0 572.2 766.5 575.7 C768.0 579.2 767.5 583.9 769.2 587.6 C770.9 591.3 772.2 588.0 776.6 597.7 C781.0 607.4 790.6 636.4 795.5 645.6 C800.4 654.8 799.6 651.6 805.9 652.9 C812.2 654.2 825.9 653.8 833.4 653.3 C840.9 652.8 846.6 651.9 851.1 650.2 C855.6 648.5 859.0 645.5 860.4 643.3 C861.8 641.1 861.9 639.0 859.2 637.1 C856.5 635.2 847.8 634.7 844.2 631.7 C840.6 628.7 844.5 639.4 837.6 618.9 C830.7 598.4 818.0 546.7 802.8 508.8 C787.6 470.9 765.4 425.9 746.4 391.4 C727.4 356.9 701.2 319.8 688.9 301.8 C676.5 283.8 676.2 288.9 672.3 283.6 C668.4 278.3 667.4 272.8 665.3 270.1 C663.2 267.4 665.0 267.8 659.5 267.4 C654.0 267.0 638.4 266.1 632.1 267.8 C625.8 269.5 625.4 275.8 621.7 277.5 C618.0 279.2 612.9 277.2 609.7 278.2 C606.6 279.2 605.9 282.3 602.8 283.6 C599.6 284.9 602.5 285.9 590.8 286.0 C579.1 286.1 545.0 285.9 532.8 284.4 C520.6 282.8 526.3 278.0 517.8 276.7 C509.3 275.4 490.3 275.4 481.8 276.7 C473.3 278.0 479.0 282.8 466.8 284.4 C454.6 285.9 420.5 286.1 408.8 286.0 C397.1 285.9 400.0 284.9 396.9 283.6 C393.8 282.3 393.1 279.2 389.9 278.2 C386.7 277.2 381.6 279.2 377.9 277.5 C374.2 275.8 374.6 269.2 367.5 267.8 C360.4 266.4 342.1 266.4 335.4 269.0 C328.7 271.6 331.4 278.1 327.3 283.6 C323.2 289.1 314.3 297.0 310.7 301.8 C307.1 306.6 308.8 307.7 305.7 312.2 C302.6 316.7 300.9 315.6 292.2 328.8 C283.4 342.0 269.1 361.4 253.2 391.4 C237.3 421.4 212.0 470.9 196.8 508.8 C181.6 546.7 169.1 598.2 162.0 618.9 C154.9 639.6 157.5 630.0 154.3 632.8 C151.2 635.6 145.6 634.5 143.1 635.5 C140.6 636.5 139.3 637.1 139.2 639.0 Z'
TOUCHPAD = mirror([
    ('M', (500, 84)),
    ('L', (346, 86)),
    ('C', (334, 87), (330, 96), (331, 106)),
    ('L', (346, 252)),
    ('C', (348, 268), (360, 276), (378, 276)),
    ('C', (430, 280), (470, 282), (500, 282)),
])


def palm(x, y, h, lean, col, op):
    """A palm tree (curved trunk + drooping leaves) engraved on the touchpad."""
    tx, ty = x + lean, y - h
    w = h * 0.035
    out = [f'<path d="M{x - w * 1.6:.1f} {y} Q{x + lean * 0.15 - w:.1f} {y - h * 0.55:.1f} {tx - w * 0.7:.1f} {ty:.1f} '
           f'L{tx + w * 0.7:.1f} {ty:.1f} Q{x + lean * 0.15 + w:.1f} {y - h * 0.55:.1f} {x + w * 1.6:.1f} {y} Z"/>']
    for ang, ln in ((-178, 1.0), (-150, 0.85), (-120, 0.6), (-60, 0.6), (-30, 0.85), (-2, 1.0), (155, 0.75), (25, 0.75)):
        a = math.radians(ang)
        L = h * 0.5 * ln
        side = 1 if math.cos(a) >= 0 else -1
        ex, ey = tx + math.cos(a) * L, ty + math.sin(a) * L * 0.35 + L * 0.42
        mx, my = tx + math.cos(a) * L * 0.55, ty + math.sin(a) * L * 0.55 - L * 0.16
        nx, ny = -math.sin(a) * L * 0.09, math.cos(a) * L * 0.09
        out.append(f'<path d="M{tx:.1f} {ty:.1f} Q{mx - nx:.1f} {my - ny - L * 0.05:.1f} {ex:.1f} {ey:.1f} '
                   f'Q{mx + nx:.1f} {my + ny + L * 0.05:.1f} {tx:.1f} {ty:.1f} Z"/>')
    return f'<g fill="{col}" fill-opacity="{op}">{"".join(out)}</g>'


def frond(x, y, ang, length, col, op, w=5):
    out, pts, n = [], [], 18
    a = math.radians(ang)
    for i in range(n + 1):
        t = i / n
        b = a + 0.45 * t * t
        pts.append((x + math.cos(b) * length * t, y + math.sin(b) * length * t, b))
    out.append('<path d="M' + ' L'.join(f'{p[0]:.1f} {p[1]:.1f}' for p in pts) +
               f'" stroke="{col}" stroke-opacity="{op}" stroke-width="{w * 1.4:.1f}" fill="none" stroke-linecap="round"/>')
    for i, (px, py, pa) in enumerate(pts[2:-1], 2):
        t = i / n
        L = length * 0.55 * math.sin(math.pi * min(1, t * 1.1)) + 20
        for s in (1, -1):
            la = pa + s * (0.55 + 0.25 * t)
            ex, ey = px + math.cos(la) * L, py + math.sin(la) * L + 0.25 * L
            cx, cy = px + math.cos(pa + s * 0.35) * L * 0.55, py + math.sin(pa + s * 0.35) * L * 0.55
            out.append(f'<path d="M{px:.1f} {py:.1f} Q{cx:.1f} {cy:.1f} {ex:.1f} {ey:.1f}" stroke="{col}" '
                       f'stroke-opacity="{op}" stroke-width="{w:.1f}" fill="none" stroke-linecap="round"/>')
    return '\n'.join(out)


def engraving(dark, light, op):
    """Palm leaves cut into the shell: a dark groove with a light lip."""
    fr = [(40, 150, 25, 330), (960, 150, 155, 330), (70, 560, -75, 300), (930, 560, 255, 300),
          (230, 80, 70, 200), (770, 80, 110, 200)]
    g1 = ''.join(frond(x, y, a, l, dark, op) for x, y, a, l in fr)
    g2 = ''.join(frond(x, y + 2.5, a, l, light, op * 0.6) for x, y, a, l in fr)
    return f'<g>{g2}</g><g>{g1}</g>'


def face_button(cx, cy, symbol, sym_col):
    shapes = {
        'tri': f'<path d="M{cx} {cy - 15} L{cx + 15} {cy + 11} L{cx - 15} {cy + 11} Z"/>',
        'circle': f'<circle cx="{cx}" cy="{cy}" r="14"/>',
        'cross': f'<path d="M{cx - 12} {cy - 12} L{cx + 12} {cy + 12} M{cx + 12} {cy - 12} L{cx - 12} {cy + 12}"/>',
        'square': f'<rect x="{cx - 13}" y="{cy - 13}" width="26" height="26" rx="3"/>',
    }
    return f'''
    <circle cx="{cx}" cy="{cy + 4}" r="28" fill="#000" opacity=".45" filter="url(#soft4)"/>
    <circle cx="{cx}" cy="{cy}" r="27" fill="url(#btn)"/>
    <circle cx="{cx}" cy="{cy}" r="27" fill="url(#btnHi)"/>
    <g fill="none" stroke="{sym_col}" stroke-width="5" stroke-linecap="round" stroke-linejoin="round" filter="url(#symGlow)">{shapes[symbol]}</g>'''


def dpad(cx, cy, col):
    arms = []
    for ang in (0, 90, 180, 270):
        arms.append(f'<g transform="rotate({ang} {cx} {cy})">'
                    f'<path d="M{cx - 17} {cy - 26} L{cx - 17} {cy - 50} Q{cx - 17} {cy - 58} {cx - 10} {cy - 58} '
                    f'L{cx + 10} {cy - 58} Q{cx + 17} {cy - 58} {cx + 17} {cy - 50} L{cx + 17} {cy - 26} L{cx} {cy - 10} Z" '
                    f'fill="url(#btn)" stroke="#000" stroke-opacity=".35" stroke-width="2"/>'
                    f'<path d="M{cx - 7} {cy - 42} L{cx} {cy - 48} L{cx + 7} {cy - 42}" fill="none" stroke="{col}" '
                    f'stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round" opacity=".9"/></g>')
    return f'<g filter="url(#raise)">{"".join(arms)}</g>'


def stick(cx, cy):
    return f'''
    <circle cx="{cx}" cy="{cy}" r="60" fill="#07070A"/>
    <circle cx="{cx}" cy="{cy + 7}" r="49" fill="#000" opacity=".6" filter="url(#soft6)"/>
    <circle cx="{cx}" cy="{cy}" r="47" fill="url(#stickRim)"/>
    <circle cx="{cx}" cy="{cy + 2}" r="35" fill="url(#stickDish)"/>
    <ellipse cx="{cx - 12}" cy="{cy - 26}" rx="22" ry="8" fill="#fff" opacity=".18"/>'''


def controller(theme):
    t = theme
    return f'''
  <!-- shadow on the ground -->
  <ellipse cx="500" cy="700" rx="380" ry="38" fill="#000" opacity="{t['shadow']}" filter="url(#ground)"/>
  <!-- shoulder buttons -->
  <g filter="url(#raise)">
    <path d="M168 118 C176 88 214 74 262 74 C284 74 296 84 296 100 L296 116 Z" fill="url(#shellGrad)"/>
    <path d="M832 118 C824 88 786 74 738 74 C716 74 704 84 704 100 L704 116 Z" fill="url(#shellGrad)"/>
  </g>
  <!-- body -->
  <g filter="url(#raise)">
    <path d="{SILHOUETTE}" fill="url(#shellGrad)"/>
  </g>
  <g clip-path="url(#sil)">
    {engraving(t['groove'], t['lip'], t['engrave_op'])}
    <!-- iridescent centre -->
    <g filter="url(#raise)"><path d="{CHASSIS}" fill="url(#chassis)"/></g>
    <path d="{CHASSIS}" fill="url(#chassisSheen)"/>
    <!-- shading: light from the top, darker towards the grips -->
    <path d="{SILHOUETTE}" fill="url(#shade)"/>
  </g>
  <!-- rim highlight -->
  <path d="{SILHOUETTE}" fill="none" stroke="#fff" stroke-opacity="{t['rim']}" stroke-width="3"/>
  <!-- touchpad -->
  <g filter="url(#raise)"><path d="{TOUCHPAD}" fill="url(#padGrad)"/></g>
  <path d="{TOUCHPAD}" fill="url(#padGloss)"/>
  <clipPath id="padClip"><path d="{TOUCHPAD}"/></clipPath>
  <g clip-path="url(#padClip)">
    {palm(470, 290, 178, -18, t['palm'], t['palm_op'])}{palm(538, 290, 150, 16, t['palm'], t['palm_op'])}
  </g>
  <!-- light bars -->
  <path d="M333 110 L348 254" stroke="#4F7BFF" stroke-width="9" stroke-linecap="round" filter="url(#lightGlow)"/>
  <path d="M667 110 L652 254" stroke="#4F7BFF" stroke-width="9" stroke-linecap="round" filter="url(#lightGlow)"/>
  <path d="M333 110 L348 254 M667 110 L652 254" stroke="#BFD4FF" stroke-width="3" stroke-linecap="round"/>
  <!-- speaker -->
  <g fill="#000" opacity=".55">{''.join(f'<circle cx="{458 + 14 * i}" cy="{298 + 11 * j}" r="3.2"/>' for i in range(7) for j in range(2))}</g>
  {stick(353, 364)}{stick(647, 364)}
  <!-- centre button and mic -->
  <circle cx="500" cy="364" r="16" fill="url(#btn)" filter="url(#raise)"/>
  <rect x="480" y="400" width="40" height="9" rx="4.5" fill="url(#btn)"/>
  {dpad(232, 241, t['sym'])}
  {face_button(768, 178, 'tri', t['sym'])}{face_button(832, 241, 'circle', t['sym'])}
  {face_button(768, 304, 'cross', t['sym'])}{face_button(704, 241, 'square', t['sym'])}'''


def make(bg, theme, txt, glow=False):
    stops = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in bg)
    sh = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in theme['shell'])
    pad = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in theme['pad'])
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <!-- Generated by tool/icons/make_icons.py -->
  <defs>
    {FONT}
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">{stops}</linearGradient>
    <radialGradient id="glow" cx="0.5" cy="0.45" r="0.5"><stop offset="0" stop-color="#6A4CFF" stop-opacity=".55"/><stop offset="1" stop-color="#6A4CFF" stop-opacity="0"/></radialGradient>
    <linearGradient id="shellGrad" x1="0" y1="0" x2="0" y2="1">{sh}</linearGradient>
    <linearGradient id="padGrad" x1="0" y1="0" x2="0" y2="1">{pad}</linearGradient>
    <linearGradient id="padGloss" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['pad_gloss']}"/><stop offset=".45" stop-color="#fff" stop-opacity="0"/></linearGradient>
    <linearGradient id="chassis" x1="0" y1="0" x2="0.35" y2="1">
      <stop offset="0" stop-color="#63C6FF"/><stop offset="0.2" stop-color="#3F84FF"/><stop offset="0.5" stop-color="#4A4BE0"/><stop offset="0.8" stop-color="#7A3FD2"/><stop offset="1" stop-color="#9A44C8"/>
    </linearGradient>
    <linearGradient id="chassisSheen" x1="0" y1="0" x2="1" y2="0.3">
      <stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".38" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".28"/><stop offset=".62" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="shade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['top_light']}"/><stop offset=".35" stop-color="#fff" stop-opacity="0"/><stop offset=".75" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".35"/></linearGradient>
    <radialGradient id="btn" cx="0.4" cy="0.3" r="0.8"><stop offset="0" stop-color="{theme['btn'][0]}"/><stop offset="1" stop-color="{theme['btn'][1]}"/></radialGradient>
    <radialGradient id="btnHi" cx="0.38" cy="0.22" r="0.5"><stop offset="0" stop-color="#fff" stop-opacity=".35"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
    <radialGradient id="stickRim" cx="0.45" cy="0.3" r="0.75"><stop offset="0" stop-color="#4A4A55"/><stop offset="1" stop-color="#141418"/></radialGradient>
    <radialGradient id="stickDish" cx="0.5" cy="0.62" r="0.7"><stop offset="0" stop-color="#3A3A44"/><stop offset=".7" stop-color="#1C1C22"/><stop offset="1" stop-color="#0C0C10"/></radialGradient>
    <linearGradient id="txt" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{txt[0]}"/><stop offset="1" stop-color="{txt[1]}"/></linearGradient>
    <clipPath id="sq"><rect width="1024" height="1024" rx="230"/></clipPath>
    <clipPath id="sil"><path d="{SILHOUETTE}"/></clipPath>
    <!-- raised surfaces: soft bevel lit from the top left -->
    <filter id="raise" x="-10%" y="-10%" width="120%" height="130%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="6" result="blur"/>
      <feSpecularLighting in="blur" surfaceScale="5" specularConstant=".7" specularExponent="22" lighting-color="#fff" result="spec">
        <feDistantLight azimuth="235" elevation="48"/>
      </feSpecularLighting>
      <feComposite in="spec" in2="SourceAlpha" operator="in" result="specIn"/>
      <feComposite in="SourceGraphic" in2="specIn" operator="arithmetic" k1="0" k2="1" k3="{theme['spec']}" k4="0"/>
    </filter>
    <filter id="ground" x="-20%" y="-200%" width="140%" height="500%"><feGaussianBlur stdDeviation="26"/></filter>
    <filter id="soft4"><feGaussianBlur stdDeviation="4"/></filter>
    <filter id="soft6"><feGaussianBlur stdDeviation="6"/></filter>
    <filter id="lightGlow" x="-200%" y="-20%" width="500%" height="140%"><feGaussianBlur stdDeviation="7"/></filter>
    <filter id="symGlow" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur in="SourceGraphic" stdDeviation="2.5" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
    </filter>
    <filter id="drop" x="-20%" y="-20%" width="140%" height="160%"><feDropShadow dx="0" dy="26" stdDeviation="24" flood-color="#000" flood-opacity=".5"/></filter>
  </defs>
  <g clip-path="url(#sq)">
    <rect width="1024" height="1024" fill="url(#bg)"/>
    {'<rect width="1024" height="1024" fill="url(#glow)"/>' if glow else ''}
  </g>
  <g transform="translate(92 170) scale(0.84)">
    <g filter="url(#drop)">{controller(theme)}
    </g>
  </g>
  <text x="512" y="925" text-anchor="middle" font-family="InterIcon" font-weight="700" font-size="100"
        letter-spacing="-3" fill="url(#txt)">PulseStream</text>
</svg>
'''


BLACK = dict(shell=[(0, '#26262C'), (0.5, '#141418'), (1, '#060608')], pad=[(0, '#1E1E24'), (1, '#0C0C0F')],
             pad_gloss=.12, groove='#000000', lip='#FFFFFF', engrave_op=.16, rim=.08, top_light=.06,
             btn=('#26262D', '#09090C'), sym='#F0B0EE', shadow=.6, spec=.22, palm='#3A3A46', palm_op=.55)
WHITE = dict(shell=[(0, '#FFFFFF'), (0.55, '#ECECF2'), (1, '#C9CAD6')], pad=[(0, '#FFFFFF'), (1, '#E6E7EE')],
             pad_gloss=.5, groove='#6A6F86', lip='#FFFFFF', engrave_op=.24, rim=.5, top_light=.25,
             btn=('#FFFFFF', '#D5D6E0'), sym='#C77AD8', shadow=.45, spec=.25, palm='#B9BBCB', palm_op=.6)
SUNSET = [(0, '#7E4FB3'), (0.5, '#DD6A9F'), (1, '#F5A863')]

VARIANTS = {
    'icon': make(SUNSET, WHITE, ('#FFFFFF', '#FFF0F6')),            # white controller
    'icon_sunset': make(SUNSET, BLACK, ('#FFFFFF', '#FFF0F6')),     # black controller
    'icon_dark': make([(0, '#23232C'), (1, '#08080B')], BLACK, ('#FFFFFF', '#E3E5F2'), glow=True),  # night
}

if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    for name, svg in VARIANTS.items():
        open(ROOT + name + '.svg', 'w').write(svg)
        # full-bleed square (iOS masks the corners itself)
        sq = svg.replace('<rect width="1024" height="1024" rx="230"/>', '<rect width="1024" height="1024"/>')
        open(OUT + name + '_square.svg', 'w').write(sq)
        # Android adaptive background: artwork inside the 66 % safe zone
        head, sep, tail = sq.partition('\n  <g transform="translate(92 170)')
        tail = tail.replace('</svg>', '</g>\n</svg>')
        ad = head + '\n  <g transform="translate(512 512) scale(0.7) translate(-512 -512)">' + sep + tail
        open(OUT + name + '_adaptive.svg', 'w').write(ad)
