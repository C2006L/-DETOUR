extends SceneTree
# ============================================================
# V0.4.5 路线覆盖精确审计（只读，不改游戏数值）
# 用正式路线 + 真实塔位 + XZ 平面距离 + 各塔真实射程统计覆盖格数。
# 输出 CSV 供报告使用。运行：godot --headless --script res://tests/v045_coverage_audit.gd
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const GD = preload("res://scripts/grid_data.gd")

func _initialize() -> void:
	var pm = preload("res://scripts/path_manager.gd").new()
	pm.reset_grid()
	var lines: Array[String] = []
	lines.append("layout,tower,slot,pad_x,pad_y,range,covered_cells,total_cells,coverage_pct")
	var types := ["minigun", "cannon", "tesla"]

	# 三种布局的正式路线
	var layouts := {}
	layouts["A"] = pm.get_current_cells().duplicate()
	var g_b = pm.grid.duplicate()
	g_b.clear_rubble(C.RUBBLE_CELLS[0])
	g_b.clear_rubble(C.RUBBLE_CELLS[1])
	layouts["B"] = pm.calculate_path(g_b)
	var g_c = g_b.duplicate()
	g_c.place_wall(Vector2i(5, 7))
	layouts["C"] = pm.calculate_path(g_c)

	# 控制台可读摘要
	print("=== V0.4.5 ROUTE COVERAGE AUDIT ===")
	for layout in ["A", "B", "C"]:
		var path: Array = layouts[layout]
		print("LAYOUT %s  cells=%d  segments=%d" % [layout, path.size(), path.size() - 1])
		for t in types:
			var rng: float = float(C.TOWERS[t]["range"])
			var name_cn: String = String(C.TOWERS[t]["name"])
			var cover := pm.coverage_all(t, path)
			var zero_slots: Array[int] = []
			var max_cov := -1
			var max_slot := -1
			for i in range(cover.size()):
				var entry: Dictionary = cover[i]
				var cnt: int = int(entry["count"])
				var pad: Vector2i = entry["pad"]
				var pct := 100.0 * float(cnt) / float(path.size())
				lines.append("%s,%s,%d,%d,%d,%.1f,%d,%d,%.1f" % [
					layout, t, i, pad.x, pad.y, rng, cnt, path.size(), pct])
				if cnt == 0:
					zero_slots.append(i)
				if cnt > max_cov:
					max_cov = cnt
					max_slot = i
			print("  %-8s range=%.1f  best:%d(pad%d)=%d/%d  zero=%s" % [
				name_cn, rng, max_slot, max_slot, max_cov, path.size(),
				str(zero_slots) if zero_slots.size() > 0 else "none"])

	var f := FileAccess.open("res://tests/v045_coverage_results.csv", FileAccess.WRITE)
	if f:
		for ln in lines:
			f.store_line(ln)
		f.close()
	print("CSV written: tests/v045_coverage_results.csv (%d rows)" % (lines.size() - 1))
	print("=== END ===")
	quit(0)
