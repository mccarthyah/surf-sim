shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded;

// ---------------------------------------------------------------------------
// 3D ocean surface: directional Gerstner spectrum (deep-water dispersion),
// finite-depth phase warp + shoaling, depth-limited breaking foam and
// whitewash. The formulas mirror WaveSpectrum3D / TerrainProfile in
// GDScript so gameplay physics samples the same surface that is drawn.
// The ocean mesh sits at the origin, so local coords == world coords.
// ---------------------------------------------------------------------------

uniform vec4 u_waves[24]; // xz=direction, z=wavenumber k, w=amplitude
uniform vec4 u_wave_misc[24]; // x=omega, y=phase, z=Gerstner Q
uniform int u_wave_count = 20;
uniform float u_time = 0.0;

uniform float u_hs = 1.9;
uniform float u_peak_k = 0.06;
uniform float u_peak_omega = 0.74;
uniform float u_gamma = 0.78;
uniform float u_stokes_base = 0.13;
uniform float u_foam_intensity = 0.65;
uniform vec4 u_group = vec4(0.0, 0.027, 0.33, 0.0); // xy=kvec, z=omega, w=phase
uniform float u_group_strength = 0.3;

// Bathymetry (mirrors TerrainProfile.physics_depth_at)
uniform float u_tide = 0.1;
uniform float u_beach_slope = 0.5;
uniform float u_deep_depth = 18.0;
uniform float u_bar_position = 78.0;
uniform float u_bar_height = 1.3;
uniform float u_break_intensity = 0.65;
uniform vec3 u_seed_phases = vec3(0.0, 1.7, 0.4);
uniform float u_break_depth = 3.0;
uniform float u_wind_chop = 0.3;

// Appearance
uniform vec3 u_sun_dir = vec3(0.0, 0.8, -0.4);
uniform vec3 u_sun_color = vec3(1.0, 0.95, 0.8);
uniform vec3 u_sky_color = vec3(0.55, 0.8, 0.92);
uniform vec3 u_deep_color = vec3(0.02, 0.3, 0.45);
uniform vec3 u_shallow_color = vec3(0.25, 0.75, 0.68);

varying vec3 v_world_pos;
varying vec3 v_normal;
varying float v_depth;
varying float v_height_norm;
varying float v_break_index;
varying float v_jac;


float shore_z_at(float x) {
	return u_tide * 14.0
		+ 16.0 * sin(x * 0.006 + u_seed_phases.x)
		+ 10.0 * sin(x * 0.017 + u_seed_phases.y)
		- 20.0 * smoothstep(140.0, 260.0, abs(x));
}


float physics_depth_at(vec2 xz) {
	float shore = shore_z_at(xz.x);
	float u = shore - xz.y;
	if (u <= 0.0) {
		return 0.0;
	}
	float slope_rate = mix(0.030, 0.105, u_beach_slope);
	float depth = mix(slope_rate * u, u_deep_depth, smoothstep(80.0, 240.0, u));
	float bar_pos = u_bar_position + 22.0 * sin(xz.x * 0.011 + u_seed_phases.z) + 10.0 * sin(xz.x * 0.031 + u_seed_phases.x);
	float bar_factor = 0.75 + 0.25 * sin(xz.x * 0.009 + 1.3 + u_seed_phases.y);
	float d_bar = u - bar_pos;
	depth -= u_bar_height * bar_factor * exp(-(d_bar * d_bar) / (2.0 * 22.0 * 22.0));
	float rip_x = 130.0 * sin(u_seed_phases.z * 1.7);
	float rip_depth = 1.1 * (0.4 + 0.6 * u_break_intensity);
	vec2 dd = vec2(xz.x - rip_x, u - 55.0);
	depth += rip_depth * exp(-(dd.x * dd.x) / (2.0 * 18.0 * 18.0)) * exp(-(dd.y * dd.y) / (2.0 * 28.0 * 28.0));
	depth = max(depth, u * 0.004);
	return max(depth, 0.0);
}


