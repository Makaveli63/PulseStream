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
SILHOUETTE = 'M247.0 81.5 C239.6 81.7 231.2 83.2 223.9 85.2 C216.5 87.1 209.2 90.2 202.9 93.4 C196.6 96.6 191.2 100.3 186.2 104.3 C181.2 108.3 177.0 112.5 172.8 117.3 C168.6 122.0 164.7 127.2 160.9 132.7 C157.1 138.3 153.5 144.4 150.2 150.6 C146.9 156.8 144.0 163.4 141.2 169.9 C138.4 176.3 136.1 182.9 133.6 189.4 C131.1 195.9 128.7 202.3 126.2 208.9 C123.7 215.4 121.1 221.9 118.7 228.6 C116.2 235.3 113.7 242.0 111.5 248.8 C109.3 255.7 107.4 262.6 105.5 269.5 C103.6 276.4 101.9 283.3 100.2 290.3 C98.4 297.2 96.7 304.1 94.9 311.1 C93.2 318.2 91.4 325.2 89.8 332.3 C88.2 339.4 86.7 346.6 85.3 353.9 C84.0 361.1 82.9 368.5 81.7 375.8 C80.6 383.1 79.5 390.5 78.5 397.9 C77.5 405.3 76.3 412.6 75.5 420.1 C74.6 427.6 73.7 435.1 73.2 442.8 C72.7 450.5 72.4 458.4 72.3 466.2 C72.2 474.1 72.3 482.2 72.4 490.1 C72.6 498.0 72.8 505.9 73.3 513.5 C73.7 521.1 74.1 528.6 74.9 536.0 C75.7 543.4 76.7 550.6 78.1 557.9 C79.5 565.2 81.2 572.7 83.1 579.8 C85.1 587.0 87.3 594.3 89.9 600.7 C92.6 607.0 95.4 613.1 99.2 618.1 C103.0 623.1 107.3 627.2 112.7 630.8 C118.1 634.3 124.6 637.0 131.5 639.4 C138.4 641.9 146.6 644.0 154.1 645.4 C161.5 646.7 169.6 648.0 176.2 647.6 C182.8 647.3 188.9 646.1 193.9 643.2 C198.9 640.2 202.6 635.5 206.1 630.1 C209.6 624.6 212.1 617.3 214.8 610.6 C217.5 603.8 219.9 596.3 222.5 589.5 C225.1 582.7 227.8 576.3 230.4 569.9 C233.0 563.5 235.7 557.6 238.3 551.2 C240.8 544.8 243.3 538.3 245.7 531.7 C248.2 525.0 250.4 518.0 253.0 511.4 C255.6 504.8 258.2 498.1 261.4 492.1 C264.6 486.1 268.1 480.4 272.3 475.4 C276.5 470.3 281.3 465.7 286.8 461.9 C292.2 458.2 298.4 454.9 305.0 452.7 C311.5 450.5 318.7 449.3 325.9 448.9 C333.1 448.4 340.6 449.3 348.1 449.9 C355.6 450.6 363.2 452.1 370.8 452.8 C378.4 453.4 386.1 453.9 393.8 453.8 C401.6 453.8 409.5 453.0 417.5 452.5 C425.5 452.1 433.7 451.4 441.7 451.4 C449.8 451.3 458.0 451.7 466.0 452.0 C474.0 452.3 481.9 453.1 489.8 453.3 C497.8 453.5 505.5 453.4 513.5 453.2 C521.4 452.9 529.3 452.1 537.4 451.8 C545.4 451.5 553.6 451.3 561.7 451.4 C569.7 451.6 577.9 452.4 585.8 452.8 C593.8 453.2 601.6 453.9 609.4 453.8 C617.1 453.8 624.7 453.1 632.3 452.4 C639.9 451.7 647.5 450.1 655.0 449.5 C662.4 449.0 670.0 448.4 677.1 449.1 C684.3 449.8 691.4 451.4 697.7 453.8 C704.1 456.2 710.1 459.8 715.4 463.8 C720.6 467.8 725.2 472.6 729.2 477.7 C733.3 482.9 736.5 488.8 739.6 494.9 C742.7 501.0 745.2 507.9 747.8 514.5 C750.4 521.2 752.6 528.2 755.1 534.8 C757.6 541.4 760.0 547.7 762.6 554.1 C765.1 560.4 767.8 566.3 770.5 572.8 C773.1 579.2 775.7 585.9 778.3 592.7 C780.9 599.6 783.2 607.2 786.0 613.9 C788.8 620.5 791.4 627.6 795.1 632.6 C798.8 637.7 802.8 641.9 808.1 644.4 C813.3 646.9 819.8 647.6 826.6 647.6 C833.4 647.6 841.6 646.2 849.1 644.6 C856.6 643.1 864.7 640.9 871.4 638.3 C878.1 635.8 884.3 633.0 889.5 629.2 C894.6 625.4 898.6 621.0 902.1 615.7 C905.7 610.5 908.3 604.1 910.9 597.6 C913.4 591.0 915.5 583.6 917.3 576.4 C919.2 569.2 920.8 561.8 922.1 554.5 C923.4 547.2 924.3 539.9 925.0 532.5 C925.8 525.1 926.2 517.6 926.5 509.9 C926.9 502.3 927.1 494.3 927.3 486.4 C927.4 478.5 927.5 470.4 927.3 462.5 C927.1 454.7 926.7 446.8 926.1 439.2 C925.5 431.5 924.6 424.1 923.7 416.6 C922.8 409.2 921.7 401.8 920.6 394.4 C919.6 387.1 918.5 379.7 917.4 372.3 C916.2 365.0 915.1 357.7 913.7 350.5 C912.3 343.2 910.7 336.1 909.1 329.0 C907.4 321.9 905.6 314.9 903.9 307.9 C902.1 300.9 900.4 294.0 898.6 287.0 C896.9 280.1 895.2 273.1 893.3 266.2 C891.3 259.3 889.3 252.4 887.1 245.6 C884.8 238.8 882.3 232.1 879.8 225.5 C877.4 218.8 874.8 212.3 872.3 205.8 C869.8 199.3 867.5 192.8 865.0 186.3 C862.4 179.8 860.0 173.2 857.1 166.8 C854.3 160.4 851.2 153.8 847.8 147.7 C844.4 141.6 840.7 135.7 836.9 130.2 C833.0 124.8 829.1 119.8 824.8 115.1 C820.5 110.5 816.3 106.3 811.1 102.5 C805.9 98.6 800.2 94.9 793.8 91.9 C787.3 88.8 779.7 85.9 772.2 84.2 C764.7 82.5 756.4 81.4 749.0 81.5 C741.7 81.6 734.5 83.1 728.1 85.0 C721.6 86.8 716.2 90.1 710.4 92.5 C704.6 94.8 699.4 97.7 693.2 99.1 C687.0 100.5 680.4 101.0 673.3 100.8 C666.2 100.5 658.2 98.8 650.4 97.6 C642.7 96.3 634.6 94.3 626.9 93.2 C619.2 92.1 611.7 91.3 604.1 91.0 C596.5 90.6 589.1 91.0 581.4 91.1 C573.7 91.1 565.7 91.4 557.8 91.3 C549.8 91.1 541.6 90.5 533.6 90.1 C525.6 89.7 517.6 89.0 509.7 88.8 C501.8 88.6 494.1 88.7 486.2 89.0 C478.3 89.2 470.3 90.0 462.3 90.4 C454.3 90.8 446.0 91.2 438.1 91.3 C430.2 91.4 422.3 91.0 414.6 91.0 C407.0 90.9 399.6 90.6 392.0 91.1 C384.4 91.5 376.8 92.5 369.1 93.7 C361.3 94.9 353.2 97.1 345.5 98.3 C337.8 99.5 330.0 100.9 323.0 100.9 C316.1 101.0 309.7 100.0 303.7 98.4 C297.6 96.7 292.5 93.6 286.7 91.2 C280.8 88.8 275.1 85.6 268.5 84.0 C261.9 82.4 254.5 81.3 247.0 81.5 Z'
CHASSIS = 'M337.4 270.3 C332.7 273.2 328.5 277.4 324.5 281.5 C320.5 285.5 317.0 290.2 313.5 294.5 C310.1 298.8 306.9 303.0 303.7 307.2 C300.5 311.3 297.4 315.2 294.4 319.4 C291.4 323.7 288.5 328.0 285.7 332.6 C282.9 337.2 280.3 342.2 277.7 347.1 C275.0 352.1 272.4 357.3 269.7 362.2 C267.0 367.2 264.2 372.1 261.4 376.8 C258.6 381.5 255.6 386.0 252.8 390.6 C250.1 395.2 247.3 399.7 244.7 404.5 C242.0 409.3 239.6 414.3 237.0 419.4 C234.5 424.5 232.0 429.9 229.5 435.2 C226.9 440.5 224.2 445.9 221.6 451.2 C219.0 456.4 216.3 461.5 213.9 466.6 C211.4 471.8 209.1 476.8 207.0 482.0 C204.9 487.2 203.1 492.4 201.2 497.8 C199.3 503.1 197.6 508.7 195.6 514.1 C193.5 519.6 191.3 525.1 189.0 530.5 C186.8 535.8 184.2 541.1 182.1 546.4 C180.0 551.7 178.0 556.9 176.5 562.3 C175.0 567.7 174.1 573.3 173.1 578.8 C172.0 584.4 171.5 590.3 169.9 595.7 C168.3 601.2 166.4 606.7 163.5 611.6 C160.6 616.4 156.4 620.9 152.5 624.8 C148.6 628.7 143.4 632.0 140.3 635.3 C137.2 638.5 134.2 641.3 133.9 644.3 C133.7 647.2 135.4 650.3 138.9 653.1 C142.4 655.9 148.8 659.0 155.0 661.0 C161.1 663.0 169.4 664.9 176.0 665.3 C182.6 665.7 189.5 665.1 194.8 663.3 C200.0 661.5 204.1 658.2 207.7 654.4 C211.2 650.7 213.4 645.7 215.9 640.8 C218.4 635.9 220.3 630.5 222.6 625.2 C224.9 620.0 227.3 614.7 229.6 609.4 C232.0 604.1 234.5 598.9 236.8 593.5 C239.1 588.1 241.2 582.7 243.2 577.2 C245.2 571.8 246.9 566.2 248.9 560.9 C250.9 555.6 252.9 550.3 255.2 545.2 C257.6 540.1 260.2 535.3 262.9 530.3 C265.6 525.4 268.6 520.5 271.5 515.4 C274.4 510.4 277.4 505.0 280.4 499.9 C283.4 494.8 286.3 489.3 289.7 484.6 C293.0 480.0 296.4 475.4 300.6 471.9 C304.7 468.5 309.3 465.8 314.5 464.0 C319.7 462.2 325.5 461.5 331.5 461.2 C337.5 460.8 344.0 461.5 350.3 461.9 C356.6 462.3 363.1 463.1 369.4 463.6 C375.6 464.1 381.7 464.6 387.8 465.0 C393.9 465.3 399.8 465.5 405.8 465.7 C411.9 465.8 417.9 465.9 424.1 466.1 C430.2 466.2 436.5 466.3 442.7 466.4 C449.0 466.5 455.3 466.5 461.6 466.5 C467.8 466.5 474.0 466.5 480.1 466.5 C486.2 466.4 492.2 466.4 498.3 466.4 C504.3 466.4 510.3 466.4 516.4 466.5 C522.5 466.5 528.7 466.5 534.9 466.5 C541.1 466.5 547.4 466.5 553.7 466.4 C559.9 466.3 566.2 466.2 572.4 466.1 C578.6 466.0 584.6 465.9 590.7 465.7 C596.7 465.5 602.6 465.4 608.7 465.1 C614.8 464.7 620.8 464.3 627.1 463.8 C633.3 463.3 639.7 462.5 646.0 462.0 C652.4 461.6 658.9 460.9 665.0 461.1 C671.0 461.4 677.0 461.8 682.3 463.4 C687.5 465.1 692.3 467.5 696.5 470.8 C700.8 474.1 704.3 478.5 707.7 483.1 C711.2 487.6 714.0 493.1 717.1 498.2 C720.1 503.3 723.0 508.7 726.0 513.8 C728.9 518.9 731.9 523.8 734.7 528.8 C737.4 533.7 740.1 538.5 742.5 543.6 C744.8 548.7 746.9 553.9 748.9 559.2 C750.9 564.5 752.6 570.0 754.7 575.4 C756.7 580.9 758.7 586.4 760.9 591.8 C763.1 597.1 765.6 602.4 768.0 607.7 C770.4 613.0 772.8 618.3 775.1 623.5 C777.5 628.8 779.4 634.2 781.8 639.2 C784.3 644.1 786.4 649.2 789.7 653.2 C793.1 657.1 796.9 660.6 802.0 662.6 C807.1 664.7 813.7 665.6 820.2 665.4 C826.8 665.3 835.0 663.6 841.3 661.7 C847.6 659.8 854.4 656.8 858.2 654.0 C862.1 651.3 864.4 648.2 864.6 645.2 C864.7 642.3 862.1 639.5 859.2 636.3 C856.4 633.1 851.2 629.9 847.3 626.1 C843.4 622.2 839.0 617.9 835.9 613.1 C832.9 608.4 830.7 602.9 829.0 597.5 C827.3 592.1 826.8 586.2 825.7 580.7 C824.6 575.1 823.9 569.5 822.4 564.1 C821.0 558.6 819.1 553.4 817.1 548.1 C815.0 542.8 812.4 537.6 810.2 532.2 C807.9 526.8 805.6 521.4 803.5 515.9 C801.5 510.5 799.7 504.9 797.8 499.5 C795.9 494.2 794.2 488.9 792.1 483.7 C790.0 478.5 787.8 473.4 785.4 468.3 C783.0 463.2 780.3 458.1 777.7 452.9 C775.1 447.6 772.4 442.3 769.8 437.0 C767.2 431.7 764.8 426.2 762.2 421.1 C759.7 415.9 757.3 410.9 754.6 406.1 C752.0 401.2 749.3 396.7 746.5 392.1 C743.7 387.5 740.8 383.0 738.0 378.3 C735.2 373.6 732.3 368.8 729.6 363.9 C726.9 358.9 724.3 353.7 721.6 348.7 C719.0 343.8 716.4 338.7 713.6 334.1 C710.9 329.4 708.0 325.1 705.0 320.8 C702.1 316.5 699.0 312.6 695.8 308.5 C692.6 304.3 689.4 300.2 686.0 295.9 C682.6 291.7 679.1 287.0 675.2 282.9 C671.3 278.8 667.2 274.4 662.5 271.3 C657.9 268.3 652.7 265.7 647.4 264.6 C642.2 263.5 636.3 263.7 630.9 264.6 C625.4 265.6 619.8 268.1 614.6 270.2 C609.4 272.3 604.6 275.3 599.8 277.2 C594.9 279.1 590.5 280.9 585.5 281.7 C580.6 282.6 575.7 282.6 570.2 282.4 C564.8 282.3 558.9 281.3 553.0 280.7 C547.1 280.1 540.7 279.3 534.7 278.8 C528.7 278.3 522.6 278.0 516.9 277.8 C511.1 277.5 505.7 277.5 500.1 277.5 C494.5 277.5 489.2 277.5 483.4 277.7 C477.7 277.9 471.7 278.2 465.7 278.6 C459.7 279.1 453.4 279.9 447.4 280.5 C441.5 281.1 435.5 282.1 430.0 282.3 C424.5 282.6 419.4 282.7 414.5 282.0 C409.5 281.2 405.1 279.7 400.2 277.8 C395.4 276.0 390.6 273.1 385.5 270.9 C380.4 268.8 374.8 266.1 369.4 265.0 C363.9 263.9 358.1 263.4 352.8 264.2 C347.4 265.1 342.1 267.4 337.4 270.3 Z'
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
    <g fill="none" stroke="{sym_col}" stroke-width="3.6" stroke-linecap="round" stroke-linejoin="round">{shapes[symbol]}</g>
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
             btn=('#34363B', '#0C0D0F'), sym='#F4A8DA', shadow=.6, spec=.3, palm='#7A7E88', palm_op=.5, pad_edge=.08)
WHITE = dict(shell=[(0, '#FFFFFF'), (0.55, '#EEEEF3'), (1, '#CDCED9')], pad=[(0, '#FFFFFF'), (1, '#E8E9EF')],
             pad_gloss=.5, hl=.45, dark=.3, groove='#8A8FA4', lip='#FFFFFF', engrave_op=.18, rim=.5, top_light=.25,
             btn=('#FFFFFF', '#D5D6E0'), sym='#D07CCB', shadow=.45, spec=.3, palm='#A3A6BA', palm_op=.55, pad_edge=.8)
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
