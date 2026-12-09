extends Node3D
## V0.7 主界面：真实战场作为动态背景；左侧模式选择，右侧作战档案。
## 只负责选择模式与跳转，不加载战斗逻辑；main.tscn 仍是战斗入口。

const C = preload("res://scripts/detour_config.gd")

const BG := Color(0.025, 0.035, 0.050, 0.92)
const BG_SOFT := Color(0.045, 0.065, 0.085, 0.96)
const LINE := Color(0.22, 0.34, 0.42, 0.95)
const ORANGE := Color(0.97, 0.51, 0.13)
const ORANGE_D := Color(0.55, 0.24, 0.06)
const CYAN := Color(0.18, 0.86, 0.94)
const YELLOW := Color(0.99, 0.80, 0.24)
const RED := Color(0.92, 0.22, 0.18)
const TEXT := Color(0.91, 0.95, 0.98)
const TEXT_DIM := Color(0.55, 0.64, 0.72)

var session: Node = null
var world: DetourWorld = null
var guardian: HazardGuardian = null
var ui: CanvasLayer = null

var _title: Label = null
var _mode_cards := {}
var _mode_buttons := {}
var _best_labels := {}
var _archive: PanelContainer = null
var _selected: String = "standard"
var _t := 0.0
var _ready_notified := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	session = get_node_or_null("/root/DetourSession")
	_build_backdrop()
	_build_ui()
	if session != null:
		_selected = String(session.mode)
		session.mode_changed.connect(_on_mode_changed)
	_refresh_cards()
	_notify_platform_ready()
	_audio_music("menu")

func _build_backdrop() -> void:
	var pm := PathManager.new()
	pm.name = "PathManager"
	add_child(pm)
	world = DetourWorld.new()
	world.name = "MenuWorld"
	add_child(world)
	world.build(pm)
	guardian = HazardGuardian.new()
	guardian.name = "MenuGuardian"
	world.world_root.add_child(guardian)
	guardian.position = C.grid_to_world(20, 6, 0.24)
	if world.main_camera != null:
		world.main_camera.size = 26.0
		world.main_camera.position += Vector3(0, 2.2, 0)

func _process(delta: float) -> void:
	_t += delta
	# 菜单镜头缓慢横移，让背景有“活着的战场”感，但不影响任何战斗逻辑。
	if world != null and world.main_camera != null and is_instance_valid(world.main_camera):
		var cam := world.main_camera
		cam.position.x += sin(delta * 0.35) * 0.035
		cam.position.x = clampf(cam.position.x, 17.0, 24.0)
		cam.look_at(C.grid_to_world(11.0, 8.0, 0.6))

