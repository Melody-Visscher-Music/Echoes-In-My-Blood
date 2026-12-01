class_name ToonKit
extends RefCounted

## The toolkit the normal world's characters are built from (Anne first, then
## Xevia and anyone else): cel-shaded materials with an ink outline, and mesh
## generators for the shapes a character is made of.
##
##   ellipsoid()   heads, cheeks, muzzles, joints — real radii, no scaling, so
##                 the outline stays even and the shading stays smooth
##   loft()        a tube swept along a path with a radius profile and an
##                 optionally flattened cross-section: limbs, torso, boots,
##                 hair clumps, ears, fingers, the tail
##   wrap_sheet()  a sheet wrapped round the body between two angles, with a
##                 radius that changes with height: the lab coat, skirts
##   face_patch()  a patch that sits on an ellipsoid's surface, for the drawn
##                 eyes and mouth
##
## Every mesh is generated with normals and UVs (u round the shape, v along
## it), so the toon shader's stripes and nets line up.

const TOON: String = "res://shaders/toon/toon.gdshader"
const OUTLINE: String = "res://shaders/toon/toon_outline.gdshader"
const EYE: String = "res://shaders/toon/toon_eye.gdshader"
const MOUTH: String = "res://shaders/toon/toon_mouth.gdshader"

const INK := Color(0.07, 0.05, 0.1)

static var _shaders: Dictionary = {}


static func shader(path: String) -> Shader:
	if not _shaders.has(path):
		_shaders[path] = load(path) as Shader
	return _shaders[path]


# ── Materials ────────────────────────────────────────────────────────────────

