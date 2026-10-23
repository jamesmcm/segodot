shader_type canvas_item;
render_mode unshaded;
uniform sampler2D terrain_texture : filter_linear_mipmap, repeat_enable;
uniform vec4 effect = vec4(1.0, 1.0, 1.0, 0.0);
varying vec2 world_uv;
varying vec4 tint;
void vertex() {
    tint = COLOR;
    world_uv = (VERTEX + vec2(42.0, 48.0)) / vec2(848.0, 768.0);
}
void fragment() {
    vec3 raw = texture(terrain_texture, world_uv).rgb;
    vec3 color = mix(clamp(raw * effect.rgb, vec3(0.0), vec3(1.0)), vec3(dot(raw, vec3(0.07, 0.71, 0.21))), effect.a);
    COLOR = vec4(color * tint.rgb, texture(TEXTURE, UV).a * tint.a);
}
