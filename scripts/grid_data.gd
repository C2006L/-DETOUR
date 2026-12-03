extends RefCounted
class_name GridData

# ============================================================
# V0.4 统一网格数据模型
# 每个格子独立记录：地形类型 / 敌人可通行 / 可建墙 / 可建塔 /
# 是否存在可拆废墟 / 是否被占用 / 对应视觉对象。
# 四层属性彼此分离，不把通行性与地形类型混为一个属性。
# 本脚本只存数据，不含 A* 与视觉逻辑。
# ============================================================

const C = preload("res://scripts/detour_config.gd")

enum TerrainType {
	GROUND,    # 装饰地面：不可通行，不可建墙
	ROAD,      # 原始固定路线
	CORRIDOR,  # 拆除废墟后开放的新通道
	PAD,       # 炮塔平台：不可通行、不可建墙、可建塔
	OBSTACLE,  # 固定障碍/边界：不可通行、不可建墙
	RUBBLE,    # 废墟：占据格，拆除后才开放
	WALL,      # 玩家战术墙：不可通行
	ENTRY,     # 敌人入口
	CORE,      # 核心
}

class GridCell extends RefCounted:
	var coord: Vector2i
	var terrain: int = TerrainType.GROUND
	var passable: bool = false
	var buildable_wall: bool = false
	var buildable_tower: bool = false
	var removable_rubble: bool = false
	var occupied: String = ""      # "" / "wall" / "tower"
	var visual: Node3D = null
	var rubble_index: int = -1
	var prev_terrain: int = -1     # 建墙前地形，拆墙后恢复
	var prev_passable: bool = false

	func duplicate() -> GridCell:
		var c := GridCell.new()
		c.coord = coord
		c.terrain = terrain
		c.passable = passable
		c.buildable_wall = buildable_wall
		c.buildable_tower = buildable_tower
		c.removable_rubble = removable_rubble
		c.occupied = occupied
		c.visual = visual
		c.rubble_index = rubble_index
		c.prev_terrain = prev_terrain
		c.prev_passable = prev_passable
		return c

var width: int = C.GRID_W
var height: int = C.GRID_H
var cells: Dictionary = {}  # Vector2i -> GridCell

static func expand_poly_path(points: Array) -> Array[Vector2i]:
	# 把折点序列展开为完整格子序列（只走上下左右，不斜穿）
	var out: Array[Vector2i] = []
	for i in range(points.size() - 1):
		var a: Vector2i = points[i]
		var b: Vector2i = points[i + 1]
		var sx := 1 if b.x > a.x else (-1 if b.x < a.x else 0)
		var sy := 1 if b.y > a.y else (-1 if b.y < a.y else 0)
		var x := a.x
		var y := a.y
		while true:
			var c := Vector2i(x, y)
			if not out.has(c):
				out.append(c)
			if c == b:
				break
			x += sx
			y += sy
	return out

func _ready() -> void:
	pass  # RefCounted 不使用 _ready

func setup() -> void:
	_reset_data()

func _reset_data() -> void:
	cells.clear()
	for gx in range(width):
		for gy in range(height):
			var c := GridCell.new()
			c.coord = Vector2i(gx, gy)
			cells[c.coord] = c

	# 边界障碍（入口格除外）
	for gx in range(width):
		for gy in range(height):
			var edge := gx == 0 or gy == 0 or gx == width - 1 or gy == height - 1
			if not edge:
				continue
			var c: GridCell = cells[Vector2i(gx, gy)]
			c.terrain = TerrainType.OBSTACLE

	# 固定障碍
	for v in C.STATIC_OBSTACLE_CELLS:
		var c: GridCell = cells.get(v) as GridCell
		if c:
			c.terrain = TerrainType.OBSTACLE

	# 原始路线（完整格子）
	for v in expand_poly_path(C.PATH_CELLS):
		var c: GridCell = cells[v]
		c.terrain = TerrainType.ROAD
		c.passable = true

	# 炮塔平台：覆盖掉障碍/地面，但不可通行
	for i in range(C.BUILD_CELLS.size()):
		var c: GridCell = cells[C.BUILD_CELLS[i]]
		c.terrain = TerrainType.PAD
		c.passable = false
		c.buildable_tower = true
		c.buildable_wall = false

	# 可拆废墟：占据格、不可通行
	for i in range(C.RUBBLE_CELLS.size()):
		var c: GridCell = cells[C.RUBBLE_CELLS[i]]
		c.terrain = TerrainType.RUBBLE
		c.passable = false
		c.removable_rubble = true
		c.rubble_index = i

	# 中央横廊空格：设计为 R1(6,7) 与 R2(11,7) 全部拆除后才【整体开放】。
	# 因为左横廊 (4,7)(5,7)(7,7) 各自直接连着主路 (3,7)/(8,7)，若初始就 passable，
	# 单独拆掉 (6,7) 便会形成捷径（实测 37→29），违背"两处共同打通"的设计。
	# 因此横廊格初始 passable=false，只有 _central_corridor_open() 成立才整体开放。
	for v in C.CORRIDOR_LEFT_CELLS:
		var c: GridCell = cells[v]
		if not c.removable_rubble:
			c.terrain = TerrainType.CORRIDOR
			c.passable = false
	for v in C.CORRIDOR_RIGHT_CELLS:
		var c: GridCell = cells[v]
		if not c.removable_rubble:
			c.terrain = TerrainType.CORRIDOR
			c.passable = false
	for v in C.CORRIDOR_SIDE_CELLS:
		var c: GridCell = cells[v]
		if not c.removable_rubble:
			c.terrain = TerrainType.CORRIDOR

	# 入口 / 核心
	var entry: GridCell = cells[C.ENTRY_CELL]
	entry.terrain = TerrainType.ENTRY
	entry.passable = true
	var core: GridCell = cells[C.CORE_CELL]
	core.terrain = TerrainType.CORE
	core.passable = true

	# 战术墙位白名单：只允许在已有道路/横廊格建墙
	for v in C.TACTICAL_WALL_CELLS:
		var c: GridCell = cells.get(v) as GridCell
		if c == null:
			continue
		if c.terrain == TerrainType.ROAD or c.terrain == TerrainType.CORRIDOR:
			c.buildable_wall = true

