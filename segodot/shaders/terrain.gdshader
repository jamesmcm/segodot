shader_type canvas_item;
render_mode unshaded;

uniform sampler2D map_cells : filter_nearest, repeat_disable;
uniform sampler2DArray terrain_textures : filter_linear_mipmap, repeat_enable;
uniform sampler2D layer_settings : filter_nearest, repeat_disable;
uniform sampler2D fallback_colors : filter_nearest, repeat_disable;
uniform vec2 map_size;
uniform vec2 view_size;
uniform vec2 camera_pan;
uniform float camera_zoom = 1.0;
uniform float layer_count = 1.0;
uniform vec2 texture_period = vec2(848.0, 768.0);
uniform vec2 texture_offset = vec2(42.0, 48.0);
uniform float wrap_period = 0.0;
uniform vec4 overview_grid = vec4(0.0);
uniform float overview_offset = 0.0;

float canonical_column(float x) {
    int width = int(map_size.x);
    return float(((int(x) % width) + width) % width);
}

void fragment() {
    vec2 world = (UV * view_size - camera_pan) / camera_zoom;
    float pick_x = wrap_period > 0.0 ? mod(world.x, wrap_period) : world.x;
    float column = floor(pick_x / 106.0 + 0.5);
    vec2 hex = vec2(-1.0);
    float best = 1e20;
    // Match the CPU odd-q picker, including the sloped corners and column parity.
    for (int dx = -1; dx <= 1; dx++) {
        float x = column + float(dx);
        float sample_x = wrap_period > 0.0 ? canonical_column(x) : x;
        float row = floor(world.y / 96.0 - mod(sample_x, 2.0) * 0.5 + 0.5);
        {
            float y = row;
            vec2 center = vec2(x * 106.0, (y + mod(sample_x, 2.0) * 0.5) * 96.0);
            vec2 delta = abs(vec2(pick_x, world.y) - center);
            float distance_squared = dot(delta, delta);
            if (delta.y <= 48.0 && delta.x + delta.y * (22.0 / 48.0) <= 64.0 && distance_squared < best) {
                best = distance_squared;
                hex = vec2(x, y);
            }
        }
    }
    bool overview = overview_grid.x > 0.0;
    vec4 result = vec4(0.047, 0.075, 0.11, 1.0);
    // Source textures belong to the canonical hex, including the part of column zero
    // extending left of the seam. Wrapped copies must sample that same source region.
    vec2 source_world = world;
    if (wrap_period > 0.0) {
        float canonical_x = canonical_column(hex.x);
        source_world.x = pick_x - (hex.x - canonical_x) * 106.0;
        hex.x = canonical_x;
    }
    if (overview) {
        // The original overview uses square, staggered cells at an integer scale.
        // Its selection/hit-test controller keeps this geometry; only the base pixels
        // are supplied here, beneath the original semantic thematic overlays.
        vec2 grid = (UV * view_size - overview_grid.zw) / overview_grid.xy;
        float x = floor(grid.x);
        float parity = mod(x, 2.0);
        float y = floor(grid.y + 0.5 - parity * 0.5);
        hex = vec2(canonical_column(x + overview_offset), y);
        if (x < 0.0 || x >= map_size.x) hex.x = -1.0;
        source_world = vec2(hex.x * 106.0 + (fract(grid.x) - 0.5) * 80.0,
            (y + mod(hex.x, 2.0) * 0.5) * 96.0 + (grid.y - y - parity * 0.5) * 96.0);
        result = vec4(vec3(mod(UV.y * view_size.y, 6.0) >= 3.0 && mod(UV.y * view_size.y, 6.0) < 4.0 ? 0.314 : 0.235), 1.0);
    }
    if (hex.x >= 0.0 && hex.y >= 0.0 && hex.x < map_size.x && hex.y < map_size.y) {
        vec4 cell = texture(map_cells, (hex + vec2(0.5)) / map_size);
        float layer = floor(cell.r * 255.0 + 0.5) - 1.0;
        if (cell.g > 0.0) {
            vec3 color = texture(fallback_colors, (hex + vec2(0.5)) / map_size).rgb;
            if (layer >= 0.0) {
                vec4 settings = texture(layer_settings, vec2((layer + 0.5) / layer_count, 0.5));
                // Original terrain cache repeats every eight columns/eight rows. Sample in world
                // space so camera movement and zoom never shift the texture inside a hex.
                vec3 raw = textureGrad(terrain_textures, vec3((source_world + texture_offset) / texture_period, layer), dFdx(world) / texture_period, dFdy(world) / texture_period).rgb;
                float gray = dot(raw, vec3(0.07, 0.71, 0.21));
                color = mix(clamp(raw * settings.rgb, vec3(0.0), vec3(1.0)), vec3(gray), settings.a);
            }
            result = vec4(color * (cell.g < 0.75 && !overview ? 0.6 : 1.0), 1.0);
        }
    }
    COLOR = result;
}
