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
SILHOUETTE = 'M247.0 81.5 C239.6 81.7 231.2 83.2 223.9 85.2 C216.5 87.1 209.2 90.2 202.9 93.4 C196.6 96.6 191.2 100.3 186.2 104.3 C181.2 108.3 177.0 112.5 172.8 117.3 C168.6 122.0 164.7 127.2 160.9 132.7 C157.1 138.3 153.5 144.4 150.2 150.6 C146.9 156.8 144.0 163.4 141.2 169.9 C138.4 176.3 136.1 182.9 133.6 189.4 C131.1 195.9 128.7 202.3 126.2 208.9 C123.7 215.4 121.1 221.9 118.7 228.6 C116.2 235.3 113.7 242.0 111.5 248.8 C109.3 255.7 107.4 262.6 105.5 269.5 C103.6 276.4 101.9 283.3 100.2 290.3 C98.4 297.2 96.7 304.1 94.9 311.1 C93.2 318.2 91.4 325.2 89.8 332.3 C88.2 339.4 86.7 346.6 85.3 353.9 C84.0 361.1 82.9 368.5 81.7 375.8 C80.6 383.1 79.5 390.5 78.5 397.9 C77.5 405.3 76.3 412.6 75.5 420.1 C74.6 427.6 73.7 435.1 73.3 444.0 C73.2 454.9 73.3 466.1 73.6 477.2 C73.9 488.4 74.4 499.9 74.9 511.1 C75.5 522.4 76.1 533.6 76.9 544.4 C77.7 555.2 78.4 565.8 79.6 576.3 C80.7 586.8 82.0 597.1 83.6 607.4 C85.3 617.8 87.2 628.4 89.2 638.5 C91.4 648.7 93.7 659.1 96.3 668.2 C99.0 677.1 101.8 685.8 105.4 692.9 C109.0 700.0 112.9 705.8 117.9 710.9 C122.8 715.9 128.6 719.7 134.7 723.1 C140.9 726.7 148.2 729.7 154.8 731.7 C161.3 733.5 168.5 735.4 174.3 734.8 C180.1 734.4 185.5 732.7 190.0 728.5 C194.4 724.3 197.8 717.6 201.1 709.9 C204.4 702.1 206.8 691.8 209.5 682.3 C212.1 672.6 214.6 661.9 217.2 652.3 C219.8 642.6 222.5 633.5 225.2 624.5 C227.8 615.4 230.6 607.0 233.3 597.9 C236.0 588.8 238.6 579.6 241.2 570.2 C243.9 560.7 246.4 550.8 249.2 541.4 C252.1 532.0 254.9 522.5 258.4 514.0 C261.8 505.5 265.6 497.4 270.0 490.3 C274.5 483.0 279.5 476.5 285.2 471.1 C290.8 465.8 297.2 461.2 303.9 458.0 C310.6 454.9 317.9 453.2 325.1 452.6 C332.3 451.9 339.6 453.2 347.0 454.1 C354.4 455.1 361.8 457.2 369.3 458.2 C376.7 459.0 384.3 459.7 392.0 459.6 C399.7 459.6 407.6 458.5 415.7 457.8 C423.7 457.2 431.9 456.2 439.9 456.2 C447.9 456.0 456.0 456.6 463.9 457.0 C471.8 457.5 479.5 458.6 487.3 458.9 C495.2 459.2 508.1 459.0 516.0 458.7 C523.7 458.3 531.4 457.2 539.4 456.8 C547.3 456.3 555.4 456.0 563.5 456.2 C571.5 456.5 579.8 457.6 587.7 458.2 C595.7 458.7 603.5 459.7 611.2 459.6 C618.9 459.6 626.3 458.6 633.8 457.6 C641.2 456.6 648.6 454.3 656.0 453.5 C663.3 452.8 670.8 451.9 677.9 452.9 C685.2 453.9 692.4 456.2 698.8 459.6 C705.4 463.0 711.6 468.1 717.1 473.8 C722.5 479.5 727.3 486.3 731.6 493.5 C735.9 500.9 739.4 509.3 742.7 518.0 C746.1 526.6 748.9 536.4 751.7 545.8 C754.6 555.3 757.0 565.2 759.7 574.6 C762.4 584.0 764.9 592.9 767.6 602.0 C770.3 611.0 773.0 619.3 775.8 628.6 C778.4 637.7 781.1 647.2 783.7 656.8 C786.3 666.6 788.6 677.4 791.4 686.9 C794.1 696.3 796.6 706.4 800.0 713.5 C803.5 720.7 807.1 726.7 811.8 730.2 C816.5 733.8 822.2 734.8 828.2 734.8 C834.2 734.8 841.4 732.8 848.0 730.5 C854.7 728.4 861.9 725.3 867.8 721.6 C873.8 718.0 879.4 714.1 884.1 708.7 C888.8 703.3 892.5 697.0 895.9 689.5 C899.3 682.1 901.9 673.0 904.5 663.8 C907.1 654.4 909.3 643.9 911.3 633.7 C913.4 623.5 915.2 613.0 916.7 602.6 C918.3 592.2 919.5 581.9 920.5 571.4 C921.6 560.8 922.4 550.2 923.0 539.3 C923.8 528.5 924.4 517.1 925.0 505.9 C925.5 494.7 926.0 483.2 926.2 471.9 C926.4 460.9 926.4 449.7 926.1 439.2 C925.5 431.5 924.6 424.1 923.7 416.6 C922.8 409.2 921.7 401.8 920.6 394.4 C919.6 387.1 918.5 379.7 917.4 372.3 C916.2 365.0 915.1 357.7 913.7 350.5 C912.3 343.2 910.7 336.1 909.1 329.0 C907.4 321.9 905.6 314.9 903.9 307.9 C902.1 300.9 900.4 294.0 898.6 287.0 C896.9 280.1 895.2 273.1 893.3 266.2 C891.3 259.3 889.3 252.4 887.1 245.6 C884.8 238.8 882.3 232.1 879.8 225.5 C877.4 218.8 874.8 212.3 872.3 205.8 C869.8 199.3 867.5 192.8 865.0 186.3 C862.4 179.8 860.0 173.2 857.1 166.8 C854.3 160.4 851.2 153.8 847.8 147.7 C844.4 141.6 840.7 135.7 836.9 130.2 C833.0 124.8 829.1 119.8 824.8 115.1 C820.5 110.5 816.3 106.3 811.1 102.5 C805.9 98.6 800.2 94.9 793.8 91.9 C787.3 88.8 779.7 85.9 772.2 84.2 C764.7 82.5 756.4 81.4 749.0 81.5 C741.7 81.6 734.5 83.1 728.1 85.0 C721.6 86.8 716.2 90.1 710.4 92.5 C704.6 94.8 699.4 97.7 693.2 99.1 C687.0 100.5 680.4 101.0 673.3 100.8 C666.2 100.5 658.2 98.8 650.4 97.6 C642.7 96.3 634.6 94.3 626.9 93.2 C619.2 92.1 611.7 91.3 604.1 91.0 C596.5 90.6 589.1 91.0 581.4 91.1 C573.7 91.1 565.7 91.4 557.8 91.3 C549.8 91.1 541.6 90.5 533.6 90.1 C525.6 89.7 517.6 89.0 509.7 88.8 C501.8 88.6 494.1 88.7 486.2 89.0 C478.3 89.2 470.3 90.0 462.3 90.4 C454.3 90.8 446.0 91.2 438.1 91.3 C430.2 91.4 422.3 91.0 414.6 91.0 C407.0 90.9 399.6 90.6 392.0 91.1 C384.4 91.5 376.8 92.5 369.1 93.7 C361.3 94.9 353.2 97.1 345.5 98.3 C337.8 99.5 330.0 100.9 323.0 100.9 C316.1 101.0 309.7 100.0 303.7 98.4 C297.6 96.7 292.5 93.6 286.7 91.2 C280.8 88.8 275.1 85.6 268.5 84.0 C261.9 82.4 254.5 81.3 247.0 81.5 Z'
CHASSIS = 'M337.4 270.3 C332.7 273.2 328.5 277.4 324.5 281.5 C320.5 285.5 317.0 290.2 313.5 294.5 C310.1 298.8 306.9 303.0 303.7 307.2 C300.5 311.3 297.4 315.2 294.4 319.4 C291.4 323.7 288.5 328.0 285.7 332.6 C282.9 337.2 280.3 342.2 277.7 347.1 C275.0 352.1 272.4 357.3 269.7 362.2 C267.0 367.2 264.2 372.1 261.4 376.8 C258.6 381.5 255.6 386.0 252.8 390.6 C250.1 395.2 247.3 399.7 244.7 404.5 C242.0 409.3 239.6 414.3 237.0 419.4 C234.5 424.5 232.0 429.9 229.5 435.2 C226.9 440.7 224.0 448.4 221.2 455.9 C218.4 463.3 215.6 470.5 213.1 477.8 C210.5 485.2 208.1 492.3 205.9 499.6 C203.7 507.0 201.8 514.4 199.8 522.1 C197.9 529.6 196.1 537.6 194.1 545.2 C192.0 553.0 189.8 560.8 187.5 568.5 C185.3 576.0 182.8 583.6 180.8 591.1 C178.7 598.6 176.8 606.0 175.3 613.7 C173.9 621.3 173.0 629.3 172.1 637.1 C171.0 645.0 170.5 653.4 169.0 661.1 C167.5 668.9 165.8 676.7 163.2 683.7 C160.5 690.5 156.8 696.9 153.3 702.4 C149.8 708.0 145.2 712.6 142.5 717.3 C139.8 721.9 137.2 725.8 136.9 730.1 C136.8 734.2 138.4 738.6 141.5 742.6 C144.6 746.6 150.2 751.0 155.6 753.8 C161.0 756.7 168.2 759.4 173.9 759.9 C179.7 760.5 185.7 759.6 190.4 757.1 C194.9 754.5 198.6 749.8 201.9 744.4 C205.0 739.2 207.1 732.1 209.5 725.1 C211.9 718.2 213.7 710.5 216.0 703.0 C218.2 695.6 220.6 688.1 222.9 680.5 C225.2 673.0 227.7 665.6 230.1 658.0 C232.4 650.3 234.6 642.6 236.7 634.8 C238.8 627.2 240.6 619.2 242.8 611.7 C244.9 604.2 247.0 596.6 249.5 589.4 C252.0 582.1 254.7 575.3 257.6 568.2 C260.4 561.3 263.6 554.3 266.7 547.1 C269.8 540.0 273.0 532.3 276.3 525.1 C279.5 517.8 282.7 510.0 286.4 503.3 C290.0 496.8 293.6 490.3 298.0 485.3 C302.3 480.5 307.1 476.6 312.4 474.1 C317.7 471.5 323.5 470.5 329.4 470.1 C335.4 469.5 341.7 470.5 347.9 471.1 C354.1 471.7 360.4 472.8 366.6 473.5 C372.6 474.2 378.6 474.9 384.5 475.5 C390.5 475.9 396.3 476.2 402.2 476.5 C408.2 476.6 414.1 476.8 420.2 477.1 C426.2 477.2 432.3 477.3 438.4 477.5 C444.6 477.6 450.8 477.6 457.0 477.6 C463.1 477.6 469.2 477.6 475.3 477.6 C481.3 477.5 487.2 477.5 493.2 477.5 C509.4 477.5 515.3 477.5 521.3 477.6 C527.3 477.6 533.4 477.6 539.5 477.6 C545.6 477.6 551.8 477.6 558.0 477.5 C564.1 477.3 570.3 477.2 576.4 477.1 C582.5 476.9 588.4 476.8 594.4 476.5 C600.2 476.2 606.0 476.1 612.0 475.6 C618.0 475.1 623.8 474.5 630.0 473.8 C636.1 473.1 642.3 471.9 648.4 471.2 C654.7 470.7 661.1 469.7 667.1 470.0 C673.1 470.4 679.0 471.0 684.4 473.2 C689.7 475.6 694.6 479.1 699.0 483.7 C703.5 488.4 707.3 494.7 711.0 501.2 C714.7 507.6 717.8 515.4 721.2 522.6 C724.4 529.9 727.6 537.6 730.8 544.8 C733.9 552.0 737.1 559.0 740.0 566.1 C742.9 573.1 745.7 579.9 748.3 587.1 C750.7 594.4 753.0 601.7 755.1 609.3 C757.2 616.8 759.1 624.6 761.3 632.3 C763.4 640.1 765.5 647.9 767.8 655.6 C770.0 663.1 772.5 670.6 774.9 678.1 C777.3 685.7 779.6 693.2 781.9 700.6 C784.2 708.1 786.1 715.8 788.4 722.9 C790.8 729.8 792.8 737.1 795.8 742.7 C798.9 748.3 802.3 753.3 806.8 756.1 C811.3 759.1 817.1 760.4 822.8 760.1 C828.5 759.9 835.6 757.5 841.1 754.8 C846.6 752.1 852.6 747.9 856.0 743.9 C859.4 740.0 861.5 735.6 861.7 731.4 C861.8 727.3 859.6 723.3 857.0 718.7 C854.6 714.2 850.0 709.7 846.5 704.3 C843.0 698.7 839.1 692.6 836.3 685.8 C833.6 679.1 831.6 671.3 830.0 663.6 C828.4 656.0 827.9 647.6 826.8 639.8 C825.8 631.8 825.1 623.9 823.6 616.2 C822.3 608.4 820.5 601.0 818.5 593.5 C816.5 586.0 813.9 578.6 811.8 570.9 C809.5 563.3 807.2 555.6 805.1 547.8 C803.1 540.1 801.2 532.2 799.2 524.5 C797.3 517.0 795.5 509.4 793.3 502.1 C791.1 494.7 788.8 487.4 786.3 480.2 C783.8 472.9 780.9 465.7 778.2 458.3 C775.4 450.8 772.5 443.3 769.8 437.0 C767.2 431.7 764.8 426.2 762.2 421.1 C759.7 415.9 757.3 410.9 754.6 406.1 C752.0 401.2 749.3 396.7 746.5 392.1 C743.7 387.5 740.8 383.0 738.0 378.3 C735.2 373.6 732.3 368.8 729.6 363.9 C726.9 358.9 724.3 353.7 721.6 348.7 C719.0 343.8 716.4 338.7 713.6 334.1 C710.9 329.4 708.0 325.1 705.0 320.8 C702.1 316.5 699.0 312.6 695.8 308.5 C692.6 304.3 689.4 300.2 686.0 295.9 C682.6 291.7 679.1 287.0 675.2 282.9 C671.3 278.8 667.2 274.4 662.5 271.3 C657.9 268.3 652.7 265.7 647.4 264.6 C642.2 263.5 636.3 263.7 630.9 264.6 C625.4 265.6 619.8 268.1 614.6 270.2 C609.4 272.3 604.6 275.3 599.8 277.2 C594.9 279.1 590.5 280.9 585.5 281.7 C580.6 282.6 575.7 282.6 570.2 282.4 C564.8 282.3 558.9 281.3 553.0 280.7 C547.1 280.1 540.7 279.3 534.7 278.8 C528.7 278.3 522.6 278.0 516.9 277.8 C511.1 277.5 505.7 277.5 500.1 277.5 C494.5 277.5 489.2 277.5 483.4 277.7 C477.7 277.9 471.7 278.2 465.7 278.6 C459.7 279.1 453.4 279.9 447.4 280.5 C441.5 281.1 435.5 282.1 430.0 282.3 C424.5 282.6 419.4 282.7 414.5 282.0 C409.5 281.2 405.1 279.7 400.2 277.8 C395.4 276.0 390.6 273.1 385.5 270.9 C380.4 268.8 374.8 266.1 369.4 265.0 C363.9 263.9 358.1 263.4 352.8 264.2 C347.4 265.1 342.1 267.4 337.4 270.3 Z'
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
  <ellipse cx="500" cy="760" rx="380" ry="34" fill="#000" opacity="{t['shadow']}" filter="url(#ground)"/>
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
    <linearGradient id="chassis" gradientUnits="userSpaceOnUse" x1="500" y1="270" x2="500" y2="740">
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
  <g transform="translate(112 150) scale(0.8)">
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
        head, sep, tail = sq.partition('\n  <g transform="translate(112 150)')
        tail = tail.replace('</svg>', '</g>\n</svg>')
        ad = head + '\n  <g transform="translate(512 512) scale(0.7) translate(-512 -512)">' + sep + tail
        open(OUT + name + '_adaptive.svg', 'w').write(ad)