func duplicate() -> RefCounted:
	# 深拷贝：预览必须使用临时地图状态，不修改正式数据
	var g = get_script().new()
	g.width = width
	g.height = height
	g.cells.clear()
	for k in cells:
		var c: GridCell = cells[k]
		g.cells[k] = c.duplicate()
	return g

func reset() -> void:
	_reset_data()

func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < width and cell.y >= 0 and cell.y < height

func get_cell(cell: Vector2i) -> GridCell:
	return cells.get(cell) as GridCell

func get_terrain(cell: Vector2i) -> int:
	var c := get_cell(cell)
	return c.terrain if c else TerrainType.GROUND

func is_passable(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	return c != null and c.passable

func can_build_wall(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	if c == null or not c.buildable_wall or c.occupied != "":
		return false
	return c.terrain == TerrainType.ROAD or c.terrain == TerrainType.CORRIDOR

func can_build_tower(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	return c != null and c.buildable_tower and c.occupied == ""

func can_clear_rubble(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	return c != null and c.removable_rubble

func is_wall(cell: Vector2i) -> bool:
	return get_terrain(cell) == TerrainType.WALL

func wall_count() -> int:
	var n := 0
	for k in cells:
		var c: GridCell = cells[k]
		if c.terrain == TerrainType.WALL:
			n += 1
	return n

func cleared_rubble_count() -> int:
	var n := 0
	for k in cells:
		var c: GridCell = cells[k]
		if c.terrain == TerrainType.RUBBLE and not c.removable_rubble:
			n += 1
	return n

# ------------------------------------------------------------
# 地形变更：只改数据，视觉更新由调用方负责
# ------------------------------------------------------------
# 中央横廊是否整体开放：R1(6,7) 与 R2(11,7) 都必须已拆。
func central_corridor_open() -> bool:
	var r1: GridCell = cells.get(C.RUBBLE_CELLS[0]) as GridCell
	var r2: GridCell = cells.get(C.RUBBLE_CELLS[1]) as GridCell
	return r1 != null and r2 != null and not r1.removable_rubble and not r2.removable_rubble

func clear_rubble(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	if c == null or not c.removable_rubble:
		return false
	c.removable_rubble = false
	c.terrain = TerrainType.CORRIDOR
	# 侧边废墟 (16,11) 是独立经济点，拆除后自身可通行即可（不接主路线）。
	if cell == C.RUBBLE_CELLS[2]:
		c.passable = true
		return true
	# 中央横廊两处：仅当两处都拆除才整体开放；单拆时该格保持关闭，路线不变。
	c.passable = central_corridor_open()
	if c.passable:
		for v in C.CORRIDOR_LEFT_CELLS:
			var lc: GridCell = cells[v]
			# 已建战术墙的格子保持不可通行，避免拆第二处废墟时把墙"冲开"
			if not lc.removable_rubble and lc.terrain != TerrainType.WALL:
				lc.passable = true
		for v in C.CORRIDOR_RIGHT_CELLS:
			var rc: GridCell = cells[v]
			if not rc.removable_rubble and rc.terrain != TerrainType.WALL:
				rc.passable = true
	return true

func place_wall(cell: Vector2i) -> bool:
	if not can_build_wall(cell):
		return false
	var c := get_cell(cell)
	c.prev_terrain = c.terrain
	c.prev_passable = c.passable
	c.terrain = TerrainType.WALL
	c.passable = false
	c.occupied = "wall"
	return true

func remove_wall(cell: Vector2i) -> bool:
	var c := get_cell(cell)
	if c == null or c.terrain != TerrainType.WALL:
		return false
	# 恢复原有地形状态（不是无条件设为可通行）
	c.terrain = c.prev_terrain if c.prev_terrain >= 0 else TerrainType.ROAD
	c.passable = c.prev_passable
	c.prev_terrain = -1
	c.occupied = ""
	return true

func set_tower_occupancy(cell: Vector2i, occupied_by_tower: bool) -> void:
	var c := get_cell(cell)
	if c == null:
		return
	c.occupied = "tower" if occupied_by_tower else ""

func get_all_passable() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k in cells:
		var c: GridCell = cells[k]
		if c.passable:
			out.append(c.coord)
	return out
