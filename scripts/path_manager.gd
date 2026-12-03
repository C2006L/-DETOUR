extends Node
class_name PathManager

const C = preload("res://scripts/detour_config.gd")

signal path_changed

# ------------------------------------------------------------
# 路线适配器：把 TerrainGrid（纯数据）的快照翻译成格子路径 / 世界坐标
# 旧接口（rebuild/get_points/get_point/point_count/total_length/progress_at）
# 全部保留语义，V0.4 只是把数据来源从「配置常量」换成「地形快照」。
# ------------------------------------------------------------

var world_points: Array[Vector3] = []
var route_cells: Array[Vector2i] = []
var dynamic_blockers: Dictionary = {}
var _cached_length := 0.0
var _grid: TerrainGrid = null

func _ready() -> void:
	rebuild()

func rebuild() -> void:
	# 未接入地形快照时的兜底：按原始折点展开成逐格序列
	var cells: Array[Vector2i] = C.path_full_cells()
	apply_cells(cells)

func apply_cells(cells: Array[Vector2i]) -> void:
	route_cells = cells
	world_points.clear()
	for cell in cells:
		world_points.append(C.grid_to_world(cell.x, cell.y, C.ROAD_Y + 0.30))
	_cached_length = 0.0
	for i in range(world_points.size() - 1):
		_cached_length += world_points[i].distance_to(world_points[i + 1])
	path_changed.emit()

# ------------------------------------------------------------
# 动态寻路
# ------------------------------------------------------------
func compute_route(grid: TerrainGrid,
		start: Vector2i = C.ENTRY_CELL,
		goal: Vector2i = C.GOAL_CELL) -> Array[Vector2i]:
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(0, 0, C.GRID_W, C.GRID_H)
	astar.cell_size = Vector2(C.CELL, C.CELL)
	# 禁止斜向：不允许穿墙角，保证墙面/障碍的战术意义真实存在
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	astar.jumping_enabled = false
	astar.update()
	for y in range(C.GRID_H):
		for x in range(C.GRID_W):
			var cell := Vector2i(x, y)
			if not grid.is_passable(cell):
				astar.set_point_solid(cell, true)
	astar.set_point_solid(start, false)
	astar.set_point_solid(goal, false)
	var ids: Array[Vector2i] = astar.get_id_path(start, goal)
	return ids

func apply_grid(grid: TerrainGrid) -> bool:
	var cells := compute_route(grid)
	if cells.is_empty():
		return false
	_grid = grid
	apply_cells(cells)
	return true

func would_remain_connected(grid: TerrainGrid, wall_cell: Vector2i) -> bool:
	if not grid.can_place_wall(wall_cell):
		return false
	var probe := grid.duplicate()
	if not probe.commit_wall(wall_cell):
		return false
	var cells := compute_route(probe)
	return not cells.is_empty() and cells[cells.size() - 1] == C.GOAL_CELL

# 预览用：给定快照算出世界点（不污染正式路线）
func preview_points(grid: TerrainGrid) -> Array[Vector3]:
	var cells := compute_route(grid)
	var pts: Array[Vector3] = []
	for c in cells:
		pts.append(C.grid_to_world(c.x, c.y, C.ROAD_Y + 0.30))
	return pts

func route_length_of(grid: TerrainGrid) -> int:
	return compute_route(grid).size()

# ------------------------------------------------------------
func get_points() -> Array[Vector3]:
	return world_points.duplicate()

# 折点版本：合并同一直线上的连续格，供路面铺设/核心定位使用，
# 避免每格都生成转角节点导致路面拼缝与八角盘堆叠
func get_waypoints() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var n := world_points.size()
	if n == 0:
		return out
	for i in range(n):
		if i == 0 or i == n - 1:
			out.append(world_points[i])
			continue
		var d1 := (world_points[i] - world_points[i - 1]).normalized()
		var d2 := (world_points[i + 1] - world_points[i]).normalized()
		if d1.dot(d2) < 0.999:
			out.append(world_points[i])
	return out

func get_point(index: int) -> Vector3:
	if index < 0 or index >= world_points.size():
		return Vector3.ZERO
	return world_points[index]

func point_count() -> int:
	return world_points.size()

func total_length() -> float:
	return _cached_length

# 归一化进度：越接近 1 越靠近核心（用于炮塔优先索敌）
func progress_at(pos: Vector3, from_index: int) -> float:
	if world_points.is_empty():
		return 0.0
	var travelled := 0.0
	for i in range(min(from_index, world_points.size() - 1)):
		travelled += world_points[i].distance_to(world_points[i + 1])
	if from_index < world_points.size() - 1:
		travelled += world_points[from_index].distance_to(pos)
	return clampf(travelled / maxf(_cached_length, 0.001), 0.0, 1.0)

# ---- 兼容旧调用：手动阻塞（保留，动态改道走 TerrainGrid） ----
func set_cell_blocked(cell: Vector2i, blocked: bool) -> void:
	if blocked:
		dynamic_blockers[cell] = true
	else:
		dynamic_blockers.erase(cell)

func compute_dynamic_path(start_cell: Vector2i, goal_cell: Vector2i) -> Array[Vector3]:
	var grid := TerrainGrid.new()
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(0, 0, C.GRID_W, C.GRID_H)
	astar.cell_size = Vector2(C.CELL, C.CELL)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	astar.update()
	for y in range(C.GRID_H):
		for x in range(C.GRID_W):
			var cell := Vector2i(x, y)
			if not grid.is_passable(cell) or dynamic_blockers.has(cell):
				astar.set_point_solid(cell, true)
	astar.set_point_solid(start_cell, false)
	astar.set_point_solid(goal_cell, false)
	var result: Array[Vector3] = []
	for cell in astar.get_id_path(start_cell, goal_cell):
		result.append(C.grid_to_world(cell.x, cell.y, C.ROAD_Y + 0.30))
	return result
