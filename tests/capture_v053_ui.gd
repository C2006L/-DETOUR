extends SceneTree
# ============================================================
# V0.5.3 UI 与交互质量验收（真实窗口）
# 在 1280×720 与 1920×1080 两种分辨率下各跑一遍：
#   HUD 数值 / 底部按钮完整性 / 建造预览 / 射程显示
#   可拆废墟辨识 / 拆除面板稳定性 / 炮塔菜单稳定性 / 模式冲突 / UI 遮挡
# 全部用真实鼠标点击与真实按键（Input.parse_input_event）。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v053_ui/"

var m = null
var _log: Array[String] = []
var _pass: int = 0
var _fail: int = 0
var _tag: String = ""
# 窗口像素 / 逻辑视口像素。canvas_items 拉伸下两者不同，合成输入需按此换算。
var _in_scale: float = 1.0

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await _boot()
	# 三种情形：
	#  A 1280×720 窗口（设计 1280）：基准
	#  B 1920×1080 窗口（设计仍是 1280，canvas_items 等比放大 1.5×）= 玩家真实所见
	#  C 1920×1080 作为设计分辨率（额外压力测法）：检验布局在大画布下是否还成立
	await _set_res(Vector2i(1280, 720), false)
	await _run_suite(Vector2i(1280, 720))
	await _set_res(Vector2i(1920, 1080), false)
	await _run_layout_only(Vector2i(1920, 1080))
	await _set_res(Vector2i(1920, 1080), true)
	await _run_suite(Vector2i(1920, 1080))
	_note("RESULT PASS=%d FAIL=%d" % [_pass, _fail])
	_flush()
	quit(1 if _fail > 0 else 0)

# ------------------------------------------------------------
func _set_res(res: Vector2i, native_design: bool) -> void:
	_tag = "%dx%d%s" % [res.x, res.y, "n" if native_design else ""]
	var w: Window = get_root()
	if w != null:
		# 项目配置 canvas_items + expand：设计分辨率 1280×720，
		# 窗口更大时整块画布等比放大（玩家真实所见）。
		# native_design=true 时把设计分辨率直接提到目标值，作为额外的布局压力测法。
		w.content_scale_size = res if native_design else Vector2i(1280, 720)
		w.size = res
	await _settle(8)
	var vp: Vector2 = get_root().get_visible_rect().size
	_in_scale = float(res.x) / maxf(vp.x, 1.0)
	_note("RES %s viewport=%.0fx%.0f win=%s" % [_tag, vp.x, vp.y, str(w.size if w else Vector2i.ZERO)])

func _boot() -> void:
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene

func _reset() -> void:
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 5000
	m.paused = false
	m.path_manager.reset_grid()
	m.selected_cell = Vector2i(-1, -1)
	await _settle(2)

# ---------- 输入 ----------
func _click_btn(btn) -> void:
	await _click_pos(btn.get_global_rect().get_center())

func _click_card(key: String) -> void:
	var card = m.ui._build_cards.get(key)
	if card == null:
		_note("CARD MISSING %s" % key)
		return
	await _click_pos(card.get_global_rect().get_center())

func _click_cell(cell: Vector2i, y: float = 0.30) -> void:
	await _click_pos(m.world.main_camera.unproject_position(C.grid_to_world(cell.x, cell.y, y)))

func _move_to(scr: Vector2) -> void:
	var p: Vector2 = scr * _in_scale
	m.get_viewport().warp_mouse(p)
	var mm := InputEventMouseMotion.new()
	mm.position = p
	mm.global_position = p
	Input.parse_input_event(mm)
	await _settle(3)

func _click_pos(scr: Vector2) -> void:
	await _move_to(scr)
	await process_frame
	var p: Vector2 = scr * _in_scale
	var down := InputEventMouseButton.new()
	down.position = p
	down.global_position = p
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	Input.parse_input_event(down)
	await process_frame
	var up := InputEventMouseButton.new()
	up.position = p
	up.global_position = p
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(4)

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
	await _settle(3)

