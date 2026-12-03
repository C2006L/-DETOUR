extends SceneTree
# 只读审计脚本：调用工程真实 GridData / PathManager 导出网格与路线数据。
# 不修改任何游戏逻辑、不写存档，仅输出 res://tests/grid_audit.json。

const C = preload("res://scripts/detour_config.gd")
const GD = preload("res://scripts/grid_data.gd")
const PM = preload("res://scripts/path_manager.gd")

const TERRAIN_NAME := ["GROUND", "ROAD", "CORRIDOR", "PAD", "OBSTACLE", "RUBBLE", "WALL", "ENTRY", "CORE"]

func _initialize() -> void:
	var grid = GD.new()
	grid.setup()
	var pm = PM.new()
	var path: Array = pm.calculate_path(grid, C.ENTRY_CELL, C.CORE_CELL)

	var cells := []
	for gy in range(C.GRID_H):
		for gx in range(C.GRID_W):
			var cell = grid.get_cell(Vector2i(gx, gy))
			cells.append({
				"x": gx, "y": gy,
				"terrain": cell.terrain,
				"terrain_name": TERRAIN_NAME[cell.terrain],
				"passable": cell.passable,
				"wall": cell.buildable_wall,
				"tower": cell.buildable_tower,
				"rubble": cell.removable_rubble,
				"occupied": cell.occupied,
			})

	var path_cells := []
	for p in path:
		path_cells.append({"x": p.x, "y": p.y})

	var data := {
		"grid_w": C.GRID_W, "grid_h": C.GRID_H,
		"cells": cells,
		"path_cells": path_cells,
		"path_length": PM._path_length(path),
		"path_points": [],
		"build_cells": [],
		"rubble_cells": [],
		"corridor_left": [], "corridor_right": [], "corridor_side": [],
		"tactical_wall_cells": [],
		"static_obstacle_cells": [],
		"entry": {"x": C.ENTRY_CELL.x, "y": C.ENTRY_CELL.y},
		"core": {"x": C.CORE_CELL.x, "y": C.CORE_CELL.y},
		"wall_cost": C.WALL_COST, "wall_limit": C.WALL_LIMIT, "rubble_reward": C.RUBBLE_REWARD,
	}
	for p in C.PATH_CELLS: data.path_points.append({"x": p.x, "y": p.y})
	for p in C.BUILD_CELLS: data.build_cells.append({"x": p.x, "y": p.y})
	for p in C.RUBBLE_CELLS: data.rubble_cells.append({"x": p.x, "y": p.y})
	for p in C.CORRIDOR_LEFT_CELLS: data.corridor_left.append({"x": p.x, "y": p.y})
	for p in C.CORRIDOR_RIGHT_CELLS: data.corridor_right.append({"x": p.x, "y": p.y})
	for p in C.CORRIDOR_SIDE_CELLS: data.corridor_side.append({"x": p.x, "y": p.y})
	for p in C.TACTICAL_WALL_CELLS: data.tactical_wall_cells.append({"x": p.x, "y": p.y})
	for p in C.STATIC_OBSTACLE_CELLS: data.static_obstacle_cells.append({"x": p.x, "y": p.y})

	var f = FileAccess.open("res://tests/grid_audit.json", FileAccess.WRITE)
	if f == null:
		print("AUDIT ERROR: cannot open output file")
		quit(1)
		return
	f.store_string(JSON.stringify(data))
	f.close()
	print("AUDIT OK: cells=%d path=%d length=%.1f" % [cells.size(), path.size(), data.path_length])
	quit(0)
