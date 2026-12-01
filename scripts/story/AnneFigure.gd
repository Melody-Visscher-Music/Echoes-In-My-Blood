class_name AnneFigure
extends Node3D

## Anne, built in code from the toon toolkit (ToonKit.gd) to match her concept
## art, until or unless a hand-made model replaces her (assets/Anne.glb is
## picked up automatically when it exists).
##
## The normal world's look: cel shading with ink outlines, like the art's
## illustration style — where Meeko, born from the rift, is soft fur and glow.
##
## Grey fur, white cheeks and muzzle, pointed black ears with pale insides,
## red eyes drawn by a shader (smug half-lidded, they blink, look, widen); a
## messy purple bob in clumps with a hot-pink streak in the swept fringe; a
## white lab coat worn open, sleeves pushed up, ID badge on a lanyard; black
## lace top, bare midriff, black shorts with a frill and a belt; fishnets with
## a garter ring at the top of purple-and-black striped stockings; striped arm
## warmers, grey gloves with purple claw-tips; black platform boots; a big
## bushy grey tail with a dark band and a pale tip.
##
## Jointed like a puppet (hips, knees, shoulders, elbows, neck, ears, five tail
## pieces). Faces +Z, feet on y = 0, about 1.72 m to the ear tips.

const HEIGHT: float = 1.8
## Hip height: legs are a little long (she's tall and slim).
const HIP_Y: float = 0.93
## How much longer the thighs, shins and torso are than their shapes are
## built (stretched in their own holders, which never rotate, so the joints
## stay clean).
const THIGH_S: float = 1.1
const SHIN_S: float = 1.08
const TORSO_S: float = 1.06

const FUR := Color(0.5, 0.5, 0.55)
const FUR_DARK := Color(0.15, 0.15, 0.18)
const FUR_LIGHT := Color(0.9, 0.9, 0.92)
const WHITE := Color(0.96, 0.96, 0.97)
const COAT := Color(0.95, 0.96, 0.98)
const COAT_IN := Color(0.82, 0.83, 0.88)
const BLACK := Color(0.08, 0.07, 0.1)
const LEATHER := Color(0.06, 0.06, 0.08)
const HAIR := Color(0.55, 0.25, 0.82)
const HAIR_DARK := Color(0.4, 0.16, 0.64)
const HAIR_PINK := Color(1.0, 0.28, 0.62)
const PURPLE := Color(0.5, 0.24, 0.68)
const GLOVE := Color(0.36, 0.36, 0.41)
const SILVER := Color(0.78, 0.78, 0.84)
const RED := Color(0.75, 0.05, 0.12)

# ── Set by the cutscene ──────────────────────────────────────────────────────
## Metres per second she is walking at (0 = standing). Negative = backing up.
var walk_speed: float = 0.0
## True while her speech bubble types.
var talking: bool = false
## How she feels (her face): smug (her default), neutral, happy, surprised,
## curious, annoyed, sad, scared.
var mood: String = "smug"
## What she's holding: "scanner" (her field reader), "flask" (the glowing one
## she keeps at her lab) or "" for nothing.
var prop: String = "":
	set(v):
		prop = v
		if _scanner != null:
			_scanner.visible = v == "scanner"
		if _flask != null:
			_flask.visible = v == "flask"

var _scanner: Node3D = null
var _flask: Node3D = null
var _screen_mat: ShaderMaterial = null
var _flask_mat: ShaderMaterial = null
var _spike: float = 0.0
var _hold_k: float = 0.0


## The reader's reading spiking: the screen flashes hard for a moment.
func spike() -> void:
	_spike = 1.0


## A pose or gesture ("" = just standing). Holds stay until the next one; the
## one-shots (wave, point, shrug, whoa, facepalm) play once and drop back.
##   hip      hand on her hip (her pose in the concept art)
##   crossed  arms folded
##   think    hand at her chin, the other arm across under it
##   point    pointing ahead
##   wave     a small, cool wave
##   shrug    palms up
##   whoa     both hands up, startled
##   facepalm hand to her face
func do(what: String) -> void:
	if what in ["idle", "stand", "relax", "none"]:
		what = ""
	pose = what
	_pose_t = 0.0
	if POSE_LEN.has(what):
		_pose_until = POSE_LEN[what]
	else:
		_pose_until = -1.0


var pose: String = ""
var _pose_t: float = 0.0
var _pose_until: float = -1.0
var _pose_k: float = 0.0
var _pose_last: String = ""
const POSE_LEN: Dictionary = {"wave": 1.6, "shrug": 1.3, "point": 1.8, "whoa": 1.4, "facepalm": 1.8}
## The face a gesture brings with it while it plays.
const POSE_FACE: Dictionary = {"whoa": "surprised", "facepalm": "annoyed", "wave": "happy",
	"think": "curious", "shrug": "neutral"}


## Shoulder / elbow targets for a pose: [sh_r, el_r, sh_l, el_l].
## Shoulder X negative = arm forward/up; Z swings the arm out to the side
## (negative for her right, positive for her left). Elbow X negative bends the
## forearm forward; elbow Z turns it in across her body (with the arm raised
## that sideways axis flips: see the wave).
func _pose_arms(p: String, t: float) -> Array:
	match p:
		"hip":
			return [Vector3(0.2, 0, -0.62), Vector3(-0.45, 0, 2.35), Vector3(0.05, 0, 0.12), Vector3(-0.25, 0, 0)]
		"crossed":
			return [Vector3(-0.55, 0, 0.18), Vector3(-0.35, 0, 1.95), Vector3(-0.5, 0, -0.18), Vector3(-0.35, 0, -1.85)]
		"think":
			return [Vector3(-0.75, 0, 0.12), Vector3(-2.2, 0, 0.35), Vector3(-0.4, 0, -0.15), Vector3(-0.3, 0, -1.7)]
		"point":
			return [Vector3(-1.45, 0, -0.08), Vector3(-0.05, 0, 0), Vector3(0.05, 0, 0.12), Vector3(-0.25, 0, 0)]
		"wave":
			var f: float = sin(t * 9.0)
			return [Vector3(-0.25, 0, -1.4), Vector3(-0.15, 0, -1.35 + f * 0.35), Vector3(0.05, 0, 0.12), Vector3(-0.25, 0, 0)]
		"shrug":
			return [Vector3(-0.15, 0, -0.42), Vector3(-1.35, 0, -0.3), Vector3(-0.15, 0, 0.42), Vector3(-1.35, 0, 0.3)]
		"whoa":
			return [Vector3(-1.15, 0, -0.25), Vector3(-1.1, 0, 0.1), Vector3(-1.15, 0, 0.25), Vector3(-1.1, 0, -0.1)]
		"facepalm":
			return [Vector3(-0.95, 0, 0.25), Vector3(-2.35, 0, 0.5), Vector3(0.05, 0, 0.12), Vector3(-0.25, 0, 0)]
	return []


