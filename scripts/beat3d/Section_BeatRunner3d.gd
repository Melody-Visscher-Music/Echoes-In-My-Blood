extends Node3D

@export_file("*.json") var beatmap_json_path: String = ""
@export var song_stream: AudioStream

@export var judge_window_s: float = 0.16
@export var gate_depth: float = 1.1
@export var lane_blocker_width: float = 1.7
@export var lane_blocker_height: float = 2.5

# Wall-jump climb: number of jumps (= rainbow ledges). Editable in the Inspector. Drives
# BOTH the scored wall gates (_gen_wall_jump) and the geometry slots
# (_spawn_wj_geometry_on_path). An authored wj_kit asset is measured and FIT to this count,
# so any value works in the same kit.
@export_range(2, 16, 1) var wall_jump_count: int = 8

@export var jump_hurdle_height: float = 0.9
@export var slide_bar_y: float = 1.65
@export var slide_bar_height: float = 0.45

@export var melody_world_color: Color = Color(0.984, 0.68, 1.0, 0.0)
@export var fx_world_color: Color = Color(1.0, 1.0, 1.0, 0.0)

@onready var music: AudioStreamPlayer = $Music
@onready var player: BeatRunnerPlayer = $Player
@onready var gates_root: Node3D = $Gates
@onready var world_fx_root: Node3D = $WorldFX
@onready var floor_mesh: MeshInstance3D    = $Track/FloorBody/FloorMesh
@onready var _floor_body: StaticBody3D     = $Track/FloorBody
@warning_ignore("unused_private_class_variable")
@onready var _floor_col: CollisionShape3D  = $Track/FloorBody/CollisionShape3D
@export var color_cycle_enabled: bool = true
@export var color_cycle_period_s: float = 14.0
@export var color_cycle_gate_blend: float = 0.18
@export var color_cycle_floor_blend: float = 0.85

@export var cycle_color_a: Color = Color(1.00, 0.45, 0.70, 1.0) # pink
@export var cycle_color_b: Color = Color(0.45, 0.82, 1.00, 1.0) # baby blue
# Two separate jobs, both sourced from Options:
#  - GameConfig.level_color_a/b are the LEFT/RIGHT lane identity colors —
#    read directly by _action_color(), always in effect, no toggle.
#  - cycle_color_a here is also the static ambient color used for the
#    floor/world glow whenever color_cycle_enabled is false (no animation).
#    cycle_color_b is unused for the ambient system — while the cycle is
#    enabled that ambient color is randomized on purpose (see
#    _random_cycle_stop_color), not driven by either swatch.
# cycle_color_c / cycle_color_d have been retired entirely.
@export_enum("tutorial_fixed", "song_seeded", "run_random") var runner_pattern_mode: String = "run_random"
@export var runner_seed_override: int = 0
@export_range(0.0, 1.0, 0.01) var runner_randomness: float = 0.35
@export var auto_quit_after_song: bool = true
@export var auto_quit_delay_s: float = 1.0

@export var gate_preview_beats: float = 8.0
@export var gate_keep_behind_beats: float = 1.25
@export var min_gate_preview_distance: float = 36.0

var _song_finish_pending: bool = false

# ── Story Mode gateway rifts ─────────────────────────────────────────────────
## How far into the song the entry gateway stands, in SECONDS of running.
##
## Not at the start line. The camera trails the player by about sixteen metres
## and the countdown overlay covers the screen until after the music has
## started, so a gateway behind him is one nobody ever sees — measured, the
## whole visible window was about half a second and most of it was behind the
## fading "GO!". A second and a half in, it is in shot for the entire countdown
## and he runs through it on the opening bars.
const STORY_GATE_START_S: float = 0.05
## Prebuilt tear shapes per gateway. The map builds StoryRift.FLICKER_FRAMES of
## them per rift, which is thousands of meshes — worth it where the rifts are
## the screen. A doorway seen for a few seconds at each end of a level is not,
## and this runs inside a level load.
const STORY_GATE_FRAMES: int = 96
## The exit: the rift surges, the screen goes, the map loads.
const STORY_EXIT_TIME: float = 0.25

var _story_entry_rift: StoryRift = null
var _story_exit_rift:  StoryRift = null
## _finalise_score()'s cached answer — see the note there on why it is cached.
var _score_final: Dictionary = {}
var _gameplay_pulse_index: int = 0
var _runner_avg_beat_s: float = 0.5

var _runner_rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _floor_base_albedo: Color = Color(0.941, 0.946, 0.95, 0.0)

var gameplay_events: Array[Dictionary] = []
var world_events: Array[Dictionary] = []
var runner_plan: Array[Dictionary] = []
var gate_nodes: Array[Node3D] = []
var gate_judged: Array[bool] = []
var gate_success: Array[bool] = []
var gate_world_zs: Array[float] = []
var gate_culled: Array[bool] = []   # permanently hidden — _update_gate_visibility must never re-show these
# Per-gate values that never change after build, pulled out of runner_plan so the
# three per-frame gate loops (_update_gate_visibility, the miss check, and the
# gate colour-cycle pass) stop doing a String-keyed Dictionary lookup — and, in
# the visibility loop, a full linear _is_electric_at() zone scan — per gate per
# frame for something fixed the moment the level was built.
var gate_actions:     PackedStringArray = PackedStringArray()
var gate_is_electric: Array[bool]       = []

var _judge_index: int = 0
var _sink_cursor: int = 0   # first gate _sink_passed_gates() still has to look at
var _vis_start_idx: int = 0   # lower-bound cursor for visibility loop
var _world_index: int = 0
@warning_ignore("unused_private_class_variable")

var _floor_material: StandardMaterial3D = null
var _fell: bool = false

# ── HUD / scoring state ───────────────────────────────────────────────────────
## Combo values that pop a streak banner. Single source of truth: gate hits and
## grind spark catches both test against this, and _show_streak_milestone()
## colours against the same numbers. They were three separate literal lists and
## had already drifted — only ×100 got a colour.
const STREAK_MILESTONES: Array[int] = [10, 25, 50, 100, 200]

var _score:      int   = 0
var _combo:      int   = 0
var _max_combo:  int   = 0   # highest combo reached this run
var _gates_hit:  int   = 0   # total notes hit
var _gates_missed: int = 0   # total notes missed
# Starts at 25 %. This used to have three different answers: the declaration
# said 0.50, _create_hud() overwrote it with 0.25 at runtime, and the HP readout
# was built with a hardcoded "50%" placeholder string.
var _health_pct: float = 0.25   # 0.0 – 1.0

# ── HUD ─────────────────────────────────────────────────────────────────────────
# The gameplay HUD lives in scripts/ui/GameHud.gd — it used to be ~300 lines of
# Label.new()/Panel.new() right here, in Godot's default font. This script now
# only drives it.
#
# _hud_flash is kept as its own handle because the pause menu, death screen,
# results panel and dev toast all reach their parent Control through
# _hud_flash.get_parent(). New code should call _hud.overlay_root() instead.
var _hud:              GameHud   = null
var _hud_flash:        ColorRect = null
var _hud_score_prev:   int       = 0     # last score shown — lets us detect an increase
var _hud_rainbow_hue:  float     = 0.0   # phase along UiStyle's signature colour band

# 3D speed streaks — elongated particles that rush past the player at high combo
var _speed_streaks:     GPUParticles3D          = null
var _speed_streaks_mat: ParticleProcessMaterial = null

# Wall-jump score bonus — doubles the multiplier while the player is CLIMBING.
#
# Bound to the climb, not to a clock: on at the first successful wall-jump
# landing, off the instant the player reaches the top ledge (_wj_climb_top_z).
# It used to be a flat 10 s timer started at the first landing, which almost
# always outlived the climb itself — the ×2 was still ticking on the elevated
# floor, all the way down the descent ramp, and into the ordinary gates after
# it, so a bonus earned on wall jumps was being spent on normal notes.
var _wj_mult_active: bool  = false
## Cosmetic ONLY: eases the HUD label out after the climb ends. Never keeps the
## multiplier alive — _score_multiplier() reads _wj_mult_active and nothing else.
var _wj_mult_fade:   float = 0.0
const _WJ_MULT_FADE_S: float = 0.35
## Path distance of the top of the climb (= where the elevated floor begins).
## Set by _spawn_wj_geometry_on_path; -1 when the level has no wall-jump section.
var _wj_climb_top_z: float = -1.0
## DEVTOOLS — the wall-jump climb, slot by slot (see _spawn_wj_geometry_on_path).
## Read by scripts/dev/AutoPilot.gd and the no-death fall rescue.
var _wj_slot_zs: Array[float] = []
var _wj_slot_acts: Array[String] = []
var _wj_slot_heights: Array[float] = []
var _wj_ledge_half_z: float = 3.0

# ── Death screen state ───────────────────────────────────────────────────────

# ── Level start — countdown before music begins ───────────────────────────────
# All heavy setup (gates, decorations, city) happens in _ready(). We then wait
# a few seconds for Godot to finish shader compilation / texture uploads before
# playing the music, so audio and gameplay are always perfectly in sync.
var _level_started:   bool  = false
var _countdown_timer: float = 0.0
const _COUNTDOWN_DURATION: float = 1.5   # seconds of settle time before music starts
var _countdown_label:  Label  = null       # big center readout ("GET READY" then "GO!")
var _countdown_title:  Label  = null       # song name shown during countdown
var _beatmap_title:    String = ""         # beatmap key, underscores → spaces; shown in countdown
var _warmup_done:      bool   = false      # set true once _warmup_shader_precompile() finishes;
											# _start_level() will not fire until this is true

# ── Level-build loading screen ─────────────────────────────────────────────────
# _ready() used to build the entire level (gates, path, WJ geometry, floors,
# decorations, city) synchronously in a single frame — a real freeze on a
# dense level or slower machine, separate from shader-compile stutter. It now
# awaits a frame between build stages and shows progress here instead.
var _loading_layer: CanvasLayer = null
var _loading_label: Label       = null
var _loading_bar_rect: ColorRect = null   # shader meter, same component as the HUD's

# ── Pause state ───────────────────────────────────────────────────────────────
var _paused: bool = false
@warning_ignore("unused_private_class_variable")
var _pause_canvas: CanvasLayer  = null

# Left stick for the pause / death / results overlays. Those read discrete
# key and D-pad events in _unhandled_input; a stick emits motion events that
# never look like a press, so it is polled per frame instead.

# ── Gate spawn animation ──────────────────────────────────────────────────────
var _gate_animated: Array[bool] = []      # true once the gate's intro tween has fired
## True once that tween has FINISHED. The intro animates VisRoot.position —
## gates slide in from the side or drop from above — so anything else that
## writes that position has to wait its turn or it fights the tween and leaves
## the visual stranded metres from the gate it belongs to.
var _gate_spawn_done: Array[bool] = []
## The arrival tween per gate, so a replay can cancel one still running rather
## than fight it for the same transform.
var _gate_intro_tw: Dictionary = {}
## Whether the electric preview has already shown this gate. Latched, so a gate
## cannot flicker on the threshold that revealed it.
var _gate_revealed: Array[bool] = []

# ── Gate color-cycle material cache ────────────────────────────────────────────
# Flat per-gate material lists collected once at build time (see _collect_cycle_mats),
# so _update_color_cycle can pulse gates without a per-frame recursive tree walk.
var _gate_cycle_mats: Array[Array] = []

## Test seam, for the dev harness only. A harness run plays with nobody at the
## controls, so the runner takes every hit in the chart and dies somewhere in
## the first minute — which stops the song, freezes _song_time(), and leaves any
## check waiting on a later part of the track hanging until a human notices.
## With this on, misses still count and still break the combo; they just cost no
## health, so a run reaches the end of whatever it was sent to measure. Nothing
## in the game sets it.
var dev_no_death: bool = false

## The skyline behind the track — see CityScape. This file owns the beat and
## tells it when to strike; what the city is made of, and how it answers, is
## the city's own business.
var _city: CityScape = null
var _electric_zones:   Array[Dictionary] = []  # [{start_t, end_t}] seconds; empty = all city

# ── Electric theme ────────────────────────────────────────────────────────────
@warning_ignore("unused_private_class_variable")
var _elec_obs_mats:   Array[Material] = []   # obstacle arc meshes — pulse hard
var _elec_env_mats:   Array[Material] = []   # pylon tip glows — pulse subtly
# Arc spark lights, one per electric gate arc. There are ~500 of these on a
# fully electric chart and the pulse used to write light_energy on every single
# one every tick, including the hundreds sitting kilometres away behind the fog.
# They are created in gate order (GateLooks tags each one as it builds), so
# recording the owning gate index gives a non-decreasing key that can be windowed
# against gate_world_zs with the same monotonic cursor _update_gate_visibility
# already uses — no extra path-distance bookkeeping needed.
# Pylon ambient lights are spawned separately, in increasing path order, so they
# get their own array + path distances rather than being mixed into the above.
var _elec_pylon_lights: Array[OmniLight3D]  = []
var _elec_pylon_pds:    PackedFloat32Array  = PackedFloat32Array()
var _elec_pylon_cursor: int                 = 0
var _elec_pulse_t:    float = 0.0   # 0-1, set to 1 on each beat, decays in _process
var _elec_flicker_t:  float = 0.0   # cooldown between ambient flickers in electric zones

## An electric zone is a blackout. The overhead lights in it are switched off,
## the world's ambient term falls away, and the only thing lighting the track is
## the gates — which burn brighter, throw further, flicker, and drift on their
## mounts. The zone already paid double; this is what it pays double FOR.
##
## 0 = lit, 1 = dark. Ramped from the player's own position so walking in and
## out is a fade, while the lights themselves switch on their own path distance
## so the dark stretch is visible from outside it.
var _elec_dark: float = 0.0
## The overhead lights, with their path distances, so only the slice near the
## player is ever written to — same monotonic cursor as every other light list.
var _ambient_lights: Array[SpotLight3D]   = []
var _ambient_pds:    PackedFloat32Array   = PackedFloat32Array()
var _ambient_cursor: int                  = 0
## Held so the ambient term can be faded; _setup_world_environment() builds it.
var _world_env: Environment = null

## How fast the world dims once the front has reached the player. A snap reads
## as a bug, but this is the last link in a chain that has to finish before the
## first gate of the zone — see _ELEC_PREROLL_S.
const _ELEC_DARK_RATE: float = 3.6
## What is left of an overhead light inside the dark. Not zero: the floor still
## has to be legible enough to aim at, and the lane dashes are self-lit anyway.
const _ELEC_AMBIENT_FLOOR: float = 0.10
## Ambient term inside the dark, against 0.18 outside it.
const _ELEC_AMBIENT_ENV: float = 0.03
## How much of the world's own emission survives in the dark. Everything that
## is not a gate reads from this: the floor, the track kit, the lightposts, the
## rails, the gems, the arches, the pads, the airborne sparks, the skyline and
## the zone's own pylons. Not quite zero — at exactly zero the floor stops
## existing and the gates hang in a void with nothing to judge their distance
## against, which reads as broken rather than dark.
const _ELEC_WORLD_GLOW: float = 0.05
## The sky and the fog behind everything. Separate from the world glow because
## this is what decides whether the zone reads as a dark room or as a lit one
## with the lamps off.
const _ELEC_SKY_GLOW: float = 0.06
## The scene's normal distance fog, named rather than inline because the
## blackout's darkness leans on it: dark fog is what turns the distance black.
const _FOG_DENSITY: float = 0.008

## How early the blackout arms, in seconds before the zone's own start time.
## The whole sequence — front travels the lead distance, then the world dims —
## has to be FINISHED by the time the first electric gate arrives, or the player
## meets that gate mid-fade and the zone looks like it is still making its mind
## up. Everything below is sized against this.
const _ELEC_PREROLL_S: float = 1.4

## How far up the track the blackout front starts, and how fast it runs back at
## the player. The speed is derived rather than typed, so the front always
## covers its lead in a bit over half the preroll and leaves the rest for the
## dimming — change the preroll and the wave keeps up on its own.
const _ELEC_WAVE_LEAD_M:  float = 200.0
const _ELEC_WAVE_SPEED:   float = _ELEC_WAVE_LEAD_M / (_ELEC_PREROLL_S * 0.55)
## Path distance of the front. INF when there is no blackout running.
var _elec_wave_pd: float = INF

## A miss in the dark arcs hard enough to light the room for a moment. This is
## how long it lasts — long enough to lose your night vision, short enough that
## it is a punishment and not a reprieve.
const _ELEC_BLIND_S: float = 0.30
var _elec_blind_t: float = 0.0

## What a miss costs inside a zone. LOWER than the 10% outside it, not higher:
## the zone's punishment is that nothing heals, so damage taken in there is
## permanent for the rest of the song. Pairing that with a bigger hit as well
## was too much — meeko_on_the_run puts two ordinary gates before its first
## zone, so a player can arrive at about 35% health, and at 15% a stake that is
## three misses from dead. At 7.5% the zone grinds him down instead of
## executing him, which is the difference between tense and unfair.
const _ELEC_MISS_COST: float = 0.075

## How close a gate has to be before its arcs strike at all, and the band over
## which it fizzes in rather than snapping on. At the runner's speed the ignite
## distance is a little over three seconds of warning.
const _ELEC_IGNITE_M: float = 62.0
const _ELEC_FIZZ_M:   float = 18.0
## What a gate's arcs are down to between beats, as a fraction of their on-beat
## brightness. Not zero: it is a swell, not a switch, and a gate you cannot see
## between beats is a gate you cannot read.
const _ELEC_BEAT_DIP: float = 0.45
## How far behind the player a gate he has just passed stays on screen. Without
## it the gate he is crossing blinks out from under him.
const _ELEC_SHOW_BEHIND_M: float = 14.0

## How many gates are readable ahead inside a zone, as an average over the run.
## Not a whole number on purpose: the whole part is always up and the next one
## joins partway through each gap, so the count breathes between two values
## instead of sitting on one. Whatever this says, it overrides
## GameConfig.gate_preview_beats inside a zone.
##
## Was 1.75, which played too tight once the zone had also taken away the floor
## cues: one gate with nothing behind it most of the time is reacting blind
## rather than reading ahead. At 2.25 there are two gates up with a third
## joining for the last quarter of each gap.
const _ELEC_PREVIEW_GATES: float = 2.25

## Nothing here any more: a gate past the ignite distance throws no light at
## all, so the distance stays genuinely black. What stops it from popping into
## existence is that its own emission never went away — only its illumination
## of everything else did.
## The live rail running the length of each zone — see _spawn_elec_conduits.
var _elec_conduit_mat: ShaderMaterial = null
## Lateral offset of the conduit rails, so the surges ride the same line.
var _elec_conduit_lat: float = 0.0

## Atmosphere only: hum, breakers, sky lightning, surges, signs, shock effects.
## See ElecMenace — none of it touches judging, timing or gate visibility.
var _menace: ElecMenace = null
## Next gate whose arcs have not finished igniting yet, for the whine + snap.
var _elec_ignite_cursor: int = 0
## Per overhead lamp: has the blackout front passed it? Tracked separately from
## the light's energy so the blind flash on a miss does not re-trip a breaker.
var _ambient_tripped: PackedByteArray = PackedByteArray()
## How far ahead of the front lamps start to brown out before it kills them.
## The front runs at ~260 m/s, so this is about half a second of stutter.
const _ELEC_BROWN_M: float = 120.0
## How much harder a gate burns when it is the only light in the room.
const _ELEC_GATE_GAIN: float = 5.0
## ...and how far it throws, in metres.
const _ELEC_GATE_RANGE: float = 16.0
## Electric gates used to drift on their mounts. They do not any more: a gate
## that is still moving when the player is trying to read it is the difference
## between atmosphere and interference, and the drift read as a shake rather
## than as a loose fitting. They slide in and then hold.
# Shared mesh resources — all arc segments + pylon parts reuse these so the
# renderer can GPU-instance them instead of issuing one draw call per node.
var _pylon_pole_mesh:  BoxMesh    = null
var _pylon_brace_mesh: BoxMesh    = null
var _pylon_beam_mesh:  BoxMesh    = null
var _pylon_glow_mesh:  SphereMesh = null

## How much geometry each gate facade gets (see GatePieces.facade).
## 0 = body + strips + cap only, 1 = adds corner pillars, plinth and crown,
## 2 = adds the vertical spine and side-face strips. Read once in _ready.
var _gate_detail: int = 2
var _pylon_pole_mat:   StandardMaterial3D = null
var _pylon_brace_mat:  StandardMaterial3D = null
var _pylon_beam_mat:   StandardMaterial3D = null

# ── World vitality — hit = more alive, miss = less alive ─────────────────────
var _world_vitality:   float = 0.5   # 0.0 (dead) → 1.0 (fully alive)
# ── Visual-rate scheduler ─────────────────────────────────────────────────────
# Colour cycling, world-decoration energy, the city/electric beat flash and the
# HUD rainbow are all slow drifts, not per-frame motion. They used to run once
# per RENDERED frame, so with max_fps = 120 the "max" tier did all of it 120
# times a second purely because the render rate happened to be 120 — and the old
# _lod_frame counter could only divide that by whole frames. Driving them from a
# wall-clock accumulator instead means the rate is a real quality setting
# (GraphicsQuality "deco_update_hz": 15 on low … 60 on max) and, because the
# smoothing factors below are rate-corrected through _smooth_k(), the world
# converges at exactly the same speed no matter what the frame rate is doing.
# One accumulator PER PASS, deliberately not one shared tick. A single shared
# tick cut the total work but bunched all four passes onto the same frame, which
# measured as a lower median and a HIGHER 95th percentile - trading steady cost
# for periodic spikes, which is exactly the wrong trade in a rhythm game. Each
# pass gets its own phase (staggered a quarter-interval apart in _ready) so the
# work stays spread across frames as well as reduced.
const _TICK_RAINBOW: int = 0
const _TICK_PULSE:   int = 1
const _TICK_CYCLE:   int = 2
const _TICK_HALO:    int = 3
const _TICK_COUNT:   int = 4
var _tick_accum:    PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _deco_interval: float = 1.0 / 30.0
var _beat_phase:       float = 0.0   # 0-1, snaps to 1 on each beat, decays in _process

# Refs to reactive world decoration elements (populated by _spawn_track_decorations)
var _world_strip_mats: Array[StandardMaterial3D] = []
var _world_rail_mats:  Array[StandardMaterial3D] = []
var _world_gem_lights: Array[OmniLight3D]         = []
var _world_arch_lights: Array[OmniLight3D]        = []
var _world_pad_mats:   Array[StandardMaterial3D] = []

# ── Decoration distance window ────────────────────────────────────────────────
# Gem/arch lights and the spinning gem/crystal nodes are spread over the WHOLE
# track (a 3-minute song is ~3.7 km), but fog (density 0.008) hides everything
# past a few hundred metres. Updating all of them every frame was pure waste, so
# each one records the path distance it lives at and the per-frame pass walks
# only the slice near the player — the same monotonic-cursor pattern
# _update_gate_visibility / _judge_passed_unhit_gates_by_position already use.
# Arrays are filled in increasing path order by _spawn_track_decorations, which
# is what makes the cursor + early break valid.
# Ahead-distance and update rate come from GraphicsQuality so the lower tiers
# actually do less CPU work, not just render at a smaller resolution. Resolved
# once in _ready(); the defaults here match the "high" preset.
var _deco_window_ahead_m: float = 220.0   # comfortably past the fog wall
const _DECO_WINDOW_BEHIND_M: float = 60.0
var _world_gem_light_pds:  PackedFloat32Array = PackedFloat32Array()
var _world_arch_light_pds: PackedFloat32Array = PackedFloat32Array()
var _gem_light_cursor:  int = 0
var _arch_light_cursor: int = 0
# Spinning decoration roots (gems + hanging crystals). Their looping tweens are
# bound to these nodes, so flipping process_mode parks the tween as well.
var _deco_spin_nodes: Array[Node3D]        = []
var _deco_spin_pds:   PackedFloat32Array   = PackedFloat32Array()
var _deco_spin_on:    Array[bool]          = []
var _deco_spin_cursor: int = 0

# Authored wall-jump kit + ledge emissives — beat-pulsed (full on beat, dim between).
var _world_track_mats:   Array[StandardMaterial3D] = []
var _world_track_base_e: PackedFloat32Array        = PackedFloat32Array()   # each mat's authored base energy
var _track_mat_seen:     Dictionary                = {}   # source-mat id → unique pulse mat (dedup)

# ── Pooled one-shot FX lights ─────────────────────────────────────────────────
# The footstep ripple fires ~6.4x/second and the beat pulse once per beat, and
# both used to allocate a fresh OmniLight3D + Tween and queue_free it a fraction
# of a second later. Node construction, add_child, queue_free and the matching
# RenderingServer light instance create/destroy are some of the most expensive
# things you can do per frame in Godot. These are built once and re-armed.
var _fx_step_lights_on: bool = true            # quality tier may switch these off entirely
var _fx_step_lights: Array[OmniLight3D] = []   # [0] = left foot, [1] = right foot
var _fx_step_tweens: Array[Tween]       = [null, null]
var _fx_beat_light:  OmniLight3D        = null
var _laser_rig:      LaserRig           = null   # beat-driven side lasers
var _fx_beat_tween:  Tween              = null

# Melody visual system — env reference for fog colour pulses
var _melody_env: Environment = null
var _sky_mat:    ShaderMaterial = null
## Time of day on the story map's clock (SkyClock). Built on the first frame,
## once the path exists to give the sun a bearing.
var _sky_clock: SkyClock = null
## The melody's fog tint, decaying back to the hour's own fog colour.
var _fog_pulse_col: Color = Color.BLACK
var _fog_pulse_k: float = 0.0
var _fx_tween_host: Node = null   # PROCESS_MODE_INHERIT — pauses with SceneTree
var _lyrics_scan_idx: int = 0   # monotonic cursor for _update_lyrics (see there)
# Pooled world FX — halo rings, melody spires and wisps. Every one of these used
# to be a fresh Node3D + mesh resource + material + tween per melody event (~4 a
# second), then queue_freed a fraction of a second later. See WorldFxPool.gd.
var _fx_pool: WorldFxPool = null
# Z range of the wall-jump section — halos are suppressed inside this zone
var _wj_zone_start_z:    float = -INF
var _wj_zone_end_z:      float = -INF
# Path distance where the ground floor resumes after the WJ descent platforms.
# Set by _spawn_wj_geometry_on_path; used by _spawn_path_floors to skip only the
# void rather than all segments past _floor_cutoff_dist.  -1 = no WJ section.
var _wj_ground_resume_z: float = -1.0
# The single descent ramp back down to track level after a wall-jump climb.
var _wj_slide_start_z:   float = -1.0   # path dist where the ramp begins
var _wj_slide_end_z:     float = -1.0   # path dist where the ramp meets the ground
var _wj_slide_engaged:   bool  = false  # true while the player is inside the ramp zone
## Lane the single descent ramp sits in. Chosen per run from _runner_rng while the
## plan is built (so the plan can place the next phrase's gates against it) and
## read back by _spawn_wj_geometry_on_path when the ramp is actually spawned.
##
## This used to be three ramps — one per lane, one "safe" and two electrified —
## with the safe one pinned to whichever outer lane the last wall jump threw you
## at. So its position was never a choice and never a surprise. It is one ramp in
## one randomly-chosen lane now: everything either side of it is open void, and
## missing it means the drop, not a shock.
var _wj_ramp_lane:       int   = -1
# Descent spark taps. The ramp used to ask for nothing at all — you rode it down
# and waited. One spark per beat down the deck now, caught on the same contract
# the grind rails use (hold the trigger, tap jump). Parallel arrays, exactly like
# _spark_nodes / _spark_caught / _spark_tap_pds, kept separate so a descent and a
# rail can never judge against each other's list.
var _desc_spark_nodes:  Array[Node3D] = []
var _desc_spark_caught: Array[bool]   = []
var _desc_spark_pds:    Array[float]  = []
## Score per descent spark. Matches the grind rail's per-spark value: the ramp is
## the payoff for having cleared the climb, so it should pay like one.
@export var descent_spark_score: int = 750
## Miss a spark and the combo breaks. Turn this off to make the ramp a pure bonus
## lane, where failing to tap simply scores nothing.
@export var descent_miss_breaks_combo: bool = true
## Health lost per missed spark. 0 by default — a miss costs the combo, which is
## already the expensive currency; taking HP as well would make the reward for a
## clean wall-jump climb into a second gauntlet.
@export_range(0.0, 0.25, 0.01) var descent_miss_health: float = 0.0
## Spark taps per beat down the ramp. 2 = eighth notes. One per beat sounds like
## the obvious choice and is not: a ramp is only 2-5 beats long, so on-beat gives
## two taps on a short one, which is not a mechanic. Eighths read as a fill.
@export_range(1, 4, 1) var descent_spark_subdiv: int = 2
## Floor on the gap between taps, in seconds. The subdivision above backs off to
## on-beat by itself when it would breach this, so a fast song cannot turn the
## ramp into a drum roll no one can play.
@export_range(0.08, 0.50, 0.01) var descent_min_tap_s: float = 0.18

# Ambient sky sparks — always drifting, pulses on beat
var _spark_ambient:     GPUParticles3D          = null
var _spark_ambient_mat: ParticleProcessMaterial = null


# Footstep floor ripple — tracks run cycle to detect foot strikes
var _foot_cycle:    float = 0.0
var _foot_prev_sin: float = 0.0

# ── Snaking track path ────────────────────────────────────────────────────────
# The track is split into straight segments connected at 90° corners.
# All "distance along track" values are in metres (time × forward_speed).
# Gate positions, visibility, and judgment all use path distances, not world Z.

class TrackSeg:
	var origin:     Vector3 = Vector3.ZERO       # world position of segment start (track centre)
	var direction:  Vector3 = Vector3(0,0,1)     # unit forward direction
	var right:      Vector3 = Vector3(1,0,0)     # unit lateral-right  = Vector3(dir.z, 0, -dir.x)
	var length:     float   = 100.0              # metres
	var path_start: float   = 0.0               # path distance at start of this segment
	func path_end() -> float: return path_start + length

var _track_segs:        Array          = []      # Array[TrackSeg]
var _player_path_dist:  float          = 0.0    # where the runner IS; the song clock says where he should be

# ── Song sync ─────────────────────────────────────────────────────────────────
# The chart lives in song time and the track is laid out at time x forward_speed,
# but the runner used to get down it on physics alone: forward_speed integrated
# from the frame music.play() was called, and never compared with the song again.
# Two things followed. Anything that cost him ground — a long frame (physics
# only catches up 8 steps), a turn taken in the outside lane, a late audio
# start — stayed lost for the rest of the song. And the calibrated audio offset
# moved the beat flashes but not one gate, because gates are judged by where he
# is and nothing tied where he is to the clock the offset corrects.
#
# So each frame the level works out where the song says he should be and trims
# his forward speed a little toward it. A trim, not a teleport: he stays a
# physics body, so floors, walls, wall-jump ledges and rails all still work,
# and a correction is a few percent of speed spread over a second or two
# rather than a visible jump.
## Speed change per second of error: 2.0 pulls an error in with a ~0.5 s time
## constant while it is small enough not to hit the limit below.
const _SYNC_GAIN:      float = 2.0
## Most the trim may change his speed, either way. Small enough that a jump
## still clears what it was authored to clear while he is catching up; large
## enough to carry the outside lane round a 20 m turn, which is ~10 % further.
const _SYNC_MAX_TRIM:  float = 0.12
## How fast the trim itself may move (1/s). His measured position steps a little
## at each joint of a curve when he is off the centre line; this keeps those
## steps from reaching his speed as steps.
const _SYNC_SMOOTH:    float = 8.0
## Path distance he stood at when the song started. The target is measured from
## here, so the sync holds him exactly as far along the chart as an undisturbed
## run always was instead of quietly re-timing every gate by his spawn offset.
var _sync_origin_dist: float = 0.0
## Runner is being held at the start line until the song clock reaches zero —
## i.e. for the length of a positive audio offset. See _start_level().
var _sync_hold:        bool  = false
## Seconds the runner is AHEAD of the song (negative = behind). Read by the HUD-
## less dev harness (`sync` mode); nothing in the game branches on it.
var _sync_err_s:       float = 0.0
var _last_seg_idx:      int            = 0
var _floor_cutoff_dist: float          = INF    # floor not spawned past this (wall-jump void)
# Path distances of every arc turn — start and end — used to cull gates.
var _turn_junction_pds: Array[float]   = []   # arc start
var _turn_arc_ends:     Array[float]   = []   # arc end
var _turn_is_right:     Array[bool]    = []   # true = right turn; used by banking + camera lean
# Monotonic cursor into the arc lists for _update_camera_fx - _player_path_dist
# only ever increases within a run, so arcs already behind the player never need
# looking at again. Same pattern as _gem_light_cursor / _judge_index.
var _arc_fx_cursor:     int            = 0

# ── HUD progress ─────────────────────────────────────────────────────────────
var _song_total_duration: float   = 0.0

# ── SFX ──────────────────────────────────────────────────────────────────────
var _sfx_miss: AudioStreamPlayer = null
## What the loading screen spent its time on, as [{step, ms}] — filled in by
## _loading_step and read by the dev harness (loadtime mode). A dozen appends
## over a second and a half, and the alternative is re-instrumenting this file
## by hand every time the question comes up again.
var load_timings: Array[Dictionary] = []
## Which gates have their geometry yet. See _build_gate_body.
var _gate_vis_built: Array[bool] = []
## The geometry builders — see GatePieces. Built once the track measurements and
## the authored piece library are known.
var _pieces: GatePieces = null
## What a gate looks like — see GateLooks. Built alongside _pieces.
var _looks: GateLooks = null
## The pause, death and results overlays — see LevelMenus. It draws them and
## says which entry is lit; what an entry DOES stays here.
var _menus: LevelMenus = null
## Metres of track built during the loading screen, and how far beyond the
## visible window a gate is fleshed out once the song is running. The gap
## between the two is slack: by the time a gate is shown it has been standing
## there for a second or more.
const GATE_PREPARE_AHEAD_M: float = 260.0
const GATE_PREPARE_EXTRA_M: float = 180.0
## Gates fleshed out per frame while running. Two is the measured sweet spot on
## the densest chart: three put a millisecond more into the worst 1% of frames,
## one made the last-resort path below fire often enough to cost the same. A
## gate about to be SEEN ignores this budget and builds anyway, so it can never
## leave a hole in the track.
const GATE_BUILDS_PER_FRAME: int = 2
var _load_t0: int = 0

# ── Rap / Grind-rail system ───────────────────────────────────────────────────
# Rap segments + taps are parsed from the beatmap JSON. When the song reaches
# a rap segment, a glowing rail spawns on the right outer edge. The player can
# hold the grind trigger to ride it and tap the jump button to catch spark nodes
# that fly toward them along the rail — each catch scores 1.5× a normal gate.
# Normal gates still exist during rap segments: players who don't grind can still
# hit them as usual. Players who DO grind skip gate judgment with no penalty,
# trading guaranteed gate income for higher-ceiling spark income.
#
# Beatmap format additions (all optional — if absent, grind system is inactive):
#   "rap_segments": [{"start_t": 12.5, "end_t": 24.0}, ...]  (times in seconds)
#   "rap_taps":     [12.5, 12.75, 13.0, ...]  (sorted list of tap times in seconds)
#   If rap_taps is omitted, 8th-note subdivision is auto-generated for each segment.

var _rap_segs:     Array[Dictionary] = []   # {start_t, end_t}
var _rap_taps_t:   Array[float]      = []   # sorted tap times  (seconds)
var _rap_tap_pds:  Array[float]      = []   # same, as path distances (metres)

# ── Charge tunnel (drop buildup) ──────────────────────────────────────────────
# Chart marker: "drop_buildups": [{"start_t": s, "end_t": s}, ...]  (seconds).
# During a buildup the lanes drop away and the player free-slides to thread a tunnel of
# hoops whose openings weave side to side. Clean threading (while HOLDING runner_grind)
# fills a charge meter; clipping/letting-go bleeds it. Release on the drop's downbeat
# (end_t) cashes the charge in: the score multiplier snaps to ×100 for a window whose
# LENGTH scales with how full the charge was. During that window misses don't drop the
# multiplier (but still score nothing).
var _drop_buildups:       Array[Dictionary] = []   # {start_t, end_t}
var _charge_active:       bool      = false   # tunnel currently spawned (incl. preview lead-in)
var _charge_building:     bool      = false   # player is in the buildup proper (free-slide on)
var _charge_finalized:    bool      = false   # payoff already resolved for this buildup
var _charge:              float     = 0.0     # 0..1 fill
var _charge_seg:          Dictionary = {}
var _charge_seg_start_pd: float     = 0.0
var _charge_seg_end_pd:   float     = 0.0
var _charge_root:         Node3D    = null    # parent for hoop meshes
var _charge_last_held:    bool      = false   # previous-frame hold state (release edge detect)
var _charge_release_t:    float     = -1.0    # song-time of the most recent hold release
var _charge_mult_timer:   float     = 0.0     # seconds the ×100 window has left
var _charge_mult_total:   float     = 0.0     # its full length, so the HUD can show it draining

const _CHARGE_LEAD_S:       float = 2.5    # spawn the tunnel this many seconds early (preview)
const _CHARGE_HOOP_SPACING: float = 4.0    # metres between hoops
const _CHARGE_GAP_RADIUS:   float = 1.15   # hoop inner radius = lateral alignment tolerance
const _CHARGE_WEAVE_AMP:    float = 2.2    # lateral weave amplitude (metres)
const _CHARGE_WEAVE_FREQ:   float = 0.16   # weave radians per metre of path
const _CHARGE_HEIGHT:       float = 1.2    # hoop centre height above the floor
const _CHARGE_FILL_RATE:    float = 0.55   # charge/sec while threading cleanly
const _CHARGE_CLIP_BLEED:   float = 0.45   # charge/sec lost while held but misaligned
const _CHARGE_LETGO_BLEED:  float = 1.20   # charge/sec lost while NOT holding (fizzle)
const _CHARGE_REL_WIN_S:    float = 0.35   # release-timing window around the drop downbeat
const _CHARGE_MIN_FILL:     float = 0.25   # below this final fill → no payoff (fizzle)
const _CHARGE_MULT_MIN_S:   float = 3.0    # ×100 window length at the minimum qualifying fill
const _CHARGE_MULT_MAX_S:   float = 12.0   # ×100 window length at a full charge
const _CHARGE_MULT_VALUE:   int   = 100    # the locked multiplier

# Active grind segment state
var _grind_rail_active:  bool      = false
## The grind's camera work and effects — see GrindCinema.gd. Cosmetic only.
var _grind_cinema: GrindCinema = null
## Set by GrindCinema: added to the camera FOV while riding, and a multiplier
## on the rail's glow (the flow, the beat kicks, the stutter when dropped).
var _grind_fov: float = 0.0
# Wall-jump climb and charge tunnel, filmed (WallJumpCinema.gd / ChargeCinema.gd).
var _wj_cinema: WallJumpCinema = null
## FEVER (FeverMode.gd) and combo shields (ComboShield.gd).
var _fever: FeverMode = null
var _shield: ComboShield = null
var _fever_beat_count: int = 0
## Records the run and replays its best moment behind the results.
var _replay: ReplayMoments = null
var _perfect_streak: int = 0
## Speed ramp: the camera widens as the combo multiplier climbs (RunnerFlair).
var _speed_fov: float = 0.0
var _charge_cinema: ChargeCinema = null
var _wj_fov: float = 0.0
var _charge_fov: float = 0.0
var _grind_rail_boost: float = 1.0
## The running sections' extra visuals — see RunnerFlair.gd. Cosmetic only.
var _flair: RunnerFlair = null
## Set by RunnerFlair from the combo: city window glow and laser brightness.
var _flair_city_glow: float = 1.0
var _flair_laser_k: float = 1.0
## Reduced flashing: gate neon is built at this share of its normal glow.
const _REDUCED_GATE_GLOW: float = 0.6
var _grind_rail_root:    Node3D    = null   # parent for rail mesh segments
var _grind_seg_start_pd: float     = 0.0
var _grind_seg_end_pd:   float     = 0.0
var _grind_rail_mats:    Array[Material] = []   # colored by GameConfig.level_color_rail, cycle-overridable
## Authored emission of each rail, so the blackout can scale it down and the
## normal case can put it back exactly rather than guessing at a default.
var _grind_rail_base_e:  Array[float]    = []
## The floor grid's one shared material. It is a big emissive surface that
## nothing wrote to after it was built, so in the dark it stayed lit.
var _floor_grid_mat: StandardMaterial3D = null

# Spark nodes for the active segment (rebuilt on each segment entry)
var _spark_nodes:       Array[Node3D] = []
var _spark_caught:      Array[bool]   = []
var _spark_tap_pds:     Array[float]  = []   # path dist of each spark in active seg
var _spark_preview_idx: int           = 0    # next index to unhide as player approaches

# Per-segment counters
var _grind_caught_this_seg: int = 0
var _grind_total_this_seg:  int = 0
var _grind_engaged_this_seg: bool = false   # did the player actually ride the rail this segment?

# Branch geometry — the rail leaves the track on its OWN 3D path (across, under, over,
# spiralling) and rejoins at the end. A trick type + amplitudes randomised per segment.
var _grind_trick:        int   = 0   # 0 sweep · 1 cross-over · 2 cross-under · 3 corkscrew · 4 wander
var _grind_branch_lat:   float = 0.0  # lateral amplitude (metres)
var _grind_branch_h:     float = 0.0  # vertical amplitude (metres; can go below the track)
var _grind_branch_turns: float = 0.0  # spiral/wiggle turns over the segment

# Ramping FLOW multiplier (consecutive catches) + fail tracking (consecutive misses)
var _grind_flow_streak: int  = 0
var _grind_flow_mult:   int  = 1
var _grind_miss_streak: int  = 0
var _grind_failed:      bool = false


# ── Lyrics (on-screen, synced; fixed bottom-of-screen position) ───────────────
var _lyrics:            Array[Dictionary] = []    # [{mode,t_start,t_end,words:[{t,w}],text}]
var _lyrics_active_idx: int               = -1
var _lyrics_revealed:   int               = 0
var _lyric_font:        Font              = null  # randomly chosen each run from res://fonts/
const _LYRICS_HOLD_S:   float             = 1.1   # how long a finished line lingers on screen
const _LYRIC_COLORS: Array[Color] = [
	Color(0.00, 0.95, 1.00),   # neon cyan
	Color(1.00, 0.15, 0.75),   # hot pink
	Color(1.00, 0.92, 0.08),   # electric yellow
	Color(0.65, 0.20, 1.00),   # violet
	Color(1.00, 1.00, 1.00),   # white
]

const _GRIND_RAIL_LATERAL:  float = 3.35   # left side — just past outermost lane
const _GRIND_SPARK_H:       float = 0.85   # height of spark orbs above the floor
const _GRIND_PREVIEW_M:     float = 32.0   # show sparks within this many metres ahead
const _GRIND_SCORE_PER_SPARK: int = 750    # 1.5 × city gate hit (500); electric gates score 1000
const _GRIND_FLOW_MULT_MAX:  int = 8       # cap on the ramping flow multiplier
const _GRIND_FAIL_MISSES:    int = 3       # consecutive missed sparks → fall off the rail
const _GRIND_FULLCLEAR_BONUS: int = 5000   # bonus for catching every spark in a segment
# Chart trick names → internal trick ids. A rap_segment may name one of these to pin the
# rail (else it's rolled randomly per run seed). See _roll_grind_trick / _grind_branch_offset.
const _GRIND_TRICK_IDS: Dictionary = {
	"sweep": 0, "cross_over": 1, "cross_under": 2, "corkscrew": 3, "wander": 4, "loop": 5,
}

# ── Authored track pieces (Blender exports in assets/track/) ─────────────────
# The library scans for hand-made pieces; whatever exists is instanced along
# the path (positioned / rotated / banked automatically) and the matching
# procedural visuals are skipped. Missing pieces are generated as before.
# Collision is ALWAYS procedural — authored pieces are visual replacements.
## Flip this if imported Blender corner pieces bend the wrong way.
@export var mirror_turn_pieces: bool = false
# mirror_wj_slide removed: the descent is one lane-width ramp now, authored (or
# generated) straight along +Z, so there is no safe-lane side to get backwards.
var _piece_lib: TrackPieceLibrary = null
var _authored_arcs: Dictionary = {}   # arc_idx -> true when an authored corner was placed
var _piece_mat_seen: Dictionary = {}  # src material id -> unique dup (piece pulse lists)

# ── Camera FX — beat pulse, lane tilt ────────────────────────────────────────
var _camera: Camera3D   = null
var _cam_fov_base: float = 62.0   # matches scene default; overwritten in _ready
var _beat_cam_t: float   = 0.0    # 0→1, set on each beat, decays in _process
var _cam_tilt: float     = 0.0    # current z-rotation in degrees, decays toward 0
var _cam_arc_tilt: float = 0.0   # smooth z-roll during arc corners; lerps in/out
var _cam_prev_lane: int  = -1     # last known lane — lane-change tilt trigger


func _resolve_beatmap_from_run() -> void:
	var key: String = str(Run.current_song_key).strip_edges()
	if key == "":
		return
	var try_paths: Array[String] = [
		"user://beatmaps/%s.json" % key,
		"res://data/beatmaps/%s.json" % key,
	]
	for p in try_paths:
		if FileAccess.file_exists(p):
			beatmap_json_path = p
			return
	push_warning("[BeatRunner] Run.current_song_key='%s' set but no matching file found — falling back to inspector path." % key)


# If the beatmap specifies a fixed font, override the random pick made in _ready().
func _apply_beatmap_lyric_font(d: Dictionary) -> void:
	var choice: String = String(d.get("lyric_font", "random")).strip_edges()
	if choice == "" or choice == "random":
		return   # keep whatever was randomly picked
	var path := "res://fonts/" + choice
	if ResourceLoader.exists(path):
		_lyric_font = load(path)
		if _hud != null:
			_hud.set_lyric_font(_lyric_font)


func _pick_random_lyric_font() -> void:
	var dir := DirAccess.open("res://fonts/")
	if dir == null:
		return
	var files: Array[String] = []
	dir.list_dir_begin()
	var f := dir.get_next()
	while f != "":
		if f.ends_with(".ttf") or f.ends_with(".otf"):
			files.append(f)
		f = dir.get_next()
	dir.list_dir_end()
	if files.is_empty():
		return
	_lyric_font = load("res://fonts/" + files[randi() % files.size()])


## Free-play modifiers for this run (Modifiers.gd), or empty: story mode and
## practice never read them. Read first thing, because some of them change how
## the chart is built.
var _mods: Dictionary = {}
var _mod_speed: bool = false          # a speed modifier is driving Engine.time_scale
var _mod_nofail: bool = false
var _mod_miss_limit: int = 0          # >0: the run ends on this many misses
var _mod_window: float = 1.0          # hit window scale
var _mod_noheal: bool = false
var _mod_precision: bool = false


func _read_mods() -> void:
	_mods = {}
	if Run.in_story_mode() or not Run.practice.is_empty() or not Modifiers.any(Run.modifiers_live):
		return
	_mods = Run.modifiers_live.duplicate()
	var f: Variant = Modifiers.value(_mods, "fail")
	_mod_nofail = f is String and String(f) == "nofail"
	_mod_miss_limit = int(f) if (f is int) else 0
	_mod_window = float(Modifiers.value(_mods, "window"))
	_mod_noheal = not bool(Modifiers.value(_mods, "heal"))
	_mod_precision = bool(Modifiers.value(_mods, "precision"))


func _mod(id: String) -> Variant:
	return Modifiers.value(_mods, id) if not _mods.is_empty() else Modifiers.value({}, id)


func _ready() -> void:
	_read_mods()
	DevTools.attach(self)   # DEVTOOLS — temporary testing console, remove before release
	_load_t0 = Time.get_ticks_msec()
	load_timings.clear()
	# Disable input/physics immediately — level geometry now builds across
	# several frames below (each _loading_step() yields one frame), so the
	# player must not be able to move or fall through a half-built track
	# while that's happening. Re-enabled in _start_level() as before.
	player.input_disabled = true
	player.set_physics_process(false)
	_menus = LevelMenus.new()
	_menus.name = "Menus"
	add_child(_menus)
	_menus.pause_chosen.connect(_pause_confirm)
	_menus.pause_adjust.connect(_practice_pause_adjust)
	_menus.death_chosen.connect(_death_confirm)
	_menus.results_chosen.connect(_end_confirm)
	_build_loading_ui()

	# Apply user settings before any world/material setup
	_pick_random_lyric_font()
	# World shaders strip their optional terms on the cheaper tiers. Set before
	# any material is built so nothing is created at the wrong detail level.
	NeonMat.clear_cache()
	var _tier_idx: int = GraphicsQuality.TIERS.find(GraphicsQuality.tier)
	NeonMat.set_detail(clampf(float(_tier_idx), 0.0, 2.0))
	_fx_tween_host = Node.new()
	_fx_tween_host.name = "FxTweenHost"
	add_child(_fx_tween_host)
	_build_fx_pool()
	_build_echo_pool()
	# Pull the tier's CPU-cost knobs before anything spawns — decoration density
	# is baked in at build time, so these have to be read before the spawners run.
	_deco_interval        = 1.0 / maxf(1.0, float(GraphicsQuality.get_setting("deco_update_hz", 30)))
	_gate_detail          = clampi(int(GraphicsQuality.get_setting("gate_detail", 2)), 0, 2)
	# Phase-stagger so the four visual passes fire on different frames.
	for _ti in range(_TICK_COUNT):
		_tick_accum[_ti] = _deco_interval * (float(_ti) / float(_TICK_COUNT))
	_deco_window_ahead_m  = float(GraphicsQuality.get_setting("deco_window_ahead_m", 220.0))
	_fx_step_lights_on    = bool(GraphicsQuality.get_setting("fx_step_lights", true))
	cycle_color_a        = GameConfig.level_color_a
	cycle_color_b        = GameConfig.level_color_b
	_floor_base_albedo   = GameConfig.floor_color
	color_cycle_enabled  = GameConfig.color_cycle_enabled
	color_cycle_period_s = GameConfig.color_cycle_period_s
	gate_preview_beats  = GameConfig.gate_preview_beats
	# HIDDEN: normally a gate shows at least 36 m out; this lets it appear only
	# about two-thirds of a second before he reaches it.
	if String(_mod("sight")) == "hidden":
		gate_preview_beats = 1.5
		min_gate_preview_distance = 12.0
	_resolve_beatmap_from_run()

	await _loading_step("Loading level…", 0.05)
	_setup_world_environment()
	_prepare_floor_material()
	_load_chart_and_build_plan()
	player.set_beat_duration(_runner_avg_beat_s)

	await _loading_step("Scanning track pieces…", 0.15)
	_piece_lib = TrackPieceLibrary.new()
	_piece_lib.scan()                 # authored Blender pieces (assets/track) — BEFORE gate visuals
	_pieces = GatePieces.new(gate_depth, lane_blocker_width, _gate_detail,
		player.lane_xs, _piece_lib)
	_looks = GateLooks.new(_pieces, {
		"gate_depth": gate_depth,
		"lane_blocker_width": lane_blocker_width,
		"lane_blocker_height": lane_blocker_height,
		"jump_hurdle_height": jump_hurdle_height,
		"slide_bar_y": slide_bar_y,
		"slide_bar_height": slide_bar_height,
		"track_width": _track_full_width(),
		"lane_xs": player.lane_xs,
	})

	await _loading_step("Placing gates…", 0.30)
	_build_all_gate_visuals()         # places gates at initial Z positions (no geometry yet)
	_prescan_wj_zone()                # estimate WJ bounds from plan so path can protect the band

	await _loading_step("Building track path…", 0.45)
	_build_track_path()               # turns spread from 100 m onwards; only WJ band protected
	_reposition_gates_on_path()       # move every gate to its correct world position on the path

	await _loading_step("Building wall-jump geometry…", 0.58)
	_spawn_wj_geometry_on_path()      # path-aware WJ geometry + gate lifts + WJ zone culling
	# _cull_turn_zone_gates() — no longer needed; arc turns are smooth enough to play
	_place_authored_corners()         # authored Blender corners — before path floors

	await _loading_step("Laying floors…", 0.70)
	_floor_body.visible = false       # hide the 50 km scene floor — path segments take over
	_spawn_path_floors()              # spawn per-segment floor bodies
	_spawn_corner_pieces()            # fill 90° gap pads at each turn junction

	await _loading_step("Adding decorations…", 0.82)
	_spawn_track_decorations()
	_spawn_arc_decorations()          # outer barrier, inner accent, entry beacons
	_spawn_floor_grid()

	await _loading_step("Building the city…", 0.90)
	_city = CityScape.new()
	_city.build(world_fx_root, _piece_lib, _song_end_z(), _track_full_width(),
		_path_world_pos, _path_y_rot_at, _z_is_electric)
	if not _electric_zones.is_empty():
		_spawn_electric_environment()

	await _loading_step("Finishing up…", 0.97)
	_setup_music()   # assigns stream only — does NOT play yet
	# After _setup_music(): the exit gateway sits at the end of the song, and the
	# song's length is not known until the stream is on the player.
	_spawn_story_gateways()

	var cb := Callable(self, "_on_music_finished")
	if not music.finished.is_connected(cb):
		music.finished.connect(cb)

	_update_gate_visibility()
	_create_hud()
	_build_miss_sfx()

	# Connect grind-tap signal so Section can judge spark catches
	if player.grind_tap_pressed.is_connected(_on_grind_tap) == false:
		player.grind_tap_pressed.connect(_on_grind_tap)
	# Same idea for the descent ramp, judged against its own spark list.
	if player.descent_tap_pressed.is_connected(_on_descent_tap) == false:
		player.descent_tap_pressed.connect(_on_descent_tap)

	# Cache camera for beat-sync FX
	_camera = get_viewport().get_camera_3d()
	if _camera != null:
		_cam_fov_base = _camera.fov

	_flair = RunnerFlair.new()
	add_child(_flair)
	_flair.setup(self)

	# Grind cinematics, only for songs that have rap sections (grind rails).
	if not _rap_segs.is_empty() and _grind_cinema == null:
		_grind_cinema = GrindCinema.new()
		add_child(_grind_cinema)
		_grind_cinema.setup(self)
	if not _wj_slot_zs.is_empty() and _wj_cinema == null:
		_wj_cinema = WallJumpCinema.new()
		add_child(_wj_cinema)
		_wj_cinema.setup(self)
	if not _drop_buildups.is_empty() and _charge_cinema == null:
		_charge_cinema = ChargeCinema.new()
		add_child(_charge_cinema)
		_charge_cinema.setup(self)
	if _fever == null:
		_fever = FeverMode.new()
		add_child(_fever)
		_fever.setup(self)
	if _replay == null:
		_replay = ReplayMoments.new()
		add_child(_replay)
		_replay.setup(self)
	if _shield == null:
		_shield = ComboShield.new()
		add_child(_shield)
		_shield.setup(self)
	_cam_prev_lane = player.current_lane
	_practice_setup()
	_practice_hud()
	_apply_mods()

	if _loading_layer != null:
		_loading_layer.queue_free()
		_loading_layer = null

	# ── Countdown — hold everything until the engine has had time to settle ──
	# input/physics are already disabled from the top of _ready() and stay
	# that way through the countdown too.
	load_timings.append({"step": "ready", "ms": Time.get_ticks_msec() - _load_t0})
	_countdown_timer = _COUNTDOWN_DURATION
	_spawn_countdown_ui()
	_warmup_shader_precompile()   # runs in the background — see _update_countdown()


## Small dark full-screen loading overlay shown while _ready() builds the
## level across multiple frames (see the loading-screen comment block near
## the top of this file). Freed right before _spawn_countdown_ui() takes
## over with "GET READY".
func _build_loading_ui() -> void:
	_loading_layer = CanvasLayer.new()
	_loading_layer.layer = 49   # just under CountdownLayer (50)
	_loading_layer.name  = "LoadingLayer"
	add_child(_loading_layer)

	var s: float = UiStyle.scale_for(_vp())

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_layer.add_child(root)

	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = UiStyle.INK_DEEP
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)

	# This is the first thing seen on entering a level, so it sets the tone for
	# everything after it.
	var card := PlatePanel.create(int(30 * s), UiStyle.VIOLET, 24.0 * s)
	card.custom_minimum_size = Vector2(560 * s, 0)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(14 * s))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.content.add_child(vb)

	_loading_label = UiStyle.label("LOADING LEVEL", UiStyle.caption(5.0), int(16 * s), Color.WHITE)
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_label.self_modulate = Color(0.82, 0.72, 1.00, 0.95)
	vb.add_child(_loading_label)

	# A shader bar rather than a themed ProgressBar, so the loading meter and the
	# in-level HP/charge meters are visibly the same component.
	_loading_bar_rect = ColorRect.new()
	_loading_bar_rect.color = Color.WHITE
	_loading_bar_rect.custom_minimum_size = Vector2(0, 18 * s)
	_loading_bar_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/hud_bar.gdshader") as Shader
	m.set_shader_parameter("skew_px",     7.0)
	m.set_shader_parameter("tick_count",  10.0)
	m.set_shader_parameter("bolt_amount", 0.0)
	m.set_shader_parameter("fill_pct",    0.0)
	m.set_shader_parameter("ghost_pct",   0.0)
	m.set_shader_parameter("ghost_color", Color(0, 0, 0, 0))
	m.set_shader_parameter("fill_color",  UiStyle.PINK)
	m.set_shader_parameter("fill_color2", UiStyle.CYAN)
	m.set_shader_parameter("edge_color",  UiStyle.VIOLET)
	_loading_bar_rect.material = m
	_loading_bar_rect.resized.connect(func() -> void:
		m.set_shader_parameter("rect_size", _loading_bar_rect.size))
	vb.add_child(_loading_bar_rect)


## Updates the loading overlay and yields one frame so the bar/label above
## actually gets drawn before the next (potentially heavy) build stage runs.
func _loading_step(text: String, frac: float) -> void:
	load_timings.append({"step": text, "ms": Time.get_ticks_msec() - _load_t0})
	if _loading_label != null:
		_loading_label.text = text
	if _loading_bar_rect != null:
		var lm := _loading_bar_rect.material as ShaderMaterial
		if lm != null:
			lm.set_shader_parameter("fill_pct",  clampf(frac, 0.0, 1.0))
			lm.set_shader_parameter("ghost_pct", clampf(frac, 0.0, 1.0))
	await get_tree().process_frame


func _process(delta: float) -> void:
	# Overlay navigation first: the pause menu is up while the rest of this
	# function is short-circuited, and the results screen appears after the
	# song clock has stopped mattering.
	_menus.stick_poll(delta)

	# HUD "echoes" rainbow chrome — always animating, independent of countdown/pause/song
	# state, so the colour drift never visibly stutters or freezes. The hue moves
	# 0.055 per second, i.e. one full loop every ~18 s, so stepping it a few dozen
	# times a second instead of 120 is not something an eye can resolve.
	var dt_rainbow: float = _visual_tick(_TICK_RAINBOW, delta)
	if dt_rainbow > 0.0:
		_update_hud_rainbow(dt_rainbow)

	# The sky runs on the story map's clock, in real time — pause and practice
	# slow-down included, as the map's own clock keeps running through both.
	if _sky_clock == null and _sky_mat != null and not _track_segs.is_empty():
		_sky_clock = SkyClock.new()
		_sky_clock.setup(_world_env, _sky_mat, _path_forward_at(0.0))
	elif _sky_clock != null:
		_sky_clock.advance(delta / maxf(Engine.time_scale, 0.05))
	if _melody_env != null:
		var base_fog: Color = _sky_clock.fog_color if _sky_clock != null else Color(0.12, 0.04, 0.25)
		_fog_pulse_k = maxf(0.0, _fog_pulse_k - delta / 1.4)
		var fc: Color = base_fog.lerp(_fog_pulse_col, _fog_pulse_k)
		fc.a = 1.0
		_melody_env.fog_light_color = fc

	# ── Countdown phase — wait for engine to settle before starting music ────
	# (runs even if stream is null so the countdown can still fire and unblock input)
	# The pause check has to come FIRST: this branch returns, so a _paused test
	# further down never saw the countdown at all. Pausing on "GET READY" left the
	# timer running, and _start_level() then fired — playing the music and handing
	# input back — while the tree was still frozen.
	if not _level_started:
		if not _paused:
			_update_countdown(delta)
		return

	if music.stream == null:
		return

	# Song clock, sampled ONCE per frame. _update_electric_pulse used to call
	# _song_time() itself, which means a second music.get_playback_position() +
	# AudioServer.get_time_since_last_mix() round trip every frame, including while
	# paused, for a value this function already has.
	var t_s: float = _song_time()

	# Which gates the zone lets the player see is gameplay, not decoration, so
	# it runs every frame rather than on the staggered tick. On the tick a gate
	# that should have gone could linger for up to a tick, and three were
	# readable where the zone allows two.
	_update_electric_gate_visuals(t_s)
	if _menace != null and not _paused:
		_update_menace(delta, t_s)

	# City / electric pulse decay runs even when paused so lights don't freeze mid-flash
	var dt_pulse: float = _visual_tick(_TICK_PULSE, delta)
	if dt_pulse > 0.0:
		if _city != null:
			_city.pulse(dt_pulse, _world_vitality, _runner_avg_beat_s,
				_player_path_dist, _DECO_WINDOW_BEHIND_M, _deco_window_ahead_m,
				lerpf(1.0, _ELEC_WORLD_GLOW, _elec_dark) * _flair_city_glow)
		_update_electric_dark(dt_pulse, t_s)
		_update_electric_pulse(dt_pulse, t_s)

	# Beat phase decays quickly (full fade in ~0.28 s) — drives beat-sync brightness spikes
	_beat_phase = maxf(0.0, _beat_phase - delta * 3.6)
	# ...and the HUD chassis breathes on the same value, so the whole UI is
	# locked to the song rather than free-running on its own clock.
	if _hud != null:
		_hud.pulse_beat(_beat_phase * GameConfig.flash_scale())
	# Beat camera pulse decays — drives FOV kick
	_beat_cam_t = maxf(0.0, _beat_cam_t - delta * 5.0)
	# Vitality drifts gently toward 0.50 baseline when nothing is happening
	_world_vitality = lerpf(_world_vitality, 0.5, delta * 0.07)
	_update_camera_fx(delta)
	_sink_passed_gates()

	# Game paused — only update the HUD so the overlay stays responsive
	if _paused:
		return

	player.set_song_time(t_s)
	if _practice_on and t_s >= _practice_t1 and not _song_finish_pending:
		_practice_reached_end()
		return
	if _practice_on and not _practice_go_shown and _practice_go_t > _practice_t0 + 0.1 \
			and t_s >= _practice_go_t:
		_practice_go_shown = true
		if _hud != null and _hud.has_method("show_callout"):
			_hud.show_callout("▶  GO", UiStyle.CYAN, 0.35, 0.3)

	# First frames of a song on a device whose sound runs late: the stream is
	# playing but none of it has reached the ear yet. Let him go when it does.
	if _sync_hold and _song_clock() >= _practice_t0:
		_sync_hold = false
		player.set_physics_process(true)

	# Charge OVERDRIVE window countdown (gameplay time — not while paused).
	if _charge_mult_timer > 0.0:
		_charge_mult_timer = maxf(0.0, _charge_mult_timer - delta)
		_update_charge_hud()      # the ×100 window visibly drains away
		if _charge_mult_timer <= 0.0:
			if _hud != null:
				_hud.clear_overdrive()
			_update_charge_hud()
			_update_hud_score()   # multiplier drops back to the combo-based value

	# Song progress bar
	_update_hud_progress(t_s)

	# Laser rig: re-seed fixtures ahead of the player, then sweep them. Both are
	# driven off song time rather than wall-clock, so the motion stays locked to
	# the music even if the frame rate moves.
	if _laser_rig != null:
		_laser_rig.advance(_player_path_dist)
		if _laser_rig.visible:
			_laser_rig.tick(t_s, _beat_phase * GameConfig.flash_scale())

	# slow palette drift. (Was guarded by has_method("_update_color_cycle") — a
	# String-to-StringName conversion plus a method-table lookup every frame, for a
	# function defined a few hundred lines below in this same file.)
	var dt_cycle: float = _visual_tick(_TICK_CYCLE, delta)
	if dt_cycle > 0.0:
		_update_color_cycle(t_s, dt_cycle)

	# ── Path tracking — keep path dist + player direction in sync each frame ────
	# Walk forward/backward from last frame's segment by physical projection.
	# No time estimate — that was the source of intermittent timing spikes on
	# variable-radius arcs where a 2–3-sub-segment look-ahead error caused proj
	# to go negative on a future segment, clamping _player_path_dist too far ahead.
	if not _track_segs.is_empty():
		var seg_idx: int      = clampi(_last_seg_idx, 0, _track_segs.size() - 1)
		var cur_seg: TrackSeg = _track_segs[seg_idx] as TrackSeg
		var proj: float       = (player.global_position - cur_seg.origin).dot(cur_seg.direction)

		# Walk forward while the player is past the end of the current segment
		while proj > cur_seg.length and seg_idx + 1 < _track_segs.size():
			seg_idx += 1
			cur_seg  = _track_segs[seg_idx] as TrackSeg
			proj     = (player.global_position - cur_seg.origin).dot(cur_seg.direction)

		# Walk backward if the player somehow hasn't reached this segment (safety net)
		while proj < 0.0 and seg_idx > 0:
			seg_idx -= 1
			cur_seg  = _track_segs[seg_idx] as TrackSeg
			proj     = (player.global_position - cur_seg.origin).dot(cur_seg.direction)

		_last_seg_idx     = seg_idx
		_player_path_dist = cur_seg.path_start + clampf(proj, 0.0, cur_seg.length)

	_update_song_sync(delta)

	if not _track_segs.is_empty():
		var seg_idx: int      = _path_seg_idx_at(_player_path_dist)
		var cur_seg: TrackSeg = _track_segs[seg_idx] as TrackSeg

		# Pure current-segment direction — ALWAYS used for velocity and lateral correction.
		# Blending these into the physics causes the lane-snap to fire huge correction
		# forces when right_dir rotates 90°, shooting the player off the track.
		var pfwd: Vector3 = cur_seg.direction
		var prgt: Vector3 = cur_seg.right

		# ── Look-ahead visual blend — only drives rotation.y / camera turning.
		# Starts 45 m before the junction so the body pre-rotates smoothly.
		# The actual movement direction stays pure until the player crosses the junction.
		const LOOK_AHEAD_M: float = 20.0
		var vis_fwd: Vector3 = cur_seg.direction   # default: same as movement dir
		var dist_to_seg_end: float = cur_seg.path_end() - _player_path_dist
		if dist_to_seg_end < LOOK_AHEAD_M and seg_idx + 1 < _track_segs.size():
			var next_seg: TrackSeg = _track_segs[seg_idx + 1] as TrackSeg
			# ease-in curve: slow at first, accelerates as the corner approaches
			var t: float = 1.0 - (dist_to_seg_end / LOOK_AHEAD_M)
			var blend: float = t * t
			vis_fwd = pfwd.lerp(next_seg.direction, blend).normalized()
			# NOTE: prgt intentionally NOT blended — lane correction stays stable

		var pctr: Vector3 = _path_pos_at(_player_path_dist)
		player.set_forward_dir(pfwd, prgt, vis_fwd)
		player.set_track_center(pctr)

	# Recolour any live halo rings each frame.
	# Alpha is preserved so the fade-in / fade-out tweens still work correctly.
	# Halos cycle on their OWN independent random stream (_current_halo_cycle_color)
	# rather than sharing _current_cycle_color with gates/floor/rail/world — sharing
	# one function meant every cycle-affected thing showed the identical color at
	# the identical instant, which read as the halo's color "spilling" onto gates.
	if _visual_tick(_TICK_HALO, delta) > 0.0 and _fx_pool != null:
		var _halo_col_a: Color = _current_halo_cycle_color(t_s)
		var _halo_col_b: Color = _current_halo_cycle_color_b(t_s) 			if GameConfig.halo_dual_color else _halo_col_a
		_fx_pool.update_halo_colors(_halo_col_a, _halo_col_b)
		if _menace != null:
			_menace.set_ring_colors(_halo_col_a, _halo_col_b)

	# only show gates a few beats ahead instead of the whole song at once
	_update_gate_visibility()

	# gameplay judgement
	_judge_passed_unhit_gates_by_position()

	# Tell the character where the next gate wants him, so he looks at it.
	_update_look_ahead()

	# ...and whether the stretch he is running through is electric. Purely a
	# presentation switch — hitboxes, timing windows and scoring are identical in
	# and out of a zone. It makes him swap to the compact "*Elec" clips and drop
	# the flourish, because in here a gate is a live arc and contact is death.
	if player != null:
		player.set_electric(_is_electric_at(t_s))

	# floor now reacts to BEATS
	_run_floor_beats(t_s)

	# melody/fx can still drive world-side visuals
	_run_world_events(t_s)

	# Grind-rail system — spawn/update rail + sparks during rap segments
	_update_grind_system(t_s)
	# ...and filmed: rail cam, sparks, letterbox, scrape (GrindCinema.gd)
	if _grind_cinema != null:
		_grind_cinema.update(t_s, delta)
	# Running sections: gate shards, trail, city heat, sky, trackside (RunnerFlair.gd)
	if _flair != null:
		_flair.update(t_s, delta)
	if _fever != null:
		_fever.update(delta)
	if _replay != null and not _song_finish_pending:
		_replay.record(delta, t_s)
	if _shield != null:
		_shield.update(delta)
	# Charge tunnel — drop buildups (free-slide hoop threading → ×100 overdrive)
	_update_charge_tunnel(t_s, delta)
	# ...filmed: hoop ignition, aura, letterbox, the drop (ChargeCinema.gd)
	if _charge_cinema != null:
		_charge_cinema.update(t_s, delta)
	# Smash gates — the mash window, the wall's cracks, the impact
	if _smash != null:
		_smash.update(t_s, delta)
	# WJ descent ramp — jump lock while the player is in the drop zone
	_update_wj_slide(delta)
	# WJ ×2 bonus — ends the moment the top of the climb is reached. Has to run
	# here, after the path-tracking block above, so it tests a _player_path_dist
	# that is current this frame rather than one frame stale.
	_update_wj_bonus(delta)
	# The climb, filmed: crane cam, wall prints, target ring, dive (WallJumpCinema.gd)
	if _wj_cinema != null:
		_wj_cinema.update(t_s, delta)
	_update_lyrics(t_s)

	# Floor glow under each foot strike
	_check_footstep_ripple(delta)

	# Fall detection — show death/retry screen if player drops into the void
	if not _fell and player.global_position.y < -12.0:
		# DEVTOOLS — no-death puts him back on the track instead. Remove with the console.
		if (dev_no_death and DevTools.no_death) or (_practice_on and dev_no_death) or _mod_nofail:
			_dev_rescue()
		elif _practice_on:
			_practice_fail()
		else:
			_fell = true
			_trigger_death()

# ── Countdown / level-start ───────────────────────────────────────────────────

func _spawn_countdown_ui() -> void:
	# Create a high-priority CanvasLayer so it sits above everything else
	var cl := CanvasLayer.new()
	cl.layer = 50
	cl.name  = "CountdownLayer"
	add_child(cl)

	var s: float = UiStyle.scale_for(_vp())

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cl.add_child(root)

	# Dark semi-transparent overlay so the player can see the track loading
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.01, 0.06, 0.58)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bg)

	# Song title
	var title_text: String = _beatmap_title if _beatmap_title != "" 		else str(Run.current_song_key).strip_edges().replace("_", " ")
	if title_text == "" or title_text == "null":
		title_text = "GET READY"
	_countdown_title = UiStyle.label(title_text.to_upper(), UiStyle.caption(6.0), int(20 * s), Color.WHITE)
	_countdown_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_title.set_anchors_preset(Control.PRESET_CENTER)
	_countdown_title.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_countdown_title.grow_vertical   = Control.GROW_DIRECTION_BOTH
	_countdown_title.offset_left     = -560 * s
	_countdown_title.offset_right    = 560 * s
	_countdown_title.offset_top      = -110 * s
	_countdown_title.offset_bottom   = -110 * s + 40 * s
	_countdown_title.self_modulate   = UiStyle.signature_color(0.2)
	root.add_child(_countdown_title)

	# Big countdown numeral
	_countdown_label = UiStyle.label("GET READY", UiStyle.display(900, 6.0), int(88 * s), Color.WHITE)
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_label.vertical_alignment   = VERTICAL_ALIGNMENT_CENTER
	_countdown_label.set_anchors_preset(Control.PRESET_CENTER)
	_countdown_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_countdown_label.grow_vertical   = Control.GROW_DIRECTION_BOTH
	_countdown_label.offset_left     = -560 * s
	_countdown_label.offset_right    = 560 * s
	_countdown_label.offset_top      = -55 * s
	_countdown_label.offset_bottom   = 55 * s
	_countdown_label.self_modulate   = Color(1.00, 0.45, 0.72)
	root.add_child(_countdown_label)


func _update_countdown(delta: float) -> void:
	_countdown_timer -= delta
	# Also wait on _warmup_done — if shader warm-up is still forcing gates
	# visible to compile their pipelines, don't cut over to real gameplay
	# (and its normal distance-windowed gate visibility) out from under it.
	if _countdown_timer <= 0.0 and _warmup_done:
		_start_level()


## Gates only become visible within min_gate_preview_distance while the
## player is stationary (see _update_gate_visibility()) — so most of a
## level's gate variety never actually gets *drawn*, and therefore never
## gets its render pipeline compiled by the GPU driver, until the player
## runs into an unseen gate type mid-level. That's the real source of the
## "choppy first 10-20 seconds" stutter, worst on levels that throw varied
## gates at the player immediately with no lead-in.
##
## Fix: force every already-built gate visible for a handful of frames
## right now, hidden behind the countdown's dark overlay, so the driver
## compiles every unique gate pipeline while the player is still looking
## at "GET READY" — then hide them again and hand back to
## _update_gate_visibility() for normal distance-windowed reveal. Never
## touches _gate_animated, so each gate's pop-in reveal tween still plays
## the first time the player actually approaches it later.
func _warmup_shader_precompile() -> void:
	for gate in gate_nodes:
		if gate != null and gate.process_mode != Node.PROCESS_MODE_DISABLED:
			gate.visible = true

	# A handful of real frames — enough for the renderer to submit draw
	# calls for everything now visible and for the driver to work through
	# compiling whatever pipelines it hasn't seen yet this run.
	for _i in range(8):
		await get_tree().process_frame

	for gate in gate_nodes:
		if gate != null:
			gate.visible = false

	_warmup_done = true


func _start_level() -> void:
	_level_started = true

	# "GO!" flash — then remove the entire countdown canvas
	if _countdown_label != null:
		_countdown_label.text = "GO!"
		_countdown_label.self_modulate = Color(0.30, 1.00, 0.55, 1.0)
		var gtw := create_tween()
		gtw.tween_property(_countdown_label, "modulate:a", 0.0, 0.45)
		# Remove the whole CountdownLayer once the flash is done
		var cl: Node = get_node_or_null("CountdownLayer")
		if cl != null:
			gtw.tween_callback(cl.queue_free)

	# Start the music and hand back input on the same frame. The runner starts
	# with it too, unless this device's sound arrives late: then the song clock
	# opens below zero (it is "position minus offset") and he waits at the line
	# until it gets there — _process releases him. Starting him now and letting
	# the sync claw the offset back would play the opening bars visibly slow.
	# Practice starts the song part-way in; he was already moved to match, so
	# the origin (where he stood at song time 0) is that far back along the path.
	_sync_origin_dist = _path_dist_of_player_unclamped() - _practice_t0 * player.forward_speed
	_sync_err_s = 0.0
	player.sync_speed_scale = 1.0
	player.input_disabled = false
	_practice_apply_speed()
	if music.stream != null:
		music.play(_practice_t0)
	_sync_hold = music.stream != null and GameConfig.get_audio_offset_s() > 0.0
	player.set_physics_process(not _sync_hold)


func _setup_music() -> void:
	# Beatmap song_path always wins — song_stream is just an editor/fallback override.
	# NOTE: we only ASSIGN the stream here — actual playback starts in _start_level()
	# after the countdown, so music and gameplay are always perfectly in sync.
	var song_from_chart: AudioStream = _try_load_song_from_chart()
	if song_from_chart != null:
		music.stream = song_from_chart
	elif song_stream != null:
		music.stream = song_stream

	# Song rides the Music bus, hit/miss feedback rides SFX — see
	# audio/default_bus_layout.tres. Set here rather than in the .tscn so the
	# routing is visible next to the code that owns the stream.
	music.bus = "Music"

	if music.stream == null:
		push_warning("BeatRunner: no song found — set song_path in the beatmap JSON or assign song_stream in the Inspector.")

## The song clock, unclamped: seconds into the song as the player HEARS it,
## lined up with the frame being drawn. GameConfig.song_clock() owns the
## formula — playback position, plus the time since the last mix, minus this
## output device's offset — and the mapper reads the same one.
##
## The offset is the calibrated audio-vs-display delay when the device has been
## through AudioCalibrator, which already contains the engine's buffer latency;
## otherwise it IS the engine's buffer latency. Either way it is subtracted
## exactly once, so do not also subtract AudioServer.get_output_latency() here.
##
## Runs negative for the first `offset` seconds after the song starts.
func _song_clock() -> float:
	if not _level_started:
		return 0.0   # countdown is running — no song yet
	return GameConfig.song_clock(music)


func _song_time() -> float:
	return maxf(0.0, _song_clock())


## Where the runner is along the path right now, WITHOUT the clamp to the first
## segment that _player_path_dist carries — he may spawn a little behind the
## start of it, and the sync origin has to see that.
func _path_dist_of_player_unclamped() -> float:
	if _track_segs.is_empty() or player == null:
		return _player_path_dist
	# Looked up from his tracked distance, NOT read off _last_seg_idx: that is a
	# shared cursor which every _path_seg_at() call moves, and by the time the
	# countdown ends the gate build has left it parked far down the track.
	# Projecting him onto that segment put the origin ~88 s of track away.
	var seg: TrackSeg = _path_seg_at(_player_path_dist)
	return seg.path_start + (player.global_position - seg.origin).dot(seg.direction)


## Holds the runner on the song. See the block comment at _SYNC_GAIN.
func _update_song_sync(delta: float) -> void:
	if player == null:
		return
	# Only while there is a live clock to follow. A stopped stream reports
	# position 0, and steering toward that would brake him to the limit for the
	# whole of a death fall or the run-out after the last note.
	if not _level_started or _sync_hold or _song_finish_pending \
			or not music.playing or music.stream_paused:
		player.sync_speed_scale = 1.0
		return
	# Floored at zero because _player_path_dist is: he may spawn a step behind
	# the first segment, and until he crosses onto it both read 0.
	var target: float = maxf(0.0, _sync_origin_dist + _song_clock() * player.forward_speed)
	_sync_err_s = (_player_path_dist - target) / maxf(player.forward_speed, 0.001)
	var want: float = 1.0 - clampf(_sync_err_s * _SYNC_GAIN,
		-_SYNC_MAX_TRIM, _SYNC_MAX_TRIM)
	# No trim on the wall-jump climb. Every launch is tuned so the arc lands on
	# the next ledge at normal speed; after a long frame hitch the trim ran at
	# +12 % for a second or more and carried him off the far end of a ledge.
	# The climb is judged by position, not time, so being a little behind the
	# music there costs nothing — he catches up on the platform and the ramp.
	if _wj_climb_top_z >= 0.0 and is_finite(_wj_zone_start_z) \
			and _player_path_dist >= _wj_zone_start_z and _player_path_dist < _wj_climb_top_z + 1.0:
		want = 1.0
	player.sync_speed_scale = lerpf(player.sync_speed_scale, want,
		1.0 - exp(-_SYNC_SMOOTH * delta))


func _thin_beats(events: Array[Dictionary], min_gap_s: float) -> Array[Dictionary]:
	# Drop any beat that arrives less than min_gap_s after the previous kept beat.
	# This makes dense/fast musical passages playable by capping gate frequency.
	var out: Array[Dictionary] = []
	var last_t: float = -9999.0
	for e in events:
		var t: float = float(e.get("t", 0.0))
		if t - last_t >= min_gap_s:
			out.append(e)
			last_t = t
	return out


func _load_chart_and_build_plan() -> void:
	gameplay_events.clear()
	world_events.clear()
	runner_plan.clear()
	gate_nodes.clear()

	if beatmap_json_path == "":
		push_warning("BeatRunner: beatmap_json_path is empty.")
		return
	if not FileAccess.file_exists(beatmap_json_path):
		push_warning("BeatRunner: beatmap file not found: %s" % beatmap_json_path)
		return

	var f: FileAccess = FileAccess.open(beatmap_json_path, FileAccess.READ)
	if f == null:
		push_warning("BeatRunner: failed to open beatmap json.")
		return

	var txt: String = f.get_as_text()
	f.close()

	var parsed: Variant = JSON.parse_string(txt)
	if parsed is not Dictionary:
		push_warning("BeatRunner: invalid beatmap json.")
		return

	var d: Dictionary = parsed as Dictionary

	# Countdown title. Always the beatmap KEY with underscores back to spaces —
	# the same string SongSelect puts on the card, so one song has one name. The
	# optional JSON "title" override is gone: no chart ever set it, and the audio
	# filename fallback it hid behind produced a second, different name.
	_beatmap_title = beatmap_json_path.get_file().get_basename().replace("_", " ")

	var evs: Variant = d.get("events", [])
	if evs is not Array:
		return

	for item in (evs as Array):
		if item is not Dictionary:
			continue
		var e: Dictionary = (item as Dictionary).duplicate(true)

		var pass_id: String = String(e.get("capture_pass", ""))
		if pass_id == "beats":
			gameplay_events.append(e)
		elif pass_id == "melody" or pass_id == "fx":
			world_events.append(e)

	gameplay_events.sort_custom(Callable(self, "_sort_event_by_t"))
	world_events.sort_custom(Callable(self, "_sort_event_by_t"))
	# Beat holds become smash gates; the beats inside their windows go.
	_extract_smash_holds()

	# Remove beats that are too close together to be physically playable.
	# The minimum gap scales with BPM: at high tempo we allow denser gates (down
	# to a hard floor for reaction time); at slow tempo we respect beat spacing.
	# Originally (0.20, ×0.55), which killed 1-2 out of every hardstyle
	# double/triple/quadruple kick. First loosened to (0.08, ×0.35) — still not
	# enough: at 150-160 BPM (Echoes in My Blood's range), 16th-note kick rolls
	# sit at beat_s/4 ≈ 0.094-0.1 s apart, and ×0.35 was landing at ~0.13-0.14 s
	# — still above the roll spacing, so it was still eating every other kick.
	# Now ×0.22 (comfortably under beat_s/4, with margin for tap-timing jitter
	# in the captured chart) so a full 16th-note roll survives intact at these
	# tempos. 32nd-note ornaments (beat_s/8) still get thinned some — that's
	# ~20 hits/sec, past what's meant to be individually tapped anyway.
	var _raw_beat_s: float = _estimate_runner_avg_beat_s(gameplay_events)
	var _min_gap_s:  float = maxf(0.06, _raw_beat_s * 0.48)
	gameplay_events = _thin_beats(gameplay_events, _min_gap_s)

	_runner_avg_beat_s = _estimate_runner_avg_beat_s(gameplay_events)
	# FEWER GATES modifier: at most about one gate a beat. Thinned after the beat
	# length is measured, so the run's physics and timing still follow the song.
	if String(_mod("gates")) == "fewer":
		gameplay_events = _thin_beats(gameplay_events, _runner_avg_beat_s * 1.05)

	# Calibrate player physics NOW (not after this function returns) so the wall-jump
	# feasibility check used during plan building sees the correct BPM-scaled gravity
	# and jump velocity. Safe to call again later — set_beat_duration is idempotent.
	player.set_beat_duration(_runner_avg_beat_s)
	# The laser rig is built long before this, so hand it the real tempo now —
	# otherwise its sweep stays on the placeholder 0.5 s beat all song.
	if _laser_rig != null:
		_laser_rig.set_beat(_runner_avg_beat_s)

	# Let SongSelect override the pattern mode via the Run autoload
	var run_mode: String = str(Run.get("runner_pattern_mode")).strip_edges()
	if run_mode != "" and run_mode != "null" and run_mode != "Null":
		runner_pattern_mode = run_mode

	_setup_runner_rng()

	# Rap data FIRST: the grind rails live on those segments, and wall-jump
	# placement inside _build_runner_plan_from_beats has to be able to see them
	# to stay clear. Parsed after the plan, _rap_segs was still empty when the
	# wall jump was chosen, so one could be dropped straight onto a rail.
	# Safe to move up -- _parse_rap_data only needs _runner_avg_beat_s, which is
	# set further above.
	_parse_rap_data(d)

	runner_plan = _build_runner_plan_from_beats(gameplay_events)
	_insert_smash_entries()
	_parse_drop_buildups(d)
	_force_charge_exit_lanes()
	_parse_electric_zones(d)
	_link_smash_zones()
	_parse_lyrics(d)
	_apply_beatmap_lyric_font(d)

# ── Smash gates ───────────────────────────────────────────────────────────────
# See SmashGate.gd. A HOLD on the beats pass is a smash: mash for the length of
# the hold, hit the wall at its end. Melody and fx holds are untouched.

## Shortest beat hold that counts as a smash. Anything shorter is a stray drag
## in the mapper rather than an intended hold.
const _SMASH_MIN_HOLD_S: float = 0.35
## Clear track after the impact before the next gate, so the first gate of the
## (authored) electric zone does not arrive in the same breath as the wall.
const _SMASH_RECOVER_S: float = 0.35

var _smash_holds: Array[Dictionary] = []   # {t0, t1, roll, mash_target}
var _smash: SmashGate = null
## 0..1, set by SmashGate as a roll builds: tightens the view into the wall.
var _smash_squeeze: float = 0.0
## Set by SmashGate after a wall breaks: the FOV punch (decays from 1), and
## the shockwave as Vector2(origin path distance, front path distance) —
## y < 0 when there is none. The lamps the front reaches flicker.
var _smash_punch: float = 0.0
var _smash_shock: Vector2 = Vector2(0.0, -1.0)


func _extract_smash_holds() -> void:
	_smash_holds.clear()
	for e in gameplay_events:
		if String(e.get("type", "")) != "hold":
			continue
		var dur: float = float(e.get("dur", 0.0))
		if dur < _SMASH_MIN_HOLD_S:
			continue
		var t0: float = float(e.get("t", 0.0))
		# The roll the hold covers: every beat hit inside it. These are what
		# the player would be tapping if they could; the mash stands in for
		# them, and the target and the wall's reactions are built from them.
		var roll := PackedFloat32Array()
		for e2 in gameplay_events:
			var t2: float = float(e2.get("t", 0.0))
			if String(e2.get("type", "")) != "hold" and t2 >= t0 and t2 < t0 + dur:
				roll.append(t2)
		# Presses the mapper set for this wall; 0 = the recommended amount.
		_smash_holds.append({"t0": t0, "t1": t0 + dur, "roll": roll,
			"mash_target": int(e.get("mash_target", 0))})
	if _smash_holds.is_empty():
		return
	# No other gates during a mash: he is locked to the middle lane, charging.
	var kept: Array[Dictionary] = []
	for e in gameplay_events:
		var t: float = float(e.get("t", 0.0))
		var inside: bool = false
		for h: Dictionary in _smash_holds:
			if t >= float(h["t0"]) - 0.05 and t <= float(h["t1"]) + _SMASH_RECOVER_S:
				inside = true
				break
		if not inside:
			kept.append(e)
	gameplay_events = kept


func _insert_smash_entries() -> void:
	if _smash_holds.is_empty():
		return
	var mid: int = player.lane_xs.size() / 2
	for h: Dictionary in _smash_holds:
		runner_plan.append({
			"t":            float(h["t1"]),
			"action":       "smash",
			"pre_lane":     mid,
			"post_lane":    mid,
			"source_lane":  0,
			"section_tag":  "smash",
			"phrase_index": -1,
			"mash_t0":      float(h["t0"]),
			"mash_target":  int(h.get("mash_target", 0)),
			"roll":         h.get("roll", PackedFloat32Array()),
		})
	runner_plan.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("t", 0.0)) < float(b.get("t", 0.0)))

	# The first gate after a wall is always in the middle lane. He is locked to
	# the middle for the whole mash and the wall hides what is behind it, so a
	# gate there asking for a side lane could only be reacted to, never read.
	# A lane gate is judged on where he is at its beat, so moving its lane to
	# the middle makes it a gate he is already lined up for. Wall-jump entries
	# keep their own placement.
	for i in runner_plan.size():
		if String(runner_plan[i].get("action", "")) != "smash":
			continue
		var j: int = i + 1
		while j < runner_plan.size() and String(runner_plan[j].get("action", "")) == "smash":
			j += 1
		if j >= runner_plan.size():
			continue
		var nxt: Dictionary = runner_plan[j]
		if String(nxt.get("action", "")).begins_with("wall"):
			continue
		nxt["pre_lane"] = mid
		nxt["post_lane"] = mid

	# From story level 5 on, and always in freeplay, the charge burns echo
	# energy and Meeko glows rainbow for it.
	var rainbow: bool = true
	if Run.in_story_mode():
		var data: StoryMapData = StoryMapData.load_from()
		rainbow = data != null and data.order.find(Run.story_node_id) >= 4
	_smash = SmashGate.new()
	add_child(_smash)
	_smash.setup(self, rainbow, _runner_avg_beat_s)
	for i in runner_plan.size():
		if String(runner_plan[i].get("action", "")) == "smash":
			var m0: float = float(runner_plan[i].get("mash_t0", 0.0))
			var m1: float = float(runner_plan[i]["t"])
			# The melody under the hold fires the run-up's pylons.
			var melody := PackedFloat32Array()
			for we: Dictionary in world_events:
				var wt: float = float(we.get("t", 0.0))
				if String(we.get("capture_pass", "")) == "melody" and wt >= m0 and wt < m1:
					melody.append(wt)
			_smash.add(i, m0, m1, int(runner_plan[i].get("mash_target", 0)),
				runner_plan[i].get("roll", PackedFloat32Array()), melody)


## A zone that starts at a smash's impact (within a fraction of a beat) is the
## zone behind that wall: its blackout runs from the start of the hold, so the
## dark is visibly waiting on the far side while the player mashes, and the
## wall lets its light through the cracks. Called once the zones are parsed.
func _link_smash_zones() -> void:
	if _smash == null or _smash_holds.is_empty():
		return
	for h: Dictionary in _smash_holds:
		var t1: float = float(h["t1"])
		for zone: Dictionary in _electric_zones:
			if absf(float(zone.get("start_t", 0.0)) - t1) <= 0.3:
				zone["smash_t0"] = float(h["t0"])
				_smash.set_zone_after(t1)
				break


## The world's pulse on each hit of a smash roll. Lighter than a full beat
## pulse (_pulse_floor_beat): a quick floor flash and the skyline, so a 16th
## roll reads as a roll and not a strobe. SmashGate thins it further under
## reduced flashing.
func _smash_roll_pulse() -> void:
	_beat_phase = 1.0
	if _city != null and not _is_electric_at(_song_time()):
		_city.strike()
	if _floor_material != null:
		var peak: float = lerpf(0.10, 0.55, _world_vitality) * GameConfig.flash_scale()
		_floor_material.emission_enabled = true
		_floor_material.emission_energy_multiplier = maxf(
			_floor_material.emission_energy_multiplier, peak)
		var tw: Tween = create_tween()
		tw.tween_property(_floor_material, "emission_energy_multiplier", 0.02, 0.09)


## Called by SmashGate when a wall breaks: score it, charge the health.
func _on_smash_resolved(gi: int, presses: int, target: int, hp_cost: float,
		heal_hp: float = 0.0) -> void:
	_sec_add("smash", clampf(float(presses) / float(maxi(target, 1)), 0.0, 1.0))
	var smash_k: float = float(presses) / float(maxi(target, 1))
	if _replay != null and smash_k >= 0.6:
		_replay.mark(70.0 + 30.0 * minf(smash_k, 1.0), "SMASH", _song_time())
	if gi >= 0 and gi < gate_judged.size():
		gate_judged[gi] = true
		gate_success[gi] = true
	_gates_hit += 1
	_combo += 1
	_max_combo = maxi(_max_combo, _combo)
	var ratio: float = clampf(float(presses) / float(maxi(target, 1)), 0.0, 1.5)
	_score += int(1000.0 * ratio) * _score_multiplier()
	if hp_cost > 0.0 and not dev_no_death:
		_health_pct = clampf(_health_pct - hp_cost / 100.0, 0.0, 1.0)
	# Overcharge: pressing past the target gives a little health back.
	if heal_hp > 0.0:
		_health_pct = clampf(_health_pct + heal_hp / 100.0, 0.0, 1.0)
	_update_hud_score()
	_update_hud_health()
	_hud_flash_color(Color(1.0, 0.85, 0.95, 0.45), 0.30)
	_shake_camera()
	_beat_cam_t = 1.0
	if _hud != null:
		_hud.combo_flash(Color(1.5, 1.3, 0.4, 1.0), 0.05, 0.16)
	var verdict: String = "SMASH!  no damage" if hp_cost <= 0.0 \
		else "SMASH!  −%d HP" % int(round(hp_cost))
	if heal_hp >= 1.0:
		verdict = "OVERCHARGE!  +%d HP" % int(round(heal_hp))
	_show_grind_banner(verdict, Color(1.0, 0.45, 0.75) if hp_cost > 10.0 else Color(0.5, 1.0, 0.7))
	if _health_pct <= 0.0 and not dev_no_death:
		_trigger_death()


func _setup_runner_rng() -> void:
	if runner_seed_override != 0:
		_runner_rng.seed = runner_seed_override
		return

	match runner_pattern_mode:
		"tutorial_fixed":
			_runner_rng.seed = 1337

		"song_seeded":
			var seed_src: String = "%s|%d|%d" % [beatmap_json_path, gameplay_events.size(), world_events.size()]
			_runner_rng.seed = _hash_string_simple(seed_src)

		"run_random":
			# Re-use the seed from a previous run of the same song (retry),
			# so the map stays identical until the player explicitly goes back
			# to song select and picks a song (which resets Run.run_seed to 0).
			if Run.run_seed != 0:
				_runner_rng.seed = Run.run_seed
			else:
				# Pick a seed that has never been played for this song before
				_runner_rng.randomize()
				while Save.is_seed_used(Run.current_song_key, _runner_rng.seed):
					_runner_rng.randomize()
				Run.run_seed   = _runner_rng.seed
				Run.song_lives = GameConfig.lives_per_song   # fresh song → full lives
				Save.mark_seed_used(Run.current_song_key, Run.run_seed)

		_:
			_runner_rng.seed = 1337


func _hash_string_simple(s: String) -> int:
	var h: int = 2166136261
	for i in range(s.length()):
		h = h ^ s.unicode_at(i)
		h = int(h * 16777619)
		h = abs(h)
	return max(1, h)

func _try_load_song_from_chart() -> AudioStream:
	if beatmap_json_path == "" or not FileAccess.file_exists(beatmap_json_path):
		return null

	var f: FileAccess = FileAccess.open(beatmap_json_path, FileAccess.READ)
	if f == null:
		return null
	var txt: String = f.get_as_text()
	f.close()

	var parsed: Variant = JSON.parse_string(txt)
	if parsed is not Dictionary:
		return null

	var d: Dictionary = parsed as Dictionary
	var song_path: String = String(d.get("song_path", ""))
	if song_path == "":
		return null

	# res:// path (correct, preferred)
	if song_path.begins_with("res://") and ResourceLoader.exists(song_path):
		var r: Resource = load(song_path)
		if r is AudioStream:
			return r as AudioStream

	# Absolute path fallback (ManualMapper sometimes saves full Windows paths)
	if FileAccess.file_exists(song_path):
		var r: Resource = load(song_path)
		if r is AudioStream:
			return r as AudioStream

	push_warning("[BeatRunner] Could not load song from path: '%s'" % song_path)

	return null

# ── Phrase-aware planner ────────────────────────────────────────────────────
# Beats are grouped into phrases (default 8 beats). Each phrase gets one
# section type (zigzag / jump_chain / slide_recover / rush / breathe).
# Within a phrase, actions form a coherent pattern instead of beat-by-beat
# random decisions. This is also the extension point for wall-jump and rail
# section types in Phase 3.

const PHRASE_BEATS: int     = 8   # target beats per phrase
const MIN_PHRASE_BEATS: int = 4   # phrases smaller than this get merged up


func _build_runner_plan_from_beats(beat_events: Array[Dictionary]) -> Array[Dictionary]:
	if beat_events.is_empty():
		return []

	# 1. Split beat stream into musical phrases
	var phrases: Array = _segment_phrases(beat_events)

	# 2. Analyse each phrase (density, position in song, etc.)
	var song_end_t: float = float(beat_events[-1].get("t", 1.0))
	var analyses: Array[Dictionary] = []
	for phrase in phrases:
		analyses.append(_analyse_phrase(phrase, song_end_t))

	# 3. Choose a section type per phrase
	var section_types: Array[String] = _choose_section_sequence(analyses)

	# 3b. Actively place exactly one wall-jump at the most evenly-spaced FEASIBLE
	# phrase. Searches every phrase, so if the natural pick was unjumpable we keep
	# looking; if nothing is jumpable, no WJ is placed (sections still get filled).
	_place_feasible_wall_jump(section_types, phrases, analyses)

	# 4. Generate per-beat actions inside each phrase
	var out: Array[Dictionary] = []
	var virtual_lane: int = 1
	# After a wall_jump phrase, stores the slide landing lane so the first
	# lane-change gate in the next section can match it. -1 = inactive.
	var wj_exit_lane: int = -1

	for pi in range(phrases.size()):
		var phrase: Array        = phrases[pi]
		var stype: String        = section_types[pi]
		var actions: Array[String] = _generate_section_actions(stype, phrase.size(), virtual_lane)

		# Safety net: every beat MUST get a renderable action. A generator that caps or
		# returns short (e.g. _gen_wall_jump stops at 10 beats, while merged phrases can
		# be longer) would otherwise leave the leftover beats as blank, invisible gates —
		# a "gap of notes" with no gate to hit. Pad to exactly phrase.size() with safe
		# alternating lane moves so the stretch is always filled.
		if actions.size() < phrase.size():
			var pad_lane: int = virtual_lane
			for a in actions:
				match a:
					"left":       pad_lane = maxi(0, pad_lane - 1)
					"right":      pad_lane = mini(player.lane_xs.size() - 1, pad_lane + 1)
					"wall_left":  pad_lane = player.lane_xs.size() - 1
					"wall_right": pad_lane = 0
			while actions.size() < phrase.size():
				if pad_lane >= player.lane_xs.size() - 1:
					actions.append("left");  pad_lane -= 1
				else:
					actions.append("right"); pad_lane += 1

		# Guard: a wall_jump phrase whose ACTUAL beat spacing isn't physically jumpable
		# would be culled at spawn time, leaving an empty corridor with no gates. Catch
		# it here and demote to a normal section so the beats are always filled in.
		if stype == "wall_jump":
			var wj_times: Array[float] = []
			for wj_bi in range(phrase.size()):
				if actions[wj_bi] == "wall_left" or actions[wj_bi] == "wall_right":
					wj_times.append(float(phrase[wj_bi].get("t", 0.0)))
			if not bool(_validate_wall_jump_feasibility(wj_times).get("feasible", false)):
				push_warning("[BeatRunner] WJ phrase %d not jumpable for this song — demoting to zigzag." % pi)
				stype   = "zigzag"
				actions = _generate_section_actions(stype, phrase.size(), virtual_lane)

		# If the previous phrase was wall_jump, fix the first lane-change gate in this
		# phrase so its open arch is on the same lane where the slide deposits the player.
		# Trick: wall_left ends on max_lane, wall_right ends on lane 0. Forcing "right"
		# at max_lane (or "left" at lane 0) clamps in place, giving post_lane == pre_lane
		# so the arch sits exactly where the player just landed — no extra movement needed.
		var wj_gate_fixed: bool = (wj_exit_lane < 0)   # true = no fix needed this phrase
		# Tracks the landing lane of the last wall_left/wall_right within THIS phrase.
		# Must come from the actual wall action, NOT virtual_lane at phrase end — padding
		# actions after the last wall jump can shift virtual_lane away from 0/max_lane.
		var last_wj_act_lane: int = -1

		for bi in range(phrase.size()):
			var e: Dictionary  = phrase[bi]
			var action: String = actions[bi]

			# Post-WJ phrase: player can't jump or slide right after the descent slide —
			# replace those actions with lane moves so they're always reachable.
			if wj_exit_lane >= 0 and (action == "jump" or action == "slide"):
				action = "right" if virtual_lane < player.lane_xs.size() - 1 else "left"

			# Snap the first lane-change gate to the ramp's exit lane. The trick is
			# to pick the direction that CLAMPS: "right" at the top lane (or "left"
			# at lane 0) leaves virtual_lane where it is, so the arch sits exactly
			# where the ramp put the player and the first gate after a wall jump
			# asks for nothing.
			#
			# The clamp only works from an OUTER lane, and the ramp can land in the
			# middle, so this used to give up there and leave an ordinary gate — which
			# meant coming off the bottom of the ramp and immediately having to dodge
			# sideways. Now that the descent asks for spark taps all the way down, that
			# is not a fair thing to ask, so the lane is forced directly instead.
			#
			# Overriding post_lane is enough on its own: a "left"/"right" gate is judged
			# purely on WHERE HE IS at the beat (BeatRunnerPlayer.matches_gate never
			# looks at the button), so an arch on the lane he is already standing in is
			# a gate that asks for nothing — exactly what the clamp trick achieved, but
			# from any lane.
			var force_ramp_lane: bool = false
			if not wj_gate_fixed and (action == "left" or action == "right"):
				force_ramp_lane = true
				wj_gate_fixed   = true

			var pre_lane: int  = virtual_lane

			match action:
				"left":       virtual_lane = max(0, virtual_lane - 1)
				"right":      virtual_lane = min(player.lane_xs.size() - 1, virtual_lane + 1)
				"wall_left":  virtual_lane = player.lane_xs.size() - 1   # bounce to right side
				"wall_right": virtual_lane = 0                            # bounce to left side
			# Applied AFTER the match so it wins over whatever the action would have
			# done: post_lane below reads virtual_lane, and that is what places the arch.
			if force_ramp_lane:
				virtual_lane = clampi(wj_exit_lane, 0, player.lane_xs.size() - 1)
			# Record wall landing lane separately — virtual_lane may drift if padding follows
			if action == "wall_left" or action == "wall_right":
				last_wj_act_lane = virtual_lane

			out.append({
				"t":            float(e.get("t", 0.0)),
				"action":       action,
				"pre_lane":     pre_lane,
				"post_lane":    virtual_lane,
				"source_lane":  int(e.get("lane", 0)),
				"section_tag":  stype,
				"phrase_index": pi,
			})

		# Record WJ exit lane for the following phrase. The player leaves a wall-jump
		# section at the bottom of the DESCENT RAMP, not at the wall they last
		# bounced off — so the exit lane is the ramp's lane. Roll it here, while the
		# plan is still being built, because the next phrase's first gate is placed
		# against it; _spawn_wj_geometry_on_path reads the same value back later so
		# the geometry and the chart agree.
		if stype == "wall_jump" and last_wj_act_lane >= 0:
			_wj_ramp_lane = _runner_rng.randi_range(0, player.lane_xs.size() - 1)
			wj_exit_lane  = _wj_ramp_lane
			# Leave the exit lane where the wall dropped them if virtual_lane has to
			# stay consistent for the padding logic above.
			virtual_lane  = _wj_ramp_lane
		else:
			wj_exit_lane = -1

	return out


# ── Phrase segmentation ─────────────────────────────────────────────────────

func _segment_phrases(events: Array[Dictionary]) -> Array:
	var gap_threshold: float = _runner_avg_beat_s * 2.5
	var phrases: Array       = []
	var current: Array       = []

	for i in range(events.size()):
		if current.size() > 0:
			var prev_t: float = float(current[-1].get("t", 0.0))
			var this_t: float = float(events[i].get("t", 0.0))
			# Break phrase on musical silence gap OR when target size is reached
			if (this_t - prev_t) > gap_threshold or current.size() >= PHRASE_BEATS:
				phrases.append(current)
				current = []
		current.append(events[i])

	if current.size() > 0:
		phrases.append(current)

	# Merge tiny tail phrases (< MIN_PHRASE_BEATS) into the previous phrase
	var merged: Array = []
	for ph in phrases:
		if merged.size() > 0 and (ph as Array).size() < MIN_PHRASE_BEATS:
			for e in ph:
				(merged[-1] as Array).append(e)
		else:
			merged.append(ph)

	return merged


# ── Phrase analysis ─────────────────────────────────────────────────────────

func _analyse_phrase(phrase: Array, song_end_t: float) -> Dictionary:
	var beat_count: int = phrase.size()
	if beat_count == 0:
		return {}

	var t_start: float  = float(phrase[0].get("t", 0.0))
	var t_end: float    = float(phrase[-1].get("t", t_start))
	var duration: float = max(0.01, t_end - t_start)
	var density: float  = float(beat_count) / duration   # beats/second

	# Inter-beat gap variance — higher = more irregular rhythm
	var gaps: Array[float] = []
	for i in range(1, beat_count):
		gaps.append(float(phrase[i].get("t", 0.0)) - float(phrase[i - 1].get("t", 0.0)))
	var avg_g: float = 0.0
	for g in gaps: avg_g += g
	if gaps.size() > 0: avg_g /= float(gaps.size())
	var variance: float = 0.0
	for g in gaps: variance += (g - avg_g) * (g - avg_g)
	if gaps.size() > 0: variance /= float(gaps.size())

	return {
		"beat_count": beat_count,
		"t_start":    t_start,
		"density":    density,
		"variance":   variance,
		"song_pos":   clampf(t_start / max(1.0, song_end_t), 0.0, 1.0),
	}


# ── Section type sequencing ─────────────────────────────────────────────────

func _choose_section_sequence(analyses: Array[Dictionary]) -> Array[String]:
	var result: Array[String] = []
	var history: Array[String] = []   # last N picked types for variety enforcement
	var wall_jump_used: bool = false
	for i in range(analyses.size()):
		var prev: String = history.back() if history.size() > 0 else ""
		var stype: String = _pick_section_type(analyses[i], prev, i, analyses.size(), wall_jump_used, history)
		if stype == "wall_jump":
			wall_jump_used = true
		result.append(stype)
		history.append(stype)
		if history.size() > 5:
			history.pop_front()

	# Wall-jump placement is handled by _place_feasible_wall_jump() (called from
	# _build_runner_plan_from_beats), which actively searches every phrase for the
	# most evenly-spaced FEASIBLE spot and places exactly one WJ there. The
	# `wall_jump_used` flag above only stops the natural pool from stacking multiple
	# tentative WJ tags; the dedicated pass clears them and re-chooses the spot.

	return result


# Actively choose the single best wall-jump location: scan every eligible phrase,
# score it by feasibility + how evenly spaced its beats are, and place the WJ at the
# best one. If the first/natural choice was unjumpable we simply keep searching, so a
# feasible spot is almost always found. If none exists, no WJ is placed (sections stay
# filled — never an empty corridor).
## True when a wall-jump section hosted by this phrase would overlap a grind
## rail. The rail spawns across a whole rap segment and the player rides it with
## no way to deal with wall geometry, so the two must never coexist on track.
##
## The span checked is the WJ CORRIDOR, not just the phrase: _prescan_wj_zone
## reserves 8 m before the first gate and ~100 m after the last for the elevated
## floor and the descent ramp, so the exclusion is measured over the same
## distance, converted to time at the runner's forward speed.
func _wj_phrase_hits_grind(phrase: Array) -> bool:
	if _rap_segs.is_empty() or phrase.is_empty():
		return false

	var t_first: float = float(phrase[0].get("t", 0.0))
	var t_last:  float = float(phrase[phrase.size() - 1].get("t", 0.0))

	var spd: float = 18.0
	if player != null and player.forward_speed > 0.1:
		spd = player.forward_speed
	var lead_s:  float = 8.0 / spd
	var trail_s: float = 100.0 / spd

	var wj_start: float = t_first - lead_s
	var wj_end:   float = t_last + trail_s

	for seg in _rap_segs:
		var st: float = float(seg.get("start_t", 0.0))
		var et: float = float(seg.get("end_t", 0.0))
		if wj_start < et and st < wj_end:
			return true
	return false


## True when a wall-jump section hosted by this phrase would run into a smash
## wall. The mash locks him to the middle lane and takes his controls, which
## on the platforms or the descent ramp drops him into the void — so the whole
## corridor (same span as _wj_phrase_hits_grind) has to be over, with a margin
## of running track, before the wall's prompt, and may only start once he is
## clear of the wall on the other side.
func _wj_phrase_hits_smash(phrase: Array) -> bool:
	if _smash_holds.is_empty() or phrase.is_empty():
		return false
	const MARGIN_S: float = 1.5
	var spd: float = 18.0
	if player != null and player.forward_speed > 0.1:
		spd = player.forward_speed
	var wj_start: float = float(phrase[0].get("t", 0.0)) - 8.0 / spd
	var wj_end: float = float(phrase[phrase.size() - 1].get("t", 0.0)) + 100.0 / spd
	for h: Dictionary in _smash_holds:
		var st: float = float(h["t0"]) - _runner_avg_beat_s - MARGIN_S
		var et: float = float(h["t1"]) + _SMASH_RECOVER_S + MARGIN_S
		if wj_start < et and st < wj_end:
			return true
	return false


## Whether a smash may take his lane and controls right now. Never while he is
## anywhere in a wall-jump section (the platforms, the descent ramp), in the
## air, or on a rail — locking him to the middle there kills him. The plan
## keeps wall jumps clear of smash walls (_wj_phrase_hits_smash); this is the
## safety net if one ever overlaps anyway.
func _smash_lane_lock_ok() -> bool:
	if player == null:
		return false
	if player.is_airborne() or player.is_grinding():
		return false
	if player.has_method("is_wj_descent") and player.is_wj_descent():
		return false
	if _wj_slide_engaged:
		return false
	if is_finite(_wj_zone_start_z):
		var pd: float = _player_path_dist
		var wj_end: float = maxf(_wj_zone_end_z, maxf(_wj_slide_end_z, _wj_ground_resume_z))
		if pd >= _wj_zone_start_z - 2.0 and pd <= wj_end + 2.0:
			return false
	return true


func _place_feasible_wall_jump(section_types: Array[String], phrases: Array, analyses: Array[Dictionary]) -> void:
	const MAX_WJ_BEAT_S: float = 0.74
	const WJ_PLACE_PROB: float = 0.50   # chance a song gets a WJ at all (set 1.0 = every song)
	# Phrases scoring at least this fraction of the best are all fair game, and
	# the winner is drawn from them weighted by score. Lower = more variety in
	# where the wall jump lands, at the cost of using weaker spots.
	const WJ_PICK_QUALITY_FLOOR: float = 0.72

	# Clear any WJ the natural pool tentatively placed — we pick the spot ourselves.
	for i in range(section_types.size()):
		if section_types[i] == "wall_jump":
			section_types[i] = "zigzag"

	if not GameConfig.wall_jumps_enabled or _runner_avg_beat_s >= MAX_WJ_BEAT_S:
		return
	# DEVTOOLS — "force a wall jump" skips the coin flip. The roll still happens
	# so the rest of the seeded layout is unchanged. Remove with the console.
	if _runner_rng.randf() >= WJ_PLACE_PROB and not DevTools.force_wall_jump:
		return   # intentionally WJ-free this song (variety)

	# Collect EVERY feasible non-edge phrase with its score, then choose among
	# the good ones at random rather than always taking the single best.
	# Scoring is fully deterministic (evenness, mid-song position, length), so
	# picking the maximum put the wall jump at the same spot in a song every
	# single run -- the only variety was whether it appeared at all.
	var cand_i: Array[int] = []
	var cand_w: Array[float] = []
	var best_score: float = 0.0
	for i in range(1, phrases.size() - 1):
		if int(analyses[i].get("beat_count", 0)) < 4:
			continue
		if _wj_phrase_hits_grind(phrases[i]):
			continue   # a rail runs here; the player has no answer to walls on it
		if _wj_phrase_hits_smash(phrases[i]):
			continue   # a smash wall would lock him to the middle mid-climb
		var score: float = _wj_phrase_score(phrases[i], analyses[i])
		if score <= 0.0:
			continue   # infeasible spacing
		cand_i.append(i)
		cand_w.append(score)
		best_score = maxf(best_score, score)

	if cand_i.is_empty():
		return

	# Keep only the genuinely good spots, then weight by score. A phrase well
	# below the best is a worse wall jump, not merely a different one, so it is
	# dropped rather than given a small chance of ruining a run.
	var floor_score: float = best_score * WJ_PICK_QUALITY_FLOOR
	var pick_i: Array[int] = []
	var pick_w: Array[float] = []
	for k in range(cand_i.size()):
		if cand_w[k] >= floor_score:
			pick_i.append(cand_i[k])
			pick_w.append(cand_w[k])

	var total: float = 0.0
	for w in pick_w:
		total += w
	var roll: float = _runner_rng.randf() * total
	var chosen: int = pick_i[pick_i.size() - 1]
	for k in range(pick_i.size()):
		roll -= pick_w[k]
		if roll <= 0.0:
			chosen = pick_i[k]
			break

	section_types[chosen] = "wall_jump"


# Scores a phrase as a wall-jump host. Returns -1.0 if the beat spacing isn't
# physically jumpable; otherwise a positive score rewarding EVEN spacing (low gap
# variation), a mid-song position, and having more gates to climb.
func _wj_phrase_score(phrase: Array, a: Dictionary) -> float:
	var times: Array[float] = []
	for bi in range(mini(phrase.size(), 10)):
		times.append(float(phrase[bi].get("t", 0.0)))
	if times.size() < 2:
		return -1.0
	if not bool(_validate_wall_jump_feasibility(times).get("feasible", false)):
		return -1.0

	# Evenness from the actual gaps — coefficient of variation (0 = perfectly even).
	var gaps: Array[float] = []
	for gi in range(times.size() - 1):
		gaps.append(times[gi + 1] - times[gi])
	var mean: float = 0.0
	for g in gaps: mean += g
	mean /= float(gaps.size())
	var varr: float = 0.0
	for g in gaps: varr += (g - mean) * (g - mean)
	varr /= float(gaps.size())
	var cov:      float = sqrt(varr) / maxf(0.001, mean)
	var evenness: float = 1.0 / (1.0 + cov * 4.0)            # → 1.0 when perfectly even

	var song_pos:     float = float(a.get("song_pos", 0.0))
	var mid_bonus:    float = maxf(0.0, 1.0 - absf(song_pos - 0.55) * 1.2)
	# Strongly prefer phrases long enough for the full 7-jump rainbow (need ~7 walls
	# after ≤2 setup beats, so ≥8-9 beats). Length now dominates so every jump is scored;
	# shorter phrases still win when nothing longer is feasible (geometry shows 7 ledges
	# either way).
	var enough: float = 1.0 if gaps.size() >= 8 else float(gaps.size()) / 8.0
	var length_bonus: float = enough * 1.6

	return evenness * 2.0 + mid_bonus + length_bonus


func _pick_section_type(a: Dictionary, prev: String, phrase_idx: int, _total: int, wall_jump_used: bool = false, history: Array[String] = []) -> String:
	if runner_pattern_mode == "tutorial_fixed":
		return _pick_section_tutorial(phrase_idx)

	var density: float  = float(a.get("density",    2.0))
	var song_pos: float = float(a.get("song_pos",   0.0))
	var n_beats: int    = int(a.get("beat_count",   8))

	# Pool grows as the song progresses. Early sections stay readable;
	# the full palette unlocks by the halfway point.
	var pool: Array[String]
	if song_pos < 0.20:
		# Intro — gentle movement only, no surprises
		pool = [
			"zigzag", "breathe", "sweep", "pendulum",
			"double_tap", "stagger", "triple",
			"slide_recover", "slide_rush", "slide_drift", "slide_spam",
			"rush", "jump_chain", "jump_recover", "jump_breathe",
			"jump_weave", "pulse", "stutter", "offbeat", "bounce",
			"funnel", "cross", "mirror", "wall_brush",
			"breathe_then_rush", "rush_then_breathe",
			"cascade_left", "cascade_right", "sprint_slide",
			"lane_lock", "wall_jump",
			"triple_jump", "syncopated", "rush_slide",      # new
			"wave_weave", "burst_recover",                  # new
			"slide_chain", "slide_weave", "end_jump", "end_slide",
			"march", "gallop", "diamond", "zipper",
			"skip3", "skip3_slide", "alternating_vert", "three_phase",
			"double_jump", "double_slide", "ladder_right", "ladder_left",
			"triple_slide", "wide_zigzag", "pinball", "shimmy",
			"spread", "center_sprint", "jump_gallop", "wave_jump",
			"slide_gallop",                                 # new x25
		]
	elif song_pos < 0.45:
		# Building — add slides, rhythm variations, simple combos
		pool = [
			"zigzag", "breathe", "sweep", "pendulum",
			"double_tap", "stagger", "triple",
			"slide_recover", "slide_rush", "slide_drift", "slide_spam",
			"rush", "jump_chain", "jump_recover", "jump_breathe",
			"jump_weave", "pulse", "stutter", "offbeat", "bounce",
			"funnel", "cross", "mirror", "wall_brush",
			"breathe_then_rush", "rush_then_breathe",
			"cascade_left", "cascade_right", "sprint_slide",
			"lane_lock", "wall_jump",
			"triple_jump", "syncopated", "rush_slide",      # new
			"wave_weave", "burst_recover",                  # new
			"slide_chain", "slide_weave", "end_jump", "end_slide",
			"march", "gallop", "diamond", "zipper",
			"skip3", "skip3_slide", "alternating_vert", "three_phase",
			"double_jump", "double_slide", "ladder_right", "ladder_left",
			"triple_slide", "wide_zigzag", "pinball", "shimmy",
			"spread", "center_sprint", "jump_gallop", "wave_jump",
			"slide_gallop",                                 # new x25
		]
	elif song_pos < 0.70:
		# Full gameplay — everything except the very hardest patterns
		pool = [
			"zigzag", "breathe", "sweep", "pendulum",
			"double_tap", "stagger", "triple",
			"slide_recover", "slide_rush", "slide_drift", "slide_spam",
			"rush", "jump_chain", "jump_recover", "jump_breathe",
			"jump_weave", "pulse", "stutter", "offbeat", "bounce",
			"funnel", "cross", "mirror", "wall_brush",
			"breathe_then_rush", "rush_then_breathe",
			"cascade_left", "cascade_right", "sprint_slide",
			"lane_lock", "wall_jump",
			"triple_jump", "syncopated", "rush_slide",      # new
			"wave_weave", "burst_recover",                  # new
			"slide_chain", "slide_weave", "end_jump", "end_slide",
			"march", "gallop", "diamond", "zipper",
			"skip3", "skip3_slide", "alternating_vert", "three_phase",
			"double_jump", "double_slide", "ladder_right", "ladder_left",
			"triple_slide", "wide_zigzag", "pinball", "shimmy",
			"spread", "center_sprint", "jump_gallop", "wave_jump",
			"slide_gallop",                                 # new x25
		]
	else:
		# Finale — full palette
		pool = [
			"zigzag", "breathe", "sweep", "pendulum",
			"double_tap", "stagger", "triple",
			"slide_recover", "slide_rush", "slide_drift", "slide_spam",
			"rush", "jump_chain", "jump_recover", "jump_breathe",
			"jump_weave", "pulse", "stutter", "offbeat", "bounce",
			"funnel", "cross", "mirror", "wall_brush",
			"breathe_then_rush", "rush_then_breathe",
			"cascade_left", "cascade_right", "sprint_slide",
			"lane_lock", "wall_jump",
			"triple_jump", "syncopated", "rush_slide",      # new
			"wave_weave", "burst_recover",                  # new
			"slide_chain", "slide_weave", "end_jump", "end_slide",
			"march", "gallop", "diamond", "zipper",
			"skip3", "skip3_slide", "alternating_vert", "three_phase",
			"double_jump", "double_slide", "ladder_right", "ladder_left",
			"triple_slide", "wide_zigzag", "pinball", "shimmy",
			"spread", "center_sprint", "jump_gallop", "wave_jump",
			"slide_gallop",                                 # new x25
		]

	# Only one wall_jump per song; skip if disabled, already used, or BPM too slow.
	# MAX_WJ_BEAT_S: below ~81 BPM the j-clamp freezes wall-jump physics while beat
	# intervals keep growing, so the player lands before the next gate fires.
	const MAX_WJ_BEAT_S: float = 0.74
	if wall_jump_used or not GameConfig.wall_jumps_enabled or _runner_avg_beat_s >= MAX_WJ_BEAT_S:
		pool = pool.filter(func(s: String) -> bool: return s != "wall_jump")

	# Dense passages → simpler patterns so fast gates stay readable
	if density > 3.0:
		pool = pool.filter(func(s: String) -> bool: return s in [
			"breathe", "slide_recover", "sweep", "lane_lock",
			"bounce", "jump_recover", "offbeat",
		])
		if pool.is_empty():
			pool = ["breathe"]

	# Short phrases — strip patterns that need length to read correctly
	if n_beats < 5:
		var needs_length: Array[String] = [
			"wall_jump", "jump_chain", "funnel", "cross", "mirror",
			"breathe_then_rush", "rush_then_breathe", "wall_brush",
			"cascade_left", "cascade_right", "stagger", "triple",
		]
		pool = pool.filter(func(s: String) -> bool: return s not in needs_length)

	# Never repeat same section back-to-back
	if pool.size() > 1:
		pool = pool.filter(func(s: String) -> bool: return s != prev)

	if pool.is_empty():
		pool = ["zigzag"]

	# Weighted pick — patterns seen recently get lower weight so they feel less
	# predictable.  Age 0 (just used) = 0.15 weight; unseen = 4.0 weight.
	if pool.size() > 1 and history.size() > 0:
		var weights: Array[float] = []
		for s in pool:
			var recency: int = history.rfind(s)   # -1 if not in history
			if recency == -1:
				weights.append(4.0)
			else:
				var age: int = history.size() - 1 - recency   # 0 = most recent
				weights.append(0.15 + age * 0.85)
		var total_w: float = 0.0
		for w in weights: total_w += w
		var r: float = _runner_rng.randf() * total_w
		var acc: float = 0.0
		for pi in range(pool.size()):
			acc += weights[pi]
			if r <= acc:
				return pool[pi]

	return pool[_runner_rng.randi() % pool.size()]


func _pick_section_tutorial(phrase_idx: int) -> String:
	# Fixed readable progression — one mechanic introduced at a time
	var seq: Array[String] = [
		"breathe",        # 0  ease in
		"zigzag",         # 1  introduce left/right
		"zigzag",         # 2  reinforce left/right
		"slide_recover",  # 3  introduce slide
		"zigzag",         # 4
		"rush",           # 5  introduce single-jump zigzag
		"zigzag",         # 6
		"slide_recover",  # 7
		"rush",           # 8  combined speed section
		"zigzag",         # 9
	]
	return seq[phrase_idx % seq.size()]


# ── Per-section action generators ───────────────────────────────────────────
# Every generator returns exactly beat_count actions.
# Lane tracking inside the generator must mirror what the main loop will do
# when it applies each action to virtual_lane (left/right move; jump/slide don't).

func _generate_section_actions(stype: String, beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String]
	match stype:
		"zigzag":           actions = _gen_zigzag(beat_count, start_lane)
		"jump_chain":       actions = _gen_jump_chain(beat_count, start_lane)
		"slide_recover":    actions = _gen_slide_recover(beat_count, start_lane)
		"rush":             actions = _gen_rush(beat_count, start_lane)
		"breathe":          actions = _gen_breathe(beat_count, start_lane)
		"wall_jump":        actions = _gen_wall_jump(beat_count, start_lane)
		"sweep":            actions = _gen_sweep(beat_count, start_lane)
		"pendulum":         actions = _gen_pendulum(beat_count, start_lane)
		"double_tap":       actions = _gen_double_tap(beat_count, start_lane)
		"stagger":          actions = _gen_stagger(beat_count, start_lane)
		"pulse":            actions = _gen_pulse(beat_count, start_lane)
		"stutter":          actions = _gen_stutter(beat_count, start_lane)
		"offbeat":          actions = _gen_offbeat(beat_count, start_lane)
		"triple":           actions = _gen_triple(beat_count, start_lane)
		"bounce":           actions = _gen_bounce(beat_count, start_lane)
		"slide_rush":       actions = _gen_slide_rush(beat_count, start_lane)
		"slide_drift":      actions = _gen_slide_drift(beat_count, start_lane)
		"slide_spam":       actions = _gen_slide_spam(beat_count, start_lane)
		"jump_recover":     actions = _gen_jump_recover(beat_count, start_lane)
		"jump_breathe":     actions = _gen_jump_breathe(beat_count, start_lane)
		"jump_weave":       actions = _gen_jump_weave(beat_count, start_lane)
		"lane_lock":        actions = _gen_lane_lock(beat_count, start_lane)
		"funnel":           actions = _gen_funnel(beat_count, start_lane)
		"cross":            actions = _gen_cross(beat_count, start_lane)
		"wall_brush":       actions = _gen_wall_brush(beat_count, start_lane)
		"breathe_then_rush":actions = _gen_breathe_then_rush(beat_count, start_lane)
		"rush_then_breathe":actions = _gen_rush_then_breathe(beat_count, start_lane)
		"mirror":           actions = _gen_mirror(beat_count, start_lane)
		"cascade_left":     actions = _gen_cascade_left(beat_count, start_lane)
		"cascade_right":    actions = _gen_cascade_right(beat_count, start_lane)
		"sprint_slide":     actions = _gen_sprint_slide(beat_count, start_lane)
		"triple_jump":      actions = _gen_triple_jump(beat_count, start_lane)
		"syncopated":       actions = _gen_syncopated(beat_count, start_lane)
		"rush_slide":       actions = _gen_rush_slide(beat_count, start_lane)
		"wave_weave":       actions = _gen_wave_weave(beat_count, start_lane)
		"burst_recover":    actions = _gen_burst_recover(beat_count, start_lane)
		"slide_chain":      actions = _gen_slide_chain(beat_count, start_lane)
		"slide_weave":      actions = _gen_slide_weave(beat_count, start_lane)
		"end_jump":         actions = _gen_end_jump(beat_count, start_lane)
		"end_slide":        actions = _gen_end_slide(beat_count, start_lane)
		"march":            actions = _gen_march(beat_count, start_lane)
		"gallop":           actions = _gen_gallop(beat_count, start_lane)
		"diamond":          actions = _gen_diamond(beat_count, start_lane)
		"zipper":           actions = _gen_zipper(beat_count, start_lane)
		"skip3":            actions = _gen_skip3(beat_count, start_lane)
		"skip3_slide":      actions = _gen_skip3_slide(beat_count, start_lane)
		"alternating_vert": actions = _gen_alternating_vert(beat_count, start_lane)
		"three_phase":      actions = _gen_three_phase(beat_count, start_lane)
		"double_jump":      actions = _gen_double_jump(beat_count, start_lane)
		"double_slide":     actions = _gen_double_slide(beat_count, start_lane)
		"ladder_right":     actions = _gen_ladder_right(beat_count, start_lane)
		"ladder_left":      actions = _gen_ladder_left(beat_count, start_lane)
		"triple_slide":     actions = _gen_triple_slide(beat_count, start_lane)
		"wide_zigzag":      actions = _gen_wide_zigzag(beat_count, start_lane)
		"pinball":          actions = _gen_pinball(beat_count, start_lane)
		"shimmy":           actions = _gen_shimmy(beat_count, start_lane)
		"spread":           actions = _gen_spread(beat_count, start_lane)
		"center_sprint":    actions = _gen_center_sprint(beat_count, start_lane)
		"jump_gallop":      actions = _gen_jump_gallop(beat_count, start_lane)
		"wave_jump":        actions = _gen_wave_jump(beat_count, start_lane)
		"slide_gallop":     actions = _gen_slide_gallop(beat_count, start_lane)
		_:                  actions = _gen_zigzag(beat_count, start_lane)

	# Post-pass: guarantee at least one lane-move gate between any two vertical
	# actions (jump or slide). Catches edge cases in all generators at once.
	_enforce_vert_gap(actions, start_lane)
	return actions


# Scan an action list and replace any vertical (jump/slide) that comes too soon
# after a previous one with a safe lane move.  Always guarantees exactly one
# lane gate between verticals.
func _enforce_vert_gap(actions: Array[String], start_lane: int) -> void:
	var max_lane: int  = player.lane_xs.size() - 1
	var lane: int      = start_lane
	var going_right: bool = lane * 2 <= max_lane
	var last_vert: int = -3   # pretend we had one 3 beats ago so beat 0 is always allowed

	for i in range(actions.size()):
		var a: String = actions[i]
		var is_vert: bool = (a == "jump" or a == "slide")

		if is_vert and i - last_vert < 3:
			# Too close — replace with a lane move
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions[i] = "right" if going_right else "left"
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
		else:
			# Track lane position for accurate fallback lane moves
			match actions[i]:
				"left":  lane = max(lane - 1, 0)
				"right": lane = min(lane + 1, max_lane)
			if is_vert:
				last_vert = i


func _gen_zigzag(beat_count: int, start_lane: int) -> Array[String]:
	# Alternates left/right every beat; bounces cleanly off lane walls.
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane

	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false
		elif not going_right and lane <= 0:  going_right = true

		var action: String = "right" if going_right else "left"
		actions.append(action)
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		going_right = not going_right

	return actions


func _gen_jump_chain(beat_count: int, start_lane: int) -> Array[String]:
	# Jump every N beats (gap-safe), zigzag between.
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap

	for i in range(beat_count):
		if i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right

	return actions


func _gen_slide_recover(beat_count: int, start_lane: int) -> Array[String]:
	# Slide on beat 0, then zigzag recovery for the remainder of the phrase.
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane

	for i in range(beat_count):
		if i == 0:
			actions.append("slide")  # no lane change
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			var action: String = "right" if going_right else "left"
			actions.append(action)
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right

	return actions


func _gen_rush(beat_count: int, start_lane: int) -> Array[String]:
	# Full zigzag with a jump in the middle — only when the phrase is long enough
	# and the beat interval gives room to actually land before the next gate.
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int = _min_vert_gap()
	var mid: int = beat_count >> 1
	if beat_count >= gap * 2 + 1 and mid >= gap and (beat_count - 1 - mid) >= gap:
		actions[mid] = "jump"
	return actions


func _gen_breathe(beat_count: int, start_lane: int) -> Array[String]:
	# Slow zigzag: hold the same direction for 2 beats before switching.
	# Never uses jump or slide — stays readable even at high gate density.
	# Feels like a gentle drift rather than frantic switching.
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var held: int = 0

	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; held = 0
		elif not going_right and lane <= 0:  going_right = true;  held = 0

		var action: String = "right" if going_right else "left"
		actions.append(action)
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		held += 1

		if held >= 2:
			going_right = not going_right
			held = 0

	return actions

func _gen_wall_jump(beat_count: int, start_lane: int) -> Array[String]:
	beat_count = mini(beat_count, 10)   # cap at 10 — longer phrases would over-extend the section
	# Alternating wall_left / wall_right.
	# wall_left  → player launches upward, snaps to right side (target_lane = max)
	# wall_right → player launches upward, snaps to left side  (target_lane = 0)
	#
	# If the player enters from the wrong side we prepend plain lane-move beats
	# so they are never forced to choose between hitting the last normal gate and
	# positioning for the wall jump.
	var actions: Array[String] = []
	var max_lane: int     = player.lane_xs.size() - 1
	var first_is_left: bool = start_lane * 2 <= max_lane
	# Approach lane = the side the player must reach before the first wall jump.
	var approach_lane: int  = 0 if first_is_left else max_lane

	# Setup beats: steer to the approach lane with visible lane-gate obstacles.
	var lane: int = start_lane
	while lane != approach_lane and actions.size() < beat_count:
		actions.append("left" if lane > approach_lane else "right")
		lane += (-1 if lane > approach_lane else 1)

	# Remaining beats: alternating wall_left / wall_right — emit wall_jump_count of them so all
	# jumps are SCORED (the geometry builds the same number of ledges). The host phrase must
	# have enough beats for them all; the picker prefers long phrases, and any trailing walls
	# past the phrase length are truncated by the plan builder's per-beat loop.
	for wj_i in range(wall_jump_count):
		actions.append("wall_left" if (wj_i % 2 == 0) == first_is_left else "wall_right")

	return actions


# ── 25 new pattern generators ────────────────────────────────────────────────

# Minimum beats that must separate any two vertical (jump or slide) actions.
# Based on the longer of: full slide cooldown or full jump arc, divided by
# the song's average beat interval.  Always at least 2.
func _min_vert_gap() -> int:
	var slide_total: float = player.slide_duration + player.slide_cooldown
	var jump_air:    float = (player.jump_velocity / maxf(0.1, player.gravity)) * 2.1
	var worst:       float = maxf(slide_total, jump_air)
	return maxi(2, int(ceilf(worst / maxf(0.05, _runner_avg_beat_s))))


# One zigzag lane step — advances lane and direction in the ref arrays, returns action.
func _zz_step(lane_ref: Array, going_right_ref: Array, max_lane: int) -> String:
	var lane: int         = lane_ref[0]
	var going_right: bool = going_right_ref[0]
	if going_right and lane >= max_lane: going_right = false
	elif not going_right and lane <= 0:  going_right = true
	var action: String = "right" if going_right else "left"
	lane_ref[0]        = clamp(lane + (1 if going_right else -1), 0, max_lane)
	going_right_ref[0] = not going_right
	return action


# 1. SWEEP — drifts all lanes in one direction, flips and repeats.
func _gen_sweep(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var dir: int      = 1 if lane * 2 <= max_lane else -1
	for _i in range(beat_count):
		if lane >= max_lane: dir = -1
		elif lane <= 0:      dir =  1
		actions.append("right" if dir > 0 else "left")
		lane = clamp(lane + dir, 0, max_lane)
	return actions


# 2. PENDULUM — wall-to-wall oscillation, always targeting the opposite wall.
func _gen_pendulum(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	for _i in range(beat_count):
		var action: String = "right" if going_right else "left"
		actions.append(action)
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		if lane >= max_lane: going_right = false
		elif lane <= 0:      going_right = true
	return actions


# 3. DOUBLE_TAP — two steps same direction then flip (RR→LL→RR…).
func _gen_double_tap(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var tap: int = 0
	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; tap = 0
		elif not going_right and lane <= 0:  going_right = true;  tap = 0
		actions.append("right" if going_right else "left")
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		tap += 1
		if tap >= 2:
			going_right = not going_right
			tap = 0
	return actions


# 4. STAGGER — three steps same direction then one step back (RRR→L→RRR…).
func _gen_stagger(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var count: int = 0
	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; count = 0
		elif not going_right and lane <= 0:  going_right = true;  count = 0
		if count < 3:
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			count += 1
		else:
			# single backstep
			var back: String = "left" if going_right else "right"
			actions.append(back)
			lane = clamp(lane + (-1 if going_right else 1), 0, max_lane)
			count = 0
	return actions


# 5. PULSE — jump with minimum gap, lane change between jumps.
func _gen_pulse(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		if i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 6. STUTTER — lane change then hold-jump, but only when gap allows.
func _gen_stutter(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		# Even beats: lane change; odd beats: jump if allowed, else extra lane step
		if i % 2 == 0:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
		elif i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		else:
			# Gap too small — do another lane step instead
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 7. OFFBEAT — jump on beat 0, then zigzag from beat 1 onward.
func _gen_offbeat(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	if beat_count == 0:
		return actions
	actions.append("jump")
	var rest: Array[String] = _gen_zigzag(beat_count - 1, start_lane)
	actions.append_array(rest)
	return actions


# 8. TRIPLE — three same direction then one opposite, alternating lead side.
func _gen_triple(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var step: int = 0
	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; step = 0
		elif not going_right and lane <= 0:  going_right = true;  step = 0
		if step < 3:
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			step += 1
		else:
			going_right = not going_right
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			step = 1
	return actions


# 9. BOUNCE — alternating jump and slide, spaced by the minimum safe gap.
# Fills the beats in between with lane moves so it never double-stacks verticals.
func _gen_bounce(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	var want_jump: bool = true   # alternates jump / slide each time we can place one
	for i in range(beat_count):
		if i - last_vert >= gap:
			actions.append("jump" if want_jump else "slide")
			last_vert = i
			want_jump = not want_jump
		else:
			# Fill with a lane move
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 10. SLIDE_RUSH — zigzag but slide replaces the middle beat when gap allows.
func _gen_slide_rush(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int = _min_vert_gap()
	var mid: int = beat_count >> 1
	if beat_count >= gap * 2 + 1 and mid >= gap and (beat_count - 1 - mid) >= gap:
		actions[mid] = "slide"
	return actions


# 11. SLIDE_DRIFT — breathe (2-beat hold) but fires a slide on direction switches,
# only when the gap since the last vertical action is large enough.
func _gen_slide_drift(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var held: int      = 0
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	var i: int         = 0
	for _b in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; held = 0
		elif not going_right and lane <= 0:  going_right = true;  held = 0
		if held == 0 and i - last_vert >= gap:
			actions.append("slide")
			last_vert = i
		else:
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		held += 1
		if held >= 2:
			going_right = not going_right
			held = 0
		i += 1
	return actions


# 12. SLIDE_SPAM — slides spaced by minimum safe gap; zigzag fills between.
func _gen_slide_spam(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		if i - last_vert >= gap:
			actions[i] = "slide"
			last_vert  = i
	return actions


# 13. JUMP_RECOVER — jump on beat 0, zigzag the rest (mirror of slide_recover).
func _gen_jump_recover(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	if beat_count == 0:
		return actions
	actions.append("jump")
	var rest: Array[String] = _gen_zigzag(beat_count - 1, start_lane)
	actions.append_array(rest)
	return actions


# 14. JUMP_BREATHE — breathe pattern with a jump on direction switches (gap-safe).
func _gen_jump_breathe(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var held: int      = 0
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	var i: int         = 0
	for _b in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; held = 0
		elif not going_right and lane <= 0:  going_right = true;  held = 0
		if held == 0 and i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		else:
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		held += 1
		if held >= 2:
			going_right = not going_right
			held = 0
		i += 1
	return actions


# 15. JUMP_WEAVE — lane-change on even beats, jump on odd beats when gap allows.
func _gen_jump_weave(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		var want_jump: bool = (i % 2 == 1) and (i - last_vert >= gap)
		if want_jump:
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 16. LANE_LOCK — travel across lanes with jumps/slides at key waypoints.
# Revised: actually moves the player side-to-side so inputs stay meaningful.
func _gen_lane_lock(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	var want_jump: bool = _runner_rng.randf() > 0.5

	# Pick a destination on the opposite side from start
	var dest_lane: int = max_lane - start_lane
	if dest_lane == lane:
		dest_lane = clamp(lane + 2, 0, max_lane)
	var going_to_dest: bool = true

	for i in range(beat_count):
		var ready_for_vert: bool = (i - last_vert >= gap)
		var target: int = dest_lane if going_to_dest else start_lane
		var at_target: bool = (lane == target)

		if ready_for_vert and at_target:
			# Drop a vertical at the waypoint, then reverse direction
			actions.append("jump" if want_jump else "slide")
			last_vert  = i
			want_jump  = not want_jump
			going_to_dest = not going_to_dest
		elif lane < target:
			actions.append("right")
			lane = min(lane + 1, max_lane)
		elif lane > target:
			actions.append("left")
			lane = max(lane - 1, 0)
		elif ready_for_vert:
			# At target but not ready for vert yet — shouldn't normally happen,
			# but if it does drop a vertical rather than stalling in place
			actions.append("jump" if want_jump else "slide")
			last_vert = i
			want_jump = not want_jump
			going_to_dest = not going_to_dest
		else:
			# Travelling but already there and vert not ready — step away briefly
			var step_dir: String = "right" if lane < max_lane else "left"
			actions.append(step_dir)
			lane = clamp(lane + (1 if step_dir == "right" else -1), 0, max_lane)
	return actions


# 17. FUNNEL — converge toward center in first half, zigzag out in second half.
func _gen_funnel(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var center: int   = max_lane >> 1
	var half: int     = beat_count >> 1

	# First half: step toward center each beat
	for _i in range(half):
		if lane < center:
			actions.append("right"); lane = min(lane + 1, max_lane)
		elif lane > center:
			actions.append("left"); lane = max(lane - 1, 0)
		else:
			actions.append("jump")   # already centered — mark with a jump

	# Second half: zigzag freely from center
	var going_right: bool = true
	for _i in range(beat_count - half):
		if going_right and lane >= max_lane: going_right = false
		elif not going_right and lane <= 0:  going_right = true
		actions.append("right" if going_right else "left")
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		going_right = not going_right

	return actions


# 18. CROSS — travel all the way to the opposite wall, then all the way back.
func _gen_cross(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var target: int   = max_lane if start_lane * 2 <= max_lane else 0
	var dir: int      = 1 if target > lane else -1
	for _i in range(beat_count):
		if lane == target:
			dir = -dir
			target = max_lane - target
		actions.append("right" if dir > 0 else "left")
		lane = clamp(lane + dir, 0, max_lane)
	return actions


# 19. WALL_BRUSH — move to edge, jump there once, step back, do the other side.
func _gen_wall_brush(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	# Phase: 0=move to right wall, 1=jump at wall, 2=step back, 3=move to left wall, 4=jump, 5=step back
	var phase: int = 0
	for _i in range(beat_count):
		match phase:
			0:  # move right
				actions.append("right")
				lane = min(lane + 1, max_lane)
				if lane >= max_lane: phase = 1
			1:  # jump at right wall
				actions.append("jump")
				phase = 2
			2:  # step back left
				actions.append("left")
				lane = max(lane - 1, 0)
				phase = 3
			3:  # move left
				actions.append("left")
				lane = max(lane - 1, 0)
				if lane <= 0: phase = 4
			4:  # jump at left wall
				actions.append("jump")
				phase = 5
			5:  # step back right
				actions.append("right")
				lane = min(lane + 1, max_lane)
				phase = 0
	return actions


# 20. BREATHE_THEN_RUSH — slow drift first half, fast zigzag second half.
func _gen_breathe_then_rush(beat_count: int, start_lane: int) -> Array[String]:
	var half: int = beat_count >> 1
	var slow: Array[String] = _gen_breathe(half, start_lane)
	# Figure out lane after the slow section
	var lane: int = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	for a in slow:
		match a:
			"left":  lane = max(lane - 1, 0)
			"right": lane = min(lane + 1, max_lane)
	var fast: Array[String] = _gen_zigzag(beat_count - half, lane)
	slow.append_array(fast)
	return slow


# 21. RUSH_THEN_BREATHE — fast zigzag first half, slow drift second half.
func _gen_rush_then_breathe(beat_count: int, start_lane: int) -> Array[String]:
	var half: int = beat_count >> 1
	var fast: Array[String] = _gen_zigzag(half, start_lane)
	var lane: int = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	for a in fast:
		match a:
			"left":  lane = max(lane - 1, 0)
			"right": lane = min(lane + 1, max_lane)
	var slow: Array[String] = _gen_breathe(beat_count - half, lane)
	fast.append_array(slow)
	return fast


# 22. MIRROR — zigzag right for first half, then exact reverse sequence for second half.
func _gen_mirror(beat_count: int, start_lane: int) -> Array[String]:
	var half: int = beat_count >> 1
	var first: Array[String] = _gen_zigzag(half, start_lane)
	# Reverse: flip every left↔right
	var second: Array[String] = []
	for i in range(first.size() - 1, -1, -1):
		match first[i]:
			"left":  second.append("right")
			"right": second.append("left")
			_:       second.append(first[i])
	# Fill remaining beats if beat_count is odd
	for _i in range(beat_count - half - second.size()):
		second.append("jump")
	first.append_array(second)
	return first


# 23. CASCADE_LEFT — all leftward movement with slides every 3rd beat.
func _gen_cascade_left(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int = start_lane
	for i in range(beat_count):
		if i % 3 == 2:
			actions.append("slide")
		elif lane > 0:
			actions.append("left")
			lane = max(lane - 1, 0)
		else:
			actions.append("jump")   # already at left wall — mark with jump
	return actions


# 24. CASCADE_RIGHT — same but rightward.
func _gen_cascade_right(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	for i in range(beat_count):
		if i % 3 == 2:
			actions.append("slide")
		elif lane < max_lane:
			actions.append("right")
			lane = min(lane + 1, max_lane)
		else:
			actions.append("jump")
	return actions


# 25. SPRINT_SLIDE — sprint in one direction with one surprise slide in the middle.
func _gen_sprint_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var dir: int      = 1 if lane * 2 <= max_lane else -1
	var mid: int      = beat_count >> 1
	for i in range(beat_count):
		if i == mid:
			actions.append("slide")
		else:
			if lane >= max_lane: dir = -1
			elif lane <= 0:      dir =  1
			actions.append("right" if dir > 0 else "left")
			lane = clamp(lane + dir, 0, max_lane)
	return actions


# ── 26 new pattern generators ────────────────────────────────────────────────

# 26. TRIPLE_JUMP — three evenly-spaced jumps with zigzag lanes in between.
#     Always falls back gracefully when the phrase is too short.
func _gen_triple_jump(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int = _min_vert_gap()
	# Place jumps at 1/4, 1/2 and 3/4 of the phrase if there is room
	var slots: Array[int] = [beat_count / 4.0, beat_count / 2.0, beat_count * 3.0 / 4.0]
	var last_jump: int = -gap
	for s in slots:
		if s >= last_jump + gap and s < beat_count:
			actions[s] = "jump"
			last_jump  = s
	return actions


# 27. SYNCOPATED — irregular rhythm: two quick steps, one pause-step, repeat.
#     Feels "off-beat" without ever being physically impossible.
func _gen_syncopated(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var cycle_pos: int    = 0   # 0,1 = quick, 2 = pause (same direction as last)

	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false
		elif not going_right and lane <= 0:  going_right = true

		var action: String
		if cycle_pos < 2:
			action = "right" if going_right else "left"
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			if cycle_pos == 1:
				going_right = not going_right  # flip after the quick pair
		else:
			# Pause beat — lane step in the NEW direction without flipping again
			action = "right" if going_right else "left"
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)

		actions.append(action)
		cycle_pos = (cycle_pos + 1) % 3

	return actions


# 28. RUSH_SLIDE — full-speed sweep with a slide in the centre instead of a jump.
#     Variation on rush that trains the "slide on beat" muscle memory.
func _gen_rush_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int = _min_vert_gap()
	var mid: int = beat_count >> 1
	if beat_count >= gap * 2 + 1 and mid >= gap and (beat_count - 1 - mid) >= gap:
		actions[mid] = "slide"
	return actions


# 29. WAVE_WEAVE — slow sine-wave coast: glide fully to one wall, then fully to
#     the other over the phrase.  Calm, predictable, good recovery/breather.
func _gen_wave_weave(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	# We want to reach the far wall smoothly — use full sweeps back and forth
	for _i in range(beat_count):
		if going_right and lane >= max_lane:
			going_right = false
		elif not going_right and lane <= 0:
			going_right = true
		actions.append("right" if going_right else "left")
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
	return actions


# 30. BURST_RECOVER — first half is an aggressive rush (fast zigzag + jump),
#     second half is a slow breathe.  Creates a satisfying tension-release arc.
func _gen_burst_recover(beat_count: int, start_lane: int) -> Array[String]:
	var half: int = beat_count >> 1
	# Burst half: zigzag + a jump if there is room
	var burst: Array[String] = _gen_rush(half, start_lane)
	# Track where the lane ends up after the burst half
	var lane: int = start_lane
	for a in burst:
		match a:
			"left":  lane = max(lane - 1, 0)
			"right": lane = min(lane + 1, player.lane_xs.size() - 1)
	# Recover half: gentle breathe from that lane
	var rest: int  = beat_count - half
	var recover: Array[String] = _gen_breathe(rest, lane)
	burst.append_array(recover)
	return burst


# 31. SLIDE_CHAIN — slide every gap beats with zigzag fills between. Mirror of jump_chain.
func _gen_slide_chain(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		if i - last_vert >= gap:
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 32. SLIDE_WEAVE — slide on every Nth beat (gap-spaced), lane steps between.
func _gen_slide_weave(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(2, gap)
	var last_vert: int = -cycle
	for i in range(beat_count):
		var want_vert: bool = (i % cycle == cycle - 1)
		if want_vert and i - last_vert >= gap:
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 33. END_JUMP — zigzag throughout, single jump on the very last beat (if safe).
func _gen_end_jump(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int    = _min_vert_gap()
	var target: int = beat_count - 1
	if target >= gap:
		actions[target] = "jump"
	return actions


# 34. END_SLIDE — zigzag throughout, single slide on the very last beat (if safe).
func _gen_end_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int    = _min_vert_gap()
	var target: int = beat_count - 1
	if target >= gap:
		actions[target] = "slide"
	return actions


# 35. MARCH — lane step then jump in a strict cycle; rhythmic, predictable, satisfying.
func _gen_march(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(2, gap + 1)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 36. GALLOP — 2 steps forward then 1 step back; asymmetric 3-beat micro-phrase.
func _gen_gallop(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int    = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var primary: int = 1  # start drifting right
	for i in range(beat_count):
		var phase: int = i % 3
		if phase < 2:
			if (primary > 0 and lane >= max_lane) or (primary < 0 and lane <= 0):
				primary = -primary
			actions.append("right" if primary > 0 else "left")
			lane = clamp(lane + primary, 0, max_lane)
		else:
			var back: int = -primary
			actions.append("right" if back > 0 else "left")
			lane = clamp(lane + back, 0, max_lane)
	return actions


# 37. DIAMOND — RRLL repeating group; carves a wide diamond path across lanes.
func _gen_diamond(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var seq: Array[String] = ["right", "right", "left", "left"]
	for i in range(beat_count):
		var action: String = seq[i % 4]
		if action == "right" and lane >= max_lane: action = "left"
		elif action == "left"  and lane <= 0:       action = "right"
		actions.append(action)
		lane = clamp(lane + (1 if action == "right" else -1), 0, max_lane)
	return actions


# 38. ZIPPER — tight oscillation between 2 adjacent lanes; fast and narrow.
func _gen_zipper(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var max_lane: int = player.lane_xs.size() - 1
	var lane: int     = mini(start_lane, max_lane - 1)
	var going_right: bool = start_lane == lane
	for _i in range(beat_count):
		actions.append("right" if going_right else "left")
		going_right = not going_right
	return actions


# 39. SKIP3 — jump every 3rd beat, zigzag between; clear periodic punctuation.
func _gen_skip3(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(3, gap)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 40. SKIP3_SLIDE — slide every 3rd beat, zigzag between; mirror of skip3.
func _gen_skip3_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(3, gap)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 41. ALTERNATING_VERT — strictly alternates jump / slide with lane steps between.
func _gen_alternating_vert(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	var vert_idx: int  = 0
	for i in range(beat_count):
		if i - last_vert >= gap:
			actions.append("jump" if vert_idx % 2 == 0 else "slide")
			last_vert = i
			vert_idx += 1
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 42. THREE_PHASE — phrase split into thirds: breathe / zigzag / rush arc.
func _gen_three_phase(beat_count: int, start_lane: int) -> Array[String]:
	@warning_ignore("integer_division")
	var third: int = maxi(1, beat_count / 3)
	var rest:  int = beat_count - third * 2
	var p1: Array[String] = _gen_breathe(third, start_lane)
	var lane1: int = start_lane
	for a in p1:
		match a:
			"left":  lane1 = max(lane1 - 1, 0)
			"right": lane1 = min(lane1 + 1, player.lane_xs.size() - 1)
	var p2: Array[String] = _gen_zigzag(third, lane1)
	var lane2: int = lane1
	for a in p2:
		match a:
			"left":  lane2 = max(lane2 - 1, 0)
			"right": lane2 = min(lane2 + 1, player.lane_xs.size() - 1)
	var p3: Array[String] = _gen_rush(rest, lane2)
	p1.append_array(p2)
	p1.append_array(p3)
	return p1


# 43. DOUBLE_JUMP — two jumps placed gap-apart near the middle, zigzag the rest.
func _gen_double_jump(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int  = _min_vert_gap()
	var mid: int  = beat_count >> 1
	var j1: int   = maxi(gap, mid - gap)
	var j2: int   = j1 + gap
	if j1 < beat_count:
		actions[j1] = "jump"
	if j2 < beat_count:
		actions[j2] = "jump"
	return actions


# 44. DOUBLE_SLIDE — two slides placed gap-apart near the middle, zigzag the rest.
func _gen_double_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = _gen_zigzag(beat_count, start_lane)
	var gap: int  = _min_vert_gap()
	var mid: int  = beat_count >> 1
	var s1: int   = maxi(gap, mid - gap)
	var s2: int   = s1 + gap
	if s1 < beat_count:
		actions[s1] = "slide"
	if s2 < beat_count:
		actions[s2] = "slide"
	return actions


# 45. LADDER_RIGHT — drift steadily right; jump when approaching right wall, wrap left.
func _gen_ladder_right(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var gap: int      = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		if lane >= max_lane - 1 and i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		elif lane >= max_lane:
			actions.append("left")
			lane = max(lane - 1, 0)
		else:
			actions.append("right")
			lane = min(lane + 1, max_lane)
	return actions


# 46. LADDER_LEFT — drift steadily left; jump when approaching left wall, wrap right.
func _gen_ladder_left(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var gap: int      = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		if lane <= 1 and i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
		elif lane <= 0:
			actions.append("right")
			lane = min(lane + 1, max_lane)
		else:
			actions.append("left")
			lane = max(lane - 1, 0)
	return actions


# 47. TRIPLE_SLIDE — 3 lane steps then a slide; clear 4-beat micro-phrase.
func _gen_triple_slide(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(gap + 1, 4)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 48. WIDE_ZIGZAG — 3 beats per direction before reversing; lazier sweep than breathe.
func _gen_wide_zigzag(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var held: int = 0
	for _i in range(beat_count):
		if going_right and lane >= max_lane: going_right = false; held = 0
		elif not going_right and lane <= 0:  going_right = true;  held = 0
		actions.append("right" if going_right else "left")
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
		held += 1
		if held >= 3:
			going_right = not going_right
			held = 0
	return actions


# 49. PINBALL — far-right → center → far-left → center → repeat; full-lane pinball.
func _gen_pinball(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int     = start_lane
	var max_lane: int = player.lane_xs.size() - 1
	var center: int   = max_lane / 2.0
	var targets: Array[int] = [max_lane, center, 0, center]
	var tidx: int = 0
	for _i in range(beat_count):
		var tgt: int = targets[tidx % 4]
		if lane == tgt:
			tidx += 1
			tgt = targets[tidx % 4]
		var action: String = "right" if tgt > lane else "left"
		actions.append(action)
		lane = clamp(lane + (1 if action == "right" else -1), 0, max_lane)
	return actions


# 50. SHIMMY — quick zigzag with a slide every 4th beat; groovy with periodic ducks.
func _gen_shimmy(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(gap + 1, 4)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if i > 0 and (i % cycle == 0) and (i - last_vert >= gap):
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 51. SPREAD — sweep outward to far wall, then converge back toward center.
func _gen_spread(beat_count: int, start_lane: int) -> Array[String]:
	var half: int     = beat_count >> 1
	var rest: int     = beat_count - half
	var max_lane: int = player.lane_xs.size() - 1
	var center: int   = max_lane / 2.0
	# Outward: sweep away from center
	var out: Array[String] = []
	var lane: int = start_lane
	var going_right: bool = lane <= center
	for _i in range(half):
		if going_right and lane >= max_lane: going_right = false
		elif not going_right and lane <= 0:  going_right = true
		out.append("right" if going_right else "left")
		lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
	# Inward: head toward center
	var inn: Array[String] = []
	for _i in range(rest):
		var action: String = "right" if lane < center else "left"
		if lane == center:
			action = "right" if going_right else "left"
		inn.append(action)
		lane = clamp(lane + (1 if action == "right" else -1), 0, max_lane)
	out.append_array(inn)
	return out


# 52. CENTER_SPRINT — race to center, jump there, then zigzag outward.
func _gen_center_sprint(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var center: int    = max_lane / 2.0
	var gap: int       = _min_vert_gap()
	var jumped: bool   = false
	var last_vert: int = -gap
	var going_right: bool = lane * 2 <= max_lane
	for i in range(beat_count):
		if not jumped and lane == center and i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
			jumped = true
		elif not jumped:
			var action: String = "right" if lane < center else "left"
			actions.append(action)
			lane = clamp(lane + (1 if action == "right" else -1), 0, max_lane)
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 53. JUMP_GALLOP — 2 lane steps + jump per cycle; gallop momentum with jump payout.
func _gen_jump_gallop(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(gap + 1, 3)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("jump")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


# 54. WAVE_JUMP — wall-to-wall sweep; jump placed at each wall touch.
func _gen_wave_jump(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var last_vert: int = -gap
	for i in range(beat_count):
		var at_wall: bool = (going_right and lane >= max_lane) or (not going_right and lane <= 0)
		if at_wall and i - last_vert >= gap:
			actions.append("jump")
			last_vert = i
			going_right = not going_right
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
	return actions


# 55. SLIDE_GALLOP — 2 lane steps + slide per cycle; gallop momentum with duck payout.
func _gen_slide_gallop(beat_count: int, start_lane: int) -> Array[String]:
	var actions: Array[String] = []
	var lane: int      = start_lane
	var max_lane: int  = player.lane_xs.size() - 1
	var going_right: bool = lane * 2 <= max_lane
	var gap: int       = _min_vert_gap()
	var cycle: int     = maxi(gap + 1, 3)
	var last_vert: int = -cycle
	for i in range(beat_count):
		if (i % cycle == cycle - 1) and (i - last_vert >= gap):
			actions.append("slide")
			last_vert = i
		else:
			if going_right and lane >= max_lane: going_right = false
			elif not going_right and lane <= 0:  going_right = true
			actions.append("right" if going_right else "left")
			lane = clamp(lane + (1 if going_right else -1), 0, max_lane)
			going_right = not going_right
	return actions


func _build_all_gate_visuals() -> void:
	for c in gates_root.get_children():
		c.queue_free()

	gate_nodes.clear()
	gate_judged.clear()
	gate_success.clear()
	gate_world_zs.clear()
	gate_culled.clear()
	gate_actions.clear()
	gate_is_electric.clear()
	_gate_animated.clear()
	_gate_spawn_done.clear()
	_gate_revealed.clear()
	_gate_cycle_mats.clear()

	_judge_index = 0
	_vis_start_idx = 0
	_world_index = 0
	_gameplay_pulse_index = 0
	_song_finish_pending = false

	_gate_vis_built.clear()

	for i in range(runner_plan.size()):
		var entry: Dictionary = runner_plan[i]
		var gate: Node3D = _build_gate_shell(entry, i)
		gates_root.add_child(gate)
		gate_nodes.append(gate)
		gate_judged.append(false)
		gate_success.append(false)
		gate_world_zs.append(gate.global_position.z)
		_gate_animated.append(false)
		_gate_spawn_done.append(false)
		_gate_revealed.append(false)
		_gate_cycle_mats.append([] as Array[Material])
		_gate_vis_built.append(false)
		gate_actions.append(String(entry.get("action", "")))
		# A smash gate sits on the zone's first instant, but it is the door INTO
		# the zone, not part of it: never dressed or preview-capped as electric.
		gate_is_electric.append(_is_electric_at(float(entry.get("t", 0.0)))
			and String(entry.get("action", "")) != "smash")

	# Only the opening stretch is fleshed out now; the rest arrives as the
	# player does - see _build_gate_body.
	for i in range(gate_nodes.size()):
		if gate_world_zs[i] > GATE_PREPARE_AHEAD_M:
			break
		_build_gate_body(i)

	# One of every KIND as well, wherever it sits in the song. The countdown
	# shows the built gates for a few frames so the driver compiles their
	# shaders before the music starts (_warmup_shader_precompile); if the first
	# slide gate in the track is two minutes in, that warmup would miss it and
	# the hitch would land mid-song instead.
	var kinds_seen: Dictionary = {}
	for i in range(gate_nodes.size()):
		var kind: String = "%s|%s" % [gate_actions[i], str(gate_is_electric[i])]
		if kinds_seen.has(kind):
			continue
		kinds_seen[kind] = true
		_build_gate_body(i)

	# Wall-jump geometry is spawned path-aware by _spawn_wj_geometry_on_path(),
	# after _build_track_path() — not from here.

## A gate with nothing in it yet: where it stands, what judges it, and an empty
## VisRoot for the geometry to arrive in later. A few nodes, and cheap.
func _build_gate_shell(entry: Dictionary, gate_index: int) -> Node3D:
	var root: Node3D = Node3D.new()
	var t_s: float     = float(entry.get("t", 0.0))
	var action: String = String(entry.get("action", "jump"))
	var post_lane: int = int(entry.get("post_lane", 1))

	root.position.z = t_s * player.forward_speed
	root.visible = false   # hidden until _update_gate_visibility brings it into range

	# All meshes go inside VisRoot so the spawn animation can scale them
	# independently of the judge Area3D (which stays on root).
	var vis_root := Node3D.new()
	vis_root.name = "VisRoot"
	# Electric zones: start paused so arc tweens don't run on every off-screen gate.
	# _update_gate_visibility flips this to INHERIT when the gate enters range.
	if _is_electric_at(t_s):
		vis_root.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(vis_root)

	_add_gate_judge_area(root, gate_index, action, post_lane)
	return root


## Fills a gate in, the first time anything needs to see it.
##
## This is the expensive half: about three quarters of a millisecond and sixty
## nodes per gate, four hundred gates to a song. Building them all during the
## loading screen spent a third of it standing up scenery the player would not
## reach for another two minutes. The loading screen now builds the opening
## stretch, and _update_gate_visibility calls this as the track comes on, well
## ahead of where each gate is actually wanted.
func _build_gate_body(gate_index: int) -> void:
	if gate_index < 0 or gate_index >= gate_nodes.size() or _gate_vis_built[gate_index]:
		return
	var gate: Node3D = gate_nodes[gate_index]
	if gate == null:
		return
	var vis_root: Node3D = gate.get_node_or_null("VisRoot") as Node3D
	if vis_root == null:
		return

	var entry: Dictionary = runner_plan[gate_index]
	var t_s: float     = float(entry.get("t", 0.0))
	var action: String = String(entry.get("action", "jump"))
	var post_lane: int = int(entry.get("post_lane", 1))
	var tint: Color = _action_color(action)
	var tw: float   = _track_full_width()

	# Authored Blender gate pieces take priority; the built look is the fallback.
	if action == "smash":
		if _smash != null:
			_smash.build_visual(vis_root, gate_index, tw, lane_blocker_height * 1.15,
				_pieces, player.lane_xs, lane_blocker_width, gate_depth)
	elif not _spawn_authored_gate(vis_root, action, post_lane, tw):
		_looks.build(vis_root, action, post_lane, tint, _is_electric_at(t_s), gate_index)

	_gate_cycle_mats[gate_index] = _collect_cycle_mats(gate)
	# Reduced flashing: the gates' neon burns lower. They are the biggest,
	# brightest things on screen and sweep past the camera on every beat, so a
	# softer glow is what takes the beat-to-beat swing out of the frame. Their
	# colours are untouched — they still read by type.
	if GameConfig.reduced_flashing and action != "smash":
		for m: Material in _gate_cycle_mats[gate_index]:
			if m != null:
				NeonMat.set_energy(m, NeonMat.get_energy(m) * _REDUCED_GATE_GLOW)
	_gate_vis_built[gate_index] = true


## Build a gate's visuals from authored Blender pieces when they exist.
## Returns true when authored pieces fully replaced the procedural visuals.
## jump → "hurdle" · slide → "slide" · lane gates → "blocker" (+ optional
## "arch" on the safe lane) · wall gates → "wj_plate".
func _spawn_authored_gate(vis_root: Node3D, action: String, safe_lane: int,
		tw: float) -> bool:
	if _piece_lib == null:
		return false
	match action:
		"jump":
			var e: Dictionary = _piece_lib.first_of("hurdle")
			if e.is_empty():
				return false
			_add_authored_piece(vis_root, e, Vector3.ZERO)
			return true
		"slide":
			var e: Dictionary = _piece_lib.first_of("slide")
			if e.is_empty():
				return false
			_add_authored_piece(vis_root, e, Vector3.ZERO)
			return true
		"left", "right":
			# Pick the variant matching the gate direction ("left" = pink gates,
			# "right" = blue in the procedural look); generic blockers cover both.
			var blocker: Dictionary = _piece_lib.variant_of("blocker", action)
			if blocker.is_empty():
				return false
			for ln in range(player.lane_xs.size()):
				if ln != safe_lane:
					_add_authored_piece(vis_root, blocker,
						Vector3(player.lane_xs[ln], 0.0, 0.0))
			var arch: Dictionary = _piece_lib.first_of("arch")
			if not arch.is_empty():
				_add_authored_piece(vis_root, arch,
					Vector3(player.lane_xs[safe_lane], 0.0, 0.0))
			# Safe-lane floor cues — authored strip/marks join the blocker
			# (both helpers fall back to nothing extra only if unauthored,
			# keeping fully-authored gates free of procedural boxes).
			if _piece_lib.has_type("strip"):
				vis_root.add_child(_pieces.safe_strip(player.lane_xs[safe_lane],
					_action_color(action)))
			if _piece_lib.has_type("marks"):
				_pieces.approach_marks(vis_root, player.lane_xs[safe_lane],
					lane_blocker_width * 0.80, _action_color(action))
			return true
		"wall_left", "wall_right":
			var plate: Dictionary = _piece_lib.first_of("wj_plate")
			if plate.is_empty():
				return false
			var wall_sign: float = -1.0 if action == "wall_left" else 1.0
			var inst: Node3D = _add_authored_piece(vis_root, plate,
				Vector3(wall_sign * tw * 0.5, lane_blocker_height * 0.78, 0.0))
			if wall_sign > 0.0:
				inst.rotation_degrees.y += 180.0   # face inward from the right wall
			return true
	return false


## Instance an authored piece under `parent` at a local offset. The 180° yaw
## maps the piece's Blender forward (−Z after import) onto the gate/track +Z.
func _add_authored_piece(parent: Node3D, entry: Dictionary, pos: Vector3) -> Node3D:
	var inst: Node3D = _piece_lib.instance(entry)
	inst.position = pos
	inst.rotation_degrees.y = 180.0
	parent.add_child(inst)
	return inst


## Collect the emissive StandardMaterial3D surfaces under `node` (an instanced authored
## piece) so they can be beat-pulsed. Materials are made unique (one copy per distinct source
## material, shared across instances) so the pulse is isolated and the per-frame list stays
## small. Non-emissive surfaces and ShaderMaterials are left alone.
func _register_track_emissives(node: Node) -> void:
	if node == null:
		return
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var src := mi.get_active_material(s) as StandardMaterial3D
				if src == null or not src.emission_enabled:
					continue
				var key: int = src.get_instance_id()
				var uniq: StandardMaterial3D
				if _track_mat_seen.has(key):
					uniq = _track_mat_seen[key]
				else:
					uniq = src.duplicate()
					_track_mat_seen[key] = uniq
					_world_track_mats.append(uniq)
					_world_track_base_e.append(maxf(0.05, uniq.emission_energy_multiplier))
				mi.set_surface_override_material(s, uniq)
		for c in n.get_children():
			stack.append(c)


## Like _register_track_emissives, but the unique material duplicates go into a
## caller-chosen pulse list (_world_pad_mats, _world_rail_mats, …)
## so authored deco pieces pulse with the same beat driver as their procedural
## counterparts. Only emission ENERGY is driven — colours stay yours.
func _register_piece_emissives(node: Node, into: Array) -> void:
	if node == null:
		return
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var src := mi.get_active_material(s) as StandardMaterial3D
				if src == null or not src.emission_enabled:
					continue
				var key: int = src.get_instance_id()
				var uniq: StandardMaterial3D
				if _piece_mat_seen.has(key):
					uniq = _piece_mat_seen[key]
				else:
					uniq = src.duplicate()
					_piece_mat_seen[key] = uniq
				mi.set_surface_override_material(s, uniq)
				if not into.has(uniq):
					into.append(uniq)
		for c in n.get_children():
			stack.append(c)


## Union AABB (in `root`-local space) of every MeshInstance3D under `root`. If `name_has`
## is non-empty, only meshes whose node name contains it (case-insensitive) are merged.
## Used to MEASURE an authored kit so the generated jumps are fit to its real geometry
## instead of trusting metadata. Returns a zero-size AABB when nothing matches.
func _piece_local_aabb(root: Node3D, name_has: String = "") -> AABB:
	var acc: AABB = AABB()
	var has: bool = false
	var stack: Array = []
	for c in root.get_children():
		var cxf: Transform3D = (c as Node3D).transform if c is Node3D else Transform3D.IDENTITY
		stack.append({"node": c, "xf": cxf})
	while not stack.is_empty():
		var it: Dictionary = stack.pop_back()
		var node: Node = it["node"]
		var xf: Transform3D = it["xf"]
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			if name_has == "" or String(node.name).to_lower().contains(name_has):
				var a: AABB = xf * (node as MeshInstance3D).mesh.get_aabb()
				if not has:
					acc = a
					has = true
				else:
					acc = acc.merge(a)
		for cc in node.get_children():
			var ccxf: Transform3D = xf * ((cc as Node3D).transform if cc is Node3D else Transform3D.IDENTITY)
			stack.append({"node": cc, "xf": ccxf})
	return acc if has else AABB()


# Returns the full visual width of the track (outer edge to outer edge).
func _track_full_width() -> float:
	if player.lane_xs.size() < 2:
		return lane_blocker_width
	return (player.lane_xs[player.lane_xs.size() - 1] - player.lane_xs[0]) + lane_blocker_width


## Returns the tint colour for each gate action type.
func _action_color(action: String) -> Color:
	match action:
		# Left/right/jump/slide gates all take their color straight from
		# Options — that's their actual purpose: per-type identity color,
		# always in effect, independent of the ambient Color Cycle toggle
		# below (which can further override them when it's in random mode).
		"left":       return GameConfig.level_color_a
		"right":      return GameConfig.level_color_b
		"jump":       return GameConfig.level_color_jump
		"slide":      return GameConfig.level_color_slide
		"wall_left":  return Color(1.00, 0.55, 0.10, 1.0)  # orange
		"wall_right": return Color(1.00, 0.55, 0.10, 1.0)  # orange
	return Color(0.85, 0.85, 0.85, 1.0)
# ── Electric environment ──────────────────────────────────────────────────────
# High-voltage transmission pylons with glowing insulator tips replace city
# buildings.  Tip glows pulse gently on beat; obstacle arcs pulse hard.
func _spawn_electric_environment() -> void:
	_spawn_elec_conduits()
	var end_z: float = _song_end_z()
	var tw:    float = _track_full_width()

	_menace = ElecMenace.new()
	add_child(_menace)
	_menace.setup(_path_world_pos, _path_forward_at, _z_is_electric,
		_elec_conduit_lat if _elec_conduit_lat > 0.0 else tw * 0.5 + 0.22)
	_menace.setup_rings(GameConfig.halo_size)
	# A pair of warning boards at every zone entrance. Placed so the runner
	# reaches them about when the blackout front does: seen from a distance
	# while the lamps are still on, passed as they go out.
	if player != null and player.forward_speed > 0.0:
		for zone: Dictionary in _electric_zones:
			var spd: float = (float(zone.get("start_t", 0.0)) - _ELEC_PREROLL_S * 0.6) \
				* player.forward_speed
			if spd > 5.0:
				_menace.build_signs(spd, tw * 0.5 + 1.9, _path_y_rot_at(spd))
	const PYLON_SPACING: float = 55.0
	var pylon_count: int = maxi(4, int(end_z / PYLON_SPACING))

	var body_col: Color = Color(0.10, 0.12, 0.16, 1.0)

	var arc_palette: Array[Color] = [
		Color(0.20, 0.80, 1.00),  # electric blue
		Color(0.85, 0.25, 1.00),  # violet
		Color(0.25, 1.00, 0.60),  # neon green
		Color(1.00, 0.85, 0.10),  # electric yellow
	]

	var pylon_dist: float = tw * 0.5 + 14.0   # lateral distance to pole centre
	var pylon_h:    float = 22.0
	var arm_reach:  float = 10.0               # inward arm length

	# ── Shared pylon meshes (built once, instanced across all pylons) ──────────
	if _pylon_pole_mesh == null:
		_pylon_pole_mesh       = BoxMesh.new()
		_pylon_pole_mesh.size  = Vector3(0.50, pylon_h, 0.50)
	if _pylon_brace_mesh == null:
		_pylon_brace_mesh      = BoxMesh.new()
		_pylon_brace_mesh.size = Vector3(0.18, pylon_h * 0.62, 0.18)
	if _pylon_beam_mesh == null:
		_pylon_beam_mesh       = BoxMesh.new()
		_pylon_beam_mesh.size  = Vector3(arm_reach, 0.32, 0.32)
	if _pylon_glow_mesh == null:
		_pylon_glow_mesh        = SphereMesh.new()
		_pylon_glow_mesh.radius = 0.30
		_pylon_glow_mesh.height = 0.60
	# Shared materials — same colour on every pylon, so all poles/braces/beams
	# with the same material share a draw call via GPU instancing.
	if _pylon_pole_mat == null:
		_pylon_pole_mat              = StandardMaterial3D.new()
		_pylon_pole_mat.albedo_color = body_col
		_pylon_pole_mat.metallic     = 0.75
		_pylon_pole_mat.roughness    = 0.35
	if _pylon_brace_mat == null:
		_pylon_brace_mat              = StandardMaterial3D.new()
		_pylon_brace_mat.albedo_color = body_col.lightened(0.10)
		_pylon_brace_mat.metallic     = 0.70
		_pylon_brace_mat.roughness    = 0.40
	if _pylon_beam_mat == null:
		_pylon_beam_mat              = StandardMaterial3D.new()
		_pylon_beam_mat.albedo_color = body_col.lightened(0.08)
		_pylon_beam_mat.metallic     = 0.75
		_pylon_beam_mat.roughness    = 0.30

	# Authored Blender pylon ("pylon") — instanced per side, mirrored so the
	# crossbeam arm always reaches toward the track. A child named "Tip" gets
	# the zone's arc colour + beat pulse, exactly like the procedural tips.
	var pylon_entry: Dictionary = (_piece_lib.first_of("pylon") if _piece_lib != null else {})

	for i in range(pylon_count):
		var bz: float = PYLON_SPACING * 0.5 + float(i) * PYLON_SPACING
		if not _z_is_electric(bz):
			continue
		var arc_col: Color = arc_palette[i % arc_palette.size()]

		if not pylon_entry.is_empty():
			var p_reach: float = float(pylon_entry.params.get("reach", arm_reach))
			var p_h:     float = float(pylon_entry.params.get("height", pylon_h))
			for side in [-1, 1]:
				var p_anchor := Node3D.new()
				p_anchor.position           = _path_world_pos(bz, float(side) * pylon_dist, 0.0)
				p_anchor.rotation_degrees.y = _path_y_rot_at(bz)
				# Authored arm points +X (Blender) which lands world −X after the
				# import yaw — mirror the LEFT side so both arms reach inward.
				p_anchor.scale.x = -1.0 if side < 0 else 1.0
				world_fx_root.add_child(p_anchor)
				var p_inst: Node3D = _piece_lib.instance(pylon_entry)
				p_inst.rotation_degrees.y = 180.0
				p_anchor.add_child(p_inst)

				_menace.add_pylon_tip(bz, side,
					_path_world_pos(bz, float(side) * (pylon_dist - p_reach), p_h))
				# Colour + pulse the "Tip" glow like the procedural insulators.
				var tip_mat := StandardMaterial3D.new()
				tip_mat.albedo_color               = arc_col.lightened(0.20)
				tip_mat.emission_enabled           = true
				tip_mat.emission                   = arc_col
				tip_mat.emission_energy_multiplier = 1.2
				var p_stack: Array = [p_inst]
				while not p_stack.is_empty():
					var pn: Node = p_stack.pop_back()
					if pn is MeshInstance3D and String(pn.name).to_lower().contains("tip"):
						(pn as MeshInstance3D).material_override = tip_mat
						_elec_env_mats.append(tip_mat)
					for pc in pn.get_children():
						p_stack.append(pc)

				if i % 3 == 0:
					var p_alight := OmniLight3D.new()
					p_alight.light_color  = arc_col
					p_alight.light_energy = 0.8
					p_alight.omni_range   = 9.0
					p_alight.position     = _path_world_pos(bz,
						float(side) * (pylon_dist - p_reach), p_h - 1.5)
					# Range 9 m, and fog hides the pylon long before this matters.
					p_alight.distance_fade_enabled = true
					p_alight.distance_fade_begin   = 140.0
					p_alight.distance_fade_length  = 40.0
					world_fx_root.add_child(p_alight)
					_elec_pylon_lights.append(p_alight)
					_elec_pylon_pds.append(bz)
			continue

		for side in [-1, 1]:
			var blat: float = float(side) * pylon_dist

			# ── Main vertical pole (shared mesh + shared material) ──────────
			var pole := MeshInstance3D.new()
			pole.mesh              = _pylon_pole_mesh
			pole.material_override = _pylon_pole_mat
			pole.position = _path_world_pos(bz, blat, pylon_h * 0.5)
			pole.rotation_degrees.y = _path_y_rot_at(bz)
			world_fx_root.add_child(pole)

			# ── X-brace diagonals (shared mesh + shared material) ───────────
			for bsign: float in [-1.0, 1.0]:
				var brace := MeshInstance3D.new()
				brace.mesh              = _pylon_brace_mesh
				brace.material_override = _pylon_brace_mat
				brace.position = _path_world_pos(bz, blat, pylon_h * 0.5)
				brace.rotation_degrees.y = _path_y_rot_at(bz)
				brace.rotation_degrees.z = bsign * 22.0
				world_fx_root.add_child(brace)

			# ── Crossbeam arm (shared mesh + shared material) ────────────────
			var arm_lat: float = blat - float(side) * arm_reach * 0.5
			var cross := MeshInstance3D.new()
			cross.mesh              = _pylon_beam_mesh
			cross.material_override = _pylon_beam_mat
			cross.position = _path_world_pos(bz, arm_lat, pylon_h)
			cross.rotation_degrees.y = _path_y_rot_at(bz)
			world_fx_root.add_child(cross)

			# ── Insulator glow (shared sphere mesh, unique emission material) ─
			var tip_lat: float = blat - float(side) * arm_reach
			var arc_mat := StandardMaterial3D.new()
			arc_mat.albedo_color               = arc_col.lightened(0.20)
			arc_mat.emission_enabled           = true
			arc_mat.emission                   = arc_col
			arc_mat.emission_energy_multiplier = 1.2
			_elec_env_mats.append(arc_mat)

			var glow := MeshInstance3D.new()
			glow.mesh              = _pylon_glow_mesh
			glow.material_override = arc_mat
			glow.position = _path_world_pos(bz, tip_lat, pylon_h)
			world_fx_root.add_child(glow)
			_menace.add_pylon_tip(bz, side, glow.position)

			# ── Ambient light — only every 3rd pylon to keep light count down ─
			if i % 3 == 0:
				var alight := OmniLight3D.new()
				alight.light_color  = arc_col
				alight.light_energy = 0.8
				alight.omni_range   = 9.0
				alight.position     = _path_world_pos(bz, tip_lat, pylon_h - 1.5)
				# Range 9 m, and fog hides the pylon long before this matters.
				alight.distance_fade_enabled = true
				alight.distance_fade_begin   = 140.0
				alight.distance_fade_length  = 40.0
				world_fx_root.add_child(alight)
				_elec_pylon_lights.append(alight)
				_elec_pylon_pds.append(bz)


# ── Electric pulse decay ──────────────────────────────────────────────────────
# Mirrors _update_city_pulse; drives obstacle arcs hard and env tips subtly.
## The blackout itself: how dark it is around the player, which overhead lights
## are switched off, and how much ambient the world still has. Separate from
## _update_electric_pulse because that one returns early when there is no beat
## left to decay, and the dark has to hold between beats — that is the point.
func _update_electric_dark(delta: float, t_s: float) -> void:
	var pd: float = _player_path_dist
	# Armed before the zone, not at it. _is_electric_at() is the real boundary
	# and stays that way for scoring; this is the lighting cue, and it has to
	# run ahead of the thing it is cueing.
	var in_zone: bool = _elec_blackout_at(t_s)

	# ── The blackout arrives as a front, not as a dimmer ─────────────────────
	# It starts a couple of hundred metres up the track and runs back at the
	# player faster than he is going, so the lamps go out in sequence ahead of
	# him and the dark closes the last of the distance itself. A global fade
	# reads as a setting being changed; this reads as something happening.
	if not in_zone:
		_elec_wave_pd = INF
	elif is_inf(_elec_wave_pd):
		_elec_wave_pd = pd + _ELEC_WAVE_LEAD_M
	else:
		_elec_wave_pd = maxf(pd, _elec_wave_pd - _ELEC_WAVE_SPEED * delta)

	# A miss arcs hard enough to bring the lights back for a moment — see
	# _on_gate_scored. The dark returns the instant it passes.
	_elec_blind_t = maxf(0.0, _elec_blind_t - delta)

	# The world around him goes dark ON the zone, not before it: the dim starts
	# just early enough to land fully at the zone's own start time. It used to
	# key off the front reaching him, which happened a second or more before the
	# zone — so the dark, the lightning halos and the storm all arrived while he
	# was still running city gates. The front still runs ahead of him, but it
	# only takes out lamps that stand inside the zone (_z_blackout).
	var want: float = 0.0
	if _elec_dim_at(t_s) and _elec_blind_t <= 0.0:
		want = 1.0
	_elec_dark = move_toward(_elec_dark, want, delta * _ELEC_DARK_RATE)

	if _world_env != null:
		var amb0: float = _sky_clock.ambient_energy if _sky_clock != null else 0.18
		_world_env.ambient_light_energy = lerpf(amb0, _ELEC_AMBIENT_ENV, _elec_dark)
		# The sky and the fog are most of what is left once the lamps are out.
		# A sweep of the zone with each group of the level hidden in turn put
		# the frame at 140/255 average with everything visible, and hiding
		# every object in it still left the background glowing — because the
		# background is not an object. These two are.
		_world_env.background_energy_multiplier = lerpf(1.0, _ELEC_SKY_GLOW, _elec_dark)
		_world_env.fog_light_energy = lerpf(1.0, _ELEC_SKY_GLOW, _elec_dark)

	# The side lasers are house lighting, and the house is dark. They fade out
	# with the blackout and then switch off outright — set_intensity only
	# reaches the beams, and hiding the rig takes the lens flares with it.
	if _laser_rig != null:
		var lit: float = 1.0 - _elec_dark
		_laser_rig.set_intensity(lit * _flair_laser_k)
		_laser_rig.visible = lit > 0.02

	# The two things that are not the world: his coat, and the readouts.
	if player != null and player.has_method("set_static_charge"):
		player.set_static_charge(_elec_dark)
	if _hud != null and _hud.has_method("set_interference"):
		_hud.set_interference(_elec_dark)

	# A lamp is out when it is inside a zone AND the front has passed it. The
	# front moves toward the player, so the far lamps die first and the wave
	# comes at him down the track.
	var lo: float = pd - _DECO_WINDOW_BEHIND_M
	var hi: float = pd + _deco_window_ahead_m
	while _ambient_cursor < _ambient_pds.size() and _ambient_pds[_ambient_cursor] < lo:
		_ambient_cursor += 1
	if _ambient_tripped.size() != _ambient_lights.size():
		_ambient_tripped.resize(_ambient_lights.size())
		_ambient_tripped.fill(0)
	# Only while the front is still running in. Once it has reached him, lamps
	# coming into the window are already dead and should not each trip again.
	var front_running: bool = is_finite(_elec_wave_pd) and _elec_wave_pd > pd + 1.0
	var flash: float = GameConfig.flash_scale()
	for i in range(_ambient_cursor, _ambient_lights.size()):
		if i >= _ambient_pds.size() or _ambient_pds[i] > hi:
			break
		var lpd: float = _ambient_pds[i]
		var in_dark: bool = _z_blackout(lpd)
		var passed: bool = in_dark and lpd >= _elec_wave_pd
		# The breaker trips once, when the front reaches the lamp.
		if passed and _ambient_tripped[i] == 0:
			_ambient_tripped[i] = 1
			if front_running and _menace != null:
				_menace.breaker(lpd - pd)
		elif not passed and not in_zone:
			_ambient_tripped[i] = 0
		var lamp_out: bool = _elec_blind_t <= 0.0 and passed
		var e: float = _ELEC_AMBIENT_FLOOR if lamp_out else 1.0
		# Brownout: the lamps just ahead of the front stutter and sag before it
		# reaches them, so the power visibly fails instead of switching off.
		if not lamp_out and in_dark and front_running and _elec_blind_t <= 0.0:
			var k: float = clampf(1.0 - (_elec_wave_pd - lpd) / _ELEC_BROWN_M, 0.0, 1.0)
			if k > 0.0:
				var step: float = floorf(t_s * 17.0) + float(i) * 7.31
				var n: float = fposmod(sin(step * 12.9898) * 43758.5453, 1.0)
				var sag: float = 0.12 if n < 0.32 else lerpf(0.45, 1.0, n)
				e *= lerpf(1.0, sag, k * k * flash)
		# A smash wall's shockwave: lamps the front has just passed stutter,
		# one after another down the track — even dead ones spit light.
		if _smash_shock.y >= 0.0 and lpd >= _smash_shock.x and lpd <= _smash_shock.y \
				and _smash_shock.y - lpd < 24.0:
			var sk: float = 1.0 - (_smash_shock.y - lpd) / 24.0
			var sn: float = fposmod(sin((floorf(t_s * 24.0) + float(i) * 3.7) * 12.9898) * 43758.5453, 1.0)
			e = lerpf(e, 0.05 if sn < 0.45 else lerpf(0.9, 1.7, sn), sk * flash)
		_ambient_lights[i].light_energy = 2.2 * e


## A live rail down both sides of every electric zone, so the gates in there
## read as points on one circuit rather than as a row of unrelated obstacles.
## The stripe scroll in the panel shader does the work: current visibly runs
## along it, in the direction of travel, between one gate and the next.
##
## One MultiMesh for every segment in the song — a few hundred short boxes
## following the path, so corners bend with it — and one shared material, which
## means one draw call and one place to drive the whole circuit from.
##
## Deliberately NOT dimmed by the blackout. Everything else in a zone goes dark
## because nothing is powering it; this is the thing that IS powered. It shows
## the shape of the track without showing which lane is safe, which is the line
## the floor cues crossed.
func _spawn_elec_conduits() -> void:
	if _electric_zones.is_empty() or player == null or player.forward_speed <= 0.0:
		return
	const STEP_M: float = 4.0
	const SEG_LEN: float = 3.2
	var tw: float = _track_full_width()
	var lateral: float = tw * 0.5 + 0.22
	_elec_conduit_lat = lateral
	var speed: float = player.forward_speed
	var end_pd: float = _song_end_z()

	var tf: Array[Transform3D] = []
	for zone: Dictionary in _electric_zones:
		var a: float = maxf(0.0, float(zone.get("start_t", 0.0)) * speed)
		var b: float = minf(end_pd, float(zone.get("end_t", 0.0)) * speed)
		var pd: float = a
		while pd < b:
			var fwd: Vector3 = _path_forward_at(pd)
			var yrot: float = atan2(fwd.x, fwd.z)
			for side in [-1.0, 1.0]:
				var basis := Basis(Vector3.UP, yrot)
				tf.append(Transform3D(basis, _path_world_pos(pd, side * lateral, 0.55)))
			pd += STEP_M
	if tf.is_empty():
		return

	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.10, 0.16, SEG_LEN)
	var mat: ShaderMaterial = NeonMat.panel(Color(0.45, 0.85, 1.00), 2.6)
	mat.set_shader_parameter("detail", 2.0)        # stripes on: current flowing
	mat.set_shader_parameter("stripe_amount", 0.75)
	mat.set_shader_parameter("stripe_speed", 2.6)
	mat.set_shader_parameter("scan_speed", 0.9)
	_elec_conduit_mat = mat

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = tf.size()
	for i in tf.size():
		mm.set_instance_transform(i, tf[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "ElecConduit"
	mmi.multimesh = mm
	mmi.material_override = mat
	world_fx_root.add_child(mmi)


func _update_electric_pulse(delta: float, t_s: float) -> void:
	# Ambient danger flicker — small random spikes between beats in electric zones
	_elec_flicker_t = maxf(0.0, _elec_flicker_t - delta)
	if _elec_pulse_t < 0.05 and _elec_flicker_t <= 0.0 and _is_electric_at(t_s):
		_elec_flicker_t = randf_range(0.15, 0.55)
		_elec_pulse_t   = randf_range(0.06, 0.20)

	# In the dark this has to keep running between beats: the gates are the only
	# light source left, and a flicker that only updates while a beat is still
	# decaying is a light that freezes solid for most of the zone.
	if _elec_pulse_t <= 0.0 and _elec_dark <= 0.001:
		return
	var beat_s: float = max(0.18, _runner_avg_beat_s)
	_elec_pulse_t = maxf(0.0, _elec_pulse_t - delta / (beat_s * 0.55))

	var vit: float = _world_vitality

	# Arc materials are driven by their own crackle tweens — no override here.

	# Environment tip glows: subtle pulse
	var env_peak: float = lerpf(1.5, 3.0, vit)
	var env_base: float = lerpf(0.6, 1.2, vit)
	# Scenery, not gates: the pylons go dark with the rest of the room. Only the
	# thing the player has to navigate is allowed to stay lit.
	var world_mul: float = lerpf(1.0, _ELEC_WORLD_GLOW, _elec_dark)

	# The conduit is the exception — it is the circuit, and it surges brighter
	# in the dark rather than dimmer.
	if _elec_conduit_mat != null:
		NeonMat.set_energy(_elec_conduit_mat,
			lerpf(2.6, 5.2, _elec_dark) * (1.0 + _elec_pulse_t * 0.6))
	var env_e:    float = lerpf(env_base, env_peak, _elec_pulse_t) * world_mul
	for mat in _elec_env_mats:
		NeonMat.set_energy(mat, env_e)

	# Shared point lights. Every one of these gets the SAME energy, so the only
	# thing that matters is not writing it to lights the player cannot possibly
	# see. Both lists are walked with a monotonic cursor + early break, exactly
	# like _world_gem_lights in _update_color_cycle.
	var lp_peak: float = lerpf(0.4, 2.5, vit)
	var lp_base: float = lerpf(0.1, 0.5, vit)
	var lt_e:    float = lerpf(lp_base, lp_peak, _elec_pulse_t)

	var pd:  float = _player_path_dist
	var lo:  float = pd - _DECO_WINDOW_BEHIND_M
	var hi:  float = pd + _deco_window_ahead_m

	# Gate arc sparks — keyed by the owning gate's path distance.
	#
	# Walked in full rather than from a monotonic cursor. The cursor-and-break
	# that used to be here assumed arc_gate_idx rose with gate distance, and it
	# does not: gates build lazily as the player approaches them, plus a few
	# built up front to warm the shaders, so the arcs land in the list in
	# whatever order they happened to be made. The break then stopped at the
	# first entry past the window — in practice within the first handful — and
	# every arc light after it kept whatever energy it was created with. The
	# list is a few hundred entries at most; walking all of it costs nothing
	# next to being wrong.
	for i in _looks.arc_lights.size():
		if i >= _looks.arc_gate_idx.size():
			break
		var gi: int = _looks.arc_gate_idx[i]
		if gi >= 0 and gi < gate_world_zs.size():
			if gate_world_zs[gi] < lo or gate_world_zs[gi] > hi:
				continue
		var lt: OmniLight3D = _looks.arc_lights[i]
		if lt != null and is_instance_valid(lt):
			if _elec_dark <= 0.001:
				lt.light_energy = lt_e
			else:
				# How far off it still is. Beyond the ignite distance the arcs
				# are down to a trace rather than out, so the gate reads as a
				# shape in the dark that has not struck yet — then comes up as
				# it closes, instead of appearing from nothing.
				var ahead: float = 0.0
				if gi >= 0 and gi < gate_world_zs.size():
					ahead = gate_world_zs[gi] - _player_path_dist
				var ignite: float = clampf(
					(_ELEC_IGNITE_M - ahead) / maxf(_ELEC_FIZZ_M, 0.01), 0.0, 1.0)
				ignite = ignite * ignite
				# ...and the beat swells it rather than switching it. Damped by
				# the photosensitivity setting like every other pulse here.
				var swell: float = lerpf(_ELEC_BEAT_DIP, 1.0, _beat_phase)
				swell = lerpf(1.0, swell, GameConfig.flash_scale())
				# Two sines at odds with each other: a fast rattle and a slower
				# swell, offset per light so neighbouring gates never flicker
				# in unison. Damped by the photosensitivity setting, because a
				# strobing light source is exactly what that setting is for.
				var fl: float = (0.70
					+ 0.30 * sin(t_s * (13.0 + float(i % 5) * 2.7) + float(i) * 1.9)
					* (0.55 + 0.45 * sin(t_s * 1.7 + float(i) * 0.6)))
				fl = lerpf(1.0, fl, GameConfig.flash_scale())
				# The whole thing scales by ignite, base included, so a gate
				# that has not struck yet throws NOTHING — the track around it
				# stays black and it reads as a shape out there rather than as
				# a lamp. Its own neon is emissive and unaffected, so the gate
				# is still on screen; it just is not lighting anything.
				lt.light_energy = lerpf(
					lt_e, (lt_e + _ELEC_GATE_GAIN * fl * swell) * ignite, _elec_dark)
				lt.omni_range = lerpf(lt.omni_range, _ELEC_GATE_RANGE, 0.15)

	# Pylon ambient lights — already in increasing path order.
	while _elec_pylon_cursor < _elec_pylon_pds.size() \
			and _elec_pylon_pds[_elec_pylon_cursor] < lo:
		_elec_pylon_cursor += 1
	for i in range(_elec_pylon_cursor, _elec_pylon_lights.size()):
		if i >= _elec_pylon_pds.size() or _elec_pylon_pds[i] > hi:
			break
		_elec_pylon_lights[i].light_energy = lt_e * world_mul


## One gate at a time, and the drift.
##
## Outside a zone, gate_preview_beats decides how far ahead the player can see
## and that is the player's business. Inside one it is overridden: exactly one
## gate ahead, whatever the setting says. Reading four gates ahead and planning
## a route is the skill the rest of the game asks for; the blackout asks for a
## different one, and leaving the preview in place would let a player opt out
## of it from the options menu.
##
## Note what this does NOT do. It does not blink gates on the beat and it does
## not hide them past an ignite distance — both were tried and both made the
## zone unreadable, because a gate that comes and goes cannot be judged. Each
## gate is revealed once, at whatever distance it stands, and stays until it is
## behind the player. Its arcs are still dark that far out (see
## _update_electric_pulse), so it arrives as a shape and lights up as it closes
## rather than snapping into being.
func _update_electric_gate_visuals(t_s: float) -> void:
	var pd: float = _player_path_dist
	# Keyed on being in the zone, NOT on how dark it currently is. Those came
	# apart at the blind flash: a miss knocks _elec_dark to zero for a third of
	# a second, which was lifting the preview cap with it and showing the whole
	# layout. Missing on purpose to read the zone is not a tactic worth having.
	var blackout: bool = _elec_blackout_at(t_s)

	# The electric gates the player has not reached yet, nearest first. Only the
	# first few matter, so this keeps two ranks rather than sorting the song.
	var rank0: int = -1
	var rank1: int = -1
	var rank2: int = -1
	var d0: float = INF
	var d1: float = INF
	var d2a: float = INF
	if blackout:
		for i in range(gate_nodes.size()):
			if i >= gate_is_electric.size() or not gate_is_electric[i]:
				continue
			if i >= gate_world_zs.size():
				continue
			var d: float = gate_world_zs[i] - pd
			if d <= 0.0:
				continue
			if d < d0:
				d2a = d1
				rank2 = rank1
				d1 = d0
				rank1 = rank0
				d0 = d
				rank0 = i
			elif d < d1:
				d2a = d1
				rank2 = rank1
				d1 = d
				rank1 = i
			elif d < d2a:
				d2a = d
				rank2 = i

	# The preview is a fraction, not a count. The whole part is always up, and
	# the one after it joins once the player has closed to within the remaining
	# fraction of the gap behind it — so over evenly spaced gates the AVERAGE
	# number on screen is the constant itself.
	var whole: int = int(floor(_ELEC_PREVIEW_GATES))
	var frac: float = _ELEC_PREVIEW_GATES - float(whole)
	var show_second: bool = whole >= 2
	var show_third: bool = whole >= 3
	if blackout and rank1 >= 0 and is_finite(d1):
		# The phase inside the current gap is d0 — how close the player is to
		# the gate he is heading for — whichever rank the extra gate happens to
		# be. Measuring it from d1 instead meant the third gate's condition was
		# comparing a distance of at least one whole gap against a fraction of
		# one, so it never came on at all.
		var extra_on: bool = d0 <= frac * maxf(d1 - d0, 0.01)
		if whole == 1:
			show_second = extra_on
		elif whole == 2:
			show_third = rank2 >= 0 and is_finite(d2a) and extra_on

	for i in range(gate_nodes.size()):
		if i >= gate_is_electric.size() or not gate_is_electric[i]:
			continue
		var gate: Node3D = gate_nodes[i]
		if gate == null or not is_instance_valid(gate):
			continue
		var vis: Node3D = gate.get_node_or_null("VisRoot") as Node3D
		if vis == null:
			continue
		# Deliberately NOT skipping gates that are still out of range. Skipping
		# them left their VisRoot at whatever it was, so the moment the preview
		# window reached one it appeared with a stale visible VisRoot and the
		# player got a frame of a gate eighty metres away before this pass took
		# it back. They are set here whether or not anyone can see them yet.
		var want: bool = true
		if blackout and i < gate_world_zs.size():
			var d2: float = gate_world_zs[i] - pd
			if d2 < -_ELEC_SHOW_BEHIND_M:
				want = false                      # well behind; forget it
				_gate_revealed[i] = false
			elif d2 <= 0.0:
				want = true                       # being crossed
			else:
				# Reveals LATCH. The thresholds behind rank0 and rank1 are
				# computed from _player_path_dist, which is a projection onto
				# the path and wobbles by a few centimetres as the player
				# moves; a gate sitting right on one of them was flipping
				# visible and hidden every frame, and since a reveal replays
				# the arrival, it restarted that animation every frame too.
				# That is what the shaking was. Once shown, a gate stays shown
				# until it is behind him.
				if (i == rank0
						or (show_second and i == rank1)
						or (show_third and i == rank2)):
					_gate_revealed[i] = true
				want = _gate_revealed[i]
		# Shorted out on a miss (ElecShortOut): gone for good.
		if gate.has_meta("shorted"):
			want = false
		if vis.visible != want:
			vis.visible = want
			# Revealed by the preview, not by coming into range: play the
			# arrival here, where the player can actually see it happen. Only
			# worth animating for a gate the player is actually looking at.
			if want and blackout and gate.visible:
				_play_gate_intro(i)



## The gate's arrival: jumps rise from below, slides drop from above, and
## everything else comes in from one side or the other.
##
## Pulled out of _update_gate_visibility so the electric preview can replay it.
## In a zone a gate is usually built and shown long before the preview lets the
## player see it — with a generous gate_preview_beats it may have run this whole
## animation while hidden — so the reveal would otherwise be the gate simply
## being there one frame and not the next.
##
## Clears _gate_spawn_done for the duration: this owns VisRoot's transform until
## it finishes, and the electric sway has to keep its hands off until then.
func _play_gate_intro(i: int) -> void:
	if i < 0 or i >= gate_nodes.size():
		return
	var gate: Node3D = gate_nodes[i]
	if gate == null or not is_instance_valid(gate):
		return
	var vis: Node3D = gate.get_node_or_null("VisRoot") as Node3D
	if vis == null:
		return
	# A second intro landing on a gate still playing its first would have two
	# tweens writing one transform.
	var prev: Variant = _gate_intro_tw.get(i)
	if prev != null and (prev as Tween) != null and (prev as Tween).is_valid():
		(prev as Tween).kill()
	if i < _gate_spawn_done.size():
		_gate_spawn_done[i] = false
	var atw := create_tween()
	atw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
	match gate_actions[i]:
		"jump":  # always rise from below
			vis.scale = Vector3(1.0, 0.0, 1.0)
			atw.tween_property(vis, "scale:y", 1.0, 0.22)
		"slide":  # always drop from above
			vis.position = Vector3(vis.position.x, 3.5, vis.position.z)
			atw.tween_property(vis, "position:y", 0.0, 0.22)
		_:  # left / right / wall — cycle left and right sides
			vis.position = Vector3(-4.0 if i % 2 == 0 else 4.0, vis.position.y, vis.position.z)
			atw.tween_property(vis, "position:x", 0.0, 0.22)
	# Only now does anything else get to touch this transform.
	atw.tween_callback(func() -> void:
		if i < _gate_spawn_done.size():
			_gate_spawn_done[i] = true)
	_gate_intro_tw[i] = atw


## DEVTOOLS — no-death fall rescue. Back on the track where he is, unless he
## fell out of a wall-jump climb or off the descent: there is no floor under
## the path there, so he goes onto the next ledge, or the platform at the top.
func _dev_rescue() -> void:
	var pd: float = _player_path_dist
	var max_lane: int = player.lane_xs.size() - 1
	var pos: Vector3 = _path_world_pos(pd + 2.0, player.lane_xs[player.target_lane], 1.0)
	if not _wj_slot_zs.is_empty() and pd >= _wj_slot_zs[0] - 10.0 \
			and pd < _wj_slide_end_z + 4.0:
		var n: int = _wj_slot_zs.size()
		var top_h: float = _wj_slot_heights[n - 1]
		var placed: bool = false
		for k in range(1, n):
			if _wj_slot_zs[k] >= pd:
				var lane: int = max_lane if _wj_slot_acts[k - 1] == "wall_left" else 0
				player.target_lane = lane
				pos = _path_world_pos(_wj_slot_zs[k], player.lane_xs[lane], _wj_slot_heights[k] + 0.6)
				placed = true
				break
		if not placed:
			# Past the last ledge: the platform at the top, then the ramp lane.
			var lane2: int = clampi(_wj_ramp_lane, 0, max_lane)
			player.target_lane = lane2
			var on_pd: float = clampf(pd + 2.0, _wj_climb_top_z + 1.0, _wj_slide_start_z - 1.0)
			pos = _path_world_pos(on_pd, player.lane_xs[lane2], top_h + 0.6)
	player.velocity = Vector3.ZERO
	player.global_position = pos


## Feeds ElecMenace: how close the blackout front is, and how far the next live
## gate is through its ignite band (for the whine), plus a snap when it lands.
func _update_menace(delta: float, t_s: float) -> void:
	var pd: float = _player_path_dist
	var approach: float = 0.0
	if is_finite(_elec_wave_pd):
		approach = clampf(1.0 - (_elec_wave_pd - pd) / _ELEC_WAVE_LEAD_M, 0.0, 1.0)

	# The cursor walks forward with the runner. A restart or a seek backwards
	# puts it behind again.
	var n: int = mini(gate_world_zs.size(), gate_is_electric.size())
	var full_at: float = _ELEC_IGNITE_M - _ELEC_FIZZ_M
	while _elec_ignite_cursor > 0 and _elec_ignite_cursor - 1 < n \
			and gate_world_zs[_elec_ignite_cursor - 1] - pd > full_at + 2.0:
		_elec_ignite_cursor -= 1
	var in_zone: bool = _is_electric_at(t_s)
	while _elec_ignite_cursor < n and gate_world_zs[_elec_ignite_cursor] - pd <= full_at:
		if gate_is_electric[_elec_ignite_cursor] and in_zone \
				and gate_world_zs[_elec_ignite_cursor] - pd > 0.0:
			_menace.gate_ignited()
		_elec_ignite_cursor += 1
	var ignite: float = 0.0
	for gi in range(_elec_ignite_cursor, mini(_elec_ignite_cursor + 4, n)):
		if not gate_is_electric[gi]:
			continue
		var ahead: float = gate_world_zs[gi] - pd
		ignite = clampf((_ELEC_IGNITE_M - ahead) / maxf(_ELEC_FIZZ_M, 0.01), 0.0, 1.0)
		break
	_menace.tick(delta, _elec_dark, approach, pd, ignite)

	# Embers at the foot of every live fence post breathe with the zone's pulse.
	if _looks != null and _looks.ember_mat != null:
		_looks.ember_mat.emission_energy_multiplier = \
			lerpf(0.6, 1.6, _elec_pulse_t) * (0.85 + 0.15 * sin(t_s * 2.3))


# ── Electric zone helpers ──────────────────────────────────────────────────────

## Whether the BLACKOUT should be running — the zone's own window, opened early
## by the preroll. Scoring, gate electrification and the double payout all use
## _is_electric_at() and the real bounds; only the lights come on early.
func _elec_blackout_at(t_s: float) -> bool:
	for zone: Dictionary in _electric_zones:
		var st: float = float(zone.get("start_t", 0.0))
		# The zone behind a smash wall arms when the mash starts, however long
		# the roll — the dark is waiting on the far side the whole time.
		var lead: float = _ELEC_PREROLL_S
		if zone.has("smash_t0"):
			lead = maxf(lead, st - float(zone["smash_t0"]))
		if t_s >= st - lead and t_s < float(zone.get("end_t", 0.0)):
			return true
	return false


func _is_electric_at(t_s: float) -> bool:
	for zone: Dictionary in _electric_zones:
		if t_s >= float(zone.get("start_t", 0.0)) and t_s < float(zone.get("end_t", 0.0)):
			return true
	return false

func _z_is_electric(world_z: float) -> bool:
	if player == null or player.forward_speed <= 0.0:
		return false
	return _is_electric_at(world_z / player.forward_speed)


## Whether a lamp at this path distance belongs to the blackout. Now the real
## zone boundary in space: lamps before the zone stay lit however early the
## front starts running, so the dark begins exactly where the zone does.
func _z_blackout(world_z: float) -> bool:
	return _z_is_electric(world_z)


## How long before a zone's start the world begins dimming, so the dim LANDS on
## the start time rather than starting at it. A touch over one full ramp.
const _ELEC_DIM_LEAD_S: float = 1.15 / _ELEC_DARK_RATE

## Whether the world around the runner should be dark at this song time: from
## just ahead of a zone's start (see _ELEC_DIM_LEAD_S) to its end.
func _elec_dim_at(t_s: float) -> bool:
	for zone: Dictionary in _electric_zones:
		if (t_s >= float(zone.get("start_t", 0.0)) - _ELEC_DIM_LEAD_S
				and t_s < float(zone.get("end_t", 0.0))):
			return true
	return false


# ── Section geometry (corridors, elevated paths, ramps) ────────────────────
# Spawned once after all gate visuals are built. These are large structural
# pieces that span an entire phrase rather than a single beat.

## Time of the last event of any kind. This is the chart's end, NOT the song's.
func _last_event_t() -> float:
	var last_t: float = 0.0
	for e in gameplay_events:
		var t: float = float(e.get("t", 0.0))
		if t > last_t: last_t = t
	for e in world_events:
		var t: float = float(e.get("t", 0.0))
		if t > last_t: last_t = t
	return last_t


## How long the TRACK has to be. The 500 m tail is deliberate runout so the
## player cannot reach the end of the geometry; it is not part of the song.
func _song_end_z() -> float:
	return max(_last_event_t(), 1.0) * player.forward_speed + 500.0
# ── Wall jump physics validation ───────────────────────────────────────────────
# Returns {"feasible", "beats_per_jump", "gap_t", "gap_z", "step_height",
#          "step_heights", "active_times"}.
# Validates EVERY consecutive pair individually (not just the average).
# A pair is feasible when gap_t ∈ [t_peak, 2×t_peak):
#   • gap_t >= t_peak  — player has peaked and is descending when the next gate fires
#   • step_h  > 0.05 m — height gain is still positive (not back below start)

func _validate_wall_jump_feasibility(wj_gate_times: Array[float]) -> Dictionary:
	if wj_gate_times.size() < 2:
		return {"feasible": false}

	# Use actual BPM-scaled physics (set by set_beat_duration before this runs).
	# step_h = height player reaches at the next gate's Z position.
	# A pair is feasible when:
	#   • gap_t >= MIN_REACT_S  — enough time to react (too-fast guard)
	#   • step_h > MIN_STEP_H   — player still airborne at next gate Z (too-slow guard)
	# step_h ≤ 0 means the player has already landed before the gate fires,
	# which happens when j is clamped (BPM ≤ ~81) and the beat interval exceeds
	# the wall-jump flight time.
	var wjv:           float = player.wall_jump_velocity
	var grav:          float = player.gravity
	# Loosened gate-timing window (was MIN_REACT 0.18 / step_h > 0.05). The player can
	# buffer a wall-jump (WALL_BUFFER_S ≈ 0.22) and can simply stand on a ledge and
	# re-jump on cue, so a gate that fires just AFTER landing is still playable. We
	# therefore allow step_h to dip slightly negative (player lands a hair early) and
	# clamp the ledge rise to a positive floor so the geometry still steps up cleanly.
	const MIN_REACT_S:    float = 0.15   # min time to read + react to the next gate
	const MIN_STEP_H:     float = -0.30  # allow landing just before the gate (buffered)
	const LEDGE_MIN_RISE: float = 0.40   # ledges always step up at least this much

	# Try thinning factors — prefer bpj=1 (every beat), fall back to 2, 3, 4.
	for bpj in [1, 2, 3, 4]:
		var active_times: Array[float] = []
		for i in range(0, wj_gate_times.size(), bpj):
			active_times.append(wj_gate_times[i])

		if active_times.size() < 2:
			continue

		# Per-gap check: reaction-time floor AND physics ceiling.
		var all_ok: bool = true
		var step_heights: Array[float] = []
		for i in range(active_times.size() - 1):
			var gap:    float = active_times[i + 1] - active_times[i]
			var step_h: float = wjv * gap - 0.5 * grav * gap * gap
			if gap < MIN_REACT_S or step_h <= MIN_STEP_H:
				all_ok = false
				break
			step_heights.append(maxf(LEDGE_MIN_RISE, step_h))   # clamp rise for geometry
		if not all_ok:
			continue

		var sum_gap_t: float = 0.0
		for i in range(active_times.size() - 1):
			sum_gap_t += active_times[i + 1] - active_times[i]
		var avg_gap_t: float = sum_gap_t / float(active_times.size() - 1)

		var avg_step_h: float = 0.0
		for sh in step_heights:
			avg_step_h += sh
		avg_step_h /= float(step_heights.size())

		return {
			"feasible":       true,
			"beats_per_jump": bpj,
			"gap_t":          avg_gap_t,
			"gap_z":          avg_gap_t * player.forward_speed,
			"step_height":    avg_step_h,
			"step_heights":   step_heights,
			"active_times":   active_times,
		}

	return {"feasible": false}
func _spawn_wj_geometry_on_path() -> void:
	# ── 0. Collect WJ phrase entries ─────────────────────────────────────────
	var phrase_entries: Array = []
	for entry in runner_plan:
		if String(entry.get("section_tag", "")) == "wall_jump":
			phrase_entries.append(entry)
	if phrase_entries.is_empty():
		return

	# ── 1. Collect wall_left / wall_right gates ───────────────────────────────
	var wj_times: Array[float]  = []
	var wj_zs:    Array[float]  = []
	var wj_acts:  Array[String] = []
	for e in phrase_entries:
		var act: String = String(e.get("action", ""))
		if act == "wall_left" or act == "wall_right":
			var t: float = float(e.get("t", 0.0))
			wj_times.append(t)
			wj_zs.append(t * player.forward_speed)
			wj_acts.append(act)
	if wj_zs.is_empty():
		return

	var order: Array[int] = []
	for i in range(wj_times.size()): order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool: return wj_times[a] < wj_times[b])
	var sorted_times: Array[float]  = []
	var sorted_zs:    Array[float]  = []
	var sorted_acts:  Array[String] = []
	for idx in order:
		sorted_times.append(wj_times[idx])
		sorted_zs.append(wj_zs[idx])
		sorted_acts.append(wj_acts[idx])

	# ── 2. Guaranteed rainbow staircase (wall_jump_count ledges) ──────────────
	# HARD GUARANTEE: the climb is ALWAYS exactly wall_jump_count ledges (red→…), evenly spaced
	# at a physically-jumpable gap, no matter how many wall beats the chart phrase produced.
	# We NEVER thin/cull here (that old path is what left empty gaps). Instead we RESPACE:
	# WJ gates are judged by POSITION only (see _judge_passed_unhit_gates_by_position), so
	# moving a gate's Z never desyncs the music — there is no timing window to break.

	# Representative feasible gap, derived straight from the player's jump physics so it is
	# always reachable: gap ≥ reaction floor, ≤ airtime (player still rising at the next slot).
	var wjv:  float = player.wall_jump_velocity
	var grav: float = player.gravity
	const MIN_REACT_S:    float = 0.15
	const LEDGE_MIN_RISE: float = 0.40
	var t_apex: float = wjv / maxf(0.1, grav)
	var nat_gap_t: float = MIN_REACT_S * 2.0
	if sorted_times.size() >= 2:
		nat_gap_t = (sorted_times[sorted_times.size() - 1] - sorted_times[0]) \
			/ float(sorted_times.size() - 1)
	var gap_t: float = clampf(nat_gap_t, MIN_REACT_S, t_apex * 1.7)
	var step_height: float = maxf(LEDGE_MIN_RISE, wjv * gap_t - 0.5 * grav * gap_t * gap_t)
	var gap_z: float = gap_t * player.forward_speed

	# ── Authored wall-jump KIT override ───────────────────────────────────────
	# If a wj_kit asset exists (e.g. WallJumpKit_5j.glb — walls + elevated floor + rails as
	# one piece), it dictates the climb so the generated ledges/gates line up with its walls.
	# Jump count: siag metadata → "_5j" in the filename → the procedural default.
	# Gap + step: siag metadata → the SIAG kit standard (10 m gap, 1 m rise) as a fallback,
	# so it still aligns even if the .glb extras didn't survive import.
	# YOU pick the jump count in the Inspector — the `wall_jump_count` export (3, 6, 7, 8…).
	# The kit does NOT dictate the count; instead the kit is FIT to whatever count you chose,
	# so every count works in the same kit.
	var jumps_n: int = clampi(wall_jump_count, 2, 16)
	var wj_kit: Dictionary = (_piece_lib.first_of("wj_kit") if _piece_lib != null else {})
	if not wj_kit.is_empty():
		var kp: Dictionary = wj_kit.get("params", {})
		# Metadata gap/step (or the 10 m / 1 m kit standard) are only a last-resort fallback…
		gap_z       = float(kp.get("gap",  10.0))
		step_height = float(kp.get("step",  1.0))

		# …the real source is the kit's MEASURED geometry: fit exactly jumps_n ledges into the
		# measured corridor so the last one always lands on the elevated platform and the whole
		# climb stays inside the walls — for ANY jump count. Spacing (gap) and rise (step) both
		# rescale with jumps_n: fewer jumps → bigger steps/gaps, more jumps → smaller, same kit.
		# The 8 m approach pad mirrors z_section_start = active_zs[0] − 8.
		var kit_tpl: Node3D = wj_kit.get("template") as Node3D
		if kit_tpl != null:
			var full_ab: AABB = _piece_local_aabb(kit_tpl)
			if full_ab.size.z > 1.0:
				var elev_ab:      AABB  = _piece_local_aabb(kit_tpl, "elevfloor")
				var approach_pad: float = 8.0
				var elev_len:     float = elev_ab.size.z if elev_ab.size.z > 0.5 else full_ab.size.z * 0.22
				var climb_len:    float = maxf(4.0, full_ab.size.z - approach_pad - elev_len)
				gap_z = climb_len / float(jumps_n - 1)
				if elev_ab.size.y > 0.0:
					step_height = maxf(0.2, (elev_ab.position.y + elev_ab.size.y) / float(jumps_n - 1))

	# Auto-tune the wall-jump launch velocity to the FINAL spacing so the player lands exactly
	# on each ledge, in time with the music. At the (fixed) forward_speed each gap takes
	# gap_t = gap_z / forward_speed seconds; solving v·t − ½·g·t² = step for v gives the launch
	# speed whose arc reaches the next ledge right on gap_t. So every jump syncs with crossing a
	# ledge, the climb starts on the first wall beat, and it auto-adapts to any kit / jump count.
	# (forward_speed itself is NOT changed — the whole track scrolls at it; we tune the jump.)
	var gap_t_land: float = gap_z / maxf(1.0, player.forward_speed)
	player.wall_jump_velocity = step_height / maxf(0.05, gap_t_land) + 0.5 * player.gravity * gap_t_land

	# Evenly-spaced slots, alternating sides. Anchor slot 0 on the first real wall
	# beat so the section still starts where the music put it. Slot acts follow the chart's
	# actual gate acts where they exist (keeps each gate's baked visual on the right side),
	# then continue the alternation for any synthesised slots.
	var base_z: float = sorted_zs[0]
	var active_zs:   Array[float]  = []
	var active_acts: Array[String] = []
	for k in range(jumps_n):
		active_zs.append(base_z + float(k) * gap_z)
		if k < sorted_acts.size():
			active_acts.append(sorted_acts[k])
		else:
			active_acts.append("wall_right" if active_acts[k - 1] == "wall_left" else "wall_left")
	for k in range(1, active_acts.size()):
		if active_acts[k] == active_acts[k - 1]:
			active_acts[k] = "wall_right" if active_acts[k] == "wall_left" else "wall_left"

	var n_jumps: int = jumps_n   # 7-8 procedurally, or the kit's jump count

	# Uniform rainbow staircase heights.
	var raw_step_heights: Array[float] = []
	for _i in range(jumps_n):
		raw_step_heights.append(step_height)
	var cum_heights: Array[float] = []
	cum_heights.append(0.0)
	for i in range(n_jumps - 1):
		cum_heights.append(cum_heights[cum_heights.size() - 1] + step_height)
	var total_height: float = cum_heights[cum_heights.size() - 1] + step_height
	# DEVTOOLS — the climb as the autopilot and the no-death rescue need it:
	# where each ledge is, which way its jump goes, how high it stands.
	_wj_slot_zs = active_zs.duplicate()
	_wj_slot_acts = active_acts.duplicate()
	_wj_slot_heights = cum_heights.duplicate()
	_wj_ledge_half_z = clamp(gap_z * 0.425, 3.0, 6.5)

	# ── 2b. Re-map the chart's wall gates onto the 7 slots (scoring) ──────────
	# Collect this phrase's wall gate_nodes (parallel to runner_plan), Z-sort them, and
	# move each onto a slot — overwriting gate_world_zs + the full node transform (incl. the
	# climb height) so the position-only landing check scores the right ledge. Surplus wall
	# gates beyond 7 are hidden + auto-passed so none float un-lifted in the void. Slots with
	# no gate are still climbable ledges (only happens if the host phrase was too short —
	# the picker avoids that; the 7-ledge rainbow is guaranteed regardless).
	var max_lane_g: int = player.lane_xs.size() - 1
	var wj_gate_idx: Array[int] = []
	for gi in range(mini(gate_nodes.size(), runner_plan.size())):
		var ga: String = String(runner_plan[gi].get("action", ""))
		if (ga == "wall_left" or ga == "wall_right") \
				and String(runner_plan[gi].get("section_tag", "")) == "wall_jump":
			wj_gate_idx.append(gi)
	wj_gate_idx.sort_custom(func(a: int, b: int) -> bool: return gate_world_zs[a] < gate_world_zs[b])

	for slot in range(wj_gate_idx.size()):
		var gi2: int = wj_gate_idx[slot]
		if slot >= jumps_n:
			gate_nodes[gi2].visible = false
			gate_nodes[gi2].process_mode = Node.PROCESS_MODE_DISABLED
			if gi2 < gate_judged.size():
				gate_judged[gi2] = true
				gate_success[gi2] = true
			continue
		# Lateral of this slot's ledge (slot 0 = take-off side; slot k = landing side of k-1).
		var lat_idx: int
		if slot == 0:
			lat_idx = 0 if active_acts[0] == "wall_left" else max_lane_g
		else:
			lat_idx = max_lane_g if active_acts[slot - 1] == "wall_left" else 0
		gate_world_zs[gi2] = active_zs[slot]
		runner_plan[gi2]["action"] = active_acts[slot]
		gate_nodes[gi2].position = _path_world_pos(active_zs[slot], player.lane_xs[lat_idx], cum_heights[slot])
		gate_nodes[gi2].rotation_degrees.y = _path_y_rot_at(active_zs[slot])

	var ledge_half_z: float = clamp(gap_z * 0.425, 3.0, 6.5)
	var ledge_thick:  float = 0.30
	var tw: float           = _track_full_width()

	# ── 3. Corridor walls ─────────────────────────────────────────────────────
	var z_section_start: float = active_zs[0] - 8.0
	_resize_floor_to(maxf(10.0, active_zs[0] - 1.0))
	var z_section_end:   float = active_zs[active_zs.size() - 1] + gap_z + ledge_half_z + 4.0
	var corridor_len:    float = z_section_end - z_section_start
	var wall_thick:      float = 0.18
	var wall_cx_abs:     float = tw * 0.5 + wall_thick * 0.5
	var purple:          Color = Color(0.0, 0.0, 0.0, 1.0).darkened(0.22)
	var num_segs:        int   = 14
	var seg_z_len:       float = corridor_len / float(num_segs)

	if wj_kit.is_empty():
		for seg in range(num_segs):
			var t: float      = float(seg) / float(max(num_segs - 1, 1))
			var seg_h: float  = lerpf(lane_blocker_height * 1.1, total_height + 4.0, t)
			var seg_zc: float = z_section_start + (float(seg) + 0.5) * seg_z_len
			for side in [-1, 1]:
				var sr: Node3D = Node3D.new()
				sr.position           = _path_world_pos(seg_zc, float(side) * wall_cx_abs, 0.0)
				sr.rotation_degrees.y = _path_y_rot_at(seg_zc)
				gates_root.add_child(sr)
				var wm: MeshInstance3D = _pieces.box_mesh(
					Vector3(wall_thick, seg_h, seg_z_len * 0.97), purple)
				wm.position = Vector3(0.0, seg_h * 0.5, 0.0)
				sr.add_child(wm)
	else:
		# Authored kit = walls + elevated floor + rails as one piece. Place it on the path at
		# slot 0; _add_authored_piece applies the Blender→Godot 180° flip so its corridor runs
		# forward (+Z) like the ledges. The kit's entry runway sits behind slot 0 (matching the
		# approach zone). Nudge these two if it sits slightly off in-engine.
		var kit_z_off: float = 0.0   # metres along the path (± to slide the kit fore/aft)
		var kit_y_off: float = 0.0   # metres up/down
		var kit_pivot := Node3D.new()
		kit_pivot.position           = _path_world_pos(active_zs[0] + kit_z_off, 0.0, kit_y_off)
		kit_pivot.rotation_degrees.y = _path_y_rot_at(active_zs[0])
		gates_root.add_child(kit_pivot)
		_register_track_emissives(_add_authored_piece(kit_pivot, wj_kit, Vector3.ZERO))

	# ── 3c. Entrance arch — removed (user request) ──────────────────────────
	# The big orange/yellow WJ arch pillars + crossbeam are hidden.

	# ── 3b. Approach floor ────────────────────────────────────────────────────
	var approach_len:    float  = active_zs[0] + 1.0 - z_section_start
	var approach_thick:  float  = 0.30
	var approach_w:      float  = 2.8
	var first_act:       String = active_acts[0]
	var max_lane_app:    int    = player.lane_xs.size() - 1
	var approach_lane:   int    = 0 if first_act == "wall_left" else max_lane_app
	var approach_x:      float  = player.lane_xs[approach_lane]
	var approach_pd_mid: float  = z_section_start + approach_len * 0.5

	var approach_body: StaticBody3D = StaticBody3D.new()
	approach_body.position           = _path_world_pos(approach_pd_mid, approach_x, -approach_thick * 0.5)
	approach_body.rotation_degrees.y = _path_y_rot_at(approach_pd_mid)
	gates_root.add_child(approach_body)
	var ac: CollisionShape3D = CollisionShape3D.new()
	var ab: BoxShape3D = BoxShape3D.new()
	ab.size = Vector3(approach_w, approach_thick, approach_len)
	ac.shape = ab
	approach_body.add_child(ac)
	# No visible mesh: this body is just the invisible collision runway into jump #1.
	# (An alpha-0 box still rendered here because GatePieces.box_mesh forces emission and
	# never enables transparency.) The visible take-off surface is spawned as a real
	# ledge in §4a so it matches the landing ledges instead of reading as a platform.

	# ── 4. Ledges ─────────────────────────────────────────────────────────────
	# Rainbow colours for the procedural fallback — used when no authored ledge
	# exists for a given slot.  Index 0 = first landing ledge (i=1 in the loop).
	const LEDGE_COLORS: Array[Color] = [
		Color(1.00, 0.10, 0.10),   # 1 red
		Color(1.00, 0.50, 0.00),   # 2 orange
		Color(1.00, 0.95, 0.00),   # 3 yellow
		Color(0.10, 0.85, 0.20),   # 4 green
		Color(0.10, 0.45, 1.00),   # 5 blue
		Color(0.60, 0.10, 1.00),   # 6 purple
		Color(1.00, 0.30, 0.80),   # 7 pink
		Color(1.00, 1.00, 1.00),   # 8 white
	]
	var ledge_w:      float = 2.8
	var max_lane_idx: int   = player.lane_xs.size() - 1
	# Ledges sit at the outer lane centre, which leaves a gap to the corridor wall.
	# Nudge each ledge outward toward its wall so it reads as anchored to the wall.
	# Tune this single value to taste (metres).
	var ledge_wall_nudge: float = 0.6

	# ── 4a. First-gate ledge — the take-off surface for jump #1. Spawned as a real
	# ledge (authored piece, wall-hugging) at ground level so the FIRST surface
	# matches the landing ledges instead of looking like a plain platform. Take-off
	# collision is already provided by the invisible approach runway (§3b), so this
	# is visual-only.
	# Take-off side = the wall the player pushes off: wall_left → left wall (lane 0),
	# wall_right → right wall (max lane). (Opposite of the landing rule below, which
	# uses the side the player bounces TO.)
	var takeoff_idx:   int   = 0 if active_acts[0] == "wall_left" else max_lane_idx
	var takeoff_x:     float = player.lane_xs[takeoff_idx] \
		+ ledge_wall_nudge * (1.0 if takeoff_idx == max_lane_idx else -1.0)
	var first_pivot: Node3D = Node3D.new()
	first_pivot.position           = _path_world_pos(active_zs[0], takeoff_x, -ledge_thick * 0.5)
	first_pivot.rotation_degrees.y = _path_y_rot_at(active_zs[0])
	gates_root.add_child(first_pivot)
	var first_entry: Dictionary = (_piece_lib.ledge_for_index(1) if _piece_lib != null else {})
	if not first_entry.is_empty():
		_register_track_emissives(_add_authored_piece(first_pivot, first_entry, Vector3(0.0, ledge_thick * 0.5, 0.0)))
	else:
		first_pivot.add_child(_pieces.box_mesh(
			Vector3(ledge_w, ledge_thick, ledge_half_z * 2.0), LEDGE_COLORS[0]))

	for i in range(1, n_jumps):
		var lz:  float  = active_zs[i]
		var lh:  float  = cum_heights[i]
		var lcy: float  = lh - ledge_thick * 0.5
		var prev_act: String = active_acts[i - 1]
		var land_idx: int    = max_lane_idx if prev_act == "wall_left" else 0
		var lx:       float  = player.lane_xs[land_idx] \
			+ ledge_wall_nudge * (1.0 if land_idx == max_lane_idx else -1.0)

		var ledge: StaticBody3D = StaticBody3D.new()
		ledge.position           = _path_world_pos(lz, lx, lcy)
		ledge.rotation_degrees.y = _path_y_rot_at(lz)
		gates_root.add_child(ledge)
		var lc: CollisionShape3D = CollisionShape3D.new()
		var lb: BoxShape3D = BoxShape3D.new()
		lb.size = Vector3(ledge_w, ledge_thick, ledge_half_z * 2.0)
		lc.shape = lb
		ledge.add_child(lc)

		# Per-index authored piece: wj_ledge_1 … wj_ledge_8, fallback to generic
		# wj_ledge, fallback to procedural rainbow box.
		var ledge_entry: Dictionary = (_piece_lib.ledge_for_index(i) if _piece_lib != null else {})
		# Rainbow climb: take-off ledge is red (index 0), landings run orange→pink (i = 1..6).
		var ledge_color: Color = LEDGE_COLORS[mini(i, LEDGE_COLORS.size() - 1)]
		if not ledge_entry.is_empty():
			_register_track_emissives(_add_authored_piece(ledge, ledge_entry, Vector3(0.0, ledge_thick * 0.5, 0.0)))
		else:
			var lm: MeshInstance3D = _pieces.box_mesh(
				Vector3(ledge_w, ledge_thick, ledge_half_z * 2.0), ledge_color)
			var lmat: StandardMaterial3D = lm.material_override as StandardMaterial3D
			if lmat != null:
				lmat.emission_energy_multiplier = 2.5 + float(i) * 0.4
			ledge.add_child(lm)

		var ledge_light := OmniLight3D.new()
		ledge_light.light_color  = ledge_color.lightened(0.30)
		ledge_light.light_energy = 1.8
		ledge_light.omni_range   = 8.0
		ledge_light.position     = _path_world_pos(lz, lx, lh + 0.5)
		gates_root.add_child(ledge_light)

	# ── 5. (Gate lift) ─────────────────────────────────────────────────────────
	# No longer needed: §2b already places each mapped wall gate at its slot's full
	# transform (lateral + climb height). Lifting again here would double-count.

	# ── 6. Elevated floor ─────────────────────────────────────────────────────
	var elev_start_z: float = active_zs[active_zs.size() - 1] + ledge_half_z
	var elev_height:  float = cum_heights[active_zs.size() - 1]
	var elev_length:  float = 18.0

	# Top of the climb: the last ledge is behind the player once they are standing
	# here, so this is where the wall jumps are over and the ×2 bonus ends.
	_wj_climb_top_z = elev_start_z
	# _spawn_floor_segment is path-aware when _track_segs is populated. With a kit present the
	# kit supplies the VISIBLE elevated floor (ElevFloor) — we still need a collision body to
	# stand on, so the procedural floor spawns collision-only (no mesh) to avoid z-fighting.
	_spawn_floor_segment(elev_start_z, elev_length, elev_height,
						 Color(0.70, 0.22, 0.95, 1.0).darkened(0.15), wj_kit.is_empty())

	# Elevated rails: procedural only when there's no kit (the kit has ElevRail.L/R).
	if wj_kit.is_empty():
		for side in [-1, 1]:
			var rail_pd_mid: float = elev_start_z + elev_length * 0.5
			var rail: Node3D = Node3D.new()
			rail.position           = _path_world_pos(rail_pd_mid, float(side) * tw * 0.5, elev_height + 0.45)
			rail.rotation_degrees.y = _path_y_rot_at(rail_pd_mid)
			gates_root.add_child(rail)
			rail.add_child(_pieces.box_mesh(
				Vector3(0.07, 0.07, elev_length),
				Color(0.85, 0.45, 1.00, 1.0).lightened(0.20)))

	# ── 7. Descent ramp ──────────────────────────────────────────────────────
	# ONE ramp, in one lane, chosen at random per run (_wj_ramp_lane, rolled while
	# the chart was built). Either side of it is open void — the elevated floor
	# ends here and the ground floor does not resume until slide_end_z — so the
	# ramp is the only way down, and missing it is a fall rather than a shock.
	#
	# Jumping stays locked for the whole zone (_update_wj_slide →
	# player.set_jump_locked), so the ramp cannot be hopped over from the top.
	var slide_start_z: float = elev_start_z + elev_length
	var slide_h:       float = elev_height
	var slide_run:     float = clampf(slide_h * 3.2, 24.0, 52.0)
	var slide_diag:    float = sqrt(slide_h * slide_h + slide_run * slide_run)
	var slide_end_z:   float = slide_start_z + slide_run

	_wj_slide_start_z = slide_start_z
	_wj_slide_end_z   = slide_end_z

	# Fall back to the wall-landing lane if the plan never rolled one (a WJ zone
	# spawned without a wall_jump phrase, e.g. a hand-authored chart).
	var last_wj_act:   String = active_acts[active_acts.size() - 1]
	var land_lane_idx: int    = max_lane_idx if last_wj_act == "wall_left" else 0
	var ramp_lane: int = _wj_ramp_lane if _wj_ramp_lane >= 0 else land_lane_idx
	ramp_lane = clampi(ramp_lane, 0, max_lane_idx)
	_wj_ramp_lane = ramp_lane
	var ramp_x: float = player.lane_xs[ramp_lane]

	# ── 7z. Descent sparks ───────────────────────────────────────────────────
	# One per beat down the deck, so the ride is played rather than watched. Spaced
	# in METRES from the song's own beat length — the same conversion the descent
	# platforms use — so they land on the beat at any tempo.
	#
	# The first and last are inset: a spark right at the lip would have to be tapped
	# on the frame he touches the ramp, before he can possibly have read it.
	_clear_descent_sparks()
	var beat_m: float = maxf(2.0, _runner_avg_beat_s * player.forward_speed)
	# Subdivide, then back off to on-beat if that would put the taps closer together
	# than a player can actually hit them. Distance is the unit here because the
	# sparks are placed along the path, but the limit is a TIME one — hence the
	# division by forward_speed to check it.
	var sub_m: float = beat_m / maxf(1.0, float(descent_spark_subdiv))
	if sub_m / maxf(1.0, player.forward_speed) < descent_min_tap_s:
		sub_m = beat_m
	var desc_inset: float = minf(sub_m * 0.5, slide_run * 0.18)
	var desc_span:  float = slide_run - desc_inset * 2.0
	var desc_count: int   = clampi(int(floor(desc_span / sub_m)) + 1, 0, 24)
	for di2: int in range(desc_count):
		var spd: float = slide_start_z + desc_inset + float(di2) * sub_m
		if spd > slide_end_z - desc_inset * 0.5:
			break
		# Ride the deck down: height falls linearly from the top of the ramp to the
		# ground, plus the usual orb clearance above the surface.
		var frac: float = clampf((spd - slide_start_z) / maxf(0.01, slide_run), 0.0, 1.0)
		var sy:   float = slide_h * (1.0 - frac) + _GRIND_SPARK_H
		var sp_node: Node3D = _build_spark_node_at(spd, ramp_x, sy)
		sp_node.visible = false
		gates_root.add_child(sp_node)
		_desc_spark_nodes.append(sp_node)
		_desc_spark_caught.append(false)
		_desc_spark_pds.append(spd)

	var ramp_cz: float = slide_start_z + slide_run * 0.5
	var ramp_ch: float = slide_h * 0.5
	# Positive X pitch: local +Z tilts toward -Y (down) — exit end is lower. ✓
	var slide_pitch: float = atan2(slide_h, slide_run)

	var ramp_color := Color(0.15, 0.90, 1.00)   # cyan — the one way down
	var edge_color := Color(1.00, 0.35, 0.85)   # magenta — the drop either side

	# Wider than a lane strip used to be: it is the only landing surface now, and
	# the player may be arriving from two lanes over.
	var ramp_w: float = 2.9

	# ── 7a. Deck ─────────────────────────────────────────────────────────────
	var ramp_body := StaticBody3D.new()
	ramp_body.position = _path_world_pos(ramp_cz, ramp_x, ramp_ch)
	ramp_body.rotation = Vector3(slide_pitch, deg_to_rad(_path_y_rot_at(ramp_cz)), 0.0)
	gates_root.add_child(ramp_body)

	var ramp_col := CollisionShape3D.new()
	var ramp_box := BoxShape3D.new()
	ramp_box.size = Vector3(ramp_w, 0.28, slide_diag)
	ramp_col.shape = ramp_box
	ramp_body.add_child(ramp_col)

	# Authored piece hook. A future Blender "wj_slide" is now a SINGLE-lane ramp
	# authored along +Z, so it needs no mirroring — the old piece was a
	# three-lane slab with its safe lane baked to one side.
	var slide_entry: Dictionary = (_piece_lib.first_of("wj_slide") if _piece_lib != null else {})
	if not slide_entry.is_empty():
		var auth_h:   float = maxf(0.1, float(slide_entry.params.get("height", 5.0)))
		var auth_run: float = maxf(0.1, float(slide_entry.params.get("run",  34.0)))
		var s_anchor := Node3D.new()
		s_anchor.position           = _path_world_pos(slide_start_z, ramp_x, elev_height)
		s_anchor.rotation_degrees.y = _path_y_rot_at(ramp_cz)
		s_anchor.scale = Vector3(1.0, slide_h / auth_h, slide_run / auth_run)
		gates_root.add_child(s_anchor)
		var s_inst: Node3D = _piece_lib.instance(slide_entry)
		s_inst.rotation_degrees.y = 180.0
		s_anchor.add_child(s_inst)
		_register_track_emissives(s_inst)
	else:
		# Deck surface — a dark panel, so the bright trim below reads against it
		# instead of glowing into an already-glowing slab.
		var deck := _pieces.box_mesh(Vector3(ramp_w, 0.10, slide_diag),
			Color(0.10, 0.13, 0.20), NeonMat.PANEL, 0.35)
		deck.position.y = 0.16
		ramp_body.add_child(deck)

		# Edge trim — two hot tubes running the full diagonal. This is the
		# strongest read on where the ramp is from the top of the climb.
		for side: float in [-1.0, 1.0]:
			var trim := _pieces.box_mesh(Vector3(0.13, 0.13, slide_diag), ramp_color, NeonMat.TUBE, 6.5)
			trim.position = Vector3(side * (ramp_w * 0.5), 0.22, 0.0)
			ramp_body.add_child(trim)

			# Hand rail on posts above the trim — gives the ramp thickness so it
			# does not read as a flat decal painted on the void.
			var hrail := _pieces.box_mesh(Vector3(0.08, 0.08, slide_diag),
				ramp_color.lightened(0.35), NeonMat.TUBE, 4.5)
			hrail.position = Vector3(side * (ramp_w * 0.5), 0.86, 0.0)
			ramp_body.add_child(hrail)
			var post_n: int = maxi(3, int(slide_diag / 6.0))
			for pi2 in range(post_n + 1):
				var pz: float = -slide_diag * 0.5 + slide_diag * (float(pi2) / float(post_n))
				var post := _pieces.box_mesh(Vector3(0.06, 0.70, 0.06),
					ramp_color.darkened(0.15), NeonMat.TUBE, 3.0)
				post.position = Vector3(side * (ramp_w * 0.5), 0.52, pz)
				ramp_body.add_child(post)

		# Chevrons down the deck, pointing the way down. Evenly spaced so they
		# strobe past at a constant rate and sell the speed of the drop.
		var chev_n: int = maxi(4, int(slide_diag / 3.4))
		for ci in range(chev_n):
			var f: float  = float(ci) / float(chev_n)
			var cz: float = -slide_diag * 0.5 + slide_diag * (f + 0.5 / float(chev_n))
			# Brighter toward the bottom, so the eye is pulled down the ramp.
			var ce: float = lerpf(2.2, 5.6, f)
			for arm: float in [-1.0, 1.0]:
				var chev := _pieces.box_mesh(Vector3(ramp_w * 0.52, 0.05, 0.16),
					ramp_color.lightened(0.20), NeonMat.TUBE, ce)
				chev.position = Vector3(arm * ramp_w * 0.24, 0.22, cz)
				chev.rotation_degrees.y = 26.0 * arm
				ramp_body.add_child(chev)

	# ── 7b. Entry portal ─────────────────────────────────────────────────────
	# The ramp mouth gets the same arch the gates use, so "go through here" reads
	# in a language the player already knows — and it is visible from the top of
	# the climb, which is the whole point of letting the ramp move around.
	var portal := Node3D.new()
	portal.position           = _path_world_pos(slide_start_z + 0.4, 0.0, elev_height)
	portal.rotation_degrees.y = _path_y_rot_at(slide_start_z)
	gates_root.add_child(portal)
	_pieces.arch(portal, ramp_x, ramp_w + 0.5, 0.0, 3.0, ramp_color)
	_pieces.approach_marks(portal, ramp_x, ramp_w, ramp_color)

	# ── 7c. Void edges ───────────────────────────────────────────────────────
	# Where the elevated floor stops, a magenta lip marks the drop on either side
	# of the ramp mouth — the ramp says "here", these say "not here".
	for side: float in [-1.0, 1.0]:
		var lip_x: float = ramp_x + side * (ramp_w * 0.5 + 0.35)
		var out_x: float = (tw * 0.5) * side
		if absf(out_x - lip_x) < 0.6:
			continue   # ramp is hard against the track edge — no room for a lip
		var lip_w: float = absf(out_x - lip_x)
		var lip := _pieces.box_mesh(Vector3(lip_w, 0.14, 0.45), edge_color, NeonMat.TUBE, 5.0)
		lip.position           = _path_world_pos(slide_start_z, (lip_x + out_x) * 0.5, elev_height + 0.07)
		lip.rotation_degrees.y = _path_y_rot_at(slide_start_z)
		gates_root.add_child(lip)

	# ── 7d. Landing flare ────────────────────────────────────────────────────
	# A lit pad where the ramp meets the ground, so the bottom of the drop has a
	# target instead of just stopping.
	var pad := _pieces.box_mesh(Vector3(ramp_w + 1.2, 0.08, 3.0), ramp_color, NeonMat.PANEL, 3.4)
	pad.position           = _path_world_pos(slide_end_z + 1.4, ramp_x, 0.06)
	pad.rotation_degrees.y = _path_y_rot_at(slide_end_z)
	gates_root.add_child(pad)

	# ── 7e. Lights ───────────────────────────────────────────────────────────
	for lit: Array in [[slide_start_z, elev_height + 1.2, 3.2, 16.0],
					   [ramp_cz,       slide_h * 0.55,    2.4, 20.0],
					   [slide_end_z,   1.2,               2.8, 16.0]]:
		var rl := OmniLight3D.new()
		rl.light_color  = ramp_color
		rl.light_energy = float(lit[2])
		rl.omni_range   = float(lit[3])
		rl.position     = _path_world_pos(float(lit[0]), ramp_x, float(lit[1]))
		gates_root.add_child(rl)


	# ── 8. Gate culling for WJ section ───────────────────────────────────────
	var first_wj_z:    float = active_zs[0]
	var desc_zone_end: float = slide_end_z
	# The ramp is one lane wide over a void and locks jumping until 4 m past its
	# foot, so a gate just past the bottom could not be made: a lane gate there
	# would need him off the ramp before it ends, a jump gate a jump the lock
	# refuses. Hide those too — a short, clean landing before the chart resumes.
	var cull_end: float = slide_end_z + maxf(4.0 + gate_depth, player.forward_speed * 0.45)
	for gi in range(gate_nodes.size()):
		var gz:    float  = gate_world_zs[gi]
		var act:   String = String(runner_plan[gi].get("action", ""))
		var is_wj: bool   = act == "wall_left" or act == "wall_right"
		var should_cull: bool = false
		if gz >= z_section_start and gz < first_wj_z:
			should_cull = false        # approach zone — keep setup gates
		elif gz >= first_wj_z and gz < elev_start_z:
			should_cull = not is_wj    # climbing void — only WJ gates visible
		elif gz >= elev_start_z and gz < cull_end:
			should_cull = not is_wj    # elevated floor + descent + landing — clean cooldown
		if should_cull:
			gate_nodes[gi].set_meta("wj_culled", true)   # never shown, not even in a replay
			gate_nodes[gi].visible = false
			gate_nodes[gi].process_mode = Node.PROCESS_MODE_DISABLED
			if gi < gate_judged.size():
				gate_judged[gi] = true
				gate_success[gi] = true

	# ── 9. Refine zone bounds + record floor-resume point ────────────────────
	_wj_zone_start_z    = z_section_start
	_wj_zone_end_z      = desc_zone_end + 8.0
	_wj_ground_resume_z = slide_end_z


# Spawns a flat StaticBody3D floor rectangle along the path.
# z_start / length are PATH distances; height = top surface Y above track (0 = level).
func _spawn_floor_segment(z_start: float, length: float, height: float, color: Color, with_mesh: bool = true) -> void:
	var tw:    float = _track_full_width()
	var thick: float = 0.30
	var cy:    float = height - thick * 0.5

	# If path hasn't been built yet (called during wall-jump section spawn), fall
	# back to the straight world-Z placement so the WJ void floor still lands correctly.
	if _track_segs.is_empty():
		var body: StaticBody3D = StaticBody3D.new()
		body.position = Vector3(0.0, cy, z_start + length * 0.5)
		gates_root.add_child(body)
		var col_shape: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(tw, thick, length)
		col_shape.shape = box
		body.add_child(col_shape)
		if with_mesh:
			body.add_child(_pieces.box_mesh(Vector3(tw, thick, length), color))
		return

	# Walk path segments and spawn one box per intersecting segment
	for seg_var in _track_segs:
		var seg: TrackSeg = seg_var as TrackSeg
		var overlap_start: float = maxf(z_start,        seg.path_start)
		var overlap_end:   float = minf(z_start + length, seg.path_end())
		var seg_len: float = overlap_end - overlap_start
		if seg_len <= 0.0:
			continue

		var seg_mid: Vector3 = seg.origin + seg.direction * (overlap_start - seg.path_start + seg_len * 0.5)
		seg_mid.y = cy

		var body: StaticBody3D = StaticBody3D.new()
		body.position = seg_mid
		body.rotation_degrees.y = rad_to_deg(atan2(seg.direction.x, seg.direction.z))
		gates_root.add_child(body)

		var col_shape: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(tw, thick, seg_len)
		col_shape.shape = box
		body.add_child(col_shape)
		if with_mesh:
			body.add_child(_pieces.box_mesh(Vector3(tw, thick, seg_len), color))


func _add_gate_judge_area(root: Node3D, gate_index: int, action: String, safe_lane: int) -> void:
	# Wall jump gates are judged continuously by _judge_passed_unhit_gates_by_position
	# (they need a per-frame check, not a one-shot body_entered signal).
	# Smash gates are judged by the mash (SmashGate), at the moment of impact.
	if action == "wall_left" or action == "wall_right" or action == "smash":
		return

	var area: Area3D = Area3D.new()
	area.name = "JudgeArea"
	area.monitoring = true
	area.monitorable = true

	var shape_node: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	var tw: float = _track_full_width()

	var x: float
	var y: float
	var size: Vector3

	match action:
		"left", "right":
			# Lane-specific standing corridor
			x    = player.lane_xs[safe_lane]
			y    = 1.25
			size = Vector3(lane_blocker_width * 0.72, 2.4, gate_depth + 0.95)

		"jump":
			# Full-width zone above the barrier — any lane, must be in the air
			x    = 0.0
			y    = jump_hurdle_height + 0.80
			size = Vector3(tw, 1.20, gate_depth + 0.95)

		"slide":
			# Full-width low zone below the beam — any lane, must be crouching
			x    = 0.0
			y    = 0.50
			size = Vector3(tw, 0.80, gate_depth + 0.95)

		_:
			x    = player.lane_xs[safe_lane]
			y    = 1.25
			size = Vector3(lane_blocker_width * 0.72, 2.4, gate_depth + 0.95)

	shape.size = size
	shape_node.shape = shape
	shape_node.position = Vector3(x, y, 0.0)

	area.add_child(shape_node)
	root.add_child(area)

	area.body_entered.connect(Callable(self, "_on_gate_judge_area_body_entered").bind(gate_index))


func _on_gate_judge_area_body_entered(body: Node, gate_index: int) -> void:
	if gate_index < 0 or gate_index >= gate_judged.size():
		return
	if gate_judged[gate_index]:
		return
	if body != player:
		return

	var action: String = String(runner_plan[gate_index].get("action", ""))

	# Both jump and slide gates require the matching physical state.
	if action == "jump"  and not player.is_airborne():
		return
	if action == "slide" and not player.is_sliding():
		return

	gate_judged[gate_index] = true
	gate_success[gate_index] = true
	_mark_gate_result(gate_index, true)


func _judge_passed_unhit_gates_by_position() -> void:
	var player_z: float = _player_path_dist   # path distance, not world Z

	# Advance the lower-bound cursor past consecutive already-judged gates
	while _judge_index < gate_judged.size() and gate_judged[_judge_index]:
		_judge_index += 1

	for i in range(_judge_index, gate_nodes.size()):
		if i >= gate_judged.size():
			break
		if gate_judged[i]:
			continue

		var gate_z: float        = gate_world_zs[i]

		# Gates are sorted by Z — once we're more than 30 m ahead, nothing
		# further back matters this frame.
		if gate_z > player_z + 30.0:
			break

		var entry: Dictionary    = runner_plan[i]
		var action: String       = gate_actions[i]
		var safe_lane: int       = int(entry.get("post_lane", 1))

		# Smash gates are judged by the mash at the moment of impact (SmashGate
		# calls _on_smash_resolved), never by where he is standing.
		if action == "smash":
			continue

		# ── Wall jump: land-based scoring ────────────────────────────────────
		# Hit = player is standing on any surface at or past the gate Z.
		# This covers both the approach platform (first gate) and elevated
		# platforms (subsequent gates). No timing window, no button required —
		# if you're on the floor there, you made it.
		# Miss = fell and never landed; fires very late so real-world death
		# from health loss handles it naturally first.
		if action == "wall_left" or action == "wall_right":
			if player.is_on_floor() and player_z >= gate_z - 7.0:
				gate_judged[i] = true
				gate_success[i] = true
				_mark_gate_result(i, true)
				# First successful wall-jump landing activates the score bonus
				if not _wj_mult_active:
					_activate_wj_bonus()
				continue
			if player_z > gate_z + 18.0:        # well past — never landed
				gate_judged[i] = true
				gate_success[i] = false
				_mark_gate_result(i, false)
			continue   # never fall through to the standard miss check below

		# ── Charge-tunnel skip: player is free-sliding through a drop buildup ──
		# They can't act on normal gates while threading hoops; auto-pass silently.
		# Only gates INSIDE the tunnel: this loop looks up to 30 m ahead, so without
		# the bound the first few gates after the drop were skipped too (never
		# counted as a hit or a miss) just because the slide had not ended yet.
		if player.is_charge_sliding() and gate_z < _charge_seg_end_pd:
			gate_judged[i] = true
			gate_success[i] = false
			if i < gate_nodes.size() and is_instance_valid(gate_nodes[i]):
				gate_nodes[i].visible = false
			continue

		# ── Grind skip: player is riding the rail through a rap segment ────────
		# The player traded gate income for spark income — skip judgment silently.
		if player.is_grinding() and _is_in_rap_segment(gate_z / player.forward_speed):
			gate_judged[i] = true
			gate_success[i] = false   # not a hit; not a miss — invisible skip
			# Hide the gate immediately so it doesn't show as a miss flash
			if i < gate_nodes.size() and is_instance_valid(gate_nodes[i]):
				gate_nodes[i].visible = false
			continue

		# ── Per-frame success check (works reliably on all path segments) ─────
		# Area3D body_entered can miss after a 90° path rotation because the
		# physics transform sync and the process-rate miss-check race each other.
		# We instead check directly: if the player is in the gate's depth window
		# AND in the correct physical state, count it as a hit immediately.
		if player_z >= gate_z - gate_depth * 0.45 * _mod_window and player_z <= gate_z + gate_depth * 0.45 * _mod_window:
			var passed: bool = false
			match action:
				"jump":
					passed = player.is_airborne()
				"slide":
					passed = player.is_sliding()
				_:   # "left", "right" — check lateral proximity to safe lane
					if not _track_segs.is_empty():
						var cs: TrackSeg   = _track_segs[_last_seg_idx] as TrackSeg
						var seg_ctr: Vector3 = cs.origin + cs.direction * (_player_path_dist - cs.path_start)
						var cur_lat: float   = (player.global_position - seg_ctr).dot(cs.right)
						passed = abs(cur_lat - player.lane_xs[safe_lane]) < lane_blocker_width * 0.55 * _mod_window
			if passed:
				gate_judged[i] = true
				gate_success[i] = true
				_mark_gate_result(i, true)
			continue   # still inside the window — do not fire miss yet

		# ── Standard miss (non-wall-jump gates only) ───────────────────────
		# Once the player is clearly past the gate and never triggered it, miss.
		if player_z > gate_z + (gate_depth * maxf(0.65, 0.45 * _mod_window + 0.2)):
			gate_judged[i] = true
			gate_success[i] = false
			_check_near_miss(i, entry, action)
			_mark_gate_result(i, false)


# ── SFX ──────────────────────────────────────────────────────────────────────

func _build_miss_sfx() -> void:
	# MISS — two detuned low tones (85 Hz + 112 Hz) that beat against each other,
	# giving a dissonant "thunk/buzz" — clearly negative, not too harsh.
	var sr: int  = 22050
	var n:  int  = int(0.26 * sr)
	var data: PackedByteArray = PackedByteArray(); data.resize(n * 2)
	var p1: float = 0.0; var p2: float = 0.0
	for i in range(n):
		var t:   float = float(i) / float(n)
		var env: float = (1.0 - t) * (1.0 - t) * 0.92   # quadratic decay = thumpy
		p1 += 85.0  / float(sr)
		p2 += 112.0 / float(sr)   # detuned ~minor-third = dissonant
		var sample: float = (sin(p1 * TAU) * 0.58 + sin(p2 * TAU) * 0.42) * env
		var s: int = int(clamp(sample, -1.0, 1.0) * 32767.0)
		data[i * 2]     = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.data = data; wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sr; wav.stereo = false
	_sfx_miss = AudioStreamPlayer.new()
	_sfx_miss.stream    = wav
	_sfx_miss.volume_db = -5.0
	_sfx_miss.bus       = "SFX"
	add_child(_sfx_miss)


# ── Near-miss system ─────────────────────────────────────────────────────────
# Detects when the player "almost" made it and awards a small score bonus.

func _check_near_miss(idx: int, entry: Dictionary, action: String) -> void:
	if player == null:
		return
	var is_near: bool = false

	match action:
		"left", "right":
			# Near if player is in the adjacent lane to the target.
			# Key is "post_lane" — the plan builder never writes "safe_lane", so the
			# old lookup silently fell back to 1 and measured every lane gate against
			# the centre lane. And the comparison is against the TRACK-RELATIVE
			# lateral, not world X: past the first 90° turn, X has nothing to do with
			# which lane the player is in.
			var safe_lane: int   = int(entry.get("post_lane", 1))
			var target_x:  float = player.lane_xs[clamp(safe_lane, 0, player.lane_xs.size() - 1)]
			var lane_gap:  float = 2.4   # spacing between lanes
			var cur_lat:   float = 0.0
			if not _track_segs.is_empty():
				var cs: TrackSeg = _track_segs[_last_seg_idx] as TrackSeg
				var seg_ctr: Vector3 = cs.origin + cs.direction * (_player_path_dist - cs.path_start)
				cur_lat = (player.global_position - seg_ctr).dot(cs.right)
			is_near = abs(cur_lat - target_x) < lane_gap * 1.8
		"jump":
			# Near if the player made any upward movement (was at least trying to jump)
			is_near = player.velocity.y > 1.0 or not player.is_on_floor()
		"slide":
			# Near if the player recently started a slide (slide_timer close to max)
			is_near = player.slide_timer > 0.0

	if is_near:
		_award_near_miss(idx)


func _award_near_miss(_idx: int) -> void:
	# Award a flat 25-point bonus (intentionally small, not multiplier-scaled)
	_score += 50
	_update_hud_score()
	if _flair != null:
		_flair.on_near_miss(_idx)

	# Reuse the same HUD root that streak milestones use
	if _hud_flash == null:
		return
	var root: Control = _hud_flash.get_parent() as Control
	if root == null:
		return

	var lbl := Label.new()
	lbl.text = "NEAR"
	lbl.add_theme_font_override("font", UiStyle.display(900, 4.0))
	lbl.add_theme_font_size_override("font_size", 30)
	lbl.add_theme_color_override("font_color", UiStyle.GOLD)
	lbl.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.65))
	lbl.add_theme_constant_override("outline_size", 6)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.set_anchors_preset(Control.PRESET_CENTER)
	lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	lbl.grow_vertical   = Control.GROW_DIRECTION_BOTH
	lbl.offset_top      = 60    # slightly below center so it doesn't clash with streak labels
	lbl.offset_bottom   = 60 + 38
	lbl.mouse_filter    = Control.MOUSE_FILTER_IGNORE
	lbl.modulate.a      = 0.0
	root.add_child(lbl)

	var tw := create_tween()
	tw.tween_property(lbl, "modulate:a", 1.0, 0.08)
	tw.tween_property(lbl, "modulate", Color(1.4, 1.2, 0.3, 1.0), 0.08)
	tw.tween_property(lbl, "modulate", Color(1.0, 0.82, 0.10, 1.0), 0.10)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.28)
	tw.tween_callback(lbl.queue_free)


# ── HUD ──────────────────────────────────────────────────────────────────────

func _create_hud() -> void:
	_hud = GameHud.new()
	add_child(_hud)
	# The pause menu, death screen, results panel and dev toast all locate their
	# parent Control via _hud_flash.get_parent(); keeping this pointed at the
	# HUD's own flash rect leaves those seven call sites working unchanged.
	_hud_flash = _hud.flash_rect

	_hud.set_lyric_font(_lyric_font)
	_hud.set_chrome_phase(_hud_rainbow_hue)
	_hud.set_lives(Run.song_lives, GameConfig.lives_per_song)
	_hud.set_health(_health_pct)
	_update_hud_score()


# ════════════════════════════════════════════════════════════════════════════
# RAP / GRIND-RAIL SYSTEM
# ════════════════════════════════════════════════════════════════════════════

# Drives the lyric row each frame: picks the active line, reveals rap words as their times
# pass (sentence lines appear whole), positions at bottom-centre, and fades out at end.
func _update_lyrics(t_s: float) -> void:
	if _hud == null or _lyrics.is_empty():
		return
	# Monotonic cursor instead of a full rescan. This used to walk EVERY lyric
	# line every frame (and deliberately kept the last match rather than
	# breaking), so a song with a hundred lines paid a hundred dictionary
	# lookups per frame for a value that changes a few times a minute. Song
	# time only moves forward, so lines that have fully expired never need
	# looking at again. Same "last overlapping line wins" result.
	while _lyrics_scan_idx + 1 < _lyrics.size() 			and t_s >= float(_lyrics[_lyrics_scan_idx]["t_end"]) + _LYRICS_HOLD_S:
		_lyrics_scan_idx += 1

	var idx: int = -1
	for i in range(_lyrics_scan_idx, _lyrics.size()):
		var e: Dictionary = _lyrics[i]
		if t_s < float(e["t_start"]) - 0.05:
			break   # lines are time-sorted — nothing later can be active yet
		if t_s < float(e["t_end"]) + _LYRICS_HOLD_S:
			idx = i
	if idx != _lyrics_active_idx:
		_lyrics_active_idx = idx
		_lyrics_revealed = 0
		_hud.lyrics_begin_line()
	if idx < 0:
		_hud.lyrics_visible(false)
		return
	_hud.lyrics_visible(true)

	var cur: Dictionary = _lyrics[idx]
	if String(cur["mode"]) == "rap":
		var words: Array = cur["words"]
		while _lyrics_revealed < words.size() and t_s >= float(words[_lyrics_revealed]["t"]):
			# Karaoke wipe runs for as long as this word actually holds — up to
			# the next word's onset, or the end of the line for the last one.
			var w_t: float = float(words[_lyrics_revealed]["t"])
			var w_end: float = float(words[_lyrics_revealed + 1]["t"]) 				if _lyrics_revealed + 1 < words.size() else float(cur["t_end"])
			_hud.lyrics_add_word(
				String(words[_lyrics_revealed]["w"]),
				_LYRIC_COLORS[_lyrics_revealed % _LYRIC_COLORS.size()],
				0.0,
				clampf(w_end - w_t, 0.10, 0.85))
			_lyrics_revealed += 1
	elif _lyrics_revealed == 0:
		# Sung lines arrive whole; split so each word gets its own colour, and
		# stagger them in so the line still reads left to right.
		var word_list := String(cur["text"]).split(" ", false)
		var span: float = maxf(float(cur["t_end"]) - float(cur["t_start"]), 0.4)
		var per: float = span / float(maxi(word_list.size(), 1))
		for wi: int in range(word_list.size()):
			_hud.lyrics_add_word(
				word_list[wi],
				_LYRIC_COLORS[wi % _LYRIC_COLORS.size()],
				float(wi) * 0.07,
				clampf(per, 0.12, 0.60))
		_lyrics_revealed = maxi(1, word_list.size())

	# Fade out as the line hold ends.
	var fade_end: float = float(cur["t_end"]) + _LYRICS_HOLD_S
	_hud.lyrics_set_alpha(clampf((fade_end - t_s) / 0.4, 0.0, 1.0))


# Spawns one word into the lyric row. color_idx drives the rainbow cycle; delay lets
# line-mode words stagger in. Words fly up, elastic-bounce, then idle-float.
# (Word spawning, wrapping, the karaoke wipe and the idle float now live in
# GameHud.lyrics_add_word — see scripts/ui/GameHud.gd.)


# Parses the optional "lyrics" array from the chart. Two entry shapes:
#   rap  → {"mode":"rap","words":[{"t":sec,"w":"word"}, …]}   (per-word timing)
#   line → {"mode":"line","t":sec,"text":"whole sentence"}    (sung — shown all at once)
func _parse_lyrics(d: Dictionary) -> void:
	_lyrics.clear()
	_lyrics_active_idx = -1
	_lyrics_scan_idx   = 0
	var raw: Variant = d.get("lyrics", [])
	if not (raw is Array):
		return
	for item in (raw as Array):
		if not (item is Dictionary):
			continue
		var it: Dictionary = item
		var mode: String = String(it.get("mode", "line"))
		if mode == "rap" and it.get("words") is Array:
			var words: Array = []
			for w in (it.get("words") as Array):
				if w is Dictionary:
					words.append({"t": float((w as Dictionary).get("t", 0.0)), "w": String((w as Dictionary).get("w", ""))})
			if words.is_empty():
				continue
			words.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
			var txt: String = ""
			for w2 in words:
				txt += (" " if txt != "" else "") + String(w2["w"])
			_lyrics.append({
				"mode": "rap", "words": words, "text": txt,
				"t_start": float(words[0]["t"]), "t_end": float(words[words.size() - 1]["t"]),
			})
		else:
			var t0: float = float(it.get("t", 0.0))
			var t1: float = float(it.get("t_end", t0))   # optional stop; ≤ start → falls back to hold
			_lyrics.append({
				"mode": "line", "words": [], "text": String(it.get("text", "")),
				"t_start": t0, "t_end": maxf(t0, t1),
			})
	_lyrics.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t_start"]) < float(b["t_start"]))


func _parse_rap_data(d: Dictionary) -> void:
	_rap_segs.clear()
	_rap_taps_t.clear()
	_rap_tap_pds.clear()

	# ── Segments ──────────────────────────────────────────────────────────────
	var raw_segs: Variant = d.get("rap_segments", [])
	if raw_segs is Array:
		for s in (raw_segs as Array):
			if s is Dictionary:
				var sd: Dictionary = s
				var st: float = float(sd.get("start_t", 0.0))
				var et: float = float(sd.get("end_t",   0.0))
				if et > st:
					var seg: Dictionary = {"start_t": st, "end_t": et}
					# Optional authored rail trick + exact-control overrides. Absent → the
					# grind rolls a random trick per the run seed (unchanged for other levels).
					if sd.has("trick"):
						seg["trick"] = String(sd.get("trick", ""))
					for k in ["height", "lat", "turns"]:
						if sd.has(k):
							seg[k] = float(sd.get(k, 0.0))
					_rap_segs.append(seg)

	if _rap_segs.is_empty():
		return   # no rap data — grind system will be inactive

	# ── Manual taps ───────────────────────────────────────────────────────────
	var raw_taps: Variant = d.get("rap_taps", [])
	if raw_taps is Array:
		for tap in (raw_taps as Array):
			_rap_taps_t.append(float(tap))

	# ── Auto-subdivision fallback ─────────────────────────────────────────────
	# If the chart has no manual taps, subdivide each segment at 8th-note intervals.
	# The player won't notice the difference unless they've memorised the song.
	if _rap_taps_t.is_empty():
		var subdiv: float = maxf(0.08, _runner_avg_beat_s * 0.5)
		for seg in _rap_segs:
			var t:  float = float(seg.get("start_t", 0.0))
			var et: float = float(seg.get("end_t",   0.0))
			while t <= et + 0.001:
				_rap_taps_t.append(t)
				t += subdiv

	_rap_taps_t.sort()

	# Convert to path distances once here — used every frame during the run
	for tt in _rap_taps_t:
		_rap_tap_pds.append(tt * player.forward_speed)


## Reads the chart's "drop_buildups" markers (charge-tunnel sections). Absent → the
## charge system stays dormant (every other level is unchanged).
func _parse_drop_buildups(d: Dictionary) -> void:
	_drop_buildups.clear()
	var raw: Variant = d.get("drop_buildups", [])
	if raw is Array:
		for s in (raw as Array):
			if s is Dictionary:
				var sd: Dictionary = s
				var st: float = float(sd.get("start_t", 0.0))
				var et: float = float(sd.get("end_t",   0.0))
				if et > st:
					_drop_buildups.append({"start_t": st, "end_t": et})
	_drop_buildups.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start_t", 0.0)) < float(b.get("start_t", 0.0)))

func _parse_electric_zones(d: Dictionary) -> void:
	_electric_zones.clear()
	var raw: Variant = d.get("electric_zones", [])
	if raw is Array:
		for s in (raw as Array):
			if s is Dictionary:
				var sd: Dictionary = s
				var st: float = float(sd.get("start_t", 0.0))
				var et: float = float(sd.get("end_t",   0.0))
				if et > st:
					_electric_zones.append({"start_t": st, "end_t": et})
	_electric_zones.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start_t", 0.0)) < float(b.get("start_t", 0.0)))
	# Backward compat: old maps with "theme": "electric" → treat whole song as electric
	if _electric_zones.is_empty():
		var legacy: String = String(d.get("theme", "city")).strip_edges()
		if legacy == "electric":
			_electric_zones.append({"start_t": 0.0, "end_t": 99999.0})
	# DEVTOOLS — "whole song electric" from the testing console. Remove with it.
	# Starts a few seconds in so the blackout's arrival can still be seen.
	if DevTools.all_electric or String(_mod("sight")) == "blackout":
		_electric_zones.clear()
		_electric_zones.append({"start_t": 3.0, "end_t": 99999.0})


## Returns true if the given song-time (seconds) falls inside any rap segment.
func _is_in_rap_segment(t_s: float) -> bool:
	for seg in _rap_segs:
		if t_s >= float(seg.get("start_t", 0.0)) and t_s <= float(seg.get("end_t", 0.0)):
			return true
	return false


# ════════════════════════════════════════════════════════════════════════════
# Charge tunnel — drop-buildup hoop threading → ×100 multiplier window
# ════════════════════════════════════════════════════════════════════════════

## The lane nearest where a buildup's weave ends — where he comes out of the
## tunnel if he followed it, and the lane the free-slide hands him back to.
func _charge_exit_lane(seg: Dictionary) -> int:
	var run_m: float = (float(seg.get("end_t", 0.0)) - float(seg.get("start_t", 0.0))) * player.forward_speed
	var gx: float = sin(run_m * _CHARGE_WEAVE_FREQ) * _CHARGE_WEAVE_AMP
	var best_i: int = 0
	var best_d: float = INF
	for i in range(player.lane_xs.size()):
		var dd: float = absf(player.lane_xs[i] - gx)
		if dd < best_d:
			best_d = dd
			best_i = i
	return best_i


## The first gate after a charge tunnel is on the lane the weave ends in. He
## spends the whole buildup steering freely, so a gate on any other lane right
## at the drop could only be reacted to, never lined up for — same rule as the
## middle-lane gate after a smash. Wall-jump and smash entries keep their own.
func _force_charge_exit_lanes() -> void:
	for seg: Dictionary in _drop_buildups:
		var et: float = float(seg.get("end_t", 0.0))
		var lane: int = _charge_exit_lane(seg)
		for e: Dictionary in runner_plan:
			if float(e.get("t", 0.0)) < et:
				continue
			var act: String = String(e.get("action", ""))
			if act.begins_with("wall") or act == "smash":
				break
			e["pre_lane"] = lane
			e["post_lane"] = lane
			break


## Lateral offset (metres from track centre) of the hoop opening at a path distance.
## A smooth side-to-side weave the player must follow to keep threading hoops.
func _gap_curve_x(pd: float) -> float:
	return sin((pd - _charge_seg_start_pd) * _CHARGE_WEAVE_FREQ) * _CHARGE_WEAVE_AMP


## Manages the post-WJ descent each frame — which is now just the jump lock.
##
## There used to be a wrong-lane shock here (combo break + 8 % health + flash,
## once per 1.5 s) because the descent was three ramps with two of them
## electrified. It is a single ramp over open void now, so there is no wrong
## lane left to stand on: miss the ramp and you fall, which the y < -12 check in
## _process turns into a normal death. Nothing to police per-frame.
func _update_wj_slide(_delta: float) -> void:
	if _wj_slide_start_z < 0.0 or player == null:
		return

	var pz: float = _player_path_dist
	var should_slide: bool = pz >= _wj_slide_start_z and pz < _wj_slide_end_z + 4.0

	# Spark visibility and misses have to run EVERY frame while engaged, not only
	# on the edge — the early-out below fires as soon as the state stops changing.
	if _wj_slide_engaged:
		_update_descent_sparks()

	if should_slide == _wj_slide_engaged:
		return
	_wj_slide_engaged = should_slide
	player.set_wj_descent(should_slide)
	if not should_slide:
		# Off the bottom. Anything still uncaught is behind him and must not be able
		# to break a combo later in the song.
		_clear_descent_sparks()


## Frees the ramp's spark orbs and empties the parallel arrays. Safe to call when
## there are none — it runs once per WJ zone build and once on leaving the ramp.
func _clear_descent_sparks() -> void:
	for sn: Node3D in _desc_spark_nodes:
		if is_instance_valid(sn):
			sn.queue_free()
	_desc_spark_nodes.clear()
	_desc_spark_caught.clear()
	_desc_spark_pds.clear()


## Shows the orbs as he comes down the deck and retires the ones he rode past.
## Mirrors _update_spark_visibility() + _check_missed_sparks() for the rail, but a
## descent miss costs the COMBO rather than dropping him off anything — there is
## nothing to fall off here that is not already a death.
func _update_descent_sparks() -> void:
	if _desc_spark_nodes.is_empty():
		return
	var pd:          float = _player_path_dist
	var behind_m:    float = judge_window_s * player.forward_speed
	var miss_thresh: float = judge_window_s * player.forward_speed * 1.6
	for i: int in range(_desc_spark_nodes.size()):
		if _desc_spark_caught[i]:
			continue
		var spd:   float = _desc_spark_pds[i]
		var ahead: float = spd - pd
		if is_instance_valid(_desc_spark_nodes[i]):
			_desc_spark_nodes[i].visible = ahead >= -behind_m and ahead <= _GRIND_PREVIEW_M
		if pd > spd + miss_thresh:
			_desc_spark_caught[i] = true
			if is_instance_valid(_desc_spark_nodes[i]):
				_desc_spark_nodes[i].visible = false
			_miss_descent_spark()


## A spark rode past untapped.
func _miss_descent_spark() -> void:
	if not descent_miss_breaks_combo:
		return
	# The OVERDRIVE window protects the combo everywhere else it can be lost, so it
	# protects it here too — otherwise the ×100 payoff would have one lane in the
	# song where it silently does not apply.
	if _charge_mult_timer > 0.0:
		return
	_combo = 0
	if descent_miss_health > 0.0 and not dev_no_death:
		_health_pct = clampf(_health_pct - descent_miss_health, 0.0, 1.0)
		_update_hud_health()
		if _health_pct <= 0.0:
			_trigger_death()
			return
	_world_vitality = clampf(_world_vitality - 0.06, 0.0, 1.0)
	_update_hud_score()
	_hud_flash_color(Color(1.00, 0.10, 0.10, 0.12), 0.26)
	if _hud != null:
		_hud.combo_flash(Color(1.0, 0.15, 0.15, 1.0), 0.05, 0.18)
	if _sfx_miss != null:
		_sfx_miss.stop()
		_sfx_miss.play()


## Jump tapped (with the grind trigger held) on the ramp. Same nearest-spark
## search the rail uses, against the descent's own list.
func _on_descent_tap() -> void:
	if _desc_spark_nodes.is_empty() or not _wj_slide_engaged:
		return
	var pd:       float = _player_path_dist
	var best_idx: int   = -1
	var best_d:   float = judge_window_s * player.forward_speed * 1.5
	for i: int in range(_desc_spark_nodes.size()):
		if _desc_spark_caught[i]:
			continue
		var d: float = absf(_desc_spark_pds[i] - pd)
		if d < best_d:
			best_d   = d
			best_idx = i
	if best_idx >= 0:
		_catch_descent_spark(best_idx)


func _catch_descent_spark(idx: int) -> void:
	_desc_spark_caught[idx] = true
	var pts: int = descent_spark_score * _score_multiplier()
	_score    += pts
	_combo    += 1
	_max_combo = maxi(_max_combo, _combo)
	_update_hud_score()

	# The character pumps on the beat, so the catch is visible on HIM and not only
	# in the HUD — the ramp is the one stretch where the camera has nothing else
	# to look at.
	player.descent_pump()

	if is_instance_valid(_desc_spark_nodes[idx]):
		var sn: Node3D = _desc_spark_nodes[idx]
		_spawn_score_popup(sn.global_position, pts, 1)
		sn.visible = true
		var tw := create_tween()
		tw.tween_property(sn, "scale", Vector3(2.8, 2.8, 2.8), 0.07)
		tw.tween_property(sn, "scale", Vector3(0.0, 0.0, 0.0), 0.11)
		tw.tween_callback(sn.queue_free)
		_desc_spark_nodes[idx] = null

	if _hud != null and _combo >= 2:
		_hud.combo_flash(Color(0.4, 1.5, 1.5, 1.0), 0.05, 0.12)
	if _combo in STREAK_MILESTONES:
		_show_streak_milestone(_combo)


func _update_charge_tunnel(t_s: float, delta: float) -> void:
	if _drop_buildups.is_empty():
		return

	# Active buildup = the one whose [start-lead, end) window holds now. The window ends
	# exactly at end_t (the drop) so the tunnel tears down on the downbeat.
	var cur: Dictionary = {}
	for seg in _drop_buildups:
		var st: float = float(seg.get("start_t", 0.0))
		var et: float = float(seg.get("end_t",   0.0))
		if t_s >= st - _CHARGE_LEAD_S and t_s < et:
			cur = seg
			break

	if cur.is_empty():
		# Past the drop (or between buildups): resolve the payoff once, then tear down.
		if _charge_active:
			if _charge_building and not _charge_finalized:
				_charge_finalized = true
				_finalize_charge(t_s)
			_despawn_charge_tunnel()
		return

	if not _charge_active:
		_spawn_charge_tunnel(cur)

	# Enter the buildup proper at start_t: hand the player to free-slide.
	var st2: float = float(cur.get("start_t", 0.0))
	if t_s >= st2 and not _charge_building:
		_charge_building = true
		player.set_charge_slide(true, _CHARGE_WEAVE_AMP + _CHARGE_GAP_RADIUS + 0.6, 7.0)

	if _charge_building:
		var pd:       float = _player_path_dist
		var holding:  bool  = player.grind_held()
		var target_x: float = _gap_curve_x(pd)
		var aligned:  bool  = absf(player.charge_lateral() - target_x) < _CHARGE_GAP_RADIUS

		if not holding:
			_charge = maxf(0.0, _charge - _CHARGE_LETGO_BLEED * delta)   # let go early = fizzle
		elif aligned:
			_charge = minf(1.0, _charge + _CHARGE_FILL_RATE * delta)     # threading cleanly
		else:
			_charge = maxf(0.0, _charge - _CHARGE_CLIP_BLEED * delta)    # clipping the rim

		# Remember the song-time of each hold→release edge — used for drop-timing on release.
		if _charge_last_held and not holding:
			_charge_release_t = t_s
		_charge_last_held = holding

	_update_charge_hud()


func _spawn_charge_tunnel(seg: Dictionary) -> void:
	_charge_active       = true
	_charge_building     = false
	_charge_finalized    = false
	_charge              = 0.0
	_charge_release_t    = -1.0
	_charge_last_held    = false
	_charge_seg          = seg
	_charge_seg_start_pd = float(seg.get("start_t", 0.0)) * player.forward_speed
	_charge_seg_end_pd   = float(seg.get("end_t",   0.0)) * player.forward_speed

	_charge_root      = Node3D.new()
	_charge_root.name = "ChargeTunnel"
	gates_root.add_child(_charge_root)

	# Authored Blender hoops ("charge_hoop") replace the procedural torus.
	# Uniform scale keeps the authored opening exactly at the game's 1.15 m
	# alignment tolerance, whatever size the piece was modelled at.
	var hoop_entry: Dictionary = (_piece_lib.first_of("charge_hoop") if _piece_lib != null else {})
	var hoop_scale: float = 1.0
	if not hoop_entry.is_empty():
		hoop_scale = _CHARGE_GAP_RADIUS / maxf(0.05, float(hoop_entry.params.get("gap", 1.15)))

	# One shared ring mesh; the opening is the torus hole, centred on the weave curve.
	var ring := TorusMesh.new()
	ring.inner_radius  = _CHARGE_GAP_RADIUS
	ring.outer_radius  = _CHARGE_GAP_RADIUS + 0.16
	ring.rings         = 40   # round, not an octagon, now the hoops are lit up
	ring.ring_segments = 10

	var pd:  float = _charge_seg_start_pd
	var idx: int   = 0
	while pd <= _charge_seg_end_pd:
		var gx: float = _gap_curve_x(pd)
		var pivot := Node3D.new()
		pivot.position           = _path_world_pos(pd, gx, _CHARGE_HEIGHT)
		pivot.rotation_degrees.y = _path_y_rot_at(pd)
		_charge_root.add_child(pivot)

		if not hoop_entry.is_empty():
			var h_inst: Node3D = _piece_lib.instance(hoop_entry)
			h_inst.rotation_degrees.y = 180.0
			h_inst.scale = Vector3.ONE * hoop_scale
			pivot.add_child(h_inst)
		else:
			var hoop := MeshInstance3D.new()
			hoop.mesh = ring
			hoop.rotation_degrees.x = 90.0   # stand the donut up so the hole faces along the path
			var col: Color = Color.from_hsv(0.55 + 0.10 * sin(float(idx) * 0.5), 0.70, 1.00)
			var mat := StandardMaterial3D.new()
			mat.albedo_color                = col
			mat.emission_enabled            = true
			mat.emission                    = col
			mat.emission_energy_multiplier  = 2.2
			hoop.material_override = mat
			pivot.add_child(hoop)

		idx += 1
		pd  += _CHARGE_HOOP_SPACING

	if _charge_cinema != null:
		_charge_cinema.on_spawn(_charge_root, _charge_seg_start_pd, _CHARGE_HOOP_SPACING, _CHARGE_GAP_RADIUS)
	_update_charge_hud()


func _despawn_charge_tunnel() -> void:
	if _charge_root != null and is_instance_valid(_charge_root):
		# Kept (hidden) rather than freed, so the results replay can show it.
		if _replay != null:
			_replay.keep_tunnel(_charge_root, _charge_seg_start_pd, _CHARGE_HOOP_SPACING)
		else:
			_charge_root.queue_free()
	_charge_root     = null
	_charge_active   = false
	if _charge_cinema != null:
		_charge_cinema.on_despawn()
	_charge_building = false
	if player != null:
		player.set_charge_slide(false)
	if _hud != null:
		_hud.set_charge(0.0, "", false)


## Cash in the charge on the drop. Final fill = charge × release-timing quality; a high
## enough fill snaps the multiplier to ×100 for a window whose LENGTH scales with the fill.
func _finalize_charge(t_s: float) -> void:
	var et: float = float(_charge_seg.get("end_t", t_s))

	# Release timing: best when the player let go right on the drop downbeat. Still holding
	# at the drop = never popped it → partial. Released within the window → scaled by how
	# close. Released long before → ~0 (and the charge already bled away anyway).
	var timing: float
	if _charge_last_held:
		timing = 0.5
	elif _charge_release_t >= 0.0:
		timing = clampf(1.0 - absf(_charge_release_t - et) / _CHARGE_REL_WIN_S, 0.0, 1.0)
	else:
		timing = 0.0

	var fill: float = _charge * lerpf(0.45, 1.0, timing)
	_sec_add("charge", clampf(fill, 0.0, 1.0))

	player.set_charge_slide(false)   # hand back to lane play for the drop

	if fill >= _CHARGE_MIN_FILL:
		_charge_mult_timer = lerpf(_CHARGE_MULT_MIN_S, _CHARGE_MULT_MAX_S, clampf(fill, 0.0, 1.0))
		_charge_mult_total = _charge_mult_timer
		_hud_flash_color(Color(0.30, 0.85, 1.00, 0.26), 0.55)
		# The ×100 window is the biggest payoff in the run, so it gets the top
		# tier of banner — the same treatment a ×200 streak earns.
		_show_grind_banner("⚡  ×%d  OVERDRIVE  (%.1fs)" % [_CHARGE_MULT_VALUE, _charge_mult_timer],
			Color(0.40, 0.90, 1.00), 0.85)
		_shake_camera()
		if _charge_cinema != null:
			_charge_cinema.on_payoff(true)
		if _replay != null:
			_replay.mark(90.0, "OVERDRIVE", _song_time())
	else:
		_show_grind_banner("…charge fizzled", Color(0.60, 0.60, 0.72))
		if _charge_cinema != null:
			_charge_cinema.on_payoff(false)
	_charge = 0.0


func _update_charge_hud() -> void:
	if _hud == null:
		return
	# A smash mash borrows the same meter; leave it alone while one runs.
	if _smash != null and _smash.is_mashing():
		return
	# The OVERDRIVE countdown owns the meter while it is running — it reuses the
	# same chassis, draining as a timer rather than filling as a charge.
	if _charge_mult_timer > 0.0:
		_hud.set_overdrive(_charge_mult_timer, _charge_mult_total)
		return
	if not _charge_active:
		_hud.set_charge(0.0, "", false)
		return
	# Was a row of █/░ block characters in a Label; it is a real meter now.
	var state: String = "HOLD  ⟂  THREAD" if _charge_building else "GET READY"
	_hud.set_charge(_charge, state, true)


func _update_grind_system(t_s: float) -> void:
	if _rap_segs.is_empty():
		return

	# ── Segment activation ────────────────────────────────────────────────────
	var in_seg: bool = false
	for seg in _rap_segs:
		var st: float = float(seg.get("start_t", 0.0))
		var et: float = float(seg.get("end_t",   0.0))
		# Spawn the rail 3 s before the segment begins so the player can see it
		if t_s >= st - 3.0 and t_s < et + 0.5:
			if not _grind_rail_active:
				_spawn_grind_rail(seg)
			in_seg = true
			break

	if not in_seg and _grind_rail_active:
		_despawn_grind_rail()
		return

	if not _grind_rail_active:
		return

	# ── Per-frame updates ─────────────────────────────────────────────────────
	_update_spark_visibility()
	_check_missed_sparks()

	# Inform player whether the rail is reachable, and where it is right now (the
	# rail branches off the track, so pass the eased lateral + height at the player's
	# current path distance). Once failed, the rail is no longer available → drop off.
	var pd:  float = _player_path_dist
	var ok:  bool  = pd >= _grind_seg_start_pd - 12.0 and pd < _grind_seg_end_pd and not _grind_failed
	var off: Vector2 = _grind_branch_offset(pd)
	player.set_grind_rail(ok, _GRIND_RAIL_LATERAL + off.x, off.y,
		_grind_branch_roll(pd) + _grind_branch_lean(pd), _grind_branch_pitch(pd))

	# Mark the segment as "played" the moment the player commits to the rail — only then do
	# its sparks count toward the song note total (skipping a rap section costs nothing).
	if player.is_grinding():
		_grind_engaged_this_seg = true

	_update_grind_hud()


func _spawn_grind_rail(seg: Dictionary) -> void:
	_grind_rail_active  = true
	var st: float = float(seg.get("start_t", 0.0))
	var et: float = float(seg.get("end_t",   0.0))
	_grind_seg_start_pd = st * player.forward_speed
	_grind_seg_end_pd   = et * player.forward_speed

	# Roll this segment's trick BEFORE building the rail — the rail, the sparks, and the
	# player must all read the SAME branch params. (Bug fixed: the mesh used to be built
	# before the roll, so the orbs followed the new path but the rail used stale params.)
	_roll_grind_trick(seg)

	# Parent node — all rail meshes + spark nodes are children of this
	_grind_rail_root      = Node3D.new()
	_grind_rail_root.name = "GrindRail"
	gates_root.add_child(_grind_rail_root)

	# Build rail beam
	_build_grind_rail_mesh(_grind_seg_start_pd, _grind_seg_end_pd)

	# Collect taps within this segment and spawn a spark for each one
	_spark_nodes.clear()
	_spark_caught.clear()
	_spark_tap_pds.clear()
	_spark_preview_idx      = 0
	_grind_caught_this_seg  = 0
	_grind_total_this_seg   = 0
	_grind_engaged_this_seg = false

	for i in range(_rap_tap_pds.size()):
		var pd: float = _rap_tap_pds[i]
		if pd >= _grind_seg_start_pd - 0.5 and pd <= _grind_seg_end_pd + 0.5:
			var spark := _build_spark_node(pd)
			spark.visible = false
			gates_root.add_child(spark)
			_spark_nodes.append(spark)
			_spark_caught.append(false)
			_spark_tap_pds.append(pd)
			_grind_total_this_seg += 1

	_update_grind_hud()
	if _grind_cinema != null:
		_grind_cinema.on_rail_spawn(_grind_seg_start_pd, _grind_seg_end_pd)


## A point on the rail's centre line (the rail tube's height), for effects
## that travel along it.
func _grind_rail_point(pd: float) -> Vector3:
	var off: Vector2 = _grind_branch_offset(pd)
	return _path_world_pos(pd, _GRIND_RAIL_LATERAL + off.x, 0.88 + off.y)


# Rolls this segment's branch "trick" (how the rail leaves the track) and resets the
# per-segment FLOW + fail state. Called once per segment BEFORE the rail/sparks build
# so the rail, the orbs and the player all share one path.
func _roll_grind_trick(seg: Dictionary = {}) -> void:
	# An authored trick from the chart wins; otherwise roll random per the run seed.
	var authored: String = String(seg.get("trick", "")).to_lower()
	if _GRIND_TRICK_IDS.has(authored):
		_grind_trick = int(_GRIND_TRICK_IDS[authored])
	else:
		_grind_trick = _runner_rng.randi() % 6
	_grind_branch_turns = 0.0
	match _grind_trick:
		1:  # cross-OVER — big swing across the track, well above it
			_grind_branch_lat = _runner_rng.randf_range(6.0, 9.0)
			_grind_branch_h   = _runner_rng.randf_range(3.5, 5.5)
		2:  # cross-UNDER — dive clearly below the track and across underneath
			_grind_branch_lat = _runner_rng.randf_range(6.0, 9.0)
			_grind_branch_h   = _runner_rng.randf_range(3.5, 5.5)
		3:  # corkscrew — helix; INTEGER turns so the body roll ends upright
			_grind_branch_lat   = _runner_rng.randf_range(2.5, 3.5)
			_grind_branch_h     = _runner_rng.randf_range(2.5, 3.5)
			_grind_branch_turns = float(_runner_rng.randi_range(1, 2))
		4:  # wander — weaves its own path, side to side and up/down
			_grind_branch_lat   = _runner_rng.randf_range(4.0, 7.0)
			_grind_branch_h     = _runner_rng.randf_range(2.0, 4.0)
			_grind_branch_turns = _runner_rng.randf_range(1.5, 2.5)
		5:  # loop — tall arc beside the track; the rider front-flips through the top
			_grind_branch_lat = _runner_rng.randf_range(0.0, 1.2)
			_grind_branch_h   = _runner_rng.randf_range(5.0, 7.0)
		_:  # 0 sweep — bows out to the side, maybe rising
			_grind_branch_lat = _runner_rng.randf_range(2.5, 5.0)
			_grind_branch_h   = _runner_rng.randf_range(0.0, 4.0)
	# Optional exact-control overrides from the chart (else the type's size stays rolled).
	if seg.has("height"): _grind_branch_h     = float(seg["height"])
	if seg.has("lat"):    _grind_branch_lat   = float(seg["lat"])
	if seg.has("turns"):  _grind_branch_turns = float(seg["turns"])
	_grind_flow_streak = 0
	_grind_flow_mult   = 1
	_grind_miss_streak = 0
	_grind_failed      = false


# Lateral + height offset of the rail from the track at a given path distance.
# A raised-cosine bump: exactly 0 (and zero-slope) at both segment ends so the rail
# peels away and rejoins the track cleanly, peaking in the middle. x = lateral (out
# from the track), y = height (up). Amplitudes are randomised per segment.
func _grind_branch_offset(pd: float) -> Vector2:
	var span: float = maxf(1.0, _grind_seg_end_pd - _grind_seg_start_pd)
	var u:    float = clampf((pd - _grind_seg_start_pd) / span, 0.0, 1.0)
	# Envelope: 0 (and zero-slope) at both ends so the rail peels off and rejoins cleanly.
	var env:  float = 0.5 * (1.0 - cos(TAU * u))
	var lat:  float = 0.0
	var h:    float = 0.0
	match _grind_trick:
		1:  # cross-OVER — swings across to the far side of the track while rising
			lat = -env * _grind_branch_lat        # negative crosses past track centre
			h   =  env * _grind_branch_h
		2:  # cross-UNDER — dives below the track and swings across underneath it
			lat = -env * _grind_branch_lat
			h   = -env * _grind_branch_h
		3:  # corkscrew — helix lifted ABOVE the track so the invert happens up in the air
			var ph: float = u * _grind_branch_turns * TAU
			lat = env * _grind_branch_lat * sin(ph)
			h   = env * (_grind_branch_h + 0.8 + _grind_branch_h * cos(ph))
		4:  # wander — a few sideways + vertical wiggles, going its own way then back
			var pw: float = u * _grind_branch_turns * TAU
			lat = env * _grind_branch_lat * sin(pw)
			h   = env * _grind_branch_h   * sin(pw * 0.5 + 1.3)
		5:  # loop — a tall arch; the rider flips through it (see _grind_branch_pitch)
			lat = env * _grind_branch_lat
			h   = env * _grind_branch_h
		_:  # 0 sweep — bows out to the rail side (and maybe up)
			lat = env * _grind_branch_lat
			h   = env * _grind_branch_h
	# Never phase through the track: when the rail sits laterally over it, clear above
	# (rider stands on top) or far enough below that an upright rider's head passes under.
	h = _grind_clear_track(_GRIND_RAIL_LATERAL + lat, h, _grind_trick == 2)
	return Vector2(lat, h)


# Body roll (radians, around the forward/tangent axis) for tricks that invert the rider.
# Only the corkscrew rolls; its integer turns return the body upright at the segment end.
func _grind_branch_roll(pd: float) -> float:
	if _grind_trick != 3:
		return 0.0
	var span: float = maxf(1.0, _grind_seg_end_pd - _grind_seg_start_pd)
	var u:    float = clampf((pd - _grind_seg_start_pd) / span, 0.0, 1.0)
	return u * _grind_branch_turns * TAU


# Body PITCH (radians, around the lateral axis) — a forward flip. Only the loop pitches;
# one full rotation over the segment so the rider is inverted at the top of the arc and
# back upright on the way down.
func _grind_branch_pitch(pd: float) -> float:
	if _grind_trick != 5:
		return 0.0
	var span: float = maxf(1.0, _grind_seg_end_pd - _grind_seg_start_pd)
	var u:    float = clampf((pd - _grind_seg_start_pd) / span, 0.0, 1.0)
	return u * TAU


# Bank lean (radians, around the forward axis) — the rider leans INTO lateral curves,
# scaled by how fast the rail is sweeping sideways, so they only lean while actually
# turning (0 on straights). Suppressed for the dedicated rotation tricks (corkscrew/loop).
func _grind_branch_lean(pd: float) -> float:
	if _grind_trick == 3 or _grind_trick == 5:
		return 0.0
	var d:     float = 1.5
	var slope: float = (_grind_branch_offset(pd + d).x - _grind_branch_offset(pd - d).x) / (2.0 * d)
	return clampf(-slope * 1.4, -0.42, 0.42)


# Track-collision avoidance for the rail path. Given the rail's TOTAL lateral and its
# height, returns a height that never lets the rail (or an upright rider on it) intersect
# the track slab. Only acts when the rail is laterally over the track; ramps in from the
# edge so the lift/dip is smooth. Detects the real track width + character height.
func _grind_clear_track(total_lat: float, h: float, prefer_under: bool) -> float:
	var half_w: float = _track_full_width() * 0.5
	# 0 at the track edge, 1 once ~0.7 m inside — gives the path room to clear smoothly.
	var pen: float = clampf((half_w - absf(total_lat)) / 0.7, 0.0, 1.0)
	if pen <= 0.0:
		return h                       # clear of the track laterally — any height is fine
	const TRACK_THICK: float = 0.30
	var char_h: float = player.stand_capsule_height if player != null else 1.8
	if prefer_under:
		# Rider hangs/stands below: rail + character height must clear the underside.
		return minf(h, lerpf(0.0, -(TRACK_THICK + char_h + 0.45), pen))
	# Rider stands on top: the rail just needs to sit above the track surface.
	return maxf(h, lerpf(0.0, 0.65, pen))


func _build_grind_rail_mesh(start_pd: float, end_pd: float) -> void:
	if _grind_rail_root == null:
		return
	_grind_rail_mats.clear()
	_grind_rail_base_e.clear()

	# Authored Blender rail pieces — tile them along the path. The piece bakes
	# its own lateral offset (author rails as side LEFT → lands at +3.35, the
	# game's rail side). Sparks stay procedural either way.
	var rail_entry: Dictionary = (_piece_lib.first_of("rail") if _piece_lib != null else {})
	if not rail_entry.is_empty():
		var plen: float = maxf(0.5, float(rail_entry.params.get("length", 10.0)))
		var pd: float = start_pd
		while pd < end_pd - 0.05:
			var aoff: Vector2 = _grind_branch_offset(pd)
			var anchor := Node3D.new()
			anchor.position           = _path_world_pos(pd, aoff.x, aoff.y)
			anchor.rotation_degrees.y = _path_y_rot_at(minf(pd + plen * 0.5, end_pd)) + 180.0
			anchor.add_child(_piece_lib.instance(rail_entry))
			_grind_rail_root.add_child(anchor)
			pd += plen
		return

	# One swept tube, not 80 boxes.
	#
	# This used to build a Node3D + BoxMesh + MeshInstance3D + StandardMaterial3D
	# per segment — 320 nodes and 80 separate materials for what is visually a
	# single bar, none of which could batch, and which read as a row of abutting
	# bricks wherever the path curved. A ring-swept ArrayMesh is one node, one
	# mesh and one material, and it is genuinely continuous.
	const N_SEGS: int   = 80
	const RING:   int   = 6            # hexagonal section; the shader does the rounding
	const RADIUS: float = 0.055
	const RAIL_H: float = 0.88
	var pd_step: float  = (end_pd - start_pd) / float(N_SEGS)
	var lat: float      = _GRIND_RAIL_LATERAL

	# Sample the centre line first so each ring can be oriented from the tangent
	# either side of it — that is what keeps corkscrews and dives from pinching.
	var pts: PackedVector3Array = PackedVector3Array()
	for i in range(N_SEGS + 1):
		var pd_i: float = start_pd + float(i) * pd_step
		var oi: Vector2 = _grind_branch_offset(pd_i)
		pts.append(_path_world_pos(pd_i, lat + oi.x, RAIL_H + oi.y))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var total_len: float = 0.0
	for i in range(pts.size() - 1):
		total_len += pts[i].distance_to(pts[i + 1])
	total_len = maxf(total_len, 0.001)

	# UV.x runs along the rail so neon_tube can flow energy down it; UV.y wraps
	# the ring. Repeating x per metre keeps the flow speed independent of length.
	var run: float = 0.0
	var rings: Array[PackedVector3Array] = []
	var uvx: PackedFloat32Array = PackedFloat32Array()
	for i in range(pts.size()):
		var fwd: Vector3
		if i == 0:
			fwd = pts[1] - pts[0]
		elif i == pts.size() - 1:
			fwd = pts[i] - pts[i - 1]
		else:
			fwd = pts[i + 1] - pts[i - 1]
		if fwd.length() < 0.0001:
			fwd = Vector3.FORWARD
		fwd = fwd.normalized()

		var up_ref: Vector3 = Vector3.UP
		if absf(fwd.dot(Vector3.UP)) > 0.97:
			up_ref = Vector3.RIGHT      # avoid a degenerate frame on vertical bits
		var right: Vector3 = fwd.cross(up_ref).normalized()
		var up:    Vector3 = right.cross(fwd).normalized()

		var ring := PackedVector3Array()
		for k in range(RING):
			var a: float = TAU * float(k) / float(RING)
			ring.append(pts[i] + (right * cos(a) + up * sin(a)) * RADIUS)
		rings.append(ring)

		if i > 0:
			run += pts[i].distance_to(pts[i - 1])
		uvx.append(run / 2.0)           # one flow repeat every 2 m

	for i in range(rings.size() - 1):
		var r0: PackedVector3Array = rings[i]
		var r1: PackedVector3Array = rings[i + 1]
		for k in range(RING):
			var k2: int = (k + 1) % RING
			var v0: Vector3 = r0[k];  var v1: Vector3 = r0[k2]
			var v2: Vector3 = r1[k];  var v3: Vector3 = r1[k2]
			var u0: float = float(k) / float(RING)
			var u1: float = float(k + 1) / float(RING)
			# Two triangles per quad, wound so the outside faces out.
			st.set_uv(Vector2(uvx[i], u0));     st.add_vertex(v0)
			st.set_uv(Vector2(uvx[i + 1], u0)); st.add_vertex(v2)
			st.set_uv(Vector2(uvx[i], u1));     st.add_vertex(v1)

			st.set_uv(Vector2(uvx[i], u1));     st.add_vertex(v1)
			st.set_uv(Vector2(uvx[i + 1], u0)); st.add_vertex(v2)
			st.set_uv(Vector2(uvx[i + 1], u1)); st.add_vertex(v3)

	st.generate_normals()

	var rail_mi := MeshInstance3D.new()
	rail_mi.mesh = st.commit()
	var rail_mat: ShaderMaterial = NeonMat.tube(GameConfig.level_color_rail, 6.0)
	rail_mat.set_shader_parameter("use_uv", true)
	rail_mat.set_shader_parameter("core_width", 1.35)   # whole tube glows, rim brightest
	rail_mat.set_shader_parameter("flow_scale", 1.0)    # uvx already carries the repeat
	rail_mat.set_shader_parameter("flow_amount", 0.55)
	rail_mat.set_shader_parameter("flow_speed", 2.4)
	rail_mi.material_override = rail_mat
	_grind_rail_root.add_child(rail_mi)
	_grind_rail_mats.append(rail_mat)
	_grind_rail_base_e.append(NeonMat.get_energy(rail_mat))


func _build_spark_node(pd: float) -> Node3D:
	var off: Vector2 = _grind_branch_offset(pd)
	return _build_spark_node_at(pd, _GRIND_RAIL_LATERAL + off.x, _GRIND_SPARK_H + off.y)


## The orb itself, at an arbitrary lateral offset and height. Split out of
## _build_spark_node() so the descent ramp gets visually identical sparks without
## inheriting the grind rail's branch offset — a ramp spark sits above the DECK,
## in the ramp's lane, and the rail is nowhere near it.
func _build_spark_node_at(pd: float, lateral: float, height: float) -> Node3D:
	var root := Node3D.new()
	root.position           = _path_world_pos(pd, lateral, height)
	root.rotation_degrees.y = _path_y_rot_at(pd)

	# Each spark orb gets its own random color, rolled once here and never
	# touched again — NOT tied to the Color Cycle system at all, on purpose.
	# Uses the run's seeded RNG so replays of the same seed get the same
	# spark colors. Once red, always that red; the next orb might roll
	# bright green — independent every time.
	var orb_col: Color = Color.from_hsv(_runner_rng.randf(), _CYCLE_RANDOM_SAT, _CYCLE_RANDOM_VAL)

	# Authored Blender spark ("spark") replaces orb + glow ring; the point
	# light and catch-pop effects stay procedural either way.
	var spark_entry: Dictionary = (_piece_lib.first_of("spark") if _piece_lib != null else {})
	if not spark_entry.is_empty():
		var sp_inst: Node3D = _piece_lib.instance(spark_entry)
		sp_inst.rotation_degrees.y = 180.0
		root.add_child(sp_inst)
		var sp_light := OmniLight3D.new()
		sp_light.light_color  = orb_col
		sp_light.light_energy = 0.9
		sp_light.omni_range   = 4.5
		root.add_child(sp_light)
		return root

	# Orb mesh — slightly flattened sphere. On energy_orb the fresnel is inverted,
	# so the hot spot sits in the middle and the silhouette falls away; a flat
	# emissive sphere was just a disc on screen with all its shape thrown out.
	var sm := SphereMesh.new()
	sm.radius = 0.21; sm.height = 0.38
	var mi := MeshInstance3D.new()
	mi.mesh  = sm
	mi.material_override = NeonMat.orb(orb_col, 9.0)
	root.add_child(mi)

	# Glow ring — flat disc
	var dm := CylinderMesh.new()
	dm.top_radius    = 0.38; dm.bottom_radius = 0.38
	dm.height        = 0.04
	dm.rings         = 1;    dm.radial_segments = 20
	var di := MeshInstance3D.new()
	di.mesh = dm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color              = Color(orb_col.r, orb_col.g, orb_col.b, 0.70)
	dmat.emission_enabled          = true
	dmat.emission                  = orb_col
	dmat.emission_energy_multiplier = 4.0
	dmat.transparency              = BaseMaterial3D.TRANSPARENCY_ALPHA
	di.material_override           = dmat
	root.add_child(di)

	# Point light
	var light := OmniLight3D.new()
	light.light_color  = orb_col
	light.light_energy = 0.9
	light.omni_range   = 4.5
	root.add_child(light)

	return root


func _despawn_grind_rail() -> void:
	_grind_rail_active = false
	player.set_grind_rail(false, 0.0)
	if _grind_cinema != null:
		_grind_cinema.on_rail_end(_grind_engaged_this_seg and _grind_total_this_seg > 0
			and _grind_caught_this_seg >= _grind_total_this_seg and not _grind_failed)

	# Full-clear bonus + fanfare — every spark caught and never dropped off the rail.
	if _grind_total_this_seg > 0 and _grind_caught_this_seg >= _grind_total_this_seg and not _grind_failed:
		_score += _GRIND_FULLCLEAR_BONUS
		_update_hud_score()
		_show_grind_banner("◈  PERFECT FLOW!  +%d  ◈" % _GRIND_FULLCLEAR_BONUS,
			Color(1.0, 0.85, 0.2), 0.6)

	# Rap-section notes count toward the song's note total at the results — but ONLY if the
	# player actually rode the rail this segment. Skipping a grind costs nothing (no phantom
	# misses). Caught sparks = hits, the rest of the ridden segment = misses.
	if _grind_engaged_this_seg:
		_gates_hit    += _grind_caught_this_seg
		_gates_missed += maxi(0, _grind_total_this_seg - _grind_caught_this_seg)

	for sn in _spark_nodes:
		if is_instance_valid(sn): sn.queue_free()
	_spark_nodes.clear()
	_spark_caught.clear()
	_spark_tap_pds.clear()

	if is_instance_valid(_grind_rail_root): _grind_rail_root.queue_free()
	_grind_rail_root = null
	_grind_rail_mats.clear()
	_grind_rail_base_e.clear()

	if _hud != null:
		_hud.set_flow(0, 0, 1, false)


func _update_spark_visibility() -> void:
	var pd: float = _player_path_dist
	for i in range(_spark_nodes.size()):
		if _spark_caught[i]:
			continue
		var spark_pd: float = _spark_tap_pds[i]
		var ahead:    float = spark_pd - pd
		# Show when within preview range; hide once well behind
		if is_instance_valid(_spark_nodes[i]):
			_spark_nodes[i].visible = (ahead >= -judge_window_s * player.forward_speed) \
									  and (ahead <= _GRIND_PREVIEW_M)


func _check_missed_sparks() -> void:
	var pd:           float = _player_path_dist
	var miss_thresh:  float = judge_window_s * player.forward_speed * 1.6
	for i in range(_spark_nodes.size()):
		if _spark_caught[i]:
			continue
		var spark_pd: float = _spark_tap_pds[i]
		if pd > spark_pd + miss_thresh:
			# Passed without a catch — mark as handled, hide silently
			_spark_caught[i] = true
			if is_instance_valid(_spark_nodes[i]):
				_spark_nodes[i].visible = false
			# Only counts against you while you're actually riding the rail. Breaks the
			# FLOW multiplier and, after too many in a row, drops you off the rail.
			if player.is_grinding() and not _grind_failed:
				_sec_add("grind", 0.0)
				_grind_flow_streak = 0
				_grind_flow_mult   = 1
				_grind_miss_streak += 1
				if _grind_miss_streak >= _GRIND_FAIL_MISSES:
					_grind_fail_off()


func _on_grind_tap() -> void:
	if not _grind_rail_active or _spark_nodes.is_empty():
		return

	var pd:           float = _player_path_dist
	var window_m:     float = judge_window_s * player.forward_speed * 1.5

	var best_idx:  int   = -1
	var best_dist: float = window_m

	for i in range(_spark_nodes.size()):
		if _spark_caught[i]:
			continue
		var dist: float = abs(_spark_tap_pds[i] - pd)
		if dist < best_dist:
			best_dist = dist
			best_idx  = i

	if best_idx >= 0:
		_catch_spark(best_idx)


func _catch_spark(idx: int) -> void:
	_spark_caught[idx]    = true
	_sec_add("grind", 1.0)
	_grind_caught_this_seg += 1

	# Ramping FLOW multiplier: climbs with each consecutive catch, resets on a miss.
	_grind_miss_streak  = 0
	_grind_flow_streak += 1
	@warning_ignore("integer_division")
	_grind_flow_mult    = mini(1 + _grind_flow_streak / 3, _GRIND_FLOW_MULT_MAX)
	

	# Award score scaled by the flow multiplier (its own ramp, not the gate combo).
	var pts: int = _GRIND_SCORE_PER_SPARK * _grind_flow_mult
	_score    += pts
	_combo    += 1
	_max_combo = maxi(_max_combo, _combo)
	_update_hud_score()

	# Visual: floating "+score" popup at the orb, then expand & dissolve the orb.
	if is_instance_valid(_spark_nodes[idx]):
		var sn: Node3D = _spark_nodes[idx]
		_spawn_score_popup(sn.global_position, pts, _grind_flow_mult)
		if _grind_cinema != null:
			_grind_cinema.on_catch(sn.global_position, _grind_flow_mult)
		sn.visible = true
		var tw := create_tween()
		tw.tween_property(sn, "scale", Vector3(2.8, 2.8, 2.8), 0.07)
		tw.tween_property(sn, "scale", Vector3(0.0, 0.0, 0.0), 0.11)
		tw.tween_callback(sn.queue_free)
		_spark_nodes[idx] = null   # prevent double-free

	# Meeko pumps into the rail on the catch, and does a trick every few in a row.
	if player.has_method("grind_catch") and player.is_grinding():
		player.grind_catch(_grind_flow_streak)

	# Combo flash
	if _hud != null and _combo >= 2:
		_hud.combo_flash(Color(1.5, 1.5, 0.3, 1.0), 0.05, 0.12)

	# Milestone check (re-uses the same streak system)
	if _combo in STREAK_MILESTONES:
		_show_streak_milestone(_combo)

	_update_grind_hud()


func _update_grind_hud() -> void:
	if _hud == null:
		return
	_hud.set_flow(_grind_caught_this_seg, _grind_total_this_seg, _grind_flow_mult,
		_grind_rail_active and _grind_total_this_seg > 0)


# Drop the player off the rail mid-section after too many missed sparks. They forfeit
# the remaining sparks (and the full-clear bonus); _update_grind_system then marks the
# rail unavailable, so the player exits grind and gravity drops them back to the track.
func _grind_fail_off() -> void:
	if _grind_failed:
		return
	_grind_failed = true
	_show_grind_banner("✕  DROPPED!", Color(1.0, 0.35, 0.30))
	GameConfig.rumble(0.3, 0.7, 0.25)
	if _grind_cinema != null:
		_grind_cinema.on_drop()
	if _hud != null:
		_hud.set_flow(0, 0, 1, false)


# Floating "+score" popup at a world position, drifting up and fading. Larger and
# warmer as the flow multiplier climbs, for escalating juice on each catch.
func _spawn_score_popup(world_pos: Vector3, pts: int, mult: int) -> void:
	var lbl := Label3D.new()
	lbl.text          = ("+%d" % pts) if mult <= 1 else ("+%d  ×%d" % [pts, mult])
	lbl.billboard     = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.fixed_size    = true
	lbl.pixel_size    = 0.0024
	lbl.font_size     = 26 + mult * 2
	lbl.outline_size  = 6
	lbl.modulate      = Color(1.0, 0.95, 0.45).lerp(
		Color(1.0, 0.55, 0.10), clampf(float(mult) / float(_GRIND_FLOW_MULT_MAX), 0.0, 1.0))
	lbl.position      = world_pos + Vector3(0.0, 0.4, 0.0)
	gates_root.add_child(lbl)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(lbl, "position:y", lbl.position.y + 1.4, 0.6)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.6)
	tw.finished.connect(lbl.queue_free)


# Big banner (PERFECT FLOW / DROPPED). Mirrors _show_streak_milestone, including
# its `intensity` — a payoff gets the rings and sparks, a failure stays flat.
func _show_grind_banner(text: String, col: Color, intensity: float = 0.0) -> void:
	if _hud != null:
		_hud.show_callout(text, col, 0.70, intensity)


# ════════════════════════════════════════════════════════════════════════════

func _score_multiplier() -> int:
	# Charge-tunnel OVERDRIVE: a clean drop locks the multiplier to ×100 for a window
	# whose length scaled with how full the charge was. Overrides everything else.
	if _charge_mult_timer > 0.0:
		return _CHARGE_MULT_VALUE
	# Every 10 combo = +1 multiplier, capped at ×20 (reached at combo 190)
	var base: int = mini(int(_combo * 0.1) + 1, 20)
	# Wall-jump bonus: doubles the multiplier for as long as the player is on the
	# climb. Reads the flag, never the fade — the label outlives the bonus by a
	# third of a second, the bonus itself does not.
	if _wj_mult_active:
		base *= 2
	if _fever != null:
		base *= _fever.multiplier()
	return base


## Ends the ×2 the frame the player reaches the top of the climb, then eases the
## HUD label out. Called from _process after path tracking, so _player_path_dist
## is this frame's value.
func _update_wj_bonus(delta: float) -> void:
	if _wj_mult_active:
		if _wj_climb_top_z >= 0.0 and _player_path_dist >= _wj_climb_top_z:
			_wj_mult_active = false
			if _replay != null:
				_replay.mark(80.0, "WALL JUMP", _song_time())
			_wj_mult_fade   = _WJ_MULT_FADE_S
			# Push the score card immediately so the multiplier readout drops back
			# to the combo value on the same frame the bonus ends, rather than
			# waiting for the next gate to refresh it.
			_update_hud_score()
	elif _wj_mult_fade > 0.0:
		_wj_mult_fade = maxf(0.0, _wj_mult_fade - delta)
	_update_wj_bonus_label()


func _update_wj_bonus_label() -> void:
	if _hud == null:
		return
	if _wj_mult_active:
		_hud.set_wall_jump(true, 1.0)
	elif _wj_mult_fade > 0.0:
		_hud.set_wall_jump(true, clampf(_wj_mult_fade / _WJ_MULT_FADE_S, 0.0, 1.0))
	else:
		_hud.set_wall_jump(false)


func _activate_wj_bonus() -> void:
	_wj_mult_active = true
	_wj_mult_fade   = 0.0
	if _hud != null:
		_hud.set_wall_jump(true, 1.0)
	# Gold screen flash to signal the bonus
	_hud_flash_color(Color(1.00, 0.80, 0.10, 0.22), 0.50)


func _update_hud_score() -> void:
	if _hud == null:
		return
	var delta: int = _score - _hud_score_prev
	_hud_score_prev = _score
	_hud.set_score(_score, _combo, _score_multiplier(), maxi(delta, 0))


## Keeps the score card at full opacity while things are happening, then lets it
## settle to a translucent idle state a moment after the last hit/miss — so it
## reads clearly in the moment but doesn't compete for attention with the lanes
## during a quiet stretch. Called on every score update.
func _hud_score_bump() -> void:
	if _hud != null:
		_hud.score_bump()


## Floating "+N" that pops up above the score card and drifts up while fading —
## extra flair so a big hit reads as a moment, not just a number changing.
## Drives its own offsets directly (not "position") since a freshly-added
## Control's position isn't valid until the next layout pass — offsets are.
func _hud_spawn_score_popup(delta_pts: int) -> void:
	if _hud != null:
		_hud.score_popup(delta_pts)


## force_pulse: play the heal-pulse even if HP is already capped at 100% (or
## otherwise can't visually increase) — set true from a successful gate hit so
## the bar still gives positive feedback for "you did that right" at full HP,
## where the fill itself has nothing left to show for it.
func _update_hud_health(force_pulse: bool = false) -> void:
	if _hud != null:
		_hud.set_health(_health_pct, force_pulse)


func _hud_hp_heal_pulse() -> void:
	if _hud != null:
		_hud.hp_heal_pulse()


# (The animated fill, the percentage readout and the damage-lag ghost trail are
# driven inside GameHud.set_health now.)


## Below GameHud.LOW_HP_THRESHOLD the bar strobes so a distracted player notices;
## the resting state otherwise stays calm and never fights for attention.
func _hud_update_low_health_warning(pct: float) -> void:
	if _hud != null:
		_hud.set_low_health(pct < GameHud.LOW_HP_THRESHOLD)


## "Echoes in his blood" — Meeko's HUD chrome still never settles on one colour,
## but it no longer sweeps the whole hue wheel. It walks the game's own band
## (pink → violet → cyan) and ping-pongs back; the score plate and the HP bar run
## it in opposite directions, so they sweep past each other without either one
## ever leaving the palette. See UiStyle.signature_color.
func _update_hud_rainbow(delta: float) -> void:
	if _hud == null:
		return
	_hud_rainbow_hue = fmod(_hud_rainbow_hue + delta * 0.055, 2.0)
	_hud.set_chrome_phase(_hud_rainbow_hue)


## HP bar colour — same hue cycle as the score card, same speed (both driven by
## _hud_rainbow_hue), running backwards (1.0 - hue instead of hue). Fill and
## outline always match (computed once, applied to both).
# (HP bar colour is part of the same signature walk — see GameHud.set_chrome_phase.)


# (Viewport scale now lives in UiStyle.scale_for, shared with the menus.)


# (Chassis panels are drawn by shaders/hud_plate.gdshader; flat styleboxes that
# are still needed live in UiStyle.card / UiStyle.pill / UiStyle.pill_sides.)


# (The lightning arc survives as the bolt_amount mode of
# shaders/hud_bar.gdshader, tuning intact.)
func _sync_hud_lives() -> void:
	if _hud != null:
		_hud.set_lives(Run.song_lives, GameConfig.lives_per_song)


func _hud_flash_color(col: Color, duration: float) -> void:
	if _hud == null:
		return
	# Full-screen colour washes are the hardest thing in the game on a
	# photosensitive player, so these fade rather than disappear — a death
	# still has to read as a death.
	var scale: float = GameConfig.flash_scale()
	_hud.flash(Color(col.r, col.g, col.b, col.a * scale), duration)


## Brief dev toast — a small label that fades in/out over the HUD canvas.
func _hud_show_dev_toast(msg: String) -> void:
	if _hud_flash == null:
		return
	var hud_root: Control = _hud_flash.get_parent() as Control
	if hud_root == null:
		return
	var toast := Label.new()
	toast.text = "[DEV]  %s" % msg
	toast.anchor_left   = 0.5; toast.anchor_right  = 0.5
	toast.anchor_top    = 0.0; toast.anchor_bottom = 0.0
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast.offset_left  = -300; toast.offset_right  = 300
	toast.offset_top   = 80;   toast.offset_bottom = 120
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.add_theme_font_override("font", UiStyle.body())
	toast.add_theme_font_size_override("font_size", 18)
	toast.add_theme_color_override("font_color", Color(1.0, 0.75, 0.20))
	toast.modulate.a = 0.0
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_root.add_child(toast)
	var ttw := create_tween()
	ttw.tween_property(toast, "modulate:a", 1.0, 0.15)
	ttw.tween_interval(1.60)
	ttw.tween_property(toast, "modulate:a", 0.0, 0.35)
	ttw.tween_callback(toast.queue_free)


func _on_gate_scored(success: bool) -> void:
	if _song_finish_pending:
		return   # don't judge gates during the finish / death sequence

	if success:
		_combo += 1
		_max_combo = maxi(_max_combo, _combo)
		_gates_hit += 1
		var in_zone: bool = _is_electric_at(_song_time())
		var _base_gate_pts: int = 1000 if in_zone else 500
		_score += _base_gate_pts * _score_multiplier()
		# No healing in the dark. The zone pays double and costs double — you
		# can bank points in there, you cannot repair yourself. What made this
		# feel unfair at first was not the rule, it was having only one gate of
		# warning to go with it; the preview was widened instead.
		if not in_zone and not _mod_noheal:
			_health_pct = clamp(_health_pct + 0.05, 0.0, 1.0)
		elif _menace != null and player != null:
			# Through clean — but the arc still reached for him.
			_menace.graze(player)
			if _hud != null and _hud.has_method("interference_spike"):
				_hud.interference_spike(0.6, 0.16)
		_world_vitality = clamp(_world_vitality + 0.25, 0.0, 1.0)
		_update_hud_score()
		_update_hud_health(true)   # force the heal-pulse even at full HP — it's the "good hit" cue
		_hud_flash_color(Color(0.20, 1.00, 0.40, 0.08), 0.26)   # every single hit — keep it barely-there
		# Combo label bounce
		if _hud != null and _combo >= 2:
			_hud.combo_flash(Color(1.5, 1.3, 0.4, 1.0), 0.05, 0.14)
		# Streak milestones
		if _combo in STREAK_MILESTONES:
			_show_streak_milestone(_combo)
	else:
		# OVERDRIVE safe window: a miss does NOT drop the multiplier (combo preserved) and
		# costs no health — it just scores nothing. (User's design for the ×100 payoff.)
		if _charge_mult_timer > 0.0:
			_gates_missed += 1
			_update_hud_score()
			return
		# A combo shield takes the miss: it still counts as one in the results,
		# but the combo, the multiplier and the health all survive it.
		if _shield != null and _shield.try_absorb():
			_gates_missed += 1
			_update_hud_score()
			return
		# Practice, ONE MISS: any miss and it is back to the checkpoint.
		if _practice_on and _practice_lives == "onemiss":
			_gates_missed += 1
			_practice_fail()
			return
		if _fever != null:
			_fever.on_miss()
		var miss_in_zone: bool = _is_electric_at(_song_time())
		_combo = 0
		_gates_missed += 1
		_world_vitality = clamp(_world_vitality - 0.18, 0.0, 1.0)
		if not dev_no_death:
			_health_pct = clamp(
				_health_pct - (_ELEC_MISS_COST if miss_in_zone else 0.10), 0.0, 1.0)
		_update_hud_score()
		_update_hud_health()
		if miss_in_zone:
			# Clipping a live gate arcs. The room comes back for a third of a
			# second — every lamp, every surface — and then the dark slams shut
			# again, which costs you the night vision you had just earned.
			# Reduced flashing: no relight — the room stays dark, the miss
			# still reads through the HUD and the sound.
			if not GameConfig.reduced_flashing:
				_elec_blind_t = _ELEC_BLIND_S
			_hud_flash_color(Color(0.85, 0.95, 1.00, 0.55), 0.22)
			# Same damage as before; this is only what it looks and sounds like.
			if _menace != null and player != null:
				_menace.shock(player)
			if _hud != null and _hud.has_method("interference_spike"):
				_hud.interference_spike(1.0, 0.55)
		else:
			_hud_flash_color(Color(1.00, 0.10, 0.10, 0.17), 0.34)   # fires on every miss — must not blind
		_shake_camera()
		# Combo label flash red then vanish
		if _hud != null:
			_hud.combo_flash(Color(1.0, 0.15, 0.15, 1.0), 0.05, 0.20)
		# In a zone the zap replaces the thunk rather than stacking on it.
		if _sfx_miss != null and not (miss_in_zone and _menace != null):
			_sfx_miss.stop()
			_sfx_miss.play()
		if _health_pct <= 0.0 and not dev_no_death:
			_trigger_death()
		elif _mod_miss_limit > 0:
			_mods_hud()
			if _gates_missed >= _mod_miss_limit:
				_trigger_death()   # out of misses: the run is over


func _show_streak_milestone(combo: int) -> void:
	# A small moment for the replay, so a run with nothing bigger still has one.
	if _replay != null:
		_replay.mark(minf(15.0 + float(combo) * 0.1, 45.0), "×%d STREAK" % combo, _song_time())
	if _flair != null:
		_flair.on_milestone(combo)
	if _hud == null:
		return
	# How big a deal this banner is, on a log curve from the first milestone to
	# the last. GameHud.show_callout scales its ENTIRE presentation off this
	# — type size, bloom, shockwave rings, sparks, rock, hue — so a milestone
	# added to STREAK_MILESTONES needs no new case here to look right.
	var lo: float = log(float(maxi(STREAK_MILESTONES[0], 1)))
	var hi: float = log(float(maxi(STREAK_MILESTONES[STREAK_MILESTONES.size() - 1], 2)))
	var t: float = clampf(inverse_lerp(lo, hi, log(float(maxi(combo, 1)))), 0.0, 1.0)

	# Thresholds rather than exact matches: these used to read 15/30/75/100
	# against milestones that fire at 10/25/50/100/200, so every banner except
	# ×100 came out plain white. Ranges cannot fall out of step that way again.
	var col: Color   = UiStyle.GOLD
	var mark: String = "★"
	var word: String = "STREAK"
	if combo >= 200:
		col = Color(1.00, 0.30, 0.55); mark = "★★★"; word = "UNSTOPPABLE"
	elif combo >= 100:
		col = Color(1.00, 0.40, 0.20); mark = "★★★"; word = "MEGA STREAK"
	elif combo >= 50:
		col = UiStyle.VIOLET;          mark = "★★"
	elif combo >= 25:
		col = UiStyle.CYAN

	# Bigger milestones also hang around longer — a ×200 that vanished on the
	# same 0.65 s timer as a ×10 would undercut everything else about it.
	_hud.show_callout("%s  ×%d  %s  %s" % [mark, combo, word, mark],
		col, 0.65 + 0.45 * t, t)


## Picks a seed this song has never served before and records it, so a route is
## never repeated. Shared by the out-of-lives death path and pause > RESTART —
## they used to disagree, and only one of them logged the seed it handed out.
func _roll_fresh_seed() -> void:
	_runner_rng.randomize()
	# Bounded so an exhausted seed log can never spin the game — after this many
	# tries, take whatever came up rather than hanging on the death screen.
	var tries: int = 0
	while Save.is_seed_used(Run.current_song_key, _runner_rng.seed) and tries < 64:
		_runner_rng.randomize()
		tries += 1
	Run.run_seed = _runner_rng.seed
	Save.mark_seed_used(Run.current_song_key, Run.run_seed)


func _trigger_death() -> void:
	if _song_finish_pending:
		return
	if _practice_on:
		_practice_fail()   # NORMAL lives: out of health → back to the checkpoint
		return
	if _mod_speed:
		_practice_restore_speed()   # the death card at normal speed
	_song_finish_pending = true   # blocks further scoring and re-entry
	GameConfig.rumble(0.6, 1.0, 0.6)
	_warm_exit_screen()

	music.stop()

	# ── 3-lives system ──────────────────────────────────────────────────────
	Run.song_lives -= 1
	_sync_hud_lives()
	var lives_exhausted: bool = (Run.song_lives <= 0)
	if lives_exhausted:
		# All tries used — roll a fresh seed (never-before-seen) and refill lives
		_roll_fresh_seed()
		Run.song_lives = GameConfig.lives_per_song
	_sync_hud_lives()

	# Big red death flash
	_hud_flash_color(Color(1.00, 0.05, 0.05, 0.75), 0.15)

	_menus.open_death(_overlay_root(), {
		"score": _score,
		"lives_left": Run.song_lives,
		"lives_max": GameConfig.lives_per_song,
		"exhausted": lives_exhausted,
	})


func _death_confirm(option: int) -> void:
	match option:
		0:  # RETRY / PLAY NEW SEED — Run.run_seed already holds the correct seed
			get_tree().change_scene_to_file("res://scenes/GameScene.tscn")
		1:  # SONG SELECT / STORY MAP — reset so the next song picked starts fresh
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file(Run.level_exit_scene())
		2:  # MAIN MENU — same reset; matches what the pause menu already does
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file("res://scenes/Main.tscn")


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey or event is InputEventJoypadButton):
		return

	# Held, not re-fetched. Picking a menu entry runs its action immediately —
	# and most of those actions change scene, which can take this node out of
	# the tree before the handler is done with the event. get_viewport() then
	# returns null and marking the event handled crashes. The viewport itself
	# is the root window's and outlives the scene, so one reference taken up
	# front stays valid all the way through.
	var vp: Viewport = get_viewport()
	if vp == null:
		return

	var just_pressed: bool = event.is_pressed() and not event.is_echo()
	if not just_pressed:
		return

	# ── Dev: Ctrl+Alt+H → wipe all high scores ───────────────────────────────
	var key_ev := event as InputEventKey
	if OS.has_feature("editor") and key_ev != null and key_ev.ctrl_pressed and key_ev.alt_pressed \
			and key_ev.physical_keycode == KEY_H:
		vp.set_input_as_handled()
		Save.clear_all_high_scores()
		_hud_show_dev_toast("High scores cleared")
		return

	# ── Practice controls: checkpoints, back to one, live speed ─────────────
	if _practice_on and _level_started and not _paused and not _song_finish_pending \
			and _practice_key(event):
		vp.set_input_as_handled()
		return

	# ── End screen navigation ────────────────────────────────────────────────
	if _menus.is_results_open():
		if _menus.handle_results_key(event):
			vp.set_input_as_handled()
		return

	# ── Pause toggle: ESC or gamepad Start ───────────────────────────────────
	var is_esc: bool = (event is InputEventKey and
		(event as InputEventKey).keycode == KEY_ESCAPE)
	var is_gamepad_start: bool = (event is InputEventJoypadButton and
		(event as InputEventJoypadButton).button_index == JOY_BUTTON_START)

	if (is_esc or is_gamepad_start) and not _menus.is_death_open() and not _song_finish_pending:
		vp.set_input_as_handled()
		if _paused:
			_resume_game()
		else:
			_pause_game()
		return

	# ── Smash gate mash: any other button counts ─────────────────────────────
	# Not while the autopilot drives (DEVTOOLS: it mashes for itself, and a
	# stray real press must not count).
	if _smash != null and _smash.is_mashing() and not _paused \
			and not bool(player.get("dev_autopilot")):
		if _smash.press():
			vp.set_input_as_handled()
		return

	# ── Pause and death menu navigation ──────────────────────────────────────
	if _paused:
		if _menus.handle_pause_key(event):
			vp.set_input_as_handled()
		return
	if _menus.handle_death_key(event):
		vp.set_input_as_handled()
# ── Camera FX ────────────────────────────────────────────────────────────────
func _update_camera_fx(delta: float) -> void:
	if _camera == null or not _level_started or _paused:
		return

	# FOV breathe on beat — very subtle, just enough to feel alive
	# Reduced flashing also calms the camera: the beat bounce, the lane-change
	# tilt and the miss nudge all shrink with the same scale.
	var cam_fs: float = GameConfig.flash_scale()
	_camera.fov = _cam_fov_base + _beat_cam_t * 1.5 * cam_fs - _smash_squeeze * 6.0 \
		+ _smash_punch * _smash_punch * 9.0 + _grind_fov + _wj_fov + _charge_fov 		+ _speed_fov + (_fever.fov_add if _fever != null else 0.0)

	# Tilt toward new lane — gentle, barely-there weight
	var cur_lane: int = player.current_lane
	if cur_lane != _cam_prev_lane:
		var dir: int = cur_lane - _cam_prev_lane
		_cam_tilt = clamp(_cam_tilt + dir * 0.6 * cam_fs, -1.2, 1.2)
		_cam_prev_lane = cur_lane
	_cam_tilt = lerpf(_cam_tilt, 0.0, delta * 7.0)

	# Arc lean — smooth z-roll that builds into corners and unwinds after.
	# arc_bank_raw (-1..1) is also forwarded to the player for character banking.
	# Corner lean stays (it is the turn, not a flourish) but gentler.
	var ARC_LEAN_MAX_DEG: float = 5.0 * lerpf(0.5, 1.0, cam_fs)
	var arc_lean_target: float = 0.0
	var arc_bank_raw:    float = 0.0
	while _arc_fx_cursor < _turn_arc_ends.size() \
			and _player_path_dist >= _turn_arc_ends[_arc_fx_cursor]:
		_arc_fx_cursor += 1
	for i in range(_arc_fx_cursor, _turn_junction_pds.size()):
		var arc_s: float = _turn_junction_pds[i]
		var arc_e: float = _turn_arc_ends[i]
		if _player_path_dist < arc_s:
			break   # arcs are in increasing path order - none later can be active
		if _player_path_dist >= arc_s and _player_path_dist < arc_e:
			var t: float         = (_player_path_dist - arc_s) / (arc_e - arc_s)
			var lean_sign: float = 1.0 if _turn_is_right[i] else -1.0
			arc_bank_raw    = sin(t * PI) * lean_sign
			arc_lean_target = ARC_LEAN_MAX_DEG * arc_bank_raw
			break
	_cam_arc_tilt = lerpf(_cam_arc_tilt, arc_lean_target, delta * 3.0)
	player.set_arc_bank(arc_bank_raw)

	_camera.rotation_degrees.z = _cam_tilt + _cam_arc_tilt 		+ (_fever.roll_deg if _fever != null else 0.0)


# ── Practice mode ─────────────────────────────────────────────────────────────
# Song select hands over Run.practice = {song, t0, t1, speed, loop, label,
# lead_beats, lives, ramp, demo, restart_at}. The level is built exactly as
# normal (same seed, so a loop is the same layout), then everything before the
# start is skipped silently, he is moved down the track to where the song will
# be, and the music starts there. At t1 it either reloads (loop) or shows the
# results. Nothing is saved.
#
# While practising:
#   C / Back        place a checkpoint where he is (kept for the session)
#   R / Y           back to the last checkpoint behind him (or the start)
#   Backspace       remove the checkpoint placed last
#   [ ] / D-pad ↓↑  slower / faster, live (50–150 %)
# Lives: UNLIMITED (cannot fail, falls are rescued), NORMAL (health counts; at
# zero, back to the last checkpoint) or ONE MISS (any miss sends him back).
# Speed-up raises the speed 5 % after every loop with no misses, up to 100 %.
# A lead-in starts that many beats before the chosen point (or checkpoint).

var _practice_on: bool = false
var _practice_t0: float = 0.0
var _practice_t1: float = INF
var _practice_speed: float = 1.0
var _practice_loop: bool = false
var _practice_pitch_fx: AudioEffectPitchShift = null
var _practice_lives: String = "inf"
var _practice_ramp: bool = false
var _practice_go_t: float = -1.0       # the point asked for (the lead-in runs up to it)
var _practice_go_shown: bool = false
var _practice_failing: bool = false
var _practice_flags: Array[Node3D] = []
const _PRACTICE_SPEEDS: Array[float] = [0.5, 0.6, 0.7, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5]
const _PRACTICE_MAX_CPS: int = 12


func _practice_setup() -> void:
	var pr: Dictionary = Run.practice
	if pr.is_empty() or Run.in_story_mode() or String(pr.get("song", "")) != Run.current_song_key:
		return
	_practice_on = true
	_practice_speed = clampf(float(pr.get("speed", 1.0)), 0.25, 1.5)
	_practice_loop = bool(pr.get("loop", false))
	_practice_t1 = float(pr.get("t1", INF))
	_practice_lives = String(pr.get("lives", "inf"))
	_practice_ramp = bool(pr.get("ramp", false))
	# NORMAL lives play with health for real; the other two cannot die.
	dev_no_death = _practice_lives != "normal"
	if bool(pr.get("demo", false)):
		_practice_add_demo()
	var spd: float = player.forward_speed
	var restart_at: float = float(pr.get("restart_at", -1.0))
	var asked: float = restart_at if restart_at >= 0.0 else float(pr.get("t0", 0.0))
	_practice_go_t = asked
	# The lead-in: a few beats of run-up before the point asked for.
	var lead_s: float = float(int(pr.get("lead_beats", 0))) * maxf(_runner_avg_beat_s, 0.2)
	var t0: float = maxf(0.0, asked - lead_s)
	# Never drop him into the middle of something that has to be entered from
	# its start: back up to just before it instead.
	for _pass in 2:
		if not _wj_slot_zs.is_empty() and is_finite(_wj_zone_start_z):
			var wz0: float = (_wj_zone_start_z - 30.0) / spd
			var wz1: float = (_wj_slide_end_z + 4.0) / spd
			if t0 > wz0 and t0 < wz1:
				t0 = maxf(0.0, wz0)
		for h: Dictionary in _smash_holds:
			if t0 > float(h["t0"]) - 2.5 and t0 < float(h["t1"]) + 0.6:
				t0 = maxf(0.0, float(h["t0"]) - 3.0)
		for seg: Dictionary in _drop_buildups:
			if t0 > float(seg["start_t"]) - _CHARGE_LEAD_S and t0 < float(seg["end_t"]):
				t0 = maxf(0.0, float(seg["start_t"]) - _CHARGE_LEAD_S - 0.5)
		for rs: Dictionary in _rap_segs:
			var r0: float = float(rs.get("start_t", 0.0))
			var r1: float = float(rs.get("end_t", 0.0))
			if t0 > r0 - 1.5 and t0 < r1:
				t0 = maxf(0.0, r0 - 2.0)
	_practice_t0 = t0
	_practice_build_flags()
	if t0 <= 0.05:
		_practice_t0 = 0.0
		return
	# Everything before the start: judged and gone, without scoring.
	for i in mini(gate_nodes.size(), runner_plan.size()):
		if float(runner_plan[i].get("t", 0.0)) < t0 - 0.05:
			if i < gate_judged.size():
				gate_judged[i] = true
				gate_success[i] = true
			if is_instance_valid(gate_nodes[i]):
				gate_nodes[i].visible = false
				gate_nodes[i].process_mode = Node.PROCESS_MODE_DISABLED
	if _smash != null:
		_smash.skip_before(t0)
	while _gameplay_pulse_index < gameplay_events.size() \
			and float(gameplay_events[_gameplay_pulse_index].get("t", 0.0)) < t0:
		_gameplay_pulse_index += 1
	while _world_index < world_events.size() \
			and float(world_events[_world_index].get("t", 0.0)) < t0:
		_world_index += 1
	# Move him to where the song will be.
	var here: float = _path_dist_of_player_unclamped()
	var pd: float = here + t0 * spd
	# On the path line: he stands ~0.5 below it, so this is a short settle
	# rather than the drop from the spawn height.
	var pos: Vector3 = _path_world_pos(pd, player.lane_xs[player.target_lane], 0.0)
	player.velocity = Vector3.ZERO
	player.global_position = pos
	_player_path_dist = pd
	if not _track_segs.is_empty():
		_last_seg_idx = _path_seg_idx_at(pd)
		var seg2: TrackSeg = _track_segs[_last_seg_idx] as TrackSeg
		player.set_forward_dir(seg2.direction, seg2.right, seg2.direction)
		player.set_track_center(_path_pos_at(pd))
		player.rotation.y = atan2(seg2.direction.x, seg2.direction.z)
	_update_gate_visibility()


func _practice_hud() -> void:
	if not _practice_on or _hud == null or not _hud.has_method("set_practice_tag"):
		return
	var cps: Array = Run.practice_checkpoints.get(Run.current_song_key, []) as Array
	var lives: String = {"inf": "", "normal": "  ·  LIVES ON", "onemiss": "  ·  ONE MISS"}.get(_practice_lives, "")
	_hud.set_practice_tag("PRACTICE%s  ·  %d%%%s%s%s\nC  CHECKPOINT   R  BACK TO IT   [ ]  SPEED" % [
		"  ·  DEMO" if bool(Run.practice.get("demo", false)) else "",
		roundi(_practice_speed * 100.0),
		"  ·  LOOP" if _practice_loop else "",
		("  ·  %d CP" % cps.size()) if not cps.is_empty() else "",
		lives])


## Slow-down: the whole game runs slower (physics, animation, effects), and the
## song with it, pitch-corrected so it stays in key. Jump arcs and the climb
## are identical in song time, so nothing becomes impossible at a low speed.
func _practice_apply_speed() -> void:
	if not (_practice_on or _mod_speed) or absf(_practice_speed - 1.0) < 0.001:
		return
	Engine.time_scale = _practice_speed
	music.pitch_scale = _practice_speed
	# PITCH FOLLOWS: the song simply plays faster or slower — higher or lower,
	# like a record — with no pitch correction, which is the cleanest sound.
	if _pitch_follow():
		return
	var bus: int = AudioServer.get_bus_index("Music")
	if bus >= 0:
		_practice_pitch_fx = AudioEffectPitchShift.new()
		_practice_pitch_fx.pitch_scale = 1.0 / _practice_speed
		# Quality over the defaults (oversampling 4): the phase vocoder smears
		# less between frames, which is most of the warble and metallic ring a
		# stretched song had. Costs a little more CPU on the music bus only.
		_practice_pitch_fx.oversampling = 16
		_practice_pitch_fx.fft_size = AudioEffectPitchShift.FFT_SIZE_2048
		AudioServer.add_bus_effect(bus, _practice_pitch_fx)


## Whether a changed speed should let the song's pitch move with it.
func _pitch_follow() -> bool:
	if _practice_on:
		return bool(Run.practice.get("pitch_follow", false))
	return String(_mod("pitch")) == "follow"


func _practice_restore_speed() -> void:
	Engine.time_scale = 1.0
	if _practice_pitch_fx != null:
		var bus: int = AudioServer.get_bus_index("Music")
		if bus >= 0:
			for k in range(AudioServer.get_bus_effect_count(bus) - 1, -1, -1):
				if AudioServer.get_bus_effect(bus, k) == _practice_pitch_fx:
					AudioServer.remove_bus_effect(bus, k)
		_practice_pitch_fx = null


## The end of the practice part.
func _practice_reached_end() -> void:
	if _practice_loop:
		# Speed-up: a loop with no misses earns 5 %, up to full speed.
		if _practice_ramp and _gates_missed == 0 and _practice_speed < 0.999:
			Run.practice["speed"] = minf(1.0, snappedf(_practice_speed + 0.05, 0.01))
			Run.practice["ramped"] = true
		_practice_reload(-1.0)   # same seed → the same layout again
		return
	_song_finish_pending = true
	_practice_restore_speed()
	player.forward_speed = 0.0
	player.velocity = Vector3.ZERO
	music.stop()
	_spawn_results_panel()


## Reloads the practice at song time `at` (a checkpoint), or at the part's own
## start when `at` is negative. Same seed, so the same layout.
func _practice_reload(at: float) -> void:
	Run.practice["restart_at"] = at
	Run.practice["speed"] = _practice_speed if not Run.practice.has("ramped") \
		else float(Run.practice.get("speed", _practice_speed))
	_practice_restore_speed()
	get_tree().reload_current_scene()


## Failed under NORMAL or ONE MISS: a beat of red, then back to the last
## checkpoint behind him (or the start of the part).
func _practice_fail() -> void:
	if _practice_failing:
		return
	_practice_failing = true
	_song_finish_pending = true
	if player != null:
		player.input_disabled = true
	_hud_flash_color(Color(1.0, 0.15, 0.2, 0.35), 0.5)
	if _hud != null and _hud.has_method("show_callout"):
		_hud.show_callout("BACK TO CHECKPOINT", Color(1.0, 0.35, 0.45), 0.5, 0.4)
	GameConfig.rumble(0.5, 0.8, 0.3)
	var at: float = _practice_cp_before(_song_time())
	get_tree().create_timer(0.75 * maxf(_practice_speed, 0.5)).timeout.connect(
		func() -> void: _practice_reload(at))


## The latest checkpoint at least half a second behind song time t, or -1.
func _practice_cp_before(t: float) -> float:
	var best: float = -1.0
	for cp: float in (Run.practice_checkpoints.get(Run.current_song_key, []) as Array):
		if cp < t - 0.5 and cp > best and cp >= float(Run.practice.get("t0", 0.0)) - 0.01:
			best = cp
	return best


func _practice_key(event: InputEvent) -> bool:
	var k := event as InputEventKey
	var j := event as InputEventJoypadButton
	var code: int = k.physical_keycode if k != null else -1
	var btn: int = j.button_index if j != null else -1
	if code == KEY_C or btn == JOY_BUTTON_BACK:
		_practice_place_cp()
		return true
	if code == KEY_R or btn == JOY_BUTTON_Y:
		_practice_reload(_practice_cp_before(_song_time()))
		return true
	if code == KEY_BACKSPACE:
		var cps: Array = Run.practice_checkpoints.get(Run.current_song_key, []) as Array
		if not cps.is_empty():
			cps.pop_back()
			_practice_build_flags()
			_practice_hud()
			_practice_toast("CHECKPOINT REMOVED")
		return true
	if code == KEY_BRACKETLEFT or btn == JOY_BUTTON_DPAD_DOWN:
		_practice_step_speed(-1)
		return true
	if code == KEY_BRACKETRIGHT or btn == JOY_BUTTON_DPAD_UP:
		_practice_step_speed(1)
		return true
	return false


func _practice_place_cp() -> void:
	if _smash != null and _smash.is_mashing():
		return   # every press is the mash there
	var t: float = _song_time()
	var key: String = Run.current_song_key
	if not Run.practice_checkpoints.has(key):
		Run.practice_checkpoints[key] = []
	var cps: Array = Run.practice_checkpoints[key]
	for cp: float in cps:
		if absf(cp - t) < 1.0:
			_practice_toast("ALREADY A CHECKPOINT HERE")
			return
	if cps.size() >= _PRACTICE_MAX_CPS:
		cps.pop_front()
	cps.append(t)
	_practice_build_flags()
	_practice_hud()
	_practice_toast("CHECKPOINT %d  ·  %d:%04.1f" % [cps.size(), int(t) / 60, fmod(t, 60.0)])
	GameConfig.rumble(0.3, 0.0, 0.08)


func _practice_step_speed(dir: int) -> void:
	var i: int = 6
	var best: float = INF
	for k in _PRACTICE_SPEEDS.size():
		if absf(_PRACTICE_SPEEDS[k] - _practice_speed) < best:
			best = absf(_PRACTICE_SPEEDS[k] - _practice_speed)
			i = k
	i = clampi(i + dir, 0, _PRACTICE_SPEEDS.size() - 1)
	if absf(_PRACTICE_SPEEDS[i] - _practice_speed) < 0.001:
		return
	_practice_restore_speed()
	_practice_speed = _PRACTICE_SPEEDS[i]
	Run.practice["speed"] = _practice_speed
	Run.practice.erase("ramped")
	music.pitch_scale = 1.0
	_practice_apply_speed()
	_practice_hud()
	_practice_toast("SPEED  %d%%" % roundi(_practice_speed * 100.0))


# ── Free-play modifiers ──────────────────────────────────────────────────────

## The ones that act once the level is built: speed, failing, helpers.
func _apply_mods() -> void:
	if _mods.is_empty():
		return
	var spd: float = float(_mod("speed"))
	if absf(spd - 1.0) > 0.001:
		_mod_speed = true
		_practice_speed = spd   # the practice slow-down machinery, reused
	if _mod_nofail or _mod_miss_limit > 0:
		dev_no_death = true      # no health death; misses decide instead
	if _mod_miss_limit > 0 and _hud != null:
		var hp: Variant = _hud.get("_hp_group")
		if hp is CanvasItem:
			(hp as CanvasItem).visible = false   # misses are the health now
	match String(_mod("helpers")):
		"shields":
			if _shield != null:
				_shield.held = ComboShield.MAX_HELD
				_shield.call("_refresh_hud")
		"purist":
			if _fever != null:
				_fever.queue_free()
				_fever = null
			if _shield != null:
				_shield.queue_free()
				_shield = null
	_mods_hud()


## The bottom-right tag (the practice one) says what is on and what it is worth.
func _mods_hud() -> void:
	if _mods.is_empty() or _hud == null or not _hud.has_method("set_practice_tag"):
		return
	var line: String = "MODS  ×%.2f  ·  %s" % [Modifiers.multiplier(_mods), " · ".join(Modifiers.summary(_mods))]
	if _mod_miss_limit > 0:
		line += "\nMISSES  %d / %d" % [_gates_missed, _mod_miss_limit]
	_hud.set_practice_tag(line)


# ── Practice settings in the pause menu ─────────────────────────────────────
# The same settings song select offers, for a controller (or anyone not using
# the live keys): speed, lives, loop, and the checkpoints.
enum PP { SPEED, LIVES, LOOP, PLACE, BACK, CLEAR }
const _PP_LIVES: PackedStringArray = ["inf", "normal", "onemiss"]
const _PP_LIVES_NAMES: PackedStringArray = ["UNLIMITED", "NORMAL", "ONE MISS"]


func _practice_pause_labels() -> Array[String]:
	var cps: Array = Run.practice_checkpoints.get(Run.current_song_key, []) as Array
	var li: int = maxi(0, _PP_LIVES.find(_practice_lives))
	return [
		"◀  SPEED  %d%%  ▶" % roundi(_practice_speed * 100.0),
		"◀  LIVES  %s  ▶" % _PP_LIVES_NAMES[li],
		"◀  LOOP  %s  ▶" % ("ON" if _practice_loop else "OFF"),
		"⚑  PLACE CHECKPOINT HERE",
		"⟲  BACK TO CHECKPOINT",
		"✕  CLEAR CHECKPOINTS  (%d)" % cps.size(),
	] as Array[String]


func _practice_pause_relabel() -> void:
	var labels: Array[String] = _practice_pause_labels()
	for k in labels.size():
		_menus.set_pause_label(LevelMenus.PAUSE_OPTIONS.size() + k, labels[k])
	_practice_hud()


## Left / right on a setting.
func _practice_pause_adjust(index: int, dir: int) -> void:
	if not _practice_on:
		return
	match index - LevelMenus.PAUSE_OPTIONS.size():
		PP.SPEED:
			_practice_step_speed(dir)
			Engine.time_scale = 1.0   # still paused: the menus run at full speed
		PP.LIVES:
			var li: int = posmod(maxi(0, _PP_LIVES.find(_practice_lives)) + dir, _PP_LIVES.size())
			_practice_lives = _PP_LIVES[li]
			Run.practice["lives"] = _practice_lives
			dev_no_death = _practice_lives != "normal"
		PP.LOOP:
			_practice_loop = not _practice_loop
			Run.practice["loop"] = _practice_loop
		_:
			return
	_practice_pause_relabel()


## Confirm on a practice entry. Settings step forward; the checkpoint entries
## act straight away.
func _practice_pause_pick(k: int) -> void:
	match k:
		PP.SPEED, PP.LIVES, PP.LOOP:
			_practice_pause_adjust(LevelMenus.PAUSE_OPTIONS.size() + k, 1)
		PP.PLACE:
			_practice_place_cp()
			_practice_pause_relabel()
		PP.BACK:
			var at: float = _practice_cp_before(_song_time() + 0.6)
			_resume_game()
			_practice_reload(at)
		PP.CLEAR:
			Run.practice_checkpoints.erase(Run.current_song_key)
			_practice_build_flags()
			_practice_pause_relabel()


func _practice_toast(text: String) -> void:
	if _paused:
		return
	if _hud != null and _hud.has_method("show_callout"):
		_hud.show_callout(text, UiStyle.GOLD, 0.45, 0.1)


## Demo: DemoPilot plays the part, perfectly, so it can be watched first.
## It ships with the game (the dev autoplay builds on it), so this works in an
## exported build too.
func _practice_add_demo() -> void:
	for c in get_children():
		if c is DemoPilot:
			return   # the dev autoplay is already driving
	var pilot := DemoPilot.new()
	pilot.section = self
	add_child(pilot)


## A gold flag beside the track at each checkpoint, so they can be seen coming.
func _practice_build_flags() -> void:
	for f: Node3D in _practice_flags:
		if is_instance_valid(f):
			f.queue_free()
	_practice_flags.clear()
	var half_w: float = _track_full_width() * 0.5
	var mat: ShaderMaterial = NeonMat.tube(UiStyle.GOLD, 5.0)
	for cp: float in (Run.practice_checkpoints.get(Run.current_song_key, []) as Array):
		var pd: float = cp * player.forward_speed
		var root := Node3D.new()
		world_fx_root.add_child(root)
		root.global_position = _path_world_pos(pd, half_w + 0.6, 0.0)
		root.rotation_degrees.y = _path_y_rot_at(pd)
		for part: Array in [[Vector3(0.08, 3.4, 0.08), Vector3(0, 1.7, 0)],
				[Vector3(0.9, 0.5, 0.05), Vector3(-0.45, 3.1, 0)]]:
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = part[0]
			mi.mesh = bm
			var m2: ShaderMaterial = mat.duplicate()
			m2.set_shader_parameter("box_size", part[0])
			mi.material_override = m2
			mi.position = part[1]
			mi.set_meta("no_cycle", true)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
		_practice_flags.append(root)
	# The start announcement after a speed-up loop.
	if bool(Run.practice.get("ramped", false)) and _hud != null:
		Run.practice.erase("ramped")
		_practice_toast("CLEAN LOOP  ·  SPEED  %d%%" % roundi(_practice_speed * 100.0))


## Anything between the camera and Meeko is a gate he has already passed. Left
## standing, a tall one fills the whole frame for the moment the camera rides
## through it (a block right after the charge-tunnel drop hid him completely).
## So a passed gate sinks into the floor as the camera closes in on it — late
## enough that its pass/miss reaction is still seen, early enough that the lens
## never ends up inside it.
func _sink_passed_gates() -> void:
	if _camera == null or player == null:
		return
	var off: Vector3 = _camera.global_position - player.global_position
	var cam_back: float = Vector2(off.x, off.z).length()
	if cam_back < 1.0:
		return
	var pd: float = _player_path_dist
	var n: int = mini(gate_nodes.size(), gate_world_zs.size())
	# Gates sorted by Z: skip the ones the camera is well past.
	while _sink_cursor < n and gate_world_zs[_sink_cursor] < pd - cam_back - 2.0:
		var g0: Node3D = gate_nodes[_sink_cursor]
		if is_instance_valid(g0) and g0.scale.y != 1.0:
			g0.scale = Vector3.ONE
		_sink_cursor += 1
	for i in range(_sink_cursor, n):
		var gz: float = gate_world_zs[i]
		if gz > pd:
			break
		var g: Node3D = gate_nodes[i]
		if not is_instance_valid(g) or not g.visible:
			continue
		var act: String = gate_actions[i] if i < gate_actions.size() else ""
		if act == "smash" or act.begins_with("wall"):
			continue
		# 0 while it is still more than (cam_back - 1.5) m ahead of the lens, 1 by
		# the time the lens is a metre short of it.
		var behind: float = pd - gz
		var k: float = clampf((behind - (cam_back - 3.2)) / 1.7, 0.0, 1.0)
		k = k * k * (3.0 - 2.0 * k)
		g.scale = Vector3(1.0, maxf(0.02, 1.0 - k), 1.0)


func _shake_camera() -> void:
	# Small impulse on miss — camera nudges slightly then recovers
	_cam_tilt = clamp(_cam_tilt - 1.2 * GameConfig.flash_scale(), -2.0, 2.0)


# ── World environment (neon cyberpunk look) ───────────────────────────────────
func _setup_world_environment() -> void:
	var env := Environment.new()

	# Sky, not a flat fill. The old BG_COLOR was most of why the background read
	# as empty: above the skyline there was literally nothing to look at.
	# shaders/world/night_sky.gdshader adds a gradient, a horizon glow, stars and
	# two nebula bands for roughly the cost of the flat colour it replaces.
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/world/night_sky.gdshader")
	sky_mat.set_shader_parameter("detail",
		2 if GraphicsQuality.get_setting("world_fx_spires", true) else 0)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	# Process the sky's radiance once: nothing in it moves fast enough to be
	# worth re-convolving every frame for ambient/reflection purposes.
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	_sky_mat = sky_mat

	# Ambient: very dim violet so dark areas don't go full black
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color  = Color(0.22, 0.06, 0.40, 1.0)
	env.ambient_light_energy = 0.18

	# Glow — punchy neon bloom; HDR threshold lowered so more surfaces contribute
	# Glow. These values only started mattering once the WorldEnvironment fix
	# below made this Environment the live one — until then the scene file's
	# much punchier settings (intensity 2.0, bloom 0.05, hdr_scale 2.5) were
	# what actually rendered, and swapping straight to the numbers here flattened
	# the neon badly.
	#
	# Two separate things caused that, and only one was obvious:
	#   • intensity was less than half the old value, and
	#   • bloom was more than DOUBLE it. bloom lifts every pixel, not just the
	#     bright ones, so raising it trades punchy neon for an even grey haze —
	#     it makes the scene glowier and the neon weaker at the same time.
	#
	# So: intensity back most of the way, bloom back to the old low value, and
	# the HDR threshold raised off 0.60 so dim surfaces stop contributing and
	# the bloom belongs to the neon again. Still short of the original 2.0,
	# which was over the top.
	env.glow_enabled    = true
	env.glow_normalized = true
	env.glow_intensity  = 1.22
	env.glow_strength   = 1.10
	env.glow_bloom      = 0.05
	# SCREEN, which is the middle ground between the two modes already tried.
	#
	# SOFTLIGHT deliberately restrains bloom on pixels that are already bright,
	# so the most saturated neon got the LEAST halo — raising intensity under it
	# just made the strips brighter with the same hard edge. ADDITIVE has no
	# roll-off at all, so the same neon stacked straight past white.
	#
	# SCREEN is 1-(1-a)(1-b): it blooms bright sources properly like additive,
	# but asymptotes at white instead of overshooting it, so it cannot produce
	# the blown-out frame additive did.
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	# Raised a notch off 0.70. This is the dial that tames electric zones, where
	# a lot of mid-bright surfaces bloom at once and stack; lifting the bar keeps
	# the brightest neon glowing while dropping the merely-lit stuff out of it.
	env.glow_hdr_threshold  = 0.85
	env.glow_hdr_scale      = 2.50
	# ── GLARE TAMING (trial) ──────────────────────────────────────────────────
	# Pulls the bloom back so the neon reads as neon instead of a white haze, and
	# so the newer effects stay readable. Delete this block to go back to the
	# look above.
	env.glow_intensity      = 1.0
	env.glow_hdr_threshold  = 1.0
	# ── end glare taming ──────────────────────────────────────────────────────

	# The halo itself. Godot only enables blur levels 3 and 5 by default, which
	# gives a tight glow that hugs the surface — the neon ends up bright but
	# without much bleed around it. Turning on the wider levels is what actually
	# produces a halo; intensity alone just makes the strip brighter, not glowier.
	# Level 1 stays off: it is the tightest blur and only adds shimmer.
	#
	# set_glow_level is ZERO-indexed while the inspector labels these 1-7, so
	# index 0 is level 1 and index 6 is level 7. Passing 7 is out of bounds.
	# Kept, but at roughly half the previous weights. The wide levels are what
	# give the neon a halo instead of a hard edge; opened up too far they smear
	# the whole frame into fog.
	env.set_glow_level(0, 0.0)    # level 1 - tightest, off
	env.set_glow_level(1, 0.20)   # level 2
	env.set_glow_level(2, 1.0)    # level 3 - on by default
	env.set_glow_level(3, 0.32)   # level 4
	env.set_glow_level(4, 1.0)    # level 5 - on by default
	env.set_glow_level(5, 0.16)   # level 6 - widens the halo
	env.set_glow_level(6, 0.0)    # level 7 - widest, off (this one smears)

	# Subtle depth fog — keeps the far end hazy
	env.fog_enabled        = true
	env.fog_light_color    = Color(0.12, 0.04, 0.25, 1.0)
	env.fog_light_energy   = 1.0
	env.fog_density        = _FOG_DENSITY
	# Hold fog off the sky itself — at full strength it washes the stars out and
	# the background goes back to being one flat colour.
	env.fog_sky_affect     = 0.20

	# Quality-tier extras: SSR / SSAO / SSIL / SDFGI / volumetric fog.
	#
	# Opt-in, and left off by default on purpose. These never reached the
	# renderer before the WorldEnvironment fix below, so the game's whole
	# performance profile was established without them; quietly switching them
	# on costs ~35-40 % of the frame rate on ultra. Options > Display >
	# Advanced Lighting turns them on.
	if GameConfig.advanced_lighting:
		GraphicsQuality.apply_environment_overrides(env)

	# Attach to the WorldEnvironment the scene ALREADY has, rather than adding a
	# second one.
	#
	# This whole function used to be dead code. The old version built its own
	# WorldEnvironment and add_child()'d it, on the belief that a later node
	# supersedes an earlier one — Godot does the opposite and keeps the FIRST
	# WorldEnvironment it finds, which is the one in Section_BeatRunner3D.tscn.
	# So none of the settings above ever reached the renderer, and neither did
	# the quality tier's environment pass: on ultra the scene rendered with
	# volumetric fog OFF while the tier asked for it on.
	var we: WorldEnvironment = null
	for c in get_children():
		if c is WorldEnvironment:
			we = c
			break
	if we == null:
		we = WorldEnvironment.new()
		add_child(we)
	we.environment = env
	_world_env = env
	_melody_env = env


# ── Floor grid lines ──────────────────────────────────────────────────────────
func _spawn_floor_grid() -> void:
	if player == null or player.lane_xs.size() < 2:
		return
	# Authored floor pieces bring their own lane lines — skip the procedural
	# purple divider lines entirely (floor visuals are asset-only).
	if _piece_lib != null and _piece_lib.has_type("straight"):
		return

	var end_path: float = _song_end_z()
	var line_h: float = 0.015
	var line_t: float = 0.035
	var grid_col: Color = Color(0.401, 0.117, 0.65, 0.0)

	# These lines are fully static (no per-frame recolor anywhere), every
	# lane-gap line shares the same width/height/color, and only length
	# varies per segment — an ideal MultiMesh target: one unit-length box
	# mesh, per-instance transform scales it to the right length. One draw
	# call for the whole track's divider grid instead of one MeshInstance3D
	# per lane-gap per segment.
	var xforms: Array[Transform3D] = []
	for seg_var in _track_segs:
		var seg: TrackSeg = seg_var as TrackSeg
		var seg_len: float = minf(seg.length, end_path - seg.path_start)
		if seg_len <= 0.0:
			break
		var seg_y_rot: float = rad_to_deg(atan2(seg.direction.x, seg.direction.z))
		var seg_mid: Vector3 = seg.origin + seg.direction * (seg_len * 0.5)

		for i in range(player.lane_xs.size() - 1):
			var lx: float = (player.lane_xs[i] + player.lane_xs[i + 1]) * 0.5
			var pos: Vector3 = seg_mid + seg.right * lx + Vector3(0.0, line_h * 0.5, 0.0)
			var basis := Basis.IDENTITY.scaled(Vector3(1.0, 1.0, seg_len))
			basis = basis.rotated(Vector3.UP, deg_to_rad(seg_y_rot))
			xforms.append(Transform3D(basis, pos))

	if xforms.is_empty():
		return

	var unit_mesh := BoxMesh.new()
	unit_mesh.size = Vector3(line_t, line_h, 1.0)

	var grid_mat := StandardMaterial3D.new()
	grid_mat.albedo_color               = grid_col
	grid_mat.metallic                   = 0.05
	grid_mat.roughness                  = 0.68
	grid_mat.emission_enabled           = true
	grid_mat.emission                   = grid_col
	grid_mat.emission_energy_multiplier = 1.4
	_floor_grid_mat = grid_mat

	var grid_mm := MultiMesh.new()
	grid_mm.transform_format = MultiMesh.TRANSFORM_3D
	grid_mm.mesh = unit_mesh
	grid_mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		grid_mm.set_instance_transform(i, xforms[i])

	var grid_mmi := MultiMeshInstance3D.new()
	grid_mmi.multimesh = grid_mm
	grid_mmi.material_override = grid_mat
	world_fx_root.add_child(grid_mmi)






# ── Song progress bar update ──────────────────────────────────────────────────
func _update_hud_progress(t_s: float) -> void:
	if _hud == null:
		return
	# The bar shows SONG progress, so the total is the audio's own length.
	#
	# It used to be _song_end_z() / forward_speed -- but _song_end_z() is TRACK
	# length, which adds 500 m of runout past the last note so the player cannot
	# run off the end of the geometry. At ~18 m/s that padded the bar with an
	# extra ~28 s, so the song always finished with the bar still short of full.
	if _song_total_duration <= 0.0:
		if music != null and music.stream != null:
			_song_total_duration = music.stream.get_length()
		if _song_total_duration <= 0.0:
			_song_total_duration = maxf(1.0, _last_event_t())   # no stream: chart end
	_hud.set_progress(clampf(t_s / _song_total_duration, 0.0, 1.0))


# ── Pause / resume ────────────────────────────────────────────────────────────
# The overlays themselves live in LevelMenus; what is left here is what pausing
# and resuming DO to the level.

## The Control that full-screen overlays parent themselves to. Prefer this over
## the old `_hud_flash.get_parent()` idiom, which is only still around because
## seven older call sites use it.
func _overlay_root() -> Control:
	if _hud != null:
		return _hud.overlay_root()
	if _hud_flash != null:
		return _hud_flash.get_parent() as Control
	return null


func _vp() -> Vector2:
	var vp: Viewport = get_viewport()
	return vp.get_visible_rect().size if vp != null else Vector2(1920, 1080)


func _pause_game() -> void:
	_warm_exit_screen()
	_paused = true
	Engine.time_scale = 1.0   # practice slow-down: menus run at full speed
	self.process_mode   = Node.PROCESS_MODE_ALWAYS  # keep input + HUD alive
	get_tree().paused   = true                       # freeze everything else
	music.stream_paused = true
	player.set_physics_process(false)
	player.set_process(false)
	var extra: Array[String] = []
	if _practice_on:
		extra = _practice_pause_labels()
	_menus.open_pause(_overlay_root(), extra)


func _pause_confirm(option: int) -> void:
	if _practice_on and option >= LevelMenus.PAUSE_OPTIONS.size():
		_practice_pause_pick(option - LevelMenus.PAUSE_OPTIONS.size())
		return
	match option:
		0:  # Resume
			_resume_game()
		1:  # Restart — costs one life, reloads the game scene
			_resume_game()   # unpause first so scene change is clean
			if _practice_on:
				_practice_reload(-1.0)   # practice: the part's own start, no life spent
				return
			Run.song_lives -= 1
			var exhausted: bool = (Run.song_lives <= 0)
			if exhausted:
				# Same rules as dying out of lives (_trigger_death): roll until we
				# find a seed this song has never served, then record it. Restart
				# used to just randomize(), so it could hand back a layout already
				# played and never logged the new one either.
				_roll_fresh_seed()
				Run.song_lives = GameConfig.lives_per_song
			get_tree().reload_current_scene()
		2:  # Main Menu
			_resume_game()
			Run.practice   = {}
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file("res://scenes/Main.tscn")
		3:  # Song Select / Story Map
			_resume_game()
			Run.practice   = {}
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file(Run.level_exit_scene())
		4:  # Calibrate Audio — overlay calibrator on top of paused game
			_launch_audio_calibrator()


func _launch_audio_calibrator() -> void:
	# Hide the pause overlay while calibrating (it comes back on cancel/complete).
	_menus.set_pause_visible(false)
	var cal: Node = load("res://scripts/AudioCalibrator.gd").new()
	cal.calibration_complete.connect(func(_ms: float) -> void:
		_menus.set_pause_visible(true)
	)
	cal.calibration_cancelled.connect(func() -> void:
		_menus.set_pause_visible(true)
	)
	add_child(cal)   # Section is PROCESS_MODE_ALWAYS while paused — calibrator inherits it


func _resume_game() -> void:
	# Back into the song: the map warmed on pause is not needed after all.
	Preload.drop("map")
	self.process_mode   = Node.PROCESS_MODE_INHERIT  # restore normal processing
	get_tree().paused   = false                       # unfreeze everything
	_paused = false
	music.stream_paused = false
	if (_practice_on or _mod_speed) and _level_started:
		Engine.time_scale = _practice_speed
	# Only hand physics back if the level is actually running. Pausing during the
	# countdown and resuming used to switch physics on regardless, so the runner
	# started moving (forward_speed is applied whether or not input is enabled)
	# before the music had started — desyncing the whole chart.
	player.set_physics_process(_level_started and not _sync_hold)
	player.set_process(true)

	_menus.close_pause()


func _mark_gate_result(idx: int, success: bool) -> void:
	if idx < 0 or idx >= gate_nodes.size():
		return
	_on_gate_scored(success)
	if not _song_finish_pending:
		var sact: String = gate_actions[idx] if idx < gate_actions.size() else ""
		if sact.begins_with("wall"):
			_sec_add("climb", 1.0 if success else 0.0)
		elif sact in ["left", "right", "jump", "slide"]:
			_sec_add("gates", 1.0 if success else 0.0)
	if success and not _song_finish_pending:
		_apply_timing_grade(idx)
	if not _song_finish_pending:
		if success:
			GameConfig.rumble(0.35, 0.0, 0.06)
		else:
			GameConfig.rumble(0.2, 0.6, 0.18)
	var gate: Node3D = gate_nodes[idx]
	var hit_color: Color = Color(0.30, 1.00, 0.40, 1.0) if success else Color(1.00, 0.20, 0.20, 1.0)

	# Grab the gate's original colour BEFORE overwriting it, so the echo uses it.
	# Sourced from _gate_cycle_mats rather than gate.get_children(): every mesh
	# lives under the "VisRoot" child, so the old direct-children walk found no
	# MeshInstance3D at all and this whole flash quietly did nothing.
	var flash_mats: Array[Material] = _gate_cycle_mats[idx] if idx < _gate_cycle_mats.size() else []
	var gate_color: Color = Color(1.0, 1.0, 1.0, 1.0)
	if not flash_mats.is_empty() and flash_mats[0] != null:
		gate_color = NeonMat.get_tint(flash_mats[0])
		gate_color.a = 1.0

	for mat: Material in flash_mats:
		if mat == null:
			continue
		NeonMat.set_tint(mat, hit_color)
		# Relative, not absolute. The old code set 1.35 flat, which brightened a
		# StandardMaterial3D whose base was 0.35 — but the world shaders sit at
		# 2–5.5, so the same literal would have DIMMED the gate on a clean hit.
		# Reduced flashing: the colour change carries the result (green / red)
		# without the brightness jump — the gate is right in front of the
		# camera on its beat, so this was one of the biggest flashes in the game.
		var fs_gate: float = GameConfig.flash_scale()
		if fs_gate >= 1.0:
			NeonMat.set_energy(mat, maxf(NeonMat.get_energy(mat) * 1.8, 4.0))
		else:
			NeonMat.set_energy(mat, NeonMat.get_energy(mat) * lerpf(1.0, 1.8, fs_gate))

	# Light burst on hit/miss at the gate position
	var flash := OmniLight3D.new()
	flash.light_color  = hit_color
	flash.light_energy = (2.5 if success else 1.2) * GameConfig.flash_scale()
	flash.omni_range   = 14.0
	flash.position     = gate.global_position + Vector3(0.0, 1.5, 0.0)
	world_fx_root.add_child(flash)
	var ftw := create_tween()
	ftw.tween_property(flash, "light_energy", 0.0, 0.35)
	ftw.tween_callback(flash.queue_free)

	# On a clean hit: ghost echo at the player's lane in the gate's own colour
	if success:
		_spawn_gate_echo(gate.global_position, gate_color)
	# Shards on a hit, the screen glitch on a miss (RunnerFlair).
	if _flair != null:
		_flair.on_gate(idx, success, gate_color)

# ── Timing grades ─────────────────────────────────────────────────────────────
# A hit gate is also graded on WHEN the press came, against the beat the gate
# sits on: PERFECT / GREAT / GOOD. It is a bonus on top of the gate's normal
# points (+50 % / +20 % / +0), so nothing scores less than it used to and old
# high scores stay comparable. Passing is unchanged — a GOOD is still a hit.
#
# The target is the press that puts him exactly right AT the beat: a jump that
# peaks over the gate (half its airtime early), a slide whose middle is under
# the bar (half its length early), a lane change that has arrived (a touch
# early). Pressing dead on the beat looks like the "rhythm" answer, but it
# cannot clear two jumps or slides close together — he is still in the air or
# the slide is still cooling down — so grading that would punish the timing
# the game actually needs. A lane gate he was already lined up for well in
# advance has nothing to time and is not graded.

const GRADE_PERFECT: int = 0
const GRADE_GREAT:   int = 1
const GRADE_GOOD:    int = 2
const GRADE_NAMES: PackedStringArray = ["PERFECT", "GREAT", "GOOD"]
const _GRADE_BONUS: PackedFloat32Array = [0.5, 0.2, 0.0]
const _GRADE_PERFECT_S: float = 0.07
const _GRADE_GREAT_S:   float = 0.14
const _GRADE_LANE_LEAD_S: float = 0.10
## [perfect, great, good] this run — the results screen reads it.
var grade_counts: PackedInt32Array = PackedInt32Array([0, 0, 0])


## The grade for a hit gate, or -1 when it has nothing to time.
func _grade_gate(idx: int) -> int:
	if idx >= runner_plan.size() or player == null:
		return -1
	var e: Dictionary = runner_plan[idx]
	var act: String = gate_actions[idx] if idx < gate_actions.size() else String(e.get("action", ""))
	var beat: float = float(e.get("t", 0.0))
	var press: float
	var target: float = beat
	match act:
		"jump":
			press = player.last_jump_song_t
			target = beat - player.jump_velocity / maxf(player.gravity, 0.1)   # half the airtime
		"slide":
			press = player.last_slide_song_t
			target = beat - player.slide_duration * 0.5
		"left", "right":
			press = maxf(player.last_left_song_t, player.last_right_song_t)
			target = beat - _GRADE_LANE_LEAD_S
			# Already there long before: nothing was timed.
			if press < beat - 0.6 or press > beat + 0.3:
				return -1
		_:
			return -1
	var d: float = absf(press - target)
	if d <= _GRADE_PERFECT_S:
		return GRADE_PERFECT
	if d <= _GRADE_GREAT_S:
		return GRADE_GREAT
	return GRADE_GOOD


## FeverMode tells the section when it kicks in: a gold flash, and the HUD
## combo flares gold.
func _fever_started() -> void:
	if _replay != null:
		_replay.mark(60.0, "FEVER", _song_time())
	_hud_flash_color(Color(1.0, 0.82, 0.25, 0.22 * GameConfig.flash_scale()), 0.4)
	if _hud != null:
		_hud.combo_flash(Color(1.6, 1.25, 0.3, 1.0), 0.08, 0.4)


func _apply_timing_grade(idx: int) -> void:
	var g: int = _grade_gate(idx)
	if g < 0:
		return
	grade_counts[g] += 1
	if _mod_precision and g == GRADE_GOOD:
		_combo = 0
		if _hud != null:
			_hud.combo_flash(Color(1.0, 0.6, 0.2, 1.0), 0.05, 0.2)
		_update_hud_score()
	if _fever != null:
		_fever.on_grade(g)
	_perfect_streak = _perfect_streak + 1 if g == GRADE_PERFECT else 0
	if _replay != null and _perfect_streak >= 10 and _perfect_streak % 10 == 0:
		_replay.mark(minf(30.0 + float(_perfect_streak) * 0.5, 75.0),
			"%d PERFECTS" % _perfect_streak, _song_time())
	var base: int = 1000 if _is_electric_at(_song_time()) else 500
	var bonus: int = int(float(base * _score_multiplier()) * _GRADE_BONUS[g])
	if bonus > 0:
		_score += bonus
		_update_hud_score()
	if _hud != null and _hud.has_method("show_judgement"):
		_hud.show_judgement(g)


## Slot pool for the hit echo.
##
## This used to allocate a QuadMesh, a StandardMaterial3D and a MeshInstance3D
## on every clean hit and free them 0.7 s later — on a 567-gate song that is
## well over a thousand short-lived resources thrown at the collector during
## gameplay. Same slot-recycling shape as WorldFxPool: the mesh is built once
## and shared, each slot keeps its own material for its own colour and fade.
const _ECHO_SLOTS: int = 8
var _echo_nodes: Array[MeshInstance3D] = []
var _echo_mats:  Array[StandardMaterial3D] = []
var _echo_tws:   Array[Tween] = []
var _echo_cur:   int = 0

func _build_echo_pool() -> void:
	var qm := QuadMesh.new()
	qm.size = Vector2(lane_blocker_width * 1.05, lane_blocker_height * 1.05)
	for i in range(_ECHO_SLOTS):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode   = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode    = BaseMaterial3D.CULL_DISABLED
		var mi := MeshInstance3D.new()
		mi.mesh              = qm
		mi.material_override = mat
		mi.visible           = false
		mi.set_meta("no_cycle", true)   # the echo carries the gate's own colour
		world_fx_root.add_child(mi)
		_echo_nodes.append(mi)
		_echo_mats.append(mat)
		_echo_tws.append(null)


func _spawn_gate_echo(gate_world_pos: Vector3, echo_color: Color) -> void:
	# A translucent ghost of the gate that pulses outward and fades on a clean hit.
	# Positioned on the player's current lane so it feels personal. Very subtle.
	if _echo_nodes.is_empty():
		return
	var i: int = _echo_cur % _echo_nodes.size()
	_echo_cur = i + 1
	# Recycling the oldest echo is always better than allocating mid-song.
	var old: Tween = _echo_tws[i]
	if old != null and old.is_valid():
		old.kill()

	var mi:  MeshInstance3D      = _echo_nodes[i]
	var mat: StandardMaterial3D  = _echo_mats[i]
	mat.albedo_color = Color(echo_color.r, echo_color.g, echo_color.b, 0.10)
	mi.scale   = Vector3.ONE
	mi.visible = true

	# Place at gate world position, offset laterally to the player's current lane
	var lane_lateral: float = player.lane_xs[player.current_lane]
	var rgt: Vector3 = _path_right_at(_player_path_dist)
	mi.global_position = Vector3(
		gate_world_pos.x + rgt.x * lane_lateral,
		lane_blocker_height * 0.5,
		gate_world_pos.z + rgt.z * lane_lateral)
	# A QuadMesh faces +Z, and these pooled nodes are built once and never
	# rotated again. That happens to be square-on to the camera while the track
	# runs down the Z axis and exactly edge-on - i.e. invisible - one corner
	# later, which is why the hit echo quietly stopped appearing after a turn.
	mi.rotation_degrees.y = _path_y_rot_at(_player_path_dist)

	# Expand outward and fade to nothing over ~0.7 s
	var tw := create_tween().set_parallel(true)
	tw.tween_property(mi,  "scale",
			Vector3(2.0, 2.0, 1.0), 0.70
		).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color",
			Color(echo_color.r, echo_color.g, echo_color.b, 0.0), 0.70
		).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(func() -> void: mi.visible = false)
	_echo_tws[i] = tw


func _run_world_events(t_s: float) -> void:
	while _world_index < world_events.size():
		var e: Dictionary = world_events[_world_index]
		var ev_t: float = float(e.get("t", 0.0))
		if t_s < ev_t:
			return
		var pass_id: String = String(e.get("capture_pass", ""))
		var ev_dur: float   = float(e.get("dur", 0.0))   # > 0 for hold / long notes
		_pulse_world(pass_id, ev_dur)
		_world_index += 1


## Builds the pooled world-FX system. Halo radius comes from GameConfig
## and cannot change mid-run, so the ring geometry is baked into the pool here
## instead of being rebuilt on every melody event. Wisp count per side and
## whether spires run at all are quality-tier knobs — see GraphicsQuality.PRESETS.
func _build_fx_pool() -> void:
	var radius:   float  = GameConfig.halo_size
	var tube_r:   float  = clampf(radius * 0.1, 0.1, 0.1)
	# Halos are circles only — the eight polygon/star/heart variants were never
	# finished, so the picker and the point-tracing path are both gone. An empty
	# point list tells the pool to build its TorusMesh.
	_fx_pool = WorldFxPool.new()
	_fx_pool.setup(world_fx_root, _fx_tween_host, [], radius, tube_r,
		GameConfig.halo_dual_color,
		int(GraphicsQuality.get_setting("world_fx_wisps", 5)),
		bool(GraphicsQuality.get_setting("world_fx_spires", true)))

	_build_laser_rig()


## Beat-driven laser fixtures down both sides of the track. A fixed pool that
## re-seeds itself ahead of the player (see LaserRig), so the cost is flat no
## matter how long the song is.
func _build_laser_rig() -> void:
	# The player's own choice wins; LASER_COUNT_AUTO defers to the quality tier.
	var count: int = GameConfig.laser_count
	if count < 0:
		count = int(GraphicsQuality.get_setting("laser_fixtures", 14))
	count = clampi(count, 0, GameConfig.LASER_COUNT_MAX)
	if count <= 0:
		return
	var detail: int = 2 if bool(GraphicsQuality.get_setting("world_fx_spires", true)) else 0
	_laser_rig = LaserRig.new()
	_laser_rig.name = "LaserRig"
	add_child(_laser_rig)
	_laser_rig.setup(
		count,
		_track_full_width() * 0.5,
		_runner_avg_beat_s,
		_path_world_pos,
		_path_forward_at,
		detail)


## Authored Blender halo ("halo") — spawned instead of the procedural ring when
## one exists. Scaled to the configured halo size, spun like the procedural
## one, and faded through per-instance transparency so the authored materials
## are never modified (colour settings don't apply to authored halos).
func _spawn_authored_halo(note_dur: float) -> bool:
	var entry: Dictionary = (_piece_lib.first_of("halo") if _piece_lib != null else {})
	if entry.is_empty():
		return false
	var ahead:   float = player.forward_speed * 0.55
	var ring_pd: float = _player_path_dist + ahead
	if ring_pd >= _wj_zone_start_z and ring_pd <= _wj_zone_end_z:
		return true   # halos stay suppressed inside the wall-jump section

	var pivot := Node3D.new()
	pivot.position           = _path_world_pos(ring_pd, 0.0, 1.0)
	pivot.rotation_degrees.y = _path_y_rot_at(ring_pd)
	world_fx_root.add_child(pivot)

	var inst: Node3D = _piece_lib.instance(entry)
	var auth_r: float = maxf(0.1, float(entry.params.get("radius", 5.8)))
	inst.scale = Vector3.ONE * (GameConfig.halo_size / auth_r)
	pivot.add_child(inst)

	# Per-instance transparency fade — meshes share the authored materials,
	# so hundreds of hold-tunnel rings cost no extra material objects.
	var geoms: Array = []
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is GeometryInstance3D:
			(n as GeometryInstance3D).transparency = 1.0
			geoms.append(n)
		for c in n.get_children():
			stack.append(c)
	var fade := func(v: float) -> void:
		for g in geoms:
			(g as GeometryInstance3D).transparency = v

	var tw_in := _fx_tween_host.create_tween()
	tw_in.tween_method(fade, 1.0, 0.45, 0.15)

	var cam_behind: float = 4.0
	if _camera != null:
		var to_cam: Vector3 = pivot.position - _camera.global_position
		cam_behind = maxf(to_cam.dot(_path_forward_at(ring_pd)), 2.0)
	var time_to_cam_pass: float = ((ahead + cam_behind) / maxf(player.forward_speed, 1.0)) + 0.10
	time_to_cam_pass += maxf(0.0, note_dur)

	# Halos that bring their own animation loop spin themselves — the game's
	# random pivot spin would fight it. Fade + lifetime stay game-driven.
	if not bool(entry.get("animated", false)):
		var spin_speed: float = randf_range(0.4, 1.2)
		var spin_dir:   float = 1.0 if randf() > 0.5 else -1.0
		var spin_tween := _fx_tween_host.create_tween()
		spin_tween.tween_property(pivot, "rotation_degrees:z",
			360.0 * spin_dir * spin_speed, time_to_cam_pass + 5.00)
		if note_dur > 0.2:
			var inner_tween := _fx_tween_host.create_tween()
			inner_tween.tween_property(pivot, "rotation_degrees:y",
				pivot.rotation_degrees.y - 120.0 * spin_dir, note_dur * 0.5)

	var tw_out := _fx_tween_host.create_tween()
	tw_out.tween_interval(time_to_cam_pass)
	tw_out.tween_method(fade, 0.45, 1.0, 0.20)
	tw_out.tween_callback(pivot.queue_free)
	return true


func _spawn_halo_ring(note_dur: float = 0.0) -> void:
	if player == null or _fx_pool == null:
		return
	if _spawn_authored_halo(note_dur):
		return

	var ahead:   float = player.forward_speed * 0.55
	var ring_pd: float = _player_path_dist + ahead   # path distance of the ring

	# Suppress halos inside the wall-jump section
	if ring_pd >= _wj_zone_start_z and ring_pd <= _wj_zone_end_z:
		return

	var t_s:        float = _song_time()
	var init_col_a: Color = _current_halo_cycle_color(t_s)
	var init_col_b: Color = _current_halo_cycle_color_b(t_s) 		if GameConfig.halo_dual_color else init_col_a

	# Pivot sits at track centre at the ring's path distance.
	var ring_pos: Vector3 = _path_world_pos(ring_pd, 0.0, 1.0)

	# Stay visible until the camera clears the ring, then fade out. For hold notes
	# (note_dur > 0) add the hold duration so the halo persists for the full note.
	var cam_behind: float = 4.0
	if _camera != null:
		# Approximate camera-to-ring distance along the path direction
		var to_cam: Vector3 = ring_pos - _camera.global_position
		cam_behind = maxf(to_cam.dot(_path_forward_at(ring_pd)), 2.0)
	var time_to_cam_pass: float = ((ahead + cam_behind) / maxf(player.forward_speed, 1.0)) + 0.10
	time_to_cam_pass += maxf(0.0, note_dur)   # sustain for the full note length

	# In the dark of an electric zone the halo is a ring of lightning instead —
	# same place, same size, same lifetime. Past the halfway point of the fade
	# so the switch happens while the room is already mostly dark.
	if _menace != null and _elec_dark > 0.5 and _z_is_electric(ring_pd):
		_menace.spawn_ring(ring_pos, _path_forward_at(ring_pd),
			init_col_a, init_col_b, time_to_cam_pass)
		return

	var spin_speed: float = randf_range(0.4, 1.2)
	var spin_dir:   float = 1.0 if randf() > 0.5 else -1.0
	# Counter-rotating inner spin for the B ring (visual candy) — hold notes only.
	var inner_deg: float = (-120.0 * spin_dir) if note_dur > 0.2 else 0.0
	var inner_s:   float = (note_dur * 0.5)    if note_dur > 0.2 else 0.0

	_fx_pool.spawn_halo(ring_pos, _path_y_rot_at(ring_pd),
		init_col_a, init_col_b, time_to_cam_pass,
		360.0 * spin_dir * spin_speed, time_to_cam_pass + 5.00,
		inner_deg, inner_s)


## Spawns a tunnel of halo rings that builds gradually over the hold duration.
## Each ring is scheduled via a tween callback so it spawns at the player's
## actual position at that moment — creating a corridor that grows ring by ring.
func _spawn_hold_tunnel(note_dur: float) -> void:
	if player == null or note_dur < 0.25:
		_spawn_halo_ring(note_dur)
		return

	# NOTE: the 0.005 s spacing and 1880 cap below do NOT match the "every 0.40 s,
	# capped at 8" the comment used to claim — a 2 s hold asks for 401 rings. No
	# shipped chart reaches it (every beatmap in data/ tops out at dur = 0.10, so
	# note_dur > 0.25 never fires), but if one ever does, the halo pool caps the
	# burst at its slot count instead of spawning hundreds of rings.
	var ring_count: int = mini(WorldFxPool.HALO_SLOTS, maxi(2, int(note_dur / 0.005) + 1))
	var interval: float = note_dur / float(ring_count)

	# First ring fires immediately.
	_spawn_halo_ring(0.0)

	# Subsequent rings are scheduled one at a time. Because each callback
	# reads player.global_position when it fires, every ring lands just
	# ahead of wherever the player actually is at that moment.
	for i in range(1, ring_count):
		var delay: float = float(i) * interval
		var tw := _fx_tween_host.create_tween()
		tw.tween_interval(delay)
		tw.tween_callback(func() -> void: _spawn_halo_ring(0.0))


func _pulse_world(pass_id: String, note_dur: float = 0.0) -> void:
	if player == null:
		return
	var is_melody: bool = pass_id == "melody"
	var pulse_color: Color = melody_world_color if is_melody else fx_world_color
	if is_melody or pass_id == "fx":
		if note_dur > 0.25:
			_spawn_hold_tunnel(note_dur)
		else:
			_spawn_halo_ring(note_dur)
	if _fx_pool == null:
		return
	var vit: float        = _world_vitality
	var spire_pd_ahead: float = randf_range(0.0, 5.0)
	var spire_pd: float      = _player_path_dist + spire_pd_ahead

	# ── 1. Rising light spires (both sides) ──────────────────────────
	# Tall thin columns erupt on both sides of the track, shoot upward,
	# bloom with light, then dissolve — like ghost pillars rising together.
	# Both sides get the same colour and energy, so these are hoisted out of the
	# loop; the pool owns the node, mesh and material for each one.
	var fs_mel: float = maxf(GameConfig.flash_scale(), 0.25)
	var spire_e: float = lerpf(2.5, 6.0, vit) * fs_mel
	var bloom_e: float = lerpf(1.8, 4.0, vit) * fs_mel
	for spire_lat: float in [-7.2, 7.2]:
		_fx_pool.spawn_spire(_path_world_pos(spire_pd, spire_lat, -0.8), pulse_color, spire_e)
		# Light bloom at spire peak
		_fx_pool.spawn_fx_light(_path_world_pos(spire_pd, spire_lat, 3.0),
			pulse_color, bloom_e, 0.80)

	# ── 3. Floating wisps ─────────────────────────────────────
	# Lit at the halo's own plane, well up the track, and then flown back down it
	# and out past the camera: the melody arrives from up ahead and washes over
	# the player. They used to hover at his elbow and drift up a couple of
	# metres, which put them where he never looks and gave them nowhere to go.
	#
	# Each one owns a route rather than a destination — the closure below is
	# sampled by the pool across the wisp's life, so the flight follows the
	# centreline through a corner instead of cutting the chord, and can carry a
	# sway and a climb at the same time.
	#
	# Count per side is a quality-tier knob (WorldFxPool.wisps_per_side); the
	# randomised radius rides on scale over one shared unit sphere instead of
	# generating a fresh SphereMesh per orb.
	var wsp_count: int   = _fx_pool.wisps_per_side
	var wisp_e:    float = lerpf(3.0, 7.0, vit)
	var w_from:    float = _player_path_dist + player.forward_speed * 0.55   # halo plane
	var half_w:    float = _track_full_width() * 0.5
	for side in [-1.0, 1.0]:
		for i in range(wsp_count):
			var lat0: float = side * randf_range(half_w * 0.30, half_w + 2.40)
			var lat1: float = lat0 + randf_range(-0.9, 0.9)
			# Kept low and climbing only a little. Higher up they crossed the
			# sight line to the gates, which is the one thing the player is
			# actually reading — down here they stay peripheral.
			var h0:   float = 0.15 + randf() * 0.60
			var h1:   float = h0 + 0.30 + randf() * 0.70
			var sway: float = randf_range(0.20, 0.55)
			var ph:   float = randf() * TAU
			var dur:  float = 0.62 + randf() * 0.24
			# Drifts backwards along the path on its own account, on top of the
			# player closing on it — together that puts the moment it sweeps past
			# the camera near the end of its life, so it leaves frame instead of
			# winking out in the middle of the screen.
			var w_to: float = w_from - (6.0 + randf() * 3.0)
			# One in five burns near-white, so the stream has highlights in it
			# rather than being one flat colour repeated ten times.
			var wc: Color = pulse_color.lightened(0.70 if randf() < 0.2 else randf() * 0.35)
			_fx_pool.spawn_wisp(func(t: float) -> Vector3:
				return _path_world_pos(
					lerpf(w_from, w_to, t),
					lerpf(lat0, lat1, t) + sin(ph + t * TAU) * sway,
					lerpf(h0, h1, t))
			, 0.05 + randf() * 0.07, wc, wisp_e, dur)

	# ── 4. Fog colour pulse ───────────────────────────────────
	# The world's atmospheric fog briefly absorbs the melody's colour —
	# a full-scene tint that feels cinematic without cluttering the track.
	if _melody_env != null:
		_fog_pulse_col = pulse_color.darkened(0.50)
		_fog_pulse_k = GameConfig.flash_scale()

func _run_floor_beats(t_s: float) -> void:
	while _gameplay_pulse_index < gameplay_events.size():
		var e: Dictionary = gameplay_events[_gameplay_pulse_index]
		var ev_t: float = float(e.get("t", 0.0))
		if t_s < ev_t:
			return

		_pulse_floor_beat(t_s)
		_gameplay_pulse_index += 1


func _pulse_floor_beat(t_s: float) -> void:
	# Snap beat phase to 1 — decays in _process to drive per-frame brightness spikes
	_beat_phase   = 1.0
	_beat_cam_t   = 1.0   # camera FOV pulse
	_fever_beat_count += 1
	# Rumble: a soft tick on every beat, so the pad keeps time with the song.
	if not (player != null and player.is_grinding()):
		GameConfig.rumble(0.10, 0.0, 0.04)
	# The character punctuates the beat too, rather than free-running on its own
	# clock while the whole rest of the world pulses with the song.
	if player != null:
		player.pulse_beat()

	var vit: float = _world_vitality
	var pulse_color: Color = Color(1.0, 1.0, 1.0, 1.0)
	if GameConfig.color_cycle_affects_floor:
		pulse_color = _current_cycle_color(t_s)
	pulse_color = pulse_color.lightened(0.10)

	# Floor emission pulse — peak height and decay speed scale with vitality
	if _floor_material != null:
		# Reduced flashing: the floor still marks the beat, but as a soft swell
		# rather than the whole track flashing.
		var fs_floor: float = GameConfig.flash_scale()
		var peak: float = lerpf(0.15, 0.90, vit) * fs_floor
		_floor_material.emission_enabled = true
		_floor_material.emission = pulse_color
		_floor_material.emission_energy_multiplier = peak
		var tw: Tween = create_tween()
		tw.tween_property(_floor_material, "emission_energy_multiplier", 0.02,
			lerpf(0.25, 0.14, vit) / maxf(fs_floor, 0.5))
		tw.tween_property(_floor_material, "emission", Color(0.0, 0.0, 0.0, 1.0), 0.14)

	# Beat light burst at player — range and energy scale with vitality.
	# One pooled light, re-armed each beat (see _fx_beat_light).
	if player != null:
		if _fx_beat_light == null or not is_instance_valid(_fx_beat_light):
			_fx_beat_light = OmniLight3D.new()
			_fx_beat_light.light_energy = 0.0
			world_fx_root.add_child(_fx_beat_light)
		_fx_beat_light.light_color  = pulse_color
		_fx_beat_light.light_energy = lerpf(0.3, 2.2, vit) * GameConfig.flash_scale()
		_fx_beat_light.omni_range   = lerpf(6.0, 16.0, vit)
		_fx_beat_light.position     = player.global_position + Vector3(0.0, 2.2, 0.0)
		if _fx_beat_tween != null and _fx_beat_tween.is_valid():
			_fx_beat_tween.kill()
		_fx_beat_tween = create_tween()
		_fx_beat_tween.tween_property(_fx_beat_light, "light_energy", 0.0, lerpf(0.18, 0.32, vit))

	# Kick city / electric pulse — zone-aware: only drive the theme active at this beat
	if _is_electric_at(t_s):
		_elec_pulse_t = 1.0
	else:
		if _city != null:
			_city.strike()
	if _menace != null and player != null:
		_menace.on_beat(_is_electric_at(t_s), maxf(0.18, _runner_avg_beat_s),
			_player_path_dist, player.forward_speed, _elec_dark)

	# Spark burst around player
	_burst_sparks(vit, pulse_color)


# Bake a two-stop gradient into an ImageTexture so the image exists on the
# CPU immediately — avoids the "p_image.is_null()" rendering-thread error
# that GradientTexture1D triggers on its first update frame.
func _bake_gradient(c0: Color, c1: Color, width: int = 32) -> ImageTexture:
	var img := Image.create(width, 1, false, Image.FORMAT_RGBA8)
	for x in range(width):
		img.set_pixel(x, 0, c0.lerp(c1, float(x) / float(width - 1)))
	return ImageTexture.create_from_image(img)


func _ensure_spark_ambient() -> void:
	if _spark_ambient != null:
		return

	# Tiny bright sphere for each spark particle
	var sm := SphereMesh.new()
	sm.radius          = 0.055
	sm.height          = 0.11
	sm.radial_segments = 4
	sm.rings           = 2

	# Unshaded alpha material — particle color passes through as raw glow
	var mmat := StandardMaterial3D.new()
	mmat.shading_mode               = BaseMaterial3D.SHADING_MODE_UNSHADED
	mmat.transparency               = BaseMaterial3D.TRANSPARENCY_ALPHA
	mmat.vertex_color_use_as_albedo = true
	mmat.albedo_color               = Color(1.0, 1.0, 1.0, 1.0)
	sm.surface_set_material(0, mmat)

	# Alpha fade: bright at birth, invisible at death
	var ramp := _bake_gradient(Color(1.0, 1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.0))

	# Continuous ambient process material — large sphere covers the whole visible sky
	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape         = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pmat.emission_sphere_radius = 26.0      # fills visible play area
	pmat.direction              = Vector3(0.0, 1.0, 0.0)
	pmat.spread                 = 180.0     # all directions
	pmat.gravity                = Vector3(0.0, -0.6, 0.0)   # very gentle fall
	pmat.initial_velocity_min   = 0.4
	pmat.initial_velocity_max   = 2.0       # slow peaceful drift by default
	pmat.angular_velocity_min   = -180.0
	pmat.angular_velocity_max   =  180.0
	pmat.scale_min              = 0.5
	pmat.scale_max              = 2.8       # variety in size keeps it interesting
	pmat.color                  = Color(1.0, 0.55, 0.85, 1.0)
	pmat.color_ramp             = ramp
	_spark_ambient_mat = pmat

	var pe := GPUParticles3D.new()
	pe.process_material = pmat
	pe.draw_pass_1      = sm
	pe.amount           = 320
	pe.lifetime         = 3.2
	pe.one_shot         = false    # always streaming
	pe.emitting         = true
	pe.explosiveness    = 0.0      # steady trickle, not a burst
	pe.randomness       = 0.5
	pe.amount_ratio     = 0.35     # start at moderate density
	world_fx_root.add_child(pe)
	_spark_ambient = pe


func _burst_sparks(vit: float, _col: Color) -> void:
	# Velocity spike on beat — sparks suddenly fly faster, calming back each frame
	if _spark_ambient_mat == null:
		return
	_spark_ambient_mat.initial_velocity_min = lerpf(2.0, 5.5, vit)
	_spark_ambient_mat.initial_velocity_max = lerpf(5.0, 16.0, vit)


# ── 3D Speed streaks ──────────────────────────────────────────────────────────
# A tight burst out of the jacket, parented to the player so it rides every
# corner with him. Personal: HIS speed, in his own colour, going white-hot as
# the combo climbs and gold in overdrive.
#
# There was briefly a second layer here — a ring of streaks whipping past on
# every side. It read as noise around the thing the player is trying to watch,
# so it is gone; the burst is the whole effect.
#
# It runs TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY, which is what actually
# makes a streak read as a streak: the quad always faces the camera and always
# points along its own motion. The old emitter aligned nothing and leaned on a
# BoxMesh that was long in Z, which only describes the direction of travel while
# the track still runs down the Z axis.
#
# Colour is driven through ParticleProcessMaterial.color (one property write per
# frame) and brightness is folded into it — values above 1.0 bloom through the
# environment glow. The gradient texture only carries the alpha/falloff SHAPE,
# so it is baked once at build time and never touched again.

const _STREAK_MIN_COMBO:  float = 2.0    # nothing below the first multiplier
const _STREAK_FULL_COMBO: float = 15.0   # jacket burst is at full density here


## Additive, unshaded, double-sided — a light trail, not a solid object.
func _streak_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode               = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency               = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode                 = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_color               = Color(1.0, 1.0, 1.0, 1.0)
	m.cull_mode                  = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows    = true
	return m


## Hot head, coloured body, clean tail — as a multiplier over whatever colour
## the process material is carrying that frame.
func _bake_streak_ramp() -> ImageTexture:
	var img := Image.create(48, 1, false, Image.FORMAT_RGBA8)
	for x in range(48):
		var t: float = float(x) / 47.0
		var c: Color
		if t < 0.20:
			c = Color(1.0, 1.0, 1.0, 1.0).lerp(Color(0.92, 0.92, 0.92, 0.90), t / 0.20)
		elif t < 0.80:
			c = Color(0.92, 0.92, 0.92, 0.90).lerp(Color(0.30, 0.30, 0.30, 0.0), (t - 0.20) / 0.60)
		else:
			c = Color(0.0, 0.0, 0.0, 0.0)
		img.set_pixel(x, 0, c)
	return ImageTexture.create_from_image(img)


## Stretch on the way out, taper before death, so a streak is drawn rather than
## simply switched on and off.
func _bake_streak_curve(birth: float, peak: float, death: float) -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0,  birth))
	c.add_point(Vector2(0.22, peak))
	c.add_point(Vector2(1.0,  death))
	var ct := CurveTexture.new()
	ct.curve = c
	return ct


func _ensure_speed_streaks() -> void:
	if _speed_streaks != null or player == null:
		return

	# Y is the streak's LENGTH: Y_TO_VELOCITY aligns the mesh's Y axis with the
	# particle's direction of travel, whichever way that happens to point.
	var qm := QuadMesh.new()
	qm.size = Vector2(0.035, 0.80)   # was 0.045 × 1.10 — read as white bars
	qm.surface_set_material(0, _streak_material())

	var jc: Color = GameConfig.jacket_color

	var pmat := ParticleProcessMaterial.new()
	# Tight emission box — keeps streaks close to jacket centre so they look
	# like they burst out from inside the fabric rather than floating beside it.
	pmat.emission_shape       = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	# Shoulder-width and torso-tall, so the burst reads as coming off HIM rather
	# than out of a single point in the middle of his back.
	pmat.emission_box_extents = Vector3(0.26, 0.20, 0.02)
	pmat.direction            = Vector3(0.0, 0.0, -1.0)   # local −Z = straight back
	pmat.spread               = 9.0                       # fans out instead of collinear
	pmat.gravity              = Vector3.ZERO
	pmat.initial_velocity_min = 18.0
	pmat.initial_velocity_max = 26.0
	pmat.scale_min            = 0.70
	pmat.scale_max            = 1.00
	# Ends near zero, not at a fifth: whatever survives to the camera plane has
	# to be too small to register, because a billboarded quad half a metre from
	# the lens is a bar across the screen no matter how thin it is in metres.
	pmat.scale_curve          = _bake_streak_curve(0.35, 1.0, 0.08)
	pmat.color                = Color(jc.r, jc.g, jc.b, 1.0)
	pmat.color_ramp           = _bake_streak_ramp()
	_speed_streaks_mat = pmat

	var pe := GPUParticles3D.new()
	pe.process_material = pmat
	pe.draw_pass_1      = qm
	pe.amount           = 28
	# Short on purpose, and the single most important number here. The camera
	# rides 4.5 m off his back while he runs forward at ~18 m/s, so a streak
	# fired backwards closes on the lens at nearly 40 m/s. Anything still bright
	# and full-size when it gets there is a white bar across the whole screen.
	pe.lifetime         = 0.16
	pe.trail_enabled    = false   # the quad itself is the streak
	pe.transform_align  = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	pe.one_shot         = false
	pe.emitting         = true
	pe.explosiveness    = 0.0
	pe.randomness       = 0.35
	pe.amount_ratio     = 0.0
	# Particles travel far behind an emitter that is only ever a metre or so
	# wide, so the default culling box would pop them out early.
	pe.visibility_aabb  = AABB(Vector3(-6.0, -6.0, -32.0), Vector3(12.0, 12.0, 38.0))
	# Slightly higher (1.28 vs 1.05) to sit at jacket torso level.
	# Z = -0.06 puts the emitter at the back surface of the jacket (facing camera),
	# so streaks appear to burst out from inside the fabric.
	pe.position         = Vector3(0.0, 1.28, -0.06)
	player.add_child(pe)
	_speed_streaks = pe



func _update_speed_streaks() -> void:
	if _speed_streaks_mat == null or _speed_streaks == null:
		return
	# OVERDRIVE outranks the combo ramp outright: the ×100 window should look
	# like the fastest the game gets, whatever combo happens to be behind it.
	var od:      bool  = _charge_mult_timer > 0.0
	var combo_f: float = float(_combo)
	var flare:   float = _beat_phase * _beat_phase * GameConfig.flash_scale()   # snappier than raw phase

	var t: float = 1.0 if od else clampf(combo_f / _STREAK_FULL_COMBO, 0.0, 1.0)
	# A floor rather than a fade from zero: below ×2 there is no multiplier and
	# no streaks at all, and from there they are legible straight away and grow.
	# Ramping density up from nothing spent the first fifteen gates on an effect
	# too faint to see from the rear camera.
	var dens: float = 0.0 if (not od and combo_f < _STREAK_MIN_COMBO) \
		else lerpf(0.34, 1.0, t)
	# On the wall-jump climb he zig-zags sideways and up, so the burst sprays
	# diagonally across the frame instead of trailing behind him: keep a hint.
	var climbing: bool = _wj_climb_top_z >= 0.0 and is_finite(_wj_zone_start_z) 		and _player_path_dist >= _wj_zone_start_z and _player_path_dist < _wj_climb_top_z + 2.0
	if climbing:
		dens *= 0.25
	_speed_streaks.amount_ratio = clampf(dens + flare * 0.15, 0.0, 1.0)
	var vel: float = lerpf(12.0, 22.0, t) + flare * 8.0
	_speed_streaks_mat.initial_velocity_min = vel
	_speed_streaks_mat.initial_velocity_max = vel + 7.0
	# His own jacket colour, burning toward white as the combo climbs; gold once
	# overdrive is live. Brightness rides on the colour, so it can go overbright
	# and bloom without a second material write.
	var base: Color = Color(1.00, 0.82, 0.25) if od \
		else GameConfig.jacket_color.lerp(Color(1.0, 1.0, 1.0), t * 0.55)
	var energy: float = lerpf(0.95, 1.50, t) + flare * 0.60
	_speed_streaks_mat.color = Color(base.r * energy, base.g * energy, base.b * energy, 1.0)



# ── Footstep floor ripple ─────────────────────────────────────────────────────

func _check_footstep_ripple(delta: float) -> void:
	if not _fx_step_lights_on:
		return   # disabled on the lowest quality tier
	if player == null or not player.is_on_floor() or player.slide_timer > 0.0:
		_foot_prev_sin = 0.0   # reset so first step after landing is clean
		return

	# Mirror the player's run cycle frequency (3.2 Hz from BeatRunnerPlayer)
	_foot_cycle += delta * 3.2
	var s: float = sin(_foot_cycle * TAU)

	# Downward zero-crossing → right foot lands; upward → left foot lands.
	# The ±0.28 is a step to the SIDE, so it has to ride the path's right vector
	# — as a world-X offset it swung round to sit in front of and behind the
	# player once the track turned, putting both feet on the centre line.
	var foot_r: Vector3 = _path_right_at(_player_path_dist) * 0.28
	if _foot_prev_sin > 0.15 and s <= 0.0:
		_emit_footstep_ripple(
			player.global_position + foot_r + Vector3(0.0, 0.05, 0.0),
			Color(0.60, 0.08, 0.92), 1)   # right foot — purple (_COL_EYE_R)
	elif _foot_prev_sin < -0.15 and s >= 0.0:
		_emit_footstep_ripple(
			player.global_position - foot_r + Vector3(0.0, 0.05, 0.0),
			Color(0.10, 0.55, 1.00), 0)   # left foot  — blue  (_COL_EYE_L)
	_foot_prev_sin = s


## slot: 0 = left foot, 1 = right foot. Each foot owns one persistent light that
## is simply re-armed on every strike, so a three-minute song reuses two nodes
## instead of churning through roughly a thousand.
func _emit_footstep_ripple(pos: Vector3, col: Color, slot: int) -> void:
	# Small glow pulse at floor level — energy scales slightly with vitality
	var energy: float = lerpf(0.6, 1.4, _world_vitality)

	while _fx_step_lights.size() <= slot:
		var nl := OmniLight3D.new()
		nl.omni_range = 3.0
		nl.light_energy = 0.0
		# Fogged out long before this; no reason to cluster it at distance.
		nl.distance_fade_enabled = true
		nl.distance_fade_begin   = 90.0
		nl.distance_fade_length  = 30.0
		world_fx_root.add_child(nl)
		_fx_step_lights.append(nl)

	var fl: OmniLight3D = _fx_step_lights[slot]
	if not is_instance_valid(fl):
		return
	fl.light_color  = col
	fl.light_energy = energy
	fl.position     = pos

	var prev: Tween = _fx_step_tweens[slot]
	if prev != null and prev.is_valid():
		prev.kill()
	var tw := create_tween()
	tw.tween_property(fl, "light_energy", 0.0, 0.18)
	_fx_step_tweens[slot] = tw


func _update_gate_visibility() -> void:
	if player == null:
		return

	var beat_s: float   = max(0.20, _runner_avg_beat_s)
	var ahead_z: float  = max(min_gate_preview_distance, gate_preview_beats * beat_s * player.forward_speed)
	var behind_z: float = max(6.0, gate_keep_behind_beats * beat_s * player.forward_speed)
	# Gates get their geometry before they get shown, a few per frame.
	var prepare_z: float = ahead_z + GATE_PREPARE_EXTRA_M
	var builds_left: int = GATE_BUILDS_PER_FRAME

	var player_z: float = _player_path_dist   # path distance, not world Z

	# Advance lower-bound cursor past permanently-hidden/culled gates
	while _vis_start_idx < gate_nodes.size():
		var g: Node3D = gate_nodes[_vis_start_idx]
		if g != null and g.process_mode != Node.PROCESS_MODE_DISABLED \
				and gate_world_zs[_vis_start_idx] >= player_z - behind_z - 2.0:
			break
		_vis_start_idx += 1

	for i in range(_vis_start_idx, gate_nodes.size()):
		var gate: Node3D = gate_nodes[i]
		if gate == null:
			continue

		var dz: float = gate_world_zs[i] - player_z

		# Build it before it is wanted. Z-sorted, so this walks the track in
		# order and the budget simply moves on to the next one next frame.
		if not _gate_vis_built[i] and dz <= prepare_z and builds_left > 0:
			_build_gate_body(i)
			builds_left -= 1

		# Gates are Z-sorted — once we're too far ahead, stop
		if dz > prepare_z + 10.0:
			break

		# Culled gates are permanently hidden — never re-show them.
		if gate.process_mode == Node.PROCESS_MODE_DISABLED:
			continue

		var should_show: bool = (dz >= -behind_z and dz <= ahead_z)

		# First-time appearance: direction tied to gate type
		# jump → always from below, slide → always from above, others → cycle left/right
		# Last resort: something is about to be on screen that the per-frame
		# budget has not reached yet. Better a frame that costs a millisecond
		# than a gate that is not there.
		if should_show and not _gate_vis_built[i]:
			_build_gate_body(i)

		if should_show and not gate.visible and not _gate_animated[i]:
			_gate_animated[i] = true
			_play_gate_intro(i)

		# Electric zones: pause/resume arc tweens with gate visibility so they
		# don't burn CPU on gates hundreds of metres from the player.
		if gate_is_electric[i]:
			var ev := gate.get_node_or_null("VisRoot") as Node3D
			if ev != null:
				ev.process_mode = Node.PROCESS_MODE_INHERIT if should_show \
					else Node.PROCESS_MODE_DISABLED
		gate.visible = should_show


## Feeds the character the lateral offset of the next gate he still has to deal
## with, normalised to -1..1, so his head turns toward what is coming.
##
## Meeko reading the track ahead is the one trait the whole character is built
## on, and the authored clips physically cannot express it — head, neck and chest
## have no keyframes in any of the three. This is the input that makes it happen.
## Only lane gates steer the look; a jump or slide is straight ahead.
func _update_look_ahead() -> void:
	if player == null:
		return
	var pd:  float = _player_path_dist
	var max_lane_abs: float = absf(player.lane_xs[player.lane_xs.size() - 1])
	var look: float = 0.0
	for i in range(_judge_index, gate_nodes.size()):
		if i >= gate_judged.size():
			break
		if gate_judged[i]:
			continue
		var dz: float = gate_world_zs[i] - pd
		if dz < 0.0:
			continue
		if dz > 55.0:
			break   # too far to be worth turning his head for yet
		var act: String = gate_actions[i]
		if act == "left" or act == "right":
			var lane: int = clampi(int(runner_plan[i].get("post_lane", 1)),
				0, player.lane_xs.size() - 1)
			# Where that gate sits relative to where he is standing right now.
			if max_lane_abs > 0.0:
				look = clampf((player.lane_xs[lane] - player.lane_xs[player.current_lane])
					/ max_lane_abs, -1.0, 1.0)
		break
	player.set_look_lateral(look)


func _sort_event_by_t(a: Dictionary, b: Dictionary) -> bool:
	return float(a.get("t", 0.0)) < float(b.get("t", 0.0))

func _estimate_runner_avg_beat_s(beat_events: Array[Dictionary]) -> float:
	if beat_events.size() < 2:
		return 0.5

	var sum_dt: float = 0.0
	var count: int = 0
	for i in range(1, beat_events.size()):
		var t0: float = float(beat_events[i - 1].get("t", 0.0))
		var t1: float = float(beat_events[i].get("t", 0.0))
		var dt: float = t1 - t0
		if dt > 0.05 and dt < 2.0:
			sum_dt += dt
			count += 1

	if count <= 0:
		return 0.5

	return sum_dt / float(count)


## The two rifts that bookend a Story Mode level: one at the start line the
## player comes out of, one at the end of the song he goes into.
##
## Freeplay never sees them. The same chart played from the song list is the
## same level with no rifts in it, because in Freeplay the player did not arrive
## through one — the rift is the story's fiction, not the chart's.
##
## Both sit on the CENTRE of the lanes rather than in a lane. It is a doorway,
## not an obstacle, and anything standing in a lane on this track reads as
## something to dodge.
func _spawn_story_gateways() -> void:
	if not Run.in_story_mode():
		return

	var root := Node3D.new()
	root.name = "StoryGateways"
	add_child(root)

	# Middle of the lane spread, whatever the lane count happens to be: the
	# middle lane itself when there is an odd number, the centreline when even.
	var mid: float = 0.0
	if player != null and player.lane_xs.size() >= 2:
		mid = (player.lane_xs[0] + player.lane_xs[player.lane_xs.size() - 1]) * 0.5

	_story_entry_rift = _story_gateway(root, "story_in",
		player.forward_speed * STORY_GATE_START_S, mid)
	_story_exit_rift  = _story_gateway(root, "story_out", _story_end_path_dist(), mid)


func _story_gateway(root: Node3D, id: String, pd: float, lateral: float) -> StoryRift:
	var rift := StoryRift.new()
	rift.name = id
	root.add_child(rift)
	# Same rift the map is built from, so the one he steps into out there and the
	# one he comes out of in here are the same object with the same colour.
	rift.setup(id, "", Run.story_accent, STORY_GATE_FRAMES)
	rift.position = _path_world_pos(pd, lateral, 0.0)
	rift.rotation_degrees.y = _path_y_rot_at(pd)
	rift.set_revealed(true)
	return rift


## Where the song runs out, in path metres. Every distance on this track is
## time x forward_speed, so the end of the music is the end of the run.
func _story_end_path_dist() -> float:
	var secs: float = 0.0
	if music != null and music.stream != null:
		secs = music.stream.get_length()
	if secs <= 0.0:
		secs = maxf(1.0, _last_event_t())   # no stream: fall back to the chart
	return secs * player.forward_speed


## Reads the screen this level will go back to while it is still on screen.
##
## Only ever called when the level is already over or frozen — the song has
## stopped for a death, the game is paused, or the exit fade has started. A
## worker thread reading a few megabytes mid-song could cost a frame, and a
## dropped frame in a rhythm game is a missed note; none of these moments can
## drop anything the player would feel.
##
## The map gains the most from this: ~370 ms of its ~1.1 s is reading the baked
## city, and unlike a level it has no loading screen to do that behind.
func _warm_exit_screen() -> void:
	if not Run.in_story_mode():
		return
	Preload.warm("map", PackedStringArray([Run.level_exit_scene(), StoryMap.BAKED_CITY]))


## Story Mode's end of a level: no celebration, no results card, out through the
## rift and back to the map with the numbers in hand.
##
## Freeplay keeps both, and should. There, PLAY AGAIN sits on the results card
## and replaying on the spot is the point. In Story Mode that button would
## restart the level on the seed already sitting in Run, and a story level is
## meant to reshape on every attempt — the SETTLED note in StoryMap._enter_level
## is explicit about it. Taking the card away leaves the map as the only way
## back in, and the map is the thing that reseeds.
func _finish_story_run() -> void:
	_warm_exit_screen()
	Run.song_lives = GameConfig.lives_per_song
	_sync_hud_lives()
	# Read the score BEFORE the scene goes: _finalise_score() applies the perfect
	# bonus and writes the high score, and the map has no way to work any of it
	# out for itself.
	Run.story_result = _finalise_score()
	Run.on_story_level_cleared()

	if player != null:
		player.input_disabled = true
	if _story_exit_rift != null:
		_story_exit_rift.open_for_entry(0.0, STORY_EXIT_TIME)

	# Fade over the cut. The rift blazes out to fill the frame and the screen
	# goes with it, which is the same beat the map plays going the other way.
	var root: Control = _overlay_root()
	if root != null:
		var fade := ColorRect.new()
		fade.color = Color(0.0, 0.0, 0.0, 0.0)
		fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(fade)
		var tw := create_tween()
		tw.tween_interval(STORY_EXIT_TIME * 0.30)
		tw.tween_property(fade, "color:a", 1.0, STORY_EXIT_TIME * 0.60)

	await get_tree().create_timer(STORY_EXIT_TIME).timeout
	if not is_inside_tree():
		return
	get_tree().change_scene_to_file(Run.level_exit_scene())


## The run's final numbers: the perfect bonus applied, the high score written,
## the letter grade worked out.
##
## Split out of the results panel because Story Mode has no results panel and
## needs every one of these anyway. Cached and handed back on any later call: it
## MUTATES _score and writes to the save, and a perfect bonus quietly applying
## twice is not the kind of bug that announces itself.
# ── Per-section results ───────────────────────────────────────────────────────
# Each kind of section keeps a running score so the results screen can say
# what went well and what to work on: gates (hit rate), grind rails (sparks
# caught while riding), the wall-jump climb (ledges landed), the charge tunnel
# (final fill) and smash gates (presses against the target). Each is a 0..1
# sum over its attempts; the screen shows the average as a percentage and a
# letter. The best per section per song is kept, so a section can show NEW
# BEST even on a run that is not a new high score.

const SECTION_ORDER: PackedStringArray = ["gates", "grind", "climb", "charge", "smash"]
const SECTION_NAMES: Dictionary = {"gates": "GATES", "grind": "GRIND RAILS",
	"climb": "WALL JUMPS", "charge": "CHARGE TUNNEL", "smash": "SMASH GATES"}
var _sec_stats: Dictionary = {}   # key -> Vector2(sum, attempts)


func _sec_add(key: String, v: float) -> void:
	if _song_finish_pending:
		return
	var cur: Vector2 = _sec_stats.get(key, Vector2.ZERO)
	_sec_stats[key] = cur + Vector2(v, 1.0)


static func section_letter(pct: float) -> String:
	if pct >= 0.9999: return "S"
	if pct >= 0.90: return "A"
	if pct >= 0.75: return "B"
	if pct >= 0.60: return "C"
	if pct >= 0.40: return "D"
	return "F"


## [{key, name, pct, letter, detail, new_best, best}] for the sections this run had.
func _section_results() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var save_ok: bool = DevTools.may_save_score() and not _practice_on
	for key: String in SECTION_ORDER:
		if not _sec_stats.has(key):
			continue
		var st: Vector2 = _sec_stats[key]
		if st.y <= 0.0:
			continue
		var pct: float = st.x / st.y
		var detail: String
		match key:
			"gates": detail = "%d / %d" % [roundi(st.x), roundi(st.y)]
			"grind": detail = "%d / %d SPARKS" % [roundi(st.x), roundi(st.y)]
			"climb": detail = "%d / %d LEDGES" % [roundi(st.x), roundi(st.y)]
			"charge": detail = "%d%% FILL" % roundi(pct * 100.0)
			"smash": detail = "%d WALL%s" % [roundi(st.y), "" if roundi(st.y) == 1 else "S"]
			_: detail = ""
		var best: float = Save.get_section_best(Run.current_song_key, key)
		var new_best: bool = pct > best + 0.0001 and best >= 0.0
		if save_ok and pct > best:
			Save.set_section_best(Run.current_song_key, key, pct)
		out.append({"key": key, "name": SECTION_NAMES.get(key, key.to_upper()), "pct": pct,
			"letter": section_letter(pct), "detail": detail,
			"new_best": new_best and save_ok, "best": best})
	return out


func _finalise_score() -> Dictionary:
	if not _score_final.is_empty():
		return _score_final

	# Perfect-run bonus: x1.5 on score when zero misses
	var is_perfect: bool = (_gates_hit > 0 and _gates_missed == 0)
	if is_perfect:
		_score = int(float(_score) * 1.5)
	# Free-play modifiers: the whole score, by their combined multiplier.
	var mod_mult: float = Modifiers.multiplier(_mods) if not _mods.is_empty() else 1.0
	if not is_equal_approx(mod_mult, 1.0):
		_score = int(round(float(_score) * mod_mult))

	# Save high score and find out if it is a new record
	# DEVTOOLS — dev-assisted runs only reach the save when the console says so.
	var is_new_hs: bool = false
	if DevTools.may_save_score() and not _practice_on:
		is_new_hs = Save.save_high_score(Run.current_song_key, _score, _max_combo)
	var hs: Dictionary = Save.get_high_score(Run.current_song_key)

	# Letter grade
	var total_notes: int = _gates_hit + _gates_missed
	var acc: float = float(_gates_hit) / float(maxi(1, total_notes))
	var grade: String
	var grade_col: Color
	if _gates_missed == 0 and _gates_hit > 0:
		grade = "S";  grade_col = Color(1.00, 0.88, 0.20)   # gold
	elif acc >= 0.90:
		grade = "A";  grade_col = Color(0.30, 0.90, 1.00)   # cyan
	elif acc >= 0.75:
		grade = "B";  grade_col = Color(0.35, 1.00, 0.50)   # green
	elif acc >= 0.60:
		grade = "C";  grade_col = Color(1.00, 0.85, 0.25)   # yellow
	elif acc >= 0.40:
		grade = "D";  grade_col = Color(1.00, 0.55, 0.20)   # orange
	else:
		grade = "F";  grade_col = Color(1.00, 0.30, 0.30)   # red

	_score_final = {
		"sections": _section_results(),
		"timing": grade_counts,
		"practice": _practice_on,
		"mods_mult": mod_mult,
		"mods": " · ".join(Modifiers.summary(_mods)) if not _mods.is_empty() else "",
		"score": _score,
		"best": int(hs.get("score", 0)),
		"is_perfect": is_perfect,
		"is_new_high": is_new_hs,
		"grade": grade,
		"grade_color": grade_col,
		"max_combo": _max_combo,
		"hit": _gates_hit,
		"missed": _gates_missed,
		"accuracy": acc,
	}
	return _score_final


func _on_music_finished() -> void:
	if _song_finish_pending:
		return
	if _mod_speed:
		_practice_restore_speed()
	_song_finish_pending = true

	# Stop forward movement so the player doesn't run off the end of the
	# generated track floor during the celebration animation.
	player.forward_speed = 0.0
	player.velocity      = Vector3.ZERO

	# A song that ends mid-drop-buildup used to leave the tunnel standing and the
	# player locked in free-slide (lanes off) all the way through the celebration.
	# Tear it down, cashing in the charge first if they'd actually built one.
	if _charge_active:
		if _charge_building and not _charge_finalized:
			_charge_finalized = true
			_finalize_charge(_song_time())
		_despawn_charge_tunnel()

	# Story Mode goes out through the rift instead — no celebration, no results
	# card. See _finish_story_run().
	if Run.in_story_mode():
		_finish_story_run()
		return

	# Plenty of time for the celebration to breathe
	auto_quit_delay_s = 6.0

	_spawn_finish_lasers()
	_spawn_finish_confetti()
	_spawn_finish_orb_burst()

	# Screen flashes — rapid strobes at the start, then one final pulse
	var flash_times: Array[float] = [0.05, 0.20, 0.38, 0.58, 0.82, 1.10]
	var flash_cols: Array[Color] = [
		Color(1.0, 1.0, 1.0, 0.80),
		Color(1.0, 0.45, 0.85, 0.55),
		Color(0.40, 0.85, 1.00, 0.50),
		Color(1.0, 0.90, 0.30, 0.50),
		Color(0.80, 0.40, 1.00, 0.45),
		Color(1.0, 1.0, 1.0, 0.35),
	]
	for i in flash_times.size():
		var ft: float = flash_times[i]
		var fc: Color = flash_cols[i]
		var fct := get_tree().create_timer(ft)
		fct.timeout.connect(func() -> void:
			_hud_flash_color(fc, 0.28)
		)

	# Character celebration: rapid-fire jumps and slides — feels energetic
	var celebrate_acts: Array = [
		[0.10, "jump"], [0.33, "jump"], [0.57, "slide"],
		[0.80, "jump"], [1.00, "jump"], [1.20, "jump"],
		[1.40, "slide"],[1.63, "jump"], [1.83, "jump"],
		[2.03, "slide"],[2.23, "jump"], [2.43, "jump"],
		[2.63, "slide"],[2.87, "jump"], [3.10, "jump"],
	]
	for pair in celebrate_acts:
		var delay: float  = pair[0] as float
		var act:   String = pair[1] as String
		var ct := get_tree().create_timer(delay)
		ct.timeout.connect(func() -> void:
			player.request_action(act)
		)

	# Reset song lives for next attempt (they earned a clean slate by clearing)
	Run.song_lives = GameConfig.lives_per_song
	# Story Mode: this is the clear the map's reveal hangs off. No-op in Freeplay.
	Run.on_story_level_cleared()
	_sync_hud_lives()

	# Results panel slides in after the CLEAR! animation settles
	var panel_timer := get_tree().create_timer(1.30)
	panel_timer.timeout.connect(func() -> void:
		_spawn_results_panel()
	)


func _spawn_finish_lasers() -> void:
	var tw: float = _track_full_width()

	# Six lateral offsets from track centre — tight inner pair + wider mid + extreme outer
	var inner: float = tw * 0.5 + 3.0
	var mid:   float = tw * 0.5 + 6.5
	var outer: float = tw * 0.5 + 11.0
	var beam_lats: Array[float] = [
		-outer, -mid, -inner,
		 inner,  mid,  outer,
	]

	# Ten path-distance offsets ahead of player
	var beam_pd_offsets: Array[float] = [
		0.0, 5.0, 10.0, 16.0, 22.0,
		29.0, 37.0, 45.0, 54.0, 64.0,
	]

	var beam_colors: Array[Color] = [
		Color(1.00, 0.25, 0.60, 1.0),  # hot pink
		Color(0.65, 0.10, 1.00, 1.0),  # deep violet
		Color(0.20, 0.80, 1.00, 1.0),  # electric cyan
		Color(1.00, 0.85, 0.10, 1.0),  # gold
		Color(0.30, 1.00, 0.55, 1.0),  # neon mint
		Color(1.00, 0.45, 0.10, 1.0),  # blazing orange
		Color(0.90, 0.25, 1.00, 1.0),  # magenta
		Color(0.55, 1.00, 0.20, 1.0),  # lime
	]

	var beam_height: float = 80.0
	var beam_w:      float = 0.18
	var idx:         int   = 0

	for blat in beam_lats:
		for bpd_off in beam_pd_offsets:
			var col:   Color = beam_colors[idx % beam_colors.size()]
			# Stagger arrival — inner columns pop first, outer ones a beat later
			var delay: float = float(idx % beam_pd_offsets.size()) * 0.055 + float(idx) / float(beam_pd_offsets.size()) * 0.15

			# Tall glowing column — shoots up from the ground
			var beam: MeshInstance3D = _pieces.box_mesh(
				Vector3(beam_w, beam_height, beam_w), col)
			var bw: Vector3 = _path_world_pos(_player_path_dist + bpd_off, blat, beam_height * 0.5)
			beam.position = bw
			beam.scale.y  = 0.0
			var bmat: StandardMaterial3D = beam.material_override as StandardMaterial3D
			if bmat != null:
				bmat.emission_energy_multiplier = 18.0
			world_fx_root.add_child(beam)

			# Rise fast, then pulse emission energy to make it feel alive, then fall
			var hold_t: float = auto_quit_delay_s - delay - 1.0
			var btw := create_tween()
			btw.tween_interval(delay)
			btw.tween_property(beam, "scale:y", 1.0, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			# Pulse the glow a few times during the hold
			if bmat != null:
				btw.tween_property(bmat, "emission_energy_multiplier", 28.0, 0.18)
				btw.tween_property(bmat, "emission_energy_multiplier", 14.0, 0.25)
				btw.tween_property(bmat, "emission_energy_multiplier", 24.0, 0.18)
				btw.tween_property(bmat, "emission_energy_multiplier", 14.0, hold_t - 0.65)
			else:
				btw.tween_interval(hold_t)
			btw.tween_property(beam, "scale:y", 0.0, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			btw.tween_callback(beam.queue_free)

			# Wide-range point light — flares on rise then settles
			var bl := OmniLight3D.new()
			bl.light_color  = col
			bl.light_energy = 0.0
			bl.omni_range   = 28.0
			bl.position     = _path_world_pos(_player_path_dist + bpd_off, blat, 1.5)
			world_fx_root.add_child(bl)

			var ltw := create_tween()
			ltw.tween_interval(delay)
			ltw.tween_property(bl, "light_energy", 14.0, 0.10)
			ltw.tween_property(bl, "light_energy",  4.0, 0.30)
			ltw.tween_interval(maxf(0.2, hold_t - 0.40))
			ltw.tween_property(bl, "light_energy",  0.0, 0.35)
			ltw.tween_callback(bl.queue_free)

			idx += 1

	# Spinning diagonal sweep beams — one from each side
	for side in [-1, 1]:
		for wave in range(3):
			var sdelay: float = 0.30 + float(wave) * 1.80
			var sweep_pd: float = _player_path_dist + 8.0 + float(wave) * 12.0
			var sweep_pivot := Node3D.new()
			sweep_pivot.position = _path_world_pos(sweep_pd, float(side) * (tw * 0.5 + 1.0), 0.5)
			# Yawed onto the path so the rotation:z sweep below still swings the
			# beam ACROSS the track. Unrotated it swings along the direction of
			# travel instead, anywhere the run has turned off the Z axis.
			sweep_pivot.rotation_degrees.y = _path_y_rot_at(sweep_pd)
			world_fx_root.add_child(sweep_pivot)

			var sweep: MeshInstance3D = _pieces.box_mesh(Vector3(0.12, 45.0, 0.12),
				beam_colors[(wave * 2 + (side + 1) / 2) % beam_colors.size()])
			sweep.position = Vector3(0.0, 22.5, 0.0)
			var smat: StandardMaterial3D = sweep.material_override as StandardMaterial3D
			if smat != null:
				smat.emission_energy_multiplier = 20.0
			sweep_pivot.add_child(sweep)

			var stw := create_tween()
			stw.tween_interval(sdelay)
			stw.tween_property(sweep_pivot, "rotation:z",
				float(side) * TAU * 1.5, 2.40).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			stw.tween_callback(sweep_pivot.queue_free)

	# ── HUD "CLEAR!" overlay ─────────────────────────────────────────────────
	if _hud_flash == null:
		return

	var cl: CanvasLayer = _hud_flash.get_parent().get_parent() as CanvasLayer
	if cl == null:
		return
	var root: Control = _hud_flash.get_parent() as Control
	if root == null:
		return

	# "CLEAR!" label — slams in from huge scale, then pulses
	var clear_label := Label.new()
	clear_label.text = "CLEAR!"
	clear_label.anchor_left   = 0.5; clear_label.anchor_right  = 0.5
	clear_label.anchor_top    = 0.5; clear_label.anchor_bottom = 0.5
	clear_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	clear_label.grow_vertical   = Control.GROW_DIRECTION_BOTH
	clear_label.offset_left   = -320; clear_label.offset_right  = 320
	clear_label.offset_top    = -80;  clear_label.offset_bottom = 80
	clear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	clear_label.vertical_alignment   = VERTICAL_ALIGNMENT_CENTER
	clear_label.add_theme_font_override("font", UiStyle.display(900, 10.0))
	clear_label.add_theme_color_override("font_color", Color(1.00, 0.95, 0.30, 1.0))
	clear_label.add_theme_font_size_override("font_size", 92)
	clear_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.55))
	clear_label.add_theme_constant_override("outline_size", 10)
	clear_label.scale   = Vector2(3.2, 3.2)
	clear_label.modulate.a = 0.0
	clear_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(clear_label)

	# CLEAR! slams in — big → normal with a bounce, then colour pulses, then fades as results panel arrives
	var ctw := create_tween()
	ctw.parallel().tween_property(clear_label, "scale", Vector2(1.0, 1.0), 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	ctw.parallel().tween_property(clear_label, "modulate:a", 1.0, 0.18)
	ctw.tween_interval(0.30)
	# Colour-shift pulses: gold → white → pink → gold
	ctw.tween_interval(0.55)
	ctw.tween_property(clear_label, "modulate", Color(1.0, 1.0, 1.0, 1.0), 0.15)
	ctw.tween_property(clear_label, "modulate", Color(1.0, 0.45, 0.85, 1.0), 0.15)
	ctw.tween_property(clear_label, "modulate", Color(1.0, 0.95, 0.30, 1.0), 0.15)
	ctw.tween_property(clear_label, "scale", Vector2(1.10, 1.10), 0.10)
	ctw.tween_property(clear_label, "scale", Vector2(1.00, 1.00), 0.12)
	# Fade out as the results panel slides in
	ctw.tween_interval(0.30)
	ctw.parallel().tween_property(clear_label, "modulate:a", 0.0, 0.40)


# Shoots ~120 2-D confetti pieces across the HUD CanvasLayer.
func _spawn_finish_confetti() -> void:
	if _hud_flash == null:
		return
	var root: Control = _hud_flash.get_parent() as Control
	if root == null:
		return

	var palette: Array[Color] = [
		Color(1.00, 0.25, 0.55, 1.0),  # pink
		Color(1.00, 0.85, 0.10, 1.0),  # gold
		Color(0.20, 0.80, 1.00, 1.0),  # cyan
		Color(0.55, 0.22, 1.00, 1.0),  # purple
		Color(0.30, 1.00, 0.45, 1.0),  # mint
		Color(1.00, 0.50, 0.10, 1.0),  # orange
		Color(0.95, 0.95, 1.00, 1.0),  # white
		Color(0.85, 1.00, 0.25, 1.0),  # lime
	]

	var vp_w: float = float(get_viewport().get_visible_rect().size.x)
	var vp_h: float = float(get_viewport().get_visible_rect().size.y)

	# Three waves: burst at 0 s, 0.45 s, 0.90 s
	for wave in range(3):
		var wave_delay: float = float(wave) * 0.45
		var count: int = 40 + wave * 10

		for i in count:
			# Random start: top edge or left/right edge, spread more naturally
			var edge: int = randi() % 3   # 0=top, 1=left, 2=right
			var start_x: float
			var start_y: float
			match edge:
				0:
					start_x = randf_range(0.0, vp_w)
					start_y = randf_range(-40.0, -5.0)
				1:
					start_x = randf_range(-30.0, -5.0)
					start_y = randf_range(0.0, vp_h * 0.6)
				_:
					start_x = randf_range(vp_w + 5.0, vp_w + 30.0)
					start_y = randf_range(0.0, vp_h * 0.6)

			var w:   float = randf_range(6.0,  14.0)
			var h:   float = randf_range(8.0,  20.0)
			var col: Color = palette[randi() % palette.size()]

			var piece := ColorRect.new()
			piece.color       = col
			piece.size        = Vector2(w, h)
			piece.position    = Vector2(start_x, start_y)
			piece.rotation    = randf_range(0.0, TAU)
			piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
			root.add_child(piece)

			# Each piece flies across the screen with rotation and gentle arc
			var fall_x:  float = start_x + randf_range(-120.0, 120.0)
			var fall_y:  float = start_y + randf_range(vp_h * 0.7, vp_h * 1.3)
			var spin:    float = randf_range(-TAU * 2.0, TAU * 2.0)
			var dur:     float = randf_range(1.6, 3.2)
			var piece_delay: float = wave_delay + float(i) * 0.018

			var ptw := create_tween()
			ptw.tween_interval(piece_delay)
			ptw.parallel().tween_property(piece, "position:x", fall_x, dur).set_trans(Tween.TRANS_SINE)
			ptw.parallel().tween_property(piece, "position:y", fall_y, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			ptw.parallel().tween_property(piece, "rotation",   piece.rotation + spin, dur)
			ptw.parallel().tween_property(piece, "modulate:a", 0.0, dur * 0.4).set_delay(dur * 0.6)
			ptw.tween_callback(piece.queue_free)


# 3-D orb burst from the player — coloured diamonds fly outward like fireworks.
func _spawn_finish_orb_burst() -> void:
	var origin: Vector3 = player.global_position + Vector3(0.0, 1.2, 0.0)

	var orb_colors: Array[Color] = [
		Color(1.00, 0.25, 0.60, 1.0),
		Color(1.00, 0.85, 0.10, 1.0),
		Color(0.20, 0.80, 1.00, 1.0),
		Color(0.65, 0.10, 1.00, 1.0),
		Color(0.30, 1.00, 0.45, 1.0),
		Color(1.00, 0.45, 0.10, 1.0),
		Color(0.90, 1.00, 0.20, 1.0),
		Color(0.95, 0.50, 1.00, 1.0),
	]

	# Three waves of orbs — first is tight, later waves spread wider
	for wave in range(3):
		var wave_delay: float = float(wave) * 0.55
		var orb_count: int = 18 + wave * 6
		var speed_mul: float = 1.0 + float(wave) * 0.6

		for i in orb_count:
			var angle_h: float = float(i) / float(orb_count) * TAU
			var angle_v: float = randf_range(0.1, PI * 0.75)
			var spd:     float = randf_range(5.0, 12.0) * speed_mul
			var dir := Vector3(
				sin(angle_v) * cos(angle_h),
				cos(angle_v),
				sin(angle_v) * sin(angle_h)
			)
			var col: Color = orb_colors[i % orb_colors.size()]

			var orb_sz: float = randf_range(0.12, 0.32)
			var orb: MeshInstance3D = _pieces.box_mesh(Vector3(orb_sz, orb_sz, orb_sz), col)
			orb.position = origin
			orb.rotation = Vector3(randf_range(0, TAU),
								   randf_range(0, TAU),
								   randf_range(0, TAU))
			var omat: StandardMaterial3D = orb.material_override as StandardMaterial3D
			if omat != null:
				omat.emission_energy_multiplier = 22.0
			world_fx_root.add_child(orb)

			var end_pos: Vector3 = origin + dir * spd
			var dur: float = randf_range(0.8, 1.6)

			var otw := create_tween()
			otw.tween_interval(wave_delay)
			otw.parallel().tween_property(orb, "global_position", end_pos, dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			otw.parallel().tween_property(orb, "scale", Vector3(0.05, 0.05, 0.05), dur * 0.7).set_delay(dur * 0.3)
			otw.parallel().tween_property(orb, "rotation:y", orb.rotation.y + TAU * 2.0, dur)
			otw.tween_callback(orb.queue_free)


## The run is over: freeze the runner, settle the score, and hand the numbers to
## the results panel. The panel itself lives in LevelMenus; what it shows is
## decided here, because _finalise_score() is also what writes the high score.
func _spawn_results_panel() -> void:
	player.input_disabled = true
	var replay_on: bool = _replay != null and _replay.has_clip()
	_menus.open_results(_overlay_root(), {
		"replay": replay_on,
		"result": _finalise_score(),
		"score": _score,
		"gates_hit": _gates_hit,
		"gates_missed": _gates_missed,
		"max_combo": _max_combo,
	})
	if replay_on:
		_replay.play(_overlay_root())


func _end_confirm(option: int) -> void:
	match option:
		0:  # Play Again — relaunch with the same song key and mode
			get_tree().change_scene_to_file("res://scenes/GameScene.tscn")
		1:  # Song Select / Story Map
			Run.practice   = {}
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file(Run.level_exit_scene())
		2:  # Main Menu
			Run.practice   = {}
			Run.run_seed   = 0
			Run.song_lives = GameConfig.lives_per_song
			get_tree().change_scene_to_file("res://scenes/Main.tscn")


# Record where the floor void begins.  The scene's single flat floor is hidden
# in _ready; _spawn_path_floors() uses this value to clip segment floor length.
func _resize_floor_to(floor_end_z: float) -> void:
	if floor_end_z > 0.0:
		_floor_cutoff_dist = floor_end_z


func _prepare_floor_material() -> void:
	if floor_mesh == null:
		return

	var existing: Material = floor_mesh.get_active_material(0)
	if existing is StandardMaterial3D:
		_floor_material = (existing as StandardMaterial3D).duplicate(true)
	else:
		_floor_material = StandardMaterial3D.new()

	# Always stamp our desired base colour — do NOT read back from the material,
	# because the scene's existing material might be dark and would overwrite _floor_base_albedo.
	_floor_material.albedo_color = _floor_base_albedo

	_floor_material.emission_enabled = true
	_floor_material.emission = Color(0.0, 0.0, 0.0, 1.0)
	_floor_material.emission_energy_multiplier = 0.0

	floor_mesh.set_surface_override_material(0, _floor_material)

## Reference rate for _smooth_k. The decoration pass used to step once per
## RENDERED frame, so on the "max" tier (deco divisor 1) with the project's
## 120 fps cap every `lerpf(current, target, k)` below ran 120 times a second.
## Normalising to that rate is what makes the new scheduler preserve the look
## on max exactly; the lower tiers, which used to converge 2-4x slower purely
## because their frame divisor was bigger, now match it instead.
const _SMOOTH_REF_HZ: float = 120.0

## Frame-rate-independent smoothing factor.
##
## The decoration pass is full of raw `lerpf(current, target, k)` calls whose k
## silently assumed "once per frame". That was already wrong before this change
## — the same scene converged twice as fast at 120 fps as at 60, and slower
## again on every tier below max — and it would be wrong in a new way now that
## the pass runs at a tier-chosen rate. This converts the authored per-step k
## into the equivalent factor for an arbitrary dt, so the world settles at the
## same wall-clock speed on every machine, every tier and every frame rate.
func _smooth_k(k: float, dt: float) -> float:
	return 1.0 - pow(1.0 - k, dt * _SMOOTH_REF_HZ)


## Returns the accumulated wall time for `slot` when its visual tick is due this
## frame, otherwise 0.0. Slots that sit behind an early return (the colour cycle
## does not run while paused, for instance) simply stop accumulating, so they
## resume with the right dt rather than a backlog.
func _visual_tick(slot: int, delta: float) -> float:
	var acc: float = _tick_accum[slot] + delta
	if acc < _deco_interval:
		_tick_accum[slot] = acc
		return 0.0
	# Carry the overshoot forward rather than zeroing it. Zeroing threw away
	# the remainder, so all four accumulators converged to the same phase
	# within a few cycles and put every pass back on a single frame - exactly
	# the bunching the stagger exists to prevent. It measured as a bimodal
	# 95th-percentile process time: fine on runs where they stayed apart,
	# nearly double on runs where they collapsed together.
	var rem: float = fmod(acc, _deco_interval)
	var dt:  float = acc - rem
	_tick_accum[slot] = rem
	# A loading hitch must not hand the smoothing a multi-second dt.
	return minf(dt, 0.25)


func _smooth01(x: float) -> float:
	var y: float = clampf(x, 0.0, 1.0)
	return y * y * (3.0 - 2.0 * y)

const _CYCLE_RANDOM_SAT: float = 0.75
const _CYCLE_RANDOM_VAL: float = 0.95

## Deterministic-but-unpredictable hue for cycle stop `idx` — same idx always
## gives the same color (so the blend between two consecutive stops stays
## stable frame to frame), but consecutive idx values land on unrelated hues,
## which is what makes the running cycle read as genuinely random.
func _random_cycle_stop_color(idx: int) -> Color:
	var h: float = fposmod(sin(float(idx) * 12.9898) * 43758.5453, 1.0)
	return Color.from_hsv(h, _CYCLE_RANDOM_SAT, _CYCLE_RANDOM_VAL)

## Hue rotation applied per gate action on top of the cycle's current colour.
## Without this every gate on screen took the SAME random colour, which threw
## away the one thing the palette is actually load-bearing for: telling a jump
## gate from a slide gate at a glance. Fixed offsets rather than separate random
## streams so the four types can never drift close together by chance — they sit
## a quarter-turn apart on the wheel no matter where the cycle currently is.
const _ACTION_HUE_OFFSET: Dictionary = {
	"left":       0.000,
	"right":      0.250,
	"jump":       0.500,
	"slide":      0.750,
	"wall_left":  0.125,
	"wall_right": 0.125,
}

## `base` rotated by this action's offset, saturation/value/alpha untouched.
func _action_cycle_color(action: String, base: Color) -> Color:
	var off: float = float(_ACTION_HUE_OFFSET.get(action, 0.0))
	if is_zero_approx(off):
		return base
	return Color.from_hsv(fposmod(base.h + off, 1.0), base.s, base.v, base.a)


func _current_cycle_color(song_t: float) -> Color:
	if not color_cycle_enabled:
		# Cycle off: hold a single static color — whatever the player picked
		# in Options (Cycle Color A), no animation.
		return cycle_color_a

	# Cycle on: genuinely random — a fresh random hue every stop, smoothly
	# blended into the next. The Options A/B swatches are NOT used here on
	# purpose; randomness is the point once the cycle is enabled. Floor is
	# 0.05s just to keep the divide sane — the Options slider itself only
	# goes down to 0.2s (deliberately harsh/strobe-fast; player is warned).
	var period: float = max(0.05, color_cycle_period_s)
	var u: float = song_t / period
	var seg: int = int(floor(u))
	var t: float = _smooth01(u - float(seg))
	return _random_cycle_stop_color(seg).lerp(_random_cycle_stop_color(seg + 1), t)


## Independent random hue for HALOS — different hash than
## _random_cycle_stop_color on purpose, so halos and gates/floor/rail/world
## cycle to DIFFERENT colors at the same moment instead of all matching (that
## exact match was what read as halo color "spilling" onto nearby gates).
func _random_halo_stop_color(idx: int) -> Color:
	var h: float = fposmod(sin(float(idx) * 78.233) * 12543.789, 1.0)
	return Color.from_hsv(h, _CYCLE_RANDOM_SAT, _CYCLE_RANDOM_VAL)

## Halos: random when Color Cycle is on AND the "Halos" affect-toggle is on
## (own independent random stream, see above); otherwise held static at the
## player's own dedicated Halo Color A pick — never derived from anything
## gates/floor/rail are showing.
## Halos inside an electric zone wear the zone's colours instead of the
## cycle: the arc blue for A, violet for B, flaring toward white on the beat.
## Blended by _elec_dark, so they cross over with the blackout itself rather
## than snapping at the zone edge, and come back the same way.
const _ELEC_HALO_A: Color = Color(0.30, 0.78, 1.00)
const _ELEC_HALO_B: Color = Color(0.72, 0.38, 1.00)

func _zone_halo(col: Color, is_b: bool) -> Color:
	if _elec_dark <= 0.001:
		return col
	var z: Color = _ELEC_HALO_B if is_b else _ELEC_HALO_A
	z = z.lerp(Color(0.92, 0.97, 1.0), 0.45 * _elec_pulse_t * GameConfig.flash_scale())
	return col.lerp(z, _elec_dark)


func _current_halo_cycle_color(song_t: float) -> Color:
	return _zone_halo(_base_halo_color_a(song_t), false)


func _current_halo_cycle_color_b(song_t: float) -> Color:
	return _zone_halo(_base_halo_color_b(song_t), true)


func _base_halo_color_a(song_t: float) -> Color:
	if not color_cycle_enabled or not GameConfig.color_cycle_affects_halos:
		return GameConfig.halo_color_a
	var period: float = max(0.05, color_cycle_period_s)
	var u: float = song_t / period
	var seg: int = int(floor(u))
	var t: float = _smooth01(u - float(seg))
	return _random_halo_stop_color(seg).lerp(_random_halo_stop_color(seg + 1), t)

## Colour B for dual-colour halos.
##
## Colour B used to be pinned to the static GameConfig.halo_color_b even with
## the cycle running, so a dual-colour halo had one half drifting and one half
## frozen. It now walks the SAME random stop stream as A, offset a couple of
## stops along it — so both halves cycle, they stay in the same palette, and
## they never land on the same colour at the same moment (which would collapse
## the dual-colour look into a plain one).
const _HALO_B_STOP_OFFSET: int = 2

func _base_halo_color_b(song_t: float) -> Color:
	if not color_cycle_enabled or not GameConfig.color_cycle_affects_halos:
		return GameConfig.halo_color_b
	var period: float = max(0.05, color_cycle_period_s)
	var u: float = song_t / period
	var seg: int = int(floor(u)) + _HALO_B_STOP_OFFSET
	var t: float = _smooth01(u - floor(u))
	return _random_halo_stop_color(seg).lerp(_random_halo_stop_color(seg + 1), t)


func _spawn_track_decorations() -> void:
	var tw:      float = _track_full_width()
	var end_z:   float = _song_end_z()
	var end_path: float = end_z   # same numerical value — path distance to song end

	var gem_colors: Array[Color] = [
		Color(1.00, 0.35, 0.65, 1.0),   # pink
		Color(0.35, 0.78, 1.00, 1.0),   # blue
		Color(0.80, 0.35, 1.00, 1.0),   # purple
		Color(1.00, 0.85, 0.20, 1.0),   # gold
		Color(0.35, 1.00, 0.65, 1.0),   # mint
		Color(1.00, 0.55, 0.22, 1.0),   # orange
	]

	# ── 1. Floor-edge glow rails (per path segment) ───────────────────────────
	var rail_y:  float = 0.02
	var rail_cx: float = tw * 0.5 - 0.10

	# Margin clipped from each end of every segment so the strips don't stick out
	# perpendicular to the player at 90° corners.
	const CORNER_MARGIN: float = 10.0

	# ── Shared rail resources ────────────────────────────────────────────────
	# Every rail is the SAME colour and gets the SAME emission energy every
	# frame, so there is no reason for each one to own a private BoxMesh +
	# StandardMaterial3D. Arc corners are subdivided into 32 sub-segments of
	# ~1 m each, so the old per-segment allocation produced thousands of unique
	# meshes and materials, and _update_color_cycle then had to walk every
	# single one of them twice a frame. Sharing collapses those loops to one
	# write and lets the renderer batch the instances.
	#
	# Length is folded into scale.z against a unit-length (1 m) mesh — the
	# same trick _spawn_floor_grid already uses — so geometry is identical.
	var rail_col: Color = Color(0.96, 0.0, 0.016, 1.0)
	var rail_mesh := BoxMesh.new()
	rail_mesh.size = Vector3(0.06, 0.06, 1.0)
	var rail_shared_mat := StandardMaterial3D.new()
	rail_shared_mat.albedo_color               = rail_col
	rail_shared_mat.metallic                   = 0.05
	rail_shared_mat.roughness                  = 0.68
	rail_shared_mat.emission_enabled           = true
	rail_shared_mat.emission                   = rail_col
	rail_shared_mat.emission_energy_multiplier = 0.8
	_world_rail_mats.append(rail_shared_mat)

	for seg_var in _track_segs:
		var seg: TrackSeg = seg_var as TrackSeg
		var seg_clip_end: float = minf(seg.path_end(), end_path)
		# Arc sub-segments are ~2.8° apart — negligible visual overlap, no margin needed.
		# Straight segments still clip 10 m each end to avoid poking out at 90° junctions.
		var eff_margin: float = 0.0 if seg.length < 3.0 else CORNER_MARGIN
		var clip_start: float = seg.path_start + eff_margin
		var clip_end:   float = seg_clip_end   - eff_margin
		if clip_end <= clip_start:
			continue   # segment too short to show rails
		var clip_len: float   = clip_end - clip_start
		var clip_mid: float   = (clip_start + clip_end) * 0.5
		var seg_y_rot: float  = rad_to_deg(atan2(seg.direction.x, seg.direction.z))
		# Centre-point of the clipped strip along the path centre-line
		var strip_ctr: Vector3 = seg.origin + seg.direction * (clip_mid - seg.path_start)

		for side in [-1, 1]:
			var rail := MeshInstance3D.new()
			rail.mesh              = rail_mesh
			rail.material_override = rail_shared_mat
			rail.position = strip_ctr + seg.right * (float(side) * rail_cx) + Vector3(0.0, rail_y, 0.0)
			rail.rotation_degrees.y = seg_y_rot
			rail.scale.z = clip_len
			world_fx_root.add_child(rail)

	# ── 3. Gem + arch loop ────────────────────────────────────────────────────
	# Wider spacing = fewer nodes and looping tweens for the whole track.
	# Authored Blender pieces (gem / deco_arch / pad / haze_pillar) replace the
	# matching procedural meshes; spins, lights and beat pulsing stay identical.
	var gem_entry:     Dictionary = (_piece_lib.first_of("gem")         if _piece_lib != null else {})
	var darch_entry:   Dictionary = (_piece_lib.first_of("deco_arch")   if _piece_lib != null else {})
	var pad_entry:     Dictionary = (_piece_lib.first_of("pad")         if _piece_lib != null else {})
	var hpillar_entry: Dictionary = (_piece_lib.first_of("haze_pillar") if _piece_lib != null else {})

	# Decoration density is a quality setting: every gem cluster costs two nodes,
	# a looping spin tween and (per pair) an OmniLight3D, and every arch costs
	# another light, so halving the density on "low" halves all of that.
	# arch_spacing stays exactly 2x gem_spacing — the "is this a new arch slot"
	# test below relies on that ratio being a whole number.
	var gem_spacing:  float = maxf(8.0, float(GraphicsQuality.get_setting("gem_spacing_m", 32.0)))
	var arch_spacing: float = gem_spacing * 2.0
	var z:   float = gem_spacing
	var gem_i: int = 0

	while z < end_path - 5.0:
		var col: Color = gem_colors[gem_i % gem_colors.size()]
		var z_y_rot: float = _path_y_rot_at(z)

		# Spinning diamond gem on each side — spin tween only (no bob)
		for side in [-1, 1]:
			var gem_root := Node3D.new()
			gem_root.position = _path_world_pos(z, float(side) * (tw * 0.5 + 1.4), 1.7)
			world_fx_root.add_child(gem_root)

			if not gem_entry.is_empty():
				var g_inst: Node3D = _piece_lib.instance(gem_entry)
				g_inst.rotation_degrees.y = 180.0
				gem_root.add_child(g_inst)
			else:
				var gem: MeshInstance3D = _pieces.box_mesh(Vector3(0.40, 0.40, 0.40), col)
				gem.rotation_degrees = Vector3(35.0, 0.0, 35.0)
				gem_root.add_child(gem)

			# Authored gems with their own animation spin themselves —
			# the procedural whole-gem spin would double up on top of it.
			if not bool(gem_entry.get("animated", false)):
				# Bound to gem_root, NOT to self: a tween bound to a node stops
				# being stepped while that node's process_mode is DISABLED, which
				# is what lets the distance window in _update_color_cycle actually
				# park these. Bound to self they ran forever, all ~190 of them,
				# rotating gems kilometres behind the player every frame.
				var spin := gem_root.create_tween().set_loops()
				spin.tween_property(gem_root, "rotation_degrees:y", 360.0,
					2.8 + float(gem_i % 3) * 0.5).from(0.0)
				# Start parked: the distance window in _update_color_cycle is what
				# switches spinning on as the player approaches. Without this, every
				# gem on the track would spin from level start until the cursor
				# finally swept past it.
				gem_root.process_mode = Node.PROCESS_MODE_DISABLED
				_deco_spin_nodes.append(gem_root)
				_deco_spin_pds.append(z)
				_deco_spin_on.append(false)

			# One shared light per pair of gems (placed at centre, not per gem)
			if side == 1:
				var glight := OmniLight3D.new()
				glight.light_color  = col
				glight.light_energy = 0.35
				glight.omni_range   = 6.0
				glight.position     = _path_world_pos(z, 0.0, gem_root.position.y + 0.2)
				# Fade the light out well before the fog wall so the renderer can
				# drop it entirely instead of clustering ~120 of them per frame.
				glight.distance_fade_enabled = true
				glight.distance_fade_begin   = 140.0
				glight.distance_fade_length  = 40.0
				world_fx_root.add_child(glight)
				_world_gem_lights.append(glight)
				_world_gem_light_pds.append(z)

		# Overhead arch every arch_spacing metres
		if int(z / arch_spacing) > int((z - gem_spacing) / arch_spacing):
			var arch_col: Color = col.darkened(0.15)

			if not darch_entry.is_empty():
				var da_anchor := Node3D.new()
				da_anchor.position           = _path_world_pos(z)
				da_anchor.rotation_degrees.y = z_y_rot + 180.0
				world_fx_root.add_child(da_anchor)
				var da_inst: Node3D = _piece_lib.instance(darch_entry)
				da_anchor.add_child(da_inst)
				# A child named "Crystal" spins like the procedural one — unless
				# the piece ships its own animation, which takes over entirely.
				if not bool(darch_entry.get("animated", false)):
					var da_crystal: Node3D = da_inst.find_child("Crystal*", true, false) as Node3D
					if da_crystal != null:
						var da_spin := da_crystal.create_tween().set_loops()
						da_spin.tween_property(da_crystal, "rotation_degrees:y", 360.0, 3.6).from(0.0)
						da_crystal.process_mode = Node.PROCESS_MODE_DISABLED
						_deco_spin_nodes.append(da_crystal)
						_deco_spin_pds.append(z)
						_deco_spin_on.append(false)
			else:
				for side in [-1, 1]:
					var post: MeshInstance3D = _pieces.box_mesh(Vector3(0.10, 4.2, 0.10), arch_col)
					post.position = _path_world_pos(z, float(side) * tw * 0.5, 2.1)
					world_fx_root.add_child(post)

					# Small diagonal accent strut
					var strut: MeshInstance3D = _pieces.box_mesh(Vector3(0.06, 0.06, 0.70),
						arch_col.lightened(0.30))
					strut.position = _path_world_pos(z, float(side) * (tw * 0.5 - 0.4), 3.8)
					strut.rotation_degrees.z = float(side) * 25.0
					strut.rotation_degrees.y = z_y_rot
					world_fx_root.add_child(strut)

				# Horizontal beam across the top — oriented along track right direction
				var beam: MeshInstance3D = _pieces.box_mesh(
					Vector3(tw + 0.10, 0.10, 0.10), arch_col.lightened(0.30))
				beam.position = _path_world_pos(z, 0.0, 4.2)
				beam.rotation_degrees.y = z_y_rot
				world_fx_root.add_child(beam)

				# Dangling centre crystal
				var crystal_root := Node3D.new()
				crystal_root.position = _path_world_pos(z, 0.0, 3.5)
				world_fx_root.add_child(crystal_root)
				var crystal: MeshInstance3D = _pieces.box_mesh(Vector3(0.22, 0.44, 0.22),
					col.lightened(0.30))
				crystal.rotation_degrees = Vector3(0.0, 0.0, 45.0)
				crystal_root.add_child(crystal)
				var cspin := crystal_root.create_tween().set_loops()
				cspin.tween_property(crystal_root, "rotation_degrees:y", 360.0, 3.6).from(0.0)
				crystal_root.process_mode = Node.PROCESS_MODE_DISABLED
				_deco_spin_nodes.append(crystal_root)
				_deco_spin_pds.append(z)
				_deco_spin_on.append(false)

			# Arch point light
			var alight := OmniLight3D.new()
			alight.light_color  = col.lightened(0.20)
			alight.light_energy = 0.60
			alight.omni_range   = 8.0
			alight.position     = _path_world_pos(z, 0.0, 4.0)
			alight.distance_fade_enabled = true
			alight.distance_fade_begin   = 160.0
			alight.distance_fade_length  = 40.0
			world_fx_root.add_child(alight)
			_world_arch_lights.append(alight)
			_world_arch_light_pds.append(z)

		# ── 4. Periodic floor pulse pads (every 4 gems, alternating sides) ──
		if gem_i % 4 == 0:
			var pad_side: float = 1.0 if (gem_i >> 2) % 2 == 0 else -1.0
			if not pad_entry.is_empty():
				var pad_anchor := Node3D.new()
				pad_anchor.position           = _path_world_pos(z, pad_side * (tw * 0.5 - 0.55), 0.01)
				pad_anchor.rotation_degrees.y = z_y_rot + 180.0
				world_fx_root.add_child(pad_anchor)
				var pad_inst: Node3D = _piece_lib.instance(pad_entry)
				pad_anchor.add_child(pad_inst)
				_register_piece_emissives(pad_inst, _world_pad_mats)   # beat pulse
			else:
				var pad: MeshInstance3D = _pieces.box_mesh(
					Vector3(0.80, 0.04, 1.4),
					gem_colors[(gem_i >> 2) % gem_colors.size()])
				pad.position = _path_world_pos(z, pad_side * (tw * 0.5 - 0.55), 0.03)
				pad.rotation_degrees.y = z_y_rot
				var pmat: StandardMaterial3D = pad.material_override as StandardMaterial3D
				if pmat != null:
					pmat.emission_energy_multiplier = 0.8
					_world_pad_mats.append(pmat)
				world_fx_root.add_child(pad)

		z += gem_spacing
		gem_i += 1

	# ── 5. Background distance haze pillars (far outside track, sparse) ────────
	var pillar_spacing: float = 120.0
	var pillar_pd: float = pillar_spacing
	var pi: int = 0
	while pillar_pd < end_path - 10.0:
		for side in [-1, 1]:
			for dist in [8.0, 14.0]:
				var ph: float = 20.0 + float(pi % 4) * 5.0
				if not hpillar_entry.is_empty():
					var hp_anchor := Node3D.new()
					hp_anchor.position = _path_world_pos(pillar_pd, float(side) * dist, 0.0)
					hp_anchor.rotation_degrees.y = _path_y_rot_at(pillar_pd) + 180.0
					hp_anchor.scale.y = ph / maxf(0.1,
						float(hpillar_entry.params.get("height", 26.0)))
					world_fx_root.add_child(hp_anchor)
					hp_anchor.add_child(_piece_lib.instance(hpillar_entry))
				else:
					var pillar: MeshInstance3D = _pieces.box_mesh(
						Vector3(0.22, ph, 0.22),
						gem_colors[pi % gem_colors.size()].darkened(0.50))
					pillar.position = _path_world_pos(pillar_pd, float(side) * dist, ph * 0.5)
					var plmat: StandardMaterial3D = pillar.material_override as StandardMaterial3D
					if plmat != null:
						plmat.emission_energy_multiplier = 0.40
					world_fx_root.add_child(pillar)
		pillar_pd += pillar_spacing
		pi += 1

	# ── 6. Ambient overhead track lights — always-on baseline illumination ────
	# Spaced every 25 m so the track is never purely dark between beat flashes.
	var ambient_spacing: float = maxf(8.0,
		float(GraphicsQuality.get_setting("ambient_light_spacing_m", 25.0)))
	var al_pd: float = ambient_spacing
	while al_pd < end_path - 10.0:
		var al := SpotLight3D.new()
		al.light_color      = Color(0.88, 0.84, 1.00, 1.0)
		al.light_energy     = 2.2
		al.spot_range       = 26.0
		al.spot_angle       = 60.0        # 60° half-angle → ~12 m radius at floor
		al.spot_attenuation = 0.8
		al.position         = _path_world_pos(al_pd, 0.0, 7.0)
		al.rotation_degrees = Vector3(90.0, 0.0, 0.0)   # point straight down
		# ~150 of these exist on a full-length track and spot lights are the
		# priciest kind in the clustered renderer. Fog hides anything past a
		# few hundred metres anyway, so let the renderer drop the far ones.
		al.distance_fade_enabled = true
		al.distance_fade_begin   = 150.0
		al.distance_fade_length  = 40.0
		world_fx_root.add_child(al)
		_ambient_lights.append(al)
		_ambient_pds.append(al_pd)
		al_pd += ambient_spacing

	# ── 7. Authored lightposts — lining the track from assets/track/*.glb ─────
	# Each piece bakes its own lateral offset (e.g. siag_side "RIGHT"), so it's
	# anchored directly on the path centreline like rails/corners and just
	# faces forward along it. The authored mesh ships with no emission or
	# light of its own, so the lamp head gets a bright emissive material plus
	# a matching OmniLight3D to actually illuminate the track.
	if _piece_lib != null and _piece_lib.has_type("lightpost"):
		var lp_entry:    Dictionary = _piece_lib.first_of("lightpost")
		var lp_height:   float      = float(lp_entry.params.get("height", 4.0))
		var lp_spacing:  float      = 20.0
		var lp_glow_col: Color      = Color(1.0, 0.85, 0.5)
		var lp_pd:       float      = lp_spacing
		var lp_i:        int        = 0
		var lp_lamp_mat := StandardMaterial3D.new()
		lp_lamp_mat.albedo_color               = lp_glow_col
		lp_lamp_mat.emission_enabled           = true
		lp_lamp_mat.emission                   = lp_glow_col
		lp_lamp_mat.emission_energy_multiplier = 8.0
		_world_track_mats.append(lp_lamp_mat)   # beat-pulse the lamps like the kit/ledges
		_world_track_base_e.append(8.0)
		while lp_pd < end_path - 5.0:
			var lp_anchor := Node3D.new()
			lp_anchor.position           = _path_world_pos(lp_pd)
			lp_anchor.rotation_degrees.y = _path_y_rot_at(lp_pd) + 180.0
			var lp_inst: Node3D = _piece_lib.instance(lp_entry)
			# Alternate sides: local X is perpendicular to the path forward
			# direction under a pure Y-rotation, so mirroring across it
			# (scale.x = -1) flips the piece's baked siag_side offset to the
			# opposite edge of the track every other post — R, L, R, L, ...
			lp_inst.scale.x = -1.0 if lp_i % 2 == 1 else 1.0
			lp_anchor.add_child(lp_inst)
			world_fx_root.add_child(lp_anchor)

			for c in lp_inst.get_children():
				var lamp_mi: MeshInstance3D = c as MeshInstance3D
				if lamp_mi == null or String(c.name).to_lower().find("lamp") == -1:
					continue
				# ONE shared material for every lamp head. The colour and the base
				# energy are constants, and the beat pulse writes the same value to all
				# of them, so a per-post material only ever added entries to the
				# _world_track_mats loop that runs on every visual tick — ~185 of them
				# on a full-length track, all doing the identical write.
				lamp_mi.material_override = lp_lamp_mat

				var lp_light := OmniLight3D.new()
				lp_light.light_color  = lp_glow_col
				lp_light.light_energy = 3.5
				lp_light.omni_range   = 11.0
				lp_light.position     = Vector3(0.0, lp_height * 0.9, 0.0)
				# One post every 20 m means ~185 of these on a full track. Range is
				# 11 m and fog hides them long before that, so fade like the rest.
				lp_light.distance_fade_enabled = true
				lp_light.distance_fade_begin   = 140.0
				lp_light.distance_fade_length  = 40.0
				lp_inst.add_child(lp_light)
				break

			lp_pd += lp_spacing


## One-time collection (at gate-build time) of the StandardMaterial3D overrides
## under a gate's VisRoot, so _update_color_cycle can pulse them every frame via
## a flat array instead of re-walking the node tree. Same matching rule as the
## old per-frame walk: only mi.material_override entries are tracked — authored
## Blender-piece meshes use surface materials and are unaffected either way.
func _collect_cycle_mats(node: Node3D) -> Array[Material]:
	var vis: Node3D = node.get_node_or_null("VisRoot") as Node3D
	if vis == null:
		vis = node
	var out: Array[Material] = []
	var stack: Array[Node] = [vis]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		# GeometryInstance3D, not MeshInstance3D: the approach marks are a
		# MultiMeshInstance3D, which is a sibling class — checking the narrower
		# type would drop them out of the colour cycle without any error.
		if n is GeometryInstance3D:
			var mi: GeometryInstance3D = n as GeometryInstance3D
			# Structural "body" meshes (e.g. the dark silhouette box in
			# GatePieces.facade) are tagged no_cycle so they NEVER get
			# recolored — they're meant to stay a fixed dark neutral always,
			# cycle on or off, static or random.
			# Material, not StandardMaterial3D: the gates wear ShaderMaterials
			# now, and the old check silently dropped them from the cycle — no
			# error, the gate just quietly stopped recolouring. Writes go
			# through NeonMat, which handles both families.
			if not mi.get_meta("no_cycle", false) and mi.material_override != null:
				out.append(mi.material_override)
		for c in n.get_children():
			stack.append(c)
	return out


## dt is the accumulated wall time since the last visual-rate tick (see the
## scheduler at the top of _process), NOT the frame delta. Every convergence
## factor below is rate-corrected through _smooth_k() so the world settles at
## the same speed whatever the tier or the frame rate.
func _update_color_cycle(song_t: float, dt: float) -> void:
	# NOTE: no early-return on color_cycle_enabled here — when the toggle is
	# off, _current_cycle_color() already returns a single static color (the
	# player's Options pick), and everything below still needs to run once to
	# actually apply it to gates/floor/world. The toggle only switches the
	# COLOR SOURCE (random cycling vs. static pick), not whether this system
	# runs at all.

	# ── Ambient spark emitter — init lazily, follow player, update density/color ──
	_ensure_spark_ambient()
	if _spark_ambient != null and player != null:
		# Center the big sphere above and ahead of the player so it fills the sky.
		# "Ahead" is the path tangent, not +Z: as a fixed world offset the sphere
		# slid off to one side after every corner and the sky thinned out ahead.
		_spark_ambient.global_position = player.global_position \
			+ _path_forward_at(_player_path_dist) * 14.0 \
			+ Vector3(0.0, 6.0, 0.0)

	# ── 3D speed streaks — ride the combo, follow the player ─────────────────
	_ensure_speed_streaks()
	_update_speed_streaks()

	var cycle_col: Color = _current_cycle_color(song_t)
	var vit: float       = _world_vitality
	var beat: float      = _beat_phase
	# Dead tint: dark desaturated purple toward which everything fades on misses
	var dead_tint: Color = Color(0.15, 0.12, 0.25, 1.0)
	# How much of the world's own glow survives inside an electric zone. Every
	# surface out here is emissive, and emission does not care how much ambient
	# light there is — so switching the lamps off does nothing on its own. This
	# is the factor that actually makes the dark dark. The gates are not in it:
	# their arcs and their lights are what the player navigates by.
	var dark_mul: float = lerpf(1.0, _ELEC_WORLD_GLOW, _elec_dark)

	if _floor_grid_mat != null:
		_floor_grid_mat.emission_energy_multiplier = 1.4 * dark_mul
	for gi in range(mini(_grind_rail_mats.size(), _grind_rail_base_e.size())):
		if _grind_rail_mats[gi] != null:
			NeonMat.set_energy(_grind_rail_mats[gi],
				_grind_rail_base_e[gi] * dark_mul * _grind_rail_boost)

	# Squared beat for a snappier flash that fades fast. Scaled by the
	# photosensitivity setting: this single value is what every pulsing thing
	# in the level reads, so damping it here keeps them all in step rather than
	# having each effect decide for itself how much to calm down.
	var beat_boost: float = beat * beat * GameConfig.flash_scale()

	# Rate-corrected smoothing factors, resolved once per tick instead of at every
	# call site. Names carry the original per-step constant.
	var k04:   float = _smooth_k(0.04, dt)
	var k05:   float = _smooth_k(0.05, dt)
	var k06:   float = _smooth_k(0.06, dt)
	var k15:   float = _smooth_k(0.15, dt)
	var k18:   float = _smooth_k(0.18, dt)
	var k20:   float = _smooth_k(0.20, dt)
	var kgate: float = _smooth_k(color_cycle_gate_blend, dt)

	# Vitality-tinted cycle color — desaturate toward dead_tint at low vitality
	var live_col: Color = cycle_col.lerp(dead_tint, (1.0 - vit) * 0.70)

	# ── Ambient sky sparks ────────────────────────────────────────────────────
	if _spark_ambient != null and _spark_ambient_mat != null:
		# Density: scales with vitality, beat_boost gives a density spike each beat
		_spark_ambient.amount_ratio = clampf(
			(lerpf(0.18, 0.85, vit) + beat_boost * 0.15) * lerpf(1.0, 0.25, _elec_dark),
			0.0, 1.0)
		# Color follows live palette
		_spark_ambient_mat.color = live_col.lightened(0.15)
		# Velocity eases back toward gentle baseline between beats
		var v_target: float = lerpf(0.4, 2.2, vit)
		_spark_ambient_mat.initial_velocity_min = lerpf(
			_spark_ambient_mat.initial_velocity_min, v_target * 0.25, k06)
		_spark_ambient_mat.initial_velocity_max = lerpf(
			_spark_ambient_mat.initial_velocity_max, v_target, k06)

	# ── Gates ────────────────────────────────────────────────────────────────
	if GameConfig.color_cycle_affects_gates:
		var beat_s: float   = max(0.20, _runner_avg_beat_s)
		var ahead_z: float  = max(min_gate_preview_distance, gate_preview_beats * beat_s * player.forward_speed)
		var player_z: float = _player_path_dist if player != null else 0.0

		for i in range(_vis_start_idx, gate_nodes.size()):
			var gate: Node3D = gate_nodes[i]
			if gate == null:
				continue
			var dz: float = gate_world_zs[i] - player_z
			if dz > ahead_z + 10.0:
				break
			if i < gate_judged.size() and gate_judged[i]:
				continue
			if not gate.visible:
				continue
			if i < _gate_cycle_mats.size() and color_cycle_enabled:
				# Per-type hue offset, then the same vitality fade the rest of the
				# world gets. Computed per gate rather than reusing live_col so the
				# gate types stay readable against each other while cycling.
				var gate_live: Color = _action_cycle_color(
					gate_actions[i] if i < gate_actions.size() else "", cycle_col
				).lerp(dead_tint, (1.0 - vit) * 0.70)
				for mat: Material in _gate_cycle_mats[i]:
					# Random mode only: override BOTH the base surface color
					# AND emission. The gates' actual visible "identity"
					# color (the window-strip trim) is emission-driven — its
					# albedo barely shows on screen — so albedo-only left it
					# looking unchanged. The dark structural body meshes are
					# excluded via the no_cycle mesh tag in
					# _collect_cycle_mats, so this never bleeds onto parts
					# that are meant to stay a fixed dark neutral.
					NeonMat.lerp_tint(mat, gate_live, kgate)

	# ── Grind rail ───────────────────────────────────────────────────────────
	if GameConfig.color_cycle_affects_rail and color_cycle_enabled:
		for rmat: Material in _grind_rail_mats:
			if rmat == null:
				continue
			# The rail is an inherently glow-strip look (authored with a
			# strong emission to begin with), so unlike gates, tint both
			# albedo AND emission together here — otherwise the surface and
			# its own glow would drift out of sync and look like a bug.
			NeonMat.lerp_tint(rmat, live_col, kgate)

	# ── Floor ────────────────────────────────────────────────────────────────
	if _floor_material != null:
		var floor_target: Color
		if GameConfig.color_cycle_affects_floor:
			floor_target = _floor_base_albedo.lerp(live_col, color_cycle_floor_blend)
		else:
			floor_target = _floor_base_albedo
		_floor_material.albedo_color = _floor_material.albedo_color.lerp(floor_target, k06)
		var floor_e: float = (lerpf(0.0, 0.65, vit) + beat_boost * 0.30) * dark_mul
		_floor_material.emission_energy_multiplier = lerpf(
			_floor_material.emission_energy_multiplier, floor_e, k18)

	# ── Authored WJ kit + ledges: beat-reactive emission ─────────────────────
	# Full (authored energy) on the beat, smoothly dimming toward _TRACK_EMIT_DIM between
	# beats — never fully off. beat_boost (= _beat_phase²) is the on-beat spike; _beat_phase's
	# own decay in _process gives the soft falloff. Tune _TRACK_EMIT_DIM (0 = blink off,
	# 1 = no dimming).
	const _TRACK_EMIT_DIM: float = 0.30
	var track_pulse: float = _TRACK_EMIT_DIM + (1.0 - _TRACK_EMIT_DIM) * beat_boost
	for ti in range(_world_track_mats.size()):
		var tmat: StandardMaterial3D = _world_track_mats[ti]
		if tmat != null:
			tmat.emission_energy_multiplier = _world_track_base_e[ti] * track_pulse * dark_mul

	# The old "update world dressing every Nth FRAME" gate lived here. The whole
	# function is now behind the wall-clock scheduler in _process, so a second
	# frame-counted tier on top of it would just make the rate depend on the frame
	# rate again. Tier density is expressed as deco_update_hz instead.
	if not GameConfig.color_cycle_affects_world:
		return   # world deco colour-cycle disabled — keep existing tints

	# ── Corner-arc accents ───────────────────────────────────────────────────
	# Named for the side-wall strips this list used to hold as well; the strips
	# are gone and the arc accents still ride the same colour cycle.
	var strip_e: float = (lerpf(0.05, 0.30, vit) + beat_boost * 0.50) * dark_mul
	for smat: StandardMaterial3D in _world_strip_mats:
		if smat == null:
			continue
		smat.emission = smat.emission.lerp(live_col, k05)
		smat.emission_energy_multiplier = lerpf(smat.emission_energy_multiplier, strip_e, k15)

	# ── Floor-edge rails ─────────────────────────────────────────────────────
	var rail_e: float = (lerpf(0.30, 1.4, vit) + beat_boost * 1.0) * dark_mul
	for rmat: StandardMaterial3D in _world_rail_mats:
		if rmat == null:
			continue
		rmat.emission_energy_multiplier = lerpf(rmat.emission_energy_multiplier, rail_e, k20)

	# ── Decoration distance window ───────────────────────────────────────────
	# Everything below is spread across the entire track but only visible for a
	# couple of hundred metres (fog). Walk the slice around the player instead
	# of the whole array — see the _DECO_WINDOW_* comment block up top.
	var deco_pd:   float = _player_path_dist
	var deco_lo:   float = deco_pd - _DECO_WINDOW_BEHIND_M
	var deco_hi:   float = deco_pd + _deco_window_ahead_m

	# ── Gem lights ───────────────────────────────────────────────────────────
	var gem_e: float = (lerpf(0.08, 0.45, vit) + beat_boost * 0.60) * dark_mul
	var gem_r: float = lerpf(3.0, 7.0, vit) + beat_boost * 3.0
	while _gem_light_cursor < _world_gem_light_pds.size() \
			and _world_gem_light_pds[_gem_light_cursor] < deco_lo:
		_gem_light_cursor += 1
	for gi in range(_gem_light_cursor, _world_gem_lights.size()):
		if gi >= _world_gem_light_pds.size():
			break
		if _world_gem_light_pds[gi] > deco_hi:
			break
		var glight: OmniLight3D = _world_gem_lights[gi]
		if glight == null:
			continue
		glight.light_color  = glight.light_color.lerp(live_col, k04)
		glight.light_energy = lerpf(glight.light_energy, gem_e, k15)
		glight.omni_range   = lerpf(glight.omni_range, gem_r, k15)

	# ── Spinning gems / hanging crystals ─────────────────────────────────────
	# Park the looping spin tweens outside the window. The tweens are bound to
	# these nodes, so PROCESS_MODE_DISABLED stops them being stepped at all.
	while _deco_spin_cursor < _deco_spin_pds.size() \
			and _deco_spin_pds[_deco_spin_cursor] < deco_lo:
		var off_node: Node3D = _deco_spin_nodes[_deco_spin_cursor]
		if off_node != null and is_instance_valid(off_node) and _deco_spin_on[_deco_spin_cursor]:
			off_node.process_mode = Node.PROCESS_MODE_DISABLED
			_deco_spin_on[_deco_spin_cursor] = false
		_deco_spin_cursor += 1
	for si in range(_deco_spin_cursor, _deco_spin_nodes.size()):
		if si >= _deco_spin_pds.size():
			break
		var in_win: bool = _deco_spin_pds[si] <= deco_hi
		var spin_node: Node3D = _deco_spin_nodes[si]
		if spin_node != null and is_instance_valid(spin_node) and _deco_spin_on[si] != in_win:
			spin_node.process_mode = Node.PROCESS_MODE_INHERIT if in_win \
				else Node.PROCESS_MODE_DISABLED
			_deco_spin_on[si] = in_win
		if not in_win:
			break

	# ── Arch lights ──────────────────────────────────────────────────────────
	var arch_e: float = (lerpf(0.12, 0.80, vit) + beat_boost * 0.80) * dark_mul
	while _arch_light_cursor < _world_arch_light_pds.size() \
			and _world_arch_light_pds[_arch_light_cursor] < deco_lo:
		_arch_light_cursor += 1
	for ai in range(_arch_light_cursor, _world_arch_lights.size()):
		if ai >= _world_arch_light_pds.size():
			break
		if _world_arch_light_pds[ai] > deco_hi:
			break
		var alight: OmniLight3D = _world_arch_lights[ai]
		if alight == null:
			continue
		alight.light_color  = alight.light_color.lerp(live_col, k04)
		alight.light_energy = lerpf(alight.light_energy, arch_e, k15)

	# ── Floor pulse pads ─────────────────────────────────────────────────────────────────────────
	var pad_e: float = (lerpf(0.0, 0.50, vit) + beat_boost * 0.40) * dark_mul
	for pmat: StandardMaterial3D in _world_pad_mats:
		if pmat == null:
			continue
		pmat.emission       = pmat.emission.lerp(live_col, k06)
		pmat.emission_energy_multiplier = lerpf(pmat.emission_energy_multiplier, pad_e, k15)


# ═══════════════════════════════════════════════════════════════════════════════
# ── SNAKING PATH SYSTEM — helper functions ─────────────────────────────────────
# ═══════════════════════════════════════════════════════════════════════════════

## Build the list of TrackSeg objects that define the snaking path.
## Called in _ready AFTER _build_all_gate_visuals() so that _wj_zone_start_z /
## _wj_zone_end_z are already set.
##
## Turns can now appear at any point in the song — including well before the
## wall-jump zone.  The only restrictions are:
##   • No turn in the first 80 m (give the player a straight warm-up)
## Estimate the wall-jump zone bounds from runner_plan BEFORE the path is built.
## _build_track_path() uses these to forbid turn junctions inside the WJ band.
## The actual geometry is spawned (path-aware) in _spawn_wj_geometry_on_path().
func _prescan_wj_zone() -> void:
	var wj_zs: Array[float] = []
	for entry in runner_plan:
		if String(entry.get("section_tag", "")) != "wall_jump":
			continue
		var act: String = String(entry.get("action", ""))
		if act != "wall_left" and act != "wall_right":
			continue
		wj_zs.append(float(entry.get("t", 0.0)) * player.forward_speed)
	if wj_zs.is_empty():
		return
	wj_zs.sort()
	var first_wj_z: float = wj_zs[0]
	var last_wj_z:  float = wj_zs[wj_zs.size() - 1]
	# Conservative bounds: corridor starts 8 m before first gate, ends ~100 m
	# after the last (covers elevated floor + all descent steps).
	_wj_zone_start_z   = first_wj_z - 8.0
	_wj_zone_end_z     = last_wj_z  + 100.0
	# Solid floor ends just before the void begins.
	_floor_cutoff_dist = maxf(10.0, first_wj_z - 1.0)


##   • No turn junction within 60 m before or 80 m after the WJ band
##     (WJ geometry is now path-aware via _spawn_wj_geometry_on_path)
func _build_track_path() -> void:
	_track_segs.clear()
	_turn_junction_pds.clear()
	_turn_arc_ends.clear()
	_turn_is_right.clear()

	var total_len: float = _song_end_z() + 150.0
	var min_seg:   float = 250.0   # minimum metres between turns
	var max_seg:   float = 500.0   # maximum metres per segment
	var max_turns: int   = 10      # up to 10 corners per run; evenly spaced below

	# WJ geometry is now path-aware; only forbid junctions inside the WJ band.
	var wj_lo: float = _wj_zone_start_z - 60.0
	var wj_hi: float = _wj_zone_end_z   + 80.0
	var min_start: float = 100.0

	# ── Even spacing ────────────────────────────────────────────────────────
	# Precompute evenly-distributed turn target path-distances so turns spread
	# across the whole available section rather than clustering early.
	var avail: float = total_len - min_start
	var slot:  float = avail / float(max_turns + 1)
	var turn_targets: Array[float] = []
	for ti in range(max_turns):
		var base:   float = min_start + slot * float(ti + 1)
		var jitter: float = (_runner_rng.randf() - 0.5) * slot * 0.22   # ±11 % of slot
		turn_targets.append(clamp(base + jitter,
			min_start + float(ti) * min_seg,
			total_len  - float(max_turns - ti) * min_seg))

	var cur_origin: Vector3 = Vector3.ZERO
	var cur_dir:    Vector3 = Vector3(0, 0, 1)
	var cur_path:   float   = 0.0
	var turns_done: int     = 0
	# Forced alternation — even turns go right, odd turns go left (or opposite
	# if the first forced direction would overlap). This prevents 4× same-side runs.
	var last_was_right: bool = _runner_rng.randf() > 0.5   # randomise the first turn direction
	# Prevents the extend-last-segment optimization from absorbing the first straight
	# segment after an arc (the last arc sub-seg can be within 0.99 of the exit dir).
	var just_curved:   bool  = false
	# Chicane state — set after a regular turn fires a chicane roll, cleared after
	# the second arc is placed.  Overrides seg_len to the short connector distance.
	var chicane_next:  bool  = false
	var slot_idx:      int   = 0     # indexes turn_targets; only advances for non-chicane turns
	const CHICANE_SEG:    float = 65.0   # connector length between the two chicane arcs (m)
	const CHICANE_CHANCE: float = 0.35   # 35 % of regular turns become chicane pairs

	while cur_path < total_len:
		var remaining: float = total_len - cur_path
		var seg_len:   float

		if chicane_next:
			# Short connector between the two chicane arcs — ignore normal spacing
			seg_len = minf(CHICANE_SEG, remaining)
		elif turns_done >= max_turns or remaining <= min_seg:
			seg_len = remaining
		else:
			# Aim the segment length so we land near the next evenly-spaced target
			var target_junc: float = turn_targets[mini(slot_idx, turn_targets.size() - 1)]
			seg_len = clamp(target_junc - cur_path, min_seg, max_seg)
			seg_len = minf(seg_len, remaining)

		seg_len = maxf(seg_len, 1.0)

		# If the last committed segment goes the same direction, extend it instead
		# of creating a new one — keeps the segment list clean with no fake junctions.
		# just_curved guard: never extend the final arc sub-seg into the next straight.
		if not just_curved and not _track_segs.is_empty() and \
				(_track_segs[_track_segs.size() - 1] as TrackSeg).direction.dot(cur_dir) > 0.99:
			(_track_segs[_track_segs.size() - 1] as TrackSeg).length += seg_len
		else:
			var seg: TrackSeg = TrackSeg.new()
			seg.origin     = cur_origin
			seg.direction  = cur_dir
			seg.right      = Vector3(cur_dir.z, 0.0, -cur_dir.x)
			seg.length     = seg_len
			seg.path_start = cur_path
			_track_segs.append(seg)
		just_curved = false   # reset after each straight segment is placed

		cur_origin = cur_origin + cur_dir * seg_len
		cur_path  += seg_len

		if cur_path >= total_len or (turns_done >= max_turns and not chicane_next):
			break

		# ── Turn placement guards ──────────────────────────────────────────
		if cur_path < min_start:
			chicane_next = false
			continue
		if cur_path >= wj_lo and cur_path <= wj_hi:
			chicane_next = false   # can't chicane through the WJ zone
			continue

		# Alternate turns strictly: if last was right, prefer left, and vice versa.
		# Fall back to the same direction only if the preferred one would overlap.
		var right_opt: Vector3 = Vector3(cur_dir.z,  0.0, -cur_dir.x)
		var left_opt:  Vector3 = Vector3(-cur_dir.z, 0.0,  cur_dir.x)
		var preferred: Vector3 = left_opt  if last_was_right else right_opt
		var fallback:  Vector3 = right_opt if last_was_right else left_opt
		var dirs: Array = [preferred, fallback]

		var chosen: Vector3 = Vector3.ZERO
		for d in dirs:
			if not _path_would_cross(cur_origin, d, CHICANE_SEG if chicane_next else min_seg):
				chosen = d
				break

		if chosen == Vector3.ZERO:
			continue   # both directions would overlap an existing segment — skip

		last_was_right = (chosen == right_opt)

		# ── Racing-circuit arc corner ─────────────────────────────────────────
		# Instead of snapping the direction 90° at a point, insert CURVE_SEGS short
		# straight segments that together approximate a quarter-circle of radius
		# curve_radius.  Each sub-segment uses a slerp'd tangent direction so the
		# floor, collision bodies, and decorations all tile smoothly around the bend.
		const CURVE_SEGS: int = 32   # sub-segments per 90° arc (2.8° each = ultra smooth)
		# Variable radius: tight 12 m / normal 20 m / sweeping 32 m.
		# Chicane second arcs stay tight-or-normal — sweeping S-bends are too wide.
		# When authored Blender corners exist, the path ONLY uses their radii so
		# every arc is guaranteed to be covered by an asset (no procedural corners).
		var curve_radius: float
		var lib_radii: Array = (_piece_lib.turn_radii() if _piece_lib != null else [])
		if not lib_radii.is_empty():
			if chicane_next:
				# prefer the tighter authored radii for S-bend connectors
				curve_radius = float(lib_radii[_runner_rng.randi() % mini(2, lib_radii.size())])
			else:
				curve_radius = float(lib_radii[_runner_rng.randi() % lib_radii.size()])
		elif chicane_next:
			curve_radius = 12.0 if _runner_rng.randf() < 0.5 else 20.0
		else:
			var r_roll: float = _runner_rng.randf()
			if r_roll < 0.25:
				curve_radius = 12.0   # tight corner
			elif r_roll < 0.80:
				curve_radius = 20.0   # normal corner
			else:
				curve_radius = 32.0   # sweeping corner
		var arc_sub_len: float = curve_radius * PI / 2.0 / float(CURVE_SEGS)

		_turn_junction_pds.append(cur_path)   # record arc START for gate culling
		_turn_is_right.append(last_was_right) # record direction for banking + camera lean

		for arc_i in range(CURVE_SEGS):
			# MIDPOINT tangent sampling — each sub-segment heads along its
			# sub-arc's CHORD, so the polyline lands on the true circle exit
			# (± millimetres). Sampling at the sub-arc START (the old way)
			# walked a tangent polygon that came out rotated half a step:
			# the arc exit ended up ~r·√2·sin(1.4°) ≈ 0.7 m sideways/long
			# (mirrored per turn direction), so authored corner pieces —
			# which ARE true arcs anchored at the entry — visibly missed the
			# next piece's lane lines at the corner EXIT.
			var t: float       = (float(arc_i) + 0.5) / float(CURVE_SEGS)
			var sub_dir: Vector3   = cur_dir.slerp(chosen, t)
			var sub_right: Vector3 = Vector3(sub_dir.z, 0.0, -sub_dir.x)

			var arc_seg: TrackSeg = TrackSeg.new()
			arc_seg.origin     = cur_origin
			arc_seg.direction  = sub_dir
			arc_seg.right      = sub_right
			arc_seg.length     = arc_sub_len
			arc_seg.path_start = cur_path
			_track_segs.append(arc_seg)

			cur_origin = cur_origin + sub_dir * arc_sub_len
			cur_path  += arc_sub_len

		_turn_arc_ends.append(cur_path)       # record arc END for gate culling
		cur_dir     = chosen
		just_curved = true   # prevent next straight from merging with last arc sub-seg
		if chicane_next:
			# This was the second arc of a chicane pair — clear the flag
			chicane_next = false
		else:
			# Regular turn — roll for a chicane follow-up (not if near the end of budget)
			if turns_done < max_turns - 1:
				chicane_next = _runner_rng.randf() < CHICANE_CHANCE
			slot_idx += 1
		turns_done += 1


## Returns true if a proposed new segment (starting at `origin`, heading `dir`,
## at least `check_len` metres long) would overlap any existing track segment
## (excluding the immediately adjacent one that shares the junction).
## All directions are axis-aligned, so AABB intersection in the XZ plane suffices.
func _path_would_cross(origin: Vector3, dir: Vector3, check_len: float) -> bool:
	var tw_h: float = _track_full_width() * 0.5 + 2.0   # half-width + small margin
	# Skip past the largest possible arc footprint (R=32 m → ~50 m) + safety buffer.
	var cs:   Vector3 = origin + dir * 60.0
	var ce:   Vector3 = origin + dir * check_len

	# AABB of the proposed segment in the XZ plane
	var nx_min: float; var nx_max: float; var nz_min: float; var nz_max: float
	if abs(dir.z) > 0.5:   # Z-aligned
		nx_min = cs.x - tw_h;  nx_max = cs.x + tw_h
		nz_min = min(cs.z, ce.z);  nz_max = max(cs.z, ce.z)
	else:                   # X-aligned
		nx_min = min(cs.x, ce.x);  nx_max = max(cs.x, ce.x)
		nz_min = cs.z - tw_h;  nz_max = cs.z + tw_h

	# Compare against every committed segment except the last (shares the junction)
	var limit: int = max(0, _track_segs.size() - 1)
	for si in range(limit):
		var es:     TrackSeg = _track_segs[si] as TrackSeg
		var es_end: Vector3  = es.origin + es.direction * es.length
		var ex_min: float; var ex_max: float; var ez_min: float; var ez_max: float
		if abs(es.direction.z) > 0.5:
			ex_min = es.origin.x - tw_h;  ex_max = es.origin.x + tw_h
			ez_min = min(es.origin.z, es_end.z);  ez_max = max(es.origin.z, es_end.z)
		else:
			ex_min = min(es.origin.x, es_end.x);  ex_max = max(es.origin.x, es_end.x)
			ez_min = es.origin.z - tw_h;  ez_max = es.origin.z + tw_h

		if nx_max > ex_min and nx_min < ex_max and nz_max > ez_min and nz_min < ez_max:
			return true   # would cross
	return false


## Returns the index into _track_segs for the given path distance.
func _path_seg_idx_at(dist: float) -> int:
	if _track_segs.is_empty():
		return 0
	var idx: int = clampi(_last_seg_idx, 0, _track_segs.size() - 1)
	# Walk forward
	while idx < _track_segs.size() - 1 and dist >= (_track_segs[idx] as TrackSeg).path_end():
		idx += 1
	# Walk backward (shouldn't normally happen)
	while idx > 0 and dist < (_track_segs[idx] as TrackSeg).path_start:
		idx -= 1
	_last_seg_idx = idx
	return idx


func _path_seg_at(dist: float) -> TrackSeg:
	return _track_segs[_path_seg_idx_at(dist)] as TrackSeg


## World position of the path centreline at path distance `dist`.
func _path_pos_at(dist: float) -> Vector3:
	if _track_segs.is_empty():
		return Vector3(0.0, 0.0, dist)
	var seg: TrackSeg = _path_seg_at(dist)
	return seg.origin + seg.direction * (dist - seg.path_start)


func _path_forward_at(dist: float) -> Vector3:
	if _track_segs.is_empty():
		return Vector3(0.0, 0.0, 1.0)
	return (_path_seg_at(dist) as TrackSeg).direction


func _path_right_at(dist: float) -> Vector3:
	if _track_segs.is_empty():
		return Vector3(1.0, 0.0, 0.0)
	return (_path_seg_at(dist) as TrackSeg).right


## Convert path-space coordinates to a world Vector3.
##   path_dist — metres along the centreline
##   lateral   — metres left (−) / right (+) of centreline
##   height    — world Y above the track surface (0 = surface)
func _path_world_pos(path_dist: float, lateral: float = 0.0, height: float = 0.0) -> Vector3:
	if _track_segs.is_empty():
		return Vector3(lateral, height, path_dist)
	var seg: TrackSeg = _path_seg_at(path_dist)
	var base: Vector3 = seg.origin + seg.direction * (path_dist - seg.path_start)
	return base + seg.right * lateral + Vector3(0.0, height, 0.0)


## Returns the Y-rotation (degrees) that makes a node face the path forward direction.
func _path_y_rot_at(path_dist: float) -> float:
	var fwd: Vector3 = _path_forward_at(path_dist)
	return rad_to_deg(atan2(fwd.x, fwd.z))


## Move every already-built gate node to its correct world position on the path.
## Gate world_zs already hold the right path-distance values (set when gates were
## first built as `t * forward_speed`), so we just re-derive world pos from those.
func _reposition_gates_on_path() -> void:
	if _track_segs.is_empty():
		return
	for i in range(gate_nodes.size()):
		var gn: Node3D = gate_nodes[i]
		if gn == null:
			continue
		var pd: float  = gate_world_zs[i]   # this IS the path distance
		gn.position    = _path_world_pos(pd)
		gn.rotation_degrees.y = _path_y_rot_at(pd)


## Auto-succeed and permanently hide any gate whose path distance falls inside a
## turn arc zone.  Each arc is bounded by its START (in _turn_junction_pds) and END
## (_turn_arc_ends) path distances.  TURN_PRE/POST add small grace margins either side.
func _cull_turn_zone_gates() -> void:
	if _turn_junction_pds.is_empty():
		return

	const TURN_PRE:  float = 5.0   # metres before arc starts
	const TURN_POST: float = 8.0   # metres after arc ends (camera settle)

	for i in range(gate_nodes.size()):
		if gate_judged[i]:
			continue   # already judged (e.g. wall-jump gates handled elsewhere)

		var pd: float = gate_world_zs[i]

		for j in range(_turn_junction_pds.size()):
			var arc_start: float = _turn_junction_pds[j]
			# Fallback: if arc end wasn't recorded (shouldn't happen), estimate it
			var arc_end: float = _turn_arc_ends[j] if j < _turn_arc_ends.size() \
								 else arc_start + 35.0
			if pd >= arc_start - TURN_PRE and pd <= arc_end + TURN_POST:
				# Auto-succeed: player is not penalised, no health loss, no combo break
				gate_judged[i] = true
				gate_success[i] = true
				# Permanently hide the gate so it never pops into view
				var gn: Node3D = gate_nodes[i]
				if is_instance_valid(gn):
					gn.process_mode = Node.PROCESS_MODE_DISABLED
					gn.visible = false
				break   # no need to check other junctions for this gate


## Spawn per-segment StaticBody3D floor slabs along the entire path.
## The wall-jump void [_floor_cutoff_dist, _wj_ground_resume_z] is skipped, but
## all segments that come AFTER the void still get a proper path-aligned floor.
## Without this, turned segments after the WJ zone had no floor at all.
func _spawn_path_floors() -> void:
	var track_root: Node3D = $Track
	var tw:    float = _track_full_width()
	var thick: float = 0.30
	var cy:    float = -thick * 0.5

	# WJ void bounds (both are -INF / -1 when no WJ section exists).
	var void_lo: float = _floor_cutoff_dist                # floor ends here (before WJ)
	var void_hi: float = _wj_ground_resume_z               # floor resumes here (after WJ)
	var has_void: bool = (void_lo < INF and void_hi >= 0.0)

	for seg_var in _track_segs:
		var seg: TrackSeg = seg_var as TrackSeg
		var seg_s: float  = seg.path_start
		var seg_e: float  = seg.path_end()

		# Build up to two sub-ranges per segment: the part before the void and
		# the part after it.  When there is no WJ void, the whole segment is one range.
		var ranges: Array = []
		if has_void:
			# Before void
			if seg_s < void_lo:
				var r_end: float = minf(seg_e, void_lo)
				if r_end > seg_s:
					ranges.append([seg_s, r_end])
			# After void
			if seg_e > void_hi:
				var r_start: float = maxf(seg_s, void_hi)
				if r_start < seg_e:
					ranges.append([r_start, seg_e])
		else:
			ranges.append([seg_s, seg_e])

		for rng in ranges:
			var r_start: float = rng[0]
			var r_end:   float = rng[1]
			var r_len:   float = r_end - r_start
			if r_len <= 0.0:
				continue

			# Centre of this sub-range along the segment direction
			var center: Vector3 = seg.origin \
				+ seg.direction * (r_start - seg.path_start + r_len * 0.5)
			center.y = cy

			var body: StaticBody3D = StaticBody3D.new()
			body.position           = center
			body.rotation_degrees.y = rad_to_deg(atan2(seg.direction.x, seg.direction.z))

			var col_shape: CollisionShape3D = CollisionShape3D.new()
			var box: BoxShape3D = BoxShape3D.new()
			box.size = Vector3(tw, thick, r_len)
			col_shape.shape = box
			body.add_child(col_shape)

			var mid_pd: float = (r_start + r_end) * 0.5
			var arc_here: int = _arc_idx_at(mid_pd)
			var visual_done: bool = false

			# An authored Blender corner already covers this arc — collision only.
			if arc_here >= 0 and _authored_arcs.has(arc_here):
				visual_done = true

			# Authored straights are the ONLY straight floor visuals when any
			# exist — the game stops generating its own slabs entirely. Full
			# pieces are tiled; the remainder is closed with a Z-scaled piece,
			# so the whole range is covered by assets with no procedural fill.
			if not visual_done and arc_here < 0 and _piece_lib != null \
					and _piece_lib.has_type("straight"):
				_tile_authored_straights(body, r_len)
				visual_done = true

			if not visual_done:
				var mesh_inst: MeshInstance3D = _pieces.box_mesh(Vector3(tw, thick, r_len), _floor_base_albedo)
				if _floor_material != null:
					mesh_inst.set_surface_override_material(0, _floor_material)

				# ── Banking — tilt the visual mesh outward through arcs (collision stays flat)
				const BANK_MAX_DEG: float = 21.0
				for arc_i in range(_turn_junction_pds.size()):
					var arc_s: float = _turn_junction_pds[arc_i]
					var arc_e: float = _turn_arc_ends[arc_i]
					if mid_pd >= arc_s and mid_pd < arc_e:
						var t: float     = (mid_pd - arc_s) / (arc_e - arc_s)
						var bsign: float = -1.0 if _turn_is_right[arc_i] else 1.0
						# Negative local-Z rotation for a right turn raises the right (outer)
						# edge and lowers the left (inner) edge — correct racing-circuit bank.
						mesh_inst.rotation_degrees.z = BANK_MAX_DEG * sin(t * PI) * bsign
						break

				body.add_child(mesh_inst)

			track_root.add_child(body)


## Index of the 90° arc containing path distance pd, or -1 when on a straight.
func _arc_idx_at(pd: float) -> int:
	for i in range(_turn_junction_pds.size()):
		if pd >= _turn_junction_pds[i] and pd < _turn_arc_ends[i]:
			return i
	return -1


## Spawn authored Blender corner pieces on every arc whose radius + direction
## match a piece in the library (radius tolerance 0.75 m). Marks the arc in
## _authored_arcs so _spawn_path_floors / _spawn_arc_decorations skip their
## procedural floor visuals. Pieces are placed at the arc entry junction and
## rotated to the entry heading — banking is baked into the piece itself.
func _place_authored_corners() -> void:
	if _piece_lib == null or not _piece_lib.has_type("turn"):
		return
	var track_root: Node3D = $Track
	for arc_idx in range(_turn_junction_pds.size()):
		var arc_s: float = _turn_junction_pds[arc_idx]
		var arc_e: float = _turn_arc_ends[arc_idx]
		var radius: float = (arc_e - arc_s) * 2.0 / PI
		# Blender pieces arrive mirrored across the travel axis (Blender +Y →
		# Godot −Z import), so a game right-arc matches a piece authored as "L".
		var want: String = "L" if _turn_is_right[arc_idx] else "R"
		if mirror_turn_pieces:
			want = "R" if want == "L" else "L"
		var entry: Dictionary = _piece_lib.match_turn(radius, want)
		if entry.is_empty():
			# Radii are constrained to the authored set, so this only happens
			# when one turn DIRECTION wasn't exported. That arc falls back to
			# the procedural banked floor so the track has no hole.
			push_warning("[BeatRunner] No authored corner for r=%.1f dir=%s — export both directions! Using procedural floor for this arc." % [radius, want])
			continue
		var wrap: Node3D = Node3D.new()
		wrap.position           = _path_world_pos(arc_s)
		wrap.position.y         = 0.0
		# Entry heading comes from the STRAIGHT before the junction — the arc's
		# own sub-segments are chords (midpoint-sampled), so the first one is
		# already rotated half a sub-step into the turn and would swing the
		# authored piece's far end sideways. A straight always precedes an arc
		# (chicanes get a 65 m connector), so sampling 0.5 m back is safe.
		wrap.rotation_degrees.y = _path_y_rot_at(maxf(0.0, arc_s - 0.5)) + 180.0
		var corner_inst: Node3D = _piece_lib.instance(entry)
		wrap.add_child(corner_inst)
		track_root.add_child(wrap)
		_register_track_emissives(corner_inst)
		_authored_arcs[arc_idx] = true


## Fill a floor body with authored straight pieces, longest-first (greedy).
## The final remainder (always shorter than the shortest piece) is closed with
## a Z-scaled copy of the shortest piece, so coverage is 100 % asset-based —
## no procedural slabs anywhere on straights.
## Body local space: centre at floor mid-thickness; the sub-range spans local
## z −r_len/2 … +r_len/2; floor top is at local y +0.15.
func _tile_authored_straights(body: Node3D, r_len: float) -> void:
	var z: float = -r_len * 0.5
	var covered: float = 0.0
	while true:
		var entry: Dictionary = _piece_lib.best_straight(r_len - covered)
		if entry.is_empty():
			break
		var plen: float = float(entry.params.get("length", 0.0))
		if plen <= 0.0:
			break
		var inst: Node3D = _piece_lib.instance(entry)
		inst.position = Vector3(0.0, 0.15, z)
		inst.rotation_degrees.y = 180.0   # piece runs −Z after import; body forward is +Z
		body.add_child(inst)
		_register_track_emissives(inst)
		z += plen
		covered += plen

	var rest: float = r_len - covered
	if rest > 0.05:
		var short_e: Dictionary = _piece_lib.shortest_straight()
		if not short_e.is_empty():
			var slen: float = float(short_e.params.get("length", 0.0))
			if slen > 0.0:
				var tail: Node3D = _piece_lib.instance(short_e)
				tail.position = Vector3(0.0, 0.15, z)
				tail.rotation_degrees.y = 180.0
				tail.scale.z = rest / slen   # squash to close the gap exactly
				body.add_child(tail)
				_register_track_emissives(tail)


func _exit_tree() -> void:
	_practice_restore_speed()
	if _piece_lib != null:
		_piece_lib.clear()   # free orphan authored-piece templates
		_piece_lib = null


## Builds a smooth quad-strip ArrayMesh that follows the arc path.
## Both edges are expressed as (lateral, height) offsets in banked local space:
##   lateral — metres from track centreline (+right / −left in world terms)
##   height  — metres above the flat floor surface (applied along banked-up axis)
## normal_mode: 0 = banked-up (horizontal surfaces), 1 = inward (-banked_right*outer)
## outer: pass +1 or −1 for normal_mode=1 to control which way "inward" faces.
func _arc_quad_mesh(arc_s: float, arc_e: float, is_right: bool,
		lat_a: float, h_a: float, lat_b: float, h_b: float,
		normal_mode: int = 0, outer: float = 1.0, n: int = 72) -> ArrayMesh:
	var verts   := PackedVector3Array()
	var norms   := PackedVector3Array()
	var uvs     := PackedVector2Array()
	var indices := PackedInt32Array()
	var bsign: float = -1.0 if is_right else 1.0
	const BANK_MAX: float = 21.0   # must match the constant in _spawn_path_floors

	for i in range(n + 1):
		var t:   float    = float(i) / float(n)
		var pd:  float    = arc_s + (arc_e - arc_s) * t
		var seg: TrackSeg = _path_seg_at(pd)
		var ctr: Vector3  = seg.origin + seg.direction * (pd - seg.path_start)
		var bank: float   = BANK_MAX * sin(t * PI) * bsign
		var br:  Vector3  = seg.right.rotated(seg.direction, deg_to_rad(bank))
		var bu:  Vector3  = Vector3.UP.rotated(seg.direction, deg_to_rad(bank))

		verts.append(ctr + br * lat_a + bu * h_a)
		verts.append(ctr + br * lat_b + bu * h_b)
		var norm: Vector3 = bu if normal_mode == 0 else -br * outer
		norms.append(norm); norms.append(norm)
		uvs.append(Vector2(0.0, t)); uvs.append(Vector2(1.0, t))

	for i in range(n):
		var b: int = i * 2
		indices.append(b);     indices.append(b + 2); indices.append(b + 1)
		indices.append(b + 1); indices.append(b + 2); indices.append(b + 3)

	var arr: Array = []; arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX]  = indices
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## Spawn arc-specific decorations: outer barrier wall, inner accent strip,
## entry/exit beacon pillars, and a smooth floor overlay that hides seams.
## Called once per arc after _build_track_path().
func _spawn_arc_decorations() -> void:
	if _turn_junction_pds.is_empty():
		return
	var tw:      float = _track_full_width()
	var half_tw: float = tw * 0.5
	var barrier_col: Color = Color(0.96, 0.04, 0.05, 1.0)   # red — matches floor rails
	var accent_col:  Color = Color(0.20, 0.85, 1.00, 1.0)   # cyan inner accent
	var beacon_col:  Color = Color(1.00, 0.88, 0.25, 1.0)   # gold entry/exit markers

	for arc_idx in range(_turn_junction_pds.size()):
		var arc_s:    float = _turn_junction_pds[arc_idx]
		var arc_e:    float = _turn_arc_ends[arc_idx]
		var is_right: bool  = _turn_is_right[arc_idx]
		var outer:    float = 1.0 if is_right else -1.0
		# Authored Blender corner here → its own floor/curbs/lines replace the
		# procedural floor overlay + inner accent. Barrier and beacons still spawn.
		var authored: bool  = _authored_arcs.has(arc_idx)

		# ── Smooth floor overlay — single mesh covering the entire arc ────────────
		# Sits 2 mm above the individual floor slabs; same material so it updates
		# with the beat-pulse colour cycle exactly like the rest of the floor.
		if not authored:
			var floor_mi := MeshInstance3D.new()
			floor_mi.mesh = _arc_quad_mesh(arc_s, arc_e, is_right,
					-half_tw, 0.002, half_tw, 0.002, 0)
			if _floor_material != null:
				floor_mi.set_surface_override_material(0, _floor_material)
			world_fx_root.add_child(floor_mi)

		# ── Smooth outer barrier — one continuous curved wall ─────────────────────
		var bar_mi := MeshInstance3D.new()
		bar_mi.mesh = _arc_quad_mesh(arc_s, arc_e, is_right,
				outer * (half_tw + 0.08), 0.0,
				outer * (half_tw + 0.08), 1.6,
				1, outer)
		var bar_mat := StandardMaterial3D.new()
		bar_mat.albedo_color = barrier_col
		bar_mat.emission_enabled = true
		bar_mat.emission = barrier_col
		bar_mat.emission_energy_multiplier = 0.8
		bar_mi.material_override = bar_mat
		_world_rail_mats.append(bar_mat)
		world_fx_root.add_child(bar_mi)

		# ── Smooth inner accent strip — low glowing cyan band on inner floor edge ─
		if not authored:
			var acc_mi := MeshInstance3D.new()
			acc_mi.mesh = _arc_quad_mesh(arc_s, arc_e, is_right,
					-outer * half_tw * 0.36, 0.025,
					-outer * half_tw * 0.56, 0.025, 0)
			var acc_mat := StandardMaterial3D.new()
			acc_mat.albedo_color = accent_col
			acc_mat.emission_enabled = true
			acc_mat.emission = accent_col
			acc_mat.emission_energy_multiplier = 1.4
			acc_mi.material_override = acc_mat
			_world_strip_mats.append(acc_mat)
			world_fx_root.add_child(acc_mi)

		# ── Entry/exit beacon pillars — individual boxes framing each arc end ─────
		# Authored Blender "Beacon" pieces replace the procedural gold pillars
		# (the piece bakes its own lateral offset; mirrored for the far side).
		var beacon_entry: Dictionary = (_piece_lib.first_of("beacon") if _piece_lib != null else {})
		for junction_pd in [arc_s, arc_e]:
			var j_seg: TrackSeg = _path_seg_at(junction_pd)
			var j_pos: Vector3  = _path_world_pos(junction_pd)
			var j_rot: float    = rad_to_deg(atan2(j_seg.direction.x, j_seg.direction.z))
			for side in [-1.0, 1.0]:
				if not beacon_entry.is_empty():
					var bc_anchor := Node3D.new()
					bc_anchor.position           = j_pos
					bc_anchor.rotation_degrees.y = j_rot
					bc_anchor.scale.x            = side   # one authored side covers both
					world_fx_root.add_child(bc_anchor)
					var bc_inst: Node3D = _piece_lib.instance(beacon_entry)
					bc_inst.rotation_degrees.y = 180.0
					bc_anchor.add_child(bc_inst)
					_register_piece_emissives(bc_inst, _world_rail_mats)   # beat pulse
					continue
				var beacon: MeshInstance3D = _pieces.box_mesh(
					Vector3(0.14, 3.2, 0.14), beacon_col)
				beacon.position = j_pos \
					+ j_seg.right * (side * (half_tw + 0.55)) \
					+ Vector3(0.0, 1.6, 0.0)
				var bmat: StandardMaterial3D = beacon.material_override as StandardMaterial3D
				if bmat != null:
					bmat.emission_energy_multiplier = 1.8
					_world_rail_mats.append(bmat)
				world_fx_root.add_child(beacon)
			var bar: MeshInstance3D = _pieces.box_mesh(
				Vector3(tw + 1.2, 0.08, 0.08), beacon_col)
			bar.position           = j_pos + Vector3(0.0, 3.2, 0.0)
			bar.rotation_degrees.y = j_rot
			var barmat: StandardMaterial3D = bar.material_override as StandardMaterial3D
			if barmat != null:
				barmat.emission_energy_multiplier = 1.4
				_world_rail_mats.append(barmat)
			world_fx_root.add_child(bar)


## Spawn square corner pads (tw × tw) at each segment junction to fill the gap
## created by 90° turns.
func _spawn_corner_pieces() -> void:
	if _track_segs.size() < 2:
		return
	var track_root: Node3D = $Track
	var tw:    float = _track_full_width()
	var thick: float = 0.30
	var cy:    float = -thick * 0.5

	for i in range(1, _track_segs.size()):
		var seg:      TrackSeg = _track_segs[i - 1] as TrackSeg
		var next_seg: TrackSeg = _track_segs[i] as TrackSeg
		var junc_pd:  float    = seg.path_end()
		var junc_pos: Vector3  = seg.origin + seg.direction * seg.length

		# Skip if the angle between adjacent segments is too small — this covers both
		# same-direction WJ guard splits AND arc sub-segment joints (~11° each).
		# cos(15°) ≈ 0.966, so threshold 0.95 skips anything under ~18°.
		if seg.direction.dot(next_seg.direction) > 0.95:
			continue

		# Skip corner if it's in the wall-jump void
		if junc_pd >= _floor_cutoff_dist:
			continue

		# ── 1. Precise gap-fill corner pad ───────────────────────────────────
		# A full tw×tw pad centred at junc_pos protrudes on the outer corner and
		# z-fights with both flanking floor slabs.  Instead we place a tw/2×tw/2
		# pad that fills *only* the uncovered inner-corner triangle.
		#
		# Cross-product Y: negative = right turn, positive = left turn.
		# Gap centre = junction + (tw/4) forward along approach
		#                       + (tw/4) inward (opposite the turning side).
		var cross_y: float = seg.direction.x * next_seg.direction.z \
						   - seg.direction.z * next_seg.direction.x
		var gap_ctr: Vector3 = junc_pos \
			+ seg.direction * (tw * 0.25) \
			+ cross_y * seg.right * (tw * 0.25)
		gap_ctr.y = cy

		var body: StaticBody3D = StaticBody3D.new()
		body.position = gap_ctr

		var col_shape: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(tw * 0.5, thick, tw * 0.5)
		col_shape.shape = box
		body.add_child(col_shape)

		var mesh_inst: MeshInstance3D = _pieces.box_mesh(Vector3(tw * 0.5, thick, tw * 0.5), _floor_base_albedo)
		if _floor_material != null:
			mesh_inst.set_surface_override_material(0, _floor_material)
		body.add_child(mesh_inst)
		track_root.add_child(body)
