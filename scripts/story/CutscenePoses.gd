class_name CutscenePoses
extends RefCounted

## Meeko's cutscene acting, as keyframed clips built in code.
##
## The gameplay clips are all about running a track. A cutscene needs him to
## walk, wave, peek, flinch, think, laugh — so these are their own set, added
## to the model's AnimationLibrary next to the gameplay ones under "Cs" names
## and built with the same CharacterPoses.build(), in the same rig space.
##
## Rig conventions (measured off the authored clips — see CharacterPoses.gd):
##   thigh  X  negative = knee forward/up      Z  sideways (L out = negative)
##   shin   X  positive = knee bend
##   foot   X  negative = toe pointed
##   spine / chest  X  positive = curl forward, Y twist, Z side bend
##   upper_arm  X  -75 hanging, 0 straight out sideways, positive = raised
##              Y  +Y swings R FORWARD and L BACK (they mirror)
##   forearm    Z  elbow bend: R positive, L negative
##   neck / head    X  positive = chin down, Y turn, Z tilt
##
## The hips are NOT keyed: CutsceneActing plants the feet every frame and drops
## the hips by however much the legs are bent, so a crouch sinks him into it
## instead of lifting his feet off the floor. Tail, ears and breathing are not
## keyed either — CutsceneActing owns them, so they never stop moving.

## Clip name -> [frames, length seconds, loops].
static func clips() -> Dictionary:
	return {
		"CsIdle":      [idle(), 2.4, true],
		"CsWalk":      [walk(false), 0.9, true],
		"CsSneak":     [walk(true), 1.25, true],
		"CsBackStep":  [back_step(), 1.1, true],
		"CsWave":      [wave(), 1.7, false],
		"CsPeek":      [peek(), 2.0, true],
		"CsReach":     [reach(), 2.2, true],
		"CsFlinch":    [flinch(), 1.0, false],
		"CsCower":     [cower(), 1.4, true],
		"CsExcited":   [excited(), 0.5, true],
		"CsLookAround":[look_around(), 2.6, false],
		"CsThink":     [think(), 2.6, true],
		"CsShrug":     [shrug(), 1.3, false],
		"CsPoint":     [point(), 1.8, false],
		"CsProud":     [proud(), 2.4, true],
		"CsSkid":      [skid(), 0.9, false],
		"CsWake":      [wake(), 3.6, false],
		"CsHands":     [hands(), 2.4, true],
		"CsLaugh":     [laugh(), 1.5, false],
		"CsGasp":      [gasp(), 1.2, false],
		"CsNod":       [nod(), 0.9, false],
		"CsHeadShake": [head_shake(), 1.0, false],
		"CsCheer":     [cheer(), 1.3, false],
		"CsSad":       [sad(), 3.0, true],
		"CsCurl":      [curl(), 2.0, true],
	}


## Which one-shots end on a pose worth holding (they stay there instead of
## dropping back to idle until the next move).
const HOLDS: Array[String] = ["CsWake"]


# ── Building blocks ──────────────────────────────────────────────────────────

const ARMS_DOWN: Dictionary = {
	"upper_arm.L": Vector3(-74, 0, 0), "upper_arm.R": Vector3(-74, 0, 0),
	"forearm.L":   Vector3(0, 0, -22), "forearm.R":   Vector3(0, 0, 22),
	"hand.L": Vector3.ZERO, "hand.R": Vector3.ZERO,
}
## Standing loose: knees soft, weight a little forward — a kid about to go.
const STAND: Dictionary = {
	"thigh.L": Vector3(-5, 0, -3), "shin.L": Vector3(9, 0, 0), "foot.L": Vector3(-2, 0, 0),
	"thigh.R": Vector3(-3, 0, 3),  "shin.R": Vector3(7, 0, 0), "foot.R": Vector3(-2, 0, 0),
	"spine": Vector3(3, 0, 0), "chest": Vector3(0, 0, 0),
	"neck": Vector3(0, 0, 0), "head": Vector3(0, 0, 0),
}


static func _m(parts: Array) -> Dictionary:
	var out: Dictionary = {}
	for p: Dictionary in parts:
		for k: String in p:
			out[k] = p[k]
	return out


