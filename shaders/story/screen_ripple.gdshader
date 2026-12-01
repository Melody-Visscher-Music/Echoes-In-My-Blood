// A shockwave rippling out across the screen from a point: the picture bends
// in a ring that travels outward, splitting slightly into red/green/blue at the
// crest, with a faint bright edge. Driven by Cutscene._gather at Meeko's birth.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform vec2 center = vec2(0.5, 0.5);
uniform float radius = 0.0;
uniform float strength = 0.0;
uniform float aspect = 1.6;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = uv - center;
	d.x *= aspect;
	float dist = length(d);
	float ring = exp(-pow((dist - radius) * 14.0, 2.0));
	vec2 dir = d / max(dist, 1e-4);
	vec2 off = dir * ring * strength;
	off.x /= aspect;
	vec3 c;
	c.r = texture(screen_tex, uv - off * 1.25).r;
	c.g = texture(screen_tex, uv - off).g;
	c.b = texture(screen_tex, uv - off * 0.75).b;
	COLOR = vec4(c + vec3(1.0, 0.85, 1.0) * ring * strength * 1.5, 1.0);
}