func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.name = "MenuUI"
	ui.layer = 10
	add_child(ui)

	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(root)

	var veil := ColorRect.new()
	veil.name = "Veil"
	veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.color = Color(0.01, 0.02, 0.03, 0.52)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(veil)

	var left := PanelContainer.new()
	left.name = "LeftPanel"
	left.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	left.offset_left = 48
	left.offset_right = 616
	left.offset_top = -288
	left.offset_bottom = 288
	left.add_theme_stylebox_override("panel", _panel_style(BG, CYAN, 2, 5))
	root.add_child(left)

	var lm := MarginContainer.new()
	lm.add_theme_constant_override("margin_left", 22)
	lm.add_theme_constant_override("margin_right", 22)
	lm.add_theme_constant_override("margin_top", 18)
	lm.add_theme_constant_override("margin_bottom", 18)
	left.add_child(lm)
	var lv := VBoxContainer.new()
	lv.name = "LeftVBox"
	lv.add_theme_constant_override("separation", 7)
	lm.add_child(lv)

	var brand := VBoxContainer.new()
	brand.add_theme_constant_override("separation", 0)
	_title = Label.new()
	_title.name = "Title"
	_title.text = "改道  DETOUR"
	_title.add_theme_font_size_override("font_size", 36)
	_title.add_theme_color_override("font_color", ORANGE)
	brand.add_child(_title)
	var sub := Label.new()
	sub.text = "裂变中枢 · 战术防线模拟 / REACTOR SPLIT"
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", TEXT_DIM)
	brand.add_child(sub)
	lv.add_child(brand)
	lv.add_child(_hsep())

	var cap := Label.new()
	cap.text = "选择作战模式"
	cap.add_theme_font_size_override("font_size", 15)
	cap.add_theme_color_override("font_color", YELLOW)
	lv.add_child(cap)

	for key in ["standard", "drill", "siege"]:
		lv.add_child(_mode_card(key))

	var record_row := HBoxContainer.new()
	record_row.add_theme_constant_override("separation", 10)
	for key in ["standard", "drill", "siege"]:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 0)
		var t := Label.new()
		t.text = String(_mode_config(key).get("tag", key))
		t.add_theme_font_size_override("font_size", 10)
		t.add_theme_color_override("font_color", TEXT_DIM)
		cell.add_child(t)
		var v := Label.new()
		v.name = "Best_%s" % key
		v.text = "最佳 —"
		v.add_theme_font_size_override("font_size", 15)
		v.add_theme_color_override("font_color", CYAN)
		cell.add_child(v)
		_best_labels[key] = v
		record_row.add_child(cell)
	lv.add_child(record_row)

	var start := _button("▶  开始防线", "进入当前模式的战斗场景")
	start.name = "StartButton"
	start.custom_minimum_size = Vector2(0, 44)
	start.add_theme_stylebox_override("normal", _button_style(Color(0.30, 0.15, 0.05, 0.98), ORANGE, 2))
	start.pressed.connect(_on_start)
	lv.add_child(start)

	var hint := Label.new()
	hint.text = "1 / 2 / 3 切换模式   ·   Enter 开始   ·   R 收起档案   ·   M 静音"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", TEXT_DIM)
	lv.add_child(hint)

	# P3：BGM / SFX 独立音量；写入 user://，M 键静音仍独立作用于 Master。
	var settings_row := HBoxContainer.new()
	settings_row.name = "AudioSettings"
	settings_row.add_theme_constant_override("separation", 14)
	for spec in [["音乐 BGM", "music"], ["音效 SFX", "sfx"]]:
		var kind := String(spec[1])
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 2)
		var cap2 := Label.new()
		cap2.text = String(spec[0])
		cap2.add_theme_font_size_override("font_size", 10)
		cap2.add_theme_color_override("font_color", TEXT_DIM)
		col.add_child(cap2)
		var slider_row := HBoxContainer.new()
		var slider := HSlider.new()
		slider.name = "%sVolume" % kind.capitalize()
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = 0.05
		slider.custom_minimum_size = Vector2(150, 18)
		slider.value = _audio_get_volume(kind)
		var pct := Label.new()
		pct.name = "%sVolumeValue" % kind.capitalize()
		pct.text = "%d%%" % roundi(slider.value * 100.0)
		pct.add_theme_font_size_override("font_size", 10)
		pct.add_theme_color_override("font_color", CYAN)
		pct.custom_minimum_size = Vector2(36, 0)
		slider.value_changed.connect(_on_volume_slider.bind(kind, pct))
		slider_row.add_child(slider)
		slider_row.add_child(pct)
		col.add_child(slider_row)
		settings_row.add_child(col)
	lv.add_child(settings_row)

	var right := PanelContainer.new()
	right.name = "ArchivePanel"
	right.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	right.offset_left = -456
	right.offset_right = -48
	right.offset_top = -252
	right.offset_bottom = 252
	right.add_theme_stylebox_override("panel", _panel_style(BG_SOFT, ORANGE_D, 2, 5))
	root.add_child(right)
	_archive = right

	var rm := MarginContainer.new()
	rm.add_theme_constant_override("margin_left", 14)
	rm.add_theme_constant_override("margin_right", 14)
	rm.add_theme_constant_override("margin_top", 12)
	rm.add_theme_constant_override("margin_bottom", 12)
	right.add_child(rm)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	rm.add_child(rv)
	var head := Label.new()
	head.text = "作战档案  /  FIELD MANUAL"
	head.add_theme_font_size_override("font_size", 17)
	head.add_theme_color_override("font_color", ORANGE)
	rv.add_child(head)
	rv.add_child(_hsep())

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 330)
	scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	rv.add_child(scroll)
	var text := RichTextLabel.new()
	text.name = "ArchiveText"
	text.bbcode_enabled = true
	text.scroll_active = false
	text.fit_content = true
	text.custom_minimum_size = Vector2(340, 0)
	text.add_theme_font_size_override("normal_font_size", 13)
	text.append_text(_archive_text())
	scroll.add_child(text)

	var foot := Label.new()
	foot.text = "V0.7 · 本地迭代版（未上传）"
	foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	foot.add_theme_font_size_override("font_size", 10)
	foot.add_theme_color_override("font_color", TEXT_DIM)
	rv.add_child(foot)