## Face settings per mood: lid, wide, happy-eyes, smile, smirk, oh.
const FACES: Dictionary = {
	"smug":      [0.3, 0.0, 0.0, 0.1, 0.65, 0.0],
	"neutral":   [0.18, 0.0, 0.0, 0.0, 0.15, 0.0],
	"happy":     [0.12, 0.0, 0.0, 0.75, 0.25, 0.0],
	"surprised": [0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
	"curious":   [0.06, 0.35, 0.0, 0.05, 0.35, 0.0],
	"annoyed":   [0.5, 0.0, 0.0, -0.45, 0.0, 0.0],
	"sad":       [0.38, 0.0, 0.0, -0.6, 0.0, 0.0],
	"scared":    [0.0, 0.8, 0.0, -0.3, 0.0, 0.0],
	"laugh":     [0.0, 0.0, 1.0, 0.9, 0.2, 0.0],
}

var _look_on: bool = false
var _look_at: Vector3 = Vector3.ZERO

var _hips: Node3D
var _spine: Node3D
var _neck: Node3D
var _head: Node3D
var _hip_l: Node3D
var _hip_r: Node3D
var _knee_l: Node3D
var _knee_r: Node3D
var _sh_l: Node3D
var _sh_r: Node3D
var _el_l: Node3D
var _el_r: Node3D
var _tail: Array[Node3D] = []
var _coat_l: Node3D
var _coat_r: Node3D
var _ear_l: Node3D
var _ear_r: Node3D
var _eye_l: ShaderMaterial
var _eye_r: ShaderMaterial
var _mouth: ShaderMaterial

var _t: float = 0.0
var _phase: float = 0.0
var _walk_k: float = 0.0
var _yaw: float = 0.0
var _pitch: float = 0.0
var _rng := RandomNumberGenerator.new()
var _twitch: float = 0.0
var _twitch_wait: float = 2.0
var _twitch_side: int = 0
var _blink: float = 0.0
var _blink_wait: float = 2.0
var _face: PackedFloat32Array = PackedFloat32Array([0.3, 0.0, 0.0, 0.1, 0.65, 0.0])


func look_at_point(p: Vector3) -> void:
	_look_on = true
	_look_at = p


func look_forward() -> void:
	_look_on = false


# ═════════════════════════════════════════════════════════════════════════════
# Building
# ═════════════════════════════════════════════════════════════════════════════

func _ready() -> void:
	_rng.randomize()
	_build()


static func _t_(c: Color, outline: float = 0.005, extra: Dictionary = {}) -> ShaderMaterial:
	return ToonKit.toon(c, outline, extra)


func _build() -> void:
	var K := ToonKit
	var fur: ShaderMaterial = _t_(FUR)
	var fur_dark: ShaderMaterial = _t_(FUR_DARK)
	var fur_light: ShaderMaterial = _t_(FUR_LIGHT, 0.004)
	var white: ShaderMaterial = _t_(WHITE)
	var coat: ShaderMaterial = _t_(COAT, 0.006)
	var coat_in: ShaderMaterial = _t_(COAT_IN, 0.0)
	var black: ShaderMaterial = _t_(BLACK)
	var leather: ShaderMaterial = _t_(LEATHER, 0.005, {"gloss": 0.6})
	var sole: ShaderMaterial = _t_(Color(0.03, 0.03, 0.04), 0.005)
	var silver: ShaderMaterial = _t_(SILVER, 0.003, {"gloss": 1.0})
	var purple: ShaderMaterial = _t_(PURPLE, 0.004)
	var glove: ShaderMaterial = _t_(GLOVE, 0.004)
	var nail: ShaderMaterial = _t_(PURPLE, 0.0, {"gloss": 0.8})
	var red: ShaderMaterial = _t_(RED, 0.003, {"gloss": 1.0})
	var stock_thigh: ShaderMaterial = K.stripes(PURPLE, BLACK, 6.0)
	var stock_shin: ShaderMaterial = K.stripes(PURPLE, BLACK, 3.0)
	var warmer: ShaderMaterial = K.stripes(PURPLE, BLACK, 5.0, 0.004)
	var net: ShaderMaterial = K.fishnet(FUR, BLACK, 7.0)
	var lace: ShaderMaterial = K.lace(Color(0.1, 0.08, 0.13), Color(0.3, 0.24, 0.36), 26.0)

	_hips = K.pivot(self, Vector3(0, HIP_Y, 0))

	# ── Legs ─────────────────────────────────────────────────────────────────
	for side: float in [-1.0, 1.0]:
		var hip: Node3D = K.pivot(_hips, Vector3(side * 0.095, 0.0, 0.0))
		var thigh: Node3D = K.pivot(hip)
		thigh.scale = Vector3(1, THIGH_S, 1)
		# Striped stocking up the thigh, fishnet above it, the garter ring.
		K.add(thigh, K.column([[-0.41, 0.051], [-0.3, 0.06], [-0.18, 0.07], [-0.12, 0.073]]), stock_thigh)
		K.add(thigh, K.column([[-0.125, 0.0735], [-0.02, 0.079], [0.03, 0.08]]), net)
		var ring := TorusMesh.new()
		ring.inner_radius = 0.071
		ring.outer_radius = 0.083
		ring.rings = 24
		K.add(thigh, ring, leather, Vector3(0, -0.09, 0))
		K.add(thigh, K.ellipsoid(Vector3(0.012, 0.012, 0.004)), silver, Vector3(side * 0.02, -0.09, 0.084))
		# Garter strap up the front of the thigh to the shorts.
		var strap := BoxMesh.new()
		strap.size = Vector3(0.014, 0.1, 0.008)
		K.add(thigh, strap, leather, Vector3(side * 0.01, -0.04, 0.08))
		var knee: Node3D = K.pivot(hip, Vector3(0, -0.4 * THIGH_S, 0))
		var shin: Node3D = K.pivot(knee)
		shin.scale = Vector3(1, SHIN_S, 1)
		K.add(shin, K.ellipsoid(Vector3(0.053, 0.05, 0.053)), stock_shin, Vector3(0, 0.0, 0))
		K.add(shin, K.column([[-0.08, 0.05], [0.0, 0.053]]), stock_shin)
		# Boot: shaft to just under the knee, rolled top, chunky toe, platform.
		K.add(shin, K.column([[-0.425, 0.057], [-0.38, 0.06], [-0.28, 0.055], [-0.16, 0.06], [-0.07, 0.066]], 18), leather)
		var cuff := TorusMesh.new()
		cuff.inner_radius = 0.058
		cuff.outer_radius = 0.074
		K.add(shin, cuff, leather, Vector3(0, -0.075, 0))
		K.add(shin, K.loft(PackedVector3Array([Vector3(0, -0.41, -0.035), Vector3(0, -0.415, 0.05), Vector3(0, -0.42, 0.12), Vector3(0, -0.425, 0.15)]),
			PackedFloat32Array([0.052, 0.056, 0.05, 0.032]), 14, 0.68, Vector3.UP), leather)
		K.add(shin, K.loft(PackedVector3Array([Vector3(0, -0.455, -0.07), Vector3(0, -0.455, 0.05), Vector3(0, -0.455, 0.165)]),
			PackedFloat32Array([0.062, 0.066, 0.05]), 14, 0.42, Vector3.UP), sole)
		# Buckled straps and lacing up the shaft.
		for k in 3:
			var st := TorusMesh.new()
			st.inner_radius = 0.056
			st.outer_radius = 0.068
			st.rings = 20
			K.add(shin, st, black, Vector3(0, -0.17 - 0.07 * k, 0.0))
			var bk := BoxMesh.new()
			bk.size = Vector3(0.022, 0.022, 0.01)
			K.add(shin, bk, silver, Vector3(side * 0.045, -0.17 - 0.07 * k, 0.05))
		for k in 4:
			var lc := BoxMesh.new()
			lc.size = Vector3(0.05, 0.006, 0.006)
			K.add(shin, lc, _t_(Color(0.15, 0.15, 0.18), 0.0), Vector3(0, -0.13 - 0.06 * k, 0.062), Vector3(0, 0, 0.5 * (1 if k % 2 == 0 else -1)))
		if side < 0.0:
			_hip_r = hip
			_knee_r = knee
		else:
			_hip_l = hip
			_knee_l = knee

	# ── Shorts, frill, belt ──────────────────────────────────────────────────
	K.add(_hips, K.column([[-0.1, 0.168], [-0.03, 0.172], [0.04, 0.163], [0.075, 0.158]], 22), black)
	for side in [-1.0, 1.0]:
		var fr := TorusMesh.new()
		fr.inner_radius = 0.074
		fr.outer_radius = 0.088
		K.add(_hips, fr, purple, Vector3(side * 0.095, -0.1, 0.0))
	K.add(_hips, K.column([[0.04, 0.166], [0.075, 0.164]], 22), leather)
	var buckle := BoxMesh.new()
	buckle.size = Vector3(0.05, 0.036, 0.012)
	K.add(_hips, buckle, silver, Vector3(0, 0.058, 0.166))
	var buckle_in := BoxMesh.new()
	buckle_in.size = Vector3(0.03, 0.018, 0.014)
	K.add(_hips, buckle_in, leather, Vector3(0, 0.058, 0.167))
	# Purple strap loops on the belt.
	for side in [-1.0, 1.0]:
		var lp := BoxMesh.new()
		lp.size = Vector3(0.016, 0.06, 0.01)
		K.add(_hips, lp, purple, Vector3(side * 0.12, 0.03, 0.125), Vector3(0, side * 0.65, 0))

	# ── Lab coat, the lower half (hangs from the waist, swings as she walks) ──
	var flare := func(y: float) -> float: return 0.18 + maxf(0.0, -y) * 0.16
	var gap := func(y: float) -> float: return 0.36 + maxf(0.0, -y) * 0.3
	_coat_l = K.pivot(_hips, Vector3(0, 0.1, 0))
	var sl: Array = K.wrap_sheet(-0.66, 0.0, flare, gap, func(_y: float) -> float: return PI - 0.05, 12, 14)
	K.add(_coat_l, sl[0], coat)
	K.add(_coat_l, sl[1], coat_in)
	_coat_r = K.pivot(_hips, Vector3(0, 0.1, 0))
	var sr: Array = K.wrap_sheet(-0.66, 0.0, flare, func(_y: float) -> float: return PI + 0.05,
		func(y: float) -> float: return TAU - float(gap.call(y)), 12, 14)
	K.add(_coat_r, sr[0], coat)
	K.add(_coat_r, sr[1], coat_in)
	# Pocket on her left.
	var pocket := BoxMesh.new()
	pocket.size = Vector3(0.1, 0.09, 0.008)
	K.add(_coat_l, pocket, _t_(Color(0.9, 0.91, 0.94), 0.003), Vector3(0.17, -0.3, 0.17), Vector3(0, 0.75, 0))

	# ── Body from the waist up (bends and twists as one) ─────────────────────
	_spine = K.pivot(_hips, Vector3(0, 0.08, 0))
	var torso: Node3D = K.pivot(_spine)
	torso.scale = Vector3(1, TORSO_S, 1)
	# Bare midriff, a hint of belly button, then the lace top with a frill.
	K.add(torso, K.column([[-0.01, 0.132], [0.06, 0.124], [0.13, 0.13]], 20), fur)
	K.add(torso, K.ellipsoid(Vector3(0.006, 0.01, 0.004)), _t_(FUR_DARK, 0.0), Vector3(0, 0.035, 0.125))
	K.add(torso, K.column([[0.12, 0.137], [0.2, 0.152], [0.29, 0.16], [0.35, 0.145], [0.38, 0.11]], 22), lace)
	for side in [-1.0, 1.0]:
		K.add(torso, K.ellipsoid(Vector3(0.068, 0.058, 0.055)), lace, Vector3(side * 0.056, 0.255, 0.085))
	var frill := TorusMesh.new()
	frill.inner_radius = 0.132
	frill.outer_radius = 0.15
	K.add(torso, frill, _t_(Color(0.14, 0.11, 0.18), 0.003), Vector3(0, 0.125, 0))
	# Fur at the neckline.
	K.add(torso, K.ellipsoid(Vector3(0.085, 0.05, 0.06)), fur, Vector3(0, 0.37, 0.045))

	# Lab coat, the upper half: open wide at the chest to show the top.
	var chest_r := func(y: float) -> float:
		var r: float = 0.168 + clampf(y / 0.3, 0.0, 1.0) * 0.024
		var top: float = clampf((y - 0.33) / 0.13, 0.0, 1.0)
		return r - (1.0 - sqrt(1.0 - top * top)) * 0.12 - top * 0.01
	var lapel := func(y: float) -> float:
		if y < 0.1:
			return 0.36
		if y < 0.3:
			return lerpf(0.36, 0.95, (y - 0.1) / 0.2)
		return lerpf(0.95, 0.62, clampf((y - 0.3) / 0.12, 0.0, 1.0))
	var su: Array = K.wrap_sheet(-0.02, 0.455, chest_r, lapel, func(y: float) -> float: return TAU - float(lapel.call(y)), 16, 22)
	K.add(torso, su[0], coat)
	K.add(torso, su[1], coat_in)
	# Lapels folded back, and the collar.
	for side in [-1.0, 1.0]:
		var lap: MeshInstance3D = K.add(torso, K.loft(PackedVector3Array([Vector3(0, 0.12, 0), Vector3(0.02 * side, 0.25, 0.01), Vector3(0.03 * side, 0.38, -0.01)]),
			PackedFloat32Array([0.005, 0.03, 0.022]), 6, 0.25, Vector3(side, 0, 1)), coat,
			Vector3(side * 0.1, 0.0, 0.135), Vector3(0, -side * 0.5, 0))
		lap.name = "Lapel"

	# ID badge on its lanyard.
	for side in [-1.0, 1.0]:
		K.add(torso, K.loft(K.bezier(Vector3(side * 0.05, 0.4, 0.07), Vector3(side * 0.04, 0.3, 0.175), Vector3(0.025 + side * 0.012, 0.21, 0.166), 6),
			PackedFloat32Array([0.003, 0.003, 0.003, 0.003, 0.003, 0.003, 0.003]), 5, 1.0, Vector3.FORWARD, false), black)
	var badge := BoxMesh.new()
	badge.size = Vector3(0.055, 0.075, 0.005)
	K.add(torso, badge, _t_(WHITE, 0.003), Vector3(0.025, 0.17, 0.168))
	var photo := BoxMesh.new()
	photo.size = Vector3(0.026, 0.026, 0.002)
	K.add(torso, photo, _t_(PURPLE, 0.0), Vector3(0.025, 0.185, 0.171))
	var name_tag := Label3D.new()
	name_tag.text = "ANNE"
	name_tag.font_size = 32
	name_tag.pixel_size = 0.00045
	name_tag.modulate = Color(0.1, 0.08, 0.14)
	name_tag.outline_size = 0
	name_tag.position = Vector3(0.025, 0.155, 0.1715)
	name_tag.shaded = false
	name_tag.double_sided = false
	torso.add_child(name_tag)

	# ── Arms ─────────────────────────────────────────────────────────────────
	for side2: float in [-1.0, 1.0]:
		var sh: Node3D = K.pivot(_spine, Vector3(side2 * 0.2, 0.36 * TORSO_S, 0))
		K.add(sh, K.ellipsoid(Vector3(0.06, 0.05, 0.06)), coat, Vector3(0, -0.012, 0))
		K.add(sh, K.column([[-0.24, 0.054], [-0.12, 0.058], [0.0, 0.062]], 16), coat)
		var el: Node3D = K.pivot(sh, Vector3(0, -0.25, 0))
		# Sleeve pushed up and bunched at the elbow.
		K.add(el, K.ellipsoid(Vector3(0.066, 0.045, 0.066)), coat, Vector3(0, 0.0, 0))
		var roll := TorusMesh.new()
		roll.inner_radius = 0.044
		roll.outer_radius = 0.066
		K.add(el, roll, coat, Vector3(0, -0.035, 0))
		K.add(el, K.column([[-0.215, 0.034], [-0.12, 0.041], [-0.04, 0.046]], 14), warmer)
		_build_hand(el, side2, glove, nail)
		if side2 < 0.0:
			_sh_r = sh
			_el_r = el
		else:
			_sh_l = sh
			_el_l = el
			_build_props(el)

	# ── Neck, choker, necklace ───────────────────────────────────────────────
	_neck = K.pivot(_spine, Vector3(0, 0.38 * TORSO_S, 0))
	K.add(_neck, K.column([[-0.02, 0.052], [0.07, 0.046]], 16), fur)
	var choker := TorusMesh.new()
	choker.inner_radius = 0.045
	choker.outer_radius = 0.057
	K.add(_neck, choker, leather, Vector3(0, 0.035, 0))
	var oring := TorusMesh.new()
	oring.inner_radius = 0.008
	oring.outer_radius = 0.012
	K.add(_neck, oring, silver, Vector3(0, 0.025, 0.056), Vector3(PI * 0.5, 0, 0))
	var chain := TorusMesh.new()
	chain.inner_radius = 0.07
	chain.outer_radius = 0.074
	K.add(_neck, chain, silver, Vector3(0, -0.035, 0.02), Vector3(0.45, 0, 0))
	K.add(_neck, K.ellipsoid(Vector3(0.011, 0.016, 0.007)), red, Vector3(0, -0.065, 0.088))

	# ── Head ─────────────────────────────────────────────────────────────────
	_head = K.pivot(_neck, Vector3(0, 0.045, 0))
	_head.scale = Vector3.ONE * 1.12
	var cran_r := Vector3(0.1, 0.104, 0.102)
	var cran_at := Vector3(0, 0.11, 0)
	# Heart-shaped: full at the cheekbones, tapering to a small chin.
	K.add(_head, K.head(cran_r, 0.42, 0.2), fur, cran_at)
	# White cheeks with little tufts, white muzzle, black nose.
	for side in [-1.0, 1.0]:
		# Slim cheeks: just enough white to frame the muzzle, and a small tuft.
		# White cheek fur lying flat on the face (not puffed out).
		K.add(_head, K.ellipsoid(Vector3(0.03, 0.019, 0.016)), white, Vector3(side * 0.038, 0.07, 0.084), Vector3(0, side * 0.5, side * 0.25))
		K.add(_head, K.loft(K.bezier(Vector3(side * 0.078, 0.074, 0.03), Vector3(side * 0.1, 0.064, 0.026), Vector3(side * 0.11, 0.052, 0.014), 5),
			K.taper(5, 0.011, 0.0, 0.1), 8, 0.4, Vector3.FORWARD), white)
	var muz_r := Vector3(0.029, 0.023, 0.034)
	var muz_at := Vector3(0, 0.064, 0.092)
	K.add(_head, K.ellipsoid(muz_r), white, muz_at)
	K.add(_head, K.ellipsoid(Vector3(0.013, 0.0085, 0.009)), _t_(BLACK, 0.0, {"gloss": 0.9}), Vector3(0, 0.081, 0.124))
	# Eyes and mouth, drawn by shaders on patches that sit on the face.
	_eye_l = K.eye_material(-1.0)
	_eye_r = K.eye_material(1.0)
	_eye_l.set_shader_parameter("mark", 1.0)
	K.add(_head, K.face_patch(cran_r, 0.36, 0.08, 0.27, 0.2), _eye_l, cran_at)
	K.add(_head, K.face_patch(cran_r, -0.36, 0.08, 0.27, 0.2), _eye_r, cran_at)
	_mouth = K.mouth_material()
	K.add(_head, K.face_patch(muz_r, 0.0, -0.32, 0.75, 0.45), _mouth, muz_at)
	# Ears: tall and pointed, black, pale and fluffy inside, a little ring.
	for side in [-1.0, 1.0]:
		var ear: Node3D = K.pivot(_head, Vector3(side * 0.07, 0.19, -0.015))
		K.add(ear, K.loft(PackedVector3Array([Vector3(0, -0.01, 0), Vector3(0, 0.06, 0), Vector3(0, 0.14, -0.01)]),
			PackedFloat32Array([0.058, 0.044, 0.0]), 12, 0.42, Vector3.FORWARD), fur_dark)
		K.add(ear, K.loft(PackedVector3Array([Vector3(0, 0.0, 0.014), Vector3(0, 0.055, 0.015), Vector3(0, 0.115, 0.004)]),
			PackedFloat32Array([0.04, 0.03, 0.0]), 10, 0.3, Vector3.FORWARD), fur_light)
		for k in 3:
			K.add(ear, K.loft(K.bezier(Vector3(side * (0.01 - 0.008 * k), 0.01, 0.02), Vector3(side * (0.02 - 0.01 * k), 0.05, 0.03), Vector3(side * (0.01 - 0.012 * k), 0.08, 0.025), 4),
				K.taper(4, 0.01, 0.0), 6, 0.5, Vector3.FORWARD), fur_light)
		if side < 0.0:
			var er := TorusMesh.new()
			er.inner_radius = 0.008
			er.outer_radius = 0.011
			K.add(ear, er, silver, Vector3(-0.045, 0.03, 0.0), Vector3(0, 0, PI * 0.5))
		ear.rotation = Vector3(-0.1, 0, -side * 0.35)
		if side > 0.0:
			_ear_l = ear
		else:
			_ear_r = ear
	_build_hair()

	# ── Tail: big and bushy, grey, a dark band, pale tip ─────────────────────
	var link: Node3D = K.pivot(_hips, Vector3(0.0, -0.02, -0.15))
	var tail_mat: ShaderMaterial = ToonKit.toon(FUR, 0.005, {"use_vcol": true})
	const SEG: int = 5
	for i in SEG:
		var seg: Node3D = K.pivot(link, Vector3.ZERO if i == 0 else Vector3(0, -0.12, -0.03))
		var path := PackedVector3Array()
		var radii := PackedFloat32Array()
		var cols := PackedColorArray()
		for j in 10:
			var f: float = float(j) / 9.0 * 1.3   # overlaps into the next piece
			var u: float = (float(i) + f) / float(SEG)
			path.append(Vector3(0, -0.12 * f, -0.03 * f))
			radii.append(_tail_radius(u))
			cols.append(_tail_color(u))
		K.add(seg, K.loft(path, radii, 18, 1.0, Vector3.FORWARD, i == SEG - 1 or i == 0, cols), tail_mat)
		_tail.append(seg)
		link = seg
	_tail[0].rotation = Vector3(0.45, 0, 0.15)


static func _tail_radius(u: float) -> float:
	# Narrow at the root, fullest past the middle, a soft point at the tip.
	return 0.04 + 0.1 * sin(clampf(u, 0.0, 1.0) * PI * 0.92) * (1.0 - 0.25 * u) + (0.0 if u < 0.97 else -0.035)


static func _tail_color(u: float) -> Color:
	if u < 0.42:
		return FUR
	if u < 0.62:
		return FUR.lerp(FUR_DARK, smoothstep(0.42, 0.5, u))
	if u < 0.72:
		return FUR_DARK.lerp(FUR, smoothstep(0.62, 0.72, u))
	return FUR.lerp(FUR_LIGHT, smoothstep(0.72, 0.88, u))


## Gloved hand: palm, four fingers with purple claw-tips, a thumb.
func _build_hand(el: Node3D, side: float, glove: ShaderMaterial, nail: ShaderMaterial) -> void:
	var K := ToonKit
	K.add(el, K.ellipsoid(Vector3(0.033, 0.042, 0.02)), glove, Vector3(0, -0.255, 0.004))
	for f in 4:
		var x: float = (-0.018 + 0.012 * float(f)) * side
		var len: float = [0.04, 0.046, 0.044, 0.036][f]
		var a := Vector3(x, -0.285, 0.006)
		var b := Vector3(x * 1.1, -0.285 - len, 0.016)
		K.add(el, K.loft(K.bezier(a, (a + b) * 0.5 + Vector3(0, 0, 0.008), b, 4), K.taper(4, 0.0085, 0.006, 0.0), 8), glove)
		K.add(el, K.ellipsoid(Vector3(0.005, 0.009, 0.005)), nail, b + Vector3(0, -0.004, 0.003))
	var ta := Vector3(-0.028 * side, -0.255, 0.012)
	var tb := Vector3(-0.034 * side, -0.29, 0.03)
	K.add(el, K.loft(K.bezier(ta, (ta + tb) * 0.5 + Vector3(-0.006 * side, 0, 0.004), tb, 4), K.taper(4, 0.01, 0.007, 0.0), 8), glove)
	K.add(el, K.ellipsoid(Vector3(0.005, 0.008, 0.005)), nail, tb + Vector3(0, -0.004, 0.003))


## The bob: a cap over the crown and back, clumps falling to her jaw all round,
## a fringe swept across to her right with the hot-pink streak in it.
func _build_hair() -> void:
	var K := ToonKit
	var hair: ShaderMaterial = _t_(HAIR, 0.005)
	var hair_dark: ShaderMaterial = _t_(HAIR_DARK, 0.005)
	var pink: ShaderMaterial = _t_(HAIR_PINK, 0.005)
	var cap_at := Vector3(0, 0.138, -0.02)
	K.add(_head, K.ellipsoid(Vector3(0.108, 0.103, 0.112), 16, 24), hair, cap_at)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4040
	# Clumps round the sides and back (the front is left to the fringe).
	var n: int = 21
	for i in n:
		var lon: float = lerpf(0.75, TAU - 0.75, float(i) / float(n - 1)) + rng.randf_range(-0.08, 0.08)
		var out := Vector3(sin(lon), 0, cos(lon))
		var root: Vector3 = cap_at + out * 0.09 + Vector3(0, 0.07, 0)
		var tip: Vector3 = cap_at + out * rng.randf_range(0.14, 0.158) + Vector3(0, rng.randf_range(-0.13, -0.1), 0)
		var ctrl: Vector3 = cap_at + out * 0.155 + Vector3(0, 0.0, 0)
		var mat: ShaderMaterial = hair_dark if i % 4 == 1 else hair
		# Ends curl out a little, like the art's messy bob.
		tip += out * 0.012 * float(i % 2)
		K.add(_head, K.loft(K.bezier(root, ctrl, tip, 9), K.taper(9, rng.randf_range(0.046, 0.054), 0.006, 0.3), 10, 0.5, out), mat)
	# Fringe: swept from her left across the forehead and down her right side.
	var fringe: Array = [
		[Vector3(0.05, 0.215, 0.06), Vector3(-0.02, 0.21, 0.125), Vector3(-0.09, 0.16, 0.105), 0.03, hair],
		[Vector3(0.07, 0.2, 0.05), Vector3(0.0, 0.18, 0.13), Vector3(-0.07, 0.13, 0.11), 0.026, pink],
		[Vector3(0.02, 0.22, 0.04), Vector3(-0.06, 0.2, 0.12), Vector3(-0.115, 0.11, 0.08), 0.03, hair],
		[Vector3(-0.02, 0.215, 0.05), Vector3(-0.1, 0.18, 0.11), Vector3(-0.12, 0.06, 0.065), 0.028, pink],
		[Vector3(0.1, 0.2, 0.03), Vector3(0.09, 0.19, 0.105), Vector3(0.07, 0.16, 0.115), 0.022, hair_dark],
		[Vector3(-0.06, 0.2, 0.04), Vector3(-0.13, 0.14, 0.08), Vector3(-0.13, 0.03, 0.05), 0.03, hair],
	]
	for f: Array in fringe:
		var a: Vector3 = f[0]
		var c: Vector3 = f[1]
		var b: Vector3 = f[2]
		var out2: Vector3 = (c - Vector3(0, 0.12, 0)).normalized()
		K.add(_head, K.loft(K.bezier(a, c, b, 10), K.taper(10, float(f[3]), 0.003, 0.3), 10, 0.42, out2), f[4])
	# A stray tuft on top.
	K.add(_head, K.loft(K.bezier(Vector3(0.0, 0.235, -0.01), Vector3(0.02, 0.28, 0.0), Vector3(0.05, 0.27, 0.03), 5),
		K.taper(5, 0.014, 0.0), 8, 0.5, Vector3.RIGHT), hair)


## Built into her left hand, hidden until a script hands her one.
func _build_props(hand: Node3D) -> void:
	var K := ToonKit
	# Field reader: a chunky handheld with a purple screen and a stub aerial.
	_scanner = Node3D.new()
	_scanner.position = Vector3(0.0, -0.27, 0.05)
	_scanner.rotation = Vector3(-0.2, 0.0, 0.0)
	hand.add_child(_scanner)
	var body: ShaderMaterial = _t_(Color(0.13, 0.13, 0.16), 0.003, {"gloss": 0.5})
	var box := BoxMesh.new()
	box.size = Vector3(0.1, 0.16, 0.035)
	K.add(_scanner, box, body)
	_screen_mat = _t_(Color(0.55, 0.25, 0.85), 0.0, {"emission": Color(0.6, 0.3, 1.0)})
	var scr := BoxMesh.new()
	scr.size = Vector3(0.08, 0.075, 0.004)
	K.add(_scanner, scr, _screen_mat, Vector3(0, 0.025, 0.019))
	for k in 3:
		var btn := BoxMesh.new()
		btn.size = Vector3(0.015, 0.015, 0.005)
		K.add(_scanner, btn, _t_(Color(0.32, 0.32, 0.38), 0.0), Vector3(-0.025 + 0.025 * k, -0.05, 0.019))
	K.add(_scanner, K.column([[0.0, 0.007], [0.07, 0.005]], 8), body, Vector3(0.035, 0.08, 0))
	_scanner.visible = false
	# The flask she keeps at her lab: a round glass flask, glowing purple.
	_flask = Node3D.new()
	_flask.position = Vector3(0.0, -0.29, 0.06)
	hand.add_child(_flask)
	_flask_mat = _t_(Color(0.6, 0.3, 1.0), 0.0, {"emission": Color(0.7, 0.3, 1.0)})
	K.add(_flask, K.ellipsoid(Vector3(0.042, 0.042, 0.042)), _flask_mat, Vector3(0, -0.02, 0))
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.85, 0.85, 0.95, 0.3)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.05
	K.add(_flask, K.ellipsoid(Vector3(0.05, 0.05, 0.05)), glass, Vector3(0, -0.02, 0))
	K.add(_flask, K.column([[0.02, 0.018], [0.09, 0.015]], 12), glass)
	K.add(_flask, K.column([[0.085, 0.017], [0.105, 0.017]], 12), _t_(Color(0.25, 0.18, 0.12), 0.002))
	var glow := OmniLight3D.new()
	glow.light_color = Color(0.7, 0.3, 1.0)
	glow.light_energy = 0.6
	glow.omni_range = 0.8
	_flask.add_child(glow)
	_flask.visible = false


