extends Node3D
class_name Cutscene

## Plays one cutscene written in data/cutscenes/<id>.txt (see CutsceneScript.gd
## and data/cutscenes/HOW_TO_WRITE.txt), then moves on to the scene that was
## waiting for it — the level, or back to the story map.
##
## Run.cutscene_id says which one, Run.cutscene_then where to go after. Story
## mode decides when (StoryMap: "before_<level>" when a level is entered,
## "after_<level>" when one is cleared, each once — Save.has_seen_cutscene).
##
## The stage: a setting (the rift's inside, or the city at a level's rift),
## named marks to stand on (left, center, right, back, front, ...), the cast
## (Meeko is the real in-game model with his fur and poses; anyone else is a
## stand-in figure until their model exists — Anne picks up assets/Anne.glb by
## herself the moment it is there), a camera with named shots, and speech
## bubbles. Press to continue a line; hold Esc / B / Start to skip.

const SCRIPT_DIR: String = "res://data/cutscenes/"
const CITY_SCENE: String = "res://scenes/story/CalderCity.tscn"
const MAP_JSON: String = "res://data/story/story_map.json"
const SKIP_HOLD_S: float = 0.8
const LETTERBOX: float = 0.075

## Where people can stand, in stage space. The camera's default side is +Z, so
## "front" is nearer the camera and "back" further away.
const MARKS: Dictionary = {
	"center": Vector3(0, 0, 0), "middle": Vector3(0, 0, 0),
	"left": Vector3(-2.4, 0, 0), "right": Vector3(2.4, 0, 0),
	"far_left": Vector3(-5.0, 0, 0), "far_right": Vector3(5.0, 0, 0),
	"back": Vector3(0, 0, -4.0), "front": Vector3(0, 0, 2.2),
	"back_left": Vector3(-2.4, 0, -3.5), "back_right": Vector3(2.4, 0, -3.5),
	"offscreen_left": Vector3(-11, 0, 0), "offscreen_right": Vector3(11, 0, 0),
	# Far down the track, behind the stage: running off into the distance.
	"distance": Vector3(0, 0, -45),
}
## "MEEKO does ..." — friendly names for his clips.
const MEEKO_CLIPS: Dictionary = {
	# Cutscene acting (CutscenePoses.gd).
	"idle": "CsIdle", "walk": "CsWalk", "sneak": "CsSneak", "backstep": "CsBackStep",
	"wave": "CsWave", "peek": "CsPeek", "reach": "CsReach", "flinch": "CsFlinch",
	"startle": "CsFlinch", "cower": "CsCower", "crouch": "CsCower", "duck": "CsCower",
	"excited": "CsExcited", "bounce": "CsExcited", "lookaround": "CsLookAround",
	"look_around": "CsLookAround", "think": "CsThink", "shrug": "CsShrug", "point": "CsPoint",
	"proud": "CsProud", "skid": "CsSkid", "wake": "CsWake", "hands": "CsHands",
	"laugh": "CsLaugh", "gasp": "CsGasp", "nod": "CsNod", "no": "CsHeadShake",
	"headshake": "CsHeadShake", "cheer": "CsCheer", "sad": "CsSad", "curl": "CsCurl",
	# Gameplay moves.
	"run": "Run", "jump": "Jump", "hop": "JumpRise", "float": "JumpAir",
	"land": "JumpLand", "roll": "Roll", "slide": "Slide",
	"charge": "SmashCharge", "brace": "SmashCharge", "shoulder": "SmashShoulder",
	"burst": "SmashBurst", "punch": "SmashBurst", "grind": "Grind", "pump": "DescentPump",
	"walljump": "WallJumpA",
}
## Name-tag and bubble rim colours. Anyone not listed gets one from their name.
const VOICES: Dictionary = {
	"meeko": Color(0.85, 0.35, 1.0),
	"anne": Color(0.25, 0.75, 1.0),
}

var _script: CutsceneScript = null
## Cutscene sound (CutsceneSfx.gd): every effect, voice and ambience.
var _sfx: CutsceneSfx = null
## When the last big hit played, so a [flash] right after a burst doesn't
## stack a second bang on it.
var _last_big_ms: int = -10000
## The line being typed: its style, and how many letters have had a blip.
var _say_style: String = "say"
var _typed: int = 0
## The script line being played (for tracking down a slow moment).
var _cur_line: int = 0
## Everything that belongs to the current place (environment, city, stage,
## people), so [cut to ...] can throw it away and build the next one.
var _set: Node3D = null
var _stage: Node3D = null
# The crack: a tear in the rift that shows the still world, and that world.
var _crack: Node3D = null
var _crack_mark: String = "back"
## Where the crack stands on the stage (it can drift: [crack moves back]).
var _crack_pos: Vector3 = Vector3(0, 0, -4)
var _outside_vp: SubViewport = null
var _outside_stage: Node3D = null
var _outside_cam: Camera3D = null
var _outside_place: String = "level_1"
var _cam: Camera3D = null
var _actors: Dictionary = {}     # name -> {root, anim, head, voice, kind}
var _orbit: Dictionary = {}      # {target, angle} while an orbit shot runs
var _shake: float = 0.0
## The rift's neon (track strips, arches, cubes, rings): [lights off] hides it,
## [lights on] wakes it up from near to far.
var _glow_bits: Array[Node3D] = []
var _ui: CanvasLayer = null
var _fade: ColorRect = null
var _flash: ColorRect = null
var _bars: Array[ColorRect] = []
var _bubble: SpeechBubble = null
var _prompt: Label = null
var _skip_lbl: Label = null
var _skip_bar: ColorRect = null
var _notes: Label = null
var _speaker: String = ""
var _advance: bool = false
var _skip_t: float = 0.0
var _skipping: bool = false
var _done: bool = false
var _music: AudioStreamPlayer = null
var _rifts: Array[Node3D] = []
var _s: float = 1.0


static func path_of(id: String) -> String:
	return SCRIPT_DIR + id + ".txt"


static func exists(id: String) -> bool:
	return FileAccess.file_exists(path_of(id))


func _ready() -> void:
	_s = UiStyle.scale_for(get_viewport().get_visible_rect().size)
	var id: String = String(Run.get("cutscene_id"))
	_script = CutsceneScript.load_file(path_of(id))
	if _script.outside != "":
		_outside_place = _script.outside
	_sfx = CutsceneSfx.new()
	_sfx.name = "Sfx"
	add_child(_sfx)
	_build_ui()
	_build_stage()
	_build_camera()
	if not _script.errors.is_empty() and OS.has_feature("editor"):
		_notes.text = "\n".join(_script.errors)
	_fade.color.a = 1.0
	_run()


# ══════════════════════════════════════════════════════════════════════════════
#  Running the script
# ══════════════════════════════════════════════════════════════════════════════

func _run() -> void:
	await _warm_up()
	# Opens on black unless the script fades in itself: give it a short default.
	var first_is_fade: bool = not _script.steps.is_empty() and String(_script.steps[0]["kind"]) == "fade"
	if not first_is_fade:
		_tween_fade(0.0, 0.6)
	for st: Dictionary in _script.steps:
		if _skipping or not is_inside_tree():
			break
		_cur_line = int(st.get("line", 0))
		var together: bool = bool(st.get("together", false))
		if together:
			_do(st)   # starts; the next step runs alongside it
		else:
			await _do(st)
	_finish()


func _do(st: Dictionary) -> void:
	match String(st["kind"]):
		"say":
			await _say(st)
		"wait":
			await _wait(float(st["secs"]))
		"fade":
			var d: String = String(st["dir"])
			await _tween_fade(1.0 if d == "out" else 0.0, float(st["secs"]))
		"flash":
			if Time.get_ticks_msec() - _last_big_ms > 500:
				_sfx.play("flash", -5.0)
			_flash.color.a = 0.85 * maxf(GameConfig.flash_scale(), 0.3)
			create_tween().tween_property(_flash, "color:a", 0.0, 0.5)
		"shake":
			_shake = maxf(_shake, float(st["amount"]))
			_sfx.play("rumble", lerpf(-16.0, -8.0, clampf(float(st["amount"]) / 2.0, 0.0, 1.0)))
		"camera":
			await _camera(st)
		"rift":
			_rift(String(st["what"]), String(st["at"]))
			await _wait(0.5)
		"lights":
			await _lights(String(st["what"]) != "off")
		"name":
			var nwho: String = String(st["who"])
			_named_here.append(nwho)
			if not bool(Run.get("cutscene_rewatch")):
				Save.set_named(nwho)
		"scanner":
			# Anne's reader going wild: rapid alarm beeps, the screen flashing.
			for fa: Dictionary in _actors.values():
				var ff: AnneFigure = fa.get("figure", null)
				if ff != null:
					ff.spike()
			_sfx.play("scan_alarm", -6.0)
		"energy":
			await _gather(String(st["at"]))
		"crack":
			var cwhat: String = String(st["what"])
			if cwhat.begins_with("close"):
				_close_crack(false)
			elif st.has("move"):
				await _move_crack(st)
			else:
				await _open_crack(String(st["at"]), cwhat in ["is", "stays", "already"])
		"cut":
			await _cut_to(String(st["place"]), String(st["arg"]))
		"music":
			_set_music(String(st["what"]))
		"act":
			await _act(st)
		"note":
			pass


func _wait(secs: float) -> void:
	var t: float = 0.0
	while t < secs and not _skipping and is_inside_tree():
		await get_tree().process_frame
		t += get_process_delta_time()


# ── Dialogue ────────────────────────────────────────────────────────────────

func _say(st: Dictionary) -> void:
	var who: String = String(st["who"])
	_speaker = who
	var voice: Color = _voice(who)
	_bubble.show_line(_display_name(who), String(st["text"]), String(st["style"]), voice)
	_say_style = String(st["style"])
	_typed = 0
	_sfx.play("bubble_pop", -11.0, randf_range(0.95, 1.05))
	var a: Dictionary = _actors.get(who, {})
	var talker: CutsceneActing = a.get("acting", null)
	var talker_fig: AnneFigure = a.get("figure", null)
	if not a.is_empty() and a.has("anim") and talker == null and not a.has("figure"):
		_talk_pulse(a)
	# Whoever isn't speaking turns their head to whoever is.
	for other: String in _actors:
		var oa: Dictionary = _actors[other]
		var oact: Object = oa.get("acting", oa.get("figure", null))
		if other != who and oact != null and not a.is_empty() and (a["root"] as Node3D).visible \
				and bool(oa.get("outside", false)) == bool(a.get("outside", false)):
			_aim_head(oact, who)
	_advance = false
	while not _skipping and is_inside_tree():
		if talker != null:
			talker.talking = not _bubble.is_done()
		if talker_fig != null:
			talker_fig.talking = not _bubble.is_done()
		_prompt.visible = _bubble.is_done()
		if _advance:
			_advance = false
			if _bubble.is_done():
				_sfx.play("advance", -14.0)
				break
			_bubble.finish()
		await get_tree().process_frame
	_prompt.visible = false
	if talker != null:
		talker.talking = false
	if talker_fig != null:
		talker_fig.talking = false
	_bubble.hide_bubble()
	_speaker = ""


## A little bob on whoever is talking, so the bubble reads as coming from them.
var _beep_t: float = 0.0


## While Anne holds her reader it ticks over quietly, like it's listening.
func _scanner_beeps(delta: float) -> void:
	for fa: Dictionary in _actors.values():
		var ff: AnneFigure = fa.get("figure", null)
		if ff != null and ff.prop == "scanner" and (fa["root"] as Node3D).visible:
			_beep_t -= delta
			if _beep_t <= 0.0:
				_beep_t = 1.6
				_sfx.play("scan_beep", -18.0, randf_range(0.98, 1.02))
			return


## The voices: a syllable blip every couple of letters as a line types, in the
## speaker's voice (Meeko high and bouncy, Anne lower and rounder), breathy for
## a whisper, a soft bloop for a thought, louder and higher for a shout.
func _babble() -> void:
	if _speaker == "" or _bubble == null:
		return
	var lbl: Label = _bubble.get("_text") as Label
	if lbl == null or lbl.visible_characters < 0:
		_typed = 999999
		return
	var shown: int = lbl.visible_characters
	if shown <= _typed:
		return
	var text: String = lbl.text
	var voice: String = _speaker if _speaker in ["meeko", "anne"] else "other"
	var db: float = -9.0
	var pitch: float = 1.0
	match _say_style:
		"shout":
			db = -5.0
			pitch = 1.12
		"whisper":
			voice = "whisper"
			db = -12.0
		"think":
			voice = "think"
			db = -13.0
	for i in range(_typed, mini(shown, text.length())):
		var ch: String = text[i]
		# A syllable on every other letter; nothing on spaces and punctuation.
		if ch.to_lower() != ch.to_upper() and i % 2 == 0:
			_sfx.play("blip_%s_%d" % [voice, randi() % (4 if voice in ["whisper", "think"] else 6)],
				db, pitch * randf_range(0.93, 1.1))
	_typed = shown


