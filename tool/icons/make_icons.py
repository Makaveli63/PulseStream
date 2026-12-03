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
import random
import re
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


# SILHOUETTE: outline of a front photo of the controller, smoothed
# (tool/icons/trace.py photo.jpg 28). CHASSIS and TOUCHPAD drawn over it.
SILHOUETTE = 'M500.0 90.0 C488.4 90.0 476.6 89.7 465.1 89.7 C453.5 89.6 442.0 89.6 430.7 89.7 C419.5 89.7 408.3 89.8 397.5 90.0 C386.7 90.2 376.1 90.4 365.9 90.7 C355.8 90.9 345.9 91.3 336.6 91.7 C327.3 92.1 315.0 92.7 310.0 93.0 C305.0 93.3 307.8 93.4 306.7 93.7 C305.7 94.1 304.8 94.5 304.0 95.0 C303.1 95.4 302.3 96.0 301.6 96.6 C300.9 97.2 300.3 97.9 299.7 98.7 C299.1 99.5 298.6 100.3 298.2 101.2 C297.7 102.1 299.6 103.2 297.0 104.0 C294.4 104.8 287.3 105.5 282.5 106.2 C277.7 106.9 273.0 107.6 268.3 108.3 C263.6 109.0 259.0 109.7 254.4 110.4 C249.9 111.1 245.3 111.8 240.9 112.5 C236.4 113.2 232.0 113.9 227.6 114.6 C223.3 115.3 219.0 116.0 214.7 116.7 C210.5 117.4 206.3 118.1 202.2 118.8 C198.1 119.5 193.1 120.4 190.0 121.0 C186.9 121.6 185.6 121.8 183.4 122.4 C181.3 122.9 179.3 123.5 177.3 124.2 C175.4 124.9 173.5 125.7 171.7 126.5 C169.9 127.4 168.2 128.3 166.6 129.4 C165.0 130.4 163.5 131.5 162.2 132.7 C160.8 133.9 159.5 135.2 158.4 136.6 C157.2 138.0 158.6 134.3 155.3 141.0 C151.9 147.8 142.3 167.9 138.2 177.2 C134.2 186.5 133.3 190.2 130.8 196.7 C128.4 203.2 125.9 209.6 123.4 216.2 C120.9 222.8 118.3 229.4 115.9 236.1 C113.5 242.8 111.2 249.7 109.1 256.5 C107.1 263.4 105.3 270.3 103.5 277.3 C101.6 284.2 100.0 291.1 98.2 298.1 C96.5 305.0 94.7 312.0 93.0 319.0 C91.2 326.1 89.5 333.2 88.0 340.3 C86.5 347.5 85.2 354.8 83.9 362.1 C82.7 369.3 81.6 376.7 80.5 384.1 C79.4 391.4 78.3 398.8 77.3 406.2 C76.3 413.6 75.3 421.0 74.5 428.5 C73.7 436.1 73.1 443.7 72.7 451.5 C72.3 459.3 72.2 467.3 72.2 475.2 C72.2 483.1 72.4 491.2 72.7 499.0 C72.9 506.8 73.2 514.5 73.8 522.0 C74.3 529.6 74.9 536.9 75.9 544.2 C76.9 551.6 78.2 558.9 79.8 566.2 C81.4 573.5 83.3 581.0 85.5 587.9 C87.7 594.8 90.0 601.8 93.0 607.7 C96.1 613.6 99.3 619.0 103.7 623.4 C108.0 627.9 113.1 631.3 119.1 634.4 C125.1 637.5 132.5 639.9 139.7 642.0 C147.0 644.0 155.4 646.0 162.7 646.8 C170.0 647.6 177.4 648.2 183.5 646.9 C189.5 645.7 194.7 643.2 199.1 639.2 C203.4 635.3 206.5 629.4 209.6 623.3 C212.7 617.1 215.1 609.5 217.7 602.6 C220.3 595.7 222.8 588.5 225.4 581.9 C228.0 575.3 230.8 569.2 233.4 562.9 C236.0 556.5 238.6 550.5 241.1 544.0 C243.6 537.6 246.0 530.8 248.4 524.1 C250.9 517.4 253.2 510.3 256.0 503.9 C258.7 497.5 261.6 491.1 265.1 485.4 C268.7 479.8 272.6 474.5 277.3 469.9 C282.0 465.3 287.3 461.1 293.2 457.9 C299.1 454.7 305.7 452.1 312.6 450.6 C319.4 449.1 326.8 448.7 334.1 448.8 C341.5 448.9 349.1 450.2 356.6 451.0 C364.2 451.8 371.7 453.1 379.4 453.5 C387.1 453.9 394.8 453.8 402.6 453.5 C410.5 453.3 418.5 452.3 426.5 451.9 C434.6 451.6 442.8 451.3 450.9 451.4 C458.9 451.5 466.8 452.2 475.0 452.6 C483.2 452.9 491.7 453.5 500.0 453.5 C508.3 453.5 516.8 452.9 525.0 452.6 C533.2 452.2 541.1 451.5 549.1 451.4 C557.2 451.3 565.4 451.6 573.5 451.9 C581.5 452.3 589.5 453.3 597.4 453.5 C605.2 453.8 612.9 453.9 620.6 453.5 C628.3 453.1 635.8 451.8 643.4 451.0 C650.9 450.2 658.5 448.9 665.9 448.8 C673.2 448.7 680.6 449.1 687.4 450.6 C694.3 452.1 700.9 454.7 706.8 457.9 C712.7 461.1 718.0 465.3 722.7 469.9 C727.4 474.5 731.3 479.8 734.9 485.4 C738.4 491.1 741.3 497.5 744.0 503.9 C746.8 510.3 749.1 517.4 751.6 524.1 C754.0 530.8 756.4 537.6 758.9 544.0 C761.4 550.5 764.0 556.5 766.6 562.9 C769.2 569.2 772.0 575.3 774.6 581.9 C777.2 588.5 779.7 595.7 782.3 602.6 C784.9 609.5 787.3 617.1 790.4 623.3 C793.5 629.4 796.6 635.3 800.9 639.2 C805.3 643.2 810.5 645.7 816.5 646.9 C822.6 648.2 830.0 647.6 837.3 646.8 C844.6 646.0 853.0 644.0 860.3 642.0 C867.5 639.9 874.9 637.5 880.9 634.4 C886.9 631.3 892.0 627.9 896.3 623.4 C900.7 619.0 903.9 613.6 907.0 607.7 C910.0 601.8 912.3 594.8 914.5 587.9 C916.7 581.0 918.6 573.5 920.2 566.2 C921.8 558.9 923.1 551.6 924.1 544.2 C925.1 536.9 925.7 529.6 926.2 522.0 C926.8 514.5 927.1 506.8 927.3 499.0 C927.6 491.2 927.8 483.1 927.8 475.2 C927.8 467.3 927.7 459.3 927.3 451.5 C926.9 443.7 926.3 436.1 925.5 428.5 C924.7 421.0 923.7 413.6 922.7 406.2 C921.7 398.8 920.6 391.4 919.5 384.1 C918.4 376.7 917.3 369.3 916.1 362.1 C914.8 354.8 913.5 347.5 912.0 340.3 C910.5 333.2 908.8 326.1 907.0 319.0 C905.3 312.0 903.5 305.0 901.8 298.1 C900.0 291.1 898.4 284.2 896.5 277.3 C894.7 270.3 892.9 263.4 890.9 256.5 C888.8 249.7 886.5 242.8 884.1 236.1 C881.7 229.4 879.1 222.8 876.6 216.2 C874.1 209.6 871.6 203.2 869.2 196.7 C866.7 190.2 865.8 186.5 861.8 177.2 C857.7 167.9 848.1 147.8 844.7 141.0 C841.4 134.3 842.8 138.0 841.6 136.6 C840.5 135.2 839.2 133.9 837.8 132.7 C836.5 131.5 835.0 130.4 833.4 129.4 C831.8 128.3 830.1 127.4 828.3 126.5 C826.5 125.7 824.6 124.9 822.7 124.2 C820.7 123.5 818.7 122.9 816.6 122.4 C814.4 121.8 813.1 121.6 810.0 121.0 C806.9 120.4 801.9 119.5 797.8 118.8 C793.7 118.1 789.5 117.4 785.3 116.7 C781.0 116.0 776.7 115.3 772.4 114.6 C768.0 113.9 763.6 113.2 759.1 112.5 C754.7 111.8 750.1 111.1 745.6 110.4 C741.0 109.7 736.4 109.0 731.7 108.3 C727.0 107.6 722.3 106.9 717.5 106.2 C712.7 105.5 705.6 104.8 703.0 104.0 C700.4 103.2 702.3 102.1 701.8 101.2 C701.4 100.3 700.9 99.5 700.3 98.7 C699.7 97.9 699.1 97.2 698.4 96.6 C697.7 96.0 696.9 95.4 696.0 95.0 C695.2 94.5 694.3 94.1 693.3 93.7 C692.2 93.4 695.0 93.3 690.0 93.0 C685.0 92.7 672.7 92.1 663.4 91.7 C654.1 91.3 644.2 90.9 634.1 90.7 C623.9 90.4 613.3 90.2 602.5 90.0 C591.7 89.8 580.5 89.7 569.3 89.7 C558.0 89.6 546.5 89.6 534.9 89.7 C523.4 89.7 511.6 90.0 500.0 90.0 Z'
CHASSIS = mirror([
    ('M', (500, 280)),
    ('L', (372, 280)),
    ('C', (340, 274), (318, 286), (300, 312)),
    ('C', (270, 360), (232, 440), (208, 510)),
    ('L', (150, 690)),
    ('L', (500, 690)),
])
TOUCHPAD = mirror([
    ('M', (500, 86)),
    ('C', (440, 86), (378, 90), (338, 96)),
    ('C', (330, 97), (326, 104), (327, 112)),
    ('L', (347, 262)),
    ('C', (349, 276), (360, 284), (380, 284)),
    ('C', (430, 286), (470, 287), (500, 287)),
])


