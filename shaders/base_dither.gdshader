shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Единый шейдер стен, крыш и ажурной вышки базы March22.
// 1) Вырезает стены/фермы, стоящие между камерой и игроком (dither, без alpha-overdraw).
// 2) Плавно растворяет крышу модуля через roof_dissolve (0 — видна, 1 — исчезла).

global uniform vec3 player_world_pos;

uniform vec4 albedo_color : source_color = vec4(0.32, 0.36, 0.42, 1.0);
uniform float roughness_val : hint_range(0.0, 1.0) = 0.65;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.25;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 1.0;

uniform float roof_dissolve : hint_range(0.0, 1.0) = 0.0;
uniform bool enable_player_cutout = true;
uniform float cutout_radius = 2.0;

varying vec3 world_pos;

float bayer4x4(vec2 frag_coord) {
	int x = int(mod(frag_coord.x, 4.0));
	int y = int(mod(frag_coord.y, 4.0));
	mat4 m = mat4(
		vec4(0.0, 8.0, 2.0, 10.0),
		vec4(12.0, 4.0, 14.0, 6.0),
		vec4(3.0, 11.0, 1.0, 9.0),
		vec4(15.0, 7.0, 13.0, 5.0)
	);
	return m[x][y] / 16.0;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float threshold = bayer4x4(FRAGCOORD.xy);

	// 1. Растворение крыши при входе игрока в модуль / в режиме строительства.
	if (roof_dissolve > 0.001) {
		if (roof_dissolve >= 0.99 || threshold < roof_dissolve) {
			discard;
		}
	}

	// 2. Dither-вырезание стен и вышки между камерой и игроком.
	if (enable_player_cutout) {
		vec3 cam_to_player = player_world_pos + vec3(0.0, 0.9, 0.0) - CAMERA_POSITION_WORLD;
		float player_dist = length(cam_to_player);
		vec3 ray_dir = cam_to_player / max(player_dist, 0.001);

		vec3 cam_to_frag = world_pos - CAMERA_POSITION_WORLD;
		float proj = dot(cam_to_frag, ray_dir);

		// Режем только то, что ближе к камере, чем игрок.
		if (proj > 0.5 && proj < player_dist - 0.35) {
			vec3 closest = CAMERA_POSITION_WORLD + ray_dir * proj;
			float dist_to_ray = length(world_pos - closest);
			if (dist_to_ray < cutout_radius) {
				float fade = 1.0 - smoothstep(cutout_radius * 0.35, cutout_radius, dist_to_ray);
				if (threshold < fade * 0.92) {
					discard;
				}
			}
		}
	}

	ALBEDO = albedo_color.rgb;
	ROUGHNESS = roughness_val;
	METALLIC = metallic_val;
	EMISSION = emission_color * emission_energy;
}
