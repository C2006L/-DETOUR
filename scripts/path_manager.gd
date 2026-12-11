extends Node
class_name PathManager

# ============================================================
# V0.4 动态寻路
# GridData 是地图状态的唯一数据源；PathManager 只从 GridData 计算路径。
# 预览在 grid.duplicate() 的临时状态上进行，不修改正式地图/金币/敌人路径。
# ============================================================

signal path_changed

const C = preload("res://scripts/detour_config.gd")
const GD = preload("res://scripts/grid_data.gd")

var grid
var world_points: Array[Vector3] = []
var cell_path: Array[Vector2i] = []
var dynamic_blockers: Dictionary = {}
var _cached_length := 0.0

# V0.5 多路径：当前活跃分支路线 + 分流计数
var active_route: String = "north"
var route_paths: Dictionary = {}      # route_key -> Array[Vector2i]（当前可用路线）
var _route_cursor: int = 0            # 轮询分流游标
# 分流配置：三条路线按权重轮流，不因中线最短而被全选
const ROUTE_ORDER := ["north", "mid", "south"]

func _ready() -> void:
	reset_grid()

# ------------------------------------------------------------
# 初始化 / 复位
# ------------------------------------------------------------
func reset_grid() -> void:
	grid = GD.new()
	grid.setup()
	dynamic_blockers.clear()
	_rebuild_from_grid()

func _rebuild_from_grid() -> void:
	_recompute_routes()
	# 主路线取当前活跃分支；若不可用则回退到任意可用路线
	if not route_paths.has(active_route):
		for key in ROUTE_ORDER:
			if route_paths.has(key):
				active_route = key
				break
	cell_path = route_paths.get(active_route, calculate_path(grid))
	_sync_world_points()
	path_changed.emit()

# ------------------------------------------------------------
# V0.5 三分支路线：各分支独立展开格子，检查全段是否可通行。
# 中线只有 R1+R2 双拆后才可用；北/南线初始可用；建墙封住任一段则该分支不可通行。
# ------------------------------------------------------------
func _recompute_routes() -> void:
	route_paths = routes_on_grid(grid)

# 在指定 grid 快照上计算三条分支的完整格子序列（含公共段），返回当前可通行的分支。
# 纯函数：预览用临时 grid 调用，绝不修改正式地图。
func routes_on_grid(src_grid) -> Dictionary:
	var out: Dictionary = {}
	for key in C.ROUTES:
		var cells: Array[Vector2i] = []
		cells.append_array(C.COMMON_ENTRY_CELLS)
		var mid_points: Array = C.ROUTES[key]
		for i in range(1, mid_points.size()):  # 跳过首格（与入口末格 J1 重合）
			cells.append(mid_points[i])
		for i in range(1, C.COMMON_EXIT_CELLS.size()):  # 跳过首格（与分支末格 J2 重合）
			cells.append(C.COMMON_EXIT_CELLS[i])
		if _walkable_on(src_grid, cells):
			out[key] = cells
	return out

static func _walkable_on(src_grid, cells: Array) -> bool:
	for c in cells:
		if not src_grid.is_passable(c):
			return false
	return true

# 分支是否可通行（供 UI/测试查询）
func route_available(key: String) -> bool:
	return route_paths.has(key)

func get_route_cells(key: String) -> Array[Vector2i]:
	return route_paths.get(key, []).duplicate()

func get_active_route() -> String:
	return active_route

# 获取指定分支路线的世界坐标点序列（供敌人按分支生成路径）
func route_world_points(key: String) -> Array[Vector3]:
	var cells: Array = route_paths.get(key, [])
	var pts: Array[Vector3] = []
	for c in cells:
		pts.append(_cell_to_world(c))
	return pts

