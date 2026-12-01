// An anime-style eye, drawn entirely by the shader on a small patch that sits
// on the head: almond shape tilted up at the outer corner, a thick upper lash
// line with a flick, iris with a dark-to-bright gradient, pupil and two
// highlights. Blinks, looks around, widens when surprised, narrows when smug.
//
// The patch's UV runs 0..1 across and up; `outer` says which side the outer
// corner is on (+1 = u=1), so one shader serves both eyes.
shader_type spatial;
render_mode unshaded, cull_back, specular_disabled, depth_draw_opaque;

uniform float outer = 1.0;
uniform float blink : hint_range(0.0, 1.0) = 0.0;
uniform float lid : hint_range(0.0, 1.0) = 0.2;      // resting upper lid (smug)
uniform float wide : hint_range(0.0, 1.0) = 0.0;     // surprised
uniform float happy : hint_range(0.0, 1.0) = 0.0;    // ^ ^ closed-smile eyes
uniform vec2 look = vec2(0.0);                       // -1..1
uniform vec4 iris_dark : source_color = vec4(0.38, 0.0, 0.04, 1.0);
uniform vec4 iris_bright : source_color = vec4(1.0, 0.18, 0.14, 1.0);
uniform vec4 liner : source_color = vec4(0.07, 0.05, 0.1, 1.0);
uniform vec4 sclera : source_color = vec4(0.98, 0.97, 1.0, 1.0);
uniform float mark = 0.0;                            // beauty mark under the eye

float seg(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

void fragment() {
	// UV.y runs top to bottom on the patch: flip so +y is up.
	vec2 p = vec2(UV.x - 0.5, 0.5 - UV.y) * 2.0;
	p.x *= outer;                      // +x is now toward the outer corner
	// Cat-eye tilt: the outer corner sits higher.
	vec2 q = p;
	q.y -= q.x * 0.16;
	float ry = mix(0.6, 0.82, wide);
	vec2 e = q / vec2(0.86, ry);
	float d = length(e);
	// Upper lid line (straight across, lowered by lid / blink).
	float closed = clamp(lid * (1.0 - wide) + blink, 0.0, 1.0);
	float top = 1.0 - 2.05 * closed;
	bool in_eye = d < 1.0 && e.y < top;
	vec3 col = vec3(0.0);
	float a = 0.0;

	if (happy > 0.5) {
		// ^ shaped closed eye.
		float arc = abs(length(vec2(q.x, q.y + 0.5) / vec2(0.85, 0.75)) - 1.0);
		if (arc < 0.09 && q.y > -0.35) { col = liner.rgb; a = 1.0; }
	} else if (in_eye) {
		col = sclera.rgb;
		a = 1.0;
		// Iris: shifts with `look`, gradient dark at the top.
		vec2 ic = vec2(-0.08 * outer * 0.0, -0.02) + look * vec2(0.32, 0.22);
		ic.x *= outer;
		vec2 ip = (q - ic) / vec2(0.42, 0.5) * mix(1.0, 1.25, wide);
		float ir = length(ip);
		if (ir < 1.0) {
			float g = clamp(ip.y * 0.5 + 0.5, 0.0, 1.0);
			col = mix(iris_bright.rgb, iris_dark.rgb, g);
			// A darker ring and the pupil.
			col = mix(col, iris_dark.rgb * 0.6, smoothstep(0.82, 0.98, ir));
			if (length(ip / vec2(0.42, 0.62)) < 1.0) col = vec3(0.05, 0.0, 0.02);
			// Highlights.
			if (length(ip - vec2(-0.32, 0.38)) < 0.22) col = vec3(1.0);
			if (length(ip - vec2(0.38, -0.36)) < 0.1) col = vec3(1.0);
		}
		// The lid casts a soft shadow on the eye's top edge.
		col *= mix(1.0, 0.8, smoothstep(top - 0.28, top, e.y));
	}
	// Lash line: thick along the lid, thin along the bottom, a flick outward.
	float lash = (abs(e.y - top) < 0.13 && d < 1.06) ? 1.0 : 0.0;
	if (d > 0.96 && d < 1.1 && e.y < top + 0.08) {
		lash = max(lash, e.y > -0.2 ? 1.0 : (d < 1.04 ? 0.6 : 0.0));
	}
	float flick = seg(q, vec2(0.78, top * ry * 0.9 + 0.05), vec2(1.02, top * ry * 0.9 + 0.32));
	if (flick < 0.07 && happy < 0.5) lash = 1.0;
	if (lash > 0.5 && happy < 0.5) { col = liner.rgb; a = 1.0; }
	// Beauty mark under the outer corner.
	if (mark > 0.5 && length(p - vec2(0.62, -0.78)) < 0.07) { col = liner.rgb; a = 1.0; }

	if (a < 0.5) discard;
	ALBEDO = col;
}
