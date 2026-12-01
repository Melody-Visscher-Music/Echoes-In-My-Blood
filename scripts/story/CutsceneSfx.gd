class_name CutsceneSfx
extends Node

## Sound design for the cutscenes — and only the cutscenes (gameplay has its
## own sounds and none of this touches them).
##
## Every sound is synthesised here in code: oscillators, filtered noise, bells,
## a small stereo reverb. Painting audio sample by sample in GDScript is slow,
## so each sound is made once, saved to assets/cutscene_sfx/ as a .wav (from the
## editor) and loaded from there ever after; in memory it is cached as well.
##
## The idea behind it: in the rift EVERYTHING is music. His footsteps there are
## little marimba notes, the place hums in a chord, the lights come on as an
## arpeggio. In the normal world his steps are dull thuds and the air is just
## wind — nothing sings back.

const RATE: int = 32000
const DIR: String = "res://assets/cutscene_sfx/"
const POOL: int = 14
const LOOPS: Array[String] = ["rift_hum", "city_amb", "crack_hum"]

static var _cache: Dictionary = {}

## The birth's timing, shared with the picture (Cutscene._gather), so the floor
## pulses on the same heartbeats you hear and the burst lands on the beat.
const BIRTH_LEN: float = 3.9
const BIRTH_IMPLODE: float = 3.6


## Heartbeats through the build-up: slow at first, faster and faster.
static func birth_beats() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var t: float = 0.2
	var gap: float = 0.72
	while t < BIRTH_IMPLODE - 0.12:
		out.append(t)
		t += gap
		gap = maxf(0.09, gap * 0.82)
	return out

var _players: Array[AudioStreamPlayer] = []
var _next: int = 0
var _loops: Dictionary = {}   # name -> AudioStreamPlayer


# ═════════════════════════════════════════════════════════════════════════════
# Playing
# ═════════════════════════════════════════════════════════════════════════════

func _ready() -> void:
	var bus: String = "SFX" if AudioServer.get_bus_index("SFX") >= 0 else "Master"
	for i in POOL:
		var p := AudioStreamPlayer.new()
		p.bus = bus
		add_child(p)
		_players.append(p)


## One-shot. `pitch` also stretches it (it's a resampling pitch).
func play(name: String, db: float = 0.0, pitch: float = 1.0) -> void:
	var s: AudioStream = stream(name)
	if s == null:
		return
	# The quietest-sounding free voice: an idle one, else the oldest.
	var p: AudioStreamPlayer = null
	for i in POOL:
		var c: AudioStreamPlayer = _players[(_next + i) % POOL]
		if not c.playing:
			p = c
			_next = (_next + i + 1) % POOL
			break
	if p == null:
		p = _players[_next]
		_next = (_next + 1) % POOL
	p.stream = s
	p.volume_db = db
	p.pitch_scale = pitch
	p.play()


## A looping bed (ambience). Fades in; calling again just retargets the volume.
func loop(name: String, db: float, fade: float = 1.0) -> void:
	var p: AudioStreamPlayer = _loops.get(name, null)
	if p == null:
		var s: AudioStream = stream(name)
		if s == null:
			return
		p = AudioStreamPlayer.new()
		p.bus = _players[0].bus if not _players.is_empty() else "Master"
		p.stream = s
		p.volume_db = -60.0
		add_child(p)
		p.play()
		_loops[name] = p
	var tw: Tween = create_tween()
	tw.tween_property(p, "volume_db", db, maxf(fade, 0.01))


func loop_stop(name: String, fade: float = 1.0) -> void:
	var p: AudioStreamPlayer = _loops.get(name, null)
	if p == null:
		return
	_loops.erase(name)
	var tw: Tween = create_tween()
	tw.tween_property(p, "volume_db", -60.0, maxf(fade, 0.01))
	tw.tween_callback(p.queue_free)


func stop_all(fade: float = 0.5) -> void:
	for n: String in _loops.keys():
		loop_stop(n, fade)


# ═════════════════════════════════════════════════════════════════════════════
# Making / loading sounds
# ═════════════════════════════════════════════════════════════════════════════

## Every sound there is (for baking them all at once).
static func all_names() -> PackedStringArray:
	var out := PackedStringArray([
		"birth_gather", "birth_burst", "birth_first", "form_rise", "lights_wave", "rift_hum", "city_amb",
		"crack_open", "crack_close", "crack_hum", "rift_flare", "dash", "skid",
		"sparkle", "flash", "rumble", "whoosh_cut", "hop", "land",
		"bubble_pop", "advance", "scan_beep", "scan_alarm",
	])
	for i in 5:
		out.append("step_rift_%d" % i)
	for i in 3:
		out.append("step_city_%d" % i)
	for v: String in ["meeko", "anne", "other"]:
		for i in 6:
			out.append("blip_%s_%d" % [v, i])
	for i in 4:
		out.append("blip_whisper_%d" % i)
		out.append("blip_think_%d" % i)
	return out


static func stream(name: String) -> AudioStream:
	if _cache.has(name):
		return _cache[name]
	var path: String = DIR + name + ".wav"
	if ResourceLoader.exists(path):
		var s: AudioStream = load(path) as AudioStream
		# The ambience beds loop whatever the .wav file says about it.
		var w0 := s as AudioStreamWAV
		if w0 != null and name in LOOPS:
			w0.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w0.loop_begin = 0
			w0.loop_end = int(w0.get_length() * float(w0.mix_rate))
		_cache[name] = s
		return s
	var w: AudioStreamWAV = _make(name)
	_cache[name] = w
	if w != null and OS.has_feature("editor"):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
		w.save_to_wav(ProjectSettings.globalize_path(path))
	return w


