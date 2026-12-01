class_name CutsceneActing
extends SkeletonModifier3D

## Meeko's life layer for cutscenes: everything that should never stop moving,
## on top of whatever clip is playing.
##
##   TAIL     always swaying — a travelling wave down the five bones, never the
##            same twice, with restless bursts (he can't keep it still), mood
##            setting how high and how wild it goes, and a spring that makes it
##            swing out behind him when he turns or runs.
##   EARS     mood sets where they sit (perked, back, pinned flat), plus little
##            twitches on their own, one ear at a time.
##   BREATH   chest and shoulders rising and falling, faster when he's scared
##            or excited.
##   HEAD     turns to look at whoever or whatever the scene says, eyes-first:
##            the neck follows the head, with tiny darting adjustments; while he
##            talks, it bobs with the words.
##   TREMBLE  a shake through the spine, arms and head (not the whole body
##            sliding about).
##   FEET     planted: the hips sink by however far the legs are bent, so a
##            crouch goes down into the floor instead of lifting him off it.
##
## It is a SkeletonModifier3D, so it runs inside the skeleton update after the
## AnimationPlayer, and everything is ADDITIVE onto the clip's pose. It replaces
## the gameplay CharacterFlair layer in cutscenes (that one is driven by track
## speed and lane changes, which a cutscene doesn't have).

# ── Set by the cutscene ──────────────────────────────────────────────────────
## The actor's root (its +Z is the way he faces). Used for look-at and for
## the tail's follow-through when he turns or moves.
var body: Node3D = null
## neutral, happy, excited, scared, curious, sad, shy.
var mood: String = "neutral"
## 0..1 — trembling.
var tremble: float = 0.0
## True while his speech bubble is typing.
var talking: bool = false
## Foot planting. Off for clips where he leaves the ground (jumps, runs).
var grounded: bool = true

var _look_on: bool = false
var _look_at: Vector3 = Vector3.ZERO


## Look at a point in the world (head and neck only; the cutscene turns the
## body when it's further round than the neck can go).
func look_at_point(p: Vector3) -> void:
	_look_on = true
	_look_at = p


func look_forward() -> void:
	_look_on = false


# ── Mood table ───────────────────────────────────────────────────────────────
## tail_amp (deg), tail_hz, tail_lift (deg, + = up/curled high, - = tucked),
## ear (deg, + = perked forward, - = back/pinned), hunch (deg spine), breath_hz,
## head_tilt (deg)
const MOODS: Dictionary = {
	"neutral": [16.0, 0.9, 4.0, 0.0, 0.0, 0.30, 0.0],
	"happy":   [24.0, 1.35, 12.0, 8.0, -3.0, 0.32, 4.0],
	"excited": [32.0, 2.2, 16.0, 12.0, -4.0, 0.55, 0.0],
	"curious": [12.0, 0.7, 8.0, 14.0, 4.0, 0.28, 10.0],
	"scared":  [5.0, 3.2, -22.0, -26.0, 8.0, 0.75, 0.0],
	"sad":     [4.0, 0.45, -14.0, -16.0, 9.0, 0.22, -6.0],
	"shy":     [8.0, 0.8, -6.0, -8.0, 5.0, 0.35, 8.0],
}

# Smoothed mood values.
var _m: PackedFloat32Array = PackedFloat32Array([16.0, 0.9, 4.0, 0.0, 0.0, 0.30, 0.0])

var _t: float = 0.0
var _tail_phase: float = 0.0
var _burst: float = 0.0
var _burst_wait: float = 2.0
var _ear_twitch_l: float = 0.0
var _ear_twitch_r: float = 0.0
var _ear_wait: float = 1.5
var _breath_phase: float = 0.0
var _trem_s: float = 0.0
var _talk_s: float = 0.0
var _look_w: float = 0.0
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
var _dart: Vector2 = Vector2.ZERO
var _dart_to: Vector2 = Vector2.ZERO
var _dart_wait: float = 0.6
# Tail follow-through spring (side swing, lift).
var _sw: float = 0.0
var _swv: float = 0.0
var _li: float = 0.0
var _liv: float = 0.0
var _prev_yaw: float = 0.0
var _prev_pos: Vector3 = Vector3.ZERO
var _have_prev: bool = false
var _rng := RandomNumberGenerator.new()