## Running rings round someone: fast laps at a steady radius, leaning into
## the turn (his tail swings out from the turning on its own), footsteps and a
## whoosh each time round. Whoever is in the middle turns their head, and
## slowly their body, to try to keep up with him.
func _circle(a: Dictionary, target: String, laps: float) -> void:
	var root: Node3D = a["root"]
	var center: Vector3 = _mark(target)
	var mid: Dictionary = {}
	if _actors.has(target):
		mid = _actors[target]
		center = (mid["root"] as Node3D).position
	const R: float = 1.7
	const SPEED: float = 6.5
	var omega: float = SPEED / R
	if not root.visible:
		root.visible = true
	# Join the circle at the nearest point, running.
	var off: Vector3 = root.position - center
	off.y = 0.0
	if off.length() < 0.1:
		off = Vector3(0, 0, R)
	var theta: float = atan2(off.x, off.z)
	var entry: Vector3 = center + Vector3(sin(theta), 0, cos(theta)) * R
	await _move(a, entry, true, SPEED)
	a["circling"] = true
	a["circle_busy"] = true
	_play(a, "run", 1.45)
	var travelled: float = 0.0
	var step_t: float = 0.0
	var lap_mark: float = 0.0
	var mid_root: Node3D = mid.get("root", null)
	var mid_look: Object = mid.get("acting", mid.get("figure", null))
	while is_inside_tree() and bool(a.get("circling", false)):
		var dt: float = get_process_delta_time()
		theta += omega * dt
		travelled += omega * dt
		root.position = center + Vector3(sin(theta), 0, cos(theta)) * R
		# Facing along the circle (anticlockwise seen from above).
		root.rotation.y = atan2(cos(theta), -sin(theta))
		step_t -= dt
		if step_t <= 0.0:
			step_t = 0.14
			_sfx.play("step_city_%d" % (randi() % 3) if _city_rift != null else "step_rift_%d" % (randi() % 5),
				-9.0, randf_range(0.95, 1.1))
		if travelled - lap_mark >= TAU:
			lap_mark = travelled
			_sfx.play("whoosh_cut", -12.0, randf_range(1.2, 1.4))
		# The one in the middle tries to keep him in sight.
		if mid_root != null and is_instance_valid(mid_root):
			var to: Vector3 = root.position - mid_root.position
			var want: float = atan2(to.x, to.z)
			mid_root.rotation.y += clampf(wrapf(want - mid_root.rotation.y, -PI, PI), -2.2 * dt, 2.2 * dt)
			if mid_look != null:
				mid_look.call("look_at_point", root.global_position + Vector3(0, float(a.get("height", 1.5)) * 0.9, 0))
		if laps > 0.0 and travelled >= laps * TAU:
			break
		await get_tree().process_frame
	a["circling"] = false
	a["circle_busy"] = false
	_play(a, "idle")


## Footfalls for a move: in the rift every step is a soft note (everything there
## is music); in the city it's a plain foot on pavement. Nothing for someone out
## in the still world beyond a crack.
func _footsteps(a: Dictionary, dur: float, speed: float, soft: bool) -> void:
	if bool(a.get("outside", false)):
		return
	# Musical steps only in his own rift; anywhere else, plain footfalls.
	var city: bool = _city_rift != null or not _rift_home
	var per_sec: float
	if speed < 3.0:
		per_sec = 2.1 * clampf(speed / 1.7, 0.55, 1.5)
	else:
		per_sec = 3.4 + (speed - 5.0) * 0.22
	var gap: float = 1.0 / maxf(per_sec, 0.5)
	var db: float = -14.0 if soft else (-8.0 if speed < 3.0 else -6.0)
	var t: float = gap * 0.35
	await get_tree().create_timer(gap * 0.35).timeout
	var k: int = randi() % 5
	while t < dur and is_inside_tree():
		if city:
			_sfx.play("step_city_%d" % (randi() % 3), db, randf_range(0.92, 1.08))
		else:
			# A little melody, not random noise: walk up and down the scale.
			k = clampi(k + (1 if randf() < 0.5 else -1), 0, 4)
			_sfx.play("step_rift_%d" % k, db - 2.0, 1.0)
			# ...and the rift answers every step with light.
			if a.has("acting"):
				_rift_step((a["root"] as Node3D).global_position, k, 0.45 if soft else 1.0)
		await get_tree().create_timer(gap).timeout
		t += gap


## Points a rigged character's head at a name ("anne", "crack", "camera") or a
## mark, at head height.
func _aim_head(act: Object, tgt: String) -> void:
	var p: Vector3
	if tgt == "camera":
		p = _cam.global_position
	elif _actors.has(tgt):
		var ta: Dictionary = _actors[tgt]
		var tr: Node3D = ta["root"]
		p = tr.global_position + Vector3(0, float(ta.get("height", 1.7)) * 0.92, 0)
	elif tgt == "crack":
		p = _stage.to_global(_crack_pos + Vector3(0, 1.6, 0))
	elif _is_place(tgt):
		p = _stage.to_global(_mark(tgt) + Vector3(0, 1.3, 0))
	else:
		act.look_forward()
		return
	act.look_at_point(p)


func _talk_pulse(a: Dictionary) -> void:
	var r: Node3D = a["root"]
	var body: Node3D = r.get_child(0) as Node3D
	if body == null:
		return
	var tw: Tween = create_tween()
	tw.tween_property(body, "scale", Vector3(1.0, 1.04, 1.0), 0.12)
	tw.tween_property(body, "scale", Vector3.ONE, 0.18)


## Names the story hasn't given yet. Meeko doesn't have one until he and Anne
## pick it together, so until then his bubbles say "????".
const UNNAMED: Array[String] = ["meeko"]
## Named during this scene (counts even when rewatching, without saving).
var _named_here: Array[String] = []


func _display_name(who: String) -> String:
	if who in UNNAMED and not Save.is_named(who) and not who in _named_here:
		return "????"
	return who


func _voice(who: String) -> Color:
	if VOICES.has(who):
		return VOICES[who]
	return Color.from_hsv(fposmod(float(who.hash() % 1000) / 1000.0, 1.0), 0.6, 1.0)


# ── Stage directions for characters ─────────────────────────────────────────