def bez(p0,p1,p2,t):
    u=1-t; return (u*u*p0[0]+2*u*t*p1[0]+t*t*p2[0], u*u*p0[1]+2*u*t*p1[1]+t*t*p2[1])
def shift(d, dx, dy):
    """Moves an absolute path (number pairs only) by dx, dy."""
    nums = re.split(r'(-?\d+(?:\.\d+)?)', d)
    out, k = [], 0
    for tok in nums:
        if re.fullmatch(r'-?\d+(?:\.\d+)?', tok):
            v = float(tok) + (dx if k % 2 == 0 else dy)
            out.append(f'{v:.1f}'); k += 1
        else:
            out.append(tok)
    return ''.join(out)


def inner(d, dx, dy, col, op, blur):
    """Inner shadow / light of a shape: the band left uncovered by a shifted copy."""
    return (f'<path d="M-300 -300 H1300 V1100 H-300 Z {shift(d, dx, dy)}" fill-rule="evenodd" '
            f'fill="{col}" opacity="{op}" filter="url(#{blur})"/>')


def palm(x, y, h, lean, col, op):
    """Palm tree: slender curved trunk, arched fronds made of fine leaflets."""
    top = (x + lean, y - h); ctrl = (x + lean * 0.05, y - h * 0.55)
    L, R = [], []
    for i in range(25):
        t = i / 24; p = bez((x, y), ctrl, top, t); q = bez((x, y), ctrl, top, min(1, t + .01))
        dx, dy = q[0] - p[0], q[1] - p[1]; n = math.hypot(dx, dy) or 1; nx, ny = -dy / n, dx / n
        w = h * (0.032 - 0.014 * t)
        L.append((p[0] + nx * w, p[1] + ny * w)); R.append((p[0] - nx * w, p[1] - ny * w))
    out = ['<path d="M' + ' L'.join(f'{a:.1f} {b:.1f}' for a, b in L + R[::-1]) + 'Z"/>']
    tx, ty = top
    fr = ((-178, 1.0, .75), (-152, .92, .55), (-124, .7, .3), (-56, .7, .3), (-28, .92, .55), (-2, 1.0, .75),
          (160, .62, 1.0), (20, .62, 1.0))
    for ang, ln, droop in fr:
        a = math.radians(ang); Lf = h * 0.5 * ln
        side = 1 if math.cos(a) >= 0 else -1
        end = (tx + math.cos(a) * Lf, ty + math.sin(a) * Lf * 0.4 + Lf * droop)
        mid = (tx + math.cos(a) * Lf * 0.65, ty + math.sin(a) * Lf * 0.65 - Lf * 0.22)
        pts = [bez(top, mid, end, i / 30) for i in range(31)]
        rib = []
        for i in range(31):
            t = i / 30; p = pts[i]; q = pts[min(30, i + 1)] if i < 30 else pts[i]
            if i == 30: q = (2 * p[0] - pts[29][0], 2 * p[1] - pts[29][1])
            dx, dy = q[0] - p[0], q[1] - p[1]; n = math.hypot(dx, dy) or 1; ux, uy = dx / n, dy / n
            rw = 2.2 * (1 - t) + .4
            rib.append(((p[0] - uy * rw, p[1] + ux * rw), (p[0] + uy * rw, p[1] - ux * rw)))
            if 2 <= i <= 29 and i % 2 == 0:
                ll = Lf * 0.3 * math.sin(math.pi * min(1, (t + .08) / 1.0)) ** .7
                for s in (1, -1):
                    # leaflet points forward along the rib and hangs down
                    ang2 = math.atan2(uy, ux) + s * 0.75
                    ex = p[0] + math.cos(ang2) * ll; ey = p[1] + math.sin(ang2) * ll + ll * 0.45
                    bw = 3.0
                    out.append(f'<path d="M{p[0] - uy * bw:.1f} {p[1] + ux * bw:.1f} L{ex:.1f} {ey:.1f} '
                               f'L{p[0] + uy * bw + ux * 2:.1f} {p[1] - ux * bw + uy * 2:.1f}Z"/>')
        out.append('<path d="M' + ' L'.join(f'{a[0]:.1f} {a[1]:.1f}' for a, b in rib) + ' L' +
                   ' L'.join(f'{b[0]:.1f} {b[1]:.1f}' for a, b in rib[::-1]) + 'Z"/>')
    return f'<g fill="{col}" fill-opacity="{op}">' + ''.join(out) + '</g>'


