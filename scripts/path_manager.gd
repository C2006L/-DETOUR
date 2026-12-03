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
	cell_path = calculate_path(grid)
	_sync_world_points()
	path_changed.emit()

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
		start: Vector2i = C.ENTRY_CELL, goal: Vector2i = C.CORE_CELL) -> Array[Vector2i]:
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
		if not cell.passable or dynamic_blockers.has(c):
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
# 地形变更：op = "clear_rubble" / "build_wall" / "remove_wall"
# ------------------------------------------------------------
static func _apply_op(target, op: String, cell: Vector2i) -> bool:
	match op:
		"clear_rubble": return target.clear_rubble(cell)
		"build_wall": return target.place_wall(cell)
		"remove_wall": return target.remove_wall(cell)
	return false

# 只校验，不改任何正式状态（当前合法性 + 连通性）
func validate_terrain_change(op: String, cell: Vector2i) -> Dictionary:
	var info := {"ok": false, "reason": "", "length": 0.0, "delta": 0.0, "path": []}
	if op == "build_wall" and grid.wall_count() >= C.WALL_LIMIT:
		info.reason = "墙体已达上限 %d/%d" % [C.WALL_LIMIT, C.WALL_LIMIT]
		return info
	var tmp = grid.duplicate()
	if not _apply_op(tmp, op, cell):
		info.reason = "该网格不允许此操作"
		return info
	var p := calculate_path(tmp)
	if p.is_empty():
		info.reason = C.BLOCKED_WALL_TEXT
		return info
	var length := _path_length(p)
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

func compute_dynamic_path(start_cell: Vector2i, goal_cell: Vector2i) -> Array[Vector3]:
	var cells := calculate_path(grid, start_cell, goal_cell)
	var pts: Array[Vector3] = []
	for c in cells:
		pts.append(_cell_to_world(c))
	return pts

static func _path_length(cells: Array) -> float:
	var total := 0.0
	for i in range(cells.size() - 1):
		total += _cell_to_world(cells[i]).distance_to(_cell_to_world(cells[i + 1]))
	return total
