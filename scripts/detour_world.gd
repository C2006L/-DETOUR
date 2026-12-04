extends Node3D
class_name DetourWorld

# ------------------------------------------------------------
# 地图视觉层：只负责场景搭建，不含游戏逻辑。
# 保留逻辑层依赖的全部接口：build_pads / rubble_nodes / core_node /
# entry_node / main_camera / world_root，以及 slot_index、rubble_index 元数据。
# ------------------------------------------------------------

const VF = preload("res://scripts/voxel_factory.gd")
const M = preload("res://scripts/detour_materials.gd")
const C = preload("res://scripts/detour_config.gd")
const DM = preload("res://scripts/detour_models.gd")
const DP = preload("res://scripts/detour_props.gd")

var path_manager: PathManager
var build_pads: Array[Node3D] = []
var rubble_nodes: Array[Node3D] = []
var core_node: Node3D
var entry_node: Node3D
var main_camera: Camera3D
var world_root: Node3D

# V0.4 动态地形视觉
var _route_current: Node3D = null
var _route_predicted: Node3D = null
var _route_shown: bool = true
var _wall_nodes: Dictionary = {}  # Vector2i -> Node3D
var _walls_root: Node3D = null
var _dynamic_road: Node3D = null
var _preview_wall: Node3D = null
var _preview_wall_mat: StandardMaterial3D = null

# V0.4.2 交互视觉：废墟橙色轮廓 / 悬停格标记 / 路线重叠避让
var _rubble_outline: Node3D = null
var _rubble_outline_mat: StandardMaterial3D = null
var _hover_marker: Node3D = null
var _hover_marker_mat: StandardMaterial3D = null
var _current_cells: Array[Vector2i] = []

# V0.4.5 建造覆盖高亮：被选中炮塔射程覆盖的路线格标记
var _coverage_root: Node3D = null
var _coverage_mat: StandardMaterial3D = null

var _t := 0.0
var _core_ring_lo: Node3D
var _core_ring_hi: Node3D
var _core_crystal: MeshInstance3D
var _gate_veil: MeshInstance3D
var _core_light: OmniLight3D
var _core_glow: MeshInstance3D
var _core_health_ratio := 1.0

func build(manager: PathManager) -> void:
	path_manager = manager
	world_root = Node3D.new()
	world_root.name = "WorldRoot"
	add_child(world_root)
	_build_ground()
	_build_roads()
	_build_border()
	_build_pads()
	_build_rubble()
	_build_core_and_gate()
	_build_decor()
	_build_lighting()
	_walls_root = Node3D.new()
	_walls_root.name = "TacticalWalls"
	world_root.add_child(_walls_root)
	_route_current = Node3D.new()
	_route_current.name = "RouteCurrent"
	world_root.add_child(_route_current)
	_route_predicted = Node3D.new()
	_route_predicted.name = "RoutePredicted"
	world_root.add_child(_route_predicted)
	_ensure_interaction_markers()
	refresh_corridor_roads()
	refresh_route_lines()

func _process(delta: float) -> void:
	_t += delta
	if _core_ring_lo:
		_core_ring_lo.rotation.y = _t * 0.32
	if _core_ring_hi:
		_core_ring_hi.rotation.y = -_t * 0.48
	if _core_crystal:
		_core_crystal.rotation.y = _t * 0.22
		var pulse := 1.0 + sin(_t * (2.0 + (1.0 - _core_health_ratio) * 6.0)) * (0.04 + (1.0 - _core_health_ratio) * 0.10)
		_core_crystal.scale = Vector3.ONE * pulse
		_core_crystal.position.y = 1.10 + sin(_t * 1.6) * 0.05
	# 生命值反馈：血量越低，光越暗且闪烁越急，并偏红
	if _core_light:
		var warning := 1.0 - _core_health_ratio
		var flicker := 1.0 - warning * 0.45 * (0.5 + 0.5 * sin(_t * 9.0))
		_core_light.light_energy = (2.5 + _core_health_ratio * 2.5) * flicker
		_core_light.light_color = Color(1.0 - warning * 0.55, 0.55 + _core_health_ratio * 0.31, 0.35 + _core_health_ratio * 0.61)
	if _gate_veil:
		_gate_veil.scale.x = 0.02 * (1.0 + sin(_t * 4.0) * 0.35)

func set_core_health_ratio(ratio: float) -> void:
	_core_health_ratio = clampf(ratio, 0.0, 1.0)

# ============================================================
# V0.4 动态地形视觉：路线显示 / 墙体 / 预览
# ============================================================
static func _clear_children(node: Node3D) -> void:
	if node == null:
		return
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()

# 当前路线（暖黄色）与预测路线（青蓝色）
func refresh_route_lines() -> void:
	if path_manager == null:
		return
	_current_cells = path_manager.get_current_cells()
	_clear_children(_route_current)
	_clear_children(_route_predicted)
	if _route_current:
		_route_current.visible = _route_shown
	if _route_predicted:
		_route_predicted.visible = false
	if not _route_shown:
		return
	_draw_route(_route_current, _current_cells, Color(0.99, 0.80, 0.24), 0.10)

static func _seg_key(a: Vector2i, b: Vector2i) -> String:
	var ka := "%d,%d" % [a.x, a.y]
	var kb := "%d,%d" % [b.x, b.y]
	return ka + "|" + kb if ka < kb else kb + "|" + ka

