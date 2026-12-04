#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""V0.5 地图可视化：生成俯视图/网格图/三路线图/三布局图（纯 SVG，无第三方依赖）。"""
import os

OUT = os.path.join(os.path.dirname(__file__), "maps")
os.makedirs(OUT, exist_ok=True)
W, H = 22, 16
CELL = 34
PAD = 40

# 路线折点
COMMON_ENTRY = [(0,7),(1,7),(2,7),(3,7),(4,7),(5,7)]
COMMON_EXIT  = [(16,8),(17,8),(18,8),(19,8),(20,8),(21,8)]
NORTH = [(5,7),(5,6),(5,5),(5,4),(6,4),(7,4),(8,4),(9,4),(10,4),(11,4),(12,4),(13,4),(14,4),(15,4),(16,4),(16,5),(16,6),(16,7),(16,8)]
MID   = [(5,7),(6,7),(7,7),(8,7),(8,6),(9,6),(10,6),(11,6),(12,6),(13,6),(13,7),(14,7),(15,7),(16,7),(16,8)]
SOUTH = [(5,7),(5,8),(5,9),(5,10),(6,10),(7,10),(8,10),(9,10),(10,10),(11,10),(12,10),(13,10),(14,10),(15,10),(16,10),(16,9),(16,8)]
FIXED = [(8,3),(13,3),(10,5),(11,8),(9,11),(14,11)]
FREE  = [(7,6),(12,5),(9,7),(12,9),(7,9),(15,9)]
R = [(8,7),(13,7),(7,5),(14,9)]
WALLS = [(6,4),(15,4),(7,7),(12,6),(6,10),(15,10)]
S, C = (0,7), (21,8)
J1, J2 = (5,7), (16,8)

def expand(points):
    out=[]
    for a,b in zip(points, points[1:]):
        sx=1 if b[0]>a[0] else (-1 if b[0]<a[0] else 0)
        sy=1 if b[1]>a[1] else (-1 if b[1]<a[1] else 0)
        x,y=a
        while True:
            if (x,y) not in out: out.append((x,y))
            if (x,y)==b: break
            x+=sx; y+=sy
    return out

ROUTES = {"north":COMMON_ENTRY+NORTH[1:]+COMMON_EXIT[1:],
          "mid":COMMON_ENTRY+MID[1:]+COMMON_EXIT[1:],
          "south":COMMON_ENTRY+SOUTH[1:]+COMMON_EXIT[1:]}
COLORS = {"north":"#e8a33d","mid":"#37c9d6","south":"#9b6fd4"}

def xy(c):
    return PAD+c[0]*CELL, PAD+c[1]*CELL

def svg_header(title):
    w=W*CELL+PAD*2+180; h=H*CELL+PAD*2+50
    return [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">',
            '<rect width="100%" height="100%" fill="#141820"/>',
            f'<text x="{PAD}" y="26" fill="#e6edf2" font-size="18" font-family="sans-serif" font-weight="bold">{title}</text>']

def grid_base():
    a=[]
    for gx in range(W):
        for gy in range(H):
            x,y=xy((gx,gy))
            a.append(f'<rect x="{x}" y="{y}" width="{CELL-2}" height="{CELL-2}" fill="#232a33" stroke="#2f3944" stroke-width="0.5"/>')
    return a

def legend(items, lx, ly):
    a=[f'<text x="{lx}" y="{ly}" fill="#8fa3b0" font-size="12" font-family="sans-serif">图例</text>']
    for i,(color,label) in enumerate(items):
        yy=ly+20+i*20
        a.append(f'<rect x="{lx}" y="{yy-11}" width="14" height="14" fill="{color}" rx="2"/>')
        a.append(f'<text x="{lx+20}" y="{yy}" fill="#c9d4dc" font-size="12" font-family="sans-serif">{label}</text>')
    return a

def route_line(a, cells, color, width=10, opacity=0.85):
    pts=" ".join(f"{xy(c)[0]+CELL/2},{xy(c)[1]+CELL/2}" for c in cells)
    a.append(f'<polyline points="{pts}" fill="none" stroke="{color}" stroke-width="{width}" stroke-opacity="{opacity}" stroke-linejoin="round" stroke-linecap="round"/>')

def markers():
    a=[]
    for c in S,C,J1,J2:
        x,y=xy(c); cx=x+CELL/2; cy=y+CELL/2
        if c==S: a.append(f'<circle cx="{cx}" cy="{cy}" r="11" fill="#3ad07a" stroke="#0c3" stroke-width="2"/>')
        elif c==C: a.append(f'<circle cx="{cx}" cy="{cy}" r="11" fill="#37c9d6" stroke="#0aa" stroke-width="2"/>')
        else: a.append(f'<circle cx="{cx}" cy="{cy}" r="8" fill="#f5d33a" stroke="#852" stroke-width="1.5"/>')
        a.append(f'<text x="{cx}" y="{cy+4}" fill="#0a0e12" font-size="11" font-family="sans-serif" font-weight="bold" text-anchor="middle">{"S" if c==S else "C" if c==C else "J"}</text>')
    return a

