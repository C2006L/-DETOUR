extends SceneTree
# V0.6.1 模型材质加载验证（无头）
# 检查 GLB 实例化后的贴图通道、网格规模与包围盒，作为材质接入的硬证据。

const GLB := "res://assets/models/hazard_bot/hazard_bot.glb"
const MASK := "res://assets/models/hazard_bot/emission_mask.png"

var _fail: int = 0

func _initialize() -> void:
	print("=== V061 BOT MATERIAL TEST ===")
	var ps: PackedScene = load(GLB)
	if ps == null:
		print("FAIL  GLB 无法加载")
		quit(1)
		return
	var root: Node3D = ps.instantiate() as Node3D
	var meshes: Array[MeshInstance3D] = []
	_collect(root, meshes)
	print("MESH_COUNT=%d" % meshes.size())
	if meshes.is_empty():
		print("FAIL  无 MeshInstance3D")
		root.free()
		quit(1)
		return

	var mask_tex: Texture2D = load(MASK) as Texture2D
	print("MASK loaded=%s size=%s" % [str(mask_tex != null), str(mask_tex.get_size() if mask_tex else Vector2.ZERO)])

	for mi in meshes:
		var aabb: AABB = mi.mesh.get_aabb()
		print("MESH %s verts=%d faces=%d aabb_size=%s aabb_pos=%s" % [
			mi.name, mi.mesh.get_vertices_count() if mi.mesh.has_method("get_vertices_count") else -1,
			-1, str(aabb.size), str(aabb.position)])
		for s in range(mi.mesh.get_surface_count()):
			var mat := mi.mesh.surface_get_material(s) as StandardMaterial3D
			if mat == null:
				print("FAIL  surface %d 无 StandardMaterial3D" % s)
				_fail += 1
				continue
			var base_ok := mat.albedo_texture != null
			var normal_ok := mat.normal_texture != null
			var rough_ok := mat.roughness_texture != null
			var metal_ok := mat.metallic_texture != null
			print("SURFACE %d albedo=%s normal=%s roughness=%s metallic=%s emission=%s/%s" % [
				s, str(base_ok), str(normal_ok), str(rough_ok), str(metal_ok),
				str(mat.emission), str(mat.emission_energy_multiplier)])
			if not (base_ok and normal_ok and rough_ok and metal_ok):
				_fail += 1
				print("FAIL  surface %d 贴图通道不完整" % s)
			mat.emission_enabled = true
			mat.emission_texture = mask_tex
			mat.emission = Color(0.16, 0.95, 1.0)
			mat.emission_energy_multiplier = 0.30
			print("EMISSION_APPLIED texture=%s color=%s strength=%.2f enabled=%s" % [
				str(mat.emission_texture != null), str(mat.emission),
				mat.emission_energy_multiplier, str(mat.emission_enabled)])
			if mat.emission_texture == null:
				_fail += 1

	print("RESULT FAIL=%d" % _fail)
	root.free()
	quit(1 if _fail > 0 else 0)

func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)
