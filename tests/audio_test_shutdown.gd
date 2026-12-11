extends RefCounted

static func drain(tree: SceneTree) -> void:
	# Give the audio server real time to release playback started by rapid test scenes.
	var director := tree.root.get_node_or_null("AudioDirector")
	if director != null:
		director.queue_free()
	var deadline := Time.get_ticks_msec() + 100
	while Time.get_ticks_msec() < deadline:
		OS.delay_msec(5)
		await tree.process_frame
