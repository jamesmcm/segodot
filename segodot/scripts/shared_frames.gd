extends RefCounted
## Latest-frame mailbox with two pixel slots. The writer fills the inactive slot and then
## publishes the slot index, so a reader never copies a half-written frame. The header version
## is rechecked after the copy.
const HEADER := 64
const SLOT_HEADER := 8
const MAX_PIXELS := 5120 * 2160 * 4
const MAX_JSON := 1024 * 1024
var file: FileAccess
var path := ""
var sequence := 0
var received := 0
var last_read_usec := 0


func open_file(value: String) -> void:
	path = value
	file = null
	sequence = 0


func poll() -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	# FileAccess's stdio read-ahead otherwise retains yesterday's header across polls.
	# Reopening a tmpfs inode is cheap and makes the cross-process publish visible.
	file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	file.seek(0)
	var header := file.get_buffer(HEADER)
	if header.size() != HEADER:
		return {}
	var current := header.decode_u64(0)
	if current == 0 or current == sequence:
		return {}
	var width := header.decode_u32(8)
	var height := header.decode_u32(12)
	var json_size := header.decode_u32(16)
	var byte_size := header.decode_u32(20)
	var slot := header.decode_u32(24)
	var slot_size := header.decode_u32(28)
	if width < 1 or height < 1 or slot > 1 or slot_size < SLOT_HEADER:
		return {}
	if byte_size != width * height * 4 or byte_size > MAX_PIXELS or json_size > MAX_JSON:
		return {}
	var started := Time.get_ticks_usec()
	file.seek(HEADER + slot * slot_size)
	var lengths := file.get_buffer(SLOT_HEADER)
	if (
		lengths.size() != SLOT_HEADER
		or lengths.decode_u32(0) != json_size
		or lengths.decode_u32(4) != byte_size
	):
		return {}
	var metadata := file.get_buffer(json_size)
	var pixels := file.get_buffer(byte_size)
	file.seek(0)
	var confirm := file.get_buffer(HEADER)
	if confirm.size() != HEADER:
		return {}
	var confirmed := confirm.decode_u64(0)
	# A newer publish to the *other* slot cannot have touched the bytes we just copied.
	if confirmed != current and confirm.decode_u32(24) == slot:
		return {}
	if pixels.size() != byte_size or metadata.size() != json_size:
		return {}
	var parsed: Variant = JSON.parse_string(metadata.get_string_from_utf8())
	if not parsed is Dictionary:
		return {}
	sequence = current
	received += 1
	last_read_usec = Time.get_ticks_usec() - started
	parsed["pixels"] = pixels
	return parsed
