shader_type spatial;
render_mode unshaded, blend_add, cull_back, shadows_disabled;

uniform vec4 tint : source_color = vec4(0.28, 0.76, 1.0, 1.0);
uniform float elapsed = 0.0;
varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float along = clamp(0.5 - local_pos.y, 0.0, 1.0);
	float angle = atan(local_pos.z, local_pos.x);
	float twist = angle * 3.0 - along * 12.0 - elapsed * 7.0;
	float filament = pow(0.5 + 0.5 * cos(twist), 9.0);
	float wake = pow(0.5 + 0.5 * cos(twist + 0.55), 3.0);
	float pulse = pow(0.5 + 0.5 * cos(along * 34.0 + elapsed * 24.0), 4.0);
	float face = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float gate = smoothstep(0.0, 0.05, along) * (1.0 - smoothstep(0.88, 1.0, along));
	ALBEDO = mix(tint.rgb, vec3(0.75, 0.94, 1.0), filament * pulse * 0.75) * (1.1 + pulse);
	ALPHA = gate * (0.045 * face + 0.14 * wake + filament * (0.28 + 0.46 * pulse));
}
