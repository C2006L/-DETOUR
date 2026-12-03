"""V0.4.3 火力覆盖图生成器（只读取实验结果，不改游戏配置）。

读取 tests/v043_experiment_results.csv，按布局选出表现最好的一组实验，
用其真实建造坐标与正式射程绘制 A/B/C 三张覆盖图。
"""
import csv
import json
import os
import re

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CSV_PATH = os.path.join(ROOT, "tests", "v043_experiment_results.csv")
BASELINE = os.path.join(ROOT, "tests", "v043_baseline.json")
OUT_DIR = os.path.join(ROOT, "docs")

CELL = 46
MARGIN_X = 90
MARGIN_Y = 120
W = MARGIN_X * 2 + 20 * CELL
H = MARGIN_Y + 14 * CELL + 150

RANGES = {"minigun": 4.5, "cannon": 6.0, "tesla": 4.0}
COLORS = {
    "minigun": (255, 140, 40),
    "cannon": (255, 214, 80),
    "tesla": (60, 220, 245),
}
TYPE_CN = {"minigun": "MG", "cannon": "CANNON", "tesla": "TESLA"}


def font(size, bold=False):
    for name in (["arialbd.ttf", "segoeuib.ttf"] if bold else ["arial.ttf", "segoeui.ttf"]):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def cell_xy(x, y):
    return MARGIN_X + x * CELL + CELL / 2, MARGIN_Y + y * CELL + CELL / 2


