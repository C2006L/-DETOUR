extends SceneTree
# ============================================================
# V1.1.1 守护者资产优化取证（真实窗口，非 --headless）
# 同一场景、同一相机/光照/发光设置，并排渲染 原始GLB / 优化GLB。
# 输出：docs/screenshots/v111_asset/bot_compare.png + 材质/几何检查日志
# ============================================================

const OUT := "res://docs/screenshots/v111_asset/"
const ORIGINAL := "res://assets/models/hazard_bot/hazard_bot.glb"
const OPTIMIZED := "res://assets/models/hazard_bot/hazard_bot_optimized.glb"
const EMISSION_MASK: Texture2D = preload("res://assets/models/hazard_bot/emission_mask.png")

var _world: Node3D

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var root := get_root()
	_world = Node3D.new()
	root.add_child(_world)

	# 暗色背景 + 环境光，贴近实际场景
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.06, 0.08, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.60, 0.72)
	env.ambient_light_energy = 0.85
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)

	var key := DirectionalLight3D.new()
	key.light_energy = 1.35
	key.rotation_degrees = Vector3(-38, -32, 0)
	key.shadow_enabled = false
	_world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.55
	fill.light_color = Color(0.5, 0.75, 1.0)
	fill.rotation_degrees = Vector3(-15, 145, 0)
	_world.add_child(fill)

	var orig := _make_bot(ORIGINAL, -1.05, "ORIGINAL")
	var opt := _make_bot(OPTIMIZED, 1.05, "OPTIMIZED")

	var cam := Camera3D.new()
	cam.projection = 1  # Camera3D.PROJECTION_ORTHOGRAPHIC
	cam.size = 3.05
	cam.position = Vector3(0.0, 0.15, 6.0)
	_world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 0.15, 6.0), Vector3(0.0, 0.0, 0.0), Vector3.UP)

	# 标签用 3D Sprite 太复杂，日志里注明左=原始 右=优化
	for _i in range(10):
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var err := OK
	if img != null:
		err = img.save_png(ProjectSettings.globalize_path(OUT + "bot_compare.png"))
	print("[V111] COMPARE_SAVE err=%d left=ORIGINAL right=OPTIMIZED size=%s" % [err, str(img.get_size() if img else Vector2i.ZERO)])

	# 上半身特写：把两个模型移近、缩小正交范围、聚焦头部与胸口核心
	orig.position.x = -0.60
	opt.position.x = 0.60
	orig.scale = Vector3.ONE * 0.78
	opt.scale = Vector3.ONE * 0.78
	cam.size = 1.95
	cam.look_at_from_position(Vector3(0.0, 0.42, 6.0), Vector3(0.0, 0.42, 0.0), Vector3.UP)
	for _j in range(6):
		await process_frame
	await RenderingServer.frame_post_draw
	var img2: Image = root.get_texture().get_image()
	var err2 := OK
	if img2 != null:
		err2 = img2.save_png(ProjectSettings.globalize_path(OUT + "bot_compare_close.png"))
	print("[V111] CLOSE_SAVE err=%d" % err2)

	_log_geometry(orig, "ORIGINAL")
	_log_geometry(opt, "OPTIMIZED")
	quit(0 if err == OK else 1)

func _make_bot(path: String, x: float, tag: String) -> Node3D:
	var packed: PackedScene = load(path)
	var inst: Node3D = packed.instantiate() as Node3D
	inst.scale = Vector3.ONE * 0.66
	inst.position = Vector3(x, 0.0, 0.0)
	# 与运行时一致：旋转 45°，应用青色 Emission 遮罩
	inst.rotation.y = PI * 0.25
	_world.add_child(inst)
	_apply_emission(inst, tag)
	return inst

func _apply_emission(node: Node3D, tag: String) -> void:
	var count := 0
	for mi in _find_meshes(node):
		for s in range(mi.mesh.get_surface_count()):
			var src := mi.mesh.surface_get_material(s) as StandardMaterial3D
			if src == null:
				continue
			var mat := src.duplicate() as StandardMaterial3D
			mat.emission_enabled = true
			mat.emission_texture = EMISSION_MASK
			mat.emission = Color(0.16, 0.95, 1.0)
			mat.emission_energy_multiplier = 0.30
			mi.set_surface_override_material(s, mat)
			count += 1
	print("[V111] %s emission applied to %d surfaces" % [tag, count])

func _find_meshes(node: Node) -> Array[Node]:
	var out: Array[Node] = []
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		out.append_array(_find_meshes(c))
	return out

func _log_geometry(node: Node3D, tag: String) -> void:
	var verts := 0
	var tris := 0
	var surfaces := 0
	var mats: Dictionary = {}
	for mi in _find_meshes(node):
		if mi.mesh == null:
			continue
		surfaces += mi.mesh.get_surface_count()
		for s in range(mi.mesh.get_surface_count()):
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var p: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			verts += p.size()
			tris += idx.size() / 3
			var mat: Material = mi.mesh.surface_get_material(s)
			if mat != null:
				mats[mat.get_instance_id()] = mat.get_name()
	print("[V111] %s verts=%d tris=%d surfaces=%d unique_materials=%d names=%s" %
		[tag, verts, tris, surfaces, mats.size(), str(mats.values())])