static func _overlap_map(base: Array, candidate: Array, by_segment: bool) -> Dictionary:
	var known := {}
	if by_segment:
		for i in range(base.size() - 1):
			known[_seg_key(base[i], base[i + 1])] = true
	else:
		for c in base:
			known[c] = true
	var out := {}
	if by_segment:
		for i in range(candidate.size() - 1):
			var k := _seg_key(candidate[i], candidate[i + 1])
			if known.has(k):
				out[k] = true
	else:
		for c in candidate:
			if known.has(c):
				out[c] = true
	return out

func draw_predicted_route(cells: Array) -> void:
	if _route_predicted == null:
		return
	_clear_children(_route_predicted)
	if cells.is_empty():
		_route_predicted.visible = false
		return
	_route_predicted.visible = _route_shown
	# 重叠段改为侧向细线，保留暖黄底线的可读性，避免青蓝完全覆盖
	var segs := _overlap_map(_current_cells, cells, true)
	var nodes := _overlap_map(_current_cells, cells, false)
	_draw_route(_route_predicted, cells, Color(0.18, 0.86, 0.94), 0.13, segs, nodes, true)

func clear_predicted_route() -> void:
	if _route_predicted:
		_clear_children(_route_predicted)
		_route_predicted.visible = false

func set_route_visible(value: bool) -> void:
	_route_shown = value
	if _route_current:
		_route_current.visible = value
	if _route_predicted:
		_route_predicted.visible = value and _route_predicted.get_child_count() > 0

func is_route_visible() -> bool:
	return _route_shown

static func _draw_route(parent: Node3D, cells: Array, color: Color, y: float,
		overlap_segs = null, overlap_cells = null, lateral: bool = false) -> void:
	if parent == null or cells.size() < 2:
		return
	for i in range(cells.size() - 1):
		var a: Vector2i = cells[i]
		var b: Vector2i = cells[i + 1]
		var wa := C.grid_to_world(a.x, a.y, 0)
		var wb := C.grid_to_world(b.x, b.y, 0)
		var mid := (wa + wb) * 0.5
		var d := wb - wa
		var key := _seg_key(a, b)
		var overlapping: bool = overlap_segs != null and overlap_segs.has(key)
		var shift := Vector3.ZERO
		var thickness := 0.09
		if overlapping and lateral:
			shift = Vector3(-d.z, 0.0, d.x).normalized() * 0.115
			thickness = 0.032
		var seg := VF.pbox(parent, "Seg%d" % i,
			Vector3(d.length() * 0.62, 0.018, thickness),
			Vector3(mid.x + shift.x, y, mid.z + shift.z), "glass", color, 1.2)
		seg.rotation.y = -atan2(d.z, d.x)
		if overlapping:
			seg.set_meta("overlap", true)
		seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in range(cells.size()):
		var c: Vector2i = cells[i]
		var w := C.grid_to_world(c.x, c.y, 0)
		var overlapping: bool = overlap_cells != null and overlap_cells.has(c)
		var shift := Vector3.ZERO
		var radius := 0.07
		if overlapping and lateral:
			var dir := Vector3(1, 0, 0)
			if i < cells.size() - 1:
				var nxt := C.grid_to_world(cells[i + 1].x, cells[i + 1].y, 0)
				dir = nxt - w
			elif i > 0:
				var prv := C.grid_to_world(cells[i - 1].x, cells[i - 1].y, 0)
				dir = w - prv
			if dir.length_squared() > 0.0:
				dir = dir.normalized()
			shift = Vector3(-dir.z, 0.0, dir.x) * 0.115
			radius = 0.035
		var dot := VF.pcyl(parent, "Node", radius, 0.02,
			Vector3(w.x + shift.x, y + 0.004, w.z + shift.z), "glass", color, 1.0, 6)
		if overlapping:
			dot.set_meta("overlap", true)
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# 正式墙体（确认建造后添加）。along_x = 敌人沿 X 方向通过该格 → 墙体需横跨 Z（旋转 90°）
func add_wall(cell: Vector2i, along_x: bool = false) -> void:
	if _wall_nodes.has(cell):
		return
	var wall := DM.build_defense_wall()
	wall.position = C.grid_to_world(cell.x, cell.y, 0.20)
	if along_x:
		wall.rotation.y = PI * 0.5
	_wall_nodes[cell] = wall
	if _walls_root:
		_walls_root.add_child(wall)

# ------------------------------------------------------------
# 横廊铺装：废墟拆开后把新打通的路面补上（混凝土板 + 黄黑警示边 + 路缘 + 箭头）
# 纯视觉层，只读地形快照，不参与任何通行判定
# ------------------------------------------------------------
func refresh_corridor_roads() -> void:
	if path_manager == null or path_manager.grid == null or world_root == null:
		return
	if _dynamic_road == null:
		_dynamic_road = Node3D.new()
		_dynamic_road.name = "DynamicCorridor"
		world_root.add_child(_dynamic_road)
	_clear_children(_dynamic_road)
	var cells: Array = []
	cells.append_array(C.CORRIDOR_LEFT_CELLS)
	cells.append_array(C.CORRIDOR_RIGHT_CELLS)
	for cell in cells:
		# 已建墙的格保留路面（墙压在路面上），未打通的格不铺装
		if not (path_manager.grid.is_passable(cell) or path_manager.grid.is_wall(cell)):
			continue
		_corridor_tile(cell)

