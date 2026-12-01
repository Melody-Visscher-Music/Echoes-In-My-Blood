class_name LightForm
extends RefCounted
## Makes a character out of light: first a glowing silhouette that flickers
## into being, then a bright line rising from the feet to the top of the head,
## turning the light into the real thing as it passes.
##
## It works on any character, whatever its materials: each one (standard
## materials, the fur's shell shaders, the toon ones) gets a temporary copy
## with a few lines added to its fragment shader, and the originals go back
## when it's done. Copies are made once per shader and reused.
##
##   var lf := LightForm.new(meeko_root, Color(1, 0.6, 1))
##   lf.set_state(-INF, 0.0)       # all light, not there yet (hidden)
##   ... lf.set_state(y, 1.0) ... # solid below world height y, light above
##   lf.restore()

## Stands in for a plain standard material (colour, texture, roughness,
## metal, emission) while it forms.
const STD_CODE := """shader_type spatial;
render_mode CULL;
uniform vec4 albedo : source_color = vec4(1.0);
uniform bool use_tex = false;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform vec4 emission : source_color = vec4(0.0, 0.0, 0.0, 1.0);
void fragment() {
	vec4 c = albedo;
	if (use_tex) {
		c *= texture(tex, UV);
	}
	ALBEDO = c.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	SPECULAR = specular;
	EMISSION = emission.rgb;
}
"""

## Copies of shader code, by the code they were made from.
static var _patched: Dictionary = {}

var _root: Node3D
var _col: Color
## [GeometryInstance3D, "override" | "overlay" | surface index, original material]
var _saved: Array = []
var _mats: Array[ShaderMaterial] = []
var _t: float = 0.0


func _init(root: Node3D, col: Color) -> void:
	_root = root
	_col = col
	_apply(root)
	set_state(-1.0e6, 0.0)


## `solid_y`: world height below which the character is solid. `light`: how
## much of the light silhouette above that line shows (0 none, 1 all).
func set_state(solid_y: float, light: float, dt: float = 0.0) -> void:
	_t += dt
	for m in _mats:
		m.set_shader_parameter("form_y", solid_y)
		m.set_shader_parameter("form_light", light)
		m.set_shader_parameter("form_t", _t)


func restore() -> void:
	for e: Array in _saved:
		var g: GeometryInstance3D = e[0]
		if not is_instance_valid(g):
			continue
		match e[1]:
			"override":
				g.material_override = e[2]
			"overlay":
				g.material_overlay = e[2]
			_:
				(g as MeshInstance3D).set_surface_override_material(int(e[1]), e[2])
	_saved.clear()
	_mats.clear()


## The lowest and highest world heights of the character's bones, so the line
## can run from the soles to the top of the head in whatever pose it's in
## (mesh bounds don't follow the pose).
static func bone_span(root: Node) -> Vector2:
	var lo: float = INF
	var hi: float = -INF
	for sk: Node in root.find_children("*", "Skeleton3D", true, false):
		var s := sk as Skeleton3D
		for b in s.get_bone_count():
			var y: float = (s.global_transform * s.get_bone_global_pose(b)).origin.y
			lo = minf(lo, y)
			hi = maxf(hi, y)
	if lo == INF:
		var p: float = (root as Node3D).global_position.y
		return Vector2(p, p + 1.5)
	return Vector2(lo, hi)


# ── Material copies ──────────────────────────────────────────────────────────

func _apply(n: Node) -> void:
	var g := n as GeometryInstance3D
	if g != null:
		if g.material_override != null:
			_saved.append([g, "override", g.material_override])
			g.material_override = _copy_chain(g.material_override)
		else:
			var mi := g as MeshInstance3D
			if mi != null and mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					var m: Material = mi.get_active_material(s)
					if m == null:
						continue
					_saved.append([g, s, mi.get_surface_override_material(s)])
					mi.set_surface_override_material(s, _copy_chain(m))
		if g.material_overlay != null:
			_saved.append([g, "overlay", g.material_overlay])
			g.material_overlay = _copy_chain(g.material_overlay)
	for c in n.get_children():
		_apply(c)


## A material and its next_pass chain (the fur's shells), each made formable.
func _copy_chain(m: Material) -> Material:
	var out: Material = _copy_one(m)
	var src: Material = m
	var dst: Material = out
	var guard: int = 0
	while src != null and src.next_pass != null and guard < 64:
		var nx: Material = _copy_one(src.next_pass)
		dst.next_pass = nx
		src = src.next_pass
		dst = nx
		guard += 1
	return out


