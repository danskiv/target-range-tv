shader_type spatial;
render_mode unshaded, cull_back;

uniform vec4 base_color : source_color = vec4(0.027, 0.043, 0.086, 1.0);
uniform vec4 grid_color : source_color = vec4(0.133, 0.827, 0.933, 1.0);
uniform vec4 accent_color : source_color = vec4(0.910, 0.475, 0.976, 1.0);
uniform float cell_size = 2.0;
uniform float line_thickness = 0.045;
uniform float scroll_speed = 1.6;
uniform float emission_boost = 1.55;
uniform float fade_start = 14.0;
uniform float fade_end = 44.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grid_line(vec2 coord, float thickness) {
	vec2 deriv = max(fwidth(coord), vec2(0.0001));
	vec2 grid = abs(fract(coord - 0.5) - 0.5) / deriv;
	float line = min(grid.x, grid.y);
	return 1.0 - clamp(line - thickness * 10.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv_scroll = vec2(world_pos.x, world_pos.z + TIME * scroll_speed) / cell_size;
	float major = grid_line(uv_scroll * 0.25, line_thickness * 1.4);
	float minor = grid_line(uv_scroll, line_thickness) * 0.42;

	float dist = length(world_pos.xz);
	float dist_fade = 1.0 - smoothstep(fade_start, fade_end, dist);

	vec3 glow_tint = mix(grid_color.rgb, accent_color.rgb, major * 0.35);
	float intensity = clamp(major + minor, 0.0, 1.0) * dist_fade;

	ALBEDO = mix(base_color.rgb, glow_tint * emission_boost, intensity);
}
