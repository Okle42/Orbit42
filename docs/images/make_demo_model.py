#!/usr/bin/env python3
"""README 截圖用的示範 3D 模型：一顆帶環的行星（球＋傾斜的扁環），純程式產生，不用任何外部素材。
用法：python3 -I docs/images/make_demo_model.py <輸出.obj>
"""
import math, sys

out = sys.argv[1]
V, F = [], []

def sphere(r, seg=48, rings=32):
    base = len(V)
    for i in range(rings + 1):
        th = math.pi * i / rings
        for j in range(seg):
            ph = 2 * math.pi * j / seg
            V.append((r * math.sin(th) * math.cos(ph), r * math.cos(th), r * math.sin(th) * math.sin(ph)))
    for i in range(rings):
        for j in range(seg):
            a = base + i * seg + j; b = base + i * seg + (j + 1) % seg
            c = a + seg; d = b + seg
            F.append((a, c, d)); F.append((a, d, b))

def ring(r0, r1, h, tilt, seg=96):
    base = len(V)
    ct, st = math.cos(tilt), math.sin(tilt)
    for j in range(seg):
        ph = 2 * math.pi * j / seg
        for r in (r0, r1):
            for y in (-h, h):
                x, z = r * math.cos(ph), r * math.sin(ph)
                V.append((x, y * ct - z * st, y * st + z * ct))     # 繞 X 軸傾斜
    for j in range(seg):
        k = (j + 1) % seg
        q = lambda s, a: base + s * 4 + a          # a：0 內下 1 內上 2 外下 3 外上
        for a, b in ((0, 2), (3, 1), (2, 3), (1, 0)):   # 下、上、外、內 四面
            F.append((q(j, a), q(k, a), q(k, b))); F.append((q(j, a), q(k, b), q(j, b)))

sphere(1.0, seg=96, rings=64)
for r0, r1 in ((1.35, 1.75), (1.85, 2.35)):     # 兩圈環、中間留縫
    ring(r0, r1, 0.02, math.radians(-30))
with open(out, "w") as f:
    f.write("# Orbit42 README demo model: ringed planet (generated)\n")
    for x, y, z in V: f.write(f"v {x:.5f} {y:.5f} {z:.5f}\n")
    for a, b, c in F: f.write(f"f {a+1} {b+1} {c+1}\n")
print(out, len(V), "vertices", len(F), "faces")