## A cel-shaded material with its ink outline. `outline` is the line width in
## metres (0 for none). Extra shader parameters can be passed in `extra`.
static func toon(col: Color, outline: float = 0.005, extra: Dictionary = {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader(TOON)
	m.set_shader_parameter("albedo", col)
	for k: String in extra:
		m.set_shader_parameter(k, extra[k])
	if outline > 0.0:
		var o := ShaderMaterial.new()
		o.shader = shader(OUTLINE)
		o.set_shader_parameter("width", outline)
		o.set_shader_parameter("color", Color(col.r * 0.25, col.g * 0.22, col.b * 0.3).lerp(INK, 0.6))
		m.next_pass = o
	return m


static func stripes(a: Color, b: Color, count: float, outline: float = 0.005) -> ShaderMaterial:
	return toon(a, outline, {"pattern": 1, "pattern_col": b, "pattern_scale": count})


static func fishnet(skin: Color, net: Color, scale: float, outline: float = 0.005) -> ShaderMaterial:
	return toon(skin, outline, {"pattern": 2, "pattern_col": net, "pattern_scale": scale})


static func lace(base: Color, thread: Color, scale: float, outline: float = 0.005) -> ShaderMaterial:
	return toon(base, outline, {"pattern": 3, "pattern_col": thread, "pattern_scale": scale})


static func eye_material(outer: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader(EYE)
	m.set_shader_parameter("outer", outer)
	return m


static func mouth_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader(MOUTH)
	return m


# ── Nodes ────────────────────────────────────────────────────────────────────

static func add(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3 = Vector3.ZERO,
		rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


static func pivot(parent: Node3D, pos: Vector3 = Vector3.ZERO, rot: Vector3 = Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	n.rotation = rot
	parent.add_child(n)
	return n


# ── Mesh generators ──────────────────────────────────────────────────────────

static func _commit(verts: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		idx: PackedInt32Array, cols: PackedColorArray = PackedColorArray()) -> ArrayMesh:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	if not cols.is_empty():
		arr[Mesh.ARRAY_COLOR] = cols
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## An ellipsoid with real radii (rx, ry, rz).
static func ellipsoid(r: Vector3, rings: int = 14, segs: int = 22) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in rings + 1:
		var lat: float = PI * float(i) / float(rings)   # 0 top .. PI bottom
		for j in segs + 1:
			var lon: float = TAU * float(j) / float(segs)
			var d := Vector3(sin(lat) * sin(lon), cos(lat), sin(lat) * cos(lon))
			var p: Vector3 = d * r
			v.append(p)
			n.append(Vector3(p.x / (r.x * r.x), p.y / (r.y * r.y), p.z / (r.z * r.z)).normalized())
			uv.append(Vector2(float(j) / float(segs), float(i) / float(rings)))
	for i in rings:
		for j in segs:
			var a: int = i * (segs + 1) + j
			var b: int = a + segs + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	return _commit(v, n, uv, idx)


## A head: an ellipsoid whose lower half tapers in toward the chin (`jaw` =
## how narrow the chin gets, 0..1) and pushes forward a little (`chin_fwd`),
## for the heart-shaped faces of cats and foxes rather than a round ball.
## Normals come from the shape itself (finite differences), so the shading
## and outline follow the taper.
static func head(r: Vector3, jaw: float = 0.35, chin_fwd: float = 0.15, rings: int = 18, segs: int = 26) -> ArrayMesh:
	var pos := func(lat: float, lon: float) -> Vector3:
		var d := Vector3(sin(lat) * sin(lon), cos(lat), sin(lat) * cos(lon))
		var p: Vector3 = d * r
		if d.y < 0.0:
			var k: float = -d.y            # 0 at the equator, 1 at the chin
			var t: float = k * k * (3.0 - 2.0 * k)
			p.x *= 1.0 - jaw * t
			p.z *= 1.0 - jaw * 0.5 * t
			p.z += r.z * chin_fwd * t * maxf(0.0, d.z)
		return p
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in rings + 1:
		var lat: float = PI * float(i) / float(rings)
		for j in segs + 1:
			var lon: float = TAU * float(j) / float(segs)
			var p: Vector3 = pos.call(lat, lon)
			var e: float = 0.002
			var pa: Vector3 = pos.call(clampf(lat + e, 0.0001, PI - 0.0001), lon) - pos.call(clampf(lat - e, 0.0001, PI - 0.0001), lon)
			var pb: Vector3 = pos.call(clampf(lat, 0.0001, PI - 0.0001), lon + e) - pos.call(clampf(lat, 0.0001, PI - 0.0001), lon - e)
			var nn: Vector3 = pa.cross(pb).normalized()
			if nn.dot(p) < 0.0:
				nn = -nn
			if nn.length_squared() < 0.5:
				nn = p.normalized()
			v.append(p)
			n.append(nn)
			uv.append(Vector2(float(j) / float(segs), float(i) / float(rings)))
	for i in rings:
		for j in segs:
			var a: int = i * (segs + 1) + j
			var b: int = a + segs + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	return _commit(v, n, uv, idx)


## A tube swept along `path` with a radius per point. `aspect` flattens the
## cross-section (1 = round, 0.4 = a flat ribbon-ish clump) along the axis
## closest to `flat_hint`. Ends are capped (rounded a little) unless `caps`
## is false. Optional colour per path point (for banded tails).
static func loft(path: PackedVector3Array, radii: PackedFloat32Array, segs: int = 16,
		aspect: float = 1.0, flat_hint: Vector3 = Vector3.FORWARD, caps: bool = true,
		colors: PackedColorArray = PackedColorArray()) -> ArrayMesh:
	var count: int = path.size()
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var cols := PackedColorArray()
	var tans := PackedVector3Array()
	for i in count:
		var a: Vector3 = path[maxi(i - 1, 0)]
		var b: Vector3 = path[mini(i + 1, count - 1)]
		var t: Vector3 = (b - a)
		tans.append(t.normalized() if t.length_squared() > 1e-10 else Vector3.UP)
	# Frame: `side` is the flattened axis; transported along the path.
	var side: Vector3 = flat_hint - tans[0] * flat_hint.dot(tans[0])
	if side.length_squared() < 1e-6:
		side = tans[0].cross(Vector3.RIGHT)
		if side.length_squared() < 1e-6:
			side = tans[0].cross(Vector3.FORWARD)
	side = side.normalized()
	# Total length, for v.
	var total: float = 0.0
	var lens := PackedFloat32Array([0.0])
	for i in range(1, count):
		total += path[i].distance_to(path[i - 1])
		lens.append(total)
	for i in count:
		var tan: Vector3 = tans[i]
		if i > 0:
			var axis: Vector3 = tans[i - 1].cross(tan)
			var s: float = axis.length()
			if s > 1e-5:
				side = side.rotated(axis / s, asin(clampf(s, -1.0, 1.0)))
			side = (side - tan * side.dot(tan)).normalized()
		var other: Vector3 = tan.cross(side).normalized()
		var r: float = radii[i]
		for k in segs + 1:
			var ang: float = TAU * float(k) / float(segs)
			var cx: float = cos(ang)
			var cy: float = sin(ang)
			var dirv: Vector3 = side * cx * aspect + other * cy
			v.append(path[i] + dirv * r)
			n.append((side * cx / maxf(aspect, 0.05) + other * cy).normalized())
			uv.append(Vector2(float(k) / float(segs), lens[i] / maxf(total, 1e-5)))
			if not colors.is_empty():
				cols.append(colors[i])
	for i in count - 1:
		for k in segs:
			var a: int = i * (segs + 1) + k
			var b: int = a + segs + 1
			idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	if caps:
		for end in 2:
			var ri: int = 0 if end == 0 else count - 1
			if radii[ri] < 1e-4:
				continue
			var c: Vector3 = path[ri] + tans[ri] * radii[ri] * 0.35 * (-1.0 if end == 0 else 1.0)
			var ci: int = v.size()
			v.append(c)
			n.append(tans[ri] * (-1.0 if end == 0 else 1.0))
			uv.append(Vector2(0.5, 0.0 if end == 0 else 1.0))
			if not colors.is_empty():
				cols.append(colors[ri])
			var base: int = ri * (segs + 1)
			for k in segs:
				if end == 0:
					idx.append_array([ci, base + k + 1, base + k])
				else:
					idx.append_array([ci, base + k, base + k + 1])
	return _commit(v, n, uv, idx, cols)


## A straight vertical loft: y from y0 (bottom) to y1 (top), radius given by
## `prof` (an Array of [y, radius] pairs, sorted by y). Handy for legs, torso.
static func column(prof: Array, segs: int = 18, aspect: float = 1.0) -> ArrayMesh:
	var path := PackedVector3Array()
	var radii := PackedFloat32Array()
	for e: Array in prof:
		path.append(Vector3(0, float(e[0]), 0))
		radii.append(float(e[1]))
	return loft(path, radii, segs, aspect, Vector3.RIGHT)


## A curved path: quadratic Bezier from a through c (control) to b.
static func bezier(a: Vector3, c: Vector3, b: Vector3, steps: int = 10) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		out.append(a.lerp(c, t).lerp(c.lerp(b, t), t))
	return out


## Radius profile tapering from r0 to r1 with a little swell (for clumps).
static func taper(steps: int, r0: float, r1: float, swell: float = 0.15) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		out.append(lerpf(r0, r1, t) * (1.0 + swell * sin(t * PI)))
	return out


## A sheet wrapped round the Y axis between angles a0 and a1 (radians, 0 = +Z
## front, increasing toward +X), from y0 up to y1, with the radius and the
## angles allowed to vary with height (Callables y -> float). Two layers (outer
## faces out, inner faces in) so it can be seen from both sides; the outline
## material should only go on the outer one, so they come back separately:
## [outer_mesh, inner_mesh].
static func wrap_sheet(y0: float, y1: float, radius: Callable, a0: Callable, a1: Callable,
		rows: int = 12, cols: int = 20, thick: float = 0.008) -> Array:
	var meshes: Array = []
	for layer in 2:
		var v := PackedVector3Array()
		var n := PackedVector3Array()
		var uv := PackedVector2Array()
		var idx := PackedInt32Array()
		for i in rows + 1:
			var y: float = lerpf(y0, y1, float(i) / float(rows))
			var r: float = float(radius.call(y)) - (thick if layer == 1 else 0.0)
			var aa: float = float(a0.call(y))
			var ab: float = float(a1.call(y))
			for j in cols + 1:
				var ang: float = lerpf(aa, ab, float(j) / float(cols))
				var d := Vector3(sin(ang), 0, cos(ang))
				v.append(d * r + Vector3(0, y, 0))
				# Normal: outward, tilted by how fast the radius changes (flare).
				var dr: float = (float(radius.call(y + 0.01)) - float(radius.call(y - 0.01))) / 0.02
				var nn: Vector3 = (d - Vector3(0, dr, 0)).normalized()
				n.append(nn if layer == 0 else -nn)
				uv.append(Vector2(float(j) / float(cols), float(i) / float(rows)))
		for i in rows:
			for j in cols:
				var a: int = i * (cols + 1) + j
				var b: int = a + cols + 1
				if layer == 0:
					idx.append_array([a, b, a + 1, a + 1, b, b + 1])
				else:
					idx.append_array([a, a + 1, b, a + 1, b + 1, b])
		meshes.append(_commit(v, n, uv, idx))
	return meshes


## A patch on the surface of an ellipsoid with radii r (centred at its origin),
## around the direction given by longitude `lon` (0 = +Z, positive toward +X)
## and latitude `lat` (0 = equator, positive up), spanning +-hw by +-hh
## radians, lifted `lift` off the surface. UV: u increases toward -X (the
## character's right, the viewer's left from the front) and v runs top (0) to
## bottom (1); the eye and mouth shaders flip v so +y is up. For an eye on the
## +X side the outer corner is at u = 0, so pass outer = -1 (and +1 for -X).
static func face_patch(r: Vector3, lon: float, lat: float, hw: float, hh: float,
		lift: float = 0.0015, res: int = 10) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in res + 1:
		var la: float = lat + hh - 2.0 * hh * float(i) / float(res)   # top row first
		for j in res + 1:
			var lo: float = lon + hw - 2.0 * hw * float(j) / float(res)  # +X side first
			var d := Vector3(cos(la) * sin(lo), sin(la), cos(la) * cos(lo))
			var p: Vector3 = d * r
			var nn: Vector3 = Vector3(p.x / (r.x * r.x), p.y / (r.y * r.y), p.z / (r.z * r.z)).normalized()
			v.append(p + nn * lift)
			n.append(nn)
			uv.append(Vector2(float(j) / float(res), float(i) / float(res)))
	for i in res:
		for j in res:
			var a: int = i * (res + 1) + j
			var b: int = a + res + 1
			idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	return _commit(v, n, uv, idx)