def slash(x, y, ang, length, width):
    """One tapered cut, like a palm-leaf scratch in the shell."""
    a = math.radians(ang)
    ux, uy = math.cos(a), math.sin(a)
    nx, ny = -uy, ux
    ex, ey = x + ux * length, y + uy * length
    mx, my = x + ux * length * 0.45 + nx * length * 0.05, y + uy * length * 0.45 + ny * length * 0.05
    return (f'<path d="M{x:.1f} {y:.1f} Q{mx + nx * width:.1f} {my + ny * width:.1f} {ex:.1f} {ey:.1f} '
            f'Q{mx - nx * width * 0.3:.1f} {my - ny * width * 0.3:.1f} {x:.1f} {y:.1f} Z"/>')


def engraving(dark, light, op):
    """Palm-leaf scratches on the wings and grips, as on the real shell."""
    rnd = random.Random(6)
    cuts = []
    # clusters: (centre x, centre y, main angle, spread, count, length)
    for cx, cy, ang, spread, n, ln in ((190, 190, 25, 70, 9, 70), (260, 300, 30, 60, 7, 60),
                                       (120, 430, 75, 60, 10, 90), (150, 560, 80, 40, 7, 70)):
        for _ in range(n):
            x = cx + rnd.uniform(-spread, spread)
            y = cy + rnd.uniform(-spread * 0.8, spread * 0.8)
            a = ang + rnd.uniform(-18, 18)
            L = ln * rnd.uniform(0.55, 1.2)
            cuts.append((x, y, a, L, rnd.uniform(2.5, 4.5)))
    left = ''.join(slash(*c) for c in cuts)
    right = ''.join(slash(1000 - x, y, 180 - a, L, -w) for x, y, a, L, w in cuts)
    lip = f'<g fill="{light}" opacity="{op}" transform="translate(0 1.5)">{left}{right}</g>'
    groove = f'<g fill="{dark}" opacity="{op * 1.6}">{left}{right}</g>'
    return lip + groove


def face_button(cx, cy, symbol, sym_col):
    s = 12
    shapes = {
        'tri': f'<path d="M{cx} {cy - s * 1.1} L{cx + s * 1.1} {cy + s * 0.75} L{cx - s * 1.1} {cy + s * 0.75} Z"/>',
        'circle': f'<circle cx="{cx}" cy="{cy}" r="{s}"/>',
        'cross': f'<path d="M{cx - s} {cy - s} L{cx + s} {cy + s} M{cx + s} {cy - s} L{cx - s} {cy + s}"/>',
        'square': f'<rect x="{cx - s}" y="{cy - s}" width="{2 * s}" height="{2 * s}" rx="1.5"/>',
    }
    return f'''
    <circle cx="{cx}" cy="{cy}" r="33" fill="#000" opacity=".5" filter="url(#soft2)"/>
    <circle cx="{cx + 2}" cy="{cy + 6}" r="29" fill="#000" opacity=".55" filter="url(#soft4)"/>
    <circle cx="{cx}" cy="{cy}" r="29" fill="url(#btn)"/>
    <circle cx="{cx}" cy="{cy}" r="29" fill="url(#btnHi)"/>
    <circle cx="{cx}" cy="{cy}" r="28" fill="none" stroke="url(#stickEdge)" stroke-width="1.5"/>
    <circle cx="{cx}" cy="{cy}" r="29" fill="none" stroke="{sym_col}" stroke-width="2.5" opacity=".55" filter="url(#symGlow)"/>
    <g fill="none" stroke="{sym_col}" stroke-width="3.8" stroke-linecap="round" stroke-linejoin="round" filter="url(#symGlow)">{shapes[symbol]}</g>
    <ellipse cx="{cx - 10}" cy="{cy - 17}" rx="11" ry="4.5" fill="#fff" opacity=".3" transform="rotate(-25 {cx - 10} {cy - 17})"/>'''


def dpad(cx, cy, col):
    """Four separate arrow keys pointing to the centre."""
    keys = []
    for ang in (0, 90, 180, 270):
        body = (f'M{cx - 19} {cy - 60} Q{cx - 19} {cy - 64} {cx - 15} {cy - 64} L{cx + 15} {cy - 64} '
                f'Q{cx + 19} {cy - 64} {cx + 19} {cy - 60} L{cx + 19} {cy - 30} L{cx} {cy - 13} L{cx - 19} {cy - 30} Z')
        keys.append(f'<g transform="rotate({ang} {cx} {cy})">'
                    f'<path d="{body}" fill="#000" opacity=".55" transform="translate(2 5)" filter="url(#soft4)"/>'
                    f'<path d="{body}" fill="url(#btn)"/>'
                    f'<path d="{body}" fill="url(#btnHi)"/>'
                    f'<path d="{body}" fill="none" stroke="url(#stickEdge)" stroke-width="1.5"/>'
                    f'<path d="{body}" fill="none" stroke="{col}" stroke-width="2" opacity=".45"/>'
                    f'<path d="M{cx - 6} {cy - 40} L{cx} {cy - 47} L{cx + 6} {cy - 40} Z" fill="{col}"/></g>')
    return ''.join(keys)


def stick(cx, cy):
    return f'''
    <circle cx="{cx}" cy="{cy}" r="58" fill="#000" opacity=".75"/>
    <circle cx="{cx + 4}" cy="{cy + 10}" r="50" fill="#000" opacity=".7" filter="url(#soft6)"/>
    <circle cx="{cx}" cy="{cy}" r="48" fill="url(#stickRim)"/>
    <circle cx="{cx}" cy="{cy}" r="48" fill="none" stroke="url(#stickEdge)" stroke-width="2.5"/>
    <circle cx="{cx}" cy="{cy + 1}" r="35" fill="url(#stickDish)"/>
    <circle cx="{cx}" cy="{cy + 1}" r="35" fill="none" stroke="#000" stroke-opacity=".55" stroke-width="2"/>
    <path d="M{cx - 29} {cy + 16} A33 33 0 0 0 {cx + 29} {cy + 16}" fill="none" stroke="#fff" stroke-opacity=".14" stroke-width="3" stroke-linecap="round"/>
    <path d="M{cx - 38} {cy - 18} A42 42 0 0 1 {cx + 10} {cy - 41}" fill="none" stroke="#fff" stroke-opacity=".3" stroke-width="4" stroke-linecap="round" filter="url(#soft2)"/>'''