var _b: Dictionary = {}
var _tail: PackedInt32Array = PackedInt32Array()
var _up_sk: Vector3 = Vector3.UP
var _foot_rest_h: float = 0.0
var _hips_rest_pos: Vector3 = Vector3.ZERO
var _resolved: bool = false

## Heavier toward the tip, so the wave builds as it travels.
const TAIL_W: Array[float] = [0.45, 0.7, 0.95, 1.15, 1.3]
const TAIL_MAX: float = 34.0


func _resolve(sk: Skeleton3D) -> void:
	_resolved = true
	for n: String in ["root", "hips", "spine", "chest", "neck", "head", "ear.L", "ear.R",
			"upper_arm.L", "upper_arm.R", "forearm.L", "forearm.R", "foot.L", "foot.R"]:
		_b[n] = sk.find_bone(n)
	_tail.clear()
	for n in ["tail.01", "tail.02", "tail.03", "tail.04", "tail.05"]:
		_tail.append(sk.find_bone(n))
	# "Up" in skeleton space, and how high the feet sit at rest along it.
	var hips: int = _b["hips"]
	var root: int = _b["root"]
	if hips >= 0:
		var hip_o: Vector3 = sk.get_bone_global_rest(hips).origin
		var root_o: Vector3 = sk.get_bone_global_rest(root).origin if root >= 0 else Vector3.ZERO
		if (hip_o - root_o).length() > 0.001:
			_up_sk = (hip_o - root_o).normalized()
		_hips_rest_pos = sk.get_bone_rest(hips).origin
	var fl: int = _b["foot.L"]
	var fr: int = _b["foot.R"]
	if fl >= 0 and fr >= 0:
		_foot_rest_h = minf(sk.get_bone_global_rest(fl).origin.dot(_up_sk), sk.get_bone_global_rest(fr).origin.dot(_up_sk))
	_rng.randomize()


static func _spring(pos: float, vel: float, target: float, k: float, damp: float, dt: float) -> Array:
	var v: float = vel + (target - pos) * k * dt
	v *= exp(-damp * dt)
	return [pos + v * dt, v]


func _add(sk: Skeleton3D, name: String, e: Vector3) -> void:
	var bone: int = _b.get(name, -1)
	if bone < 0 or e.is_zero_approx():
		return
	sk.set_bone_pose_rotation(bone, sk.get_bone_pose_rotation(bone)
		* Quaternion(Basis.from_euler(Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z)))))


func _add_i(sk: Skeleton3D, bone: int, e: Vector3) -> void:
	if bone < 0 or e.is_zero_approx():
		return
	sk.set_bone_pose_rotation(bone, sk.get_bone_pose_rotation(bone)
		* Quaternion(Basis.from_euler(Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z)))))


## Smooth value noise in -1..1 (sum of incommensurate sines: cheap, never loops
## visibly).
static func _n(t: float, seed: float) -> float:
	return (sin(t * 1.31 + seed) * 0.5 + sin(t * 2.17 + seed * 1.7) * 0.3 + sin(t * 3.73 + seed * 2.3) * 0.2)


