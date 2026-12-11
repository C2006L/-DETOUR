extends SceneTree
# V0.8 触屏验收：点按 / 两段确认 / 长按取消 / 拖动不误触 / 模拟鼠标不重复执行 / 桌面鼠标回归。
# 无头运行，直接向主控投递 InputEventScreenTouch（与浏览器里 Godot 收到的类型一致）。

const C = preload("res://scripts/detour_config.gd")
const TERRAIN_NONE := 0
const TERRAIN_WALL := 1

var _errors: Array[String] = []
var _pass := 0
var main: Node = null

func _initialize() -> void:
	await _run_all()
	var code := 1 if _errors.size() > 0 else 0
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(code)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

# ---------------- 事件构造 ----------------
func _touch(pos: Vector2, pressed: bool) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.position = pos
	e.pressed = pressed
	return e

func tap(pos: Vector2) -> void:
	main.call("_unhandled_input", _touch(pos, true))
	main.call("_unhandled_input", _touch(pos, false))

func tap_with_drag(pos: Vector2, to: Vector2) -> void:
	main.call("_unhandled_input", _touch(pos, true))
	var d := InputEventScreenDrag.new()
	d.index = 0
	d.position = to
	d.relative = to - pos
	main.call("_unhandled_input", d)
	main.call("_unhandled_input", _touch(to, false))

func mouse_click(pos: Vector2, device: int) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.device = device
	main.call("_unhandled_input", down)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.device = device
	main.call("_unhandled_input", up)

# ---------------- 坐标换算 ----------------
func cell_screen(cell: Vector2i) -> Vector2:
	var cam: Camera3D = main.world.main_camera
	return cam.unproject_position(C.grid_to_world(cell.x, cell.y, 0.30))

func pad_screen(slot: int) -> Vector2:
	var cam: Camera3D = main.world.main_camera
	var pad: Node3D = main.world.build_pads[slot]
	return cam.unproject_position(pad.global_position)

func free_pads(limit: int) -> Array[int]:
	var out: Array[int] = []
	for slot in range(main.world.build_pads.size()):
		if not main.towers.has(slot):
			out.append(slot)
			if out.size() >= limit:
				break
	return out

func stage() -> Dictionary:
	return main.get("_tap_stage").duplicate()

