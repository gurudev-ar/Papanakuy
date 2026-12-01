class_name BoardView
extends Control
## Draws the circular board of Andenes and turns rings by drag, buttons or keys.
## Releasing a dragged ring plays the move at once; cleared lines animate
## (vanish, refill, cascade) while the level clock is paused.
##
## It owns the interaction state and the AndenesGame of the current level.
## main.gd starts levels and listens to state_changed / level_ended.
## Example: board.start_level(cfg, 1); board.begin(); board.level_ended.connect(_on_end)

## Emitted whenever the HUD must refresh (message, buttons, score).
signal state_changed
## Emitted once when the level is won or lost and no animation is running.
signal level_ended

const S := AndenesGame.SLOTS
const R := AndenesGame.RINGS
## Logical drawing space (the model's 720x720 canvas), scaled to fit.
const SIDE := 720.0
const C := 360.0
## House radius and terrace width.
const H := 90.0
const W := 76.0
const A := TAU / S
## Potato half sizes (tangential, radial).
const POTATO_RX := 18.0
const POTATO_RY := 26.0
## Animation timings, seconds.
const CLEAR_SECONDS := 0.28
const FILL_SECONDS := 0.22

const POTATO_COLORS: Array[Color] = [
	Color("#e0473a"), Color("#f2c12e"), Color("#8e4fbf"), Color("#3586d6"), Color("#3fae5a"),
]

## The level being played.
var game: AndenesGame
## Selected ring (0 = nearest the house).
var ring: int = 0
## Current turn of the selected ring, in slots (fractional while dragging).
var off: float = 0.0
## Player-facing hint line shown by the HUD.
var note: String = ""

var _rng := RandomNumberGenerator.new()
var _drag: Dictionary = {}
var _spin: Dictionary = {}
## Running clear/refill animation: {steps, before, i, phase, t}.
var _anim: Dictionary = {}
var _ended_reported := false
var _base := Transform2D.IDENTITY


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	_rng.randomize()


## Prepares level `level` (1-based) of `cfg`; the clock waits for begin().
func start_level(cfg: Dictionary, level: int) -> void:
	_anim = {}
	_spin = {}
	_drag = {}
	_ended_reported = false
	off = 0.0
	ring = 0
	game = AndenesGame.new(cfg, level, _rng)
	note = "Arrastrá un anillo y soltalo. 3 papas iguales en línea hacia afuera desaparecen."
	state_changed.emit()
	queue_redraw()


## Starts the level clock.
func begin() -> void:
	game.start()
	grab_focus()
	state_changed.emit()


## True when moves are not accepted (animating, spinning, or not playing).
func is_busy() -> bool:
	return not _anim.is_empty() or not _spin.is_empty() \
			or game == null or game.state != AndenesGame.State.PLAYING


## The selected ring's turn rounded to whole slots, 0..S-1.
func norm() -> int:
	return AndenesGame.wrap_slot(roundi(off))


## Turns the selected ring one slot (d = -1 left, +1 right) and plays it.
func turn_by(d: int) -> void:
	if is_busy() or not _drag.is_empty():
		return
	_spin_to(roundf(off) + d, commit)


## Selects the next ring outward (wraps to the centre ring).
func next_ring() -> void:
	if not _spin.is_empty() or not _drag.is_empty():
		return
	ring = (ring + 1) % R
	off = 0.0
	state_changed.emit()
	queue_redraw()


## Plays the current turn of the selected ring as one move.
func commit() -> void:
	if is_busy():
		return
	var k := norm()
	off = 0.0
	if k == 0:
		state_changed.emit()
		queue_redraw()
		return
	var res := game.play(ring, k)
	var steps: Array = res["steps"]
	if steps.is_empty():
		note = "Sin línea. Probá otro giro."
	else:
		var total := 0
		for st in steps:
			total += int(st["points"])
		note = "¡+%d puntos!" % total
		if steps.size() > 1:
			note += " Cascada ×%d." % steps.size()
		_anim = {"steps": steps, "before": res["board"], "i": 0, "phase": 0, "t": 0.0}
	if res["shuffled"]:
		note += " Sin jugadas posibles: el tablero se mezcló."
	state_changed.emit()
	queue_redraw()


# --- per frame -------------------------------------------------------------

func _process(delta: float) -> void:
	if game == null:
		return
	if not _anim.is_empty():
		_advance_anim(delta)
	elif game.state == AndenesGame.State.PLAYING:
		game.tick(delta)
	if not _spin.is_empty():
		_advance_spin()
	if not _ended_reported and _anim.is_empty() and _spin.is_empty() \
			and (game.state == AndenesGame.State.WON or game.state == AndenesGame.State.LOST):
		_ended_reported = true
		_drag = {}
		off = 0.0
		state_changed.emit()
		level_ended.emit()
	queue_redraw()