func _corridor_tile(cell: Vector2i) -> void:
	var wp := C.grid_to_world(cell.x, cell.y, 0.0)
	VF.pbox(_dynamic_road, "CorBase", Vector3(0.94, 0.10, 0.94),
		Vector3(wp.x, C.ROAD_Y - 0.015, wp.z), "darkmetal")
	VF.pbox(_dynamic_road, "CorPlate", Vector3(0.90, 0.055, 0.86),
		Vector3(wp.x, C.ROAD_Y + 0.035, wp.z), "concrete", Color(0.54, 0.53, 0.50))
	for side in [-1.0, 1.0]:
		var strip := VF.pbox(_dynamic_road, "CorHazard_%d" % int(side), Vector3(0.90, 0.03, 0.11),
			Vector3(wp.x, C.ROAD_Y + 0.075, wp.z + 0.50 * side), "hazard", Color.WHITE)
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		VF.pbox(_dynamic_road, "CorCurb_%d" % int(side), Vector3(0.92, 0.05, 0.10),
			Vector3(wp.x, C.ROAD_Y + 0.02, wp.z + 0.56 * side), "stone", Color(0.50, 0.48, 0.44))
	# 横廊固定沿 +X 通行，箭头统一朝东
	_road_arrow(_dynamic_road, Vector3(wp.x, C.ROAD_Y + 0.068, wp.z), 0.0)

func remove_wall(cell: Vector2i) -> void:
	var node: Node3D = _wall_nodes.get(cell) as Node3D
	if is_instance_valid(node):
		node.queue_free()
	_wall_nodes.erase(cell)

func clear_walls() -> void:
	for k in _wall_nodes:
		var node: Node3D = _wall_nodes[k]
		if is_instance_valid(node):
			node.queue_free()
	_wall_nodes.clear()

func get_wall_node(cell: Vector2i) -> Node3D:
	return _wall_nodes.get(cell) as Node3D

# 半透明墙体预览三态：change=青绿（会改道）/ noop=黄（合法但不改道）/ invalid=红（非法或封路）
func show_wall_preview(cell: Vector2i, state: Variant, along_x: bool = false) -> void:
	var resolved := "change"
	if state is bool:
		resolved = "change" if state else "invalid"
	elif state is String:
		resolved = String(state)
	if _preview_wall == null:
		_preview_wall = DM.build_defense_wall()
		_preview_wall.name = "WallPreview"
		_preview_wall_mat = StandardMaterial3D.new()
		_preview_wall_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_preview_wall_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		for mi in _preview_wall.find_children("*", "MeshInstance3D", true, false):
			var mesh: MeshInstance3D = mi as MeshInstance3D
			mesh.material_override = _preview_wall_mat
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_preview_wall)
	if _preview_wall_mat != null:
		var rgb := Color(0.18, 0.86, 0.94)
		match resolved:
			"noop":
				rgb = Color(0.99, 0.80, 0.24)
			"invalid":
				rgb = Color(0.92, 0.22, 0.18)
		_preview_wall_mat.albedo_color = Color(rgb.r, rgb.g, rgb.b, 0.42)
		_preview_wall_mat.emission_enabled = true
		_preview_wall_mat.emission = rgb
		_preview_wall_mat.emission_energy_multiplier = 0.30
	_preview_wall.set_meta("preview_state", resolved)
	_preview_wall.visible = true
	_preview_wall.position = C.grid_to_world(cell.x, cell.y, 0.20)
	_preview_wall.rotation.y = PI * 0.5 if along_x else 0.0

func wall_preview_state() -> String:
	return String(_preview_wall.get_meta("preview_state", "")) if is_instance_valid(_preview_wall) else ""

func wall_preview_tint() -> Color:
	return _preview_wall_mat.albedo_color if _preview_wall_mat != null else Color.TRANSPARENT

func hide_wall_preview() -> void:
	if is_instance_valid(_preview_wall):
		_preview_wall.visible = false

# ------------------------------------------------------------
# V0.4.2 悬停标记：橙色废墟轮廓 + 半透明格子角标
# ------------------------------------------------------------
static func _corner_brackets(parent: Node3D, mat: Material, name_prefix: String,
		y: float, arm: float, offset: float) -> void:
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var a := MeshInstance3D.new()
			a.name = "%s_X" % name_prefix
			a.mesh = BoxMesh.new()
			(a.mesh as BoxMesh).size = Vector3(arm, 0.035, 0.055)
			a.position = Vector3(sx * offset, y, sz * (offset + arm * 0.5))
			a.material_override = mat
			a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(a)
			var b := MeshInstance3D.new()
			b.name = "%s_Z" % name_prefix
			b.mesh = BoxMesh.new()
			(b.mesh as BoxMesh).size = Vector3(0.055, 0.035, arm)
			b.position = Vector3(sx * (offset + arm * 0.5), y, sz * offset)
			b.material_override = mat
			b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(b)