# 为某个已出生敌人重新规划其所在分支的剩余路径。
# 当路线变化（建墙/拆废墟）后调用：从敌人当前格接入新路线的等价位置继续前进。
# 返回新的完整点序列；若无法接入则返回空数组（调用方保留原路径）。
static func reroute_world_points(cells: Array[Vector2i], from_index: int) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	if cells.is_empty():
		return pts
	var start: int = clampi(from_index, 0, cells.size() - 1)
	for i in range(start, cells.size()):
		pts.append(_cell_to_world(cells[i]))
	return pts

# 按轮询选择一个当前可用的分支（分流：不让最短的中线独占出兵）
# 三段权重均等；若只有一条可用则返回那一条。
func pick_route_for_spawn() -> String:
	var available: Array[String] = []
	for key in ROUTE_ORDER:
		if route_paths.has(key):
			available.append(key)
	if available.is_empty():
		# 兜底：极端封路时仍给一条（理论上 _route_walkable 已避免）
		return active_route
	var chosen: String = available[_route_cursor % available.size()]
	_route_cursor += 1
	return chosen

# 切换活跃分支并同步正式路径（准备阶段或出兵前调用）
func set_active_route(key: String) -> bool:
	if not route_paths.has(key):
		return false
	active_route = key
	cell_path = route_paths[key]
	_sync_world_points()
	path_changed.emit()
	return true

# 兼容旧接口：V0.3.x 调用的 rebuild() 仍在，语义为"按当前 grid 重算"
func rebuild() -> void:
	_rebuild_from_grid()

func _sync_world_points() -> void:
	world_points.clear()
	for c in cell_path:
		world_points.append(_cell_to_world(c))
	_cached_length = 0.0
	for i in range(world_points.size() - 1):
		_cached_length += world_points[i].distance_to(world_points[i + 1])

static func _cell_to_world(cell: Vector2i) -> Vector3:
	return C.grid_to_world(cell.x, cell.y, C.ROAD_Y + 0.30)

# ------------------------------------------------------------
# A* 四方向寻路：禁止斜穿墙体/障碍拐角
# ------------------------------------------------------------
func calculate_path(src_grid,
		start: Vector2i = C.ENTRY_CELL, goal: Vector2i = C.CORE_CELL,
		proposed_wall := Vector2i(-1, -1)) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if src_grid == null or not src_grid.in_bounds(start) or not src_grid.in_bounds(goal):
		return result
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(Vector2i.ZERO, Vector2i(C.GRID_W, C.GRID_H))
	astar.cell_size = Vector2(C.CELL, C.CELL)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	astar.update()
	for c in src_grid.cells:
		var cell = src_grid.cells[c]
		if not cell.passable or dynamic_blockers.has(c) or c == proposed_wall:
			astar.set_point_solid(cell.coord, true)
	var ids := astar.get_id_path(start, goal)
	for p in ids:
		result.append(Vector2i(p.x, p.y))
	return result

# ------------------------------------------------------------
# 任务要求的公开接口
# ------------------------------------------------------------
func get_current_path() -> Array[Vector3]:
	return world_points.duplicate()

func get_current_cells() -> Array[Vector2i]:
	return cell_path.duplicate()

func get_path_length() -> float:
	return _cached_length

func get_points() -> Array[Vector3]:
	return world_points.duplicate()

# 供视觉道路使用：把共线的连续格压缩为折点，保持 V0.3 道路美术不变
func get_waypoints() -> Array[Vector3]:
	var cells := cell_path
	var turns: Array[Vector2i] = []
	if cells.is_empty():
		return []
	turns.append(cells[0])
	for i in range(1, cells.size() - 1):
		var a: Vector2i = cells[i - 1]
		var b: Vector2i = cells[i]
		var c: Vector2i = cells[i + 1]
		var d1 := Vector2i(b.x - a.x, b.y - a.y)
		var d2 := Vector2i(c.x - b.x, c.y - b.y)
		if d1 != d2:
			turns.append(b)
	turns.append(cells[cells.size() - 1])
	var pts: Array[Vector3] = []
	for t in turns:
		pts.append(_cell_to_world(t))
	return pts