# ═════════════════════════════════════════════════════════════════════════════
# Moving
# ═════════════════════════════════════════════════════════════════════════════

func _process(dt: float) -> void:
	_t += dt
	var target_k: float = clampf(absf(walk_speed) / 1.7, 0.0, 1.6)
	_walk_k = lerpf(_walk_k, target_k, clampf(dt * 8.0, 0.0, 1.0))
	var w: float = minf(_walk_k, 1.0)
	# Stride: about 0.7 m a step.
	_phase += dt * TAU * (absf(walk_speed) / 1.4) * signf(walk_speed if walk_speed != 0.0 else 1.0)
	var s: float = sin(_phase)
	var c: float = cos(_phase)
	var breath: float = sin(_t * TAU * 0.28)

	# ── Legs ─────────────────────────────────────────────────────────────────
	var swing: float = 0.45 * w * (1.0 + (_walk_k - 1.0) * 0.4 if _walk_k > 1.0 else 1.0)
	_hip_l.rotation.x = -s * swing
	_hip_r.rotation.x = s * swing
	_knee_l.rotation.x = maxf(0.0, -c) * 0.7 * w + 0.05
	_knee_r.rotation.x = maxf(0.0, c) * 0.7 * w + 0.05
	# Standing: weight on one hip, the other knee soft.
	var idle: float = 1.0 - w
	_hips.rotation.z = 0.05 * idle + sin(_t * 0.5) * 0.015 * idle
	_hips.position.y = HIP_Y - absf(s) * 0.025 * w - 0.01 * idle
	_hip_r.rotation.z = -0.04 * idle
	_knee_r.rotation.x += 0.12 * idle

	# ── Body ─────────────────────────────────────────────────────────────────
	_spine.rotation = Vector3(0.03 * w + breath * 0.012, s * 0.08 * w, -0.06 * idle)
	_spine.scale = Vector3(1.0, 1.0 + breath * 0.008, 1.0)
	# The coat's skirt swings a little behind her when she walks.
	_coat_l.rotation.x = 0.08 * w + c * 0.06 * w
	_coat_r.rotation.x = 0.08 * w - c * 0.06 * w

	# ── Arms: loose at her sides, swinging when she walks ────────────────────
	var sway: float = sin(_t * 0.9)
	_sh_r.rotation = Vector3(lerpf(0.04 + breath * 0.02 + sway * 0.02, -s * 0.5, w), 0.0, lerpf(-0.1, -0.08, w))
	_el_r.rotation = Vector3(lerpf(-0.28, -0.3, w), 0.0, lerpf(0.06, 0.0, w))
	_sh_l.rotation = Vector3(lerpf(0.04 + breath * 0.02 - sway * 0.02, s * 0.5, w), 0.0, lerpf(0.1, 0.08, w))
	_el_l.rotation = Vector3(lerpf(-0.28, -0.35, w), 0.0, lerpf(-0.06, 0.0, w))
	# Talking: her hands move with what she says, small and precise.
	if talking and pose == "" and w < 0.5:
		var g1: float = 0.5 + 0.5 * sin(_t * 3.1)
		var g2: float = 0.5 + 0.5 * sin(_t * 2.3 + 1.7)
		_el_r.rotation += Vector3(-0.75 * g1, 0.0, 0.25 * g1)
		_sh_r.rotation += Vector3(-0.2 * g1, 0.0, -0.06)
		_el_l.rotation += Vector3(-0.4 * g2, 0.0, -0.15 * g2)
	# A pose or gesture blends in over the top, and back out when done.
	_pose_t += dt
	if _pose_until > 0.0 and _pose_t >= _pose_until:
		pose = ""
	if pose != "":
		_pose_last = pose
	_pose_k = lerpf(_pose_k, 1.0 if pose != "" else 0.0, clampf(dt * 7.0, 0.0, 1.0))
	if _pose_k > 0.001 and _pose_last != "":
		var pa: Array = _pose_arms(_pose_last, _pose_t)
		if not pa.is_empty():
			var k: float = _pose_k * (1.0 - w * 0.7)
			_sh_r.rotation = _sh_r.rotation.lerp(pa[0], k)
			_el_r.rotation = _el_r.rotation.lerp(pa[1], k)
			_sh_l.rotation = _sh_l.rotation.lerp(pa[2], k)
			_el_l.rotation = _el_l.rotation.lerp(pa[3], k)
	# Holding something: the left arm brings it up in front of her.
	_hold_k = lerpf(_hold_k, 1.0 if prop != "" else 0.0, clampf(dt * 6.0, 0.0, 1.0))
	if _hold_k > 0.001:
		_sh_l.rotation = _sh_l.rotation.lerp(Vector3(-0.55 + s * 0.08 * w, 0.0, 0.18), _hold_k)
		_el_l.rotation = _el_l.rotation.lerp(Vector3(-1.25, 0.0, -0.35), _hold_k)
	# The reader's screen breathes; a spike makes it strobe.
	_spike = maxf(0.0, _spike - dt * 0.6)
	if _screen_mat != null:
		var strobe: float = (0.5 + 0.5 * sin(_t * 40.0)) * _spike
		var e: float = 0.8 + sin(_t * 2.0) * 0.2 + strobe * 2.5
		_screen_mat.set_shader_parameter("emission", Color(0.6, 0.3, 1.0) * e)
	if _flask_mat != null:
		_flask_mat.set_shader_parameter("emission", Color(0.7, 0.3, 1.0) * (1.4 + sin(_t * 1.6) * 0.4))

	# ── Head: look-at, a little tilt, nodding as she talks ───────────────────
	var ty: float = 0.0
	var tp: float = 0.0
	if _look_on and is_inside_tree():
		var local: Vector3 = global_transform.affine_inverse() * _look_at - Vector3(0, 1.5, 0)
		ty = clampf(atan2(local.x, local.z), -1.2, 1.2)
		tp = clampf(atan2(local.y, Vector2(local.x, local.z).length()), -0.5, 0.5)
	_yaw = lerpf(_yaw, ty, clampf(dt * 6.0, 0.0, 1.0))
	_pitch = lerpf(_pitch, tp, clampf(dt * 6.0, 0.0, 1.0))
	var talk: float = (sin(_t * 10.0) * 0.04 + sin(_t * 6.1) * 0.03) if talking else 0.0
	_neck.rotation = Vector3(-_pitch * 0.4, _yaw * 0.4, 0.0)
	_head.rotation = Vector3(-_pitch * 0.6 + talk, _yaw * 0.6, 0.1 * idle)

	_update_face(dt, ty, tp)

	# ── Ears twitch now and then ─────────────────────────────────────────────
	_twitch_wait -= dt
	if _twitch_wait <= 0.0:
		_twitch_wait = _rng.randf_range(1.5, 4.5)
		_twitch = 1.0
		_twitch_side = _rng.randi_range(0, 1)
	_twitch = maxf(0.0, _twitch - dt * 6.0)
	var tw: float = sin(_twitch * PI) * 0.35
	var ear_set: float = 0.25 if mood in ["sad", "scared", "annoyed"] else 0.0
	_ear_l.rotation.z = -0.35 - (tw if _twitch_side == 0 else 0.0) - ear_set
	_ear_r.rotation.z = 0.35 + (tw if _twitch_side == 1 else 0.0) + ear_set

	# ── Tail: an easy sway, bigger when she walks ────────────────────────────
	# Small per piece: it adds up along the chain.
	var amp: float = 0.07 + 0.08 * w
	for i in _tail.size():
		var ph: float = _t * TAU * (0.45 + 0.4 * w) - float(i) * 0.6
		# Hangs down and back, curling out to her left at the end like the art.
		var base_x: float = 0.45 if i == 0 else 0.13
		_tail[i].rotation.z = (0.06 if i == 0 else 0.05) + sin(ph) * amp * (0.5 + 0.2 * float(i))
		_tail[i].rotation.x = base_x + cos(ph * 0.5) * 0.05 + (0.15 * w if i == 0 else 0.0)