func _ensure_interaction_markers() -> void:
	if _rubble_outline == null:
		_rubble_outline = Node3D.new()
		_rubble_outline.name = "RubbleHoverOutline"
		_rubble_outline_mat = StandardMaterial3D.new()
		_rubble_outline_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_rubble_outline_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_rubble_outline_mat.albedo_color = Color(0.97, 0.51, 0.13, 0.95)
		_rubble_outline_mat.emission_enabled = true
		_rubble_outline_mat.emission = Color(0.97, 0.51, 0.13)
		_rubble_outline_mat.emission_energy_multiplier = 0.8
		_corner_brackets(_rubble_outline, _rubble_outline_mat, "RBracket", 0.0, 0.34, 0.40)
		world_root.add_child(_rubble_outline)
		_rubble_outline.visible = false
	if _hover_marker == null:
		_hover_marker = Node3D.new()
		_hover_marker.name = "CellHoverMarker"
		_hover_marker_mat = StandardMaterial3D.new()
		_hover_marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_hover_marker_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_hover_marker_mat.albedo_color = Color(0.18, 0.86, 0.94, 0.70)
		_corner_brackets(_hover_marker, _hover_marker_mat, "HBracket", 0.0, 0.22, 0.40)
		world_root.add_child(_hover_marker)
		_hover_marker.visible = false

func show_rubble_outline(cell: Vector2i) -> void:
	_ensure_interaction_markers()
	if _rubble_outline:
		_rubble_outline.visible = true
		_rubble_outline.position = C.grid_to_world(cell.x, cell.y, 0.66)

func hide_rubble_outline() -> void:
	if is_instance_valid(_rubble_outline):
		_rubble_outline.visible = false

func rubble_outline_visible() -> bool:
	return is_instance_valid(_rubble_outline) and _rubble_outline.visible

func show_hover_cell(cell: Vector2i, tint: Color) -> void:
	_ensure_interaction_markers()
	if _hover_marker:
		_hover_marker.visible = true
		_hover_marker.position = C.grid_to_world(cell.x, cell.y, 0.26)
		if _hover_marker_mat:
			_hover_marker_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.70)

func hide_hover_cell() -> void:
	if is_instance_valid(_hover_marker):
		_hover_marker.visible = false

# ------------------------------------------------------------
# V0.4.5 建造覆盖高亮：在给定路线格下标处放置发光标记。
# 仅视觉，不参与任何判定；零覆盖时调用方传空数组即可清除。
# ------------------------------------------------------------
func show_coverage(cell_indices: Array, tint: Color) -> void:
	if _coverage_root == null:
		_coverage_root = Node3D.new()
		_coverage_root.name = "CoverageHighlight"
		_coverage_mat = StandardMaterial3D.new()
		_coverage_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_coverage_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_coverage_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.62)
		_coverage_mat.emission_enabled = true
		_coverage_mat.emission = tint
		_coverage_mat.emission_energy_multiplier = 0.35
		world_root.add_child(_coverage_root)
	_clear_children(_coverage_root)
	if _coverage_mat != null:
		_coverage_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.62)
		_coverage_mat.emission = tint
	for idx in cell_indices:
		var i: int = int(idx)
		if i < 0 or i >= _current_cells.size():
			continue
		var c: Vector2i = _current_cells[i]
		var w := C.grid_to_world(c.x, c.y, 0)
		var dot := VF.pcyl(_coverage_root, "CovNode", 0.16, 0.022,
			Vector3(w.x, 0.175, w.z), "glass", tint, 1.2, 8)
		dot.material_override = _coverage_mat
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_coverage_root.visible = true

func clear_coverage() -> void:
	if is_instance_valid(_coverage_root):
		_clear_children(_coverage_root)
		_coverage_root.visible = false

func coverage_node_count() -> int:
	return _coverage_root.get_child_count() if is_instance_valid(_coverage_root) else 0

# ------------------------------------------------------------
static func _height_at(gx: int, gy: int) -> float:
	var outer := gx <= 0 or gy <= 0 or gx >= C.GRID_W - 1 or gy >= C.GRID_H - 1
	if outer:
		return 0.22
	return sin(float(gx) * 0.9 + float(gy) * 0.4) * 0.05 + cos(float(gy) * 1.1 - float(gx) * 0.5) * 0.04

static func _hash(a: int, b: int) -> float:
	var v := sin(float(a) * 127.1 + float(b) * 311.7) * 43758.5453
	return v - floor(v)

static func _cell_on_path(gx: int, gy: int) -> bool:
	for c in C.PATH_CELLS:
		if c.x == gx and c.y == gy:
			return true
	return false

static func _cell_near_path(gx: int, gy: int, radius: int = 1) -> bool:
	for c in C.PATH_CELLS:
		if absi(c.x - gx) <= radius and absi(c.y - gy) <= radius:
			return true
	return false

static func _cell_is_build(gx: int, gy: int) -> bool:
	for c in C.BUILD_CELLS:
		if c.x == gx and c.y == gy:
			return true
	return false

static func _cell_is_rubble(gx: int, gy: int) -> bool:
	for c in C.RUBBLE_CELLS:
		if c.x == gx and c.y == gy:
			return true
	return false

