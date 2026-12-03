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


# Outlines drawn over a front photo of the controller (tool/icons/trace.py
# gives the raw traced outline used as a guide).
SILHOUETTE = mirror([
    ('M', (500, 90)),
    ('C', (420, 90), (350, 92), (302, 100)),
    ('C', (272, 82), (214, 78), (184, 100)),
    ('C', (148, 124), (128, 172), (112, 232)),
    ('C', (94, 302), (74, 400), (72, 500)),
    ('C', (70, 584), (88, 642), (140, 652)),
    ('C', (172, 658), (194, 648), (208, 628)),
    ('C', (234, 588), (256, 512), (282, 472)),
    ('C', (298, 450), (320, 446), (346, 448)),
    ('L', (500, 452)),
])
CHASSIS = mirror([
    ('M', (500, 258)),
    ('L', (366, 258)),
    ('C', (334, 258), (314, 276), (300, 300)),
    ('C', (272, 346), (236, 430), (206, 516)),
    ('C', (184, 580), (162, 640), (146, 720)),
    ('L', (500, 720)),
])
TOUCHPAD = mirror([
    ('M', (500, 97)),
    ('C', (440, 97), (390, 98), (346, 102)),
    ('C', (336, 103), (332, 110), (333, 120)),
    ('L', (347, 244)),
    ('C', (349, 258), (358, 266), (374, 266)),
    ('C', (420, 268), (464, 269), (500, 269)),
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


def frond(x, y, ang, length, col, op):
    """A palm frond: a curved rib with filled, tapered leaflets."""
    out, pts, n = [], [], 16
    a = math.radians(ang)
    for i in range(n + 1):
        t = i / n
        b = a + 0.5 * t * t
        pts.append((x + math.cos(b) * length * t, y + math.sin(b) * length * t, b))
    out.append('<path d="M' + ' L'.join(f'{p[0]:.1f} {p[1]:.1f}' for p in pts) +
               f'" stroke="{col}" stroke-width="4" fill="none" stroke-linecap="round"/>')
    for i, (px, py, pa) in enumerate(pts[1:-1], 1):
        t = i / n
        L = length * 0.42 * math.sin(math.pi * min(1, 0.15 + t)) + 14
        for sgn in (1, -1):
            la = pa + sgn * (0.62 + 0.2 * t)
            ex, ey = px + math.cos(la) * L, py + math.sin(la) * L
            mx, my = px + math.cos(la - sgn * 0.12) * L * 0.5, py + math.sin(la - sgn * 0.12) * L * 0.5
            nx, ny = -math.sin(la) * 4, math.cos(la) * 4
            out.append(f'<path d="M{px:.1f} {py:.1f} Q{mx + nx:.1f} {my + ny:.1f} {ex:.1f} {ey:.1f} '
                       f'Q{mx - nx:.1f} {my - ny:.1f} {px:.1f} {py:.1f} Z"/>')
    return f'<g fill="{col}" fill-opacity="1" opacity="{op}">' + ''.join(out) + '</g>'


def engraving(dark, light, op):
    """Palm fronds etched into the shell: a light, matte pattern."""
    fr = [(60, 140, 40, 300), (120, 640, -70, 330), (940, 140, 140, 300), (880, 640, 250, 330)]
    g1 = ''.join(frond(x, y, a, l, dark, op) for x, y, a, l in fr)
    g2 = ''.join(frond(x, y - 2, a, l, light, op * 0.5) for x, y, a, l in fr)
    return f'<g>{g2}</g><g>{g1}</g>'


def face_button(cx, cy, symbol, sym_col):
    shapes = {
        'tri': f'<path d="M{cx} {cy - 15} L{cx + 15} {cy + 11} L{cx - 15} {cy + 11} Z"/>',
        'circle': f'<circle cx="{cx}" cy="{cy}" r="14"/>',
        'cross': f'<path d="M{cx - 12} {cy - 12} L{cx + 12} {cy + 12} M{cx + 12} {cy - 12} L{cx - 12} {cy + 12}"/>',
        'square': f'<rect x="{cx - 13}" y="{cy - 13}" width="26" height="26" rx="3"/>',
    }
    return f'''
    <circle cx="{cx}" cy="{cy}" r="31" fill="#000" opacity=".55" filter="url(#soft2)"/>
    <circle cx="{cx + 3}" cy="{cy + 7}" r="27" fill="#000" opacity=".6" filter="url(#soft4)"/>
    <circle cx="{cx}" cy="{cy}" r="27" fill="url(#btn)"/>
    <circle cx="{cx}" cy="{cy}" r="27" fill="url(#btnHi)"/>
    <circle cx="{cx}" cy="{cy}" r="26" fill="none" stroke="url(#stickEdge)" stroke-width="1.5"/>
    <ellipse cx="{cx - 9}" cy="{cy - 15}" rx="10" ry="5" fill="#fff" opacity=".35" transform="rotate(-25 {cx - 9} {cy - 15})"/>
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
    <circle cx="{cx}" cy="{cy}" r="62" fill="#000" opacity=".8"/>
    <circle cx="{cx + 5}" cy="{cy + 12}" r="52" fill="#000" opacity=".75" filter="url(#soft6)"/>
    <circle cx="{cx}" cy="{cy}" r="48" fill="url(#stickRim)"/>
    <circle cx="{cx}" cy="{cy}" r="48" fill="none" stroke="url(#stickEdge)" stroke-width="2.5"/>
    <circle cx="{cx}" cy="{cy + 1}" r="36" fill="url(#stickDish)"/>
    <circle cx="{cx}" cy="{cy + 1}" r="36" fill="none" stroke="#000" stroke-opacity=".6" stroke-width="2"/>
    <path d="M{cx - 30} {cy + 16} A33 33 0 0 0 {cx + 30} {cy + 16}" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="3" stroke-linecap="round"/>
    <path d="M{cx - 38} {cy - 18} A42 42 0 0 1 {cx + 10} {cy - 41}" fill="none" stroke="#fff" stroke-opacity=".35" stroke-width="4" stroke-linecap="round" filter="url(#soft2)"/>'''


def controller(theme):
    t = theme
    return f'''
  <!-- shadow on the ground -->
  <ellipse cx="500" cy="700" rx="380" ry="38" fill="#000" opacity="{t['shadow']}" filter="url(#ground)"/>
  <!-- shoulder buttons -->
  <g filter="url(#volS)">
    <path d="M190 110 C198 84 226 70 256 70 C280 70 292 80 294 100 L294 112 Z" fill="url(#shellGrad)"/>
    <path d="M810 110 C802 84 774 70 744 70 C720 70 708 80 706 100 L706 112 Z" fill="url(#shellGrad)"/>
  </g>
  <!-- body: one rounded volume lit from the top left -->
  <g filter="url(#vol)">
    <path d="{SILHOUETTE}" fill="url(#shellGrad)"/>
    <g clip-path="url(#sil)">
      {engraving(t['groove'], t['lip'], t['engrave_op'])}
      <!-- seam: the iridescent centre sits slightly lower than the shell -->
      <path d="{CHASSIS}" fill="#000" opacity=".55" transform="translate(-3 -5)" filter="url(#soft4)"/>
      <path d="{CHASSIS}" fill="url(#chassis)"/>
      <path d="{CHASSIS}" fill="url(#chassisSheen)"/>
      <path d="{CHASSIS}" fill="none" stroke="#fff" stroke-opacity=".35" stroke-width="2" transform="translate(1 1.5)"/>
    </g>
  </g>
  <g clip-path="url(#sil)">
    <!-- grips turn away from the light -->
    <path d="{SILHOUETTE}" fill="url(#shade)"/>
    <!-- volume: light on the top-left curve, shade on the bottom-right -->
    {inner(SILHOUETTE, 26, 34, '#fff', t['hl'] * 0.9, 'blur30')}
    {inner(SILHOUETTE, -34, -46, '#000', t['dark'], 'blur30')}
    <!-- studio reflections on the curved shell -->
    <ellipse cx="250" cy="190" rx="170" ry="62" fill="#fff" opacity="{t['hl']}" transform="rotate(-18 250 190)" filter="url(#blur30)"/>
    <ellipse cx="780" cy="185" rx="120" ry="44" fill="#fff" opacity="{t['hl'] * 0.6}" transform="rotate(16 780 185)" filter="url(#blur30)"/>
    <ellipse cx="130" cy="460" rx="22" ry="120" fill="#fff" opacity="{t['hl'] * 0.7}" transform="rotate(8 130 460)" filter="url(#blur30)"/>
    <!-- reflection across the iridescent centre -->
    <g clip-path="url(#chs)">
      <ellipse cx="470" cy="292" rx="170" ry="16" fill="#fff" opacity=".45" filter="url(#soft6)"/>
      {inner(CHASSIS, -18, -26, '#000', .45, 'blur18')}
      {inner(CHASSIS, 12, 16, '#fff', .35, 'blur18')}
    </g>
    <!-- edge darkening (ambient occlusion along the rim) -->
    <path d="{SILHOUETTE}" fill="none" stroke="#000" stroke-opacity=".45" stroke-width="22" filter="url(#soft6)"/>
  </g>
  <!-- rim highlight on the upper edge -->
  <path d="{SILHOUETTE}" fill="none" stroke="url(#rimGrad)" stroke-width="2.5"/>
  <!-- touchpad -->
  <path d="{TOUCHPAD}" fill="#000" opacity=".5" transform="translate(0 6)" filter="url(#soft6)"/>
  <g filter="url(#volS)"><path d="{TOUCHPAD}" fill="url(#padGrad)"/></g>
  <path d="{TOUCHPAD}" fill="url(#padGloss)"/>
  <path d="{TOUCHPAD}" fill="none" stroke="#fff" stroke-opacity="{t['pad_edge']}" stroke-width="2"/>
  <clipPath id="padClip"><path d="{TOUCHPAD}"/></clipPath>
  <g clip-path="url(#padClip)">
    {palm(468, 274, 152, -16, t['palm'], t['palm_op'])}{palm(540, 274, 128, 14, t['palm'], t['palm_op'])}
  </g>
  <!-- light bars -->
  <path d="M336 112 L349 248" stroke="#4F7BFF" stroke-width="9" stroke-linecap="round" filter="url(#lightGlow)"/>
  <path d="M664 112 L651 248" stroke="#4F7BFF" stroke-width="9" stroke-linecap="round" filter="url(#lightGlow)"/>
  <path d="M336 112 L349 248 M664 112 L651 248" stroke="#BFD4FF" stroke-width="3" stroke-linecap="round"/>
  <!-- speaker -->
  <g fill="#000" opacity=".55">{''.join(f'<circle cx="{458 + 14 * i}" cy="{290 + 11 * j}" r="3.2"/>' for i in range(7) for j in range(2))}</g>
  {stick(353, 364)}{stick(647, 364)}
  <!-- centre button and mic -->
  <circle cx="502" cy="369" r="17" fill="#000" opacity=".6" filter="url(#soft4)"/><circle cx="500" cy="364" r="16" fill="url(#btn)"/><circle cx="500" cy="364" r="16" fill="url(#btnHi)"/>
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
    <linearGradient id="padGloss" x1="0" y1="0" x2="0.6" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="{theme['pad_gloss']}"/><stop offset=".45" stop-color="#fff" stop-opacity="0"/></linearGradient>
    <linearGradient id="chassis" x1="0" y1="0" x2="0.35" y2="1">
      <stop offset="0" stop-color="#63C6FF"/><stop offset="0.2" stop-color="#3F84FF"/><stop offset="0.5" stop-color="#4A4BE0"/><stop offset="0.8" stop-color="#7A3FD2"/><stop offset="1" stop-color="#9A44C8"/>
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


BLACK = dict(shell=[(0, '#3A3A42'), (0.5, '#2A2A31'), (1, '#1A1A1F')], pad=[(0, '#1E1E24'), (1, '#0C0C0F')],
             pad_gloss=.2, hl=.22, dark=.7, groove='#000000', lip='#FFFFFF', engrave_op=.1, rim=.3, top_light=.1,
             btn=('#26262D', '#09090C'), sym='#F0B0EE', shadow=.6, spec=.32, palm='#6A6A7A', palm_op=.45, pad_edge=.10)
WHITE = dict(shell=[(0, '#FFFFFF'), (0.55, '#ECECF2'), (1, '#C9CAD6')], pad=[(0, '#FFFFFF'), (1, '#E6E7EE')],
             pad_gloss=.5, hl=.5, dark=.32, groove='#6A6F86', lip='#FFFFFF', engrave_op=.12, rim=.5, top_light=.25,
             btn=('#FFFFFF', '#D5D6E0'), sym='#C77AD8', shadow=.45, spec=.3, palm='#9EA1B6', palm_op=.55, pad_edge=.8)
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