func _copy_one(m: Material) -> Material:
	var code: String = ""
	var sm := ShaderMaterial.new()
	if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
		var orig := m as ShaderMaterial
		code = orig.shader.code
		sm.shader = _shader_for(code)
		for u: Dictionary in orig.shader.get_shader_uniform_list():
			var nm: String = String(u["name"])
			var v: Variant = orig.get_shader_parameter(nm)
			if v != null:
				sm.set_shader_parameter(nm, v)
	elif m is BaseMaterial3D:
		# A standard material: the same look from a small shader of our own
		# (Godot doesn't hand scripts the shader it generates for these).
		var bm := m as BaseMaterial3D
		var cull: String = ["cull_back", "cull_front", "cull_disabled"][bm.cull_mode]
		var unlit: bool = bm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		sm.shader = _shader_for(STD_CODE.replace("CULL", cull + (", unshaded" if unlit else "")))
		sm.set_shader_parameter("albedo", bm.albedo_color)
		sm.set_shader_parameter("use_tex", bm.albedo_texture != null)
		if bm.albedo_texture != null:
			sm.set_shader_parameter("tex", bm.albedo_texture)
		sm.set_shader_parameter("roughness", bm.roughness)
		sm.set_shader_parameter("metallic", bm.metallic)
		sm.set_shader_parameter("specular", bm.metallic_specular)
		var em: Color = bm.emission * bm.emission_energy_multiplier if bm.emission_enabled else Color.BLACK
		sm.set_shader_parameter("emission", em)
		sm.render_priority = bm.render_priority
	else:
		return m
	sm.set_shader_parameter("form_col", Vector3(_col.r, _col.g, _col.b))
	_mats.append(sm)
	return sm


static func _shader_for(code: String) -> Shader:
	if _patched.has(code):
		return _patched[code]
	var sh := Shader.new()
	sh.code = _patch(code)
	_patched[code] = sh
	return sh


## Adds the forming to a spatial shader's code.
static func _patch(code: String) -> String:
	var unshaded: bool = code.contains("unshaded")
	var head := """
uniform float form_y = -1000000.0;
uniform float form_light = 0.0;
uniform float form_t = 0.0;
uniform vec3 form_col = vec3(1.0, 0.6, 1.0);
float form_hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}
"""
	# After shader_type and render_mode, before anything else.
	var at: int = code.find("shader_type")
	at = code.find(";", at) + 1
	var rm: int = code.find("render_mode")
	if rm >= 0:
		at = maxi(at, code.find(";", rm) + 1)
	code = code.substr(0, at) + "\n" + head + code.substr(at)

	var start := """
	vec3 form_w = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float form_n = form_hash(floor(form_w * 60.0) + floor(form_t * 14.0));
	float form_e = form_w.y - form_y + (form_n - 0.5) * 0.05;
	if (form_e > 0.0 && form_n > form_light) {
		discard;
	}
"""
	var lit_end := """
	if (form_e > 0.0) {
		float form_scan = 0.55 + 0.45 * sin(form_w.y * 70.0 - form_t * 9.0);
		ALBEDO = form_col * 0.12;
		EMISSION = form_col * (0.28 + 0.55 * form_scan * form_scan) * (0.5 + 0.5 * form_light);
	} else {
		float form_b = 1.0 - smoothstep(0.0, 0.07, -form_e);
		ALBEDO = mix(ALBEDO, vec3(1.0), form_b * 0.7);
		EMISSION += mix(form_col, vec3(1.0), 0.5) * form_b * 3.0;
	}
"""
	var unlit_end := """
	if (form_e > 0.0) {
		float form_scan = 0.55 + 0.45 * sin(form_w.y * 70.0 - form_t * 9.0);
		ALBEDO = form_col * (0.5 + 0.6 * form_scan);
	} else {
		float form_b = 1.0 - smoothstep(0.0, 0.07, -form_e);
		ALBEDO = mix(ALBEDO, vec3(2.5), form_b);
	}
"""
	var re := RegEx.new()
	re.compile("void\\s+fragment\\s*\\(\\s*\\)\\s*\\{")
	var m: RegExMatch = re.search(code)
	if m == null:
		return code + "\nvoid fragment() {" + start + (unlit_end if unshaded else lit_end) + "}\n"
	var open: int = m.get_end() - 1
	var close: int = _matching_brace(code, open)
	if close < 0:
		return code
	var body: String = code.substr(open + 1, close - open - 1)
	return code.substr(0, open + 1) + start + body + (unlit_end if unshaded else lit_end) + code.substr(close)


static func _matching_brace(s: String, open: int) -> int:
	var depth: int = 0
	for i in range(open, s.length()):
		var c: String = s[i]
		if c == "{":
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0:
				return i
	return -1