def controller(theme):
    t = theme
    return f'''
  <!-- shadow on the ground -->
  <ellipse cx="500" cy="690" rx="390" ry="36" fill="#000" opacity="{t['shadow']}" filter="url(#ground)"/>
  <!-- L1 / R1: wedge-shaped, higher at the inner end, dark front face -->
  <path d="M178 128 C175 108 184 94 202 89 C234 82 266 78 288 77 C295 77 299 81 299 88 L299 112 Z" fill="#000" opacity=".4" transform="translate(2 3)" filter="url(#soft4)"/>
  <path d="M822 128 C825 108 816 94 798 89 C766 82 734 78 712 77 C705 77 701 81 701 88 L701 112 Z" fill="#000" opacity=".4" transform="translate(2 3)" filter="url(#soft4)"/>
  <g filter="url(#volS)"><path d="M178 128 C175 108 184 94 202 89 C234 82 266 78 288 77 C295 77 299 81 299 88 L299 112 Z" fill="url(#bumper)"/><path d="M822 128 C825 108 816 94 798 89 C766 82 734 78 712 77 C705 77 701 81 701 88 L701 112 Z" fill="url(#bumper)"/></g>
  <path d="M190 104 C226 96 264 92 299 91 L299 114 L190 132 Z" fill="{t['bumper_face']}"/><path d="M810 104 C774 96 736 92 701 91 L701 114 L810 132 Z" fill="{t['bumper_face']}"/>
  <path d="M191 103 C227 95 265 91 298 90 M809 103 C773 95 735 91 702 90" fill="none" stroke="#fff" stroke-opacity="{t['rim'] + .15}" stroke-width="2" stroke-linecap="round"/>
  <path d="M190 97 C212 86 252 80 286 78 M810 97 C788 86 748 80 714 78" fill="none" stroke="#fff" stroke-opacity="{t['rim'] + .1}" stroke-width="2.5" stroke-linecap="round"/>
  <!-- body: one rounded volume lit from the top left -->
  <g filter="url(#vol)">
    <path d="{SILHOUETTE}" fill="url(#shellGrad)"/>
    <g clip-path="url(#sil)">
      {engraving(t['groove'], t['lip'], t['engrave_op'])}
      <path d="{CHASSIS}" fill="#000" opacity=".55" transform="translate(-3 -5)" filter="url(#soft4)"/>
      <path d="{CHASSIS}" fill="url(#chassis)"/>
      <path d="{CHASSIS}" fill="url(#chassisSheen)"/>
    </g>
  </g>
  <g clip-path="url(#sil)">
    <path d="{SILHOUETTE}" fill="url(#shade)"/>
    {inner(SILHOUETTE, 22, 30, '#fff', t['hl'], 'blur30')}
    {inner(SILHOUETTE, -30, -42, '#000', t['dark'], 'blur30')}
    <g clip-path="url(#chs)">
      <ellipse cx="470" cy="300" rx="150" ry="10" fill="#fff" opacity=".18" filter="url(#soft6)"/>
      {inner(CHASSIS, -16, -24, '#000', .4, 'blur18')}
      {inner(CHASSIS, 10, 14, '#fff', .15, 'blur18')}
    </g>
    <path d="{SILHOUETTE}" fill="none" stroke="#000" stroke-opacity=".25" stroke-width="16" filter="url(#soft6)"/>
  </g>
  <path d="{SILHOUETTE}" fill="none" stroke="url(#rimGrad)" stroke-width="2.5"/>
  <!-- touchpad -->
  <g clip-path="url(#sil)">
    <path d="{TOUCHPAD}" fill="#000" opacity=".5" transform="translate(0 6)" filter="url(#soft6)"/>
    <g filter="url(#volS)"><path d="{TOUCHPAD}" fill="url(#padGrad)"/></g>
    <path d="{TOUCHPAD}" fill="url(#padGloss)"/>
    <path d="{TOUCHPAD}" fill="none" stroke="#fff" stroke-opacity="{t['pad_edge']}" stroke-width="2"/>
  </g>
  <clipPath id="padClip"><path d="{TOUCHPAD}"/></clipPath>
  <g clip-path="url(#padClip)">
    {palm(468, 286, 160, -16, t['palm'], t['palm_op'])}{palm(540, 286, 136, 14, t['palm'], t['palm_op'])}
  </g>
  <!-- light bars along the touchpad -->
  <path d="M336 104 L355 262" stroke="#3E6BFF" stroke-width="6" stroke-linecap="round" filter="url(#lightGlow)" opacity=".8"/>
  <path d="M664 104 L645 262" stroke="#3E6BFF" stroke-width="6" stroke-linecap="round" filter="url(#lightGlow)" opacity=".8"/>
  <path d="M336 104 L355 262 M664 104 L645 262" stroke="#5C86FF" stroke-width="3" stroke-linecap="round"/>
  <!-- create / options -->
  <g fill="url(#btn)" stroke="url(#stickEdge)" stroke-width="1"><rect x="298" y="134" width="11" height="28" rx="5.5" transform="rotate(-12 303 148)"/><rect x="691" y="134" width="11" height="28" rx="5.5" transform="rotate(12 697 148)"/></g>
  <!-- speaker -->
  <g fill="#000" opacity=".7">{''.join(f'<circle cx="{476 + 12 * i}" cy="{296 + 11 * j}" r="3.6"/>' for i in range(5) for j in range(2))}</g>
  {stick(341, 371)}{stick(659, 371)}
  <!-- centre button and mic -->
  <circle cx="502" cy="364" r="15" fill="#000" opacity=".55" filter="url(#soft4)"/><circle cx="500" cy="359" r="14" fill="url(#btn)"/><circle cx="500" cy="359" r="14" fill="url(#btnHi)"/>
  <rect x="483" y="401" width="34" height="9" rx="4.5" fill="url(#btn)" stroke="url(#stickEdge)" stroke-width="1"/>
  {dpad(230, 240, t['sym'])}
  {face_button(770, 173, 'tri', t['sym'])}{face_button(835, 237, 'circle', t['sym'])}
  {face_button(770, 301, 'cross', t['sym'])}{face_button(705, 237, 'square', t['sym'])}'''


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
    <linearGradient id="bumper" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{theme['bumper'][1]}"/><stop offset=".28" stop-color="{theme['bumper'][0]}"/><stop offset="1" stop-color="{theme['bumper'][1]}"/></linearGradient>
    <linearGradient id="shellGrad" x1="0" y1="0" x2="0" y2="1">{sh}</linearGradient>
    <linearGradient id="padGrad" x1="0" y1="0" x2="0" y2="1">{pad}</linearGradient>
    <linearGradient id="padGloss" x1="0" y1="0" x2="0.6" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['pad_gloss']}"/><stop offset=".45" stop-color="#fff" stop-opacity="0"/></linearGradient>
    <linearGradient id="chassis" gradientUnits="userSpaceOnUse" x1="500" y1="270" x2="500" y2="660">
      <stop offset="0" stop-color="#1C8EF0"/><stop offset="0.12" stop-color="#2A6FE8"/><stop offset="0.35" stop-color="#3F52E6"/><stop offset="0.6" stop-color="#5E3CC4"/><stop offset="0.85" stop-color="#7A3FA8"/><stop offset="1" stop-color="#8A4AA6"/>
    </linearGradient>
    <linearGradient id="chassisSheen" x1="0" y1="0" x2="1" y2="0.3">
      <stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".38" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".28"/><stop offset=".62" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="shade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['top_light']}"/><stop offset=".35" stop-color="#fff" stop-opacity="0"/><stop offset=".75" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".35"/></linearGradient>
    <radialGradient id="btn" cx="0.4" cy="0.3" r="0.8"><stop offset="0" stop-color="{theme['btn'][0]}"/><stop offset="1" stop-color="{theme['btn'][1]}"/></radialGradient>
    <radialGradient id="btnHi" cx="0.38" cy="0.22" r="0.5"><stop offset="0" stop-color="#fff" stop-opacity=".35"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
    <radialGradient id="stickRim" cx="0.38" cy="0.28" r="0.8"><stop offset="0" stop-color="#5A5A66"/><stop offset=".55" stop-color="#26262E"/><stop offset="1" stop-color="#0A0A0D"/></radialGradient>
    <radialGradient id="stickDish" cx="0.58" cy="0.72" r="0.85"><stop offset="0" stop-color="#3C3C47"/><stop offset=".6" stop-color="#1E1E25"/><stop offset="1" stop-color="#08080B"/></radialGradient>
    <linearGradient id="txt" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{txt[0]}"/><stop offset="1" stop-color="{txt[1]}"/></linearGradient>
    <clipPath id="sq"><rect width="1024" height="1024" rx="230"/></clipPath>
    <clipPath id="sil"><path d="{SILHOUETTE}"/></clipPath>
    <clipPath id="chs"><path d="{CHASSIS}"/></clipPath>
    <filter id="blur18" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="18"/></filter>
    <filter id="blur30" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="30"/></filter>
    <!-- raised surfaces: soft bevel lit from the top left -->
    <filter id="raise" x="-10%" y="-10%" width="120%" height="130%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="6" result="blur"/>
      <feSpecularLighting in="blur" surfaceScale="5" specularConstant=".7" specularExponent="22" lighting-color="#fff" result="spec">
        <feDistantLight azimuth="235" elevation="48"/>
      </feSpecularLighting>
      <feComposite in="spec" in2="SourceAlpha" operator="in" result="specIn"/>
      <feComposite in="SourceGraphic" in2="specIn" operator="arithmetic" k1="0" k2="1" k3="{theme['spec']}" k4="0"/>
    </filter>
    <!-- rounded volume: height map from the blurred outline, diffuse + specular light -->
    <filter id="vol" x="-5%" y="-5%" width="110%" height="110%" color-interpolation-filters="sRGB">
      <feGaussianBlur in="SourceAlpha" stdDeviation="12" result="h"/>
      <feDiffuseLighting in="h" surfaceScale="9" diffuseConstant="1.2" lighting-color="#fff" result="d">
        <feDistantLight azimuth="235" elevation="52"/>
      </feDiffuseLighting>
      <feComposite in="d" in2="SourceAlpha" operator="in" result="dIn"/>
      <feBlend in="SourceGraphic" in2="dIn" mode="multiply" result="lit"/>
      <feSpecularLighting in="h" surfaceScale="9" specularConstant="1" specularExponent="20" lighting-color="#fff" result="s">
        <feDistantLight azimuth="235" elevation="40"/>
      </feSpecularLighting>
      <feComposite in="s" in2="SourceAlpha" operator="in" result="sIn"/>
      <feComposite in="lit" in2="sIn" operator="arithmetic" k1="0" k2="1" k3="{theme['spec']}" k4="0"/>
    </filter>
    <filter id="volS" x="-10%" y="-10%" width="120%" height="120%" color-interpolation-filters="sRGB">
      <feGaussianBlur in="SourceAlpha" stdDeviation="9" result="h"/>
      <feDiffuseLighting in="h" surfaceScale="10" diffuseConstant="1.2" lighting-color="#fff" result="d">
        <feDistantLight azimuth="235" elevation="55"/>
      </feDiffuseLighting>
      <feComposite in="d" in2="SourceAlpha" operator="in" result="dIn"/>
      <feBlend in="SourceGraphic" in2="dIn" mode="multiply" result="lit"/>
      <feSpecularLighting in="h" surfaceScale="10" specularConstant=".9" specularExponent="25" lighting-color="#fff" result="s">
        <feDistantLight azimuth="235" elevation="42"/>
      </feSpecularLighting>
      <feComposite in="s" in2="SourceAlpha" operator="in" result="sIn"/>
      <feComposite in="lit" in2="sIn" operator="arithmetic" k1="0" k2="1" k3="{theme['spec']}" k4="0"/>
    </filter>
    <filter id="soft2"><feGaussianBlur stdDeviation="2"/></filter>
    <linearGradient id="rimGrad" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['rim']}"/><stop offset=".3" stop-color="#fff" stop-opacity="0"/></linearGradient>
    <linearGradient id="stickEdge" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".45"/><stop offset=".5" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".6"/></linearGradient>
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