# ── DSP building blocks (mono float buffers) ─────────────────────────────────

static var _rng := RandomNumberGenerator.new()


static func _buf(secs: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(secs * RATE))
	return b


## Oscillator with an exponential glide and an attack / exponential release.
## shape: 0 sine, 1 triangle, 2 soft square (odd harmonics), 3 saw-ish.
static func _tone(d: PackedFloat32Array, t0: float, dur: float, f0: float, f1: float,
		amp: float, shape: int = 0, attack: float = 0.01, release: float = 0.1) -> void:
	var i0: int = int(t0 * RATE)
	var n: int = int(dur * RATE)
	var ph: float = 0.0
	for i in n:
		var k: int = i0 + i
		if k < 0 or k >= d.size():
			continue
		var u: float = float(i) / float(n)
		var f: float = f0 * pow(f1 / f0, u)
		ph += f / RATE
		var x: float
		var p: float = fmod(ph, 1.0)
		match shape:
			1: x = 1.0 - 4.0 * absf(p - 0.5)
			2: x = sin(TAU * p) + sin(TAU * p * 3.0) / 3.0 + sin(TAU * p * 5.0) / 5.0
			3: x = sin(TAU * p) + sin(TAU * p * 2.0) / 2.0 + sin(TAU * p * 3.0) / 3.0 + sin(TAU * p * 4.0) / 4.0
			_: x = sin(TAU * p)
		var t: float = float(i) / RATE
		var e: float = minf(1.0, t / maxf(attack, 0.0005))
		var left: float = dur - t
		if left < release:
			e *= left / maxf(release, 0.0005)
		d[k] += x * amp * e


## A decaying tone (bells, plucks, glints): partial ratios and their levels.
static func _bell(d: PackedFloat32Array, t0: float, f: float, amp: float, decay: float,
		ratios: Array = [1.0, 2.76, 5.4, 8.93], levels: Array = [1.0, 0.45, 0.22, 0.1]) -> void:
	var i0: int = int(t0 * RATE)
	var n: int = int(decay * 5.0 * RATE)
	for j in ratios.size():
		var fr: float = f * float(ratios[j])
		if fr > RATE * 0.45:
			continue
		var lv: float = float(levels[j]) * amp
		var dj: float = decay / (1.0 + float(j) * 0.8)
		var w: float = TAU * fr / RATE
		for i in n:
			var k: int = i0 + i
			if k < 0 or k >= d.size():
				break
			var t: float = float(i) / RATE
			var e: float = exp(-t / dj) * minf(1.0, t / 0.002)
			if e < 0.0005:
				break
			d[k] += sin(w * float(i)) * lv * e


## A pitch-dropping sine hit (thumps, subs, heartbeats).
static func _thump(d: PackedFloat32Array, t0: float, f0: float, f1: float, dur: float, amp: float) -> void:
	var i0: int = int(t0 * RATE)
	var n: int = int(dur * RATE)
	var ph: float = 0.0
	for i in n:
		var k: int = i0 + i
		if k < 0 or k >= d.size():
			continue
		var u: float = float(i) / float(n)
		var f: float = f1 + (f0 - f1) * exp(-u * 6.0)
		ph += f / RATE
		var t: float = float(i) / RATE
		var e: float = minf(1.0, t / 0.003) * pow(1.0 - u, 2.0)
		d[k] += sin(TAU * ph) * amp * e


## Noise through a band-pass whose centre glides from f0 to f1 (whooshes, wind,
## swells). Envelope: attack, hold, release in seconds; `curve` > 1 swells late.
static func _band(d: PackedFloat32Array, t0: float, dur: float, f0: float, f1: float, q: float,
		amp: float, attack: float, release: float, curve: float = 1.0, f_mid: float = -1.0) -> void:
	var i0: int = int(t0 * RATE)
	var n: int = int(dur * RATE)
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	var b0: float = 0.0
	var b2: float = 0.0
	var a1: float = 0.0
	var a2: float = 0.0
	for i in n:
		var k: int = i0 + i
		var u: float = float(i) / float(n)
		if i % 32 == 0:
			var f: float
			if f_mid > 0.0:
				f = f0 * pow(f_mid / f0, u * 2.0) if u < 0.5 else f_mid * pow(f1 / f_mid, (u - 0.5) * 2.0)
			else:
				f = f0 * pow(f1 / f0, u)
			f = clampf(f, 20.0, RATE * 0.45)
			var w0: float = TAU * f / RATE
			var alpha: float = sin(w0) / (2.0 * q)
			var a0: float = 1.0 + alpha
			b0 = alpha / a0
			b2 = -alpha / a0
			a1 = -2.0 * cos(w0) / a0
			a2 = (1.0 - alpha) / a0
		var x: float = _rng.randf_range(-1.0, 1.0)
		var y: float = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
		x2 = x1; x1 = x; y2 = y1; y1 = y
		if k < 0 or k >= d.size():
			continue
		var t: float = float(i) / RATE
		var e: float = pow(minf(1.0, t / maxf(attack, 0.0005)), curve)
		var left: float = dur - t
		if left < release:
			e *= left / maxf(release, 0.0005)
		d[k] += y * amp * e * 2.5


