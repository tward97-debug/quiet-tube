// Deep-space sky: procedural starfield + a small, hard-edged star whose
// apparent diameter is ~0.7 deg (a bit larger than the Sun seen from Earth).
// The star is drawn at the direction of the first DirectionalLight3D
// (LIGHT0), so moving the "Sun" node moves both the disc and the light beam.
// The DirectionalLight3D keeps light_angular_distance = 0 for razor shadows;
// the visible disc size comes from this shader instead.
shader_type sky;

uniform vec3 space_color : source_color = vec3(0.002, 0.003, 0.007);
uniform float star_density_fine : hint_range(0.0, 1.0) = 0.10;
uniform float star_density_bright : hint_range(0.0, 1.0) = 0.05;
uniform float star_brightness = 2.2;
uniform float sun_angular_diameter_deg = 0.7;
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.84);
uniform float sun_disc_intensity = 80.0;  // HDR: feeds the glow pass.
uniform float corona_intensity = 3.0;
uniform float corona_width_deg = 0.6;
uniform float halo_intensity = 0.06;
uniform float halo_width_deg = 6.0;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// One layer of stars: jittered point per 3D grid cell, sampled on the sphere.
vec3 star_layer(vec3 dir, float scale, float density, float size) {
	vec3 p = dir * scale;
	vec3 cell = floor(p);
	vec3 local = fract(p);
	float present = step(1.0 - density, hash13(cell));
	vec3 star_pos = 0.25 + 0.5 * hash33(cell);
	float d = length(local - star_pos);
	float b = (1.0 - smoothstep(0.0, size, d)) * present;
	float temp = hash13(cell + 17.0);
	vec3 tint = mix(vec3(1.0, 0.78, 0.6), vec3(0.7, 0.82, 1.0), temp);
	return tint * b * (0.25 + 0.75 * hash13(cell + 5.0));
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 col = space_color;

	// A faint, broad band of extra stars (suggests a galactic plane).
	float band = exp(-pow(dir.y * 0.8 + dir.x * 0.35, 2.0) * 18.0);
	col += vec3(0.010, 0.010, 0.016) * band;

	col += star_layer(dir, 110.0, star_density_fine * (0.6 + band), 0.16) * star_brightness * 0.5;
	col += star_layer(dir, 45.0, star_density_bright, 0.08) * star_brightness * 1.6;

	if (LIGHT0_ENABLED) {
		float cos_a = clamp(dot(dir, LIGHT0_DIRECTION), -1.0, 1.0);
		float ang = degrees(acos(cos_a));
		float r = sun_angular_diameter_deg * 0.5;
		// Hard limb with a sliver of anti-aliasing and slight limb darkening.
		float disc = 1.0 - smoothstep(r * 0.92, r, ang);
		float limb = mix(0.75, 1.0, sqrt(max(0.0, 1.0 - pow(ang / r, 2.0))));
		float corona = exp(-ang / (corona_width_deg * 0.25)) * corona_intensity;
		float halo = exp(-ang / (halo_width_deg * 0.25)) * halo_intensity;
		col += sun_color * (disc * limb * sun_disc_intensity + corona + halo);
	}

	COLOR = col;
}
