extends Node2D
## Batched source-alpha terrain transitions, with world-space textures sampled on the GPU.
var patches: Array = []
var texture: Texture2D


func _draw() -> void:
	for patch: Dictionary in patches:
		draw_texture_rect_region(texture, patch.destination, patch.source, patch.shade)
