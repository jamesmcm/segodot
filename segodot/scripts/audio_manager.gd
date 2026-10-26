extends Node
## Plays the original game's sound calls and music from installed assets.
## The bridge captures SoundMod calls because IrrKlang has no Linux native library.

const EFFECT_VOICES := 8
const EFFECT_CACHE_BYTES := 64 * 1024 * 1024
var game_dir := ""
var effects: Array[AudioStreamPlayer] = []
var next_effect := 0
var music: AudioStreamPlayer
var music_path := ""
var music_wanted := false
var music_volume := 0.7
var effects_enabled := true
var music_enabled := false
var failed_paths: Dictionary = {}
var last_sequence := 0
var event_epoch := ""
var streams: Dictionary = {}
var resolved_paths: Dictionary = {}
var cache_bytes := 0
var event_delays_ms: Array[float] = []
var last_load_us := 0


func _ready() -> void:
	music = AudioStreamPlayer.new()
	music.bus = "Master"
	add_child(music)
	for i in range(EFFECT_VOICES):
		var player := AudioStreamPlayer.new()
		player.bus = "Master"
		add_child(player)
		effects.append(player)


func configure(config: Dictionary) -> void:
	var previous_directory := game_dir
	game_dir = str(config.get("game_dir", ""))
	if game_dir.is_empty():
		var assets := str(config.get("asset_dir", ""))
		if not assets.is_empty():
			game_dir = assets.get_base_dir()
	if previous_directory != game_dir:
		streams.clear()
		resolved_paths.clear()
		cache_bytes = 0
	# The original audio settings arrive with the first UI frame.
	music_volume = 0.7
	effects_enabled = true


func apply_state(audio: Dictionary) -> void:
	if audio.is_empty():
		return
	var was_enabled := music_enabled
	music_enabled = bool(audio.get("music", false))
	effects_enabled = bool(audio.get("sound", true))
	music_volume = clampf(float(audio.get("volume", 70)) / 100.0, 0.0, 1.0)
	var effect_volume := clampf(float(audio.get("volume2", 70)) / 100.0, 0.0, 1.0)
	for player in effects:
		if player.playing:
			player.volume_db = linear_to_db(maxf(effect_volume, 0.0001))
	if music.playing:
		music.volume_db = linear_to_db(maxf(music_volume, 0.0001))
	if not music_enabled:
		if was_enabled or music.playing:
			stop_music()
		music_wanted = false
	elif not was_enabled:
		# Enabling music (first frame or the Preferences toggle) starts the original theme;
		# a later stop_music event remains respected.
		music_wanted = true
		if music_path.is_empty() or not music.playing:
			play_music("shadowsound/inception.ogg", true)


func accept_events(data: Dictionary) -> void:
	var after := last_sequence
	var latest := int(data.get("latest", 0))
	var epoch := str(data.get("epoch", ""))
	# Loading a save resets the host's event sequence; accept the new stream rather than
	# ignoring every event as stale.
	if not epoch.is_empty():
		if epoch != event_epoch:
			after = 0
			event_epoch = epoch
		elif latest < after:
			return  # An older poll can arrive after an action's sounds.
	elif latest < after:
		after = 0
	last_sequence = maxi(after, latest)
	for event in data.get("events", []):
		if int(event.get("sequence", 0)) <= after:
			continue
		match str(event.get("kind", "")):
			"effect":
				if effects_enabled:
					play_effect(str(event.get("path", "")), float(event.get("volume", 1.0)))
					if event.has("emitted_at_ms"):
						event_delays_ms.append(
							maxf(
								0.0,
								(
									Time.get_unix_time_from_system() * 1000.0
									- float(event.emitted_at_ms)
								)
							)
						)
						if event_delays_ms.size() > 128:
							event_delays_ms.pop_front()
			"music":
				if music_enabled:
					music_wanted = true
					play_music(
						str(event.get("path", "")),
						bool(event.get("loop", true)),
						float(event.get("volume", music_volume))
					)
			"stop_music":
				stop_music()
				music_wanted = false
			"stop_effect":
				for player in effects:
					player.stop()
			"stop_all":
				for player in effects:
					player.stop()
				stop_music()


func play_effect(relative: String, volume: float) -> void:
	var started := Time.get_ticks_usec()
	var path := resolve(relative)
	if path.is_empty():
		return
	var stream := load_stream(path)
	if stream == null:
		return
	print_verbose("Original effect: " + path)
	var player := effects[next_effect]
	next_effect = (next_effect + 1) % effects.size()
	player.stream = stream
	player.volume_db = linear_to_db(maxf(clampf(volume, 0.0, 1.0) * 0.9, 0.0001))
	player.play()
	last_load_us = Time.get_ticks_usec() - started


func play_music(relative: String, loop := true, volume := -1.0) -> void:
	var path := resolve(relative)
	if path.is_empty():
		return
	if path == music_path and music.playing:
		return
	var stream := load_stream(path, true)
	if stream == null:
		return
	print_verbose("Original music: " + path)
	if stream is AudioStreamOggVorbis:
		stream.loop = loop
	elif stream is AudioStreamWAV:
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD if loop else AudioStreamWAV.LOOP_DISABLED
	music.stream = stream
	music.volume_db = linear_to_db(maxf(volume if volume >= 0 else music_volume, 0.0001))
	music_path = path
	music.play()


func stop_music() -> void:
	music.stop()
	music_path = ""
	music.stream = null


func load_stream(path: String, music := false) -> AudioStream:
	if not music and streams.has(path):
		return streams[path]
	var stream: AudioStream
	match path.get_extension().to_lower():
		"ogg":
			stream = AudioStreamOggVorbis.load_from_file(path)
		"wav":
			stream = AudioStreamWAV.load_from_file(path)
	if stream != null:
		if not music:
			var bytes: int = (
				stream.data.size()
				if stream is AudioStreamWAV
				else FileAccess.get_file_as_bytes(path).size()
			)
			if cache_bytes + bytes > EFFECT_CACHE_BYTES:
				streams.clear()
				cache_bytes = 0
			if bytes <= EFFECT_CACHE_BYTES:
				streams[path] = stream
				cache_bytes += bytes
		return stream
	if failed_paths.has(path):
		return null
	failed_paths[path] = true
	push_warning("Unsupported original audio asset: " + path)
	return null


func resolve(relative: String) -> String:
	if relative.is_empty():
		return ""
	if resolved_paths.has(relative):
		return resolved_paths[relative]
	if relative.is_absolute_path():
		return relative if FileAccess.file_exists(relative) else ""
	var current := game_dir
	if current.is_empty():
		return ""
	for segment in relative.replace("\\", "/").split("/", false):
		var candidate := current.path_join(segment)
		if FileAccess.file_exists(candidate) or DirAccess.dir_exists_absolute(candidate):
			current = candidate
			continue
		# Asset trees are usually lowercase, but Windows paths are case-insensitive.
		var directory := DirAccess.open(current)
		if directory == null:
			return ""
		var match_name := ""
		for entry in directory.get_directories() + directory.get_files():
			if entry.to_lower() == segment.to_lower():
				match_name = entry
				break
		if match_name.is_empty():
			return ""
		current = current.path_join(match_name)
	resolved_paths[relative] = current
	return current