BLACK = dict(shell=[(0, '#363A3D'), (0.5, '#25282B'), (1, '#16181A')], pad=[(0, '#2C2F33'), (1, '#17191C')],
             pad_gloss=.16, hl=.07, dark=.45, groove='#050607', lip='#B5BBC2', engrave_op=.3, rim=.25, top_light=.08,
             btn=('#34363B', '#0C0D0F'), bumper=('#4A4E54', '#1C1E21'), bumper_face='#0E0F11', sym='#F4A8DA', shadow=.6, spec=.3, palm='#7A7E88', palm_op=.5, pad_edge=.08)
WHITE = dict(shell=[(0, '#FFFFFF'), (0.55, '#EEEEF3'), (1, '#CDCED9')], pad=[(0, '#FFFFFF'), (1, '#E8E9EF')],
             pad_gloss=.5, hl=.45, dark=.3, groove='#8A8FA4', lip='#FFFFFF', engrave_op=.18, rim=.5, top_light=.25,
             btn=('#FFFFFF', '#D5D6E0'), bumper=('#FFFFFF', '#CFD1DB'), bumper_face='#B9BBC7', sym='#D07CCB', shadow=.45, spec=.3, palm='#A3A6BA', palm_op=.55, pad_edge=.8)
SUNSET = [(0, '#7E4FB3'), (0.5, '#DD6A9F'), (1, '#F5A863')]


def _flip(d):
    return re.sub(r'(-?\d+(?:\.\d+)?) (-?\d+(?:\.\d+)?)', lambda m: f'{1024 - float(m.group(1)):.1f} {m.group(2)}', d)


def P(pts):
    """mirror() around x = 512 (icon coordinates)."""
    d = mirror([(cmd, *[(x - 12, y) for x, y in xy]) for cmd, *xy in pts])
    return re.sub(r'(-?\d+(?:\.\d+)?) (-?\d+(?:\.\d+)?)', lambda m: f'{float(m.group(1)) + 12:.1f} {m.group(2)}', d)


# Neon pad, drawn straight in icon coordinates
N_BODY = P([('M', (512, 206)), ('L', (330, 206)), ('C', (312, 206), (300, 218), (282, 220)), ('L', (170, 222)),
            ('C', (134, 224), (116, 244), (106, 272)), ('C', (80, 344), (52, 462), (44, 580)),
            ('C', (38, 684), (44, 768), (62, 816)), ('C', (76, 848), (136, 856), (162, 834)),
            ('C', (194, 802), (226, 694), (262, 648)), ('C', (284, 624), (318, 616), (362, 616)), ('L', (512, 616))])
N_PAD = P([('M', (512, 212)), ('L', (328, 212)), ('C', (314, 212), (306, 222), (308, 236)), ('L', (322, 370)),
           ('C', (325, 390), (338, 402), (358, 402)), ('L', (512, 402))])
