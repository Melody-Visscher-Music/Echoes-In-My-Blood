// A cat-like mouth drawn by the shader on a patch on the muzzle: the little
// line down from the nose and the "w" under it. Smirks (one side up), smiles,
// opens while talking, makes a small "o" when surprised, frowns.
shader_type spatial;
render_mode unshaded, cull_back, specular_disabled;

uniform float open : hint_range(0.0, 1.0) = 0.0;     // talking
uniform float smile : hint_range(-1.0, 1.0) = 0.0;   // + up, - frown
uniform float smirk : hint_range(0.0, 1.0) = 0.6;    // one corner up
uniform float oh : hint_range(0.0, 1.0) = 0.0;       // surprised "o"
uniform vec4 ink : source_color = vec4(0.07, 0.05, 0.1, 1.0);
uniform vec4 inside : source_color = vec4(0.35, 0.05, 0.12, 1.0);
uniform vec4 tongue : source_color = vec4(0.95, 0.45, 0.55, 1.0);

float seg(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

void fragment() {
	vec2 p = vec2(UV.x - 0.5, 0.5 - UV.y) * 2.0;
	vec3 col = vec3(0.0);
	float a = 0.0;
	float w = 0.07;
	// Line down from the nose.
	if (seg(p, vec2(0.0, 0.75), vec2(0.0, 0.22)) < w * 0.8) { col = ink.rgb; a = 1.0; }
	if (oh > 0.5) {
		vec2 o = (p - vec2(0.0, -0.18)) / vec2(0.26, 0.34);
		float r = length(o);
		if (r < 1.0) { col = inside.rgb; a = 1.0; }
		if (r > 0.82 && r < 1.12) { col = ink.rgb; a = 1.0; }
	} else {
		// The "w": two arcs meeting under the nose line, each corner lifted by
		// smile, the right one by smirk as well.
		for (int s = -1; s <= 1; s += 2) {
			float fs = float(s);
			float lift = smile * 0.35 + (s > 0 ? smirk * 0.32 : 0.0);
			vec2 c = vec2(fs * 0.3, 0.26 + lift * 0.4);
			vec2 lp = (p - c) / vec2(0.3, 0.26 + lift * 0.15);
			float arc = abs(length(lp) - 1.0);
			bool lower = lp.y < 0.15 - lift * 0.6;
			if (arc < w / 0.26 && lower && abs(p.x) < 0.68) { col = ink.rgb; a = 1.0; }
		}
		// Open (talking): a rounded opening under the "w".
		if (open > 0.02) {
			vec2 m = (p - vec2(0.0, -0.08)) / vec2(0.34, 0.42 * open + 0.02);
			float r = length(m);
			if (r < 1.0 && p.y < 0.2) {
				col = (m.y < -0.35) ? tongue.rgb : inside.rgb;
				a = 1.0;
			}
			if (r > 0.86 && r < 1.12 && p.y < 0.2) { col = ink.rgb; a = 1.0; }
		}
	}
	if (a < 0.5) discard;
	ALBEDO = col;
}
