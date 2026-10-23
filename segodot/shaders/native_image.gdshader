shader_type canvas_item;
render_mode unshaded;
uniform vec4 red = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 green = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 blue = vec4(0.0, 0.0, 1.0, 0.0);
uniform vec4 alpha = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 offset = vec4(0.0);
void fragment() {
    vec4 sample_color = COLOR;
    COLOR = clamp(vec4(dot(sample_color, red), dot(sample_color, green),
        dot(sample_color, blue), dot(sample_color, alpha)) + offset, vec4(0.0), vec4(1.0));
}