## Low-passed noise (rumbles, thuds, hiss), cutoff gliding f0 -> f1.
static func _lownoise(d: PackedFloat32Array, t0: float, dur: float, f0: float, f1: float,
		amp: float, attack: float, release: float) -> void:
	var i0: int = int(t0 * RATE)
	var n: int = int(dur * RATE)
	var y: float = 0.0
	for i in n:
		var k: int = i0 + i
		var u: float = float(i) / float(n)
		var f: float = f0 * pow(f1 / f0, u)
		var a: float = 1.0 - exp(-TAU * f / RATE)
		y += a * (_rng.randf_range(-1.0, 1.0) - y)
		if k < 0 or k >= d.size():
			continue
		var t: float = float(i) / RATE
		var e: float = minf(1.0, t / maxf(attack, 0.0005))
		var left: float = dur - t
		if left < release:
			e *= left / maxf(release, 0.0005)
		d[k] += y * amp * e * 3.0


## Sharp little clicks at a density gliding from r0 to r1 per second (crackle,
## glass, static).
static func _crackle(d: PackedFloat32Array, t0: float, dur: float, r0: float, r1: float, amp: float, bright: float = 1.0) -> void:
	var t: float = 0.0
	while t < dur:
		var u: float = t / dur
		var r: float = lerpf(r0, r1, u)
		t += -log(maxf(_rng.randf(), 1e-4)) / maxf(r, 0.1)
		if t >= dur:
			break
		var f: float = _rng.randf_range(2500.0, 7000.0) * bright
		_bell(d, t0 + t, f, amp * _rng.randf_range(0.3, 1.0), 0.006, [1.0, 1.7], [1.0, 0.5])


## A sprinkle of high glints across a stretch (sparkles, shimmer).
static func _glints(d: PackedFloat32Array, t0: float, dur: float, count: int, amp: float,
		lo: int = 0, decay: float = 0.25) -> void:
	var penta: Array[float] = [1046.5, 1174.7, 1318.5, 1568.0, 1760.0, 2093.0, 2349.3, 2637.0, 3136.0, 3520.0, 4186.0]
	for j in count:
		var t: float = _rng.randf() * dur
		var f: float = penta[_rng.randi_range(lo, penta.size() - 1)]
		_bell(d, t0 + t, f, amp * _rng.randf_range(0.4, 1.0), decay, [1.0, 2.0, 3.0], [1.0, 0.25, 0.08])


## Soft marimba-ish note (sine + a woody 4th partial).
static func _mallet(d: PackedFloat32Array, t0: float, f: float, amp: float, decay: float = 0.35) -> void:
	_bell(d, t0, f, amp, decay, [1.0, 3.93, 9.2], [1.0, 0.22, 0.05])


# ── Space: a small stereo reverb, then into a WAV ─────────────────────────────

