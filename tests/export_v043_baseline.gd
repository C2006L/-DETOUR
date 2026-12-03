extends SceneTree
# V0.4.3 基准快照导出：只读取正式配置与网格，不改任何游戏参数。

const C = preload("res://scripts/detour_config.gd")
const G = preload("res://scripts/grid_data.gd")

static func _vs(arr: Array) -> Array[String]:
	var out: Array[String] = []
	for v in arr:
		out.append("%d,%d" % [(v as Vector2i).x, (v as Vector2i).y])
	return out

static func _terrain_name(t: int) -> String:
	return ["GROUND", "ROAD", "CORRIDOR", "PAD", "OBSTACLE", "RUBBLE", "WALL", "ENTRY", "CORE"][t]

func _initialize() -> void:
	var grid = G.new()
	grid.setup()
	var records: Array[Dictionary] = []
	for gy in range(C.GRID_H):
		for gx in range(C.GRID_W):
			var cell = grid.get_cell(Vector2i(gx, gy))
			records.append({
				"x": gx, "y": gy,
				"terrain": _terrain_name(cell.terrain),
				"passable": cell.passable,
				"buildable_wall": cell.buildable_wall,
				"buildable_tower": cell.buildable_tower,
				"rubble": cell.removable_rubble,
			})
	var paths: Dictionary = {}
	for tag in ["A", "B", "C"]:
		var g = G.new()
		g.setup()
		if tag == "B" or tag == "C":
			g.clear_rubble(C.RUBBLE_CELLS[0])
			g.clear_rubble(C.RUBBLE_CELLS[1])
		if tag == "C":
			g.place_wall(Vector2i(5, 7))
		var pm = preload("res://scripts/path_manager.gd").new()
		pm.grid = g
		pm.rebuild()
		var cells = pm.get_current_cells()
		paths[tag] = {
			"length": pm.get_path_length(),
			"cells": _vs(cells),
		}
	var data := {
		"map": {
			"GRID_W": C.GRID_W, "GRID_H": C.GRID_H, "CELL": C.CELL,
			"PATH_CELLS": _vs(C.PATH_CELLS), "BUILD_CELLS": _vs(C.BUILD_CELLS),
			"RUBBLE_CELLS": _vs(C.RUBBLE_CELLS),
			"ENTRY_CELL": "%d,%d" % [C.ENTRY_CELL.x, C.ENTRY_CELL.y],
			"CORE_CELL": "%d,%d" % [C.CORE_CELL.x, C.CORE_CELL.y],
			"STATIC_OBSTACLE_CELLS": _vs(C.STATIC_OBSTACLE_CELLS),
			"TACTICAL_WALL_CELLS": _vs(C.TACTICAL_WALL_CELLS),
			"CORRIDOR_LEFT_CELLS": _vs(C.CORRIDOR_LEFT_CELLS),
			"CORRIDOR_RIGHT_CELLS": _vs(C.CORRIDOR_RIGHT_CELLS),
			"CORRIDOR_SIDE_CELLS": _vs(C.CORRIDOR_SIDE_CELLS),
		},
		"economy": {
			"START_GOLD": C.START_GOLD, "CORE_HP": C.CORE_HP,
			"WALL_COST": C.WALL_COST, "WALL_LIMIT": C.WALL_LIMIT,
			"RUBBLE_REWARD": C.RUBBLE_REWARD, "SELL_RATIO": C.SELL_RATIO,
			"UPGRADE_COSTS": C.UPGRADE_COSTS,
			"UPGRADE_DAMAGE_MULT": C.UPGRADE_DAMAGE_MULT,
			"UPGRADE_RATE_MULT": C.UPGRADE_RATE_MULT,
			"PREP_TIME": C.PREP_TIME,
		},
		"towers": C.TOWERS,
		"enemies": C.ENEMIES,
		"waves": C.WAVES,
		"layouts": paths,
		"grid_cells": records,
	}
	var f := FileAccess.open("res://tests/v043_baseline.json", FileAccess.WRITE)
	if f == null:
		print("BASELINE ERROR cannot open file")
		quit(1)
		return
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	print("BASELINE OK cells=", records.size(), " paths=", paths.keys())
	quit(0)