float shoal_factor(float depth) {
	if (depth <= 0.05) {
		return 1.0;
	}
	float h = max(depth, 0.35);
	float k = u_peak_k;
	for (int i = 0; i < 3; i++) {
		float th = max(tanh(k * h), 0.01);
		k = u_peak_omega * u_peak_omega / (9.81 * th);
	}
	float c = u_peak_omega / max(k, 0.000001);
	float x = 2.0 * k * h;
	float cg = x > 20.0 ? 0.5 * c : 0.5 * c * (1.0 + x / sinh(x));
	float cg_deep = 0.5 * u_peak_omega / max(u_peak_k, 0.000001);
	return clamp(sqrt(cg_deep / max(cg, 0.000001)), 0.45, 2.4);
}


float warp_integrand(float u, float x) {
	float shore = shore_z_at(x);
	float depth = physics_depth_at(vec2(x, shore - u));
	return sqrt(tanh(u_peak_k * max(depth, 0.02)));
}


float warp_offshore(float u, float x) {
	if (u <= 0.0) {
		return 0.0;
	}
	float sum = 0.0;
	float prev_u = 0.0;
	float prev_f = warp_integrand(0.0, x);
	for (int i = 1; i <= 10; i++) {
		float uu = u * float(i) / 10.0;
		float f = warp_integrand(uu, x);
		sum += (prev_f + f) * 0.5 * (uu - prev_u);
		prev_u = uu;
		prev_f = f;
	}
	return sum;
}


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}


float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * vnoise(p);
		p *= 2.03;
		amp *= 0.5;
	}
	return v;
}


void vertex() {
	vec2 xz = VERTEX.xz;
	float shore = shore_z_at(xz.x);
	float u = shore - xz.y;
	float depth = physics_depth_at(xz);
	float shoal = shoal_factor(depth);

	float warp_u = u > 0.0 ? warp_offshore(u, xz.x) : 0.0;
	vec2 wpos = vec2(xz.x, shore - warp_u);

	float gphase = dot(u_group.xy, wpos) - u_group.z * u_time + u_group.w;
	float genv1 = 0.5 + 0.5 * cos(gphase);
	float genv = clamp(1.0 + u_group_strength * (genv1 * genv1 - 0.38), 0.5, 1.7);

	float hs_loc = max(u_hs * shoal * genv, 0.01);
	float limit_ratio = u_gamma * max(depth, 0.3) / hs_loc;
	float sat = 1.0 - smoothstep(0.65, 1.25, limit_ratio);
	float limit_scale = mix(1.0, clamp(limit_ratio, 0.35, 1.0), sat * 0.85);

	float h_sum = 0.0;
	vec2 horiz = vec2(0.0);
	float ddx = 0.0;
	float ddzw = 0.0;
	float jac = 0.0;
	for (int i = 0; i < 24; i++) {
		if (i >= u_wave_count) {
			break;
		}
		vec2 dir = u_waves[i].xy;
		float k = u_waves[i].z;
		float amp = u_waves[i].w;
		float phase = k * dot(dir, wpos) - u_wave_misc[i].x * u_time + u_wave_misc[i].y;
		float s = sin(phase);
		float c = cos(phase);
		h_sum += amp * s;
		horiz += u_wave_misc[i].z * amp * c * dir;
		float ka = k * amp;
		ddx += ka * dir.x * c;
		ddzw += ka * dir.y * c;
		jac += u_wave_misc[i].z * ka * c;
	}

	float total_scale = shoal * limit_scale * genv;
	float hgt = h_sum * total_scale;
	float shallow_t = 1.0 - smoothstep(2.0, 14.0, depth);
	float stokes = u_stokes_base * (0.35 + 0.65 * shallow_t);
	hgt += stokes * hgt * abs(hgt) / max(hs_loc, 0.05);

	horiz *= total_scale * (1.0 - 0.65 * sat);
	float warp_deriv = u > 0.0 ? sqrt(tanh(u_peak_k * max(depth, 0.02))) : 1.0;
	vec3 nrm = normalize(vec3(-ddx * total_scale, 1.0, -ddzw * total_scale * warp_deriv));

	VERTEX.y += hgt;
	VERTEX.xz += horiz;
	NORMAL = nrm;

	v_world_pos = VERTEX;
	v_normal = nrm;
	v_depth = depth;
	v_height_norm = clamp(hgt / hs_loc * 0.5 + 0.5, 0.0, 1.0);
	v_break_index = depth > 0.05 ? hs_loc / (u_gamma * max(depth, 0.35)) : 0.0;
	v_jac = clamp(jac, -1.0, 1.0);
}


