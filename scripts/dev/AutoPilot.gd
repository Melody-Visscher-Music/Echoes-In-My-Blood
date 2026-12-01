extends DemoPilot

## TEMPORARY — part of the DevTools testing console. Delete with it.
##
## The dev autoplay: the shipping DemoPilot (scripts/beat3d/DemoPilot.gd) at the
## skill level the console picks, DevTools.autoplay_skill, God (0) to Noob (4).


func _ready() -> void:
	super._ready()
	name = "DevAutoPilot"
	_skill = clampi(int(DevTools.autoplay_skill), 0, FUMBLE.size() - 1)