func _process_modification_with_delta(dt: float) -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null:
		return
	if not _resolved:
		_resolve(sk)
	dt = clampf(dt, 0.0, 0.1)
	_t += dt

	# ── Mood, eased in over about half a second ──────────────────────────────
	var want: Array = MOODS.get(mood, MOODS["neutral"])
	var mk: float = clampf(dt * 2.5, 0.0, 1.0)
	for i in _m.size():
		_m[i] = lerpf(_m[i], float(want[i]), mk)
	var tail_amp: float = _m[0]
	var tail_hz: float = _m[1]
	var tail_lift: float = _m[2]
	var ear_set: float = _m[3]
	var hunch: float = _m[4]
	var breath_hz: float = _m[5]
	var tilt: float = _m[6]
	_trem_s = lerpf(_trem_s, tremble, clampf(dt * 6.0, 0.0, 1.0))
	_talk_s = lerpf(_talk_s, 1.0 if talking else 0.0, clampf(dt * 8.0, 0.0, 1.0))

	# ── Body motion, for the tail's follow-through ───────────────────────────
	var yaw_v: float = 0.0
	var move_v: float = 0.0
	if body != null and is_instance_valid(body):
		var yaw: float = body.global_rotation.y
		var pos: Vector3 = body.global_position
		if _have_prev and dt > 0.0:
			yaw_v = wrapf(yaw - _prev_yaw, -PI, PI) / dt
			move_v = (pos - _prev_pos).length() / dt
		_prev_yaw = yaw
		_prev_pos = pos
		_have_prev = true

	# ── Breathing ────────────────────────────────────────────────────────────
	_breath_phase += dt * breath_hz * TAU
	var br: float = sin(_breath_phase)
	_add(sk, "spine", Vector3(hunch - br * 1.2, 0, 0))
	_add(sk, "chest", Vector3(-br * 2.6, 0, 0))
	_add(sk, "upper_arm.L", Vector3(br * 1.6, 0, 0))
	_add(sk, "upper_arm.R", Vector3(br * 1.6, 0, 0))
	_add(sk, "neck", Vector3(br * 1.0, 0, 0))

	# ── Tail ─────────────────────────────────────────────────────────────────
	# Restless bursts: every few seconds the wag suddenly doubles for a moment —
	# the thing a kid who can't sit still does.
	_burst_wait -= dt
	if _burst_wait <= 0.0:
		_burst = 1.0
		_burst_wait = _rng.randf_range(2.2, 5.5) if mood != "scared" else 9.0
	_burst = maxf(0.0, _burst - dt * 0.9)
	var bk: float = _burst * _burst
	var hz: float = tail_hz * (1.0 + bk * 0.9)
	_tail_phase += dt * hz * TAU
	# Follow-through: the tail swings out opposite a turn and streams back
	# (lifts) when he's moving fast.
	var st: Array = _spring(_sw, _swv, clampf(-yaw_v * 0.35, -1.2, 1.2), 30.0, 4.0, dt)
	_sw = st[0]; _swv = st[1]
	var sl: Array = _spring(_li, _liv, clampf(move_v / 6.0, 0.0, 1.0), 18.0, 4.5, dt)
	_li = sl[0]; _liv = sl[1]
	for i in _tail.size():
		var w: float = TAIL_W[i] if i < TAIL_W.size() else 1.0
		var ph: float = _tail_phase - float(i) * 0.62   # the wave travels down the tail
		var side: float = (sin(ph) * 0.8 + sin(ph * 1.9 + 1.3) * 0.2) * tail_amp * (1.0 + bk * 0.8)
		side += _n(_t * 0.7, float(i)) * 3.0           # never exactly the same twice
		side += _sw * 22.0 * w
		var lift: float = tail_lift * (0.5 + 0.5 * float(i) / 4.0) - _li * 14.0 + cos(ph * 0.5) * 2.5
		_add_i(sk, _tail[i], Vector3(
			clampf(lift * w, -TAIL_MAX, TAIL_MAX),
			clampf(side * w, -TAIL_MAX, TAIL_MAX), 0.0))

	# ── Ears ─────────────────────────────────────────────────────────────────
	_ear_wait -= dt
	if _ear_wait <= 0.0:
		_ear_wait = _rng.randf_range(1.2, 4.0)
		var which: int = _rng.randi_range(0, 2)
		if which != 1:
			_ear_twitch_l = 1.0
		if which != 0:
			_ear_twitch_r = 1.0
	_ear_twitch_l = maxf(0.0, _ear_twitch_l - dt * 6.0)
	_ear_twitch_r = maxf(0.0, _ear_twitch_r - dt * 6.0)
	var tl: float = sin(_ear_twitch_l * PI) * 16.0
	var tr: float = sin(_ear_twitch_r * PI) * 16.0
	var ear_talk: float = _talk_s * sin(_t * 9.0) * 3.0
	_add(sk, "ear.L", Vector3(-ear_set * 0.6 + ear_talk, 0, ear_set * 0.5 + tl))
	_add(sk, "ear.R", Vector3(-ear_set * 0.6 + ear_talk, 0, -ear_set * 0.5 - tr))

	# ── Head: look-at, darting, talking, mood tilt ───────────────────────────
	var tgt_yaw: float = 0.0
	var tgt_pitch: float = 0.0
	if _look_on and body != null and is_instance_valid(body):
		var local: Vector3 = body.global_transform.affine_inverse() * _look_at
		var from: Vector3 = Vector3(0, 1.3, 0)
		var d: Vector3 = local - from
		tgt_yaw = clampf(rad_to_deg(atan2(d.x, d.z)), -75.0, 75.0)
		tgt_pitch = clampf(rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())), -35.0, 35.0)
	_look_w = lerpf(_look_w, 1.0 if _look_on else 0.0, clampf(dt * 4.0, 0.0, 1.0))
	# Eyes-first: the head gets there quick, the angle eases in behind it.
	_look_yaw = lerpf(_look_yaw, tgt_yaw * _look_w, clampf(dt * 7.0, 0.0, 1.0))
	_look_pitch = lerpf(_look_pitch, tgt_pitch * _look_w, clampf(dt * 7.0, 0.0, 1.0))
	# Little darting re-aims, like eyes flicking about a face.
	_dart_wait -= dt
	if _dart_wait <= 0.0:
		_dart_wait = _rng.randf_range(0.35, 1.4)
		_dart_to = Vector2(_rng.randf_range(-4.0, 4.0), _rng.randf_range(-2.5, 2.5))
	_dart = _dart.lerp(_dart_to, clampf(dt * 14.0, 0.0, 1.0))
	var talk_nod: float = _talk_s * (sin(_t * 11.0) * 2.4 + sin(_t * 6.3) * 2.0)
	var yaw_deg: float = _look_yaw + _dart.x
	# Positive bone X is chin down, so looking UP is negative.
	var pitch_deg: float = -_look_pitch + _dart.y + talk_nod
	_add(sk, "neck", Vector3(pitch_deg * 0.4, yaw_deg * HEAD_YAW_SIGN * 0.42, tilt * 0.4))
	_add(sk, "head", Vector3(pitch_deg * 0.6, yaw_deg * HEAD_YAW_SIGN * 0.58, tilt * 0.6))
	# A turn this far round pulls the chest a little after it.
	_add(sk, "chest", Vector3(0, yaw_deg * HEAD_YAW_SIGN * 0.12, 0))

	# ── Tremble ──────────────────────────────────────────────────────────────
	if _trem_s > 0.01:
		var s: float = _trem_s
		var f: float = _t * 38.0
		_add(sk, "spine", Vector3(sin(f) * 1.6, sin(f * 1.3) * 1.4, sin(f * 0.9) * 1.2) * s)
		_add(sk, "head", Vector3(sin(f * 1.7) * 2.2, sin(f * 1.1) * 2.0, 0) * s)
		_add(sk, "upper_arm.L", Vector3(sin(f * 1.4) * 2.5, 0, 0) * s)
		_add(sk, "upper_arm.R", Vector3(sin(f * 1.6) * 2.5, 0, 0) * s)

	# ── Feet planted ─────────────────────────────────────────────────────────
	_plant(sk)


