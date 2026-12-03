extends RefCounted
class_name TerrainGrid

# ------------------------------------------------------------
# 地形格子数据层（纯数据，不碰任何节点 / 材质 / 相机）
# ------------------------------------------------------------
# 职责边界：
#   - 只回答「这格能不能走」「这格能不能建墙」，不负责寻路，也不负责渲染
#   - preview_* 一律返回副本，绝不修改自身；commit_* 才写数据并广播
#   - 墙体上限、拆除/建造合法性都在这里判定，经济结算留在 main
# ------------------------------------------------------------

const C = preload("res://scripts/detour_config.gd")

signal terrain_changed(cell: Vector2i)

var _walls: Dictionary = {}      # Vector2i -> true
var _cleared: Dictionary = {}    # Vector2i -> true
var _passable_base: Dictionary = {}
var _cell_type: Dictionary = {}  # Vector2i -> CellType（供视觉层查询）

func _init() -> void:
	setup_from_config()

func setup_from_config() -> void:
	_passable_base.clear()
	_cell_type.clear()
	_walls.clear()
	_cleared.clear()

	for cell in C.path_full_cells():
		_passable_base[cell] = true
		_cell_type[cell] = C.CellType.ROAD
	for cell in C.CORRIDOR_CELLS:
		_passable_base[cell] = true
		_cell_type[cell] = C.CellType.GROUND
	for cell in C.CORRIDOR_DOOR_CELLS:
		# 废墟格先标记为 RUBBLE；拆除后 is_passable 才放行
		_passable_base[cell] = true
		_cell_type[cell] = C.CellType.RUBBLE
	for cell in C.BUILD_CELLS:
		_cell_type[cell] = C.CellType.PAD
	for cell in C.RUBBLE_CELLS:
		if not _cell_type.has(cell):
			_cell_type[cell] = C.CellType.RUBBLE
	_cell_type[C.ENTRY_CELL] = C.CellType.ENTRY
	_cell_type[C.GOAL_CELL] = C.CellType.CORE

func get_type(cell: Vector2i) -> int:
	return int(_cell_type.get(cell, C.CellType.GROUND))

# ---------------- 查询 ----------------
func is_rubble(cell: Vector2i) -> bool:
	return C.RUBBLE_CELLS.has(cell)

func is_cleared(cell: Vector2i) -> bool:
	return _cleared.has(cell)

func has_wall(cell: Vector2i) -> bool:
	return _walls.has(cell)

func is_corridor_cell(cell: Vector2i) -> bool:
	return C.is_corridor(cell)

# 可通行 = 白名单内 且 无墙 且（非废墟 或 已拆除）
func is_passable(cell: Vector2i) -> bool:
	if not _passable_base.has(cell):
		return false
	if _walls.has(cell):
		return false
	if is_rubble(cell) and not _cleared.has(cell):
		return false
	return true

func wall_count() -> int:
	return _walls.size()

func cleared_count() -> int:
	return _cleared.size()

func wall_cells() -> Array:
	return _walls.keys()

# ---------------- 建墙合法性 ----------------
func can_place_wall(cell: Vector2i) -> bool:
	if not (C.TACTICAL_WALL_CELLS.has(cell) or C.CORRIDOR_WALL_CELLS.has(cell)):
		return false
	if _walls.has(cell):
		return false
	if wall_count() >= C.WALL_LIMIT:
		return false
	if cell == C.ENTRY_CELL or cell == C.GOAL_CELL:
		return false
	if C.BUILD_CELLS.has(cell):
		return false
	return true

# ---------------- 拆除合法性 ----------------
func can_clear_rubble(cell: Vector2i) -> bool:
	return is_rubble(cell) and not _cleared.has(cell)

# ---------------- 预览（隔离，不改 this） ----------------
func preview_wall(cell: Vector2i) -> TerrainGrid:
	var copy := duplicate()
	copy.commit_wall(cell)
	return copy

func preview_clear(cell: Vector2i) -> TerrainGrid:
	var copy := duplicate()
	copy.commit_clear(cell)
	return copy

# ---------------- 提交 ----------------
func commit_wall(cell: Vector2i) -> bool:
	if not can_place_wall(cell):
		return false
	_walls[cell] = true
	_cell_type[cell] = C.CellType.WALL
	terrain_changed.emit(cell)
	return true

func commit_clear(cell: Vector2i) -> bool:
	if not can_clear_rubble(cell):
		return false
	_cleared[cell] = true
	_cell_type[cell] = C.CellType.ROAD
	terrain_changed.emit(cell)
	return true

func duplicate() -> TerrainGrid:
	var g := TerrainGrid.new()
	g._walls = _walls.duplicate()
	g._cleared = _cleared.duplicate()
	g._passable_base = _passable_base.duplicate()
	g._cell_type = _cell_type.duplicate()
	return g
