extends RefCounted
class_name Modifiers

## Free-play modifiers: what they are, what each option is worth, and the
## combined score multiplier. Chosen in song select (M / gamepad X), carried
## into the level in Run.modifiers_live, and only there — story mode and
## practice never see them (the level checks both before reading them).
##
## The final score is multiplied by the product of the chosen options' values,
## so an easier run scores less and a harder one more, and modded runs can share
## the high-score table with unmodded ones. A row's first value is its default.

const ROWS: Array[Dictionary] = [
	{"id": "speed", "name": "SPEED", "opts": [
		{"v": 1.0,  "label": "NORMAL",        "mult": 1.0,  "desc": "The song as written."},
		{"v": 0.75, "label": "SLOW  75%",     "mult": 0.6,  "desc": "Everything at three-quarter speed. The song stays in key."},
		{"v": 0.9,  "label": "CHILL  90%",    "mult": 0.85, "desc": "A little slower."},
		{"v": 1.15, "label": "FAST  115%",    "mult": 1.15, "desc": "A little faster."},
		{"v": 1.3,  "label": "HYPER  130%",   "mult": 1.35, "desc": "Much faster. The song stays in key."},
	]},
	{"id": "pitch", "name": "SPEED SOUND", "opts": [
		{"v": "keep",   "label": "KEEP PITCH",     "mult": 1.0,  "desc": "A faster or slower song stays in its own key."},
		{"v": "follow", "label": "PITCH FOLLOWS",  "mult": 1.0,  "desc": "Faster sounds higher, slower sounds lower: no processing, the cleanest sound."},
	]},
	{"id": "fail", "name": "FAILING", "opts": [
		{"v": "normal", "label": "NORMAL",         "mult": 1.0,  "desc": "Health and lives as usual."},
		{"v": "nofail", "label": "NO FAIL",        "mult": 0.5,  "desc": "Health never runs out and falls are caught."},
		{"v": 10,       "label": "10 MISSES",      "mult": 1.1,  "desc": "No health bar: the run ends on the 10th miss."},
		{"v": 5,        "label": "5 MISSES",       "mult": 1.2,  "desc": "No health bar: the run ends on the 5th miss."},
		{"v": 1,        "label": "SUDDEN DEATH",   "mult": 1.6,  "desc": "One miss and the run is over."},
	]},
	{"id": "gates", "name": "GATES", "opts": [
		{"v": "normal", "label": "NORMAL",        "mult": 1.0,  "desc": "Every gate the chart has."},
		{"v": "fewer",  "label": "FEWER",         "mult": 0.7,  "desc": "About half as many gates in busy stretches."},
	]},
	{"id": "window", "name": "TIMING", "opts": [
		{"v": 1.0,  "label": "NORMAL",            "mult": 1.0,  "desc": "The usual hit window."},
		{"v": 1.35, "label": "FORGIVING",         "mult": 0.8,  "desc": "Wider hit window, in time and in the lane."},
		{"v": 0.8,  "label": "STRICT",            "mult": 1.2,  "desc": "Narrower hit window."},
	]},
	{"id": "sight", "name": "SIGHT", "opts": [
		{"v": "normal",   "label": "NORMAL",      "mult": 1.0,  "desc": "Gates show well ahead."},
		{"v": "hidden",   "label": "HIDDEN",      "mult": 1.2,  "desc": "Gates only appear a couple of beats before you reach them."},
		{"v": "blackout", "label": "BLACKOUT",    "mult": 1.35, "desc": "The whole song is an electric zone."},
	]},
	{"id": "heal", "name": "HEALING", "opts": [
		{"v": true,  "label": "ON",               "mult": 1.0,  "desc": "Clean gates heal you."},
		{"v": false, "label": "NO HEALING",       "mult": 1.15, "desc": "Health only ever goes down."},
	]},
	{"id": "precision", "name": "PRECISION", "opts": [
		{"v": false, "label": "OFF",              "mult": 1.0,  "desc": "Any hit keeps the combo."},
		{"v": true,  "label": "GOODS BREAK COMBO", "mult": 1.15, "desc": "A GOOD still passes, but the combo resets."},
	]},
	{"id": "helpers", "name": "HELPERS", "opts": [
		{"v": "normal",  "label": "NORMAL",            "mult": 1.0,  "desc": "FEVER and shield pickups as usual."},
		{"v": "shields", "label": "START WITH 2 SHIELDS", "mult": 0.85, "desc": "Two misses forgiven from the start."},
		{"v": "purist",  "label": "PURIST",            "mult": 1.1,  "desc": "No FEVER and no shield pickups."},
	]},
]


## Option index chosen for each row id, from a selection dictionary.
static func index_of(sel: Dictionary, id: String) -> int:
	return int(sel.get(id, 0))


## The value of a row's chosen option.
static func value(sel: Dictionary, id: String) -> Variant:
	for r: Dictionary in ROWS:
		if String(r["id"]) == id:
			var opts: Array = r["opts"]
			return opts[clampi(index_of(sel, id), 0, opts.size() - 1)]["v"]
	return null


## Combined score multiplier, rounded to 0.05.
static func multiplier(sel: Dictionary) -> float:
	var m: float = 1.0
	for r: Dictionary in ROWS:
		var opts: Array = r["opts"]
		m *= float(opts[clampi(index_of(sel, String(r["id"])), 0, opts.size() - 1)]["mult"])
	return snappedf(m, 0.05)


## Short names of everything not at its default, for HUD and results.
static func summary(sel: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	for r: Dictionary in ROWS:
		var i: int = index_of(sel, String(r["id"]))
		if i > 0:
			var opts: Array = r["opts"]
			out.append(String(opts[clampi(i, 0, opts.size() - 1)]["label"]).replace("  ", " "))
	return out


static func any(sel: Dictionary) -> bool:
	for r: Dictionary in ROWS:
		if index_of(sel, String(r["id"])) > 0:
			return true
	return false
