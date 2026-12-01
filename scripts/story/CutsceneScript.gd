extends RefCounted
class_name CutsceneScript

## Reads a cutscene written as a plain text file (data/cutscenes/<name>.txt)
## into a list of steps for Cutscene.gd to play. The format is meant to be
## written by hand, like a screenplay — see data/cutscenes/HOW_TO_WRITE.txt.
##
##   # a comment
##   PLACE: rift                    the setting (rift, or city at a level's rift)
##   MEEKO: Where... am I?          a line of dialogue (speech bubble)
##   MEEKO (thinks): Huh.           a thought bubble
##   MEEKO (shouts): HEY!           a shouted line
##   [meeko walks to center]        stage directions, in square brackets
##   [camera close meeko]
##   [wait 1.5]
##
## A direction ending in " &" starts and the next step runs at the same time
## (two characters walking at once, say). Anything not understood becomes a
## "note" step, shown on screen in the editor so a typo is easy to find.

## Steps: {kind, line, ...}. kinds: say, act, camera, wait, fade, flash, shake,
## place, note.
var steps: Array[Dictionary] = []
var place: String = "rift"
var place_arg: String = ""
## Which rift's street the crack looks out on (OUTSIDE: level_2).
var outside: String = ""
var title: String = ""
var errors: PackedStringArray = []


static func load_file(path: String) -> CutsceneScript:
	var cs := CutsceneScript.new()
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		cs.errors.append("Could not open %s" % path)
		return cs
	cs.parse(f.get_as_text())
	f.close()
	return cs


func parse(text: String) -> void:
	var n: int = 0
	for raw: String in text.split("\n"):
		n += 1
		var line: String = raw.strip_edges()
		if line == "" or line.begins_with("#") or line.begins_with("//"):
			continue
		# Setting lines.
		var up: String = line.to_upper()
		if up.begins_with("PLACE:"):
			var parts: PackedStringArray = line.substr(6).strip_edges().to_lower().split(" ", false)
			if not parts.is_empty():
				place = parts[0]
				place_arg = parts[1] if parts.size() > 1 else ""
			continue
		if up.begins_with("OUTSIDE:"):
			outside = line.substr(8).strip_edges().to_lower().replace(" ", "_")
			continue
		if up.begins_with("TITLE:"):
			title = line.substr(6).strip_edges()
			continue
		# Stage directions.
		if line.begins_with("[") and line.ends_with("]") or line.begins_with("[") and line.ends_with("] &"):
			# The "&" may sit outside or inside the brackets: [x] &  or  [x &]
			var inner: String = line.trim_suffix("&").strip_edges().trim_prefix("[").trim_suffix("]").strip_edges()
			var together: bool = line.ends_with("&") or inner.ends_with("&")
			inner = inner.trim_suffix("&").strip_edges()
			var st: Dictionary = _direction(inner.to_lower(), n)
			st["together"] = together
			steps.append(st)
			continue
		# Dialogue: NAME: text   or   NAME (thinks): text
		var colon: int = line.find(":")
		if colon > 0:
			var who_part: String = line.substr(0, colon).strip_edges()
			var said: String = line.substr(colon + 1).strip_edges()
			var style: String = "say"
			var paren: int = who_part.find("(")
			if paren > 0:
				var how: String = who_part.substr(paren + 1).trim_suffix(")").strip_edges().to_lower()
				who_part = who_part.substr(0, paren).strip_edges()
				if how.begins_with("think"):
					style = "think"
				elif how.begins_with("shout") or how.begins_with("yell"):
					style = "shout"
				elif how.begins_with("whisper"):
					style = "whisper"
			steps.append({"kind": "say", "who": who_part.to_lower(), "text": said, "style": style, "line": n})
			continue
		_note("Line %d not understood: %s" % [n, line], n)