func _advance_anim(delta: float) -> void:
	_anim["t"] += delta
	var limit := CLEAR_SECONDS if _anim["phase"] == 0 else FILL_SECONDS
	if _anim["t"] < limit:
		return
	_anim["t"] = 0.0
	if _anim["phase"] == 0:
		_anim["phase"] = 1
		return
	var steps: Array = _anim["steps"]
	_anim["before"] = steps[_anim["i"]]["board"]
	_anim["i"] += 1
	_anim["phase"] = 0
	if _anim["i"] >= steps.size():
		_anim = {}
		state_changed.emit()


func _spin_to(to: float, done: Callable = Callable()) -> void:
	_spin = {
		"from": off, "to": to, "t0": Time.get_ticks_msec(),
		"dur": minf(450.0, 140.0 + absf(to - off) * 90.0), "done": done,
	}
	state_changed.emit()


func _advance_spin() -> void:
	var p := clampf((Time.get_ticks_msec() - _spin["t0"]) / _spin["dur"], 0.0, 1.0)
	var from: float = _spin["from"]
	var to: float = _spin["to"]
	off = from + (to - from) * (1.0 - pow(1.0 - p, 3.0))
	if p >= 1.0:
		off = to
		var done: Callable = _spin["done"]
		_spin = {}
		if done.is_valid():
			done.call()
		else:
			state_changed.emit()


# --- input -------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_pointer_down(event.position)
		else:
			_pointer_up()
		accept_event()
	elif event is InputEventMouseMotion and not _drag.is_empty():
		_pointer_move(event.position)
		accept_event()
	elif event is InputEventKey and event.pressed:
		_key(event as InputEventKey)


func _polar(pos: Vector2) -> Vector2:
	var q := _base.affine_inverse() * pos - Vector2(C, C)
	return Vector2(q.angle(), q.length())


func _pointer_down(pos: Vector2) -> void:
	if is_busy() or not _drag.is_empty():
		return
	var p := _polar(pos)
	var r := floori((p.y - H) / W)
	if r < 0 or r >= R:
		return
	ring = r
	off = 0.0
	_drag = {"last": p.x, "moved": false}
	state_changed.emit()


func _pointer_move(pos: Vector2) -> void:
	var a := _polar(pos).x
	var d: float = a - _drag["last"]
	if d > PI:
		d -= TAU
	if d < -PI:
		d += TAU
	_drag["last"] = a
	off += d / A
	if absf(off) > 0.3:
		_drag["moved"] = true


func _pointer_up() -> void:
	if _drag.is_empty():
		return
	var moved: bool = _drag["moved"]
	_drag = {}
	_spin_to(roundf(off), commit if moved else Callable())


func _key(e: InputEventKey) -> void:
	match e.keycode:
		KEY_LEFT:
			turn_by(-1)
		KEY_RIGHT:
			turn_by(1)
		KEY_UP:
			if _spin.is_empty():
				ring = mini(R - 1, ring + 1)
				state_changed.emit()
		KEY_DOWN:
			if _spin.is_empty():
				ring = maxi(0, ring - 1)
				state_changed.emit()
		_:
			return
	accept_event()


# --- drawing -----------------------------------------------------------------

func _pt(a: float, d: float) -> Vector2:
	return Vector2(C + cos(a) * d, C + sin(a) * d)


func _ang(s: float) -> float:
	return -PI / 2.0 + (s + 0.5) * A


func _disc(r: float, c: Color) -> void:
	draw_circle(Vector2(C, C), r, c)