void fragment() {
	vec3 wp = v_world_pos;

	// Procedural detail normal from scrolling noise gradients.
	vec2 fp = wp.xz * 0.5 + vec2(0.0, -u_time * 0.8);
	float n0 = fbm(fp);
	float nx = fbm(fp + vec2(0.08, 0.0));
	float nz = fbm(fp + vec2(0.0, 0.08));
	vec3 nrm = normalize(v_normal + vec3(nx - n0, 0.0, nz - n0) * (0.55 + 0.9 * u_wind_chop));

	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - wp);
	vec3 deep = mix(u_shallow_color, u_deep_color, smoothstep(0.3, 9.0, v_depth));
	float fres = pow(1.0 - max(dot(nrm, view_dir), 0.0), 3.0);
	vec3 col = mix(deep, u_sky_color, 0.04 + 0.26 * fres);

	float diff = max(dot(nrm, u_sun_dir), 0.0);
	col += u_sun_color * diff * 0.24;

	// Sculpt wave faces: seaward-facing slopes sit darker, crests lighter.
	float face_shade = clamp(0.72 + nrm.z * 1.7 + (v_height_norm - 0.5) * 0.5, 0.42, 1.32);
	col *= face_shade;

	vec3 hv = normalize(u_sun_dir + view_dir);
	float ndh = max(dot(nrm, hv), 0.0);
	float spec = pow(ndh, 220.0) * 1.2 + pow(ndh, 36.0) * 0.08;
	col += u_sun_color * spec;

	// Sun glowing through the wave face (camera looking toward the sun).
	float through = pow(max(dot(-view_dir, u_sun_dir), 0.0), 3.0) * v_height_norm;
	col += u_sun_color * through * 0.25;

	// Foam: crest streaks + depth-limited breaking + whitewash + shoreline.
	float foam_noise = fbm(vec2(wp.x * 0.16, (wp.z - u_time * 2.0) * 0.16));
	float foam_noise2 = fbm(vec2(wp.x * 0.05 + 7.3, (wp.z - u_time * 2.8) * 0.22));
	float crest_foam = smoothstep(0.86, 0.98, v_height_norm) * smoothstep(0.25, 0.6, v_jac) * u_foam_intensity * 0.55;
	float break_foam = smoothstep(0.85, 1.12, v_break_index) * (0.30 + 0.70 * foam_noise) * u_foam_intensity;
	float whitewash = (1.0 - smoothstep(u_break_depth * 0.45, u_break_depth * 0.95, v_depth))
		* smoothstep(0.52, 0.80, foam_noise2) * u_foam_intensity;
	float shore_foam = (1.0 - smoothstep(0.05, 0.45, v_depth)) * smoothstep(0.45, 0.8, foam_noise2);
	float foam = clamp(crest_foam + break_foam + whitewash * 0.9 + shore_foam * 0.7, 0.0, 1.0);
	foam = smoothstep(0.34, 0.66, foam + (foam_noise - 0.5) * 0.30);
	vec3 foam_col = mix(vec3(0.92, 0.98, 1.0), u_sun_color, 0.12) * (0.75 + 0.25 * diff);
	col = mix(col, foam_col, foam);

	float alpha = mix(0.60, 0.97, smoothstep(0.0, 5.0, v_depth));
	alpha = max(alpha, foam * 0.96);

	ALBEDO = col;
	ALPHA = alpha;
}