func _run_all() -> void:
	print("=== DETOUR V0.8 TOUCH SUPPORT AUDIT ===")
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	main = current_scene
	ok(main != null, "battle scene loaded")
	if main == null:
		_report()
		return

	ok(main.has_method("_handle_screen_touch"), "touch handler present")
	ok(main.has_method("_pointer_screen"), "pointer abstraction present")
	ok(String(main.call("_cancel_hint")) != "", "cancel hint available",
		String(main.call("_cancel_hint")))

	var pads := free_pads(5)
	ok(pads.size() >= 4, "at least four free build pads", "count=%d" % pads.size())
	if pads.size() < 4:
		_report()
		return
	var pad_a: Vector2 = pad_screen(pads[0])
	var pad_b: Vector2 = pad_screen(pads[1])
	var pad_c: Vector2 = pad_screen(pads[2])
	var pad_d: Vector2 = pad_screen(pads[3])

	# --- 1/2 两段式建造 ---
	main.ui.select_build_type("minigun")
	var gold0: int = main.gold
	tap(pad_a)
	ok(main.towers.size() == 0, "first tap only previews, no tower", "towers=%d" % main.towers.size())
	ok(int(stage().get("slot", -1)) == pads[0], "first tap stages that pad", "stage=%s" % [stage()])
	ok(main.gold == gold0, "first tap does not spend gold", "gold=%d" % main.gold)
	tap(pad_a)
	ok(main.towers.size() == 1, "second tap on same pad builds", "towers=%d" % main.towers.size())
	ok(main.gold == gold0 - 100, "second tap charges minigun cost", "gold=%d" % main.gold)
	ok(stage().is_empty(), "stage cleared after build")

	# --- 3 换平台要重新确认 ---
	tap(pad_b)
	ok(main.towers.size() == 1, "tapping another pad does not build", "towers=%d" % main.towers.size())
	ok(int(stage().get("slot", -1)) == pads[1], "stage moved to the new pad")
	tap(pad_c)
	ok(main.towers.size() == 1, "third pad restages instead of building")
	ok(int(stage().get("slot", -1)) == pads[2], "stage now on third pad")

	# --- 4 拖动不算点击 ---
	tap_with_drag(pad_c, pad_c + Vector2(60, 40))
	ok(main.towers.size() == 1, "drag gesture does not build", "towers=%d" % main.towers.size())

	# --- 5 长按取消 ---
	main.call("_unhandled_input", _touch(pad_c, true))
	main.call("_tick_touch_hold", 0.5)
	ok(main.ui.selected_build_type() == "", "long press cancels build mode",
		"type='%s'" % main.ui.selected_build_type())
	main.call("_unhandled_input", _touch(pad_c, false))
	ok(main.towers.size() == 1, "release after long press does not build")

	# --- 6 浏览器模拟鼠标事件不得重复执行 ---
	main.ui.select_build_type("minigun")
	mouse_click(pad_d, InputEvent.DEVICE_ID_EMULATION)
	ok(main.towers.size() == 1, "emulated mouse click is ignored", "towers=%d" % main.towers.size())

	# --- 7 桌面鼠标路径不变：一次点击即建成 ---
	main.set("_touch_tap_guard_msec", 0)
	var gold_before: int = main.gold
	mouse_click(pad_d, 0)
	ok(main.towers.size() == 2, "real mouse click still builds in one go",
		"towers=%d" % main.towers.size())
	ok(main.gold == gold_before - 100, "mouse build charges once", "gold=%d" % main.gold)

	# --- 8 拆废墟两段确认 ---
	main.ui.clear_build_selection()
	main.call("_hide_build_preview")
	var rubble_cell := Vector2i(8, 7)
	var rubble_pos: Vector2 = cell_screen(rubble_cell)
	var gold_r: int = main.gold
	tap(rubble_pos)
	ok(main.gold == gold_r, "first tap on rubble does not pay out", "gold=%d" % main.gold)
	ok(String(stage().get("kind", "")) == "rubble", "rubble tap is staged", "stage=%s" % [stage()])
	ok(main.path_manager.grid.can_clear_rubble(rubble_cell), "rubble still intact after first tap")
	tap(rubble_pos)
	ok(not main.path_manager.grid.can_clear_rubble(rubble_cell), "second tap clears the rubble")
	ok(main.gold == gold_r + 20, "rubble reward paid once", "gold=%d" % main.gold)

	# --- 9 建墙两段确认 ---
	main.call("_on_terrain_mode_requested", "wall")
	ok(int(main.terrain_mode) == TERRAIN_WALL, "wall mode entered", "mode=%d" % int(main.terrain_mode))
	var wall_cell := Vector2i(6, 4)
	var wall_pos: Vector2 = cell_screen(wall_cell)
	var gold_w: int = main.gold
	tap(wall_pos)
	ok(main.gold == gold_w, "first tap on wall cell does not spend gold", "gold=%d" % main.gold)
	ok(not main.path_manager.grid.is_wall(wall_cell), "no wall built on first tap")
	ok(String(stage().get("kind", "")) == "wall", "wall tap is staged", "stage=%s" % [stage()])
	tap(wall_pos)
	ok(main.path_manager.grid.is_wall(wall_cell), "second tap builds the wall")
	ok(main.gold == gold_w - 30, "wall cost charged once", "gold=%d" % main.gold)

	# --- 10 点击 UI 不穿透 ---
	var bar_center := Vector2(640, 690)
	var gold_ui: int = main.gold
	tap(bar_center)
	ok(main.gold == gold_ui, "tap on bottom bar does not reach the map", "gold=%d" % main.gold)

	# --- 11 暂停状态下长按仍可取消 ---
	main.call("_cancel_terrain_mode")
	main.call("_on_terrain_mode_requested", "wall")
	main.set("paused", true)
	main.call("_unhandled_input", _touch(wall_pos, true))
	main.call("_tick_touch_hold", 0.5)
	ok(int(main.terrain_mode) == TERRAIN_NONE, "long press cancels terrain mode while paused", "mode=%d" % int(main.terrain_mode))
	main.call("_unhandled_input", _touch(wall_pos, false))
	main.set("paused", false)

	# --- 12 指针抽象：触屏落点优先，真鼠标移动后交回鼠标 ---
	main.call("_unhandled_input", _touch(pad_a, true))
	ok(main.call("_pointer_screen") == pad_a, "pointer follows the finger while down")
	main.call("_unhandled_input", _touch(pad_a, false))
	ok(main.call("_pointer_screen") == pad_a, "pointer keeps last touch after release")
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(300, 200)
	motion.device = 0
	main.call("_unhandled_input", motion)
	ok(main.call("_pointer_screen") != pad_a, "real mouse motion takes the pointer back",
		"%s" % [main.call("_pointer_screen")])

	_report()

func _report() -> void:
	print("--- SUMMARY ---")
	print("PASS: ", _pass)
	print("FAIL: ", _errors.size())
	for e in _errors:
		print("   - ", e)
	print("=== END ===")