func get_point(index: int) -> Vector3:
	if index < 0 or index >= world_points.size():
		return Vector3.ZERO
	return world_points[index]

func point_count() -> int:
	return world_points.size()

func total_length() -> float:
	return _cached_length

# ============================================================
# V0.4.5 炮塔覆盖计算（纯数据，不改任何数值/寻路规则）
# 口径与运行时 DetourTower._in_range() 完全一致：XZ 平面欧氏距离 + 真实射程。
# 路线格中心采样，因此统计的是“能覆盖多少个路线格”；运行时敌人在连续路径上移动。
# ============================================================
static func pad_xz(pad: Vector2i) -> Vector2:
	var w := C.grid_to_world(pad.x, pad.y, 0.0)
	return Vector2(w.x, w.z)

static func cell_xz(cell: Vector2i) -> Vector2:
	var w := C.grid_to_world(cell.x, cell.y, 0.0)
	return Vector2(w.x, w.z)

# 某塔种在某建造平台、对当前路线 path 的覆盖结果。
# 返回 {count, total, cells(被覆盖的路线格下标数组), flags(每格 0/1)}
# range_override > 0 时用它替代表内基础射程（用于把高地加成算进预览/提示，
# 使面板显示的覆盖与实际建塔后的覆盖一致）。
func coverage_for(type: String, pad: Vector2i, path: Array,
		range_override: float = -1.0) -> Dictionary:
	var out := {"count": 0, "total": path.size(), "cells": [], "flags": []}
	if not C.TOWERS.has(type):
		return out
	var r: float = float(C.TOWERS[type]["range"]) if range_override <= 0.0 else range_override
	var r2 := r * r
	var p := pad_xz(pad)
	for i in range(path.size()):
		var c: Vector2i = path[i]
		var q := cell_xz(c)
		var d := q - p
		var inside: bool = d.dot(d) <= r2 + 0.000001
		out["flags"].append(1 if inside else 0)
		if inside:
			out["cells"].append(i)
			out["count"] = int(out["count"]) + 1
	return out

# ============================================================
# V0.5.1 视线判定（纯数据）：网格射线检查两格之间是否有高墙阻挡。
# 只把玩家战术墙 (TerrainType.WALL) 视为完整高墙；静态障碍视为低矮掩体，不阻挡。
# 采用 supercover 网格步进，任意经过的阻挡格都会遮断视线。
# ============================================================
static func has_line_of_sight(src_grid, from_cell: Vector2i, to_pos: Vector3) -> bool:
	if src_grid == null:
		return true
	var to_cell := Vector2i(
		roundi(to_pos.x / C.CELL + (C.GRID_W - 1) * 0.5),
		roundi(to_pos.z / C.CELL + (C.GRID_H - 1) * 0.5))
	if from_cell == to_cell:
		return true
	var dx: int = absi(to_cell.x - from_cell.x)
	var dy: int = absi(to_cell.y - from_cell.y)
	var sx: int = 1 if from_cell.x < to_cell.x else -1
	var sy: int = 1 if from_cell.y < to_cell.y else -1
	var err := dx - dy
	var x: int = from_cell.x
	var y: int = from_cell.y
	var guard := 0
	while guard < 128:
		guard += 1
		if not (x == from_cell.x and y == from_cell.y):
			var cell := Vector2i(x, y)
			# 只把玩家战术墙视为完整高墙；静态障碍/废墟是低矮掩体，不完全阻挡
			if src_grid.is_wall(cell):
				return false
		if x == to_cell.x and y == to_cell.y:
			break
		var e2 := 2 * err
		if e2 > -dy:
			err -= dy
			x += sx
		if e2 < dx:
			err += dx
			y += sy
	return true

# 高地平台查询：返回该平台是否在制高点（供塔叠加射程/爆炸加成）
static func is_high_ground(cell: Vector2i) -> bool:
	return C.HIGH_GROUND_PADS.has(cell)

