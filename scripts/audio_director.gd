extends Node
## V0.7.1 像素风音频总线：BGM 循环 + 音效池 + 静音控制。
## 用 autoload 保证场景切换不断音；Web 首次点击后自动恢复音频上下文。

const MUSIC := {
	"menu": {"path": "res://assets/audio/music/menu_theme.wav", "db": -13.0},
	"battle": {"path": "res://assets/audio/music/battle_theme.wav", "db": -11.0},
}

const SFX := {
	"ui_hover": {"path": "res://assets/audio/sfx/ui_hover.wav", "db": -18.0},
	"ui_click": {"path": "res://assets/audio/sfx/ui_click.wav", "db": -11.0},
	"ui_confirm": {"path": "res://assets/audio/sfx/ui_confirm.wav", "db": -9.0},
	"build": {"path": "res://assets/audio/sfx/build.wav", "db": -7.0},
	"upgrade": {"path": "res://assets/audio/sfx/upgrade.wav", "db": -7.0},
	"sell": {"path": "res://assets/audio/sfx/sell.wav", "db": -8.0},
	"terrain": {"path": "res://assets/audio/sfx/terrain.wav", "db": -7.0},
	"wave_start": {"path": "res://assets/audio/sfx/wave_start.wav", "db": -7.0},
	"enemy_die": {"path": "res://assets/audio/sfx/enemy_die.wav", "db": -10.0},
	"core_hit": {"path": "res://assets/audio/sfx/core_hit.wav", "db": -5.0},
	"error": {"path": "res://assets/audio/sfx/error.wav", "db": -10.0},
	"boss_warn": {"path": "res://assets/audio/sfx/boss_warn.wav", "db": -7.0},
}

const JINGLE := {
	"victory": {"path": "res://assets/audio/sfx/victory.wav", "db": -5.0},
	"defeat": {"path": "res://assets/audio/sfx/defeat.wav", "db": -5.0},
}

var _music: AudioStreamPlayer
var _jingle: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cursor := 0
var _cache: Dictionary = {}
var _music_key := ""
var _muted := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_music = _make_player("Music", -12.0)
	_jingle = _make_player("Jingle", -5.0)
	for i in range(8):
		_sfx_players.append(_make_player("Sfx%d" % i, -8.0))
	_preload_all()

func _make_player(node_name: String, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	p.volume_db = db
	add_child(p)
	return p

func _preload_all() -> void:
	for key in MUSIC:
		_load_stream(String(MUSIC[key]["path"]), true)
	for key in SFX:
		_load_stream(String(SFX[key]["path"]), false)
	for key in JINGLE:
		_load_stream(String(JINGLE[key]["path"]), false)

func _load_stream(path: String, looped: bool) -> AudioStream:
	if _cache.has(path):
		return _cache[path]
	var res: Resource = load(path)
	if res == null or not (res is AudioStreamWAV):
		push_warning("AudioDirector: missing %s" % path)
		return null
	var wav := (res as AudioStreamWAV).duplicate() as AudioStreamWAV
	if looped:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		# loop_end 以「帧」为单位；按解码后的时长换算，避免导入格式变化后算成半个循环。
		wav.loop_begin = 0
		var frames := int(round(wav.get_length() * float(maxi(1, wav.mix_rate))))
		wav.loop_end = maxi(1, frames)
	_cache[path] = wav
	return wav

func play_music(key: String) -> void:
	if not MUSIC.has(key):
		return
	if _music_key == key and _music.playing:
		return
	var info: Dictionary = MUSIC[key]
	var stream := _load_stream(String(info["path"]), true)
	if stream == null:
		return
	if _jingle.playing:
		_jingle.stop()
	_music.stream = stream
	_music.volume_db = float(info.get("db", -12.0))
	_music.play()
	_music_key = key

func stop_music() -> void:
	_music.stop()
	_music_key = ""

func play_jingle(key: String) -> void:
	if not JINGLE.has(key):
		return
	var info: Dictionary = JINGLE[key]
	var stream := _load_stream(String(info["path"]), false)
	if stream == null:
		return
	_music.stop()
	_music_key = ""
	_jingle.stream = stream
	_jingle.volume_db = float(info.get("db", -5.0))
	_jingle.play()

func play_sfx(key: String, pitch_jitter: float = 0.0) -> void:
	if not SFX.has(key):
		return
	var info: Dictionary = SFX[key]
	var stream := _load_stream(String(info["path"]), false)
	if stream == null:
		return
	var p := _sfx_players[_sfx_cursor % _sfx_players.size()]
	_sfx_cursor += 1
	p.stream = stream
	p.volume_db = float(info.get("db", -8.0))
	p.pitch_scale = 1.0 + randf_range(-pitch_jitter, pitch_jitter)
	p.play()

func toggle_mute() -> bool:
	_muted = not _muted
	AudioServer.set_bus_mute(0, _muted)
	return _muted

func set_muted(value: bool) -> void:
	_muted = value
	AudioServer.set_bus_mute(0, _muted)

func is_muted() -> bool:
	return _muted

func current_music() -> String:
	return _music_key

func has_stream(path: String) -> bool:
	return _cache.has(path)

func _input(_event: InputEvent) -> void:
	# Web 首次交互前浏览器会挂起 AudioContext；第一次点击/按键后恢复当前 BGM。
	if _music.stream != null and not _music.playing and _music_key != "" and not _muted:
		_music.play()