def pads_rubble_walls(show_rubble=True):
    a=[]
    for c in FIXED:
        x,y=xy(c)
        a.append(f'<rect x="{x+3}" y="{y+3}" width="{CELL-6}" height="{CELL-6}" fill="#1f6f8b" stroke="#4fd0e8" stroke-width="1.5" rx="3"/>')
    for c in FREE:
        x,y=xy(c)
        a.append(f'<rect x="{x+3}" y="{y+3}" width="{CELL-6}" height="{CELL-6}" fill="#55506a" stroke="#a99dd0" stroke-width="1.5" rx="3"/>')
    if show_rubble:
        for c in R:
            x,y=xy(c)
            a.append(f'<rect x="{x+4}" y="{y+4}" width="{CELL-8}" height="{CELL-8}" fill="#b4591f" stroke="#f0a04b" stroke-width="1.5" rx="2"/>')
            a.append(f'<text x="{x+CELL/2}" y="{y+CELL/2+4}" fill="#fff" font-size="10" font-family="sans-serif" text-anchor="middle">R</text>')
    for c in WALLS:
        x,y=xy(c)
        a.append(f'<rect x="{x+6}" y="{y+6}" width="{CELL-12}" height="{CELL-12}" fill="#3a4048" stroke="#7d8792" stroke-width="1" rx="1"/>')
    return a

def coord_labels():
    a=[]
    for gx in range(W):
        a.append(f'<text x="{PAD+gx*CELL+CELL/2}" y="{PAD-8}" fill="#5f7180" font-size="9" font-family="monospace" text-anchor="middle">{gx}</text>')
    for gy in range(H):
        a.append(f'<text x="{PAD-10}" y="{PAD+gy*CELL+CELL/2+3}" fill="#5f7180" font-size="9" font-family="monospace" text-anchor="end">{gy}</text>')
    return a

def save(name, lines):
    lines.append('</svg>')
    with open(os.path.join(OUT,name),"w",encoding="utf-8") as f:
        f.write("\n".join(lines))
    print("wrote", name)

# 1) 22x16 网格参考图
a=svg_header("V0.5.0 裂变中枢 · 22×16 网格参考")+grid_base()+coord_labels()
a+=markers()+pads_rubble_walls()
lx=W*CELL+PAD+20
a+=legend([("#3ad07a","入口 S (0,7)"),("#37c9d6","核心 C (21,8)"),("#f5d33a","分流/汇流 J"),("#1f6f8b","固定平台 P1-P6"),("#a99dd0","自由平台 F1-F6"),("#b4591f","废墟 R1-R4"),("#7d8792","墙位 W1-W6")],lx,60)
save("v050_grid_reference.svg",a)

# 2) 俯视图（三路线全开）
a=svg_header("V0.5.0 新地图完整俯视图（三路线全开）")+grid_base()
for key in ["north","mid","south"]:
    route_line(a, ROUTES[key], COLORS[key], 9, 0.55)
a+=markers()+pads_rubble_walls(show_rubble=False)
lx=W*CELL+PAD+20
a+=legend([(COLORS["north"],"北线 28段"),(COLORS["mid"],"中线 24段(双拆)"),(COLORS["south"],"南线 26段")],lx,60)
save("v050_overview.svg",a)

# 3-5) 三条独立路线图
for key,label in [("north","北线·工业高架走廊（机枪主场）"),("mid","中线·中央废墟广场（重炮主场，双拆开放）"),("south","南线·管道控制通道（电磁主场）")]:
    a=svg_header("V0.5.0 "+label)+grid_base()
    route_line(a, ROUTES[key], COLORS[key], 11, 0.9)
    a+=markers()+pads_rubble_walls()
    save(f"v050_route_{key}.svg",a)

# 6) 三种标准防御布局
layouts=[("north","布局甲：北线压制（机枪高地）"),("mid","布局乙：中央轰炸（重炮广场）"),("south","布局丙：南线控制（电磁协同）")]
for key,label in layouts:
    a=svg_header("V0.5.0 "+label)+grid_base()
    for k in ["north","mid","south"]:
        route_line(a, ROUTES[k], COLORS[k], 6, 0.25)
    route_line(a, ROUTES[key], COLORS[key], 11, 0.9)
    a+=markers()+pads_rubble_walls()
    lx=W*CELL+PAD+20
    a+=legend([(COLORS[key],"主攻路线"),("#1f6f8b","建议塔位")],lx,60)
    save(f"v050_layout_{key}.svg",a)

print("done")
