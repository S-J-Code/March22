shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D suit_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D suit_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D suit_orm : filter_linear_mipmap_anisotropic;
uniform sampler2D visor_mask : filter_linear_mipmap_anisotropic;
uniform vec4 visor_glow : source_color = vec4(0.25, 0.78, 1.0, 1.0);
uniform float visor_energy = 1.65;
uniform float visor_clearcoat = 0.72;
uniform float visor_roughness = 0.18;
uniform float material_roughness = 0.94;
uniform float material_metallic = 1.0;
uniform float material_specular = 0.28;
uniform bool visor_powered = true;
uniform vec3 wear = vec3(0.0); // dirt, water, damage

float cell_hash(vec2 cell) {
	vec2 q = fract(cell * vec2(0.1031, 0.1030));
	q += dot(q, q.yx + 33.33);
	return fract(q.x * q.y * 19.19);
}

float patch_noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 blend_factor = smoothstep(vec2(0.0), vec2(1.0), fract(point));
	return mix(mix(cell_hash(cell), cell_hash(cell + vec2(1.0, 0.0)), blend_factor.x),
		mix(cell_hash(cell + vec2(0.0, 1.0)), cell_hash(cell + vec2(1.0)), blend_factor.x), blend_factor.y);
}

void fragment() {
	vec3 base = texture(suit_albedo, UV).rgb;
	vec3 orm = texture(suit_orm, UV).rgb;
	float glass = texture(visor_mask, UV).r;
	float fabric_mask = 1.0 - smoothstep(0.025, 0.28, glass);
	float roughness = clamp(orm.g * material_roughness, 0.06, 1.0);
	float metal = orm.b * material_metallic;
	float coat = glass * visor_clearcoat;
	float coat_roughness = glass * visor_roughness;

	if (max(wear.x, max(wear.y, wear.z)) > 0.01) {
		// UV-space marks follow the skinned suit and stay outside the visor.
		float patches = patch_noise(UV * vec2(39.0, 28.0));
		float mud = smoothstep(0.47, 0.84, patches) * wear.x * fabric_mask;
		float wet = smoothstep(0.22, 0.70, patches) * wear.y * fabric_mask;
		vec2 uv_dx = dFdx(UV);
		vec2 uv_dy = dFdy(UV);
		float scratch_lod = 1.0 - smoothstep(0.0015, 0.009, max(length(uv_dx), length(uv_dy)));
		vec2 scratch_grid = vec2(UV.x + UV.y * 0.65, UV.y - UV.x * 0.25) * vec2(67.0, 37.0);
		vec2 scratch_uv = fract(scratch_grid) - 0.5;
		float line = (1.0 - smoothstep(0.025, 0.12, abs(scratch_uv.y)))
			* (1.0 - smoothstep(0.17, 0.48, abs(scratch_uv.x)));
		float seed = cell_hash(floor(scratch_grid));
		float scratch = smoothstep(0.88 - wear.z * 0.42, 0.97 - wear.z * 0.32, seed)
			* line * wear.z * fabric_mask * scratch_lod;
		float scuff = smoothstep(0.66, 0.90, patches) * wear.z * fabric_mask;
		base = mix(base, base * 0.63 + vec3(0.074, 0.046, 0.026), mud * 0.85);
		base *= 1.0 - wet * 0.29 - scuff * 0.15;
		base = mix(base, base * 0.45 + vec3(0.24, 0.22, 0.19), scratch * 0.75);
		roughness = mix(roughness, 0.90, mud * 0.8 + scuff * (1.0 - mud * 0.8) * 0.18);
		roughness = mix(roughness, min(roughness, 0.26), wet * 0.78);
		metal *= 1.0 - mud * 0.65;
		coat = max(coat, wet * 0.42);
		coat_roughness = mix(coat_roughness, 0.25, wet);
	}

	ALBEDO = base;
	AO = orm.r;
	METALLIC = metal;
	ROUGHNESS = roughness;
	SPECULAR = material_specular;
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = coat_roughness;
	NORMAL_MAP = texture(suit_normal, UV).rgb;
	EMISSION = visor_powered ? visor_glow.rgb * visor_energy * glass : vec3(0.0);
}