N_WING_L = 'M318 214 L334 396 C292 420 258 452 248 520 C238 600 210 720 158 828 L120 900 L-60 900 L-60 140 L318 140 Z'
N_WING_R = _flip(N_WING_L)
N_EDGE_L = 'M334 396 C292 420 258 452 248 520 C238 600 210 720 158 828'
N_EDGE_R = _flip(N_EDGE_L)
N_BUMP_L = 'M138 228 C138 208 150 198 170 196 L278 192 C292 192 300 200 300 212 L300 226 Z'
N_BUMP_R = _flip(N_BUMP_L)


def stops(lst):
    return ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in lst)


def frond(x, y, ang, L, curl, col, op):
    """A palm leaf seen from above: curved rib with long pointed leaflets."""
    a = math.radians(ang); end = (x + math.cos(a) * L, y + math.sin(a) * L)
    nx, ny = -math.sin(a), math.cos(a)
    ctrl = (x + math.cos(a) * L * .5 + nx * L * curl, y + math.sin(a) * L * .5 + ny * L * curl)
    out = []; n = 12
    pts = [bez((x, y), ctrl, end, i / n) for i in range(n + 1)]
    for i in range(1, n):
        t = i / n; p = pts[i]; q = pts[i + 1]
        dx, dy = q[0] - p[0], q[1] - p[1]; m = math.hypot(dx, dy) or 1; ux, uy = dx / m, dy / m
        ll = L * .45 * math.sin(math.pi * min(1, t * 1.05)) ** .5 + 6
        for s in (1, -1):
            an = math.atan2(uy, ux) + s * .55
            tip = (p[0] + math.cos(an) * ll, p[1] + math.sin(an) * ll)
            bw = 10 * (1 - t) + 4
            out.append(f'<path d="M{p[0] - uy * bw * s:.1f} {p[1] + ux * bw * s:.1f} '
                       f'Q{(p[0] + tip[0]) / 2 + uy * 4 * s:.1f} {(p[1] + tip[1]) / 2 - ux * 4 * s:.1f} {tip[0]:.1f} {tip[1]:.1f} '
                       f'L{p[0] + ux * bw * 2.2:.1f} {p[1] + uy * bw * 2.2:.1f}Z"/>')
    out.append(f'<path d="M{x} {y} Q{ctrl[0]:.1f} {ctrl[1]:.1f} {end[0]:.1f} {end[1]:.1f}" fill="none" stroke="{col}" stroke-width="5" stroke-linecap="round"/>')
    return f'<g fill="{col}" opacity="{op}">' + ''.join(out) + '</g>'


FRONDS = ((-30, 300, 28, 300, .18), (-40, 470, 8, 330, .2), (-20, 640, -18, 300, -.18), (30, 840, -48, 260, .15),
          (330, 230, 150, 200, -.2), (150, 210, 70, 210, .25), (260, 600, 115, 230, .2))


