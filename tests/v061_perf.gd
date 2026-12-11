extends SceneTree
# V0.6.1 性能对照：接入 vs 移除守护者的帧耗时对比
const ROUNDS := 240
var m
func _initialize():
	print("=== V061 PERF ===")
	change_scene_to_file("res://main.tscn")
	await process_frame; await process_frame
	m = current_scene
	m.prep_timer = 99999.0
	#  warmup
	for i in range(30): await process_frame
	var t0 = Time.get_ticks_usec()
	for i in range(ROUNDS): await process_frame
	var with_ms = float(Time.get_ticks_usec()-t0)/1000.0/ROUNDS
	# 移除守护者后同条件测量
	var g = m.guardian
	m.guardian.visible = false
	m.guardian.set_process(false)
	for i in range(30): await process_frame
	var t1 = Time.get_ticks_usec()
	for i in range(ROUNDS): await process_frame
	var without_ms = float(Time.get_ticks_usec()-t1)/1000.0/ROUNDS
	print("WITH_BOT_MS=%.3f WITHOUT_BOT_MS=%.3f DELTA=%.3f" % [with_ms, without_ms, with_ms-without_ms])
	print("RESULT=%s" % ("PASS" if absf(with_ms-without_ms) < 2.0 else "REVIEW"))
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(0)