## Her face: the mood's eyes and mouth eased in, blinking, the eyes leading the
## head toward what she looks at, the mouth moving while she talks.
func _update_face(dt: float, look_yaw: float, look_pitch: float) -> void:
	if _eye_l == null:
		return
	var face_name: String = mood
	if pose != "" and POSE_FACE.has(pose):
		face_name = POSE_FACE[pose]
	var want: Array = FACES.get(face_name, FACES["smug"])
	var k: float = clampf(dt * 10.0, 0.0, 1.0)
	for i in _face.size():
		_face[i] = lerpf(_face[i], float(want[i]), k)
	# Blink every few seconds (a quick close and open).
	_blink_wait -= dt
	if _blink_wait <= 0.0:
		_blink_wait = _rng.randf_range(2.2, 5.0)
		_blink = 1.0
	_blink = maxf(0.0, _blink - dt * 7.0)
	var bl: float = sin(_blink * PI)
	# The eyes get there before the head does.
	var lx: float = clampf((look_yaw - _yaw * 0.9) * 1.6 + look_yaw * 0.25, -1.0, 1.0)
	var ly: float = clampf((look_pitch - _pitch * 0.9) * 1.6 + look_pitch * 0.25, -1.0, 1.0)
	for m: ShaderMaterial in [_eye_l, _eye_r]:
		m.set_shader_parameter("lid", _face[0])
		m.set_shader_parameter("wide", _face[1])
		m.set_shader_parameter("happy", _face[2])
		m.set_shader_parameter("blink", bl)
		m.set_shader_parameter("look", Vector2(-lx, ly))
	var open: float = 0.0
	if talking:
		open = clampf(sin(_t * 15.0) * 0.55 + sin(_t * 9.3) * 0.35 + 0.15, 0.0, 1.0)
	_mouth.set_shader_parameter("open", open)
	_mouth.set_shader_parameter("smile", _face[3])
	_mouth.set_shader_parameter("smirk", _face[4] * (1.0 - open))
	_mouth.set_shader_parameter("oh", _face[5])