def neon_pad(theme):
    T = dict(edge=[(0, '#6FE6FF'), (.4, '#4F86FF'), (.75, '#9A4DFF'), (1, '#C64DFF')],
             core=[(0, '#55C2FF'), (.3, '#3F78FF'), (.65, '#6A45F0'), (1, '#5A2BC8')], core_hi=('#9FE3FF', .55),
             rimglow=('#8A3CFF', .5), frond=None, tint=None, well=[(0, '#1B2A8A'), (.8, '#2440C8'), (1, '#4A7BFF')],
             ring='#8FE6FF', bar='#5FD8FF', light_stick=False, pill='#C9A2FF')
    T.update(theme)

    def glow(d, w, op, clip=''):
        c = f' clip-path="url(#{clip})"' if clip else ''
        return (f'<path d="{d}" fill="none" stroke="url(#neonV)" stroke-width="{w * 4.5}" opacity="{op * .6}" filter="url(#neonBlur)"{c}/>'
                f'<path d="{d}" fill="none" stroke="url(#neonV)" stroke-width="{w}" opacity="{op}" stroke-linecap="round"{c}/>'
                f'<path d="{d}" fill="none" stroke="#fff" stroke-width="{w * .35}" opacity="{op * .55}" stroke-linecap="round"{c}/>')

    def sc(cx, cy, k, body):
        return f'<g transform="translate({cx} {cy}) scale({k}) translate({-cx} {-cy})">{body}</g>'

    def white_stick(cx, cy):
        return (f'<circle cx="{cx}" cy="{cy}" r="56" fill="#000" opacity=".35" filter="url(#soft6)"/>'
                f'<circle cx="{cx}" cy="{cy}" r="50" fill="url(#wStick)"/>'
                f'<circle cx="{cx}" cy="{cy}" r="50" fill="none" stroke="#B9A6DA" stroke-width="2.5"/>'
                f'<circle cx="{cx}" cy="{cy + 1}" r="36" fill="url(#wDish)"/>'
                f'<circle cx="{cx}" cy="{cy + 1}" r="36" fill="none" stroke="#9F8CC4" stroke-opacity=".6" stroke-width="2"/>'
                f'<path d="M{cx - 38} {cy - 18} A42 42 0 0 1 {cx + 10} {cy - 41}" fill="none" stroke="#fff" stroke-width="4" stroke-linecap="round" opacity=".9"/>')
    sym = T['sym']
    dots = ''.join(f'<circle cx="{476 + 12 * i}" cy="{432 + 11 * j}" r="3.6" fill="#0A0820" opacity=".8"/>'
                   for i in range(7) for j in range(2))
    wells = ''.join(f'<circle cx="{x}" cy="500" r="80" fill="url(#well)"/>'
                    f'<circle cx="{x}" cy="500" r="74" fill="none" stroke="{T["ring"]}" stroke-width="3" opacity=".6" filter="url(#soft2)"/>'
                    for x in (350, 674))
    faces = ''.join(sc(x, y, 1.22, face_button(x, y, k, sym))
                    for x, y, k in ((830, 296, 'tri'), (904, 370, 'circle'), (830, 444, 'cross'), (756, 370, 'square')))
    leaves = ''
    if T['frond']:
        col, op = T['frond']
        fl = ''.join(frond(x, y, a, L, c, col, op) for x, y, a, L, c in FRONDS)
        leaves = (f'<g clip-path="url(#wings)">{fl}'
                  f'<g transform="translate(1024 0) scale(-1 1)"><g transform="translate(0 40)">{fl}</g></g></g>')
    tint = ''
    if T['tint']:
        tc, to = T['tint']
        tint = ''.join(f'<radialGradient id="tint{k}" gradientUnits="userSpaceOnUse" cx="{cx}" cy="720" r="430">'
                       f'<stop offset="0" stop-color="{tc}" stop-opacity="{to}"/><stop offset=".55" stop-color="{tc}" stop-opacity="{to * .6}"/>'
                       f'<stop offset="1" stop-color="{tc}" stop-opacity="0"/></radialGradient><path d="{d}" fill="url(#tint{k})"/>'
                       for k, cx, d in (('L', -20, N_WING_L), ('R', 1044, N_WING_R)))
    sticks = (white_stick(350, 500) + white_stick(674, 500)) if T['light_stick'] else \
        (sc(350, 500, 1.18, stick(350, 500)) + sc(674, 500, 1.18, stick(674, 500)))
    return f'''
    <defs>
      <linearGradient id="neonV" gradientUnits="userSpaceOnUse" x1="0" y1="190" x2="0" y2="850">{stops(T['edge'])}</linearGradient>
      <linearGradient id="core" gradientUnits="userSpaceOnUse" x1="0" y1="380" x2="0" y2="840">{stops(T['core'])}</linearGradient>
      <radialGradient id="coreHi" gradientUnits="userSpaceOnUse" cx="512" cy="430" r="230"><stop offset="0" stop-color="{T['core_hi'][0]}" stop-opacity="{T['core_hi'][1]}"/><stop offset="1" stop-color="{T['core_hi'][0]}" stop-opacity="0"/></radialGradient>
      <linearGradient id="wing" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{T['wing'][0]}"/><stop offset="1" stop-color="{T['wing'][1]}"/></linearGradient>
      <linearGradient id="padN" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{T['pad'][0][1]}"/><stop offset="1" stop-color="{T['pad'][1][1]}"/></linearGradient>
      <radialGradient id="well" cx=".45" cy=".4" r=".6">{stops(T['well'])}</radialGradient>
      <radialGradient id="bar" cx=".5" cy=".5" r=".5"><stop offset="0" stop-color="#FFFFFF"/><stop offset=".4" stop-color="{T['bar']}" stop-opacity=".8"/><stop offset="1" stop-color="{T['bar']}" stop-opacity="0"/></radialGradient>
      <radialGradient id="wStick" cx=".4" cy=".3" r=".8"><stop offset="0" stop-color="#FFFFFF"/><stop offset=".7" stop-color="#ECE6F6"/><stop offset="1" stop-color="#C9BCE0"/></radialGradient>
      <radialGradient id="wDish" cx=".55" cy=".7" r=".85"><stop offset="0" stop-color="#FFFFFF"/><stop offset=".7" stop-color="#E6DFF2"/><stop offset="1" stop-color="#C4B6DD"/></radialGradient>
      <clipPath id="body"><path d="{N_BODY}"/></clipPath>
      <clipPath id="wings"><path d="{N_WING_L}"/><path d="{N_WING_R}"/></clipPath>
      <clipPath id="padClip"><path d="{N_PAD}"/></clipPath>
    </defs>
    <ellipse cx="512" cy="720" rx="430" ry="90" fill="{T['rimglow'][0]}" opacity=".22" filter="url(#blur30)"/>
    <path d="{N_BODY}" fill="#000" opacity=".55" transform="translate(0 22)" filter="url(#blur18)"/>
    <path d="{N_BUMP_L}" fill="url(#wing)"/><path d="{N_BUMP_R}" fill="url(#wing)"/>
    {glow(N_BUMP_L, 3.5, .9)}{glow(N_BUMP_R, 3.5, .9)}
    <path d="{N_BODY}" fill="url(#core)"/>
    <path d="{N_BODY}" fill="url(#coreHi)"/>
    <g clip-path="url(#body)">
      <path d="{N_WING_L}" fill="url(#wing)"/><path d="{N_WING_R}" fill="url(#wing)"/>
      {tint}
      {inner(N_BODY, 0, 0, T['rimglow'][0], T['rimglow'][1], 26)}
      {leaves}
      {inner(N_BODY, 0, 10, '#000', .45, 10)}
      {inner(N_BODY, 0, -6, '#fff', .12, 6)}
    </g>
    {glow(N_EDGE_L, 3.5, .9, clip='body')}{glow(N_EDGE_R, 3.5, .9, clip='body')}
    <path d="{N_PAD}" fill="url(#padN)"/>
    <g clip-path="url(#padClip)">{inner(N_PAD, 0, 8, '#000', .35, 8)}</g>
    <g clip-path="url(#padClip)">{palm(470, 396, 168, -16, T['palm'], T['palm_op'])}{palm(552, 396, 142, 14, T['palm'], T['palm_op'])}</g>
    {glow(N_PAD, 3, .85)}
    <ellipse cx="512" cy="404" rx="120" ry="9" fill="url(#bar)"/>
    {dots}
    {wells}
    {sticks}
    <circle cx="512" cy="505" r="19" fill="url(#btn)"/><circle cx="512" cy="505" r="19" fill="none" stroke="{T['ring']}" stroke-width="2.5" opacity=".8" filter="url(#symGlow)"/>
    <rect x="486" y="552" width="52" height="12" rx="6" fill="url(#btn)" stroke="{T['pill']}" stroke-opacity=".7" stroke-width="2"/>
    <rect x="266" y="236" width="18" height="40" rx="9" fill="url(#btn)" stroke="{T['ring']}" stroke-opacity=".6" stroke-width="2"/>
    <rect x="740" y="236" width="18" height="40" rx="9" fill="url(#btn)" stroke="{T['ring']}" stroke-opacity=".6" stroke-width="2"/>
    {sc(196, 370, 1.3, dpad(196, 370, sym))}
    {faces}
    {glow(N_BODY, 4.5, 1)}'''


def sunset_background():
    """Dusk: dark purple sky, orange glow at the horizon, palm silhouettes."""
    sky = [(0, '#1A1238'), (.1, '#3A1A62'), (.2, '#8A3A92'), (.27, '#E0688A'), (.32, '#F59A5E'), (.4, '#7A2A6A'),
           (.55, '#2A1236'), (1, '#0C0712')]
    def tree(x, y, h, lean, op):
        tx, ty = x + lean, y - h
        trunk = (f'<path d="M{x - 16} {y} Q{x + lean * .1 - 10} {y - h * .55} {tx - 6} {ty} L{tx + 6} {ty} '
                 f'Q{x + lean * .1 + 10} {y - h * .55} {x + 16} {y} Z" fill="#0F0819"/>')
        fr = ''.join(frond(tx, ty, a, h * .3, c, '#0F0819', 1)
                     for a, c in ((-170, .25), (-145, .2), (-115, .15), (-65, -.15), (-35, -.2), (-10, -.25), (150, -.3), (30, .3)))
        return f'<g opacity="{op}">{trunk}{fr}</g>'
    trees = ''.join(tree(*a) for a in ((-20, 1060, 860, 70, .95), (1044, 1060, 880, -70, .95)))
    return f'''<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">{stops(sky)}</linearGradient>
    <g id="skyArt"><rect width="1024" height="1024" fill="url(#sky)"/>{trees}</g>'''


def neon_layer():
    """Neon outlines: cyan to violet light along the shell, centre and touchpad."""
    def line(d, w, op, clip=''):
        c = f' clip-path="url(#{clip})"' if clip else ''
        return (f'<path d="{d}" fill="none" stroke="url(#neon)" stroke-width="{w * 4}" opacity="{op * .55}" filter="url(#neonBlur)"{c}/>'
                f'<path d="{d}" fill="none" stroke="url(#neon)" stroke-width="{w}" opacity="{op}"{c}/>'
                f'<path d="{d}" fill="none" stroke="#fff" stroke-width="{w * .35}" opacity="{op * .5}"{c}/>')
    return (line(SILHOUETTE, 5, 1) + line(CHASSIS, 4.5, .95, 'sil') + line(TOUCHPAD, 4, .9, 'sil'))