func _act(st: Dictionary) -> void:
	var who: String = String(st["who"])
	var verb: String = String(st["verb"])
	var args: PackedStringArray = st["args"]
	# "outside": they are in the still world seen through the crack.
	var outside: bool = args.has("outside")
	if outside:
		var trimmed: PackedStringArray = []
		for x: String in args:
			if x != "outside":
				trimmed.append(x)
		args = trimmed
	var a: Dictionary = _actor(who, outside)
	var root: Node3D = a["root"]
	match verb:
		"appears", "appear", "spawns", "is", "stands":
			var at: Vector3 = _mark(args[0] if args.size() > 0 else "center")
			root.position = at
			root.visible = true
			_face_camera(root)
			if verb.begins_with("appear") or verb == "spawns":
				_sparkle(root.global_position + Vector3(0, 1.0, 0), _voice(who))
				var body: Node3D = root.get_child(0) as Node3D
				body.scale = Vector3.ONE * 0.05
				var tw: Tween = create_tween()
				tw.tween_property(body, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
				await tw.finished
		"forms", "form", "materializes", "materialises":
			# [meeko forms at center curled]: made out of light, feet first,
			# up to the top of his head (see LightForm.gd).
			await _form(a, args)
		"disappears", "vanishes":
			_sparkle(root.global_position + Vector3(0, 1.0, 0), _voice(who))
			var body2: Node3D = root.get_child(0) as Node3D
			var tw2: Tween = create_tween()
			tw2.tween_property(body2, "scale", Vector3.ONE * 0.05, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
			await tw2.finished
			root.visible = false
			body2.scale = Vector3.ONE
		"walks", "walk", "runs", "run", "goes":
			var fast: bool = verb.begins_with("run") or args.has("fast")
			var rel: Variant = _relative_target(root, args)
			# "walks back 5": five metres further away from where they are now.
			if rel != null:
				root.visible = true
				await _move(a, rel as Vector3, fast)
			# "walks right to left": from one mark to another, showing them if
			# they were hidden (someone passing by).
			elif args.size() > 1 and _is_place(args[0]) and _is_place(args[1]):
				root.position = _mark(args[0])
				root.visible = true
				await _move(a, _mark(args[1]), fast)
			else:
				if not root.visible:
					root.visible = true
				await _move(a, _mark(args[0] if args.size() > 0 else "center"), fast)

		"enters", "comes":
			var side: String = args[0] if args.size() > 0 else "right"
			var to: String = args[1] if args.size() > 1 else (side if MARKS.has(side) else "center")
			root.position = _mark("offscreen_" + side) if MARKS.has("offscreen_" + side) else _mark("offscreen_right")
			root.visible = true
			await _move(a, _mark(to), args.has("running") or args.has("run"))
		"circles", "laps", "orbits":
			# [meeko circles anne] & — round and round someone until
			# [meeko stops]. [meeko circles anne 3] does three laps and moves on.
			var who2: String = args[0] if args.size() > 0 else "center"
			var laps: float = float(args[1]) if args.size() > 1 and args[1].is_valid_float() else -1.0
			await _circle(a, who2, laps)
		"stops", "halts", "freezes":
			# Ends a [circles] (he skids to a stop where he is).
			a["circling"] = false
			while bool(a.get("circle_busy", false)) and is_inside_tree():
				await get_tree().process_frame
		"holds", "takes", "raises":
			# [anne holds scanner] / [anne holds flask]
			var hf: AnneFigure = a.get("figure", null)
			if hf != null:
				hf.prop = args[0] if args.size() > 0 else ""
		"lowers", "puts", "pockets", "drops":
			# [anne lowers scanner] / [anne puts away scanner]
			var lf: AnneFigure = a.get("figure", null)
			if lf != null:
				lf.prop = ""
		"leaves", "exits":
			var side2: String = args[0] if args.size() > 0 else "right"
			await _move(a, _mark("offscreen_" + side2) if MARKS.has("offscreen_" + side2) else _mark("offscreen_right"),
				args.has("running") or args.has("run"))
			root.visible = false
		"dashes", "dash", "zooms", "speeds", "races", "bolts":
			# Far too fast: a blur of a run with a streak of sparks behind.
			# "dashes from back to offscreen_left": from one mark to the other.
			var dto: String = args[args.size() - 1] if args.size() > 0 else "offscreen_right"
			if args.size() > 1 and _is_place(args[0]):
				root.position = _mark(args[0])
			root.visible = true
			_sfx.play("dash", -5.0, randf_range(0.95, 1.05))
			_last_big_ms = Time.get_ticks_msec()
			_sparkle(root.global_position + Vector3(0, 0.6, 0), Color(0.95, 0.6, 1.0))
			await _move(a, _mark(dto), true, 14.0)
		"backs", "steps", "shuffles":
			# Backs away: moves without turning round ("backs away to center").
			var dest: String = "center"
			for x: String in args:
				if _is_place(x):
					dest = x
			await _move(a, _mark(dest), false, 0.9, true)
		"trembles", "shivers", "shakes":
			var act: CutsceneActing = a.get("acting", null)
			if act != null:
				act.tremble = 1.0
				await _wait(1.2)
				act.tremble = 0.0
			else:
				await _tremble(root, 1.0)
		"sneaks", "creeps", "tiptoes":
			if not root.visible:
				root.visible = true
			await _move(a, _mark(args[0] if args.size() > 0 else "center"), false, 0.9, false, "sneak")
		"feels", "gets", "becomes":
			# [meeko feels scared] — sets how he carries himself (tail, ears, posture).
			var act2: CutsceneActing = a.get("acting", null)
			if act2 != null and args.size() > 0:
				act2.mood = args[0]
			# Anne: sets her face (smug, happy, surprised, curious, annoyed...).
			var fig2: AnneFigure = a.get("figure", null)
			if fig2 != null and args.size() > 0:
				fig2.mood = args[0]
		"looks", "turns", "faces":
			var tgt: String = args[0] if args.size() > 0 else "camera"
			var act3: Object = a.get("acting", a.get("figure", null))
			if tgt == "around":
				# [meeko looks around]
				_play(a, "lookaround")
				await _wait(2.4)
			elif act3 != null and tgt in ["ahead", "forward", "away", "down"]:
				act3.look_forward()
			else:
				await _turn_to(root, tgt)
				if act3 != null:
					_aim_head(act3, tgt)
		"does", "plays", "poses":
			_play(a, args[0] if args.size() > 0 else "idle")
			await _wait(0.6)
		"jumps":
			_play(a, "jump")
			await _wait(0.9)
		_:
			_notes.text += ("\n" if _notes.text != "" else "") + "Line %d: '%s' doesn't know '%s'" % [int(st["line"]), who, verb]


## The colour of the light Meeko is made of.
const FORM_COL := Color(1.0, 0.62, 1.0)


## Made out of light: a glowing silhouette flickers into being, then a bright
## line climbs from his feet to the top of his head and turns the light into
## him as it goes. A pose name in the line ("curled", "curl") is held while it
## happens, so he forms already in it.
func _form(a: Dictionary, args: PackedStringArray) -> void:
	var root: Node3D = a["root"]
	var at_name: String = "center"
	for x: String in args:
		if _is_place(x):
			at_name = x
			break
	root.position = _mark(at_name)
	_face_camera(root)
	for x2: String in args:
		var pose: String = "curl" if x2 == "curled" else x2
		if MEEKO_CLIPS.has(pose) and pose != "idle":
			var ap: AnimationPlayer = a.get("anim", null)
			_play(a, pose)
			if ap != null:
				ap.advance(1.0)
			break
	var lf: LightForm = a.get("lightform", null)
	if lf == null:
		lf = LightForm.new(root, FORM_COL)
		a["lightform"] = lf
	lf.set_state(-1.0e6, 0.0)
	root.visible = true
	# Let the pose land before measuring him.
	await get_tree().process_frame
	var span: Vector2 = LightForm.bone_span(root)
	var k: float = MEEKO_HEIGHT / 1.6 if a.has("acting") else 1.0
	var lo: float = span.x - 0.12 * k
	var hi: float = span.y + 0.42 * k
	var mid: Vector3 = Vector3(root.global_position.x, (lo + hi) * 0.5, root.global_position.z)
	_sfx.play("form_rise", -4.0)

	# A glow to light him from inside while he's still light.
	var glow := OmniLight3D.new()
	glow.light_color = FORM_COL
	glow.light_energy = 0.0
	glow.omni_range = 4.5
	add_child(glow)
	glow.global_position = mid

	# 1: the light silhouette flickers in.
	var t: float = 0.0
	var dur1: float = 1.0
	while t < dur1 and is_inside_tree() and not _skipping:
		var dt: float = get_process_delta_time()
		t += dt
		var u: float = clampf(t / dur1, 0.0, 1.0)
		lf.set_state(lo, u * u, dt)
		glow.light_energy = 1.2 * u
		await get_tree().process_frame
	t = 0.0
	while t < 0.35 and is_inside_tree() and not _skipping:
		var dt2: float = get_process_delta_time()
		t += dt2
		lf.set_state(lo, 1.0, dt2)
		await get_tree().process_frame

	# 2: the line climbs, a ring of light and sparks riding it.
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.34 * k
	tm.outer_radius = 0.37 * k
	tm.rings = 48
	ring.mesh = tm
	ring.material_override = NeonMat.orb(Color(1.0, 0.9, 1.0), 7.0)
	add_child(ring)
	var sparks := CPUParticles3D.new()
	var sp := SphereMesh.new()
	sp.radius = 0.012
	sp.height = 0.024
	sp.material = NeonMat.orb(Color(1.0, 0.85, 1.0), 9.0)
	sparks.mesh = sp
	sparks.amount = 90
	sparks.lifetime = 0.7
	sparks.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	sparks.emission_ring_axis = Vector3.UP
	sparks.emission_ring_radius = 0.36 * k
	sparks.emission_ring_inner_radius = 0.2 * k
	sparks.emission_ring_height = 0.01
	sparks.direction = Vector3.UP
	sparks.spread = 70.0
	sparks.initial_velocity_min = 0.2
	sparks.initial_velocity_max = 0.8
	sparks.gravity = Vector3(0, -0.6, 0)
	sparks.scale_amount_min = 0.6
	sparks.scale_amount_max = 1.4
	add_child(sparks)
	var line_light := OmniLight3D.new()
	line_light.light_color = Color(1.0, 0.85, 1.0)
	line_light.light_energy = 2.0
	line_light.omni_range = 2.2
	add_child(line_light)
	t = 0.0
	var dur2: float = 2.6
	while t < dur2 and is_inside_tree() and not _skipping:
		var dt3: float = get_process_delta_time()
		t += dt3
		var u2: float = clampf(t / dur2, 0.0, 1.0)
		# Eases in at the feet, out at the head.
		var e: float = u2 * u2 * (3.0 - 2.0 * u2)
		var y: float = lerpf(lo, hi, e)
		lf.set_state(y, 1.0, dt3)
		var p: Vector3 = Vector3(root.global_position.x, y, root.global_position.z)
		ring.global_position = p
		sparks.global_position = p
		line_light.global_position = p
		ring.scale = Vector3.ONE * (1.0 + 0.08 * sin(t * 18.0))
		glow.light_energy = 1.2 * (1.0 - e)
		await get_tree().process_frame

	# 3: done. The real him, and the light lets go.
	lf.restore()
	a.erase("lightform")
	sparks.emitting = false
	get_tree().create_timer(1.0).timeout.connect(sparks.queue_free)
	var rt: Tween = create_tween().set_parallel()
	rt.tween_property(ring, "scale", Vector3.ONE * 1.8, 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	rt.tween_property(line_light, "light_energy", 0.0, 0.45)
	rt.tween_property(glow, "light_energy", 0.0, 0.3)
	rt.chain().tween_callback(func() -> void:
		ring.queue_free()
		line_light.queue_free()
		glow.queue_free())
	_sparkle(Vector3(root.global_position.x, hi, root.global_position.z), FORM_COL, true)
	_floor_pulse(root.global_position + Vector3(0, 0.03, 0), FORM_COL, 0.6, 3.0, 0.8)


func _move(a: Dictionary, to: Vector3, fast: bool, speed_override: float = 0.0, keep_facing: bool = false, gait: String = "") -> void:
	var root: Node3D = a["root"]
	var from: Vector3 = root.position
	var d: Vector3 = to - from
	d.y = 0.0
	if d.length() < 0.05:
		return
	if not keep_facing:
		root.rotation.y = atan2(d.x, d.z)
	var speed: float = speed_override if speed_override > 0.0 else (5.0 if fast else 1.7)
	var rigged: bool = a.has("acting")
	if gait != "":
		_play(a, gait)
	elif keep_facing:
		_play(a, "backstep" if rigged else "idle")
	elif rigged and speed < 3.0:
		# The walk clip covers about 1.7 m/s; slower or faster walks scale it.
		_play(a, "walk", clampf(speed / 1.7, 0.6, 1.6))
	else:
		_play(a, "run", clampf(speed / 5.0, 0.5, 1.8))
	var dur: float = d.length() / speed
	var fig: AnneFigure = a.get("figure", null)
	if fig != null:
		fig.walk_speed = -speed if keep_facing else speed
	var tw: Tween = create_tween()
	tw.tween_property(root, "position", to, dur)
	_footsteps(a, dur, speed, gait == "sneak" or keep_facing)
	await tw.finished
	if fig != null and is_instance_valid(fig):
		fig.walk_speed = 0.0
	_play(a, "idle")


func _turn_to(root: Node3D, tgt: String) -> void:
	var look: Vector3
	var out_there: bool = _outside_stage != null and root.get_parent() == _outside_stage
	if out_there and tgt in ["crack", "camera", "front", "meeko"] and _outside_cam != null:
		# From out there, the crack (and whoever is behind it) is where the
		# still-world camera stands.
		look = _outside_stage.to_local(_outside_cam.global_position)
	elif tgt == "crack":
		look = _crack_pos
	elif tgt == "camera" or tgt == "front":
		look = _stage.to_local(_cam.global_position)
	elif _actors.has(tgt):
		look = (_actors[tgt]["root"] as Node3D).position
	elif _is_place(tgt):
		look = _mark(tgt)
	else:
		look = root.position + Vector3(0, 0, 1)
	var d: Vector3 = look - root.position
	var want: float = atan2(d.x, d.z)
	var tw: Tween = create_tween()
	tw.tween_property(root, "rotation:y", root.rotation.y + wrapf(want - root.rotation.y, -PI, PI), 0.35)
	await tw.finished


func _face_camera(root: Node3D) -> void:
	var d: Vector3 = _stage.to_local(_cam.global_position) - root.position
	root.rotation.y = atan2(d.x, d.z)


func _play(a: Dictionary, what: String, speed: float = 1.0) -> void:
	var ap: AnimationPlayer = a.get("anim", null)
	if ap == null:
		_stand_in_pose(a, what)
		return
	var clip: String = String(MEEKO_CLIPS.get(what, what))
	if not ap.has_animation(clip):
		_notes.text += ("\n" if _notes.text != "" else "") + "No animation '%s' for %s" % [what, a["name"]]
		return
	ap.speed_scale = speed
	ap.play(clip, 0.25 if clip.begins_with("Cs") else 0.2)
	match clip:
		"CsSkid":
			_sfx.play("skid", -4.0)
		"CsWake":
			_sfx.play("birth_first", -3.0)
		"CsPoint":
			if _rift_alive() and a.has("acting"):
				_rift_point(a)
		"CsCheer":
			if _rift_alive() and a.has("acting"):
				_rift_cheer(a)
		"CsWave":
			if _rift_alive() and a.has("acting"):
				_rift_chord(a, [1, 3], 0.35)
		"Jump", "JumpRise", "WallJumpA":
			_sfx.play("hop", -6.0, randf_range(0.95, 1.08))
			if _rift_alive() and a.has("acting"):
				_rift_chord(a, [0, 2, 4], 0.8)
		"JumpLand":
			_sfx.play("land", -6.0)
		"Roll":
			_sfx.play("hop", -8.0, 0.75)
	var acting: CutsceneActing = a.get("acting", null)
	if acting != null:
		# Cutscene clips stand on the floor; gameplay ones leave it.
		acting.grounded = clip.begins_with("Cs")
	var idle: String = "CsIdle" if ap.has_animation("CsIdle") else "Idle"
	# One-shots settle back to standing (unless they end on a pose to hold).
	var anim: Animation = ap.get_animation(clip)
	if anim.loop_mode == Animation.LOOP_NONE and clip != idle and not clip in CutscenePoses.HOLDS:
		var back: Callable = func() -> void:
			if is_instance_valid(ap) and (ap.current_animation == clip or ap.current_animation == ""):
				ap.speed_scale = 1.0
				ap.play(idle, 0.35)
				if acting != null:
					acting.grounded = idle.begins_with("Cs")
		get_tree().create_timer(anim.length / maxf(speed, 0.1)).timeout.connect(back)


## Stand-ins have no rig: a hop for jumps, a lean for running, still otherwise.
func _stand_in_pose(a: Dictionary, what: String) -> void:
	var body: Node3D = (a["root"] as Node3D).get_child(0) as Node3D
	if body == null:
		return
	var fig: AnneFigure = a.get("figure", null)
	if fig != null and not what in ["run", "walk", "jump", "hop"]:
		fig.do(what)
		return
	a["running"] = what == "run"
	if what in ["jump", "hop"]:
		var tw: Tween = create_tween()
		tw.tween_property(body, "position:y", 0.7, 0.25).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		tw.tween_property(body, "position:y", 0.0, 0.25).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)


# ── Camera ──────────────────────────────────────────────────────────────────

func _camera(st: Dictionary) -> void:
	var shot: String = String(st["shot"])
	var t1: String = String(st["target"])
	var t2: String = String(st["target2"])
	_orbit = {}
	var pos: Vector3
	var look: Vector3
	var p1: Vector3 = _actor_pos(t1) if t1 != "" else Vector3.ZERO
	# Framed on each character's own height (Meeko is shorter than Anne).
	var h: float = float((_actors[t1] as Dictionary).get("height", 1.7)) if _actors.has(t1) else (2.4 if t1 == "crack" else 1.7)
	# Shots on one person come round to the side they face, so a face is seen
	# three-quarter on rather than the back of a head; someone facing straight
	# away (at the crack, say) is filmed from behind, a little off to one side.
	var fwd := Vector3(0, 0, 1)
	if _actors.has(t1) and t1 != "crack":
		var r: Node3D = (_actors[t1] as Dictionary)["root"]
		var ry: float = r.rotation.y
		var facing := Vector3(sin(ry), 0, cos(ry))
		fwd = facing * 0.9 + Vector3(0, 0, 1)
		if fwd.length() < 0.35:
			fwd = Vector3(0.3, 0, 1)
		# [camera close anne front]: right in front of their face, whichever
		# way they're looking (a reaction shot).
		if t2 in ["front", "face"]:
			fwd = facing + Vector3(0.25, 0, 0).rotated(Vector3.UP, ry)
		fwd = fwd.normalized()
	var side: Vector3 = Vector3.UP.cross(fwd).normalized()   # camera's right
	match shot:
		"wide", "establishing", "full":
			if t1 != "" and _actors.has(t1):
				# [camera full meeko]: the whole of someone, head to toe.
				pos = p1 + fwd * (h * 2.6 + 0.6) + side * 0.6 + Vector3(0, h * 0.62, 0)
				look = p1 + Vector3(0, h * 0.5, 0)
			else:
				pos = Vector3(0, 2.6, 9.5)
				look = Vector3(0, 1.1, 0)
		"high", "top", "overhead":
			pos = Vector3(0, 10.0, 7.0) + p1
			look = p1
		"medium", "mid":
			pos = p1 + fwd * 3.6 + side * 0.8 + Vector3(0, h * 0.8, 0)
			look = p1 + Vector3(0, h * 0.62, 0)
		"close", "closeup":
			if t1 == "crack":
				# Up high and off to one side, so whoever stands at the crack is
				# a shoulder in the corner and the view through it stays clear.
				pos = p1 + Vector3(1.0, 2.2, 2.9)
				look = p1 + Vector3(0, 1.3, 0)
			else:
				pos = p1 + fwd * 1.9 + side * 0.3 + Vector3(0, h * 0.82, 0)
				look = p1 + Vector3(0, h * 0.74, 0)
		"low":
			pos = p1 + fwd * 2.8 + side * 0.7 + Vector3(0, 0.3, 0)
			look = p1 + Vector3(0, h * 0.75, 0)
		"two", "both":
			var p2: Vector3 = _actor_pos(t2) if t2 != "" else Vector3.ZERO
			var mid: Vector3 = (p1 + p2) * 0.5
			var span: float = p1.distance_to(p2)
			pos = mid + Vector3(0, 1.6, 3.2 + span * 0.9)
			look = mid + Vector3(0, 1.15, 0)
		"over":
			var p3: Vector3 = _actor_pos(t2) if t2 != "" else Vector3(0, 0, -3)
			var away: Vector3 = (p1 - p3)
			away.y = 0.0
			away = away.normalized() if away.length() > 0.01 else Vector3(0, 0, 1)
			# Far enough back that the near person is a shoulder at the edge of
			# the frame, not a wall of fur.
			pos = p1 + away * 2.7 + Vector3(0, h * 1.1, 0) + away.cross(Vector3.UP) * 1.1
			look = p3 + Vector3(0, 1.3, 0)
		"orbit":
			_orbit = {"target": t1, "angle": 0.0}
			return
		_:
			_notes.text += ("\n" if _notes.text != "" else "") + "Line %d: unknown camera shot '%s'" % [int(st["line"]), shot]
			return
	var gpos: Vector3 = _stage.to_global(pos)
	var glook: Vector3 = _stage.to_global(look)
	if bool(st["slow"]):
		var from_xf: Transform3D = _cam.global_transform
		var to_xf: Transform3D = Transform3D(Basis.looking_at(glook - gpos, Vector3.UP), gpos)
		var tw: Tween = create_tween()
		tw.tween_method(func(k: float) -> void: _cam.global_transform = from_xf.interpolate_with(to_xf, k),
			0.0, 1.0, 1.4).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		await tw.finished
	else:
		_cam.look_at_from_position(gpos, glook, Vector3.UP)


## "back 5" / "closer 2" / "left 3" / "right 1.5": a direction and a number of
## metres means "that far from where they stand now" (not the mark called
## "back"). Returns null when the words aren't one of these.
func _relative_target(root: Node3D, args: PackedStringArray) -> Variant:
	for i in args.size() - 1:
		var dir: String = args[i]
		if not args[i + 1].is_valid_float():
			continue
		var m: float = float(args[i + 1])
		var off := Vector3.ZERO
		match dir:
			"back", "away", "backward", "backwards":
				off = Vector3(0, 0, -m)
			"closer", "forward", "forwards", "near":
				off = Vector3(0, 0, m)
			"left":
				off = Vector3(-m, 0, 0)
			"right":
				off = Vector3(m, 0, 0)
			_:
				continue
		return root.position + off
	return null


func _actor_pos(n: String) -> Vector3:
	if n == "crack":
		return _crack_pos + Vector3(0, 0.2, 0)
	if _actors.has(n):
		return (_actors[n]["root"] as Node3D).position
	if MARKS.has(n):
		return MARKS[n]
	return Vector3.ZERO


func _mark(n: String) -> Vector3:
	if n == "rift" and _city_rift != null and is_instance_valid(_city_rift):
		# The foot of the level's own rift, in stage space.
		var p: Vector3 = _stage.to_local(_city_rift.global_position)
		p.y = 0.0
		return p
	if n == "crack":
		# Up against it, on this side, a step in front of the tear.
		return _crack_pos + Vector3(0, 0, 1.0)
	return MARKS.get(n, Vector3.ZERO)


func _is_place(n: String) -> bool:
	return MARKS.has(n) or n == "crack" or (n == "rift" and _city_rift != null)


# ══════════════════════════════════════════════════════════════════════════════
#  Cast
# ══════════════════════════════════════════════════════════════════════════════

func _actor(n: String, outside: bool = false) -> Dictionary:
	if _actors.has(n):
		var have: Dictionary = _actors[n]
		# Moving between this side and the outside: same person, other world.
		if outside != bool(have.get("outside", false)):
			var r0: Node3D = have["root"]
			var to: Node3D = _outside_stage if outside else _stage
			if to != null and is_instance_valid(r0):
				r0.reparent(to, false)
				have["outside"] = outside
				_outside_live(outside)
		return have
	var root := Node3D.new()
	root.name = n.capitalize()
	root.visible = false
	if outside and _outside_stage == null:
		_build_outside()
	(_outside_stage if outside else _stage).add_child(root)
	if outside:
		_outside_live(true)
	var a: Dictionary = {"name": n, "root": root, "height": 1.87, "outside": outside}
	if n == "meeko":
		var ap: AnimationPlayer = _build_meeko(root)
		a["height"] = MEEKO_HEIGHT
		if root.has_meta("acting"):
			a["acting"] = root.get_meta("acting")
		if ap != null:
			a["anim"] = ap
			_play(a, "idle")
	elif n == "anne" and ResourceLoader.exists("res://assets/Anne.glb"):
		var inst: Node3D = (load("res://assets/Anne.glb") as PackedScene).instantiate() as Node3D
		var holder := Node3D.new()
		root.add_child(holder)
		holder.add_child(inst)
		var ap2: AnimationPlayer = inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if ap2 != null:
			a["anim"] = ap2
	else:
		_build_stand_in(root, n)
		if root.has_meta("figure"):
			a["figure"] = root.get_meta("figure")
			a["height"] = AnneFigure.HEIGHT
	_actors[n] = a
	return a


## The real in-game Meeko: the runner's own character code builds him, fur,
## colours and generated poses included, then it is told to stand still and
## leave the animation to the cutscene.
func _build_meeko(root: Node3D) -> AnimationPlayer:
	var holder := Node3D.new()
	root.add_child(holder)
	var p := CharacterBody3D.new()
	p.set_script(load("res://scripts/beat3d/BeatRunnerPlayer.gd"))
	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	cs.shape = CapsuleShape3D.new()
	p.add_child(cs)
	var vis := MeshInstance3D.new()
	vis.name = "Visual"
	vis.mesh = CapsuleMesh.new()
	p.add_child(vis)
	# The look the level uses (Section_BeatRunner3D.tscn's Player overrides).
	for kv: Array in [["fur_accent_highlight", 0.04], ["fur_accent_desaturate", 0.04], ["fur_length", 0.1],
			["fur_density", 0.71], ["fur_scruffiness", 0.46], ["fur_thickness", 1.82],
			["fur_render_skin", true], ["fur_lod", false]]:
		p.set(kv[0], kv[1])
	holder.add_child(p)
	p.set_physics_process(false)
	p.set_process(false)
	p.set("input_disabled", true)
	p.set("dev_autopilot", true)
	p.position = Vector3.ZERO
	p.rotation = Vector3.ZERO
	# The runner draws him at its own scale; on a cutscene stage he stands
	# MEEKO_HEIGHT metres tall, feet on the floor, whatever that scale is.
	var box: AABB = _mesh_bounds(p)
	if box.size.y > 0.01:
		var k: float = MEEKO_HEIGHT / box.size.y
		holder.scale = Vector3.ONE * k
		holder.position.y = -box.position.y * k
	var ap: AnimationPlayer = p.get("_char_anim_player") as AnimationPlayer
	var sk: Skeleton3D = p.get("_char_skeleton") as Skeleton3D
	if ap != null and sk != null:
		# His cutscene acting, built into the same library as the gameplay clips.
		var prefix: String = CharacterPoses.skeleton_track_prefix(ap)
		var lib: AnimationLibrary = ap.get_animation_library("")
		if prefix != "" and lib != null:
			var cl: Dictionary = CutscenePoses.clips()
			for cname: String in cl:
				var spec: Array = cl[cname]
				lib.add_animation(cname, CharacterPoses.build(spec[0], sk, prefix, spec[1], spec[2]))
		# The gameplay flair layer reads track speed and lane changes; the
		# cutscene one reads moods, looks and lines instead.
		var fl: Node = p.get("_flair") as Node
		if fl != null:
			fl.set("enabled", false)
		var acting := CutsceneActing.new()
		acting.name = "CutsceneActing"
		acting.body = root
		sk.add_child(acting)
		root.set_meta("acting", acting)
	return ap


## How tall Meeko is on a stage, in metres (Anne's stand-in is about 1.85).
const MEEKO_HEIGHT: float = 1.5


## Bounds of every mesh under `n`, in n's parent space. Fur shells excluded:
## they stand off the skin and would make him read taller than he is.
func _mesh_bounds(n: Node3D) -> AABB:
	var out := AABB()
	var first: bool = true
	var inv: Transform3D = (n.get_parent() as Node3D).global_transform.affine_inverse()
	for mi: Node in n.find_children("*", "MeshInstance3D", true, false):
		var m: MeshInstance3D = mi as MeshInstance3D
		if m.mesh == null or not m.visible or String(m.name) == "Visual" or m.get_parent() is Node and String(m.get_parent().name) == "SoFluffy":
			continue
		var b: AABB = (inv * m.global_transform) * m.get_aabb()
		if first:
			out = b
			first = false
		else:
			out = out.merge(b)
	return out


## Someone whose model does not exist yet: a simple figure in their colours,
## the right height to stand next to Meeko and talk.
func _build_stand_in(root: Node3D, n: String) -> void:
	if n == "anne":
		# Built to her concept art (AnneFigure.gd) until her model exists.
		var fig := AnneFigure.new()
		fig.name = "Anne"
		root.add_child(fig)
		root.set_meta("figure", fig)
		return
	var look: Dictionary = {
		"skin": Color(0.9, 0.78, 0.68), "hair": _voice(n).darkened(0.5),
		"top": _voice(n), "legs": Color(0.2, 0.2, 0.25)}
	var body := Node3D.new()
	root.add_child(body)
	var parts: Array = [
		["capsule", Vector3(0, 0.45, 0), Vector3(0.32, 0.9, 0.32), "legs"],
		["capsule", Vector3(0, 1.05, 0), Vector3(0.42, 0.75, 0.36), "top"],
		["sphere", Vector3(0, 1.62, 0), Vector3(0.36, 0.38, 0.36), "skin"],
		["sphere", Vector3(0, 1.72, -0.03), Vector3(0.40, 0.30, 0.40), "hair"],
	]
	for part: Array in parts:
		var mi := MeshInstance3D.new()
		var mesh: PrimitiveMesh = CapsuleMesh.new() if part[0] == "capsule" else SphereMesh.new()
		if mesh is CapsuleMesh:
			(mesh as CapsuleMesh).radius = 0.5
			(mesh as CapsuleMesh).height = 1.0
		else:
			(mesh as SphereMesh).radius = 0.5
			(mesh as SphereMesh).height = 1.0
		mi.mesh = mesh
		mi.position = part[1]
		mi.scale = part[2]
		var m := StandardMaterial3D.new()
		m.albedo_color = look[part[3]]
		m.roughness = 0.8
		mi.material_override = m
		body.add_child(mi)


# ══════════════════════════════════════════════════════════════════════════════
#  Stage
# ══════════════════════════════════════════════════════════════════════════════

func _build_stage(place: String = "", arg: String = "") -> void:
	if place == "":
		place = _script.place
		arg = _script.place_arg
	_set = Node3D.new()
	_set.name = "Set"
	add_child(_set)
	_stage = Node3D.new()
	_stage.name = "Stage"
	_set.add_child(_stage)
	match place:
		"city", "street", "world":
			_build_city(arg)
			# The normal world: wind, and nothing singing.
			_sfx.loop("city_amb", -13.0, 1.5)
		_:
			# "PLACE: rift home" is Meeko's own rift: only that one answers him.
			_rift_home = arg == "home"
			_build_rift_space()
			# The rift: a chord that never stops.
			_sfx.loop("rift_hum", -15.0, 1.5)


## [cut to city level_3] / [cut to rift]: to black, the old place gone, the new
## one built, back from black. People are recreated where the script next puts
## them (hidden until then).
## Does the expensive first-time work while the screen is still black, so it
## never lands mid-scene as a freeze: Meeko is built (fur, eyes, all his clips)
## and drawn for a few frames, and a burst of sparkle is fired, so every shader
## the scene uses has been compiled before anyone sees it.
func _warm_up() -> void:
	_fade.color.a = 1.0
	var uses_meeko: bool = false
	for st: Dictionary in _script.steps:
		if String(st.get("who", "")) == "meeko":
			uses_meeko = true
			break
	var shown: Array[Node3D] = []
	if uses_meeko and not _actors.has("meeko"):
		var a: Dictionary = _actor("meeko")
		var r: Node3D = a["root"]
		r.position = _mark("center")
		r.visible = true
		shown.append(r)
	_sparkle(_stage.to_global(Vector3(0, 1.0, 0)), Color(0.95, 0.6, 1.0), true)
	# Meeko first, and let him settle: his fur finishes setting itself up a
	# frame after he is made, and a second world (the crack's still city)
	# appearing in those same frames crashes the engine outright.
	for i in 4:
		await get_tree().process_frame
	# Someone who forms out of light later on: make the light copies of their
	# materials now and draw them a few times, so the shaders are compiled
	# before the moment comes (and then wait, invisible, until it does).
	for st5: Dictionary in _script.steps:
		if String(st5.get("verb", "")) in ["forms", "form", "materializes", "materialises"]:
			var who5: String = String(st5.get("who", ""))
			if _actors.has(who5) and not (_actors[who5] as Dictionary).has("lightform"):
				var a5: Dictionary = _actors[who5]
				var r5: Node3D = a5["root"]
				if not r5 in shown:
					r5.position = _mark("center")
					r5.visible = true
					shown.append(r5)
				var lf5 := LightForm.new(r5, FORM_COL)
				a5["lightform"] = lf5
				lf5.set_state(r5.global_position.y + 0.8, 1.0)
				for i in 3:
					await get_tree().process_frame
				lf5.set_state(-1.0e6, 0.0)
	# A crack later on: build it now and draw the city behind it a few times.
	var crack_at: String = ""
	for st2: Dictionary in _script.steps:
		if String(st2.get("kind", "")) == "crack" and not String(st2.get("what", "")).begins_with("close") and not st2.has("move"):
			crack_at = String(st2.get("at", "back"))
			break
	if crack_at != "" and _crack_ready == null and _crack == null:
		_crack_mark = crack_at if MARKS.has(crack_at) else "back"
		_crack_pos = MARKS.get(_crack_mark, Vector3(0, 0, -4))
		_crack_ready = _make_crack()
		# Its shaders compile under the black; the crack itself stays hidden
		# and unhooked from the picture until it opens.
		_outside_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		for i in 3:
			await get_tree().process_frame
	# Everyone else in the script (Anne and friends), built and drawn once too,
	# on this side or out in the still world, wherever they first turn up.
	var others: Dictionary = {}
	for st3: Dictionary in _script.steps:
		var who3: String = String(st3.get("who", ""))
		if who3 == "" or who3 == "meeko" or others.has(who3) or _actors.has(who3):
			continue
		var args3: PackedStringArray = st3.get("args", PackedStringArray())
		others[who3] = args3.has("outside")
	for who4: String in others:
		var out4: bool = bool(others[who4])
		if out4 and _outside_vp == null:
			continue
		var a4: Dictionary = _actor(who4, out4)
		var r4: Node3D = a4["root"]
		r4.position = _mark("center")
		r4.visible = true
		shown.append(r4)
	if not others.is_empty():
		if _outside_vp != null:
			_outside_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		for i in 3:
			await get_tree().process_frame
	for r2: Node3D in shown:
		if is_instance_valid(r2):
			r2.visible = false
	_outside_live(false)


func _cut_to(place: String, arg: String) -> void:
	_sfx.play("whoosh_cut", -6.0)
	_sfx.stop_all(0.6)
	_glow_bits.clear()
	_city_rift = null
	_rift_home = false
	await _tween_fade(1.0, 0.45)
	_close_crack(true)
	for a: Dictionary in _actors.values():
		var r: Node3D = a["root"]
		if is_instance_valid(r):
			r.queue_free()
	_actors.clear()
	_rifts.clear()
	_set.queue_free()
	# The still world goes too; a crack in the next place builds a fresh one.
	await _teardown_outside()
	await get_tree().process_frame
	_build_stage(place, arg)
	await _warm_up()
	_cam.look_at_from_position(_stage.to_global(Vector3(0, 2.6, 9.5)), _stage.to_global(Vector3(0, 1.1, 0)), Vector3.UP)
	await _tween_fade(0.0, 0.45)


## Inside the rift: a dark violet void, a glowing floor disc, rings drifting
## round the space, slivers of light floating by, and two coloured lights.
func _build_rift_space() -> void:
	# The same world the levels run through: the night-sky shader, the pink
	# violet haze, a dark track with rainbow lane strips running off into the
	# distance, neon octagon arches, floating cubes, pylons and lasers.
	var env := Environment.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/world/night_sky.gdshader")
	sky_mat.set_shader_parameter("horizon_col", Color(0.34, 0.12, 0.32))
	sky_mat.set_shader_parameter("glow_col", Color(1.0, 0.35, 0.75))
	sky_mat.set_shader_parameter("glow_amount", 0.8)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.25, 0.65)
	env.ambient_light_energy = 0.45
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 1.0
	env.glow_strength = 1.1
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 2.5
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.set_glow_level(0, 0.0)
	env.set_glow_level(1, 0.2)
	env.set_glow_level(2, 1.0)
	env.set_glow_level(3, 0.32)
	env.set_glow_level(4, 1.0)
	env.set_glow_level(5, 0.16)
	env.fog_enabled = true
	env.fog_light_color = Color(0.36, 0.15, 0.34)
	env.fog_density = 0.028
	env.fog_sky_affect = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var we := WorldEnvironment.new()
	we.environment = env
	_set.add_child(we)

	# Ground far around: a dark, glossy plane that melts into the haze.
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(160, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.10, 0.04, 0.14)
	gm.metallic = 0.6
	gm.roughness = 0.25
	ground.material_override = gm
	# Well below the deck: the track floats in the haze, as it does in a level.
	ground.position = Vector3(0, -7.0, -60)
	_stage.add_child(ground)

	# The stage deck: wide enough for every mark (offscreen ones included), so
	# whoever walks on or off is on solid track the whole way, never on haze.
	var deck := MeshInstance3D.new()
	var dbm := BoxMesh.new()
	dbm.size = Vector3(DECK_W, 0.4, DECK_D)
	deck.mesh = dbm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.16, 0.10, 0.20)
	dmat.metallic = 0.3
	dmat.roughness = 0.45
	deck.material_override = dmat
	deck.position = Vector3(0, -0.19, DECK_Z)
	_stage.add_child(deck)
	# Neon trim round the deck's edge (the track runs on from its far side).
	for sx: float in [-1.0, 1.0]:
		_neon_box(Vector3(0.18, 0.1, DECK_D), Color(1.0, 0.3, 0.95), 3.0,
			Vector3(sx * DECK_W * 0.5, 0.03, DECK_Z))
	_neon_box(Vector3(DECK_W, 0.1, 0.18), Color(0.3, 0.95, 1.0), 3.0, Vector3(0, 0.03, DECK_Z + DECK_D * 0.5))
	for sx2: float in [-1.0, 1.0]:
		var seg_w: float = (DECK_W - RIFT_TW) * 0.5
		_neon_box(Vector3(seg_w, 0.1, 0.18), Color(0.3, 0.95, 1.0), 3.0,
			Vector3(sx2 * (RIFT_TW * 0.5 + seg_w * 0.5), 0.03, DECK_Z - DECK_D * 0.5))

	# The track, running off into the distance behind the stage.
	var road := MeshInstance3D.new()
	var rb := BoxMesh.new()
	rb.size = Vector3(RIFT_TW + 1.6, 0.4, 110.0)
	road.mesh = rb
	var rm := StandardMaterial3D.new()
	rm.albedo_color = Color(0.16, 0.10, 0.20)
	rm.metallic = 0.3
	rm.roughness = 0.45
	road.material_override = rm
	road.position = Vector3(0, -0.19, -47.0)
	_stage.add_child(road)
	var edge_cols: Array[Color] = [Color(0.3, 0.95, 1.0), Color(1.0, 0.3, 0.95), Color(1.0, 0.95, 1.0)]
	var lane_cols: Array[Color] = [Color(1.0, 0.85, 0.15), Color(0.3, 1.0, 0.4), Color(0.25, 0.9, 1.0),
		Color(1.0, 0.3, 0.9), Color(1.0, 0.5, 0.15)]
	var z: float = 7.0
	var k: int = 0
	while z > -100.0:
		for side: float in [-1.0, 1.0]:
			_neon_box(Vector3(0.28, 0.08, 1.5), edge_cols[k % 3], 3.5, Vector3(side * (RIFT_TW * 0.5 - 0.1), 0.04, z))
		for lane: float in [-1.0, 0.0, 1.0]:
			_neon_box(Vector3(0.09, 0.03, 0.9), lane_cols[(k + int(lane) + 5) % 5], 3.0, Vector3(lane * RIFT_TW / 4.0, 0.03, z))
		z -= 2.2
		k += 1

	# Neon octagon arches over the track, from just behind the stage onwards.
	var az: float = -8.0
	var ai: int = 0
	while az > -95.0:
		var col: Color = Color(1.0, 0.95, 0.3) if ai % 2 == 0 else Color(0.35, 1.0, 0.95)
		_octagon(Vector3(0, 0, az), 4.6, col)
		az -= 9.0
		ai += 1

	# Dark pillars standing in the haze.
	var rng := RandomNumberGenerator.new()
	rng.seed = 2207
	for i in 14:
		var side2: float = -1.0 if i % 2 == 0 else 1.0
		var pillar := MeshInstance3D.new()
		var pb := BoxMesh.new()
		var ph: float = rng.randf_range(14, 30)
		pb.size = Vector3(rng.randf_range(1.2, 2.4), ph, rng.randf_range(1.2, 2.4))
		pillar.mesh = pb
		var pmat := StandardMaterial3D.new()
		pmat.albedo_color = Color(0.20, 0.14, 0.26)
		pmat.roughness = 0.6
		pillar.material_override = pmat
		# Rooted in the ground far below, standing up through the haze.
		pillar.position = Vector3(side2 * rng.randf_range(15, 26), ph * 0.5 - 7.0, rng.randf_range(-70, -10))
		_stage.add_child(pillar)
		# A thin neon seam down one edge.
		_neon_box(Vector3(0.06, ph * 0.8, 0.06), Color(0.9, 0.5, 1.0), 2.0,
			pillar.position + Vector3(pb.size.x * 0.5, 0, pb.size.z * 0.5))

	# Pylons along the track edge with glowing rings.
	for pz: float in [-6.0, -15.0, -24.0, -33.0]:
		for side3: float in [-1.0, 1.0]:
			var base := Vector3(side3 * (RIFT_TW * 0.5 + 0.5), 0, pz)
			var post := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.08
			cyl.bottom_radius = 0.12
			cyl.height = 1.1
			post.mesh = cyl
			var pmat2 := StandardMaterial3D.new()
			pmat2.albedo_color = Color(0.12, 0.1, 0.16)
			post.material_override = pmat2
			post.position = base + Vector3(0, 0.55, 0)
			_stage.add_child(post)
			var ring := MeshInstance3D.new()
			var tor := TorusMesh.new()
			tor.inner_radius = 0.13
			tor.outer_radius = 0.2
			ring.mesh = tor
			ring.material_override = NeonMat.ring(Color(1.0, 0.3, 0.7), 5.0)
			ring.position = base + Vector3(0, 1.0, 0)
			_stage.add_child(ring)
			_glow_bits.append(ring)

	# Floating cubes, turning slowly.
	for i in 9:
		var cube := MeshInstance3D.new()
		var cb := BoxMesh.new()
		var cs: float = rng.randf_range(0.6, 1.4)
		cb.size = Vector3(cs, cs, cs)
		cube.mesh = cb
		cube.material_override = NeonMat.panel(Color.from_hsv(rng.randf_range(0.82, 0.98), 0.75, 1.0), 2.4)
		var side4: float = -1.0 if i % 2 == 0 else 1.0
		cube.position = Vector3(side4 * rng.randf_range(5.5, 12), rng.randf_range(1.5, 7), rng.randf_range(-40, 2))
		cube.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, 0)
		cube.set_meta("spin", Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(-0.6, 0.6), 0))
		_stage.add_child(cube)
		_rifts.append(cube)
		_glow_bits.append(cube)

	# Lasers reaching up out of the haze.
	var beam_cols: Array[Color] = [Color(1.0, 0.3, 0.6), Color(0.6, 0.4, 1.0), Color(0.3, 0.9, 1.0)]
	for i in 5:
		var bpos := Vector3(rng.randf_range(-25, 25), 0, rng.randf_range(-60, -20))
		var beam: MeshInstance3D = _neon_box(Vector3(0.05, 60, 0.05), beam_cols[i % 3], 3.0, bpos)
		beam.rotation = Vector3(rng.randf_range(-0.5, 0.5), 0, rng.randf_range(-0.6, 0.6))
		beam.set_meta("spin", Vector3(0, 0, rng.randf_range(-0.08, 0.08)))
		_rifts.append(beam)

	# Drifting hexagon motes, like the ones over the track.
	var hm := CylinderMesh.new()
	hm.top_radius = 0.07
	hm.bottom_radius = 0.07
	hm.height = 0.015
	hm.radial_segments = 6
	var motes := CPUParticles3D.new()
	motes.amount = 90
	motes.lifetime = 8.0
	motes.preprocess = 8.0
	motes.mesh = hm
	motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	motes.emission_box_extents = Vector3(14, 5, 14)
	motes.direction = Vector3(0, 1, 0)
	motes.spread = 40.0
	motes.gravity = Vector3.ZERO
	motes.initial_velocity_min = 0.1
	motes.initial_velocity_max = 0.35
	motes.angular_velocity_min = -40.0
	motes.angular_velocity_max = 40.0
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.albedo_color = Color(1.0, 0.85, 0.95)
	mm.emission_enabled = true
	mm.emission = Color(1.0, 0.8, 0.95)
	mm.emission_energy_multiplier = 2.0
	hm.material = mm
	motes.position = Vector3(0, 3, -6)
	_stage.add_child(motes)
	for spec: Array in [[Vector3(-4, 3, 3), Color(1.0, 0.35, 0.85), 5.0], [Vector3(4, 3, 2), Color(0.35, 0.8, 1.0), 4.0],
			[Vector3(0, 6, 5), Color(1, 0.95, 1), 2.5]]:
		var l := OmniLight3D.new()
		l.position = spec[0]
		l.light_color = spec[1]
		l.light_energy = spec[2]
		l.omni_range = 16.0
		_stage.add_child(l)


