extends SceneTree
# V0.5 覆盖数据审计：三路线 × 三塔种 × 12平台（真实射程/XZ距离）
const C = preload("res://scripts/detour_config.gd")

func _initialize() -> void:
	var pm = preload("res://scripts/path_manager.gd").new()
	pm.name = "PM"
	root.add_child(pm)
	pm.reset_grid()
	var north = pm.get_route_cells("north")
	var south = pm.get_route_cells("south")
	_report("北线", pm, north)
	_report("南线", pm, south)
	pm.apply_terrain_change("clear_rubble", C.R1_CELL)
	pm.apply_terrain_change("clear_rubble", C.R2_CELL)
	var mid = pm.get_route_cells("mid")
	_report("中线(双拆)", pm, mid)
	quit(0)

func _report(tag: String, pm, path: Array) -> void:
	print("=== %s 路线%d格 ===" % [tag, path.size()])
	for t in ["minigun", "cannon", "tesla"]:
		var zeros = []
		var best_pad = -1
		var best_count = -1
		for i in range(C.BUILD_CELLS.size()):
			var cov = pm.coverage_for(t, C.BUILD_CELLS[i], path)
			var cnt = int(cov["count"])
			if cnt == 0:
				zeros.append(i)
			if cnt > best_count:
				best_count = cnt
				best_pad = i
		print("  %s: 零覆盖平台=%s 最优P%d=%d格" % [t, str(zeros), best_pad, best_count])
