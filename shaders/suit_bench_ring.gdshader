shader_type spatial;

uniform vec4 status_color : source_color = vec4(0.12, 0.95, 0.52, 1.0);
uniform bool busy = false;
uniform bool pulse = false;
varying vec2 local_position;

void vertex() {
	local_position = VERTEX.xz;
}

void fragment() {
	float energy = 1.4;
	if (busy) {
		float angle = atan(local_position.y, local_position.x);
		energy = 0.35 + 2.8 * pow(max(cos(angle - TIME * 5.0), 0.0), 8.0);
	} else if (pulse) {
		energy = 1.15 + 0.65 * sin(TIME * 3.0);
	}
	ALBEDO = status_color.rgb * 0.18;
	EMISSION = status_color.rgb * energy;
}