# ------------------------------------------------------------
func _build_ground() -> void:
	var ground := Node3D.new()
	ground.name = "Ground"
	world_root.add_child(ground)
	# 地基（整块深色岩盘）
	VF.pbox(ground, "Bedrock", Vector3(C.GRID_W + 0.8, 0.44, C.GRID_H + 0.8),
		Vector3(0, -0.40, 0), "stone", Color(0.17, 0.16, 0.15))

	# 石质工业地砖：深灰 / 灰褐为主，浅绿仅作极小点缀
	var tiles := []
	var pebbles := []
	var leaves := []
	var cracks := []
	var grass := []
	for gx in range(C.GRID_W):
		for gy in range(C.GRID_H):
			var h := _height_at(gx, gy)
			var r := _hash(gx, gy)
			# 深灰褐基调，随机在深灰与灰褐之间摆动
			var base := Color(0.37, 0.35, 0.32)
			if r > 0.62:
				base = Color(0.43, 0.40, 0.35)   # 灰褐
			elif r < 0.28:
				base = Color(0.30, 0.30, 0.30)   # 深灰
			if _cell_near_path(gx, gy, 1):
				base = Color(0.40, 0.39, 0.36)   # 路旁略浅的石板
			# 浅绿苔藓只保留极少，且压暗成橄榄褐
			if not _cell_near_path(gx, gy, 1) and r > 0.90 and not _cell_is_build(gx, gy):
				base = Color(0.34, 0.36, 0.24)
			base *= 0.90 + r * 0.18
			var th := 0.34 + h
			var wp := C.grid_to_world(gx, gy, -th * 0.5)
			tiles.append({"size": Vector3(0.97, th, 0.97), "pos": wp, "color": base})

			if _cell_is_build(gx, gy) or _cell_is_rubble(gx, gy):
				continue
			# 碎石（密度提高）
			for k in range(4):
				var r2 := _hash(gx * 7 + k, gy * 13 + k)
				if r2 > 0.48:
					continue
				var ox := (_hash(gx + k, gy) - 0.5) * 0.78
				var oz := (_hash(gx, gy + k) - 0.5) * 0.78
				var sz := 0.06 + r2 * 0.18
				pebbles.append({"size": Vector3(sz, sz * 0.6, sz * 0.8),
					"pos": wp + Vector3(ox, th * 0.5 + sz * 0.3, oz),
					"color": Color(0.42, 0.40, 0.36) if k != 1 else Color(0.55, 0.50, 0.42),
					"rot": Vector3(0, r2 * 6.0, 0)})
			# 落叶（提高密度）
			if _hash(gx + 31, gy + 17) > 0.68:
				var lx := (_hash(gx, gy + 3) - 0.5) * 0.7
				var lz := (_hash(gx + 5, gy) - 0.5) * 0.7
				leaves.append({"size": Vector3(0.11, 0.02, 0.07),
					"pos": wp + Vector3(lx, th * 0.5 + 0.012, lz),
					"color": Color(0.78, 0.36, 0.08) if gx % 3 == 0 else
						(Color(0.90, 0.58, 0.12) if gx % 3 == 1 else Color(0.62, 0.24, 0.08)),
					"rot": Vector3(0, float(gx + gy), 0)})
			# 地面裂缝
			if _hash(gx + 9, gy + 4) > 0.82 and not _cell_near_path(gx, gy, 0):
				cracks.append({"size": Vector3(0.46, 0.012, 0.04),
					"pos": wp + Vector3(0, th * 0.5 + 0.008, 0),
					"color": Color(0.11, 0.10, 0.09), "rot": Vector3(0, float(gx * gy % 8) * 0.4, 0)})
			# 枯草簇（细短、暗黄褐）
			if _hash(gx + 55, gy + 23) > 0.84 and not _cell_near_path(gx, gy, 1):
				for k in range(3):
					var ox := (_hash(gx + k, gy + 9) - 0.5) * 0.4
					var oz := (_hash(gx + 3, gy + k) - 0.5) * 0.4
					grass.append({"size": Vector3(0.025, 0.14 + float(k % 2) * 0.06, 0.025),
						"pos": wp + Vector3(ox, th * 0.5 + 0.07, oz),
						"color": Color(0.52, 0.44, 0.22), "rot": Vector3(0.2 * k, 0, 0.25 * k)})
	# 地砖用 cobble 纹理（砖缝+倒角），使其像石砖而非纯色积木
	VF.batch(ground, "StoneTiles", tiles, "cobble")
	VF.batch(ground, "Pebbles", pebbles, "stone")
	VF.batch(ground, "Leaves", leaves, "foliage")
	VF.batch(ground, "Cracks", cracks, "plain")
	VF.batch(ground, "DryGrass", grass, "foliage")

func _build_roads() -> void:
	var roads := Node3D.new()
	roads.name = "Roads"
	world_root.add_child(roads)
	# V0.5：三条分支全部铺装（含公共入口/终点），让玩家一眼看清所有可走路线。
	# 中线 R1/R2 未拆时由 refresh_corridor_roads 补铺，这里只铺常驻的北/南与公共段。
	var route_defs: Array = []
	# 公共段 + 北线
	route_defs.append(_route_pts(C.COMMON_ENTRY_CELLS) + _route_pts(C.NORTH_ROUTE).slice(1) + _route_pts(C.COMMON_EXIT_CELLS).slice(1))
	# 公共段 + 南线
	route_defs.append(_route_pts(C.COMMON_ENTRY_CELLS) + _route_pts(C.SOUTH_ROUTE).slice(1) + _route_pts(C.COMMON_EXIT_CELLS).slice(1))
	for ri in range(route_defs.size()):
		_build_road_path(roads, route_defs[ri], ri)

