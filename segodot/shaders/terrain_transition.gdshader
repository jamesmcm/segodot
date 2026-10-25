shader_type canvas_item;
render_mode unshaded;
uniform sampler2D terrain_texture : filter_linear_mipmap, repeat_enable;
uniform vec4 effect = vec4(1.0, 1.0, 1.0, 0.0);
uniform float wrap_period = 0.0;
varying vec2 source_position;
varying vec4 tint;
void vertex() {
    tint = COLOR;
    source_position = VERTEX;
}
void fragment() {
    // Each source mask belongs to one receiving hex. Clip its rectangular atlas
    // region to that hex, then keep its own canonical texture phase on both sides
    // of the seam. Neighbouring rectangles must not blend into column zero.
    vec2 local = mod(UV * vec2(textureSize(TEXTURE, 0)), vec2(128.0, 96.0)) - vec2(64.0, 48.0);
    vec2 distance = abs(local);
    if (distance.y > 48.0 || distance.x + distance.y * (22.0 / 48.0) > 64.0) discard;
    vec2 center = source_position - local;
    if (wrap_period > 0.0) {
        int width = int(round(wrap_period / 106.0));
        int column = int(round(center.x / 106.0));
        center.x = float(((column % width) + width) % width) * 106.0;
    }
    vec2 sample_uv = (center + local + vec2(42.0, 48.0)) / vec2(848.0, 768.0);
    // Derivatives of the continuous local coordinates avoid choosing a distant mip
    // level when a quad crosses a discontinuity in the wrapped world coordinates.
    vec3 raw = textureGrad(terrain_texture, sample_uv, dFdx(source_position) / vec2(848.0,768.0), dFdy(source_position) / vec2(848.0,768.0)).rgb;
    vec3 color = mix(clamp(raw * effect.rgb, vec3(0.0), vec3(1.0)), vec3(dot(raw, vec3(0.07, 0.71, 0.21))), effect.a);
    COLOR = vec4(color * tint.rgb, texture(TEXTURE, UV).a * tint.a);
}