def load_data():
    with open(CSV_PATH, "r", encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    with open(BASELINE, "r", encoding="utf-8") as f:
        baseline = json.load(f)
    return rows, baseline


def best_rows(rows):
    out = {}
    for layout in ("A", "B", "C"):
        candidates = [r for r in rows if r["layout"] == layout]
        def key(r):
            return (
                r["result"] == "WIN",
                int(r["final_hp"]),
                -int(r["total_leaks"]),
                int(r["final_gold"]),
            )
        out[layout] = max(candidates, key=key)
    return out


def parse_towers(row, build_cells):
    towers = []
    slot_by_cell = {tuple(c): i for i, c in enumerate(build_cells)}
    for act in json.loads(row["build_order"]):
        m = re.search(r"B (minigun|cannon|tesla) \((\d+),(\d+)\)", act)
        if not m:
            continue
        kind = m.group(1)
        cell = (int(m.group(2)), int(m.group(3)))
        towers.append({"kind": kind, "cell": cell, "slot": slot_by_cell.get(cell, -1)})
    # 去重：同一平台重建不会发生，保险起见按 cell 去重
    seen = set()
    unique = []
    for t in towers:
        if t["cell"] in seen:
            continue
        seen.add(t["cell"])
        unique.append(t)
    return unique


def draw_layout(layout, row, baseline, towers):
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ov = ImageDraw.Draw(overlay, "RGBA")
    for t in towers:
        cx, cy = cell_xy(*t["cell"])
        r = RANGES[t["kind"]] * CELL
        col = COLORS[t["kind"]]
        ov.ellipse((cx - r, cy - r, cx + r, cy + r), fill=col + (20,), outline=col + (150,), width=2)

    img = Image.new("RGBA", (W, H), (24, 27, 31, 255))
    img = Image.alpha_composite(img, overlay)
    d = ImageDraw.Draw(img, "RGBA")

    # 网格
    for gx in range(21):
        x = MARGIN_X + gx * CELL
        d.line((x, MARGIN_Y, x, MARGIN_Y + 14 * CELL), fill=(70, 76, 82, 120), width=1)
    for gy in range(15):
        y = MARGIN_Y + gy * CELL
        d.line((MARGIN_X, y, MARGIN_X + 20 * CELL, y), fill=(70, 76, 82, 120), width=1)

    # 覆盖重叠：路径格被 >=2 座塔覆盖时描白边（几何覆盖，不等于同时开火）
    path_cells = [tuple(map(int, c.split(","))) for c in baseline["layouts"][layout]["cells"]]
    for x, y in path_cells:
        cx, cy = cell_xy(x, y)
        count = 0
        for t in towers:
            tx, ty = cell_xy(*t["cell"])
            if ((cx - tx) ** 2 + (cy - ty) ** 2) ** 0.5 <= RANGES[t["kind"]] * CELL:
                count += 1
        if count >= 2:
            d.rectangle((cx - CELL / 2 + 2, cy - CELL / 2 + 2,
                         cx + CELL / 2 - 2, cy + CELL / 2 - 2),
                        outline=(255, 255, 255, 210), width=3)

    # 正式路线（暖黄）
    for x, y in path_cells:
        cx, cy = cell_xy(x, y)
        d.rectangle((cx - CELL / 2 + 8, cy - CELL / 2 + 8,
                     cx + CELL / 2 - 8, cy + CELL / 2 - 8),
                    fill=(250, 205, 60, 235))
    for a, b in zip(path_cells, path_cells[1:]):
        ax, ay = cell_xy(*a)
        bx, by = cell_xy(*b)
        d.line((ax, ay, bx, by), fill=(250, 205, 60, 235), width=5)

    # 炮塔平台与塔
    for i, bc in enumerate(baseline["map"]["BUILD_CELLS"]):
        x, y = map(int, bc.split(","))
        cx, cy = cell_xy(x, y)
        d.rectangle((cx - 9, cy - 9, cx + 9, cy + 9), outline=(90, 220, 235, 190), width=2)
        d.text((cx + 10, cy + 12), str(i), fill=(160, 190, 200, 220), font=font(12))
    for t in towers:
        cx, cy = cell_xy(*t["cell"])
        col = COLORS[t["kind"]]
        d.rectangle((cx - 13, cy - 13, cx + 13, cy + 13), fill=col + (255,), outline=(255, 255, 255, 255), width=2)
        d.text((cx - 11, cy - 9), TYPE_CN[t["kind"]][:2], fill=(15, 18, 22, 255), font=font(13, True))

    # 标题与数据
    d.text((MARGIN_X, 24),
           "Layout %s  |  Path %s cells / %s segments  |  Best run %s %s" % (
               layout, len(path_cells), len(path_cells) - 1,
               row["strategy"], row["result"]),
           fill=(240, 244, 248, 255), font=font(22, True))
    d.text((MARGIN_X, 58),
           "Geometric range circles: MG 4.5 / Cannon 6.0 / Tesla 4.0. White outline = overlapping coverage on actual path (not proof of simultaneous fire).",
           fill=(180, 190, 200, 255), font=font(15))
    legend_x = W - 190
    legend_y = MARGIN_Y + 12
    d.rounded_rectangle((legend_x - 12, legend_y - 10, legend_x + 150, legend_y + 86),
                        radius=8, fill=(18, 21, 25, 220), outline=(90, 100, 110, 220))
    for i, kind in enumerate(("minigun", "cannon", "tesla")):
        col = COLORS[kind]
        d.ellipse((legend_x, legend_y + i * 24, legend_x + 12, legend_y + i * 24 + 12), fill=col + (255,))
        d.text((legend_x + 20, legend_y + i * 24 - 3), TYPE_CN[kind], fill=(230, 235, 240, 255), font=font(14))

    be = json.loads(row["exposure_by_enemy"])
    lines = [
        "Final: HP %s / leaks %s / gold %s / kills scout %s + mech %s" % (
            row["final_hp"], row["total_leaks"], row["final_gold"],
            row["kills_scout"], row["kills_mech"]),
        "Range dwell (s): MG %.1f | Cannon %.1f | Tesla %.1f | 2+ towers %.1f | slowed %.1f" % (
            float(row["exposure_minigun_s"]), float(row["exposure_cannon_s"]),
            float(row["exposure_tesla_s"]), float(row["exposure_multi_s"]),
            float(row["exposure_slow_s"])),
        "Scout dwell: MG %.1f / Cannon %.1f / Tesla %.1f   Mech dwell: MG %.1f / Cannon %.1f / Tesla %.1f" % (
            be.get("scout", {}).get("minigun", 0), be.get("scout", {}).get("cannon", 0),
            be.get("scout", {}).get("tesla", 0), be.get("mech", {}).get("minigun", 0),
            be.get("mech", {}).get("cannon", 0), be.get("mech", {}).get("tesla", 0)),
        "Travel avg: scout %.1fs / mech %.1fs / leaked %.1fs" % (
            float(row["travel_scout_avg_s"]), float(row["travel_mech_avg_s"]),
            float(row["leaked_travel_avg_s"])),
    ]
    y0 = MARGIN_Y + 14 * CELL + 18
    for line in lines:
        d.text((MARGIN_X, y0), line, fill=(205, 215, 225, 255), font=font(16))
        y0 += 25

    path = os.path.join(OUT_DIR, "V0.4.3_COVERAGE_%s.png" % layout)
    img.convert("RGB").save(path)
    print("COVERAGE", layout, path, "towers", len(towers))


def main():
    rows, baseline = load_data()
    best = best_rows(rows)
    build_cells = [tuple(map(int, c.split(","))) for c in baseline["map"]["BUILD_CELLS"]]
    for layout in ("A", "B", "C"):
        row = best[layout]
        towers = parse_towers(row, build_cells)
        draw_layout(layout, row, baseline, towers)
    with open(os.path.join(ROOT, "tests", "v043_best_strategies.json"), "w", encoding="utf-8") as f:
        json.dump({k: {
            "run_id": v["run_id"], "strategy": v["strategy"], "result": v["result"],
            "final_hp": v["final_hp"], "leaks": v["total_leaks"],
            "build_order": json.loads(v["build_order"]),
        } for k, v in best.items()}, f, ensure_ascii=False, indent=2)
    print("COVERAGE DONE")


if __name__ == "__main__":
    main()
