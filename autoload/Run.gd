extends Node
## Cross-scene run state.
##
## NOTE ON LIVES: `song_lives` is the real, live system — three tries per song,
## owned and decremented by Section_BeatRunner3d (death screen, pause > RESTART),
## refilled on a clear and seeded from GameConfig.lives_per_song.
##
## There used to be a SECOND, older lives system here as well: `lives = 20`,
## `lose_life()`, a `life_lost` signal and a `_game_over()` that kicked the
## player back to the main menu. Nothing could reach it — its only caller was
## LevelManager._on_section_finished(), which fires off a `section_finished`
## signal that Section_BeatRunner3d has never declared or emitted. It is gone
## rather than left lying around looking authoritative.

signal section_cleared(section_type)
signal level_cleared(level_index)

var runner_pattern_mode: String = "run_random"
var run_seed = 0
var level_index = 0
var section_index = 0

# The upgrade/shop layer's working copy for this session. Save owns the record:
# Save.sync_to_run() fills these in at the main menu and Save.sync_from_run()
# writes them back, so nothing here has to be careful about reaching disk.
var player_class = ""
var temp_upgrades = []
var core_upgrades = []
var shards = 0

var current_song_key: String = "stuck_in_a_game"
var song_lives: int = 3        # lives remaining for the current song attempt (per-song, not meta)

## Practice mode for the next level load: {song, t0, t1, speed, loop, label}.
## Empty = a normal run. Set by song select, cleared whenever a level is left
## for anything but a restart of the same part.
var practice: Dictionary = {}
## Practice checkpoints the player placed, per song key (Array of song times),
## kept for the whole session so they are still there when practice is left and
## opened again. Never saved to disk.
var practice_checkpoints: Dictionary = {}
## Free-play modifiers: the selection in song select (row id → option index,
## see Modifiers.gd), kept for the session, and the copy the level actually
## reads, set only when a free-play run starts and cleared for practice.
var modifiers: Dictionary = {}
var modifiers_live: Dictionary = {}
## The cutscene to play (data/cutscenes/<id>.txt) and the scene to go to after
## it. Set by the story map just before it changes to the cutscene scene.
var cutscene_id: String = ""
var cutscene_then: String = ""
## Cutscenes still to play after this one (the story map's watch-all key);
## cutscene_then is where to go once the queue is empty.
var cutscene_queue: Array[String] = []
## Watching again (the map's preview keys): don't mark anything as seen, so
## the story still plays them at their moments.
var cutscene_rewatch: bool = false

# ── Story Mode context ───────────────────────────────────────────────────────
## The story-map node whose level is currently loaded, or "" when the level was
## started from Freeplay. StoryMap sets it on the way in and clears it on the
## way back, so it is non-empty only while a story level is actually running.
##
## The level itself never learns what a story node IS — it only asks the three
## helpers below. That is what keeps Section_BeatRunner3d identical for both
## modes: Freeplay is simply "the story context is empty".
var story_node_id: String = ""

## Set when a story level is played to the end, and consumed by the map on the
## way back so it plays the reveal instead of just showing the newly opened rift
## already sitting there. Separate from the saved cleared-list on purpose: "is
## cleared" and "was JUST cleared" are different questions and only the second
## one should trigger a cutscene.
var story_just_cleared: String = ""

## The colour of the rift the player stepped into, so the level's own gateway
## rifts can be built to match it. The level still never learns what a story
## node IS — it is handed a colour, not an id to look up.
var story_accent: Color = Color(0.72, 0.30, 1.00)

## The finished run's numbers, handed back to the map.
##
## Story Mode has no results screen inside the level: the way out of a story
## level is the map, so the score is reported there. Empty except on the one
## trip from a finished level back to the map. Keys: score, best, is_perfect,
## is_new_high, grade, grade_color, max_combo, hit, missed, accuracy.
var story_result: Dictionary = {}

func in_story_mode() -> bool:
	return story_node_id != ""

## Where backing out of a level goes. Freeplay came from the song list, a story
## run came from the map, and each should return where it came from.
func level_exit_scene() -> String:
	return "res://scenes/story/StoryMap.tscn" if in_story_mode() else "res://scenes/SongSelect.tscn"

## The name for that destination. It lives next to the path deliberately — the
## death, pause and results screens each label this exit themselves, and a label
## that disagrees with where the button actually goes is worse than either.
## Each screen keeps its own icon; only the words come from here.
func level_exit_name() -> String:
	return "STORY MAP" if in_story_mode() else "SONG SELECT"

## Called by the runner when a song is played to the end. No-op in Freeplay, so
## the call site does not need to branch.
func on_story_level_cleared() -> void:
	if story_node_id == "":
		return
	Save.mark_story_cleared(story_node_id)
	Save.set_story_position(story_node_id)
	story_just_cleared = story_node_id

## Drops the story context, so a level started later from Freeplay is not
## mistaken for a story run.
func end_story_context() -> void:
	story_node_id = ""
	story_just_cleared = ""
	story_result = {}

func start_new_run(seed_value, chosen_class):
	run_seed = seed_value
	level_index = 0
	section_index = 0
	player_class = chosen_class
	temp_upgrades.clear()
	core_upgrades.clear()
	shards = 0
func add_temp_upgrade(id):
	if not temp_upgrades.has(id):
		temp_upgrades.append(id)
func on_section_clear(section_type):
	emit_signal("section_cleared", section_type)
	section_index += 1
func on_level_clear():
	for u in temp_upgrades:
		if not core_upgrades.has(u):
			core_upgrades.append(u)
	temp_upgrades.clear()
	emit_signal("level_cleared", level_index)
	level_index += 1
	section_index = 0