static func _route_pts(cells: Array) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for c in cells:
		out.append(C.grid_to_world(c.x, c.y, C.ROAD_Y + 0.30))
	return out

func _build_road_path(roads: Node3D, pts: Array[Vector3], ri: int) -> void:
	# 浅灰混凝土（相对深色地面形成对比），比 V0.2 更中性
	var concrete := Color(0.56, 0.55, 0.52)
	var concrete_alt := Color(0.49, 0.48, 0.46)
	for i in range(pts.size() - 1):
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var mid := (a + b) * 0.5
		var d := b - a
		var length := d.length()
		var yaw := -atan2(d.z, d.x)
		# 路基（深色，让拼缝透出）
		var base := VF.pbox(roads, "RoadBase_%d" % i, Vector3(length + C.CELL * 0.4, 0.10, C.ROAD_WIDTH + 0.10),
			Vector3(mid.x, C.ROAD_Y - 0.015, mid.z), "darkmetal")
		base.rotation.y = yaw
		# 分段混凝土板：每 ~1 格一块，块间留缝形成拼接感
		var seg_count := maxi(1, roundi(length / (C.CELL * 0.92)))
		var seg_len := length / float(seg_count)
		for k in range(seg_count):
			var t := (float(k) + 0.5) / float(seg_count) - 0.5
			var px := mid.x + cos(yaw) * t * length
			var pz := mid.z - sin(yaw) * t * length
			var tint := concrete if k % 3 != 0 else concrete_alt
			tint *= 0.94 + _hash(i, k) * 0.12  # 轻微磨损明暗
			var plate := VF.pbox(roads, "Plate_%d_%d" % [i, k],
				Vector3(seg_len - 0.035, 0.055, C.ROAD_WIDTH - 0.06),
				Vector3(px, C.ROAD_Y + 0.035, pz), "concrete", tint)
			plate.rotation.y = yaw
		# 两侧黄黑警示边缘
		for side in [-1.0, 1.0]:
			var strip := VF.pbox(roads, "Hazard_%d_%d" % [i, int(side)],
				Vector3(length * 0.99, 0.03, 0.13),
				Vector3(mid.x + sin(yaw) * (C.ROAD_WIDTH * 0.5 + 0.02) * side,
					C.ROAD_Y + 0.075,
					mid.z + cos(yaw) * (C.ROAD_WIDTH * 0.5 + 0.02) * side), "hazard", Color.WHITE)
			strip.rotation.y = yaw
			strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# 路缘石块
		for side in [-1.0, 1.0]:
			var curb := VF.pbox(roads, "Curb_%d_%d" % [i, int(side)],
				Vector3(length * 0.98, 0.05, 0.12),
				Vector3(mid.x + sin(yaw) * (C.ROAD_WIDTH * 0.5 + 0.16) * side,
					C.ROAD_Y + 0.02,
					mid.z + cos(yaw) * (C.ROAD_WIDTH * 0.5 + 0.16) * side), "stone", Color(0.50, 0.48, 0.44))
			curb.rotation.y = yaw
		# 方向箭头（沿行进方向，间隔更大避免黄线感）
		var arrows := maxi(1, int(length / 3.2))
		for k in range(arrows):
			var t := (float(k) + 0.5) / float(arrows) - 0.5
			var px := mid.x + cos(yaw) * t * length
			var pz := mid.z - sin(yaw) * t * length
			_road_arrow(roads, Vector3(px, C.ROAD_Y + 0.068, pz), yaw)
	# 转角连续铺装（八角形基底 + 中心板，避免直角缺口）
	for p in pts:
		var j := VF.pcyl(roads, "JunctionBase", C.ROAD_WIDTH * 0.72, 0.10,
			Vector3(p.x, C.ROAD_Y - 0.015, p.z), "darkmetal", Color.WHITE, 0.0, 8)
		j.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		VF.pcyl(roads, "JunctionPlate", C.ROAD_WIDTH * 0.60, 0.055,
			Vector3(p.x, C.ROAD_Y + 0.035, p.z), "concrete", concrete, 0.0, 8)
	# 起点 / 终点标识板
	var first: Vector3 = pts[0]
	var last: Vector3 = pts[pts.size() - 1]
	VF.pcyl(roads, "StartPlate", C.ROAD_WIDTH * 0.62, 0.06,
		Vector3(first.x, C.ROAD_Y + 0.045, first.z), "hazard", Color.WHITE, 0.0, 12)

static func _road_arrow(parent: Node3D, pos: Vector3, yaw: float) -> void:
	var g := Node3D.new()
	g.name = "Arrow"
	g.position = pos
	g.rotation.y = yaw
	parent.add_child(g)
	VF.pbox(g, "Shaft", Vector3(0.42, 0.015, 0.07), Vector3(-0.05, 0, 0), "glass", YELLOW_COLOR, 0.7).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var wing1 := VF.pbox(g, "Wing1", Vector3(0.22, 0.015, 0.06), Vector3(0.22, 0, 0.12), "glass", YELLOW_COLOR, 0.7)
	wing1.rotation.y = 0.7
	wing1.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var wing2 := VF.pbox(g, "Wing2", Vector3(0.22, 0.015, 0.06), Vector3(0.22, 0, -0.12), "glass", YELLOW_COLOR, 0.7)
	wing2.rotation.y = -0.7
	wing2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

