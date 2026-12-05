extends SceneTree
# V0.6.1 动画视觉反馈取证：真实窗口下四状态截图
const OUT := "res://docs/screenshots/v061_bot/"
var m = null
var cam: Camera3D
var mat = null

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await process_frame; await process_frame
	m = current_scene
	m.prep_timer = 99999.0
	cam = m.world.main_camera
	var target = m.world.core_node.global_position
	cam.size = 9.0
	cam.position = target + Vector3(9.0, 11.0, 9.0)
	cam.look_at(target)
	mat = m.guardian.get("_mats")[0]
	await settle(6)

	# 待机
	await shot("anim_01_idle")
	# 受击：闪烁峰值帧
	m.guardian.on_core_hit()
	await settle(2)
	await shot("anim_02_core_hit")
	# 胜利
	m.guardian.set_outcome(true)
	await settle(18)
	await shot("anim_03_victory")
	# 失败：能源渐熄中段
	m.guardian.set_outcome(false)
	await settle(50)
	await shot("anim_04_defeat_fading")
	# 失败末尾：熄灭
	await settle(80)
	await shot("anim_05_defeat_out")
	print("[V061] ANIM CAPTURED state=%d energy=%.3f hit=%d" % [m.guardian.anim_state, m.guardian.emission_value, m.guardian.hit_count])
	quit(0)

func settle(n: int) -> void:
	for i in range(n): await process_frame

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		print("[V061] SHOT " + name)