def background(sky):
    """Night sky: purple to blue, blurred palm leaves and sparkles."""
    rnd = random.Random(3)
    stops = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in sky)
    leaves = ''.join(palm(x, y, h, lean, '#8F6BFF', op) for x, y, h, lean, op in (
        (90, 560, 420, 60, .3), (980, 520, 430, -70, .28), (230, 1120, 360, 30, .22), (820, 1150, 380, -40, .22)))
    dots = ''.join(f'<circle cx="{rnd.uniform(40, 984):.0f}" cy="{rnd.uniform(40, 984):.0f}" r="{rnd.uniform(1.5, 4.5):.1f}" '
                   f'fill="{rnd.choice(["#7FE0FF", "#C78BFF", "#FF8FE6"])}" opacity="{rnd.uniform(.35, .9):.2f}"/>'
                   for _ in range(38))
    return f'''<linearGradient id="sky" x1="0" y1="0" x2="1" y2="1">{stops}</linearGradient>
    <radialGradient id="skyGlow" cx=".72" cy=".2" r=".6"><stop offset="0" stop-color="#3B6BFF" stop-opacity=".45"/><stop offset="1" stop-color="#3B6BFF" stop-opacity="0"/></radialGradient>
    <g id="skyArt"><rect width="1024" height="1024" fill="url(#sky)"/><rect width="1024" height="1024" fill="url(#skyGlow)"/>
      <g filter="url(#leafBlur)">{leaves}</g><g filter="url(#sparkle)">{dots}</g></g>'''


def make_neon(theme, sky):
    sh = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in theme['shell'])
    pad = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in theme['pad'])
    svg = make(SUNSET, theme, ('#FFFFFF', '#FFFFFF'))
    defs_extra = f'''<linearGradient id="neon" gradientUnits="userSpaceOnUse" x1="80" y1="80" x2="920" y2="660">
      <stop offset="0" stop-color="#4FE3FF"/><stop offset=".45" stop-color="#4E8BFF"/><stop offset="1" stop-color="#B24DFF"/></linearGradient>
    <filter id="neonBlur" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="9"/></filter>
    <linearGradient id="neonText" x1="0" y1="0" x2="1" y2="0">{stops(theme.get('text', [(0, '#6FE9FF'), (.5, '#E9DDFF'), (1, '#FF8BEF')]))}</linearGradient>
    <filter id="leafBlur" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="5"/></filter>
    <filter id="sparkle" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="2.5" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
    {sunset_background() if sky == 'sunset' else background(sky)}'''
    svg = svg.replace('  </defs>', '    ' + defs_extra + '\n  </defs>', 1)
    svg = svg.replace('<rect width="1024" height="1024" fill="url(#bg)"/>', '<use href="#skyArt"/>', 1)
    # the controller fills the icon; grips run to the bottom edge
    a = svg.index('  <g transform="translate(92 170) scale(0.84)">'); b = svg.index('  <text')
    svg = svg[:a] + '  <g clip-path="url(#sq)"><g transform="translate(0 0)">' + neon_pad(theme) + '\n  </g></g>\n' + svg[b:]
    # the name in neon, between the grips
    i = svg.index('  <text'); j = svg.index('</text>') + len('</text>\n')
    t = ('x="512" y="{y}" text-anchor="middle" font-family="InterIcon" font-weight="700" '
         'font-size="88" letter-spacing="-2"')
    name = (f'  <text {t.format(y=800)} fill="#B24DFF" opacity=".9" filter="url(#neonBlur)">PulseStream</text>\n'
            f'  <text {t.format(y=800)} fill="none" stroke="url(#neonText)" stroke-width="10" opacity=".55" filter="url(#sparkle)">PulseStream</text>\n'
            f'  <text {t.format(y=800)} fill="url(#neonText)">PulseStream</text>\n'
            f'  <text {t.format(y=800)} fill="none" stroke="#fff" stroke-width="1.5" opacity=".55">PulseStream</text>\n')
    return svg[:i] + name + svg[j:]


NEON = dict(BLACK, shell=[(0, '#241D38'), (0.5, '#16122A'), (1, '#0B0918')], pad=[(0, '#1F1A33'), (1, '#0D0B1A')],
            btn=('#2C2442', '#0E0B1C'), sym='#FF7BEF', palm='url(#neon)', palm_op=.85, engrave_op=.18,
            lip='#9C8CFF', bumper=('#3A3156', '#141024'), bumper_face='#0A0814', hl=.05, wing=('#1A1530', '#07060F'))

NIGHT = [(0, '#6A2BC8'), (.5, '#3A2AAE'), (1, '#22186E')]
DUSK = [(0, '#A0309E'), (.5, '#5E1F96'), (1, '#2C1260')]

PURPLE = dict(edge=[(0, '#D2A8FF'), (.45, '#A35CFF'), (1, '#8A3CF0')], ring='#B57BFF', bar='#D9B8FF', pill='#B57BFF',
              text=[(0, '#F3E8FF'), (.5, '#D3A8FF'), (1, '#A35CFF')])
NOIRE = dict(NEON, **PURPLE, wing=('#17141E', '#0A090E'), core=[(0, '#221C2C'), (.6, '#15121B'), (1, '#0C0A10')],
             core_hi=('#B57BFF', .12), rimglow=('#9A4DFF', .85), frond=('#050407', .95), tint=('#8A3CF0', .9),
             pad=[(0, '#15121B'), (1, '#0A090E')], palm='#A35CFF', palm_op=1, sym='#B66BFF', btn=('#2A2433', '#0B0A10'),
             well=[(0, '#0C0A10'), (.8, '#15121B'), (1, '#3A2258')])
BLANCHE = dict(WHITE, **PURPLE, wing=('#FFFFFF', '#E7E2F1'), core=[(0, '#9A5CEB'), (.45, '#6E30C8'), (1, '#3C1484')],
               core_hi=('#E2C8FF', .4), rimglow=('#8A3CF0', .3), frond=('#5B2696', .88),
               pad=[(0, '#FFFFFF'), (1, '#ECE8F4')], palm='#7A3CC8', palm_op=1, sym='#A27ADB', light_stick=True,
               well=[(0, '#3C1484'), (.8, '#5A24A8'), (1, '#8A4FE0')])

VARIANTS = {
    'icon': make_neon(NOIRE, 'sunset'),      # black controller, purple (default)
    'icon_sunset': make_neon(NEON, NIGHT),   # blue neon
    'icon_dark': make_neon(BLANCHE, 'sunset'),  # white controller, purple
}


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    for name, svg in VARIANTS.items():
        open(ROOT + name + '.svg', 'w').write(svg)
        # full-bleed square (iOS masks the corners itself)
        sq = svg.replace('<rect width="1024" height="1024" rx="230"/>', '<rect width="1024" height="1024"/>')
        open(OUT + name + '_square.svg', 'w').write(sq)
        # Android adaptive background: artwork inside the 66 % safe zone
        head, sep, tail = sq.partition('\n  <g clip-path="url(#sq)"><g transform=')
        tail = tail.replace('</svg>', '</g>\n</svg>')
        ad = head + '\n  <g transform="translate(512 512) scale(0.7) translate(-512 -512)">' + sep + tail
        open(OUT + name + '_adaptive.svg', 'w').write(ad)