const YELLOW_COLOR := Color(0.98, 0.78, 0.22)

func _build_border() -> void:
	var walls := Node3D.new()
	walls.name = "BorderWalls"
	world_root.add_child(walls)
	for gx in range(C.GRID_W):
		for gy in range(C.GRID_H):
			var edge := gx == 0 or gy == 0 or gx == C.GRID_W - 1 or gy == C.GRID_H - 1
			if not edge:
				continue
			if gx == 0 and gy == 7:
				continue  # 入口
			if (gx + gy) % 5 == 0:
				continue  # 部分缺口，形成破损感
			var w := DP.build_wall(gx * 3 + gy)
			w.position = C.grid_to_world(gx, gy, 0.24)
			w.rotation.y = float((gx + gy) % 4) * 0.08
			walls.add_child(w)

func _build_pads() -> void:
	var pads := Node3D.new()
	pads.name = "BuildPads"
	world_root.add_child(pads)
	for i in range(C.BUILD_CELLS.size()):
		var cell: Vector2i = C.BUILD_CELLS[i]
		var pad := DM.build_pad()
		pad.position = C.grid_to_world(cell.x, cell.y, 0.24)
		pad.set_meta("slot_index", i)
		pads.add_child(pad)
		build_pads.append(pad)

func _build_rubble() -> void:
	var group := Node3D.new()
	group.name = "RubbleZones"
	world_root.add_child(group)
	for i in range(C.RUBBLE_CELLS.size()):
		var cell: Vector2i = C.RUBBLE_CELLS[i]
		var r := DM.build_rubble()
		r.position = C.grid_to_world(cell.x, cell.y, 0.20)
		r.set_meta("rubble_index", i)
		r.rotation.y = float(i) * 0.6
		group.add_child(r)
		rubble_nodes.append(r)

func _build_core_and_gate() -> void:
	var last: Vector3 = path_manager.get_point(path_manager.point_count() - 1)
	core_node = DM.build_core()
	core_node.position = Vector3(last.x, 0.24, last.z + 0.30)
	world_root.add_child(core_node)
	_core_ring_lo = core_node.get_node_or_null("CoreRingLo")
	_core_ring_hi = core_node.get_node_or_null("CoreRingHi")
	_core_crystal = core_node.get_node_or_null("Crystal") as MeshInstance3D
	_core_light = core_node.get_node_or_null("CoreLight") as OmniLight3D
	_core_glow = core_node.get_node_or_null("GroundGlow") as MeshInstance3D

	var first: Vector3 = path_manager.get_point(0)
	entry_node = DM.build_gate()
	entry_node.position = Vector3(first.x - 0.35, 0.24, first.z)
	world_root.add_child(entry_node)
	_gate_veil = entry_node.get_node_or_null("Veil") as MeshInstance3D

