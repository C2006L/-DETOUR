extends SceneTree
# ============================================================
# V0.5.2 拆除面板「战略说明」真实窗口截图脚本
#  面板必须固定显示（不依赖悬停）地讲清：
#   - R1/R2：中线需双拆，单拆时指出还差哪一处
#   - R3/R4：只开放该格部署空间，不改变敌人路线
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v052_check/"

var m = null
var _log: Array[String] = []
var _pass: int = 0
var _fail: int = 0

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 800
	m.paused = false
	m.path_manager.reset_grid()
	m.selected_cell = Vector2i(-1, -1)
	m.capture_hover_cell = Vector2i(-1, -1)

	await _key(KEY_D)
	_note("mode=%d" % m.terrain_mode)

	# ---- R1：中线未开，单拆提示"尚缺另一处" ----
	await _click_cell(C.R1_CELL, 0.30)
	await _settle(4)
	var t1: String = m.ui.terrain_panel_hint_text()
	_note("R1 hint: %s" % t1)
	_assert(t1.find("双拆") >= 0 and t1.find("13,7") >= 0, "R1 面板提示「中线需双拆·尚缺另一处(13,7)」", t1)
	_assert(t1.find("部署空间") < 0, "R1 不误显示为战术障碍")
	await _shot("12_panel_R1_mid_gated")

	# ---- 拆掉 R1 后再看 R2：仍应提示中线未开 ----
	await _click_pos(m.ui._terrain_confirm_btn.get_global_rect().get_center())
	await _settle(4)
	await _click_cell(C.R2_CELL, 0.30)
	await _settle(4)
	var t2: String = m.ui.terrain_panel_hint_text()
	_note("R2 hint: %s" % t2)
	_assert(t2.find("中线") >= 0, "R2 面板提到中线", t2)
	await _shot("13_panel_R2_before_open")
	# 拆掉 R2 → 中线开放，hint 应变为"✦ 开放新路线：中线"
	await _click_pos(m.ui._terrain_confirm_btn.get_global_rect().get_center())
	await _settle(6)

	# ---- R3：战术障碍，明确"不改路线" ----
	await _click_cell(C.R3_CELL, 0.30)
	await _settle(4)
	var t3: String = m.ui.terrain_panel_hint_text()
	_note("R3 hint: %s" % t3)
	_assert(t3.find("部署空间") >= 0 and t3.find("不改变敌人路线") >= 0,
		"R3 面板提示「开放部署空间·不改变敌人路线」", t3)
	_assert(t3.find("双拆") < 0, "R3 不误显示为中线双拆")
	await _shot("14_panel_R3_tactical")

	# ---- R4 同样 ----
	await _key(KEY_ESCAPE)
	await _click_cell(C.R4_CELL, 0.30)
	await _settle(4)
	var t4: String = m.ui.terrain_panel_hint_text()
	_note("R4 hint: %s" % t4)
	_assert(t4.find("部署空间") >= 0, "R4 面板提示部署空间", t4)
	await _shot("15_panel_R4_tactical")

	# ---- 中线已开后再选 R1 已不可能（已拆）；改为验证面板随内容加高不裁切 ----
	var ph: float = m.ui.terrain_panel.size.y
	_note("panel height=%.0f" % ph)
	_assert(ph >= 150.0, "面板高度足够容纳文案与按钮", "h=%.0f" % ph)

	_note("RESULT PASS=%d FAIL=%d" % [_pass, _fail])
	_flush()
	quit(1 if _fail > 0 else 0)

# ------------------------------------------------------------
func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		_note("PASS | %s%s" % [name, ("  | " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_note("FAIL | %s%s" % [name, ("  | " + detail) if detail != "" else ""])

func _settle(n: int) -> void:
	for _i in range(n):
		await process_frame
	for _i in range(2):
		await RenderingServer.frame_post_draw

func _shot(name: String) -> void:
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		_note("SHOT %s" % name)

func _screen_of_cell(cell: Vector2i, y: float) -> Vector2:
	return m.world.main_camera.unproject_position(C.grid_to_world(cell.x, cell.y, y))

func _move_to(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(3)

func _click_cell(cell: Vector2i, y: float = 0.30) -> void:
	await _move_to(_screen_of_cell(cell, y))
	await _click_pos(_screen_of_cell(cell, y))

func _click_pos(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await process_frame
	var down := InputEventMouseButton.new()
	down.position = scr
	down.global_position = scr
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	Input.parse_input_event(down)
	await process_frame
	var up := InputEventMouseButton.new()
	up.position = scr
	up.global_position = scr
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(3)

func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	ev.echo = false
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(2)

func _note(t: String) -> void:
	_log.append(t)
	print("PNL | ", t)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v052_panel_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()
