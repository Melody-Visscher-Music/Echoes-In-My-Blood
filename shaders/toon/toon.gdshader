// Cel shading for the normal world's characters (Anne, later Xevia...): two
// hard light bands and a rim of light on the edge facing the light, so they
// read like the concept art's illustrations rather than like plastic.
//
// Optional patterns drawn on the surface (no textures needed):
//   pattern 1  stripes round a limb      (stockings, arm warmers)
//   pattern 2  fishnet diamonds          (over fur)
//   pattern 3  lace: fine net + scallops (her top)
// use_vcol takes the colour from the mesh's vertex colours (her tail's bands).
shader_type spatial;
render_mode cull_back, specular_disabled;

uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 shade_tint : source_color = vec4(0.62, 0.6, 0.78, 1.0);
uniform float shade_floor : hint_range(0.0, 1.0) = 0.42;
uniform float rim_amount : hint_range(0.0, 2.0) = 0.45;
uniform float gloss : hint_range(0.0, 1.0) = 0.0;
uniform int pattern = 0;
uniform vec4 pattern_col : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float pattern_scale = 10.0;
uniform bool use_vcol = false;
uniform vec4 emission : source_color = vec4(0.0, 0.0, 0.0, 1.0);

varying vec3 v_col;

void vertex() {
	v_col = COLOR.rgb;
}

void fragment() {
	// Vertex colours arrive as sRGB; the albedo uniform is already linear.
	vec3 base = use_vcol ? pow(v_col, vec3(2.2)) : albedo.rgb;
	if (pattern == 1) {
		float s = step(0.5, fract(UV.y * pattern_scale));
		base = mix(base, pattern_col.rgb, s);
	} else if (pattern == 2) {
		vec2 g = UV * vec2(pattern_scale * 1.6, pattern_scale);
		vec2 d = abs(fract(vec2(g.x + g.y, g.x - g.y)) - 0.5);
		float net = smoothstep(0.38, 0.44, max(d.x, d.y));
		base = mix(base, pattern_col.rgb, net);
	} else if (pattern == 3) {
		vec2 g = UV * vec2(pattern_scale * 2.4, pattern_scale * 1.6);
		vec2 d = abs(fract(g) - 0.5);
		float net = smoothstep(0.4, 0.47, max(d.x, d.y));
		float flower = 1.0 - smoothstep(0.12, 0.2, length(fract(g * 0.5) - 0.5));
		base = mix(base, pattern_col.rgb, max(net * 0.7, flower * 0.5));
	}
	ALBEDO = base;
	ROUGHNESS = 1.0;
	EMISSION = emission.rgb;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	// Two hard bands: shadow side keeps shade_floor of the light, tinted cool.
	float lit = smoothstep(0.0, 0.05, ndl);
	vec3 band = mix(shade_tint.rgb * shade_floor, vec3(1.0), lit);
	// Godot's LIGHT_COLOR comes pre-multiplied by PI (a Lambert surface
	// divides it back out), so do the same or everything burns out to white.
	vec3 lc = LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += lc * ATTENUATION * band;
	// Rim: a crisp edge of light round the lit side of the silhouette.
	float fres = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = smoothstep(0.6, 0.64, fres) * smoothstep(-0.1, 0.3, ndl);
	DIFFUSE_LIGHT += lc * ATTENUATION * rim * rim_amount;
	// Optional sharp highlight (leather, boots, nails).
	if (gloss > 0.0) {
		vec3 h = normalize(LIGHT + VIEW);
		float sp = smoothstep(0.93, 0.95, dot(NORMAL, h));
		SPECULAR_LIGHT += lc * ATTENUATION * sp * gloss;
	}
}