func _build_decor() -> void:
	var decor := Node3D.new()
	decor.name = "Decor"
	world_root.add_child(decor)

	# 两栋不同造型的工业建筑 + 一座小仓库
	var fa := DP.build_facility_a()
	fa.position = C.grid_to_world(2, 1, 0.24)
	decor.add_child(fa)
	var fb := DP.build_facility_b()
	fb.position = C.grid_to_world(16, 1, 0.24)
	decor.add_child(fb)
	var shed := DP.build_facility_b()
	shed.scale = Vector3.ONE * 0.72
	shed.position = C.grid_to_world(3, 12, 0.24)
	shed.rotation.y = PI * 0.5
	decor.add_child(shed)

	# 秋季树木：金黄 / 橙红 / 默认三种混用，控制密度不遮挡路线与建造位
	var trees := [
		[0, 2, 0.92, "gold"], [0, 9, 0.82, "red"], [5, 13, 0.88, "gold"],
		[11, 13, 0.96, "red"], [18, 1, 0.94, "gold"], [19, 10, 0.86, "red"],
		[19, 3, 0.90, "gold"], [8, 0, 0.84, "red"], [12, 0, 0.90, "gold"],
		[1, 6, 0.80, "red"], [17, 6, 0.78, "gold"],
	]
	for i in range(trees.size()):
		var t: Array = trees[i]
		var tree: Node3D
		if t[3] == "gold":
			tree = DP.build_tree_gold(float(t[2]))
		elif t[3] == "red":
			tree = DP.build_tree_red(float(t[2]))
		else:
			tree = DP.build_tree(float(t[2]))
		tree.position = C.grid_to_world(t[0], t[1], 0.24)
		tree.rotation.y = float(i) * 0.9
		decor.add_child(tree)

	# 集装箱
	var containers := [
		[4, 0, Color(0.58, 0.22, 0.14), 0.0],
		[13, 0, Color(0.18, 0.40, 0.48), 0.0],
		[7, 13, Color(0.58, 0.24, 0.14), 0.15],
		[14, 13, Color(0.42, 0.44, 0.26), -0.1],
	]
	for item in containers:
		var box := DP.build_container(item[2])
		box.position = C.grid_to_world(item[0], item[1], 0.24)
		box.rotation.y = float(item[3])
		decor.add_child(box)

	# 管道
	for cell in [Vector2i(11, 1), Vector2i(6, 13), Vector2i(18, 11)]:
		var pipe := DP.build_pipe()
		pipe.position = C.grid_to_world(cell.x, cell.y, 0.24)
		pipe.rotation.y = float(cell.x % 3) * 0.4
		decor.add_child(pipe)

	# 铁丝围栏（顶边，避开集装箱）
	for gx in range(5, 12):
		var fence := DP.build_fence()
		fence.position = C.grid_to_world(gx, 0, 0.24)
		decor.add_child(fence)

	# 废弃机械设备
	for cell in [Vector2i(9, 3), Vector2i(15, 11)]:
		var machine := DP.build_machine()
		machine.position = C.grid_to_world(cell.x, cell.y, 0.24)
		machine.rotation.y = float(cell.x) * 0.5
		decor.add_child(machine)
	# 机械残骸（倾倒机架 + 断齿轮，增加废墟感）
	for i in range(3):
		var wreck := DP.build_wreckage(i)
		wreck.position = C.grid_to_world([7, 11, 16][i], [11, 2, 9][i], 0.24)
		wreck.rotation.y = float(i) * 1.3
		decor.add_child(wreck)

	# 油桶 / 木箱
	var barrels := [Vector2i(4, 2), Vector2i(14, 2), Vector2i(9, 13), Vector2i(17, 12)]
	for c in barrels:
		var b := DP.build_barrel()
		b.position = C.grid_to_world(c.x, c.y, 0.24)
		decor.add_child(b)
	var crates := [Vector2i(5, 2), Vector2i(15, 2), Vector2i(8, 11), Vector2i(17, 4)]
	for c in crates:
		var k := DP.build_crate()
		k.position = C.grid_to_world(c.x, c.y, 0.24)
		k.rotation.y = float(c.x % 4) * 0.3
		decor.add_child(k)

	# 灌木与碎石堆（避开道路与功能格）
	# V0.5：避开三分支路线格（原 (10,6)(16,7) 压在中线上，改到邻近空地）
	var shrubs := [Vector2i(2, 4), Vector2i(4, 9), Vector2i(9, 5), Vector2i(12, 3),
		Vector2i(14, 9), Vector2i(18, 9), Vector2i(6, 2), Vector2i(11, 3), Vector2i(15, 7)]
	for i in range(shrubs.size()):
		var c: Vector2i = shrubs[i]
		var s := DP.build_shrub(i)
		s.position = C.grid_to_world(c.x, c.y, 0.24)
		decor.add_child(s)
	# V0.5：避开路线格（原 (5,10)(10,4)(17,8) 压在南/北/终点段上）
	var rocks := [Vector2i(2, 8), Vector2i(4, 10), Vector2i(12, 12), Vector2i(18, 3),
		Vector2i(9, 4), Vector2i(15, 6), Vector2i(4, 6), Vector2i(17, 7)]
	for i in range(rocks.size()):
		var c: Vector2i = rocks[i]
		var r := DP.build_rocks(i)
		r.position = C.grid_to_world(c.x, c.y, 0.24)
		decor.add_child(r)

func _build_lighting() -> void:
	# 环境：深色背景 + 暖色环境光 + 轻雾 + 柔和辉光
	var env := WorldEnvironment.new()
	env.name = "WorldEnvironment"
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.035, 0.038, 0.048)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.56, 0.46)
	e.ambient_light_energy = 0.95
	if "ssao_enabled" in e:
		e.ssao_enabled = true
		e.ssao_intensity = 1.1
		e.ssao_radius = 2.2
	e.glow_enabled = true
	e.glow_intensity = 0.42
	e.glow_bloom = 0.12
	e.glow_hdr_threshold = 1.05
	e.fog_enabled = true
	e.fog_light_color = Color(0.14, 0.13, 0.14)
	e.fog_density = 0.004
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_exposure = 1.05
	env.environment = e
	add_child(env)

	# 暖色秋日阳光
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.83, 0.62)
	sun.light_energy = 2.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	sun.shadow_bias = 0.035
	sun.rotation_degrees = Vector3(-52, -42, 0)
	add_child(sun)

	# 冷色补光，让青蓝能量更立体
	var fill := DirectionalLight3D.new()
	fill.name = "FillLight"
	fill.light_color = Color(0.42, 0.62, 0.95)
	fill.light_energy = 0.5
	fill.rotation_degrees = Vector3(-30, 138, 0)
	add_child(fill)

	# 正交等距相机：地图占据主要画面
	main_camera = Camera3D.new()
	main_camera.name = "IsoCamera"
	main_camera.projection = 1  # 正交投影 (Perspective=0, Orthogonal=1, Frustum=2)
	main_camera.size = 23.0  # V0.5：22×16 地图（原 20×14 用 18.8），放大以完整取景
	var center := C.grid_to_world((C.GRID_W - 1) * 0.5, (C.GRID_H - 1) * 0.5, 0.6)
	# 视线目标略向屏幕下方偏移，使地图整体在画面中上移，避开底部建造栏
	var look_target := center + Vector3(1.0, 0.0, 1.0)
	main_camera.position = center + Vector3(20.0, 26.0, 20.0)
	add_child(main_camera)
	main_camera.look_at(look_target)
	main_camera.current = true
