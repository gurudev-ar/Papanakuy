class_name Sfx
extends Node
## Basic sound effects for Andenes, synthesized at startup (no audio files).
##
## - play_step(): short wooden "tock" when a ring passes one slot.
## - play_line(cascade): two-note chime when a line clears; each cascade
##   step plays it a little higher.
## Example: var sfx := Sfx.new(); add_child(sfx); sfx.play_line(0)

const MIX_RATE := 22050
## Simultaneous sounds (a fast drag can overlap several tocks).
const VOICES := 6
const STEP_SECONDS := 0.045
const STEP_HZ := 820.0
const STEP_VOLUME_DB := -8.0
const LINE_SECONDS := 0.42
## The chime's two notes (E5 then B5); the second one starts LINE_GAP later.
const LINE_HZ: Array[float] = [659.3, 987.8]
const LINE_GAP := 0.07
const LINE_VOLUME_DB := -6.0
## Pitch ratio added per cascade step (about two semitones), capped.
const CASCADE_PITCH := 1.12
const CASCADE_MAX := 5

var _step: AudioStreamWAV
var _line: AudioStreamWAV
var _players: Array[AudioStreamPlayer] = []
var _next := 0


func _ready() -> void:
	_step = _make_step()
	_line = _make_line()
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


## Plays the tock of a ring moving one slot.
func play_step() -> void:
	_play(_step, STEP_VOLUME_DB, 1.0)


## Plays the line chime; `cascade` is 0 for the first line of a move.
func play_line(cascade: int) -> void:
	_play(_line, LINE_VOLUME_DB, pow(CASCADE_PITCH, mini(cascade, CASCADE_MAX)))


func _play(stream: AudioStreamWAV, volume_db: float, pitch: float) -> void:
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


func _make_step() -> AudioStreamWAV:
	var n := int(STEP_SECONDS * MIX_RATE)
	var samples := PackedFloat32Array()
	samples.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in n:
		var t := float(i) / MIX_RATE
		var env := exp(-t * 90.0)
		var tone := sin(TAU * STEP_HZ * t) * 0.7 + sin(TAU * STEP_HZ * 2.3 * t) * 0.2
		var click := rng.randf_range(-1.0, 1.0) * exp(-t * 400.0) * 0.5
		samples[i] = (tone + click) * env
	return _to_wav(samples)


func _make_line() -> AudioStreamWAV:
	var n := int(LINE_SECONDS * MIX_RATE)
	var samples := PackedFloat32Array()
	samples.resize(n)
	for i in n:
		var t := float(i) / MIX_RATE
		var v := 0.0
		for k in LINE_HZ.size():
			var tk := t - k * LINE_GAP
			if tk < 0.0:
				continue
			var env := minf(1.0, tk * 400.0) * exp(-tk * 9.0)
			var f := LINE_HZ[k]
			v += (sin(TAU * f * tk) + sin(TAU * f * 2.0 * tk) * 0.25) * env * 0.45
		samples[i] = v
	return _to_wav(samples)


## Packs samples in -1..1 into a mono 16-bit AudioStreamWAV.
func _to_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = data
	return wav