func _text(t: String, p: Vector2, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var asc := font.get_ascent(font_size)
	var desc := font.get_descent(font_size)
	var w := 240.0
	draw_string_outline(font, Vector2(p.x - w / 2.0, p.y + (asc - desc) / 2.0), t,
			HORIZONTAL_ALIGNMENT_CENTER, w, font_size, 6, Color("#2b1608"))
	draw_string(font, Vector2(p.x - w / 2.0, p.y + (asc - desc) / 2.0), t,
			HORIZONTAL_ALIGNMENT_CENTER, w, font_size, color)


func _ellipse(center: Vector2, rx: float, ry: float, angle: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 32:
		var t := TAU * i / 32.0
		pts.append(center + Vector2(rx * cos(t), ry * sin(t)).rotated(angle))
	return pts


func _outline(pts: PackedVector2Array, color: Color, width: float) -> void:
	var closed := pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, color, width, true)


## Shape that tells colours apart without relying on hue (● ▲ ■ ★ ◆).
func _symbol(c: int, p: Vector2, k: float, color: Color) -> void:
	match c:
		0:
			draw_circle(p, 7.5 * k, color)
		1:
			draw_colored_polygon(PackedVector2Array([
				p + Vector2(0, -9) * k, p + Vector2(8.5, 7) * k, p + Vector2(-8.5, 7) * k]), color)
		2:
			draw_rect(Rect2(p - Vector2(7, 7) * k, Vector2(14, 14) * k), color)
		3:
			var star := PackedVector2Array()
			for i in 10:
				var rad := (10.0 if i % 2 == 0 else 4.2) * k
				var a := -PI / 2.0 + i * PI / 5.0
				star.append(p + Vector2(cos(a), sin(a)) * rad)
			draw_colored_polygon(star, color)
		_:
			draw_colored_polygon(PackedVector2Array([
				p + Vector2(0, -9) * k, p + Vector2(8, 0) * k, p + Vector2(0, 9) * k, p + Vector2(-8, 0) * k]), color)


func _potato(p: Vector2, a: float, c: int, k: float, lift: float) -> void:
	if k <= 0.01:
		return
	if lift > 0.02:
		draw_colored_polygon(_ellipse(p + Vector2(4, 6) * lift, POTATO_RX, POTATO_RY, a + PI / 2.0),
				Color(20 / 255.0, 10 / 255.0, 0, 0.35 * lift))
	k *= 1.0 + 0.12 * lift
	var q := p - Vector2(0, 5 * lift)
	var body := _ellipse(q, POTATO_RX * k, POTATO_RY * k, a + PI / 2.0)
	draw_colored_polygon(body, POTATO_COLORS[c])
	_outline(body, Color("#2b1608"), 2.5)
	_symbol(c, q + Vector2(0, 1), k, Color("#4a3200") if c == 1 else Color.WHITE)


func _draw() -> void:
	if game == null:
		return
	var k := minf(size.x, size.y) / SIDE
	_base = Transform2D(0, Vector2(k, k), 0, (size - Vector2(SIDE, SIDE) * k) / 2.0)
	draw_set_transform_matrix(_base)

	var animating := not _anim.is_empty()
	var turning := not animating and off != 0.0
	var settled := absf(off - roundf(off)) < 0.04
	var glow: Array[int] = []
	if turning and norm() != 0 and settled:
		glow = game.preview(ring, norm())

	# Which board and which columns are animating.
	var board: Array = game.board
	var cleared: Array = []
	var scale_cleared := 1.0
	var flash := 0.0
	if animating:
		var st: Dictionary = _anim["steps"][_anim["i"]]
		cleared = st["cleared"]
		var p: float = clampf(_anim["t"] / (CLEAR_SECONDS if _anim["phase"] == 0 else FILL_SECONDS), 0.0, 1.0)
		if _anim["phase"] == 0:
			board = _anim["before"]
			scale_cleared = 1.0 - p * p
			flash = 1.0 - p
		else:
			board = st["board"]
			scale_cleared = 1.0 - pow(1.0 - p, 3.0)

	_disc(358, Color("#4a3423"))
	for r in range(R - 1, -1, -1):
		_disc(H + (r + 1) * W, Color("#cdb893"))
		_disc(H + (r + 1) * W - 4, Color("#8c6a45") if r == ring and not animating else Color("#6f5337"))

	# Cell separators turn with their ring.
	for r in R:
		var rot := off * A if turning and r == ring else 0.0
		for s in S:
			var a := -PI / 2.0 + s * A + rot
			draw_line(_pt(a, H + r * W + 4), _pt(a, H + (r + 1) * W - 6), Color("#4a3423"), 3.0, true)

	for r in R:
		for s in S:
			var on_ring := turning and r == ring
			var a := _ang(s) + (off * A if on_ring else 0.0)
			var p := _pt(a, H + (r + 0.5) * W)
			var col := AndenesGame.wrap_slot(s + roundi(off)) if on_ring else s
			if glow.has(col):
				draw_colored_polygon(_ellipse(p, POTATO_RX + 4, POTATO_RY + 4, a + PI / 2.0), Color.WHITE)
			var grow := scale_cleared if cleared.has(s) else 1.0
			if flash > 0.0 and cleared.has(s):
				draw_colored_polygon(_ellipse(p, POTATO_RX + 6, POTATO_RY + 6, a + PI / 2.0),
						Color(1, 1, 1, flash))
			var lift := absf(sin(off * PI)) if on_ring else 0.0
			_potato(p, a, board[r][s], grow, lift)

	# The house.
	_disc(H, Color("#cdb893"))
	_disc(H - 6, Color("#d9a85b"))
	draw_rect(Rect2(C - 32, C - 6, 64, 40), Color("#9a8268"))
	draw_colored_polygon(PackedVector2Array([Vector2(C - 46, C - 4), Vector2(C, C - 46), Vector2(C + 46, C - 4)]), Color("#b8572f"))
	draw_rect(Rect2(C - 9, C + 10, 18, 24), Color("#3a2616"))

	# Points rising from each cleared column.
	if animating and _anim["phase"] == 0:
		var st: Dictionary = _anim["steps"][_anim["i"]]
		var per_col := roundi(float(st["points"]) / maxi(1, cleared.size()))
		var rise: float = _anim["t"] / CLEAR_SECONDS * 24.0
		for s in cleared:
			var label := "+%d" % per_col
			if int(st["chain"]) > 1:
				label += " ×%d" % int(st["chain"])
			_text(label, _pt(_ang(s), H + 3 * W + 14 + rise), 26, Color("#ffe27a"))
