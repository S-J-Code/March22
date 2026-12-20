shader_type fog;

uniform sampler3D density_noise : repeat_enable, filter_linear;
uniform sampler2D terrain_field : repeat_disable, filter_linear;
uniform vec2 terrain_origin;
uniform float terrain_span;
uniform vec4 mist_color : source_color;
uniform float mist_density;
uniform float basin_density_boost;
uniform float wake_strength;
uniform vec3 wake_origin;
uniform vec2 wake_velocity;

void fog() {
	vec3 flow = vec3(0.18, 0.015, 0.09) * TIME;
	vec3 sample_pos = (WORLD_POSITION - flow) * vec3(0.085, 0.22, 0.085);
	float cloud = texture(density_noise, sample_pos).r;
	float shape = smoothstep(0.24, 0.76, cloud);
	vec2 terrain_uv = (WORLD_POSITION.xz - terrain_origin) / terrain_span;
	vec2 terrain = texture(terrain_field, terrain_uv).rg;
	vec2 edge = abs(UVW.xz * 2.0 - 1.0);
	float border = 1.0 - smoothstep(0.55, 1.0, max(edge.x, edge.y));
	float above_floor = WORLD_POSITION.y - terrain.r;
	float height = smoothstep(-0.1, 0.16, above_floor)
		* (1.0 - smoothstep(0.45, 1.65, above_floor));

	float speed = length(wake_velocity);
	vec2 trail = wake_velocity * 0.45;
	vec2 offset = WORLD_POSITION.xz - wake_origin.xz;
	float along = clamp(-dot(offset, trail) / max(dot(trail, trail), 0.001), 0.0, 1.0);
	float trail_distance = length(offset + trail * along);
	float wake = (1.0 - smoothstep(0.35, 1.25, trail_distance))
		* (1.0 - smoothstep(0.4, 1.5, abs(WORLD_POSITION.y - wake_origin.y)))
		* smoothstep(0.35, 5.0, speed) * (1.0 - along * 0.65);

	DENSITY = mist_density * shape * border * height
		* (1.0 + terrain.g * basin_density_boost) * (1.0 - wake * wake_strength);
	ALBEDO = mist_color.rgb;
	EMISSION = vec3(0.0);
}
