// The ink line round a toon character: the same mesh drawn again slightly
// inflated, back faces only, flat dark colour ("inverted hull"). Used as the
// next_pass of a toon material.
shader_type spatial;
render_mode unshaded, cull_front, specular_disabled;

uniform vec4 color : source_color = vec4(0.06, 0.05, 0.09, 1.0);
uniform float width = 0.006;

void vertex() {
	VERTEX += NORMAL * width;
}

void fragment() {
	ALBEDO = color.rgb;
}
