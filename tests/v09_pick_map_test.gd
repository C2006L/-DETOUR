extends SceneTree
## V0.9 部署点点击映射专项回归：确保平台 / 选中炮塔 / 升级面板严格对应。
## 核心回归场景：等距视角下已建塔的立体模型遮挡相邻平台的屏幕位置，
## 鼠标 hover 平台 A 得到预览，但射线会命中平台 B 的塔 —— 点击必须以 A 为准。

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://tests/v09_pick_map_log.txt"

var m
var pass_n := 0
var fail_n := 0
var cam: Camera3D
var lines: Array[String] = []

func _initialize() -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 99999
	cam = m.world.main_camera

	# 布局：偶数平台建塔，奇数留空。用不同型号区分遮挡串选。
	# 诊断已知：hover 平台0→射线命中塔2；平台6→塔8；平台10→塔4。
	m._on_build_choice("tesla", 2)     # 被平台0误命中
	m._on_build_choice("cannon", 8)    # 被平台6误命中
	m._on_build_choice("minigun", 4)   # 被平台10误命中
	m._on_build_choice("minigun", 0)   # 平台0也有塔，用于面板标题验证

	# --- 场景1：建造模式选中重炮，hover 空平台1 点击 → 在平台1建重炮塔 ---
	m.ui.select_build_type("cannon")   # 进入建造模式
	await process_frame
	var before: int = m.towers.size()
	_tap_pad(1)                        # 平台1为空，射线不会命中（诊断= -1）
	check(m.towers.has(1), "建造模式点空平台1成功建塔")
	var t1 = m.towers.get(1)
	check(t1 != null and t1.tower_type == "cannon", "平台1建成的是选中的重炮塔（选型未串）")
	check(m.towers.size() == before + 1, "只建了一座塔（无重复/串建）")

	# --- 场景2（核心）：建造模式下 hover 平台6（空），射线命中塔8 ---
	# 点击应作用于平台6建塔，而不是弹出塔8的升级面板。
	if m.towers.has(6):
		m.towers.erase(6)
	if m.ui.selected_build_type() != "minigun":
		m.ui.select_build_type("minigun")
	await process_frame
	check(not m.ui.tower_menu.visible, "切换塔种后升级面板未残留")
	_tap_pad(6)
	check(m.towers.has(6), "hover 被遮挡平台6点击后在平台6建塔（未串到塔8）")
	check(not m.ui.tower_menu.visible,
		"建造点击未错误弹出其他塔的升级面板")

	# --- 场景3：非建造模式点击已建塔平台 → 面板标题/slot 与塔一致 ---
	m.ui.clear_build_selection()
	await process_frame
	# 平台2是电磁塔，hover平台2点击应显示电磁塔面板（射线也会命中塔2自身）
	_tap_pad(2)
	check(m.ui.tower_menu.visible, "点已建塔平台弹出升级面板")
	check(m.ui.selected_tower_slot == 2, "升级面板 slot=2 与点击平台一致")
	var head: Label = m.ui.tower_menu.get_node("VBoxContainer/Head") as Label
	check(head != null and head.text.contains("电磁塔"),
		"面板标题显示电磁塔（与平台2的塔一致，非相邻塔）")

	# --- 场景4：升级回调作用于面板所属塔，不动其他塔 ---
	var lvl2_before: int = m.towers[2].level
	var lvl8_before: int = -1
	if m.towers.has(8):
		lvl8_before = m.towers[8].level
	m._on_upgrade_requested(m.ui.selected_tower_slot)
	check(m.towers[2].level == lvl2_before + 1, "升级按钮作用于面板所属的塔2")
	if lvl8_before >= 0:
		check(m.towers[8].level == lvl8_before, "升级未误伤相邻塔8")

	# --- 场景5：连续切换塔种 + 平台不串选 ---
	if m.ui.selected_build_type() != "tesla":
		m.ui.select_build_type("tesla")
	await process_frame
	_tap_pad(3)
	var t3 = m.towers.get(3)
	check(t3 != null and t3.tower_type == "tesla", "切换塔种后平台3建电磁塔正确")
	_tap_pad(5)
	var t5 = m.towers.get(5)
	check(t5 != null and t5.tower_type == "tesla", "连续建造平台5型号正确")

	# --- 场景6：触屏路径同样平台优先 ---
	# 说明：触屏入口 _handle_touch_world_tap 与鼠标入口共用 _resolve_click_target，
	# 其两段式确认由 v08_touch_test（37/37 PASS）独立覆盖。此处只验证串选防护本身：
	# 直接断言目标解析对"被遮挡平台"返回平台而非射线命中的相邻塔。
	m.ui.clear_build_selection()
	await process_frame
	var pad6: Node3D = m.world.build_pads[6]
	var s6: Vector2 = cam.unproject_position(pad6.global_position + Vector3(0, 0.14, 0))
	var g6: Vector3 = m._screen_to_ground(s6)
	var tgt: Dictionary = m._resolve_click_target(g6, s6)
	check(int(tgt.get("slot", -1)) == 6,
		"被遮挡平台6的解析目标为平台6本身（触屏/鼠标共用，射线命中塔8被忽略）")

	_add_result()
	quit(1 if fail_n > 0 else 0)

func _tap_pad(slot: int) -> void:
	var pad: Node3D = m.world.build_pads[slot]
	var screen: Vector2 = cam.unproject_position(pad.global_position + Vector3(0, 0.14, 0))
	var ground: Vector3 = m._screen_to_ground(screen)
	m._handle_world_click(ground, screen)
	await process_frame

func check(ok: bool, label: String) -> void:
	if ok: pass_n += 1
	else: fail_n += 1
	lines.append(("PASS | " if ok else "FAIL | ") + label)
	print(("PASS | " if ok else "FAIL | ") + label)

func _add_result() -> void:
	lines.append("RESULT PASS=%d FAIL=%d" % [pass_n, fail_n])
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f:
		for ln in lines:
			f.store_line(ln)
		f.close()
	print("V09 RESULT PASS=%d FAIL=%d" % [pass_n, fail_n])
