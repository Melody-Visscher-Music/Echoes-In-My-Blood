extends Control
class_name SpeechBubble

## A comic speech bubble that follows a character on screen: a rounded panel
## above their head with a tail pointing down at them, the speaker's name on a
## tag, and the line typed out letter by letter.
##
## Styles: "say" (white bubble), "think" (soft bubble with a trail of dots
## instead of a tail), "shout" (bold, warm, shaking a little), "whisper"
## (smaller, faded). Cutscene.gd owns one, moves its anchor every frame, and
## asks is_done() / finish() when the player presses to continue.

const CHARS_PER_SEC: float = 42.0
const MAX_W: float = 560.0

var _panel: PanelContainer = null
var _name: Label = null
var _text: Label = null
var _style_box: StyleBoxFlat = null
var _anchor: Vector2 = Vector2.ZERO
var _style: String = "say"
var _shown: float = 0.0
var _total: int = 0
var _t: float = 0.0
var _s: float = 1.0
var _pop: float = 0.0
var _accent: Color = Color.WHITE
var _active: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_s = UiStyle.scale_for(get_viewport().get_visible_rect().size)
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_box = StyleBoxFlat.new()
	_style_box.set_corner_radius_all(int(22 * _s))
	_style_box.set_border_width_all(int(3 * _s))
	_style_box.content_margin_left = 22 * _s
	_style_box.content_margin_right = 22 * _s
	_style_box.content_margin_top = 14 * _s
	_style_box.content_margin_bottom = 16 * _s
	_panel.add_theme_stylebox_override("panel", _style_box)
	add_child(_panel)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(2 * _s))
	_panel.add_child(box)
	_name = UiStyle.label("", UiStyle.caption(3.0), int(12 * _s), Color.WHITE)
	box.add_child(_name)
	_text = UiStyle.label("", UiStyle.display(700), int(22 * _s), Color.WHITE)
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(180 * _s, 0)
	box.add_child(_text)
	visible = false


## Shows a new line. `accent` colours the name tag and the bubble's rim.
func show_line(speaker: String, line: String, style: String, accent: Color) -> void:
	_style = style
	_accent = accent
	_name.text = speaker.to_upper()
	_text.text = line
	_total = line.length()
	_shown = 0.0
	_text.visible_characters = 0
	_pop = 0.0
	_active = true
	var fill: Color = Color(0.98, 0.97, 1.0)
	var ink: Color = Color(0.08, 0.06, 0.14)
	var rim: Color = accent.darkened(0.15)
	var size_px: int = 22
	match style:
		"think":
			fill = Color(0.93, 0.95, 1.0, 0.94)
			_style_box.set_corner_radius_all(int(40 * _s))
		"shout":
			fill = Color(1.0, 0.95, 0.75)
			rim = Color(0.95, 0.35, 0.2)
			size_px = 27
			_style_box.set_corner_radius_all(int(8 * _s))
		"whisper":
			fill = Color(0.96, 0.96, 1.0, 0.82)
			ink = Color(0.25, 0.22, 0.35)
			size_px = 18
			_style_box.set_corner_radius_all(int(22 * _s))
		_:
			_style_box.set_corner_radius_all(int(22 * _s))
	_style_box.bg_color = fill
	_style_box.border_color = rim
	_style_box.set_border_width_all(int((5 if style == "shout" else 3) * _s))
	_text.add_theme_color_override("font_color", ink)
	_text.add_theme_font_size_override("font_size", int(size_px * _s))
	_name.add_theme_color_override("font_color", accent.darkened(0.3))
	# Width: wraps at MAX_W; shorter lines get a snug bubble.
	# Measured with the font itself: a wrapping label reports no natural width.
	_panel.size = Vector2.ZERO
	var font: Font = _text.get_theme_font("font")
	var natural: float = font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1,
		int(size_px * _s)).x + 4.0 * _s
	var name_w: float = _name.get_theme_font("font").get_string_size(_name.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		int(12 * _s)).x + 30.0 * _s
	_text.custom_minimum_size.x = clampf(maxf(natural, name_w), 120.0 * _s, MAX_W * _s)
	visible = true


func hide_bubble() -> void:
	_active = false
	visible = false


func point_at(p: Vector2) -> void:
	_anchor = p


func is_done() -> bool:
	return int(_shown) >= _total


func finish() -> void:
	_shown = float(_total)
	_text.visible_characters = -1


func _process(delta: float) -> void:
	if not _active:
		return
	_t += delta
	if _shown < float(_total):
		_shown = minf(float(_total), _shown + delta * CHARS_PER_SEC)
		_text.visible_characters = int(_shown)
	_pop = minf(1.0, _pop + delta * 7.0)
	# Above the head, kept on screen.
	var vp: Vector2 = get_viewport_rect().size
	var sz: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = sz
	var gap: float = 70.0 * _s
	var pos: Vector2 = _anchor - Vector2(sz.x * 0.5, sz.y + gap)
	pos.x = clampf(pos.x, 24.0 * _s, vp.x - sz.x - 24.0 * _s)
	pos.y = clampf(pos.y, 24.0 * _s, vp.y - sz.y - 140.0 * _s)
	if _style == "shout":
		pos += Vector2(randf_range(-2, 2), randf_range(-2, 2)) * _s
	var e: float = 1.0 - pow(1.0 - _pop, 3.0)
	_panel.pivot_offset = sz * 0.5
	_panel.scale = Vector2.ONE * lerpf(0.6, 1.0, e)
	_panel.modulate.a = e
	_panel.position = pos
	queue_redraw()


func _draw() -> void:
	if not _active or _panel == null:
		return
	var r: Rect2 = Rect2(_panel.position, _panel.size)
	var tip: Vector2 = _anchor
	var base_y: float = r.end.y - 4.0 * _s
	var bx: float = clampf(tip.x, r.position.x + 40.0 * _s, r.end.x - 40.0 * _s)
	var a: float = _panel.modulate.a
	var fill: Color = _style_box.bg_color
	var rim: Color = _style_box.border_color
	fill.a *= a
	rim.a *= a
	if _style == "think":
		# A trail of shrinking dots down to the head.
		for k in 3:
			var f: float = float(k + 1) / 4.0
			var c: Vector2 = Vector2(bx, base_y + 10.0 * _s).lerp(tip + Vector2(0, -20.0 * _s), f)
			var rad: float = lerpf(11.0, 4.0, f) * _s
			draw_circle(c, rad + 2.0 * _s, rim)
			draw_circle(c, rad, fill)
		return
	# A tail from the bubble's bottom edge to just above the head.
	var end: Vector2 = Vector2(bx, base_y).lerp(tip, 0.72)
	var w: float = 16.0 * _s
	var pts := PackedVector2Array([Vector2(bx - w, base_y), Vector2(bx + w, base_y), end])
	draw_colored_polygon(pts, rim)
	var inner := PackedVector2Array([Vector2(bx - w + 4.0 * _s, base_y - 2.0), Vector2(bx + w - 4.0 * _s, base_y - 2.0),
		end + (Vector2(bx, base_y) - end).normalized() * 5.0 * _s])
	draw_colored_polygon(inner, fill)
