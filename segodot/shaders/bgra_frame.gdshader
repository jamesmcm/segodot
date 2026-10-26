shader_type canvas_item;

varying vec4 tint;

void vertex() {
	tint = COLOR;
}

void fragment() {
	vec4 pixel = texture(TEXTURE, UV);
	COLOR = vec4(pixel.b, pixel.g, pixel.r, 1.0) * tint;
}