func _mode_card(key: String) -> PanelContainer:
	var cfg: Dictionary = _mode_config(key)
	var card := PanelContainer.new()
	card.name = "Mode_%s" % key
	card.custom_minimum_size = Vector2(0, 66)
	card.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.08, 0.10, 0.94), LINE, 1))
	var mb := MarginContainer.new()
	mb.add_theme_constant_override("margin_left", 10)
	mb.add_theme_constant_override("margin_right", 10)
	mb.add_theme_constant_override("margin_top", 5)
	mb.add_theme_constant_override("margin_bottom", 5)
	card.add_child(mb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	mb.add_child(h)
	var tag := Label.new()
	tag.text = String(cfg["tag"])
	tag.custom_minimum_size = Vector2(66, 0)
	tag.add_theme_font_size_override("font_size", 11)
	tag.add_theme_color_override("font_color", CYAN)
	h.add_child(tag)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	var name := Label.new()
	name.text = "%s   ◆%d   %d 波" % [cfg["name"], cfg["start_gold"], cfg["wave_limit"]]
	name.add_theme_font_size_override("font_size", 14)
	name.add_theme_color_override("font_color", TEXT)
	col.add_child(name)
	var desc := Label.new()
	desc.text = String(cfg["desc"])
	desc.add_theme_font_size_override("font_size", 11)
	desc.add_theme_color_override("font_color", TEXT_DIM)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(desc)
	h.add_child(col)
	var btn := Button.new()
	btn.name = "Pick_%s" % key
	btn.text = "选择"
	btn.custom_minimum_size = Vector2(58, 42)
	btn.pressed.connect(_on_pick.bind(key))
	h.add_child(btn)
	_mode_buttons[key] = btn
	_mode_cards[key] = card
	return card

func _archive_text() -> String:
	var lines := [
		"[b][color=#f7cc3d]目标[/color][/b]  守住核心，撑过全部波次。敌人漏到核心会扣血，血量归零即失败。",
		"",
		"[b][color=#2edbee]炮塔[/color][/b]",
		"机枪塔 ◆100  高速单体，4.5 格；升级提高伤害与射速。",
		"重炮塔 ◆150  6.0 格范围爆炸，适合北线长直道。",
		"电磁塔 ◆120  4.0 格减速 35%，适合南线与 Boss。",
		"",
		"[b][color=#f7cc3d]地形[/color][/b]",
		"拆废墟 +20 金；建墙 ◆30（上限 4）。中线需双拆 R1+R2 才开放；封路会让敌人绕行。",
		"路线缩短 = 防守窗口变短，面板会给出警告；高地为平台提供射程加成。",
		"",
		"[b][color=#f05c49]敌人[/color][/b]",
		"侦察虫 → 蜂群无人机（快）→ 重装机甲 → 护盾机兵（35% 减伤）→ 攻城核心（25% 减伤，Boss）。",
		"",
		"[b][color=#9fd8b0]分支[/color][/b]",
		"北线：长直道，火力覆盖最充分。中线：最短，但需双拆且风险高。南线：狭窄通道，减速控场收益大。",
	]
	return "\n".join(lines)

func _audio_music(key: String) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("play_music"):
		a.play_music(key)

func _audio_sfx(key: String) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("play_sfx"):
		a.play_sfx(key)

func _audio_toggle_mute() -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("toggle_mute"):
		a.toggle_mute()

func _audio_get_volume(kind: String) -> float:
	var a := get_node_or_null("/root/AudioDirector")
	if a == null:
		return 1.0
	if kind == "music" and a.has_method("get_music_volume"):
		return float(a.call("get_music_volume"))
	if kind == "sfx" and a.has_method("get_sfx_volume"):
		return float(a.call("get_sfx_volume"))
	return 1.0

func _on_volume_slider(value: float, kind: String, pct: Label) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null:
		if kind == "music" and a.has_method("set_music_volume"):
			a.call("set_music_volume", value)
		elif kind == "sfx" and a.has_method("set_sfx_volume"):
			a.call("set_sfx_volume", value)
	pct.text = "%d%%" % roundi(value * 100.0)

func _mode_config(key: String) -> Dictionary:
	if session != null and session.has_method("config_for"):
		return session.config_for(key)
	return {
		"name": key, "tag": key, "desc": "", "start_gold": 300,
		"core_hp": 10, "wave_limit": 16,
	}

func _hsep() -> HSeparator:
	var h := HSeparator.new()
	h.add_theme_stylebox_override("separator", _button_style(Color(0, 0, 0, 0), LINE, 1))
	return h

func _panel_style(bg: Color, border: Color, width: int = 1, accent_left: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	if accent_left > 0:
		s.border_width_left = accent_left
	s.set_corner_radius_all(3)
	s.content_margin_left = 12
	s.content_margin_right = 12
	s.content_margin_top = 7
	s.content_margin_bottom = 7
	return s

func _button_style(bg: Color, border: Color, width: int = 1) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(2)
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 5
	s.content_margin_bottom = 5
	return s

func _button(text: String, tooltip_text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tooltip_text
	b.add_theme_stylebox_override("normal", _button_style(Color(0.10, 0.14, 0.18, 0.96), LINE, 1))
	b.add_theme_stylebox_override("hover", _button_style(Color(0.16, 0.23, 0.29, 0.98), ORANGE, 1))
	b.add_theme_stylebox_override("pressed", _button_style(Color(0.38, 0.19, 0.06, 1.0), YELLOW, 1))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_font_size_override("font_size", 14)
	return b

func _on_pick(key: String) -> void:
	_audio_sfx("ui_click")
	_selected = key
	if session != null:
		session.select_mode(key)
	_refresh_cards()

func _on_mode_changed(mode: String) -> void:
	_selected = mode
	_refresh_cards()

func _refresh_cards() -> void:
	for key in _mode_cards:
		var card := _mode_cards[key] as PanelContainer
		var on: bool = key == _selected
		card.add_theme_stylebox_override("panel",
			_panel_style(Color(0.26, 0.15, 0.06, 0.98) if on else Color(0.05, 0.08, 0.10, 0.94),
				ORANGE if on else LINE, 2 if on else 1, 4 if on else 0))
		var btn := _mode_buttons[key] as Button
		btn.text = "已选" if on else "选择"
		if _best_labels.has(key):
			var best := 0
			if session != null:
				best = session.best_for(key)
			(_best_labels[key] as Label).text = "最佳 %d 波" % best if best > 0 else "最佳 —"

func _on_start() -> void:
	_audio_sfx("ui_confirm")
	if session != null:
		session.select_mode(_selected)
	Engine.time_scale = 1.0
	get_tree().paused = false
	get_tree().change_scene_to_file("res://main.tscn")

func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).keycode
	if key == KEY_M:
		_audio_toggle_mute()
		return
	if key == KEY_1:
		_on_pick("standard")
	elif key == KEY_2:
		_on_pick("drill")
	elif key == KEY_3:
		_on_pick("siege")
	elif key == KEY_ENTER or key == KEY_KP_ENTER:
		_on_start()
	elif key == KEY_R:
		if _archive != null:
			_archive.visible = not _archive.visible

func _notify_platform_ready() -> void:
	if _ready_notified or not OS.has_feature("web"):
		return
	_ready_notified = true
	var platform := get_node_or_null("/root/Zaohua")
	if platform == null or not platform.has_method("game_loaded"):
		return
	await get_tree().process_frame
	if is_instance_valid(platform):
		platform.game_loaded()

## 供自动化读取的只读钩子，避免测试猜 UI 层级。
func selected_mode() -> String:
	return _selected

func archive_visible() -> bool:
	return _archive != null and _archive.visible

func start_game() -> void:
	_on_start()