const RIFT_TW: float = 6.0
## How far from the level's rift the city stage stands.
const CITY_STAGE_OFF: float = 6.5
## The stage deck: covers every mark from offscreen_left to offscreen_right and
## from in front of the camera's usual spot to behind "back".
const DECK_W: float = 26.0
const DECK_D: float = 18.0
const DECK_Z: float = 0.0


func _neon_box(size: Vector3, col: Color, energy: float, pos: Vector3, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var m: ShaderMaterial = NeonMat.tube(col, energy)
	m.set_shader_parameter("box_size", size)
	mi.material_override = m
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent != null else _stage).add_child(mi)
	if parent == null:
		_glow_bits.append(mi)
	return mi


## An eight-sided neon arch standing over the track (the floor side left open).
func _octagon(center: Vector3, r: float, col: Color) -> void:
	var root := Node3D.new()
	root.position = center + Vector3(0, r * 0.82, 0)
	_stage.add_child(root)
	_glow_bits.append(root)
	var side_len: float = 2.0 * r * sin(PI / 8.0)
	for i in 8:
		var ang: float = TAU * (float(i) + 0.5) / 8.0
		var p := Vector3(cos(ang), sin(ang), 0) * r * cos(PI / 8.0)
		if p.y < -r * 0.8:
			continue
		var seg: MeshInstance3D = _neon_box(Vector3(side_len + 0.1, 0.16, 0.16), col, 3.0, p, root)
		seg.rotation.z = ang + PI * 0.5
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = 0.6
	l.omni_range = 8.0
	l.position = Vector3(0, r * 0.6, 0)
	root.add_child(l)


