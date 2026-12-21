// Общий код тумана войны. Подключается через #include.
global uniform vec3 player_world_pos;
global uniform vec4 lens_fog_cone;
global uniform sampler2D fog_tex;
global uniform vec4 fog_params; // xy = мировая клетка текселя (0,0), z = размер, w = дальность пара

// Ручная билинейная выборка (не зависит от фильтра глобальной текстуры).
// RG = видимость и свет ракет, BA = видимая вода и открытые для луча клетки.
vec4 mine_window_sample(vec2 wxz) {
	float size = fog_params.z;
	vec2 p = wxz - fog_params.xy;
	if (p.x < 0.0 || p.y < 0.0 || p.x >= size - 1.0 || p.y >= size - 1.0) {
		return vec4(0.0);
	}
	ivec2 i0 = ivec2(floor(p));
	vec2 f = fract(p);
	vec4 a = texelFetch(fog_tex, i0, 0);
	vec4 b = texelFetch(fog_tex, i0 + ivec2(1, 0), 0);
	vec4 c = texelFetch(fog_tex, i0 + ivec2(0, 1), 0);
	vec4 d = texelFetch(fog_tex, i0 + ivec2(1, 1), 0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec2 fog_sample(vec2 wxz) {
	return mine_window_sample(wxz).rg;
}

// fs/fe — затухание по расстоянию от игрока только для LOS-канала.
float fog_visibility(vec2 wxz, float fs, float fe) {
	vec2 f = fog_sample(wxz);
	float d = distance(wxz, player_world_pos.xz);
	if (lens_fog_cone.w > fe && d > fs) {
		vec2 ray = (wxz - player_world_pos.xz) / max(d, 0.001);
		float weight = smoothstep(lens_fog_cone.z, 1.0, dot(ray, lens_fog_cone.xy));
		fe = mix(fe, lens_fog_cone.w, weight);
	}
	return max(f.r * (1.0 - smoothstep(fs, fe, d)), f.g);
}