# ---------- 工具 ----------
func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		_note("PASS | [%s] %s%s" % [_tag, name, ("  | " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_note("FAIL | [%s] %s%s" % [_tag, name, ("  | " + detail) if detail != "" else ""])

func _note(t: String) -> void:
	_log.append(t)
	print("UI53 | ", t)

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
		img.save_png(ProjectSettings.globalize_path(OUT + name + "_" + _tag + ".png"))
		_note("SHOT %s_%s" % [name, _tag])

func _flush() -> void:
	var f := FileAccess.open("res://tests/v053_ui_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()

func _vp() -> Rect2:
	return Rect2(Vector2.ZERO, get_root().get_visible_rect().size)

# 放大显示模式（窗口 1920 / 设计 1280）：只验证布局与渲染。
# 原因：合成鼠标事件在 content_scale != 1 时坐标系与 Viewport 不一致，
# 强行换算会得到不可信的成功/失败。交互正确性由 1280×720 与
# 1920 设计分辨率两组真实输入测试覆盖。
func _run_layout_only(res: Vector2i) -> void:
	_note("===== SUITE %s (仅布局/渲染, 合成输入不可靠) =====" % _tag)
	await _c1_hud()
	await _c2_bottom_bar()
	await _c5_legend_only()
	await _c9_occlusion()

func _c5_legend_only() -> void:
	await _reset()
	_assert(m.ui.legend_panel != null and m.ui.legend_panel.visible, "图例面板可见")
	var r: Rect2 = m.ui.legend_panel.get_global_rect()
	_assert(_vp().encloses(r), "图例面板完整位于视口内", "rect=%s" % str(r))
	var legend := String(m.ui.legend_label.text) if m.ui.legend_label else ""
	_assert("可拆除" in legend, "图例说明可拆除标识")
	await _shot("05_legend")

# ============================================================
func _run_suite(res: Vector2i) -> void:
	_note("===== SUITE %s =====" % _tag)
	await _c1_hud()
	await _c2_bottom_bar()
	await _c3_build_preview()
	await _c4_range_ring()
	await _c5_rubble_identify()
	await _c6_demolish_panel()
	await _c7_tower_menu()
	await _c8_mode_conflict()
	await _c9_occlusion()

# 1 HUD 数值准确性
func _c1_hud() -> void:
	await _reset()
	m.gold = 777
	m.core_hp = 6
	m.wave_index = 5
	await _settle(3)
	_assert(String(m.ui.lbl_gold.text) == "777", "HUD 金币准确", "hud=%s" % m.ui.lbl_gold.text)
	_assert(String(m.ui.lbl_core.text) == "6 / 10", "HUD 核心准确", "hud=%s" % m.ui.lbl_core.text)
	_assert(String(m.ui.lbl_wave.text) == "5 / 16", "HUD 波次准确", "hud=%s" % m.ui.lbl_wave.text)
	_assert("准备" in String(m.ui.lbl_status.text), "HUD 状态文案准确",
		"status=%s" % m.ui.lbl_status.text)
	# HUD 必须完整位于视口内
	var r: Rect2 = m.ui.hud_panel.get_global_rect()
	_assert(_vp().encloses(r), "HUD 面板完整位于视口内", "rect=%s vp=%s" % [str(r), str(_vp())])
	await _shot("01_hud")

# 2 底部按钮：全部可见、不越界、文字不截断
func _c2_bottom_bar() -> void:
	await _reset()
	await _settle(2)
	var btns: Array = [m.ui.btn_wall, m.ui.btn_demolish, m.ui.btn_route,
		m.ui.btn_pause, m.ui.btn_speed]
	var keys := ["minigun", "cannon", "tesla"]
	var bad_out := 0
	var bad_clip := 0
	var detail := ""
	for b in btns:
		var r: Rect2 = b.get_global_rect()
		if not _vp().encloses(r):
			bad_out += 1
			detail += "%s越界 " % b.name
		if r.size.x + 1.0 < b.get_combined_minimum_size().x:
			bad_clip += 1
			detail += "%s宽度不足(%.0f<%.0f) " % [b.name, r.size.x, b.get_combined_minimum_size().x]
	for k in keys:
		var card = m.ui._build_cards.get(k)
		var r2: Rect2 = card.get_global_rect()
		if not _vp().encloses(r2):
			bad_out += 1
			detail += "card:%s越界 " % k
	_assert(bad_out == 0, "底部按钮/卡片全部在视口内", detail if detail != "" else "all inside")
	_assert(bad_clip == 0, "按钮文字未被裁切", detail if detail != "" else "no clipping")
	# 三张卡片互不重叠
	var r0: Rect2 = m.ui._build_cards["minigun"].get_global_rect()
	var r1: Rect2 = m.ui._build_cards["cannon"].get_global_rect()
	var r2b: Rect2 = m.ui._build_cards["tesla"].get_global_rect()
	_assert(not r0.intersects(r1) and not r1.intersects(r2b), "三张炮塔卡片互不重叠")
	await _shot("02_bottom_bar")

# 3 建造预览：幽灵模型 + 射程环
func _c3_build_preview() -> void:
	await _reset()
	await _click_card("cannon")
	await _move_to(m.world.main_camera.unproject_position(
		C.grid_to_world(C.BUILD_CELLS[8].x, C.BUILD_CELLS[8].y, 0.30)))
	await _settle(3)
	var pv: Node3D = m.build_preview
	_assert(pv != null and pv.visible, "建造预览幽灵模型可见")
	_assert(m.build_preview_ring != null, "预览射程环存在")
	if m.build_preview_ring != null:
		var s: float = m.build_preview_ring.scale.x
		var expect: float = float(C.TOWERS["cannon"]["range"])
		_assert(absf(s - expect) < 0.01, "预览射程环半径 = 重炮射程",
			"ring=%.2f expect=%.2f" % [s, expect])
	# 建造信息面板应出现并显示覆盖率
	_assert(m.ui.build_info_panel != null and m.ui.build_info_panel.visible,
		"建造信息面板可见")
	await _shot("03_build_preview")

# 4 射程显示：选中塔的射程圈 vs 实际射程；高地平台预览偏差
func _c4_range_ring() -> void:
	await _reset()
	m._on_build_choice("minigun", 8)
	await _settle(2)
	await _click_cell(C.BUILD_CELLS[8], 0.85)
	await _settle(3)
	var tw: DetourTower = m.towers[8]
	_assert(m.ui.tower_menu.visible, "点击炮塔打开升级面板")
	_assert(m.range_ring != null and m.range_ring.visible, "选中后射程圈可见")
	if m.range_ring != null:
		_assert(absf(m.range_ring.scale.x - tw.range) < 0.01,
			"射程圈半径 = 实际射程", "ring=%.2f tower=%.2f" % [m.range_ring.scale.x, tw.range])
	await _shot("04_range_ring")

	# 高地平台：预览射程环是否体现了 +0.6 加成
	await _reset()
	await _click_card("minigun")
	await _move_to(m.world.main_camera.unproject_position(
		C.grid_to_world(8, 3, 0.30)))
	await _settle(3)
	var dg: Vector3 = m._screen_to_ground(m.get_viewport().get_mouse_position())
	_note("高台悬停诊断: type=%s ground_cell=%s pad=%d" % [
		m.ui.selected_build_type(), str(m._world_to_cell(dg)) if dg != Vector3.INF else "INF",
		m._pad_near(dg)])
	var ring_s := 0.0
	if m.build_preview_ring != null:
		ring_s = m.build_preview_ring.scale.x
	await _shot("04b_highground_range")
	m._on_build_choice("minigun", 0)
	await _settle(2)
	var real: float = (m.towers[0] as DetourTower).range
	_note("高台射程: 预览环=%.2f 实际=%.2f 差=%.2f" % [ring_s, real, real - ring_s])
	_assert(absf(ring_s - real) < 0.01,
		"高地平台预览射程环与实际射程一致",
		"预览=%.2f 实际=%.2f 偏差=%.2f 格" % [ring_s, real, real - ring_s])

# 5 可拆废墟辨识：悬停提示 + 图例
func _c5_rubble_identify() -> void:
	await _reset()
	_assert(m.ui.legend_panel != null and m.ui.legend_panel.visible, "图例面板可见")
	var legend := String(m.ui.legend_label.text) if m.ui.legend_label else ""
	_assert("可拆除" in legend, "图例说明可拆除标识", "legend=%s" % legend.replace("\n", " / "))
	await _move_to(m.world.main_camera.unproject_position(C.grid_to_world(8, 7, 0.30)))
	await _settle(4)
	var st := String(m.ui.lbl_status.text)
	_assert("可拆除废墟" in st, "悬停可拆废墟显示明确文字", "status=%s" % st)
	# 固定障碍不应提示可拆
	await _move_to(m.world.main_camera.unproject_position(
		C.grid_to_world(C.STATIC_OBSTACLE_CELLS[0].x, C.STATIC_OBSTACLE_CELLS[0].y, 0.30)))
	await _settle(4)
	_assert(not ("可拆除废墟" in String(m.ui.lbl_status.text)),
		"悬停固定障碍不提示可拆", "status=%s" % m.ui.lbl_status.text)
	await _shot("05_rubble_identify")

# 6 拆除确认面板稳定性
func _c6_demolish_panel() -> void:
	await _reset()
	await _click_btn(m.ui.btn_demolish)
	await _click_cell(C.R1_CELL, 0.30)
	await _settle(3)
	_assert(m.ui.terrain_panel.visible, "点击废墟弹出拆除确认面板")
	var g0: int = m.gold
	# 鼠标移到面板按钮上，面板不能消失
	var btn: Button = m.ui._terrain_confirm_btn
	await _move_to(btn.get_global_rect().get_center())
	await _settle(4)
	_assert(m.ui.terrain_panel.visible, "鼠标移到确认按钮上，面板仍保持显示（原 Bug 核心）")
	_assert(m.selected_cell == C.R1_CELL, "选中格未被鼠标移动改变",
		"selected=%s" % str(m.selected_cell))
	await _shot("06_demolish_panel")
	# 确认执行
	await _click_btn(btn)
	await _settle(4)
	_assert(not m.ui.terrain_panel.visible, "确认后面板关闭")
	_assert(m.gold == g0 + C.RUBBLE_REWARD, "确认拆除到账 +20 金",
		"gold %d->%d" % [g0, m.gold])
	_assert(m.selected_cell == Vector2i(-1, -1), "拆除后选中状态已清空",
		"selected=%s" % str(m.selected_cell))

# 7 炮塔升级/出售面板稳定性
func _c7_tower_menu() -> void:
	await _reset()
	m._on_build_choice("tesla", 10)
	await _settle(2)
	await _click_cell(C.BUILD_CELLS[10], 0.85)
	await _settle(3)
	_assert(m.ui.tower_menu.visible, "点击电磁塔打开面板")
	var title := String((m.ui.tower_menu.get_node("VBoxContainer/Head") as Label).text)
	_assert("电磁塔" in title, "面板标题显示塔名与等级", "title=%s" % title)
	# 鼠标移到面板内部
	await _move_to(m.ui.tower_menu.get_global_rect().get_center())
	await _settle(4)
	_assert(m.ui.tower_menu.visible, "鼠标移入面板后面板保持显示")
	_assert(m.ui.selected_tower_slot == 10, "选中塔未被改变",
		"slot=%d" % m.ui.selected_tower_slot)
	await _shot("07_tower_menu")
	# 升级
	var up_btn: Button = m.ui.tower_menu.get_node("VBoxContainer/Upgrade")
	var g0: int = m.gold
	await _click_btn(up_btn)
	await _settle(4)
	var tw: DetourTower = m.towers[10]
	_assert(tw.level == 2, "面板升级生效 Lv2", "lv=%d" % tw.level)
	_assert(m.gold < g0, "升级扣费", "gold %d->%d" % [g0, m.gold])
	# 出售
	await _click_cell(C.BUILD_CELLS[10], 0.85)
	await _settle(3)
	var sell_btn: Button = m.ui.tower_menu.get_node("VBoxContainer/Sell")
	var g1: int = m.gold
	await _click_btn(sell_btn)
	await _settle(4)
	_assert(not m.towers.has(10), "面板出售后塔被移除")
	_assert(m.gold > g1, "出售返还金币", "gold %d->%d" % [g1, m.gold])

# 8 模式冲突
func _c8_mode_conflict() -> void:
	await _reset()
	await _click_btn(m.ui.btn_wall)
	await _click_card("minigun")
	await _settle(3)
	var exclusive: bool = not (m.terrain_mode != 0 and m.ui.selected_build_type() != "")
	_assert(exclusive, "建墙与炮塔模式不共存",
		"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])
	_assert(m.terrain_mode == 0 and m.ui.selected_build_type() == "minigun",
		"后选者（炮塔）生效、建墙已退出",
		"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])
	# 视觉上不应同时出现两种预览
	var has_ghost: bool = m.build_preview != null and m.build_preview.visible
	await _move_to(m.world.main_camera.unproject_position(C.grid_to_world(6, 4, 0.30)))
	await _settle(2)
	_assert(not (has_ghost and m.terrain_mode != 0), "无双重预览叠加",
		"ghost=%s terrain=%d" % [str(has_ghost), m.terrain_mode])
	await _shot("08_mode_conflict")

# 9 UI 遮挡：关键地图点不被 UI 面板覆盖
func _occluders() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if m.ui.hud_panel != null and m.ui.hud_panel.visible:
		out.append(m.ui.hud_panel.get_global_rect())
	if m.ui._bottom_bar != null and m.ui._bottom_bar.visible:
		out.append(m.ui._bottom_bar.get_global_rect())
	if m.ui.legend_panel != null and m.ui.legend_panel.visible:
		out.append(m.ui.legend_panel.get_global_rect())
	return out

func _c9_occlusion() -> void:
	await _reset()
	await _settle(2)
	var occ := _occluders()
	var key_cells := {
		"入口": C.ENTRY_CELL,
		"分流点": C.JUNCTION_A,
		"汇流点": C.JUNCTION_B,
		"核心": C.CORE_CELL,
	}
	var blocked := ""
	for k in key_cells:
		var cell: Vector2i = key_cells[k]
		var sp: Vector2 = m.world.main_camera.unproject_position(
			C.grid_to_world(cell.x, cell.y, 0.30))
		for r in occ:
			if r.has_point(sp):
				blocked += "%s(%.0f,%.0f) " % [k, sp.x, sp.y]
	_assert(blocked == "", "关键地图点未被 UI 遮挡", blocked if blocked != "" else "入口/分流/汇流/核心均可见")
	# 全部 12 个建造平台也都应可点击（不被 UI 覆盖）
	var covered := 0
	for pad in C.BUILD_CELLS:
		var sp2: Vector2 = m.world.main_camera.unproject_position(
			C.grid_to_world(pad.x, pad.y, 0.30))
		for r in occ:
			if r.has_point(sp2):
				covered += 1
	_assert(covered == 0, "12 个建造平台均未被 UI 遮挡", "被遮挡=%d" % covered)
	await _shot("09_occlusion")