## In Calder City, at a level's rift: `level` is a story node id (level_3) and
## the stage stands at its kerb, facing the rift. Without one, the hub.
func _build_city(level: String) -> void:
	var data: StoryMapData = StoryMapData.load_from(MAP_JSON)
	if ResourceLoader.exists(CITY_SCENE):
		var city: Node = (load(CITY_SCENE) as PackedScene).instantiate()
		_set.add_child(city)
		var anchors: Node = city.get_node_or_null("RiftAnchors")
		if anchors != null:
			var overrides: Dictionary = {}
			for child in anchors.get_children():
				var marker := child as Node3D
				if marker != null and String(marker.name).begins_with("Rift_"):
					overrides[String(marker.name).substr(5)] = marker.transform
			data.apply_anchor_overrides(overrides)
	var id: String = level.replace(" ", "_")
	if id != "" and not id.begins_with("level_"):
		id = "level_" + id
	var at: Vector3 = data.hub_position
	var face: Vector3 = Vector3(0, 0, 1)
	if id != "" and data.has_node_id(id):
		at = data.stand_point_of(id)
		face = data.facing_of(id)
		# Face the stage straight away from the rift (rift -> where he stands),
		# so the rift is always behind the people and never between them and
		# the camera, whichever way its street runs.
		var away: Vector3 = at - data.position_of(id)
		away.y = 0.0
		if away.length() > 0.3:
			face = away.normalized()
		# Far enough out that the 10 m tear is a backdrop, not a wall right
		# behind them (the map's stand point is a step from it).
		at = data.position_of(id) + face * CITY_STAGE_OFF
		at.y = data.stand_point_of(id).y
	_stage.position = at
	# Stage +Z (the camera's side) points out to the street the rift fronts
	# onto, so "back" is the rift and the camera stands in the road.
	_stage.rotation.y = atan2(face.x, face.z)
	# The level's own rift, the very one on the story map, at its own spot.
	if id != "" and data.has_node_id(id):
		_city_rift = _make_rift(_set, id, data.position_of(id), Vector3.ONE, false)
		_city_rift.face_toward(data.position_of(id) + face)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.25, 0.32, 0.6)
	psm.sky_horizon_color = Color(0.85, 0.6, 0.55)
	psm.ground_horizon_color = Color(0.5, 0.4, 0.45)
	psm.ground_bottom_color = Color(0.15, 0.12, 0.18)
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	_set.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 40, 0)
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	_set.add_child(sun)


# ── The crack ───────────────────────────────────────────────────────────────
# The same rift as on the story map (StoryRift: the zigzag tear in the level's
# colour, gold core, fractured ground at its foot), standing in Meeko's world.
# Its dark heart is a window: through it you see Calder City from that rift's
# own spot (OUTSIDE: level_N, default level_1), drained grey and not moving —
# "like a picture forgot". The window is a portal, not a picture: the camera
# out there copies this camera's place relative to the tear, so the street
# moves in true perspective as the shot moves.