## Which way a positive head-yaw value turns the head, in this rig, relative to
## "toward the target on his left (+X of his root)". Measured, see the probe.
const HEAD_YAW_SIGN: float = 1.0


## Drops the hips so the lower foot sits on the floor, wherever the clip has
## the legs. Every crouch, kneel and bounce lands properly because of this.
func _plant(sk: Skeleton3D) -> void:
	var hips: int = _b.get("hips", -1)
	var fl: int = _b.get("foot.L", -1)
	var fr: int = _b.get("foot.R", -1)
	if hips < 0 or fl < 0 or fr < 0:
		return
	if not grounded:
		return
	var base: Vector3 = sk.get_bone_pose_position(hips)
	var h: float = minf(sk.get_bone_global_pose(fl).origin.dot(_up_sk), sk.get_bone_global_pose(fr).origin.dot(_up_sk))
	var drop: float = clampf(h - _foot_rest_h, -0.05, 0.6)
	if absf(drop) < 0.0005:
		return
	# Up, in the hips' parent space.
	var parent: int = sk.get_bone_parent(hips)
	var up_local: Vector3 = _up_sk
	if parent >= 0:
		up_local = (sk.get_bone_global_pose(parent).basis.inverse() * _up_sk).normalized()
	sk.set_bone_pose_position(hips, base - up_local * drop)