static func _comb(x: PackedFloat32Array, delay: int, fb: float, damp: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(x.size())
	var buf := PackedFloat32Array()
	buf.resize(delay)
	var idx: int = 0
	var lp: float = 0.0
	for i in x.size():
		var y: float = buf[idx]
		lp = y * (1.0 - damp) + lp * damp
		buf[idx] = x[i] + lp * fb
		idx = (idx + 1) % delay
		out[i] = y
	return out


static func _allpass(x: PackedFloat32Array, delay: int, g: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(x.size())
	var buf := PackedFloat32Array()
	buf.resize(delay)
	var idx: int = 0
	for i in x.size():
		var b: float = buf[idx]
		var y: float = -x[i] + b
		buf[idx] = x[i] + b * g
		idx = (idx + 1) % delay
		out[i] = y
	return out


static func _verb(x: PackedFloat32Array, side: int, size: float) -> PackedFloat32Array:
	var spread: int = 23 * side
	var acc := PackedFloat32Array()
	acc.resize(x.size())
	for dl: int in [1116, 1188, 1277, 1356]:
		var c: PackedFloat32Array = _comb(x, int(float(dl + spread) * 0.73 * size), 0.82, 0.3)
		for i in x.size():
			acc[i] += c[i] * 0.25
	acc = _allpass(acc, int(556.0 * 0.73) + spread, 0.5)
	acc = _allpass(acc, int(341.0 * 0.73) + spread, 0.5)
	return acc


## Dry mono buffer -> stereo AudioStreamWAV with `wet` reverb, peak-normalised
## to `peak`. `loop` makes it a seamless loop (the reverb is run over two
## copies and the second taken, so the tail wraps).
static func _finish(d: PackedFloat32Array, wet: float, peak: float = 0.9, loop: bool = false, size: float = 1.0) -> AudioStreamWAV:
	var src: PackedFloat32Array = d
	if loop:
		src = PackedFloat32Array()
		src.append_array(d)
		src.append_array(d)
	var l: PackedFloat32Array = _verb(src, 0, size) if wet > 0.0 else PackedFloat32Array()
	var r: PackedFloat32Array = _verb(src, 1, size) if wet > 0.0 else PackedFloat32Array()
	var start: int = d.size() if loop else 0
	var n: int = d.size()
	var mx: float = 0.0001
	var outl := PackedFloat32Array()
	var outr := PackedFloat32Array()
	outl.resize(n)
	outr.resize(n)
	for i in n:
		var s: float = src[start + i]
		var a: float = s * (1.0 - wet * 0.5) + (l[start + i] * wet if wet > 0.0 else 0.0)
		var b: float = s * (1.0 - wet * 0.5) + (r[start + i] * wet if wet > 0.0 else 0.0)
		outl[i] = a
		outr[i] = b
		mx = maxf(mx, maxf(absf(a), absf(b)))
	var g: float = peak / mx
	var bytes := PackedByteArray()
	bytes.resize(n * 4)
	for i in n:
		bytes.encode_s16(i * 4, int(clampf(outl[i] * g, -1.0, 1.0) * 32767.0))
		bytes.encode_s16(i * 4 + 2, int(clampf(outr[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = true
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = n
	return w


## Makes a loop seamless by crossfading its last `xf` seconds into its start.
static func _seam(d: PackedFloat32Array, xf: float) -> PackedFloat32Array:
	var m: int = int(xf * RATE)
	var n: int = d.size() - m
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = d[i]
	for i in m:
		var u: float = float(i) / float(m)
		out[i] = d[i] * u + d[n + i] * (1.0 - u)
	return out



# ── City life ────────────────────────────────────────────────────────────────

## A one-pole low-pass over a whole buffer (distance: far things lose their
## top end).
static func _lowpass_all(b: PackedFloat32Array, fc: float) -> void:
	var a: float = 1.0 - exp(-TAU * fc / RATE)
	var y: float = 0.0
	for i in b.size():
		y += a * (b[i] - y)
		b[i] = y


static func _mix_at(d: PackedFloat32Array, src: PackedFloat32Array, t0: float) -> void:
	var i0: int = int(t0 * RATE)
	for i in src.size():
		var k: int = i0 + i
		if k >= 0 and k < d.size():
			d[k] += src[i]


## A car horn a few streets off: two notes a third apart, buzzy, muffled.
static func _horn(d: PackedFloat32Array, t0: float, dur: float, f: float, amp: float) -> void:
	var b: PackedFloat32Array = _buf(dur + 0.3)
	_tone(b, 0.0, dur, f, f, amp, 3, 0.015, 0.04)
	_tone(b, 0.0, dur, f * 1.26, f * 1.26, amp * 0.8, 3, 0.015, 0.04)
	_lowpass_all(b, 900.0)
	_lowpass_all(b, 1400.0)
	_mix_at(d, b, t0)


## People talking a street away: lots of overlapping voice-ish syllables at
## speaking pitches, smeared and muffled so no words come through.
static func _crowd(d: PackedFloat32Array, t0: float, dur: float, amp: float) -> void:
	var b: PackedFloat32Array = _buf(dur + 0.3)
	var t: float = 0.0
	while t < dur:
		t += _rng.randf_range(0.03, 0.09)
		var f: float = _rng.randf_range(140.0, 290.0)
		var len: float = _rng.randf_range(0.08, 0.22)
		var edge: float = minf(1.0, minf(t, dur - t) / 0.8)   # fades in and out
		_tone(b, t, len, f, f * _rng.randf_range(0.9, 1.15), amp * edge * _rng.randf_range(0.4, 1.0), 1, 0.02, 0.06)
		_band(b, t, len, 700.0, 1100.0, 3.0, amp * 0.35 * edge, 0.02, 0.06)
	_lowpass_all(b, 900.0)
	_lowpass_all(b, 1300.0)
	_mix_at(d, b, t0)


## A small bird: a quick run of chirps, each a fast up or down sweep.
static func _bird(d: PackedFloat32Array, t0: float, amp: float) -> void:
	var t: float = 0.0
	var notes: int = _rng.randi_range(3, 6)
	var base: float = _rng.randf_range(2800.0, 4600.0)
	for j in notes:
		var f0: float = base * _rng.randf_range(0.85, 1.15)
		var up: bool = _rng.randf() < 0.6
		var len: float = _rng.randf_range(0.035, 0.08)
		_tone(d, t0 + t, len, f0, f0 * (1.35 if up else 0.75), amp, 0, 0.004, 0.02)
		t += len + _rng.randf_range(0.02, 0.07)


## A dog barking somewhere down the road: a short, rough, falling woof.
static func _dog(d: PackedFloat32Array, t0: float, amp: float) -> void:
	var b: PackedFloat32Array = _buf(0.4)
	_tone(b, 0.0, 0.14, 520.0, 330.0, amp, 3, 0.006, 0.08)
	_band(b, 0.0, 0.13, 1100.0, 700.0, 2.0, amp * 0.6, 0.004, 0.08)
	_lowpass_all(b, 1600.0)
	_mix_at(d, b, t0)


# ═════════════════════════════════════════════════════════════════════════════
# The sounds
# ═════════════════════════════════════════════════════════════════════════════

static func _make(name: String) -> AudioStreamWAV:
	_rng.seed = hash(name)
	if name.begins_with("step_rift_"):
		# In the rift a footstep is a note.
		var notes: Array[float] = [523.25, 587.33, 659.25, 783.99, 880.0]
		var d: PackedFloat32Array = _buf(1.0)
		_mallet(d, 0.0, notes[int(name.right(1))], 0.5, 0.22)
		_thump(d, 0.0, 160.0, 90.0, 0.07, 0.35)
		return _finish(d, 0.35, 0.6)
	if name.begins_with("step_city_"):
		# Out there it's just a foot on a pavement.
		var d2: PackedFloat32Array = _buf(0.25)
		_lownoise(d2, 0.0, 0.09, 900.0 + 150.0 * float(int(name.right(1))), 200.0, 0.6, 0.002, 0.07)
		_thump(d2, 0.0, 120.0, 70.0, 0.08, 0.5)
		return _finish(d2, 0.05, 0.5)
	if name.begins_with("blip_"):
		return _blip(name)

	match name:
		"birth_gather":
			# The rift pulling itself together, 3.9 s, locked to the picture:
			#   0 - 3.6   a drone climbing two octaves, a wordless choir swelling
			#             in, a riser of rushing air, and a heartbeat that
			#             quickens and quickens (BIRTH_BEATS — the floor pulses
			#             on the same beats), glints of light piling up;
			#   3.3 - 3.6 everything sucked in backwards...
			#   3.6 - 3.9 silence. Then the burst (birth_burst) lands.
			var d: PackedFloat32Array = _buf(BIRTH_LEN)
			var up: float = BIRTH_IMPLODE
			for det: float in [0.994, 1.0, 1.007]:
				_tone(d, 0.0, up, 55.0 * det, 220.0 * det, 0.15, 1, up - 0.3, 0.02)
			_tone(d, 0.0, up, 110.0, 440.0, 0.07, 0, up - 0.2, 0.02)
			_tone(d, 0.8, up - 0.8, 330.0, 1320.0, 0.035, 0, up - 1.0, 0.02)
			# Choir: an "aah" chord rising with the drone (voices through a
			# vowel-shaped band).
			for f: float in [220.0, 277.18, 329.63, 440.0]:
				_tone(d, 0.6, up - 0.6, f * 0.5, f, 0.05, 1, up - 0.9, 0.02)
			_band(d, 0.6, up - 0.6, 700.0, 1100.0, 2.5, 0.07, up - 0.9, 0.02, 1.5)
			# Riser: rushing air climbing.
			_band(d, 0.0, up, 200.0, 6000.0, 1.8, 0.22, up - 0.05, 0.02, 2.4)
			# Heartbeat, on the shared beats.
			for t: float in birth_beats():
				var k: float = t / up
				_thump(d, t, 80.0, 44.0, 0.22, 0.3 + 0.5 * k)
				_lownoise(d, t, 0.05, 2500.0, 600.0, 0.06 + 0.1 * k, 0.001, 0.04)
			for j in 60:
				var tt: float = up * sqrt(_rng.randf())
				_bell(d, tt, [1568.0, 2093.0, 2637.0, 3136.0, 4186.0][_rng.randi_range(0, 4)], 0.045, 0.12, [1.0, 2.0], [1.0, 0.2])
			# The suck: a reversed swell that cuts dead at the implode.
			_band(d, up - 0.35, 0.35, 8000.0, 300.0, 1.2, 0.45, 0.33, 0.005, 3.0)
			# Hard silence after the implode (the gap before the burst).
			for i in range(int(up * RATE), d.size()):
				d[i] = 0.0
			return _finish(d, 0.3, 0.85, false, 1.2)
		"birth_burst":
			# Born. A crack of light, a deep boom that you feel more than hear,
			# a choir chord blooming wide, a rush of air outward and glitter
			# cascading down through a long tail.
			var d: PackedFloat32Array = _buf(6.0)
			_lownoise(d, 0.0, 0.05, 14000.0, 6000.0, 0.9, 0.0005, 0.04)
			_thump(d, 0.0, 140.0, 26.0, 2.6, 1.0)
			_thump(d, 0.0, 60.0, 30.0, 1.2, 0.6)
			_lownoise(d, 0.0, 1.2, 9000.0, 300.0, 0.45, 0.001, 1.1)
			_band(d, 0.02, 2.2, 3500.0, 250.0, 1.0, 0.3, 0.01, 1.9)
			# The chord: A major, wide, voices and bells.
			for f: float in [110.0, 220.0, 277.18, 329.63, 440.0, 554.37, 659.25, 880.0]:
				_tone(d, 0.03, 4.2, f, f, 0.06, 1, 0.12, 3.4)
				_bell(d, 0.03, f * 2.0, 0.09, 2.4, [1.0, 2.0, 3.0], [1.0, 0.3, 0.1])
			_band(d, 0.03, 4.0, 900.0, 900.0, 2.5, 0.1, 0.15, 3.3)
			# Glitter falling: a descending cascade.
			var notes: Array[float] = [4186.0, 3520.0, 3136.0, 2637.0, 2349.3, 2093.0, 1760.0, 1568.0, 1318.5, 1174.7, 1046.5]
			for j in 30:
				var tt2: float = 0.08 + float(j) * 0.07 + _rng.randf() * 0.04
				_bell(d, tt2, notes[mini(j / 3, notes.size() - 1)], 0.11 * (1.0 - float(j) / 34.0), 0.4, [1.0, 2.0, 3.0], [1.0, 0.25, 0.08])
			return _finish(d, 0.6, 0.95, false, 1.6)
		"form_rise":
			# Made out of light, feet to head: a shimmer as the light flickers
			# in, then a rising run of glass notes and a breath of choir that
			# climb with the line, and a soft chord when it reaches his head.
			var d: PackedFloat32Array = _buf(5.2)
			_band(d, 0.0, 1.2, 1800.0, 4200.0, 3.0, 0.05, 0.6, 0.6, 0.4)
			_glints(d, 0.0, 1.2, 14, 0.07, 4, 0.3)
			_band(d, 1.3, 2.6, 300.0, 6000.0, 2.0, 0.08, 1.8, 0.3, 0.3)
			var run: Array[float] = [261.63, 329.63, 392.0, 523.25, 659.25, 783.99, 1046.5, 1318.51, 1567.98, 2093.0]
			for j in run.size():
				var tj: float = 1.35 + 2.5 * pow(float(j) / float(run.size() - 1), 1.3)
				_bell(d, tj, run[j], 0.13, 0.5, [1.0, 2.0, 3.0], [1.0, 0.3, 0.1])
			for f: float in [261.63, 392.0, 523.25]:
				_tone(d, 1.3, 2.7, f * 0.5, f, 0.03, 3, 1.4, 0.4)
			for f2: float in [523.25, 659.25, 783.99, 1046.5]:
				_tone(d, 3.9, 1.3, f2, f2, 0.045, 0, 0.02, 1.2)
				_bell(d, 3.9, f2 * 2.0, 0.06, 0.6, [1.0], [1.0])
			return _finish(d, 0.6, 0.8, false, 1.5)
		"birth_first":
			# His first moment: a soft heartbeat, twice, and a tiny music-box
			# phrase, as if the rift hums him a hello.
			var d: PackedFloat32Array = _buf(4.0)
			_thump(d, 0.0, 70.0, 45.0, 0.2, 0.35)
			_thump(d, 0.28, 70.0, 45.0, 0.18, 0.25)
			var motif: Array[float] = [1318.51, 1567.98, 1975.53, 2637.02, 1975.53]
			var when: Array[float] = [0.6, 0.85, 1.1, 1.45, 1.9]
			for j in motif.size():
				_bell(d, when[j], motif[j], 0.2, 0.6, [1.0, 2.0, 3.0, 4.2], [1.0, 0.3, 0.12, 0.05])
			return _finish(d, 0.55, 0.7, false, 1.4)
		"lights_wave":
			# The neon waking up near to far: a rising pentatonic arpeggio and a
			# sweep climbing under it, settling on a soft chord.
			var d: PackedFloat32Array = _buf(3.6)
			var notes: Array[float] = [261.63, 293.66, 329.63, 392.0, 440.0, 523.25, 587.33, 659.25,
				783.99, 880.0, 1046.5, 1174.66, 1318.51]
			for j in notes.size():
				_mallet(d, 0.02 + j * 0.165, notes[j], 0.3, 0.5)
				_bell(d, 0.02 + j * 0.165, notes[j] * 2.0, 0.06, 0.3, [1.0], [1.0])
			_band(d, 0.0, 2.3, 200.0, 5000.0, 1.5, 0.09, 2.0, 0.2, 1.6)
			for f: float in [523.25, 659.25, 783.99, 1046.5]:
				_tone(d, 2.0, 1.55, f, f, 0.05, 0, 0.3, 1.2)
			return _finish(d, 0.5, 0.75, false, 1.2)
		"rift_hum":
			# The rift itself: a chord that never stops, slowly breathing, with
			# air moving through it. Seamless 6 s loop.
			var d: PackedFloat32Array = _buf(6.0)
			var n: int = d.size()
			for i in n:
				var t: float = float(i) / RATE
				var br: float = 0.75 + 0.25 * sin(TAU * t / 3.0)
				var s: float = sin(TAU * 55.0 * t) * 0.32 + sin(TAU * 82.5 * t) * 0.2 \
					+ sin(TAU * 110.0 * t) * 0.14 * (0.6 + 0.4 * sin(TAU * t / 2.0)) \
					+ sin(TAU * 165.0 * t) * 0.07 * (0.5 + 0.5 * sin(TAU * t / 1.5)) \
					+ sin(TAU * 330.0 * t) * 0.025 * (0.5 + 0.5 * sin(TAU * t / 6.0))
				d[i] = s * br
			var air: PackedFloat32Array = _buf(6.6)
			_band(air, 0.0, 6.6, 900.0, 900.0, 0.8, 0.05, 0.01, 0.01)
			air = _seam(air, 0.6)
			for i in n:
				d[i] += air[i] * (0.7 + 0.3 * sin(TAU * float(i) / RATE / 2.0))
			return _finish(d, 0.4, 0.6, true, 1.4)
		"city_amb":
			# The normal world, heard from a street. A steady traffic rumble with
			# no swell in it (a rise and fall reads as the sea), a faint hum, and
			# life going on round it: cars passing, a far-off horn, people talking
			# a street away, birds, a dog, a bike bell. Seamless 24 s loop, and
			# every event sits inside it so the seam never cuts one.
			var L: float = 24.0
			var d: PackedFloat32Array = _buf(L + 0.8)
			_lownoise(d, 0.0, L + 0.8, 230.0, 230.0, 0.30, 0.01, 0.01)
			_band(d, 0.0, L + 0.8, 1800.0, 1800.0, 0.6, 0.010, 0.01, 0.01)
			var e: PackedFloat32Array = _seam(d, 0.8)
			var ev: PackedFloat32Array = _buf(L)
			# Cars: two far, one nearer.
			_band(ev, 1.2, 3.4, 260.0, 220.0, 1.2, 0.09, 1.7, 1.7, 1.0, 520.0)
			_lownoise(ev, 1.2, 3.4, 300.0, 300.0, 0.05, 1.7, 1.7)
			_band(ev, 9.0, 2.8, 300.0, 240.0, 1.2, 0.05, 1.4, 1.4, 1.0, 600.0)
			_band(ev, 15.5, 2.4, 380.0, 260.0, 1.0, 0.16, 1.1, 1.3, 1.0, 900.0)
			_lownoise(ev, 15.5, 2.4, 500.0, 500.0, 0.10, 1.1, 1.3)
			# Far-off horns: muffled by the streets between.
			_horn(ev, 6.3, 0.32, 420.0, 0.17)
			_horn(ev, 6.75, 0.18, 420.0, 0.14)
			_horn(ev, 19.4, 0.55, 360.0, 0.12)
			# People a street away: a murmur you can't make words out of.
			_crowd(ev, 3.0, 7.0, 0.09)
			_crowd(ev, 12.5, 6.5, 0.075)
			# Birds.
			_bird(ev, 2.2, 0.08)
			_bird(ev, 5.1, 0.07)
			_bird(ev, 11.0, 0.08)
			_bird(ev, 11.6, 0.06)
			_bird(ev, 17.8, 0.07)
			_bird(ev, 22.0, 0.07)
			# A dog somewhere, and a bike bell.
			_dog(ev, 13.7, 0.17)
			_dog(ev, 14.1, 0.14)
			_bell(ev, 20.6, 2350.0, 0.05, 0.25, [1.0, 2.4, 3.9], [1.0, 0.35, 0.15])
			_bell(ev, 20.85, 2350.0, 0.05, 0.25, [1.0, 2.4, 3.9], [1.0, 0.35, 0.15])
			for i in e.size():
				var t: float = float(i) / RATE
				e[i] += ev[i] + sin(TAU * 100.0 * t) * 0.010 + sin(TAU * 50.0 * t) * 0.018
			return _finish(e, 0.25, 0.55, true, 1.6)
		"crack_open":
			# Space tearing: a swell sucked in backwards, then the snap, glass
			# splintering and settling, a low tearing groan under it.
			var d: PackedFloat32Array = _buf(2.6)
			_band(d, 0.0, 0.55, 400.0, 4500.0, 1.8, 0.35, 0.53, 0.02, 3.0)
			_thump(d, 0.52, 140.0, 40.0, 0.9, 0.8)
			_crackle(d, 0.52, 1.3, 420.0, 15.0, 0.25)
			for j in 10:
				_bell(d, 0.52 + _rng.randf() * 0.7, _rng.randf_range(2600.0, 6200.0), 0.12, 0.35, [1.0, 2.31, 3.97], [1.0, 0.4, 0.2])
			_tone(d, 0.5, 1.8, 46.0, 38.0, 0.25, 3, 0.02, 1.4)
			_lownoise(d, 0.52, 1.6, 6000.0, 1200.0, 0.12, 0.01, 1.4)
			return _finish(d, 0.45, 0.9, false, 1.2)
		"crack_close":
			var d: PackedFloat32Array = _buf(1.6)
			_band(d, 0.0, 0.7, 4500.0, 300.0, 1.6, 0.35, 0.68, 0.02, 2.5)
			_thump(d, 0.68, 100.0, 45.0, 0.5, 0.7)
			_crackle(d, 0.68, 0.5, 200.0, 5.0, 0.18)
			return _finish(d, 0.4, 0.85)
		"crack_hum":
			# What comes through the crack: a muffled, hollow hush. Seamless.
			var d: PackedFloat32Array = _buf(6.6)
			_lownoise(d, 0.0, 6.6, 700.0, 700.0, 0.25, 0.01, 0.01)
			var e2: PackedFloat32Array = _seam(d, 0.6)
			for i in e2.size():
				var t: float = float(i) / RATE
				e2[i] += sin(TAU * 40.0 * t) * 0.06 + sin(TAU * 60.0 * t) * 0.03 * (0.5 + 0.5 * sin(TAU * t / 3.0))
			return _finish(e2, 0.5, 0.5, true, 1.5)
		"rift_flare":
			# A rift surging open in the street: an electric snarl, a huge
			# whoosh out, the bass hit, a glint ringing after.
			var d: PackedFloat32Array = _buf(2.8)
			_crackle(d, 0.0, 0.5, 900.0, 60.0, 0.28, 0.8)
			_tone(d, 0.0, 0.5, 60.0, 52.0, 0.2, 2, 0.005, 0.4)
			_band(d, 0.0, 1.4, 200.0, 600.0, 1.3, 0.45, 0.25, 1.0, 1.5, 2600.0)
			_thump(d, 0.22, 110.0, 32.0, 1.2, 0.9)
			_bell(d, 0.25, 1568.0, 0.12, 1.2, [1.0, 2.0, 2.76], [1.0, 0.3, 0.1])
			_glints(d, 0.25, 1.0, 12, 0.07, 2)
			return _finish(d, 0.4, 0.95, false, 1.2)
		"dash":
			# Way too fast: a whoosh tearing past and a trail of sparkle.
			var d: PackedFloat32Array = _buf(1.2)
			_band(d, 0.0, 0.75, 300.0, 700.0, 1.6, 0.5, 0.2, 0.5, 1.3, 3800.0)
			_glints(d, 0.08, 0.6, 9, 0.07, 4, 0.18)
			_thump(d, 0.0, 90.0, 55.0, 0.15, 0.3)
			return _finish(d, 0.3, 0.9)
		"skid":
			var d: PackedFloat32Array = _buf(0.9)
			_band(d, 0.0, 0.75, 2100.0, 1300.0, 3.5, 0.45, 0.015, 0.6)
			_lownoise(d, 0.0, 0.7, 500.0, 200.0, 0.25, 0.01, 0.6)
			_crackle(d, 0.0, 0.6, 120.0, 20.0, 0.06, 0.5)
			return _finish(d, 0.18, 0.8)
		"sparkle":
			var d: PackedFloat32Array = _buf(1.6)
			_glints(d, 0.0, 0.6, 16, 0.16, 3, 0.3)
			_band(d, 0.0, 0.8, 6000.0, 9000.0, 1.0, 0.04, 0.01, 0.7)
			return _finish(d, 0.5, 0.7)
		"flash":
			var d: PackedFloat32Array = _buf(1.6)
			_lownoise(d, 0.0, 0.5, 12000.0, 3000.0, 0.3, 0.001, 0.45)
			_bell(d, 0.0, 2093.0, 0.25, 0.9, [1.0, 1.5, 2.0], [1.0, 0.5, 0.3])
			_bell(d, 0.0, 3136.0, 0.15, 0.7, [1.0, 2.0], [1.0, 0.3])
			return _finish(d, 0.55, 0.85)
		"rumble":
			var d: PackedFloat32Array = _buf(1.8)
			_lownoise(d, 0.0, 1.7, 160.0, 80.0, 0.8, 0.05, 1.3)
			_tone(d, 0.0, 1.7, 38.0, 32.0, 0.35, 0, 0.05, 1.3)
			return _finish(d, 0.2, 0.9)
		"whoosh_cut":
			var d: PackedFloat32Array = _buf(1.1)
			_band(d, 0.0, 1.0, 2600.0, 280.0, 1.4, 0.35, 0.35, 0.6)
			return _finish(d, 0.3, 0.7)
		"hop":
			var d: PackedFloat32Array = _buf(0.45)
			_tone(d, 0.0, 0.18, 320.0, 760.0, 0.25, 0, 0.005, 0.12)
			_band(d, 0.0, 0.3, 500.0, 2500.0, 1.4, 0.2, 0.05, 0.2)
			return _finish(d, 0.2, 0.6)
		"land":
			var d: PackedFloat32Array = _buf(0.4)
			_thump(d, 0.0, 130.0, 55.0, 0.25, 0.8)
			_lownoise(d, 0.0, 0.15, 1200.0, 200.0, 0.4, 0.002, 0.12)
			return _finish(d, 0.15, 0.7)
		"bubble_pop":
			var d: PackedFloat32Array = _buf(0.3)
			_tone(d, 0.0, 0.07, 780.0, 1500.0, 0.4, 0, 0.002, 0.05)
			_bell(d, 0.0, 2400.0, 0.08, 0.04, [1.0], [1.0])
			return _finish(d, 0.25, 0.5)
		"scan_beep":
			# Anne's field reader: a small clean electronic pip.
			var d: PackedFloat32Array = _buf(0.25)
			_tone(d, 0.0, 0.06, 1760.0, 1760.0, 0.3, 1, 0.003, 0.03)
			return _finish(d, 0.15, 0.4)
		"scan_alarm":
			# The reading going off the scale: fast two-tone beeping, rising.
			var d: PackedFloat32Array = _buf(1.8)
			var t: float = 0.0
			var k: int = 0
			while t < 1.6:
				var f: float = (2100.0 if k % 2 == 0 else 1600.0) * (1.0 + t * 0.15)
				_tone(d, t, 0.05, f, f, 0.3, 1, 0.002, 0.02)
				t += lerpf(0.13, 0.06, t / 1.6)
				k += 1
			return _finish(d, 0.15, 0.6)
		"advance":
			var d: PackedFloat32Array = _buf(0.15)
			_bell(d, 0.0, 1900.0, 0.3, 0.025, [1.0, 2.0], [1.0, 0.3])
			return _finish(d, 0.1, 0.35)
	push_warning("[CutsceneSfx] no sound called '%s'" % name)
	return null


## Speech blips: one little syllable per few letters typed. Each voice has six
## syllables (different pitch and vowel colour) picked at random as text types,
## so a line comes out as a babble with that person's character.
static func _blip(name: String) -> AudioStreamWAV:
	var parts: PackedStringArray = name.split("_")
	var who: String = parts[1]
	var j: int = int(parts[2])
	var d: PackedFloat32Array = _buf(0.16)
	match who:
		"meeko":
			# High, bright and bouncy: a kid.
			var base: Array[float] = [560.0, 620.0, 690.0, 600.0, 740.0, 650.0]
			var f: float = base[j]
			_tone(d, 0.0, 0.075, f, f * 1.06, 0.3, 2, 0.003, 0.05)
			_band(d, 0.0, 0.07, 1300.0 + 180.0 * j, 1500.0 + 180.0 * j, 4.0, 0.08, 0.003, 0.05)
			_tone(d, 0.0, 0.07, f * 2.0, f * 2.1, 0.06, 0, 0.003, 0.05)
		"anne":
			# Lower and softer, rounder.
			var base2: Array[float] = [300.0, 330.0, 355.0, 320.0, 375.0, 342.0]
			var f2: float = base2[j]
			_tone(d, 0.0, 0.085, f2, f2 * 0.98, 0.32, 1, 0.006, 0.06)
			_tone(d, 0.0, 0.085, f2 * 2.0, f2 * 1.96, 0.08, 0, 0.006, 0.06)
			_band(d, 0.0, 0.08, 900.0 + 90.0 * j, 1000.0 + 90.0 * j, 3.0, 0.05, 0.006, 0.06)
		"whisper":
			_band(d, 0.0, 0.07, 2600.0 + 400.0 * j, 3400.0 + 400.0 * j, 2.0, 0.35, 0.01, 0.05)
		"think":
			# A soft "bloop": thoughts don't have voices.
			_tone(d, 0.0, 0.07, 380.0 + 40.0 * j, 520.0 + 40.0 * j, 0.35, 0, 0.008, 0.05)
		_:
			var base3: Array[float] = [420.0, 460.0, 500.0, 440.0, 520.0, 480.0]
			var f3: float = base3[j]
			_tone(d, 0.0, 0.08, f3, f3, 0.3, 1, 0.004, 0.05)
			_band(d, 0.0, 0.08, 1100.0 + 120.0 * j, 1200.0 + 120.0 * j, 3.0, 0.06, 0.004, 0.05)
	return _finish(d, 0.12, 0.5)