## How big the tear stands in here. The map's rift is built 10 m tall to read
## from map distance; in a cutscene it is a doorway, so it is brought down to a
## little over twice Meeko's height and widened so there is something to see
## through.
const CRACK_SCALE: Vector3 = Vector3(0.46, 0.46, 0.46)
## The window renders below full resolution: it is grey, slightly hazed, and a
## fraction of the screen.
const OUTSIDE_RES_SCALE: float = 0.6
## Tear frames to prebuild (the map builds 120; a cutscene needs far fewer).
const RIFT_FRAMES: int = 24

const PORTAL_SHADER: String = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform sampler2D view : source_color, filter_linear;
uniform float t = 0.0;
void fragment() {
	vec2 uv = SCREEN_UV;
	// The still world shimmers very faintly, as if seen through heat.
	uv.x += sin(uv.y * 60.0 + t * 1.5) * 0.0006;
	vec3 c = texture(view, uv).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	ALBEDO = mix(vec3(l) * vec3(0.92, 0.96, 1.05), c, 0.25);   // nearly grey
}
"""

## The rift in the city the window looks out of (global transform: origin at
## the rift, -Z looking out to its street).
var _outside_anchor: Transform3D = Transform3D.IDENTITY
## The map rift standing in the city when PLACE is a city street.
var _city_rift: StoryRift = null


## Accent colour of a story node, worked out exactly as StoryMap does, so a
## rift is the same colour here as on the map.
func _accent_of(id: String) -> Color:
	var data: StoryMapData = StoryMapData.load_from(MAP_JSON)
	var idx: int = data.order.find(id)
	if idx < 0:
		return UiStyle.VIOLET
	var span: int = maxi(1, data.order.size() - 1)
	return UiStyle.signature_color(float(idx) / float(span) * 1.4)


func _outside_id() -> String:
	var id: String = _outside_place
	if not id.begins_with("level_") and id != "hub":
		id = "level_" + id
	return id


## A map rift (StoryRift) parented to `parent` at local `pos`, facing +Z of
## that parent (its cracks spread toward the camera's side).
func _make_rift(parent: Node3D, id: String, pos: Vector3, scl: Vector3, animate: bool) -> StoryRift:
	var rift := StoryRift.new()
	rift.name = "Rift"
	parent.add_child(rift)
	rift.setup(id, "", _accent_of(id), RIFT_FRAMES)
	rift.position = pos
	rift.scale = scl
	rift.set_revealed(true, animate)
	return rift


func _open_crack(at: String, already: bool = false) -> void:
	_crack_mark = at if MARKS.has(at) else "back"
	_crack_pos = MARKS.get(_crack_mark, Vector3(0, 0, -4))
	var rift: StoryRift = _crack_ready if _crack_ready != null and is_instance_valid(_crack_ready) else _make_crack()
	_crack_ready = null
	rift.position = _crack_pos
	_crack = rift
	_outside_live(true)
	# Let the view draw once before anything shows its picture.
	await get_tree().process_frame
	if not is_instance_valid(rift) or _outside_vp == null:
		return
	if rift.has_meta("mat"):
		(rift.get_meta("mat") as ShaderMaterial).set_shader_parameter("view", _outside_vp.get_texture())
	rift.set_revealed(true, not already)
	if not already:
		_sfx.play("crack_open", -2.0)
		_last_big_ms = Time.get_ticks_msec()
	# The hush of the still world, coming through.
	_sfx.loop("crack_hum", -15.0, 1.5)
	if already:
		return
	_sparkle(rift.global_position + Vector3(0, 1.5, 0), _accent_of(_outside_id()))
	_shake = maxf(_shake, 0.6)
	await get_tree().create_timer(0.9).timeout


## A crack built ahead of time by _warm_up (building one costs a few hundred
## milliseconds: the still city, and the tear's meshes), waiting hidden.
var _crack_ready: StoryRift = null


## Builds the crack (and the still world behind it, the first time), hidden.
func _make_crack() -> StoryRift:
	if _outside_vp == null:
		_build_outside()
	var rift: StoryRift = _make_rift(_stage, _outside_id(), MARKS.get(_crack_mark, Vector3(0, 0, -4)),
		CRACK_SCALE, false)
	_widen_tear(rift)
	# The tear's gold core becomes the window; its purple edge and dark fringe
	# stay as they are on the map, outlining it.
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = PORTAL_SHADER
	mat.shader = sh
	# The view's picture is hooked up only when the crack opens (see
	# _open_crack): a material pointing at a viewport that hasn't drawn yet
	# crashes the engine.
	var core_mi: MeshInstance3D = rift.find_child("Core", true, false) as MeshInstance3D
	if core_mi != null:
		core_mi.material_override = mat
	# The rift drives its core's glow and surge every frame; this core is a
	# window now, so take it off that list.
	var core_mats: Array = rift.get("_core_mats")
	core_mats.clear()
	rift.set_meta("mat", mat)
	# The beacon is for finding a rift across a whole city; in here it is a
	# pink pillar through the top of the frame.
	var shaft: Node3D = rift.get("_shaft")
	if shaft != null:
		shaft.visible = false
	rift.visible = false
	return rift


## The map's tear has a narrow gold core inside a purple edge inside a dark
## fringe. Here the core IS the window (see _open_crack), so all three layers
## are rebuilt fatter: a wide core to see through, with the purple edge and the
## dark fringe kept as thin outlines round it. Same centrelines and
## same flicker frames as the map's, so it still moves like the map's.
## (Widths are StoryRift's own _build_rift numbers: 10.4 tall, 1.8 wide.)
const TEAR_H: float = 10.4
const TEAR_JAG: float = 1.05
const TEAR_STEPS: int = 11
const TEAR_WIDTHS: Array[float] = [5.4, 4.7, 4.0]   # void, edge, core


func _widen_tear(rift: StoryRift) -> void:
	var layers: Array = rift.get("_flicker_layers")
	var frames_n: int = int(rift.get("_frames"))
	if layers.size() < 3:
		return
	var lines: Array = []
	for f in frames_n:
		lines.append(rift._zigzag_line(TEAR_H, TEAR_JAG, TEAR_STEPS, float(f) / float(frames_n)))
	for li in 3:
		var entry: Dictionary = layers[li]
		var frames: Array = []
		for line: PackedVector3Array in lines:
			frames.append(rift._zigzag_mesh(line, TEAR_WIDTHS[li]))
		entry["frames"] = frames
		for mi: MeshInstance3D in entry["instances"]:
			mi.mesh = frames[0]


## [crack moves back] / [crack moves closer] / [crack moves to left] ...:
## the tear drifts across the stage, the still world behind it coming along.
func _move_crack(st: Dictionary) -> void:
	var to: Vector3 = _crack_pos
	var dest: String = String(st.get("to", ""))
	var dist: float = float(st.get("dist", 2.5))
	match String(st["move"]):
		"to":
			if not MARKS.has(dest):
				push_warning("Cutscene: crack can't move to '%s'" % dest)
				return
			to = MARKS[dest]
		"back", "away":
			to = _crack_pos + Vector3(0, 0, -dist)
		"closer", "forward", "near":
			to = _crack_pos + Vector3(0, 0, dist)
		"left":
			to = _crack_pos + Vector3(-dist, 0, 0)
		"right":
			to = _crack_pos + Vector3(dist, 0, 0)
	var dur: float = float(st.get("dur", 0.0))
	if dur <= 0.0:
		dur = clampf(_crack_pos.distance_to(to) / 1.6, 0.8, 4.0)
	_crack_pos = to
	if _crack == null or not is_instance_valid(_crack):
		return
	_sfx.play("whoosh_cut", -14.0, 0.6)
	var tw: Tween = create_tween()
	tw.tween_property(_crack, "position", to, dur).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished


func _close_crack(instant: bool) -> void:
	if _crack == null or not is_instance_valid(_crack):
		_crack = null
		return
	var c: Node3D = _crack
	_crack = null
	_outside_live(false)
	_sfx.loop_stop("crack_hum", 0.4)
	if instant:
		c.queue_free()
		return
	_sfx.play("crack_close", -3.0)
	_last_big_ms = Time.get_ticks_msec()
	_sparkle(c.global_position + Vector3(0, 1.5, 0), Color(0.95, 0.6, 1.0))
	var tw: Tween = create_tween()
	tw.tween_property(c, "scale", Vector3(0.02, 0.02, 0.02), 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_callback(c.queue_free)


## The still world: the city in its own viewport and world, a camera that rides
## along with this one (see _portal_camera), flat grey light, and a stage of its
## own for anyone who is out there.
func _build_outside() -> void:
	if _outside_vp != null:
		return
	_outside_vp = SubViewport.new()
	var screen: Vector2 = get_viewport().get_visible_rect().size
	_outside_vp.size = Vector2i(maxi(64, int(screen.x * OUTSIDE_RES_SCALE)), maxi(64, int(screen.y * OUTSIDE_RES_SCALE)))
	_outside_vp.own_world_3d = true
	_outside_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_outside_vp)
	var data: StoryMapData = StoryMapData.load_from(MAP_JSON)
	if ResourceLoader.exists(CITY_SCENE):
		var city: Node = (load(CITY_SCENE) as PackedScene).instantiate()
		_outside_vp.add_child(city)
		var anchors: Node = city.get_node_or_null("RiftAnchors")
		if anchors != null:
			var overrides: Dictionary = {}
			for child in anchors.get_children():
				var marker := child as Node3D
				if marker != null and String(marker.name).begins_with("Rift_"):
					overrides[String(marker.name).substr(5)] = marker.transform
			data.apply_anchor_overrides(overrides)
	var id: String = _outside_id()
	var at: Vector3 = data.position_of(id) if data.has_node_id(id) else data.hub_position
	var face: Vector3 = data.facing_of(id) if data.has_node_id(id) else Vector3(0, 0, 1)
	face.y = 0.0
	face = face.normalized()
	# Standing in the rift, -Z looking out at the street it fronts onto.
	_outside_anchor = Transform3D(Basis.looking_at(face, Vector3.UP), at)
	# Overcast, flat, drained: nothing out there sings back.
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.55, 0.58, 0.64)
	psm.sky_horizon_color = Color(0.72, 0.74, 0.76)
	psm.ground_horizon_color = Color(0.6, 0.6, 0.62)
	psm.ground_bottom_color = Color(0.3, 0.3, 0.32)
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color(0.7, 0.72, 0.75)
	env.fog_density = 0.006
	env.adjustment_enabled = true
	env.adjustment_saturation = 0.45
	var we := WorldEnvironment.new()
	we.environment = env
	_outside_vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 0.7
	sun.light_color = Color(0.92, 0.93, 0.95)
	sun.shadow_enabled = true
	_outside_vp.add_child(sun)
	_outside_cam = Camera3D.new()
	_outside_cam.far = 600.0
	_outside_vp.add_child(_outside_cam)
	_outside_cam.current = true
	# Their stage: 7 m out in the street, facing back at the rift.
	_outside_stage = Node3D.new()
	_outside_vp.add_child(_outside_stage)
	_outside_stage.global_position = at + face * 7.0
	_outside_stage.rotation.y = atan2(-face.x, -face.z)


## Takes the still world down safely. The crack's material is showing that
## viewport's picture; freeing the viewport while anything still points at its
## texture crashes the engine outright (no error, the game just closes). So:
## unhook the picture from every material, stop the viewport drawing, free the
## cracks, let two frames go by so nothing is mid-render, and only then free it.
func _teardown_outside() -> void:
	if _outside_vp == null:
		return
	for r: StoryRift in [_crack, _crack_ready]:
		if r != null and is_instance_valid(r) and r.has_meta("mat"):
			(r.get_meta("mat") as ShaderMaterial).set_shader_parameter("view", null)
	_outside_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for r2: StoryRift in [_crack, _crack_ready]:
		if r2 != null and is_instance_valid(r2):
			r2.queue_free()
	_crack = null
	_crack_ready = null
	await get_tree().process_frame
	await get_tree().process_frame
	if _outside_vp != null and is_instance_valid(_outside_vp):
		_outside_vp.queue_free()
	_outside_vp = null
	_outside_stage = null
	_outside_cam = null
	await get_tree().process_frame


## Keeps the camera out there where this camera would be if the tear were the
## city's rift: same offset from the tear, same lens. Its near plane sits at the
## tear, so whatever stands behind the rift in the city (a wall, a house) is
## never drawn over the view.
func _portal_camera() -> void:
	if _outside_cam == null or _crack == null or not is_instance_valid(_crack):
		return
	var tear := Transform3D(_stage.global_transform.basis.orthonormalized(), _crack.global_position + Vector3(0, 1.5, 0))
	var anchor := Transform3D(_outside_anchor.basis, _outside_anchor.origin + Vector3(0, 1.5, 0))
	_outside_cam.global_transform = anchor * tear.affine_inverse() * _cam.global_transform
	_outside_cam.fov = _cam.fov
	var dist: float = _cam.global_position.distance_to(tear.origin)
	_outside_cam.near = clampf(dist - 1.2, 0.05, 40.0)


## The window redraws every frame while the crack is open (the shot can move
## at any time) and not at all once it is shut.
func _outside_live(_on: bool) -> void:
	if _outside_vp == null:
		return
	var open: bool = _crack != null and is_instance_valid(_crack)
	_outside_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if open else SubViewport.UPDATE_DISABLED


## [rift opens at back]: the map's rift tears open at a mark. In a city street
## the level's own rift is already standing there, so it flares instead.
func _rift(what: String, at: String) -> void:
	if what.begins_with("close"):
		if _city_rift != null and is_instance_valid(_city_rift) and not _city_rift.is_closed():
			_sfx.play("crack_close", -1.0)
			_sfx.play("flash", -6.0)
			_last_big_ms = Time.get_ticks_msec()
			_flash.color.a = 0.6 * maxf(GameConfig.flash_scale(), 0.3)
			create_tween().tween_property(_flash, "color:a", 0.0, 0.6)
			_shake = maxf(_shake, 0.9)
			_sparkle(_city_rift.global_position + Vector3(0, 2.0, 0), _city_rift.accent, true)
			# Closed, it stays where it was, dimmed: the same as on the map.
			_city_rift.set_closed(true)
			var crt: Tween = create_tween()
			crt.tween_property(_city_rift, "scale", Vector3(0.6, 0.85, 0.6), 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			crt.tween_property(_city_rift, "scale", Vector3.ONE, 0.5).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
			return
		for r: Node3D in _rifts:
			if is_instance_valid(r) and r.has_meta("is_rift"):
				var tw: Tween = create_tween()
				tw.tween_property(r, "scale", Vector3.ONE * 0.01, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
				tw.tween_callback(r.queue_free)
		return
	_sfx.play("rift_flare", -5.0)
	_last_big_ms = Time.get_ticks_msec()
	if _city_rift != null and is_instance_valid(_city_rift):
		_flare(_city_rift)
		return
	var id: String = _outside_id() if _script.outside != "" else "level_1"
	var rift: StoryRift = _make_rift(_stage, id, _mark(at), CRACK_SCALE, true)
	rift.set_meta("is_rift", true)
	var shaft: Node3D = rift.get("_shaft")
	if shaft != null:
		shaft.visible = false
	_rifts.append(rift)
	_sparkle(rift.global_position + Vector3(0, 1.5, 0), _accent_of(id))


## A rift surging: the flash and overdrive the map plays when it takes Meeko.
func _flare(rift: StoryRift) -> void:
	rift.set("_flash", 0.55)
	rift.set("_drive", 4.0)
	var tw: Tween = create_tween()
	tw.tween_property(rift, "_drive", 1.0, 1.4)
	_sparkle(rift.global_position + Vector3(0, 2.0, 0), rift.accent)


## Someone shaking where they stand (scared, or too excited to keep still).
func _tremble(root: Node3D, secs: float) -> void:
	var home: Vector3 = root.position
	var t: float = 0.0
	while t < secs and is_instance_valid(root):
		root.position = home + Vector3(randf_range(-0.035, 0.035), 0, randf_range(-0.02, 0.02))
		await get_tree().process_frame
		t += get_process_delta_time()
	if is_instance_valid(root):
		root.position = home


## [lights off] / [lights on]: the rift's neon dark, or waking up from the
## nearest strip to the farthest arch, like the track lighting up for a song.
func _lights(on: bool) -> void:
	var bits: Array[Node3D] = []
	for b: Node3D in _glow_bits:
		if is_instance_valid(b):
			bits.append(b)
	if not on:
		for b: Node3D in bits:
			b.visible = false
		# Dark rift, near-silent hum.
		_sfx.loop("rift_hum", -32.0, 0.2)
		return
	_sfx.play("lights_wave", -3.0)
	_sfx.loop("rift_hum", -15.0, 2.2)
	bits.sort_custom(func(x: Node3D, y: Node3D) -> bool: return x.position.z > y.position.z)
	var n: int = bits.size()
	const WAVE_S: float = 2.2
	for i in n:
		bits[i].visible = true
		if i % 6 == 5:
			await get_tree().create_timer(WAVE_S / float(maxi(1, n / 6))).timeout


## [energy gathers at center]: Meeko's birth. The rift pulls its light into
## one point, and lets it go. Timed to the birth_gather / birth_burst sounds
## (CutsceneSfx.BIRTH_* and birth_beats(), so picture and sound share a clock):
##
##   build-up   streams of light spiral in from all round the space; three
##              rings orbit the forming core, tightening and speeding up; the
##              core swells, jolting on every heartbeat, and each heartbeat
##              sends a pulse rippling out across the floor, faster and faster;
##              the ground starts to shake
##   implode    everything is sucked into the core, the light dies, silence
##   burst      a crack of white, a shockwave racing across the floor, a pillar
##              of light up into the sky, the whole screen rippling, light
##              thrown out in every direction, a hard shake
## (the next line usually makes him appear there).
func _gather(at: String) -> void:
	var p: Vector3 = _stage.to_global(_mark(at if MARKS.has(at) else "center") + Vector3(0, 0.95, 0))
	var floor_p: Vector3 = _stage.to_global(_mark(at if MARKS.has(at) else "center") + Vector3(0, 0.03, 0))
	var col := Color(1.0, 0.62, 1.0)
	_sfx.play("birth_gather", -6.0)
	var t0: int = Time.get_ticks_msec()
	var up: float = CutsceneSfx.BIRTH_IMPLODE

	# Streams: long slivers of light spiralling inward.
	var sl := BoxMesh.new()
	sl.size = Vector3(0.025, 0.42, 0.025)
	sl.material = NeonMat.orb(Color(1.0, 0.8, 1.0), 5.0)
	var streams := CPUParticles3D.new()
	streams.amount = 280
	streams.lifetime = 1.5
	streams.mesh = sl
	streams.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE_SURFACE
	streams.emission_sphere_radius = 9.0
	streams.gravity = Vector3.ZERO
	streams.radial_accel_min = -16.0
	streams.radial_accel_max = -11.0
	streams.tangential_accel_min = 5.0
	streams.tangential_accel_max = 9.0
	streams.initial_velocity_min = 0.0
	streams.initial_velocity_max = 0.5
	streams.particle_flag_align_y = true
	streams.scale_amount_min = 0.5
	streams.scale_amount_max = 1.3
	add_child(streams)
	streams.global_position = p
	streams.emitting = true

	# The core, and its light.
	var core := MeshInstance3D.new()
	var cm := SphereMesh.new()
	cm.radius = 0.5
	cm.height = 1.0
	core.mesh = cm
	core.material_override = NeonMat.orb(Color(1.0, 0.8, 1.0), 10.0)
	core.scale = Vector3.ONE * 0.02
	add_child(core)
	core.global_position = p
	var light := OmniLight3D.new()
	light.light_color = col
	light.light_energy = 0.0
	light.omni_range = 12.0
	core.add_child(light)
	# Three orbiting rings, tilted differently, tightening as it builds.
	var rings: Array[MeshInstance3D] = []
	for k in 3:
		var r := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 1.0
		tm.outer_radius = 1.05
		tm.rings = 48
		r.mesh = tm
		r.material_override = NeonMat.ring(Color.from_hsv(0.8 + 0.06 * k, 0.55, 1.0), 6.0)
		add_child(r)
		r.global_position = p
		r.rotation = Vector3(0.6 * k + 0.4, 0.9 * k, 0.3 * k)
		rings.append(r)

	# Build-up: run it frame by frame against the shared clock.
	var beats: PackedFloat32Array = CutsceneSfx.birth_beats()
	var next_beat: int = 0
	var jolt: float = 0.0
	while is_inside_tree():
		var t: float = float(Time.get_ticks_msec() - t0) / 1000.0
		if t >= up:
			break
		var k: float = t / up
		var dt: float = get_process_delta_time()
		if next_beat < beats.size() and t >= beats[next_beat]:
			next_beat += 1
			jolt = 1.0
			_floor_pulse(floor_p, col, 0.35 + 0.65 * k)
		jolt = maxf(0.0, jolt - dt * 7.0)
		core.scale = Vector3.ONE * (0.02 + 0.55 * k * k + 0.12 * jolt * k)
		light.light_energy = 1.0 + 7.0 * k + 4.0 * jolt
		for j in rings.size():
			var rr: MeshInstance3D = rings[j]
			var sz: float = lerpf(2.4, 0.55, k * k)
			rr.scale = Vector3.ONE * sz
			rr.rotate_object_local(Vector3(0, 0, 1) if j % 2 == 0 else Vector3(1, 0, 0), dt * (1.5 + 9.0 * k * k) * (1.0 if j != 1 else -1.0))
		_shake = maxf(_shake, 0.15 + 0.7 * k * k)
		await get_tree().process_frame

	# Implode: everything into the core, the light goes out, silence.
	streams.emitting = false
	var imp: Tween = create_tween().set_parallel()
	imp.tween_property(core, "scale", Vector3.ONE * 0.06, 0.18).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	imp.tween_property(light, "light_energy", 0.2, 0.18)
	for rr2: MeshInstance3D in rings:
		imp.tween_property(rr2, "scale", Vector3.ONE * 0.02, 0.18).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	var hold: float = CutsceneSfx.BIRTH_LEN - up
	await get_tree().create_timer(hold).timeout
	_shake = 0.0

	# Burst.
	_sfx.play("birth_burst", 0.0)
	_last_big_ms = Time.get_ticks_msec()
	_shake = 1.8
	_flash.color.a = 1.0 * maxf(GameConfig.flash_scale(), 0.35)
	create_tween().tween_property(_flash, "color:a", 0.0, 0.9).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	core.queue_free()
	for rr3: MeshInstance3D in rings:
		rr3.queue_free()
	get_tree().create_timer(1.6).timeout.connect(streams.queue_free)
	_shockwave(floor_p, col)
	_light_pillar(floor_p, col)
	_burst_particles(p, col)
	_screen_ripple(p)
	var big := OmniLight3D.new()
	big.light_color = Color(1.0, 0.85, 1.0)
	big.light_energy = 16.0
	big.omni_range = 22.0
	add_child(big)
	big.global_position = p
	var bt: Tween = create_tween()
	bt.tween_property(big, "light_energy", 0.0, 1.4).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	bt.tween_callback(big.queue_free)


# ── The rift answering Meeko ────────────────────────────────────────────────
# He's made of the rift's music, so in the rift it answers him: every step
# sends light across the floor and brightens the neon round his feet (with the
# note the step already plays), pointing lights up whatever he points at with
# a chime, and jumps, cheers and waves get their own chords. The city never
# answers — the normal world doesn't sing.

## Colours for the five step notes, low to high.
const NOTE_COLS: Array[Color] = [Color(1.0, 0.45, 0.85), Color(0.85, 0.5, 1.0),
	Color(0.55, 0.6, 1.0), Color(0.45, 0.9, 1.0), Color(1.0, 0.95, 0.6)]


## Meeko's own rift (PLACE: rift home). Only his rift knows him: it lights up
## and sings for his steps and gestures. Anyone else's rift doesn't.
var _rift_home: bool = false


func _rift_alive() -> bool:
	return _rift_home and _city_rift == null and not _glow_bits.is_empty()


func _rift_step(at: Vector3, note: int, k: float) -> void:
	if not _rift_alive():
		return
	_floor_pulse(at + Vector3(0, 0.03, 0), NOTE_COLS[note], 0.5 * k, 1.6, 0.5)
	_glow_pulse(at, 3.2, 1.6 * k)


## Brightens the neon near `center` for a moment. With `dir`, only what lies
## within the cone (dot > `cone`) lights, in a wave travelling outward
## (`delay_per_m` seconds per metre).
func _glow_pulse(center: Vector3, radius: float, amount: float, dir: Vector3 = Vector3.ZERO,
		cone: float = -2.0, delay_per_m: float = 0.0) -> void:
	for b: Node3D in _glow_bits:
		if not is_instance_valid(b) or not b.is_visible_in_tree():
			continue
		var d: Vector3 = b.global_position - center
		var dist: float = d.length()
		if dist > radius:
			continue
		if cone > -2.0 and dir.dot(d / maxf(dist, 0.001)) < cone:
			continue
		var mats: Array = []
		var mi := b as MeshInstance3D
		if mi != null:
			mats.append(mi.material_override)
		for c in b.get_children():
			var cm := c as MeshInstance3D
			if cm != null:
				mats.append(cm.material_override)
		var fall: float = 1.0 - dist / radius
		for m in mats:
			var sm := m as ShaderMaterial
			if sm == null:
				continue
			if not sm.has_meta("base_e"):
				var e0: Variant = sm.get_shader_parameter("energy")
				sm.set_meta("base_e", float(e0) if e0 != null else 3.0)
			var base: float = float(sm.get_meta("base_e"))
			var peak: float = base * (1.0 + amount * fall)
			var tw: Tween = create_tween()
			if delay_per_m > 0.0:
				tw.tween_interval(dist * delay_per_m)
			tw.tween_method(func(e: float) -> void: sm.set_shader_parameter("energy", e), peak, base, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## Pointing: a streak of light flies from his hand the way he points, the neon
## that way lights up in a wave behind it, and the rift chimes.
func _rift_point(a: Dictionary) -> void:
	await get_tree().create_timer(0.22).timeout   # the arm comes up
	var root: Node3D = a["root"]
	if not is_instance_valid(root):
		return
	var fwd: Vector3 = root.global_transform.basis.z.normalized()
	var origin: Vector3 = root.global_position + Vector3(0, float(a.get("height", 1.5)) * 0.78, 0) + fwd * 0.4
	_sfx.play("step_rift_4", -5.0, 2.0)
	_sfx.play("step_rift_2", -8.0, 2.0)
	get_tree().create_timer(0.12).timeout.connect(func() -> void: _sfx.play("step_rift_3", -7.0, 2.0))
	var orb := MeshInstance3D.new()
	var om := SphereMesh.new()
	om.radius = 0.07
	om.height = 0.14
	orb.mesh = om
	orb.material_override = NeonMat.orb(Color(1.0, 0.9, 0.7), 9.0)
	add_child(orb)
	orb.global_position = origin
	var ol := OmniLight3D.new()
	ol.light_color = Color(1.0, 0.85, 0.7)
	ol.light_energy = 3.0
	ol.omni_range = 4.0
	orb.add_child(ol)
	var tw: Tween = create_tween()
	tw.tween_property(orb, "global_position", origin + fwd * 11.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func() -> void: _sparkle(orb.global_position, Color(1.0, 0.85, 0.6), true))
	tw.tween_callback(orb.queue_free)
	_glow_pulse(origin, 40.0, 3.0, fwd, 0.6, 0.035)


## Cheering: a rising arpeggio and the rift flaring all round him.
func _rift_cheer(a: Dictionary) -> void:
	var root: Node3D = a["root"]
	for i in 5:
		get_tree().create_timer(0.08 * i).timeout.connect(func() -> void: _sfx.play("step_rift_%d" % i, -6.0, 2.0))
	_floor_pulse(root.global_position + Vector3(0, 0.03, 0), NOTE_COLS[4], 1.0, 5.0, 0.9)
	_glow_pulse(root.global_position, 12.0, 2.5, Vector3.ZERO, -2.0, 0.03)


## A chord from the step notes (by index), with a floor pulse.
func _rift_chord(a: Dictionary, notes: Array, k: float) -> void:
	var root: Node3D = a["root"]
	for n: int in notes:
		_sfx.play("step_rift_%d" % n, -7.0, 2.0 if k < 0.5 else 1.0)
	_floor_pulse(root.global_position + Vector3(0, 0.03, 0), NOTE_COLS[int(notes[notes.size() - 1])], k, 2.0 + 2.5 * k, 0.6)
	_glow_pulse(root.global_position, 4.0 + 4.0 * k, 1.8 * k)


## A ring of light expanding across the floor from `at` (a heartbeat).
func _floor_pulse(at: Vector3, col: Color, strength: float, size: float = 7.0, dur: float = 1.1) -> void:
	var r := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 1.0
	tm.outer_radius = 1.04
	tm.rings = 64
	tm.ring_segments = 6
	r.mesh = tm
	var m: ShaderMaterial = NeonMat.ring(col, 5.0 * strength)
	r.material_override = m
	r.scale = Vector3(0.2, 0.3, 0.2)
	add_child(r)
	r.global_position = at
	var tw: Tween = create_tween().set_parallel()
	tw.tween_property(r, "scale", Vector3(size, 0.3, size), dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(e: float) -> void: m.set_shader_parameter("energy", e), 5.0 * strength, 0.0, dur)
	tw.chain().tween_callback(r.queue_free)


## The birth's shockwave: a bright ring racing out across the whole floor.
func _shockwave(at: Vector3, col: Color) -> void:
	for k in 2:
		var r := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 1.0
		tm.outer_radius = 1.06 + 0.06 * k
		tm.rings = 96
		tm.ring_segments = 6
		r.mesh = tm
		var m: ShaderMaterial = NeonMat.ring(Color(1, 0.92, 1) if k == 0 else col, 12.0)
		r.material_override = m
		r.scale = Vector3(0.1, 0.4, 0.1)
		add_child(r)
		r.global_position = at
		var dur: float = 0.8 + 0.35 * k
		var tw: Tween = create_tween().set_parallel()
		tw.tween_property(r, "scale", Vector3(16.0, 0.4, 16.0), dur).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		tw.tween_method(func(e: float) -> void: m.set_shader_parameter("energy", e), 12.0, 0.0, dur)
		tw.chain().tween_callback(r.queue_free)


## A pillar of light up into the sky, thinning away.
func _light_pillar(at: Vector3, col: Color) -> void:
	var pil := MeshInstance3D.new()
	var cy := CylinderMesh.new()
	cy.top_radius = 0.5
	cy.bottom_radius = 0.7
	cy.height = 40.0
	cy.radial_segments = 24
	pil.mesh = cy
	var m: ShaderMaterial = NeonMat.orb(Color(1.0, 0.85, 1.0), 8.0)
	pil.material_override = m
	add_child(pil)
	pil.global_position = at + Vector3(0, 20.0, 0)
	var tw: Tween = create_tween().set_parallel()
	tw.tween_property(pil, "scale", Vector3(0.02, 1.0, 0.02), 1.3).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	tw.tween_method(func(e: float) -> void: m.set_shader_parameter("energy", e), 8.0, 0.0, 1.3)
	tw.chain().tween_callback(pil.queue_free)


## Light thrown out in every direction.
func _burst_particles(at: Vector3, col: Color) -> void:
	var sl := BoxMesh.new()
	sl.size = Vector3(0.03, 0.5, 0.03)
	sl.material = NeonMat.orb(Color(1.0, 0.85, 1.0), 6.0)
	var e := CPUParticles3D.new()
	e.one_shot = true
	e.amount = 260
	e.lifetime = 1.3
	e.explosiveness = 1.0
	e.mesh = sl
	e.direction = Vector3.UP
	e.spread = 180.0
	e.initial_velocity_min = 7.0
	e.initial_velocity_max = 16.0
	e.damping_min = 6.0
	e.damping_max = 10.0
	e.gravity = Vector3(0, -2.0, 0)
	e.particle_flag_align_y = true
	e.scale_amount_min = 0.5
	e.scale_amount_max = 1.4
	add_child(e)
	e.global_position = at
	e.emitting = true
	get_tree().create_timer(2.0).timeout.connect(e.queue_free)
	# And glitter left drifting down afterwards.
	var gm := SphereMesh.new()
	gm.radius = 0.025
	gm.height = 0.05
	gm.radial_segments = 6
	gm.rings = 3
	gm.material = NeonMat.orb(col, 6.0)
	var g := CPUParticles3D.new()
	g.one_shot = true
	g.amount = 120
	g.lifetime = 3.5
	g.explosiveness = 0.9
	g.mesh = gm
	g.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	g.emission_sphere_radius = 1.2
	g.direction = Vector3.UP
	g.spread = 180.0
	g.initial_velocity_min = 1.0
	g.initial_velocity_max = 4.0
	g.damping_min = 2.0
	g.damping_max = 3.0
	g.gravity = Vector3(0, -0.35, 0)
	add_child(g)
	g.global_position = at
	g.emitting = true
	get_tree().create_timer(4.0).timeout.connect(g.queue_free)


## The whole picture bending in a ring that travels out from `world_at`.
func _screen_ripple(world_at: Vector3) -> void:
	if _cam == null or _ui == null:
		return
	var rect := ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/story/screen_ripple.gdshader")
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var sp: Vector2 = _cam.unproject_position(world_at) / vs
	m.set_shader_parameter("center", sp)
	m.set_shader_parameter("aspect", vs.x / maxf(vs.y, 1.0))
	rect.material = m
	_ui.add_child(rect)
	_ui.move_child(rect, 0)
	var tw: Tween = create_tween().set_parallel()
	tw.tween_method(func(v: float) -> void: m.set_shader_parameter("radius", v), 0.0, 1.6, 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float) -> void: m.set_shader_parameter("strength", v), 0.07 * maxf(GameConfig.flash_scale(), 0.4), 0.0, 1.0)
	tw.chain().tween_callback(rect.queue_free)


func _sparkle(at: Vector3, col: Color, silent: bool = false) -> void:
	if not silent and Time.get_ticks_msec() - _last_big_ms > 300:
		_sfx.play("sparkle", -9.0, randf_range(0.94, 1.08))
	var sm := SphereMesh.new()
	sm.radius = 0.05
	sm.height = 0.1
	sm.radial_segments = 6
	sm.rings = 3
	sm.material = NeonMat.orb(col, 7.0)
	var e := CPUParticles3D.new()
	e.one_shot = true
	e.amount = 60
	e.lifetime = 0.9
	e.explosiveness = 0.9
	e.mesh = sm
	e.direction = Vector3.UP
	e.spread = 180.0
	e.initial_velocity_min = 1.5
	e.initial_velocity_max = 4.0
	e.gravity = Vector3(0, -1.5, 0)
	e.damping_min = 1.0
	e.damping_max = 2.0
	add_child(e)
	e.global_position = at
	e.emitting = true
	get_tree().create_timer(1.4).timeout.connect(e.queue_free)


func _set_music(what: String) -> void:
	if _music == null:
		_music = AudioStreamPlayer.new()
		_music.bus = "Music" if AudioServer.get_bus_index("Music") >= 0 else "Master"
		add_child(_music)
	if what == "" or what == "none" or what == "stop":
		var tw: Tween = create_tween()
		tw.tween_property(_music, "volume_db", -60.0, 1.0)
		tw.tween_callback(_music.stop)
		return
	var stream: AudioStream = load(what) as AudioStream if ResourceLoader.exists(what) else null
	if stream == null:
		_notes.text += ("\n" if _notes.text != "" else "") + "Music not found: %s" % what
		return
	_music.stream = stream
	_music.volume_db = 0.0
	_music.play()


func _build_camera() -> void:
	_cam = Camera3D.new()
	_cam.fov = 50.0
	_cam.far = 900.0
	add_child(_cam)
	_cam.current = true
	_cam.look_at_from_position(_stage.to_global(Vector3(0, 2.6, 9.5)), _stage.to_global(Vector3(0, 1.1, 0)), Vector3.UP)


# ══════════════════════════════════════════════════════════════════════════════
#  Overlay
# ══════════════════════════════════════════════════════════════════════════════

func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 10
	add_child(_ui)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)
	for k in 2:
		var b := ColorRect.new()
		b.color = Color(0, 0, 0)
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(b)
		_bars.append(b)
	_bubble = SpeechBubble.new()
	root.add_child(_bubble)
	_prompt = UiStyle.label("▶  A / ENTER", UiStyle.caption(3.0), int(12 * _s), Color.WHITE)
	_prompt.self_modulate = Color(1, 1, 1, 0.85)
	_prompt.visible = false
	root.add_child(_prompt)
	_skip_lbl = UiStyle.label("HOLD  ESC / B  TO SKIP", UiStyle.caption(3.0), int(11 * _s), Color.WHITE)
	_skip_lbl.self_modulate = Color(1, 1, 1, 0.55)
	root.add_child(_skip_lbl)
	_skip_bar = ColorRect.new()
	_skip_bar.color = Color(0.85, 0.4, 1.0)
	_skip_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_skip_bar)
	_notes = UiStyle.label("", UiStyle.caption(1.0), int(12 * _s), Color(1, 0.5, 0.5))
	_notes.position = Vector2(20, 20) * _s
	root.add_child(_notes)
	_flash = ColorRect.new()
	_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_flash.color = Color(1, 1, 1, 0)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_flash)
	_fade = ColorRect.new()
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fade.color = Color(0, 0, 0, 1)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_fade)


func _tween_fade(to: float, secs: float) -> void:
	var tw: Tween = create_tween()
	tw.tween_property(_fade, "color:a", to, maxf(secs, 0.01))
	await tw.finished


func _process(delta: float) -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var bh: float = vp.y * LETTERBOX
	_bars[0].position = Vector2.ZERO
	_bars[0].size = Vector2(vp.x, bh)
	_bars[1].position = Vector2(0, vp.y - bh)
	_bars[1].size = Vector2(vp.x, bh)
	_skip_lbl.position = Vector2(vp.x - 260.0 * _s, vp.y - bh - 30.0 * _s)
	_skip_bar.position = _skip_lbl.position + Vector2(0, 20.0 * _s)
	_skip_bar.size = Vector2(220.0 * _s * clampf(_skip_t / SKIP_HOLD_S, 0.0, 1.0), 3.0 * _s)
	# The bubble follows its speaker's head.
	if _speaker != "" and _actors.has(_speaker):
		var root: Node3D = _actors[_speaker]["root"]
		var head: Vector3 = root.global_position + Vector3(0, float(_actors[_speaker].get("height", 1.8)) + 0.12, 0)
		if not _cam.is_position_behind(head):
			_bubble.point_at(_cam.unproject_position(head))
	elif _speaker != "":
		_bubble.point_at(Vector2(vp.x * 0.5, vp.y * 0.62))   # someone off screen
	_prompt.position = Vector2(vp.x * 0.5 - 60.0 * _s, vp.y - bh - 34.0 * _s)
	# Hold to skip.
	var held: bool = Input.is_action_pressed("ui_cancel") or Input.is_key_pressed(KEY_ESCAPE) \
		or Input.is_joy_button_pressed(0, JOY_BUTTON_START)
	_skip_t = _skip_t + delta if held else maxf(0.0, _skip_t - delta * 3.0)
	if _skip_t >= SKIP_HOLD_S and not _skipping:
		_skipping = true
	if _crack != null and is_instance_valid(_crack) and _crack.has_meta("mat"):
		(_crack.get_meta("mat") as ShaderMaterial).set_shader_parameter("t", float(Time.get_ticks_msec()) / 1000.0)
	_portal_camera()
	_babble()
	_scanner_beeps(delta)
	# Orbit shots and shake.
	for r: Node3D in _rifts:
		if is_instance_valid(r) and r.has_meta("spin"):
			r.rotation += (r.get_meta("spin") as Vector3) * delta
	if not _orbit.is_empty():
		_orbit["angle"] = float(_orbit["angle"]) + delta * 0.35
		var c: Vector3 = _actor_pos(String(_orbit["target"]))
		var ang: float = float(_orbit["angle"])
		var p: Vector3 = c + Vector3(sin(ang) * 4.5, 1.7, cos(ang) * 4.5)
		_cam.look_at_from_position(_stage.to_global(p), _stage.to_global(c + Vector3(0, 1.2, 0)), Vector3.UP)
	_shake = maxf(0.0, _shake - delta * 2.5)
	var sh: float = _shake * _shake * 0.15 * GameConfig.flash_scale()
	_cam.h_offset = randf_range(-sh, sh)
	_cam.v_offset = randf_range(-sh, sh)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or not event.is_pressed():
		return
	var mb := event as InputEventMouseButton
	if event.is_action("ui_accept") or (mb != null and mb.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_A):
		_advance = true
		get_viewport().set_input_as_handled()


func _finish() -> void:
	if _done:
		return
	_done = true
	_bubble.hide_bubble()
	_sfx.stop_all(0.5)
	await _tween_fade(1.0, 0.5)
	await _teardown_outside()
	var id: String = String(Run.get("cutscene_id"))
	if id != "" and not bool(Run.get("cutscene_rewatch")):
		Save.mark_cutscene_seen(id)
	# Watching a run of them: on to the next.
	var queue: Array[String] = Run.cutscene_queue
	while not queue.is_empty():
		var next: String = queue.pop_front()
		if exists(next):
			Run.set("cutscene_id", next)
			get_tree().change_scene_to_file.call_deferred(scene_file_path)
			return
	var then: String = String(Run.get("cutscene_then"))
	Run.set("cutscene_id", "")
	Run.set("cutscene_then", "")
	Run.set("cutscene_rewatch", false)
	get_tree().change_scene_to_file(then if then != "" else "res://scenes/Main.tscn")


## Every story cutscene there is, in story order: before_level_1,
## after_level_1, before_level_2 ... (what's in data/cutscenes, by level number).
static func story_order() -> Array[String]:
	var found: Array = []
	for f: String in DirAccess.get_files_at(SCRIPT_DIR):
		if not f.ends_with(".txt"):
			continue
		var id: String = f.get_basename()
		var when: int = 0 if id.begins_with("before_level_") else (1 if id.begins_with("after_level_") else -1)
		if when < 0:
			continue
		var n: int = int(id.get_slice("_level_", 1))
		found.append([n * 2 + when, id])
	found.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	var out: Array[String] = []
	for e: Array in found:
		out.append(String(e[1]))
	return out