static func tower_range(type: String, pad: Vector2i) -> float:
	if not C.TOWERS.has(type):
		return 0.0
	return float(C.TOWERS[type]["range"]) + (C.HIGH_GROUND_RANGE_BONUS if is_high_ground(pad) else 0.0)

# 按 BUILD_CELLS 顺序计算各平台的实际射程覆盖。
func coverage_all(type: String, path: Array, range_bonus: float = 0.0) -> Array:
	var out: Array = []
	for pad in C.BUILD_CELLS:
		var cov := coverage_for(type, pad, path, tower_range(type, pad) + range_bonus)
		out.append({"pad": pad, "count": cov["count"], "cells": (cov["cells"] as Array).duplicate()})
	return out

# 归一化进度：越接近 1 越靠近核心（炮塔索敌依据）
func progress_at(pos: Vector3, from_index: int) -> float:
	if world_points.is_empty():
		return 0.0
	var travelled := 0.0
	for i in range(min(from_index, world_points.size() - 1)):
		travelled += world_points[i].distance_to(world_points[i + 1])
	if from_index < world_points.size() - 1:
		travelled += world_points[from_index].distance_to(pos)
	return clampf(travelled / maxf(_cached_length, 0.001), 0.0, 1.0)

# ------------------------------------------------------------
# V0.5.2 跨路线进度修正
# 上面 progress_at() 用的是【主路线】的 world_points 与 _cached_length，
# 但 V0.5 分流后每个敌人有自己的 path / path_index。用主路线的几何去解释
# 另一条分支的下标，得到的是错误且非单调的进度（实测南线 idx8 被报成 0.50，
# 真实约 0.31），排序结果会在两个敌人之间反复翻转 → 炮塔每帧换目标。
# 下面这组函数按【给定路线自身】的几何与总长计算，路线之间可比。
# ------------------------------------------------------------

# 按给定路线点序列的累计长度（惰性预计算，敌人侧缓存后 O(1) 查询）
static func cumulative_lengths(points: Array[Vector3]) -> Array[float]:
	var cum: Array[float] = []
	if points.is_empty():
		return cum
	cum.append(0.0)
	for i in range(points.size() - 1):
		cum.append(cum[i] + points[i].distance_to(points[i + 1]))
	return cum

# 给定路线自身几何下的归一化进度 [0,1]
static func path_progress(points: Array[Vector3], from_index: int, pos: Vector3) -> float:
	if points.size() < 2:
		return 0.0
	var total := 0.0
	for i in range(points.size() - 1):
		total += points[i].distance_to(points[i + 1])
	if total <= 0.001:
		return 0.0
	var idx := clampi(from_index, 0, points.size() - 1)
	var travelled := 0.0
	for i in range(idx):
		travelled += points[i].distance_to(points[i + 1])
	if idx < points.size() - 1:
		travelled += points[idx].distance_to(pos)
	return clampf(travelled / total, 0.0, 1.0)

# 用预计算的累计长度做 O(1) 进度查询（敌人每帧调用这个）
static func path_progress_cached(points: Array[Vector3], cum: Array[float],
		from_index: int, pos: Vector3) -> float:
	if points.size() < 2 or cum.size() != points.size():
		return 0.0
	var total := cum[cum.size() - 1]
	if total <= 0.001:
		return 0.0
	var idx := clampi(from_index, 0, points.size() - 1)
	var travelled := cum[idx]
	if idx < points.size() - 1:
		travelled += points[idx].distance_to(pos)
	return clampf(travelled / total, 0.0, 1.0)

# ------------------------------------------------------------
# 地形变更：op = "clear_rubble" / "build_wall" / "remove_wall"
# ------------------------------------------------------------
static func _apply_op(target, op: String, cell: Vector2i) -> bool:
	match op:
		"clear_rubble": return target.clear_rubble(cell)
		"build_wall": return target.place_wall(cell)
		"remove_wall": return target.remove_wall(cell)
	return false

