shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, ambient_light_disabled, specular_disabled;

#include "res://shaders/fog.gdshaderinc"

uniform sampler2D dust_texture : filter_linear_mipmap, repeat_disable;
uniform vec4 dust_color : source_color = vec4(0.75, 0.72, 0.66, 0.55);
uniform vec4 glow_color : source_color = vec4(0.0);
uniform float glow_energy = 0.0;
uniform float cluster_strength : hint_range(0.0, 1.0) = 0.5;
uniform float wake_strength : hint_range(0.0, 1.0) = 0.65;
uniform vec2 wake_velocity = vec2(0.0);
// Values match AIR_PARTICLE_STYLES in AtmosphereController.
uniform int particle_style : hint_enum("Dust", "Spores", "Ash and sparks", "Ice", "Bioluminescent") = 0;
const int DUST = 0;
const int SPORES = 1;
const int ASH_AND_SPARKS = 2;
const int ICE = 3;
const int BIOLUMINESCENT = 4;

varying float visibility;
varying flat float cluster_density;
varying flat float life;
varying flat float variation;
varying flat vec2 ice_axis;

float cluster_seed(vec2 cell) {
	vec2 q = fract(cell * vec2(0.1031, 0.1030));
	q += dot(q, q.yx + 33.33);
	return fract(q.x * q.y * 19.19);
}

float air_density(vec2 position) {
	vec2 cell = floor(position);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(position));
	return mix(
		mix(cluster_seed(cell), cluster_seed(cell + vec2(1.0, 0.0)), f.x),
		mix(cluster_seed(cell + vec2(0.0, 1.0)), cluster_seed(cell + vec2(1.0)), f.x),
		f.y
	);
}

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	// World-space patches stay in the cave as the emitter follows the player.
	float density_sample = air_density(center.xz * 0.4 + vec2(7.1, 11.3) + TIME * vec2(0.028, -0.016));
	cluster_density = mix(1.0, mix(0.37, 1.42, smoothstep(0.30, 0.73, density_sample)), cluster_strength);
	visibility = fog_visibility(center.xz, 6.0, 11.0);
	float speed = length(wake_velocity);
	if (speed > 0.1 && wake_strength > 0.0 && visibility > 0.0) {
		vec2 direction = wake_velocity / speed;
		vec2 side_axis = vec2(-direction.y, direction.x);
		vec2 offset = center.xz - player_world_pos.xz;
		float along = dot(offset, direction);
		float lateral = dot(offset, side_axis);
		float envelope = 1.0 - smoothstep(0.18, 1.0, length(vec2((along + 0.55) / 1.95, lateral / 1.15)));
		envelope *= 1.0 - smoothstep(0.35, 1.3, abs(center.y - player_world_pos.y));
		float force = envelope * wake_strength * smoothstep(0.25, 5.5, speed);
		if (force > 0.0) {
			float side = clamp(lateral * 3.0, -1.0, 1.0);
			center.xz += (side_axis * side * 0.75 + direction * 0.22) * force;
			center.y += 0.28 * force;
			visibility = min(visibility, fog_visibility(center.xz, 6.0, 11.0));
		}
	}
	mat4 billboard = mat4(
		INV_VIEW_MATRIX[0] * length(MODEL_MATRIX[0].xyz),
		INV_VIEW_MATRIX[1] * length(MODEL_MATRIX[1].xyz),
		INV_VIEW_MATRIX[2],
		vec4(center, 1.0)
	);
	MODELVIEW_MATRIX = VIEW_MATRIX * billboard;
	MODELVIEW_NORMAL_MATRIX = mat3(1.0);
	life = clamp(INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.001), 0.0, 1.0);
	variation = fract(float(INSTANCE_ID) * 0.618034);
	ice_axis = vec2(1.0, 0.0);
	if (particle_style == ICE) {
		float angle = variation * TAU + TIME * mix(-0.45, 0.45, variation);
		ice_axis = vec2(cos(angle), sin(angle));
	}
}

void fragment() {
	float shape = texture(dust_texture, UV).a;
	vec3 color = dust_color.rgb;
	vec3 glow = glow_color.rgb * glow_energy;
	if (particle_style == SPORES) {
		// Soft halo around a small nucleus. Variation keeps the spores from pulsing together.
		float pulse = 0.75 + 0.25 * sin(TIME * 2.0 + variation * TAU);
		shape = shape * 0.55 + pow(shape, 4.0) * 0.35;
		glow *= pulse * shape;
	} else if (particle_style == ASH_AND_SPARKS) {
		vec2 p = UV * 2.0 - 1.0;
		if (variation < 0.16) {
			shape = 1.0 - smoothstep(0.08, 0.92, length(p * vec2(3.8, 1.15)));
			shape *= 1.0 - smoothstep(0.16, 0.52, life);
			glow *= 2.6;
		} else {
			p.x += p.y * (variation - 0.5);
			shape = 1.0 - smoothstep(0.18, 1.0, length(p * vec2(1.4, 2.5)));
			color = vec3(0.36, 0.30, 0.25);
			glow = vec3(0.0);
		}
	} else if (particle_style == ICE) {
		vec2 p = UV * 2.0 - 1.0;
		vec2 crystal = vec2(dot(p, ice_axis), dot(p, vec2(-ice_axis.y, ice_axis.x)));
		float outline = abs(crystal.x) * 2.1 + abs(crystal.y) * 1.25;
		shape = 1.0 - smoothstep(0.6, 1.0, outline);
		color *= mix(0.54, 1.0, smoothstep(-0.1, 0.08, crystal.x));
		glow *= 0.16;
	} else if (particle_style == BIOLUMINESCENT) {
		float pulse = 0.52 + 0.48 * sin(TIME * 1.25 + variation * TAU);
		float center = pow(shape, 3.0);
		shape = shape * 0.42 + center * 0.58;
		glow *= (0.30 + pulse * 1.4) * (0.3 + center);
	}
	if (particle_style != DUST) {
		shape *= smoothstep(0.0, 0.12, life) * (1.0 - smoothstep(0.68, 1.0, life));
	}
	float opacity = clamp(shape * dust_color.a * COLOR.a * visibility * cluster_density, 0.0, 1.0);
	if (opacity < 0.004) {
		discard;
	}
	ALBEDO = color;
	EMISSION = glow;
	ALPHA = opacity;
}

void light() {
	// Dust scatters light even when its camera-facing quad points away from the lamp.
	// Godot supplies the spotlight's range, cone falloff, projector and shadows.
	DIFFUSE_LIGHT += LIGHT_COLOR * (ATTENUATION * 0.22);
}