func _direction(d: String, n: int) -> Dictionary:
	var w: PackedStringArray = d.split(" ", false)
	if w.is_empty():
		return {"kind": "note", "text": "Empty direction", "line": n}
	match w[0]:
		"wait", "pause":
			return {"kind": "wait", "secs": float(w[1]) if w.size() > 1 else 1.0, "line": n}
		"fade":
			var dir: String = w[1] if w.size() > 1 else "in"
			var secs: float = float(w[2]) if w.size() > 2 else 1.0
			return {"kind": "fade", "dir": dir, "secs": secs, "line": n}
		"flash":
			return {"kind": "flash", "line": n}
		"shake":
			return {"kind": "shake", "amount": float(w[1]) if w.size() > 1 else 1.0, "line": n}
		"camera", "cam":
			# camera <shot> [target] [target2] [slow]
			var slow: bool = w.has("slow") or w.has("smooth")
			var rest: PackedStringArray = []
			for k in range(1, w.size()):
				if w[k] != "slow" and w[k] != "smooth" and w[k] != "on" and w[k] != "and":
					rest.append(w[k])
			return {"kind": "camera", "shot": rest[0] if rest.size() > 0 else "wide",
				"target": rest[1] if rest.size() > 1 else "", "target2": rest[2] if rest.size() > 2 else "",
				"slow": slow, "line": n}
		"rift":
			# rift opens at <mark> / rift closes
			var what: String = w[1] if w.size() > 1 else "opens"
			var at: String = w[w.size() - 1] if w.size() > 3 and w[2] == "at" else "back"
			return {"kind": "rift", "what": what, "at": at, "line": n}
		"music":
			return {"kind": "music", "what": " ".join(w.slice(1)), "line": n}
		"name", "names":
			# name meeko — from here on his bubbles show his real name
			return {"kind": "name", "who": w[1] if w.size() > 1 else "meeko", "line": n}
		"scanner":
			# scanner spikes — Anne's reader goes wild
			return {"kind": "scanner", "what": w[1] if w.size() > 1 else "spikes", "line": n}
		"lights":
			# lights off / lights on
			return {"kind": "lights", "what": w[1] if w.size() > 1 else "on", "line": n}
		"energy", "light":
			# energy gathers at <mark>
			var eat: String = w[w.size() - 1] if w.size() > 2 and w[w.size() - 2] == "at" else "center"
			return {"kind": "energy", "at": eat, "line": n}
		"crack":
			# crack opens at <mark> / crack closes
			var cw: String = w[1] if w.size() > 1 else "opens"
			# crack moves back / closer / left / right [metres] [slow|fast]
			# crack moves to <mark>   (also: drifts, floats, slides, backs away...)
			if cw in ["moves", "move", "drifts", "drift", "floats", "float", "slides",
					"slide", "glides", "glide", "pulls", "backs", "retreats", "goes", "walks"]:
				var cst: Dictionary = {"kind": "crack", "what": "moves", "move": "back", "line": n}
				if cw == "retreats":
					cst["move"] = "back"
				for k in range(2, w.size()):
					var t: String = w[k]
					if t == "to" and k + 1 < w.size():
						cst["move"] = "to"
						cst["to"] = w[k + 1]
						break
					elif t in ["back", "away", "closer", "forward", "near", "left", "right"]:
						cst["move"] = t
					elif t.is_valid_float():
						cst["dist"] = float(t)
					elif t == "slow":
						cst["dur"] = 4.0
					elif t == "fast":
						cst["dur"] = 0.6
				return cst
			var cat: String = w[w.size() - 1] if w.size() > 3 and w[2] == "at" else "back"
			return {"kind": "crack", "what": cw, "at": cat, "line": n}
		"cut", "go":
			# cut to city level_3 / cut to rift
			var rest: PackedStringArray = []
			for k in range(1, w.size()):
				if w[k] != "to":
					rest.append(w[k])
			return {"kind": "cut", "place": rest[0] if rest.size() > 0 else "rift",
				"arg": rest[1] if rest.size() > 1 else "", "line": n}
	# <actor> <verb> ...
	var who: String = w[0]
	var verb: String = w[1] if w.size() > 1 else ""
	var args: PackedStringArray = w.slice(2)
	# Drop filler words so "walks to the center" and "walks to center" match.
	var clean: PackedStringArray = []
	for a: String in args:
		if not a in ["to", "the", "at", "from", "toward", "towards", "a", "into", "on"]:
			clean.append(a)
	return {"kind": "act", "who": who, "verb": verb, "args": clean, "raw": d, "line": n}


func _note(text: String, n: int) -> void:
	errors.append(text)
	steps.append({"kind": "note", "text": text, "line": n})