# 只校验，不改任何正式状态（当前合法性 + 三分支连通性）
# 返回 {ok, reason, length, delta, path, routes, opened_route, closed_routes}
# routes: Dictionary route_key -> 长度（改造后可用分支）
func validate_terrain_change(op: String, cell: Vector2i) -> Dictionary:
	var info := {"ok": false, "reason": "", "length": 0.0, "delta": 0.0,
		"path": [], "routes": {}, "opened_route": "", "closed_routes": []}
	if op == "build_wall" and grid.wall_count() >= C.WALL_LIMIT:
		info.reason = "墙体已达上限 %d/%d" % [C.WALL_LIMIT, C.WALL_LIMIT]
		return info
	var tmp = grid.duplicate()
	if not _apply_op(tmp, op, cell):
		info.reason = "该网格不允许此操作"
		return info
	var new_routes := routes_on_grid(tmp)
	if new_routes.is_empty():
		info.reason = C.BLOCKED_WALL_TEXT
		return info
	# 各分支改造后长度
	var lengths: Dictionary = {}
	for key in new_routes:
		lengths[key] = _path_length(new_routes[key])
	info["routes"] = lengths
	# 新开放/关闭的分支（对比正式状态）
	for key in ROUTE_ORDER:
		var was := route_paths.has(key)
		var now := new_routes.has(key)
		if now and not was:
			info["opened_route"] = key
		if was and not now:
			(info["closed_routes"] as Array).append(key)
	# 主显示路径：优先当前活跃分支（若仍可用），否则第一条可用分支
	var show_key := active_route
	if not new_routes.has(show_key):
		show_key = ROUTE_ORDER[0]
		for key in ROUTE_ORDER:
			if new_routes.has(key):
				show_key = key
				break
	var p: Array = new_routes[show_key]
	var length: float = lengths[show_key]
	info.ok = true
	info.length = length
	info.delta = length - _cached_length
	info.path = p
	return info

# 预览：使用临时地图状态，绝不修改正式地图、敌人路径与金币
func preview_terrain_change(op: String, cell: Vector2i) -> Dictionary:
	return validate_terrain_change(op, cell)

# 确认后才产生副作用：扣款由调用方执行，这里只更新网格与正式路线
func apply_terrain_change(op: String, cell: Vector2i) -> bool:
	var check := validate_terrain_change(op, cell)
	if not bool(check["ok"]):
		return false
	if not _apply_op(grid, op, cell):
		return false
	_rebuild_from_grid()
	return true

# 兼容 V0.3 预留接口
func set_cell_blocked(cell: Vector2i, blocked: bool) -> void:
	if blocked:
		dynamic_blockers[cell] = true
	else:
		dynamic_blockers.erase(cell)
	_rebuild_from_grid()

func compute_dynamic_path(start_cell: Vector2i, goal_cell: Vector2i,
		proposed_wall := Vector2i(-1, -1)) -> Array[Vector3]:
	var cells := calculate_path(grid, start_cell, goal_cell, proposed_wall)
	var pts: Array[Vector3] = []
	for c in cells:
		pts.append(_cell_to_world(c))
	return pts

# 用实际接入的分支计算赏金。只剩公共段时沿用当前主路线。
func route_for_detour(points: Array[Vector3]) -> String:
	var best_key := active_route
	var best_length := 0
	for key: String in route_paths:
		var cells: Array[Vector2i] = route_paths[key]
		var length := 0
		while length < mini(points.size(), cells.size()):
			if not points[-1 - length].is_equal_approx(_cell_to_world(cells[-1 - length])):
				break
			length += 1
		if length > best_length or (length == best_length and key == active_route):
			best_length = length
			best_key = key
	return best_key

static func _path_length(cells: Array) -> float:
	var total := 0.0
	for i in range(cells.size() - 1):
		total += _cell_to_world(cells[i]).distance_to(_cell_to_world(cells[i + 1]))
	return total