## A stand with the arms down: the pose every clip leaves from and returns to.
static func _neutral() -> Dictionary:
	return _m([STAND, ARMS_DOWN])


## Mirrors a pose left <-> right (for the walk's second half).
static func _mirror(p: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k: String in p:
		var v: Vector3 = p[k]
		var other: String = k
		if k.ends_with(".L"):
			other = k.trim_suffix(".L") + ".R"
		elif k.ends_with(".R"):
			other = k.trim_suffix(".R") + ".L"
		if k.begins_with("upper_arm") or k.begins_with("hand") or k.begins_with("forearm"):
			# Elevation is shared; fore/aft swing and elbow bend flip sign
			# between the sides (R forward is +Y, L forward is -Y).
			out[other] = Vector3(v.x, -v.y, -v.z)
		elif k.begins_with("thigh"):
			out[other] = Vector3(v.x, -v.y, -v.z)
		elif k in ["spine", "chest", "neck", "head"]:
			out[other] = Vector3(v.x, -v.y, -v.z)
		else:
			out[other] = v
	return out


# ═════════════════════════════════════════════════════════════════════════════
# CLIPS
# ═════════════════════════════════════════════════════════════════════════════

## IDLE — standing, but never still: weight rocking foot to foot, a little
## bounce on the second beat, arms swinging loose off the shoulders. The life
## layer adds the tail, breath, ears and head on top.
static func idle() -> Array:
	var a: Dictionary = _m([_neutral(), {
		"thigh.L": Vector3(-7, 0, -4), "shin.L": Vector3(12, 0, 0),
		"thigh.R": Vector3(-1, 0, 3), "shin.R": Vector3(5, 0, 0),
		"spine": Vector3(3, -4, 2), "chest": Vector3(0, -3, 1),
		"upper_arm.L": Vector3(-73, 4, 0), "upper_arm.R": Vector3(-76, 6, 0),
	}])
	var b: Dictionary = _m([_neutral(), {
		"thigh.L": Vector3(-8, 0, -3), "shin.L": Vector3(16, 0, 0),
		"thigh.R": Vector3(-8, 0, 3), "shin.R": Vector3(16, 0, 0),
		"spine": Vector3(5, 0, 0),
		"upper_arm.L": Vector3(-72, -3, 0), "upper_arm.R": Vector3(-72, -3, 0),
		"forearm.L": Vector3(0, 0, -30), "forearm.R": Vector3(0, 0, 30),
	}])
	var c: Dictionary = _m([_neutral(), {
		"thigh.L": Vector3(-1, 0, -3), "shin.L": Vector3(5, 0, 0),
		"thigh.R": Vector3(-7, 0, 4), "shin.R": Vector3(12, 0, 0),
		"spine": Vector3(3, 4, -2), "chest": Vector3(0, 3, -1),
		"upper_arm.L": Vector3(-76, -6, 0), "upper_arm.R": Vector3(-73, -4, 0),
	}])
	return [[0.0, a], [0.6, b], [1.2, c], [1.8, b], [2.4, a]]


## WALK — a real walk, which the game never needed: heel strike, passing pose
## with the swing knee lifted, toe-off, arms opposite the legs. `sneak` makes it
## the creeping version: knees deep, chest low, hands up and close.
static func walk(sneak: bool) -> Array:
	var bend: float = 22.0 if sneak else 0.0
	var lean: float = 18.0 if sneak else 4.0
	var contact: Dictionary = {
		"thigh.L": Vector3(-26 - bend * 0.6, 0, -2), "shin.L": Vector3(4 + bend, 0, 0), "foot.L": Vector3(10, 0, 0),
		"thigh.R": Vector3(16 - bend * 0.4, 0, 2),   "shin.R": Vector3(14 + bend, 0, 0), "foot.R": Vector3(-16, 0, 0),
		"spine": Vector3(lean, 6, 0), "chest": Vector3(0, 4, 0),
		"neck": Vector3(-lean * 0.6, -4, 0), "head": Vector3(-lean * 0.3, -3, 0),
	}
	var down: Dictionary = {
		"thigh.L": Vector3(-16 - bend * 0.6, 0, -2), "shin.L": Vector3(16 + bend, 0, 0), "foot.L": Vector3(0, 0, 0),
		"thigh.R": Vector3(4 - bend * 0.4, 0, 2),    "shin.R": Vector3(34 + bend, 0, 0), "foot.R": Vector3(-24, 0, 0),
		"spine": Vector3(lean + 2, 3, 0), "chest": Vector3(0, 2, 0),
		"neck": Vector3(-lean * 0.6, -2, 0), "head": Vector3(-lean * 0.3, -1, 0),
	}
	var passing: Dictionary = {
		"thigh.L": Vector3(-4 - bend * 0.6, 0, -2), "shin.L": Vector3(8 + bend, 0, 0), "foot.L": Vector3(-2, 0, 0),
		"thigh.R": Vector3(-22 - bend, 0, 2),       "shin.R": Vector3(52 + bend, 0, 0), "foot.R": Vector3(-12, 0, 0),
		"spine": Vector3(lean, 0, 0), "chest": Vector3(0, 0, 0),
		"neck": Vector3(-lean * 0.6, 0, 0), "head": Vector3(-lean * 0.3, 0, 0),
	}
	var arms_a: Dictionary
	var arms_b: Dictionary
	if sneak:
		arms_a = {"upper_arm.R": Vector3(-46, 40, 0), "forearm.R": Vector3(0, 0, 105),
			"upper_arm.L": Vector3(-46, -46, 0), "forearm.L": Vector3(0, 0, -105)}
		arms_b = {"upper_arm.R": Vector3(-46, 46, 0), "forearm.R": Vector3(0, 0, 100),
			"upper_arm.L": Vector3(-46, -40, 0), "forearm.L": Vector3(0, 0, -100)}
	else:
		# Left leg forward = right arm forward (+Y), left arm back (+Y too).
		arms_a = {"upper_arm.R": Vector3(-72, 26, 0), "forearm.R": Vector3(0, 0, 34),
			"upper_arm.L": Vector3(-72, 22, 0), "forearm.L": Vector3(0, 0, -18)}
		arms_b = {"upper_arm.R": Vector3(-73, 6, 0), "forearm.R": Vector3(0, 0, 26),
			"upper_arm.L": Vector3(-73, 4, 0), "forearm.L": Vector3(0, 0, -24)}
	var k0: Dictionary = _m([contact, arms_a])
	var k1: Dictionary = _m([down, arms_a])
	var k2: Dictionary = _m([passing, arms_b])
	var L: float = 1.25 if sneak else 0.9
	var q: float = L / 4.0
	return [
		[0.0, k0], [q * 0.45, k1], [q, k2],
		[q * 2.0, _mirror(k0)], [q * 2.45, _mirror(k1)], [q * 3.0, _mirror(k2)],
		[L, k0],
	]


## BACK STEP — backing away from something: short careful steps backwards,
## chest pulled back, hands up in front as if it might come at him.
static func back_step() -> Array:
	var guard: Dictionary = {"upper_arm.R": Vector3(-38, 52, 0), "forearm.R": Vector3(0, 0, 96),
		"upper_arm.L": Vector3(-38, -52, 0), "forearm.L": Vector3(0, 0, -96),
		"spine": Vector3(-6, 0, 0), "neck": Vector3(10, 0, 0), "head": Vector3(6, 0, 0)}
	var a: Dictionary = _m([{
		"thigh.L": Vector3(12, 0, -2), "shin.L": Vector3(20, 0, 0), "foot.L": Vector3(-10, 0, 0),
		"thigh.R": Vector3(-16, 0, 2), "shin.R": Vector3(12, 0, 0), "foot.R": Vector3(4, 0, 0)}, guard])
	var b: Dictionary = _m([{
		"thigh.L": Vector3(-2, 0, -2), "shin.L": Vector3(14, 0, 0), "foot.L": Vector3(0, 0, 0),
		"thigh.R": Vector3(-14, 0, 2), "shin.R": Vector3(44, 0, 0), "foot.R": Vector3(-14, 0, 0)}, guard])
	return [[0.0, a], [0.275, b], [0.55, _mirror(a)], [0.825, _mirror(b)], [1.1, a]]


## WAVE — a big, whole-arm "HI!": up high, the hand fanning side to side three
## times with the body leaning into it, then back down.
static func wave() -> Array:
	var n: Dictionary = _neutral()
	var up: Dictionary = {"upper_arm.R": Vector3(48, 18, 0), "forearm.R": Vector3(0, 0, 34),
		"spine": Vector3(0, 0, -6), "chest": Vector3(0, -6, -3), "head": Vector3(-6, 6, 8),
		"upper_arm.L": Vector3(-70, 0, 0)}
	var l: Dictionary = _m([n, up, {"forearm.R": Vector3(0, 0, 60), "hand.R": Vector3(0, 0, 20)}])
	var r: Dictionary = _m([n, up, {"forearm.R": Vector3(0, 0, 8), "hand.R": Vector3(0, 0, -20)}])
	return [[0.0, n], [0.22, l], [0.42, r], [0.62, l], [0.82, r], [1.02, l], [1.22, r], [1.7, n]]


## PEEK — leaning in to look at something, half crouched, hands up by his
## chest, head pushed forward. Loops with a slow lean in and out.
static func peek() -> Array:
	var base: Dictionary = {
		"thigh.L": Vector3(-28, 0, -6), "shin.L": Vector3(46, 0, 0), "foot.L": Vector3(-12, 0, 0),
		"thigh.R": Vector3(-18, 0, 6), "shin.R": Vector3(40, 0, 0), "foot.R": Vector3(-14, 0, 0),
		"upper_arm.R": Vector3(-44, 48, 0), "forearm.R": Vector3(0, 0, 112),
		"upper_arm.L": Vector3(-44, -48, 0), "forearm.L": Vector3(0, 0, -112),
	}
	var a: Dictionary = _m([base, {"spine": Vector3(20, 0, 0), "chest": Vector3(4, 0, 0),
		"neck": Vector3(-16, 0, 0), "head": Vector3(-8, 0, 4)}])
	var b: Dictionary = _m([base, {"spine": Vector3(27, 4, 0), "chest": Vector3(6, 2, 0),
		"neck": Vector3(-22, -3, 0), "head": Vector3(-10, -2, -5)}])
	return [[0.0, a], [1.0, b], [2.0, a]]


## REACH — one hand stretched out toward something in front of him, the other
## held back at his chest, leaning after it. For hands on the crack's frame.
static func reach() -> Array:
	var a: Dictionary = _m([STAND, {
		"thigh.L": Vector3(-20, 0, -4), "shin.L": Vector3(20, 0, 0),
		"thigh.R": Vector3(8, 0, 4), "shin.R": Vector3(14, 0, 0), "foot.R": Vector3(-14, 0, 0),
		"spine": Vector3(14, -8, 0), "chest": Vector3(4, -6, 0),
		"neck": Vector3(-12, 6, 0), "head": Vector3(-4, 4, 0),
		"upper_arm.R": Vector3(-14, 70, 0), "forearm.R": Vector3(0, 0, 12), "hand.R": Vector3(-20, 0, 0),
		"upper_arm.L": Vector3(-56, -40, 0), "forearm.L": Vector3(0, 0, -120),
	}])
	var b: Dictionary = _m([a, {"upper_arm.R": Vector3(-10, 74, 0), "forearm.R": Vector3(0, 0, 6),
		"spine": Vector3(17, -9, 0)}])
	return [[0.0, a], [1.1, b], [2.2, a]]


## FLINCH — something startles him: a jolt back, arms snapping up in front of
## his face, knees buckling, then a slow, wary recovery.
static func flinch() -> Array:
	var n: Dictionary = _neutral()
	var hit: Dictionary = {
		"thigh.L": Vector3(-24, 0, -8), "shin.L": Vector3(44, 0, 0), "foot.L": Vector3(-10, 0, 0),
		"thigh.R": Vector3(-14, 0, 8), "shin.R": Vector3(36, 0, 0), "foot.R": Vector3(-10, 0, 0),
		"spine": Vector3(-16, 0, 0), "chest": Vector3(-6, 0, 0),
		"neck": Vector3(12, 0, 0), "head": Vector3(8, 0, 0),
		"upper_arm.R": Vector3(-22, 56, 0), "forearm.R": Vector3(0, 0, 124),
		"upper_arm.L": Vector3(-22, -56, 0), "forearm.L": Vector3(0, 0, -124),
	}
	var hold: Dictionary = _m([hit, {"spine": Vector3(-8, 0, 0), "neck": Vector3(6, 0, 0)}])
	return [[0.0, n], [0.07, hit], [0.45, hold], [1.0, n]]


## COWER — curled up small, arms wrapped round himself, head down. Loops with a
## shallow shaky breath; CutsceneActing's tremble does the shaking.
static func cower() -> Array:
	var a: Dictionary = {
		"thigh.L": Vector3(-74, 0, -10), "shin.L": Vector3(124, 0, 0), "foot.L": Vector3(-30, 0, 0),
		"thigh.R": Vector3(-70, 0, 10), "shin.R": Vector3(120, 0, 0), "foot.R": Vector3(-30, 0, 0),
		"spine": Vector3(34, 0, 0), "chest": Vector3(10, 0, 0),
		"neck": Vector3(6, 0, 0), "head": Vector3(14, 0, 0),
		"upper_arm.R": Vector3(-46, 64, 0), "forearm.R": Vector3(0, 0, 128),
		"upper_arm.L": Vector3(-46, -64, 0), "forearm.L": Vector3(0, 0, -128),
	}
	var b: Dictionary = _m([a, {"spine": Vector3(31, 0, 0), "head": Vector3(10, 4, 0)}])
	return [[0.0, a], [0.7, b], [1.4, a]]


## EXCITED — can't keep still: bouncing on his toes, fists pumping, head bopping.
static func excited() -> Array:
	var up: Dictionary = {
		"thigh.L": Vector3(-4, 0, -4), "shin.L": Vector3(6, 0, 0), "foot.L": Vector3(-14, 0, 0),
		"thigh.R": Vector3(-4, 0, 4), "shin.R": Vector3(6, 0, 0), "foot.R": Vector3(-14, 0, 0),
		"spine": Vector3(-4, 0, 0), "neck": Vector3(-6, 0, 0), "head": Vector3(-4, 0, 0),
		"upper_arm.R": Vector3(-30, 44, 0), "forearm.R": Vector3(0, 0, 110),
		"upper_arm.L": Vector3(-30, -44, 0), "forearm.L": Vector3(0, 0, -110),
	}
	var down: Dictionary = {
		"thigh.L": Vector3(-26, 0, -4), "shin.L": Vector3(46, 0, 0), "foot.L": Vector3(-6, 0, 0),
		"thigh.R": Vector3(-26, 0, 4), "shin.R": Vector3(46, 0, 0), "foot.R": Vector3(-6, 0, 0),
		"spine": Vector3(10, 0, 0), "neck": Vector3(4, 0, 0), "head": Vector3(8, 0, 0),
		"upper_arm.R": Vector3(-56, 30, 0), "forearm.R": Vector3(0, 0, 124),
		"upper_arm.L": Vector3(-56, -30, 0), "forearm.L": Vector3(0, 0, -124),
	}
	return [[0.0, up], [0.25, down], [0.5, up]]


## LOOK AROUND — where am I? A look one way, a longer look the other, the body
## following the head round, then back.
static func look_around() -> Array:
	var n: Dictionary = _neutral()
	var l: Dictionary = _m([n, {"spine": Vector3(2, 14, 0), "chest": Vector3(0, 8, 0),
		"neck": Vector3(-4, 26, 0), "head": Vector3(-4, 18, 6)}])
	var r: Dictionary = _m([n, {"spine": Vector3(2, -16, 0), "chest": Vector3(0, -10, 0),
		"neck": Vector3(-8, -28, 0), "head": Vector3(-6, -20, -6),
		"thigh.L": Vector3(-2, 0, -3), "thigh.R": Vector3(-8, 0, 3), "shin.R": Vector3(14, 0, 0)}])
	return [[0.0, n], [0.35, l], [0.9, l], [1.3, r], [2.0, r], [2.6, n]]


## THINK — one hand at his chin, the other arm across his tummy, head tipped
## and eyes up. Loops with a small rock.
static func think() -> Array:
	var a: Dictionary = _m([STAND, {
		"upper_arm.R": Vector3(-56, 58, 0), "forearm.R": Vector3(0, 0, 142), "hand.R": Vector3(10, 0, 0),
		"upper_arm.L": Vector3(-68, -36, 0), "forearm.L": Vector3(0, 0, -104),
		"spine": Vector3(2, -4, 0), "neck": Vector3(-6, 6, 6), "head": Vector3(-8, 4, 10),
	}])
	var b: Dictionary = _m([a, {"neck": Vector3(-8, -2, 9), "head": Vector3(-10, -3, 13), "spine": Vector3(3, 2, 0)}])
	return [[0.0, a], [1.3, b], [2.6, a]]


## SHRUG — shoulders up, palms out, head tipped: "I dunno!"
static func shrug() -> Array:
	var n: Dictionary = _neutral()
	var s: Dictionary = _m([n, {
		"upper_arm.R": Vector3(-56, 26, 0), "forearm.R": Vector3(0, 0, 84), "hand.R": Vector3(0, -50, 0),
		"upper_arm.L": Vector3(-56, -26, 0), "forearm.L": Vector3(0, 0, -84), "hand.L": Vector3(0, 50, 0),
		"spine": Vector3(-4, 0, 0), "chest": Vector3(-4, 0, 0), "neck": Vector3(4, 0, 10), "head": Vector3(0, 0, 10),
	}])
	return [[0.0, n], [0.22, s], [0.8, s], [1.3, n]]


## POINT — arm out straight at something ahead, body turning after it.
static func point() -> Array:
	var n: Dictionary = _neutral()
	var p: Dictionary = _m([n, {
		"upper_arm.R": Vector3(-6, 82, 0), "forearm.R": Vector3(0, 0, 4), "hand.R": Vector3(0, 0, 0),
		"spine": Vector3(4, -10, 0), "chest": Vector3(0, -6, 0), "neck": Vector3(-4, 8, 0),
		"thigh.L": Vector3(-14, 0, -4), "shin.L": Vector3(10, 0, 0),
	}])
	return [[0.0, n], [0.2, p], [1.4, p], [1.8, n]]


## PROUD — hands on hips, chest out, chin up.
static func proud() -> Array:
	var a: Dictionary = _m([STAND, {
		"thigh.L": Vector3(-2, 0, -9), "thigh.R": Vector3(-2, 0, 9),
		"upper_arm.R": Vector3(-44, -22, 0), "forearm.R": Vector3(0, 0, 104),
		"upper_arm.L": Vector3(-44, 22, 0), "forearm.L": Vector3(0, 0, -104),
		"spine": Vector3(-8, 0, 0), "chest": Vector3(-4, 0, 0), "neck": Vector3(-6, 0, 0), "head": Vector3(-6, 0, 0),
	}])
	var b: Dictionary = _m([a, {"spine": Vector3(-10, 3, 0), "head": Vector3(-8, -4, 3)}])
	return [[0.0, a], [1.2, b], [2.4, a]]


## SKID — stopping hard from a run: lead leg braced out in front, body thrown
## back, arms flung back for balance, then catching himself upright.
static func skid() -> Array:
	var brace: Dictionary = {
		"thigh.L": Vector3(-46, 0, -6), "shin.L": Vector3(12, 0, 0), "foot.L": Vector3(14, 0, 0),
		"thigh.R": Vector3(18, 0, 6), "shin.R": Vector3(70, 0, 0), "foot.R": Vector3(-24, 0, 0),
		"spine": Vector3(-14, 8, 0), "chest": Vector3(-6, 4, 0), "neck": Vector3(10, 0, 0), "head": Vector3(6, 0, 0),
		"upper_arm.R": Vector3(8, -38, 0), "forearm.R": Vector3(0, 0, 20),
		"upper_arm.L": Vector3(8, 38, 0), "forearm.L": Vector3(0, 0, -20),
	}
	var catch_: Dictionary = _m([_neutral(), {"spine": Vector3(12, 0, 0), "thigh.L": Vector3(-14, 0, -4),
		"shin.L": Vector3(24, 0, 0), "upper_arm.R": Vector3(-50, 30, 0), "upper_arm.L": Vector3(-50, -30, 0)}])
	return [[0.0, brace], [0.4, brace], [0.65, catch_], [0.9, _neutral()]]


## WAKE — being born: curled tight in a ball, uncurling, rising up onto his
## feet, ending on his hands held out in front of him, looking down at them.
static func wake() -> Array:
	var ball: Dictionary = _m([curl_pose(), {}])
	var half: Dictionary = {
		"thigh.L": Vector3(-56, 0, -8), "shin.L": Vector3(96, 0, 0), "foot.L": Vector3(-24, 0, 0),
		"thigh.R": Vector3(-52, 0, 8), "shin.R": Vector3(92, 0, 0), "foot.R": Vector3(-24, 0, 0),
		"spine": Vector3(26, 0, 0), "chest": Vector3(6, 0, 0), "neck": Vector3(-10, 0, 0), "head": Vector3(-6, 0, 0),
		"upper_arm.R": Vector3(-70, 30, 0), "forearm.R": Vector3(0, 0, 60),
		"upper_arm.L": Vector3(-70, -30, 0), "forearm.L": Vector3(0, 0, -60),
	}
	var up: Dictionary = _m([STAND, hands_pose(0.0)])
	return [[0.0, ball], [0.9, ball], [1.9, half], [2.9, up], [3.6, up]]


static func curl_pose() -> Dictionary:
	return {
		"thigh.L": Vector3(-96, 0, -6), "shin.L": Vector3(138, 0, 0), "foot.L": Vector3(-36, 0, 0),
		"thigh.R": Vector3(-94, 0, 6), "shin.R": Vector3(136, 0, 0), "foot.R": Vector3(-36, 0, 0),
		"spine": Vector3(46, 0, 0), "chest": Vector3(18, 0, 0), "neck": Vector3(16, 0, 0), "head": Vector3(18, 0, 0),
		"upper_arm.R": Vector3(-52, 70, 0), "forearm.R": Vector3(0, 0, 132),
		"upper_arm.L": Vector3(-52, -70, 0), "forearm.L": Vector3(0, 0, -132),
	}


## CURL — the unborn ball, held (the energy before he is quite there).
static func curl() -> Array:
	var a: Dictionary = curl_pose()
	var b: Dictionary = _m([a, {"spine": Vector3(43, 0, 0), "head": Vector3(15, 0, 0)}])
	return [[0.0, a], [1.0, b], [2.0, a]]


## Hands out in front, palms up, looking down at them. `k` turns them over.
static func hands_pose(k: float) -> Dictionary:
	return {
		"upper_arm.R": Vector3(-46, 44, 0), "forearm.R": Vector3(0, 0, 66), "hand.R": Vector3(0, -40 + 50 * k, 0),
		"upper_arm.L": Vector3(-46, -44, 0), "forearm.L": Vector3(0, 0, -66), "hand.L": Vector3(0, 40 - 50 * k, 0),
		"spine": Vector3(8, 0, 0), "neck": Vector3(16, 0, 0), "head": Vector3(16, 0, 6 - 12 * k),
	}


## HANDS — staring at his own hands, turning them over: what ARE these?
static func hands() -> Array:
	var a: Dictionary = _m([STAND, hands_pose(0.0)])
	var b: Dictionary = _m([STAND, hands_pose(1.0)])
	return [[0.0, a], [1.2, b], [2.4, a]]


## LAUGH — head thrown back, hands at his belly, shoulders bouncing.
static func laugh() -> Array:
	var n: Dictionary = _neutral()
	var base: Dictionary = {
		"upper_arm.R": Vector3(-66, 34, 0), "forearm.R": Vector3(0, 0, 96),
		"upper_arm.L": Vector3(-66, -34, 0), "forearm.L": Vector3(0, 0, -96),
	}
	var a: Dictionary = _m([n, base, {"spine": Vector3(-12, 0, 0), "chest": Vector3(-6, 0, 0), "neck": Vector3(-14, 0, 0), "head": Vector3(-10, 0, 4)}])
	var b: Dictionary = _m([n, base, {"spine": Vector3(-5, 0, 0), "chest": Vector3(-2, 0, 0), "neck": Vector3(-8, 0, 0), "head": Vector3(-6, 0, -3)}])
	return [[0.0, n], [0.18, a], [0.34, b], [0.5, a], [0.66, b], [0.82, a], [0.98, b], [1.5, n]]


## GASP — a sharp breath in: rising and leaning back, both hands flying up to
## his mouth.
static func gasp() -> Array:
	var n: Dictionary = _neutral()
	var g: Dictionary = _m([n, {
		"upper_arm.R": Vector3(-34, 58, 0), "forearm.R": Vector3(0, 0, 146),
		"upper_arm.L": Vector3(-34, -58, 0), "forearm.L": Vector3(0, 0, -146),
		"spine": Vector3(-12, 0, 0), "chest": Vector3(-8, 0, 0), "neck": Vector3(-4, 0, 0), "head": Vector3(-6, 0, 0),
		"foot.L": Vector3(-12, 0, 0), "foot.R": Vector3(-12, 0, 0),
	}])
	return [[0.0, n], [0.09, g], [0.75, g], [1.2, n]]


static func nod() -> Array:
	var n: Dictionary = _neutral()
	return [[0.0, n], [0.18, _m([n, {"neck": Vector3(12, 0, 0), "head": Vector3(12, 0, 0)}])],
		[0.36, _m([n, {"neck": Vector3(-3, 0, 0), "head": Vector3(-4, 0, 0)}])],
		[0.54, _m([n, {"neck": Vector3(10, 0, 0), "head": Vector3(10, 0, 0)}])], [0.9, n]]


static func head_shake() -> Array:
	var n: Dictionary = _neutral()
	var l: Dictionary = _m([n, {"neck": Vector3(4, 18, 0), "head": Vector3(4, 14, 0)}])
	var r: Dictionary = _m([n, {"neck": Vector3(4, -18, 0), "head": Vector3(4, -14, 0)}])
	return [[0.0, n], [0.15, l], [0.32, r], [0.49, l], [0.66, r], [1.0, n]]


## CHEER — both arms flung up, chest open, up on his toes.
static func cheer() -> Array:
	var n: Dictionary = _neutral()
	var c: Dictionary = _m([n, {
		"upper_arm.R": Vector3(62, 10, 0), "forearm.R": Vector3(0, 0, 24),
		"upper_arm.L": Vector3(62, -10, 0), "forearm.L": Vector3(0, 0, -24),
		"spine": Vector3(-10, 0, 0), "chest": Vector3(-6, 0, 0), "neck": Vector3(-10, 0, 0), "head": Vector3(-8, 0, 0),
		"foot.L": Vector3(-24, 0, 0), "foot.R": Vector3(-24, 0, 0),
	}])
	var crouch: Dictionary = _m([n, {"thigh.L": Vector3(-24, 0, -4), "shin.L": Vector3(44, 0, 0),
		"thigh.R": Vector3(-24, 0, 4), "shin.R": Vector3(44, 0, 0), "spine": Vector3(14, 0, 0),
		"upper_arm.R": Vector3(-60, -20, 0), "upper_arm.L": Vector3(-60, 20, 0)}])
	return [[0.0, n], [0.18, crouch], [0.34, c], [0.9, c], [1.3, n]]


## SAD — slumped: head hung, shoulders rolled forward, arms dead at his sides.
static func sad() -> Array:
	var a: Dictionary = _m([STAND, ARMS_DOWN, {
		"spine": Vector3(16, 0, 0), "chest": Vector3(8, 0, 0), "neck": Vector3(14, 0, 0), "head": Vector3(14, 0, 4),
		"upper_arm.R": Vector3(-80, 12, 0), "upper_arm.L": Vector3(-80, -12, 0),
		"forearm.R": Vector3(0, 0, 10), "forearm.L": Vector3(0, 0, -10),
	}])
	var b: Dictionary = _m([a, {"head": Vector3(16, -4, 2), "spine": Vector3(17, 0, 0)}])
	return [[0.0, a], [1.5, b], [3.0, a]]
