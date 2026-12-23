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
## Emitted each time the moving ring passes one slot (drag, buttons or keys).
signal ring_stepped
## Emitted when a line clears; `cascade` is 0 for the first line of a move.
signal line_cleared(cascade: int)

const S := AndenesGame.SLOTS
const R := AndenesGame.RINGS
## Logical drawing space (the model's 720x720 canvas), scaled to fit.
const SIDE := 720.0
const C := 360.0
const A := TAU / S
## Board art (tools/asset-pipeline/make_board.gd from assets/art/source/Tablero2.jpg).
## The art is measured in source pixels; ART_SCALE maps it to the 720 logical space.
const FRAME_TEXTURE: Texture2D = preload("res://assets/art/board/board_frame.png")
const DIRT_TEXTURES: Array[Texture2D] = [
	preload("res://assets/art/board/dirt_ring_0.png"),
	preload("res://assets/art/board/dirt_ring_1.png"),
	preload("res://assets/art/board/dirt_ring_2.png"),
]
## Half side of board_frame.png in source px, and its half side on screen (logical).
const FRAME_SRC_HALF := 482.0
const FRAME_HALF := 356.0
const ART_SCALE := FRAME_HALF / FRAME_SRC_HALF
## Inner/outer radius of each dirt terrace in source px (same values as make_board.gd).
const BANDS_SRC: Array[Vector2] = [Vector2(114, 201), Vector2(211, 294), Vector2(307, 398)]
## The selected terrace is drawn a little lighter.
const SELECTED_TINT := Color(1.18, 1.14, 1.08)
## On-board potato height; width follows the sprite's aspect.
const POTATO_HEIGHT := 52.0
const COL_HANAN := Color("#ffd24a")
const COL_HURIN := Color("#a9c4ff")
## Radius of the Sun / Moon arcs around the board (logical).
const HALF_ARC_RADIUS := 353.0
## The lit ray fades from bright to dim, then turns dark with a red rim.
const COL_RAY := Color(1.0, 0.8, 0.15, 0.62)
const COL_RAY_LATE := Color(0.75, 0.42, 0.05, 0.5)
const COL_RAY_DARK := Color(0.06, 0.01, 0.02, 0.78)
const COL_DANGER := Color("#ff4a3d")
## Animation timings, seconds.
const CLEAR_SECONDS := 0.28
const FILL_SECONDS := 0.22

## One sprite per piece colour, built from assets/art/source/papa.jpg by tools/asset-pipeline/make_potatoes.gd.
const POTATO_TEXTURES: Array[Texture2D] = [
	preload("res://assets/art/potatoes/potato_red.png"),
	preload("res://assets/art/potatoes/potato_yellow.png"),
	preload("res://assets/art/potatoes/potato_purple.png"),
	preload("res://assets/art/potatoes/potato_blue.png"),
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
var _was_stunned := false
var _base := Transform2D.IDENTITY
## Total turn of each terrace's dirt, in slots, so its texture never jumps back.
var _ring_turn: Array[float] = [0.0, 0.0, 0.0]
## Slot the moving ring was last on, to emit ring_stepped once per slot.
var _last_step := 0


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
	_was_stunned = false
	off = 0.0
	ring = 0
	_ring_turn = [0.0, 0.0, 0.0]
	game = AndenesGame.new(cfg, level, _rng)
	note = "Arrastrá un anillo y soltalo. 3 papas iguales en línea hacia afuera desaparecen."
	if not game.ray_columns.is_empty():
		note = "Solo puntúan las líneas en los rayos dorados. Cualquier línea recarga el reloj."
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
			or (game != null and game.is_stunned()) \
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
	_ring_turn[ring] = fposmod(_ring_turn[ring] + roundf(off), S)
	off = 0.0
	if k == 0:
		state_changed.emit()
		queue_redraw()
		return
	var rays := game.ray_columns.duplicate()
	var dark: Array = rays.filter(func(s: int) -> bool: return game.is_dark_column(s))
	var res := game.play(ring, k)
	var steps: Array = res["steps"]
	if steps.is_empty():
		note = "Sin línea. Probá otro giro."
	else:
		var total := 0
		for st in steps:
			total += int(st["points"])
		note = "¡+%d puntos!" % total if total > 0 else "Línea fuera de los rayos: sin puntos."
		if steps.any(func(st: Dictionary) -> bool: return not st["painted"].is_empty()):
			note += " ✨ ¡Huaca!"
		if steps.size() > 1:
			note += " Cascada ×%d." % steps.size()
		if res["seconds"] >= 0.5:
			note += " +%d s." % roundi(res["seconds"])
		_anim = {"steps": steps, "before": res["board"], "huaca": res["huaca"], "rays": rays, "dark": dark,
				"i": 0, "phase": 0, "t": 0.0}
		line_cleared.emit(0)
	if res["penalty"]:
		note = "⛔ ¡Rayo apagado! Trabado %d s." % roundi(game.paralysis_seconds)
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
	if _was_stunned != game.is_stunned():
		# Buttons follow the paralysis on and off.
		_was_stunned = game.is_stunned()
		state_changed.emit()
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
	_anim["huaca"] = steps[_anim["i"]]["huaca_slot"]
	_anim["i"] += 1
	_anim["phase"] = 0
	if _anim["i"] >= steps.size():
		_anim = {}
		state_changed.emit()
	else:
		line_cleared.emit(_anim["i"])


func _spin_to(to: float, done: Callable = Callable()) -> void:
	_spin = {
		"from": off, "to": to, "t0": Time.get_ticks_msec(),
		"dur": minf(450.0, 140.0 + absf(to - off) * 90.0), "done": done,
	}
	_last_step = roundi(off)
	state_changed.emit()


func _advance_spin() -> void:
	var p := clampf((Time.get_ticks_msec() - _spin["t0"]) / _spin["dur"], 0.0, 1.0)
	var from: float = _spin["from"]
	var to: float = _spin["to"]
	off = from + (to - from) * (1.0 - pow(1.0 - p, 3.0))
	if p >= 1.0:
		off = to
	_check_step()
	if p >= 1.0:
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
	var r := _ring_at(p.y)
	if r < 0:
		return
	ring = r
	off = 0.0
	_last_step = 0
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
	_check_step()


## Emits ring_stepped when the moving ring reaches a new slot. _last_step is
## synced at the start of each drag and spin, so resets of `off` never click.
func _check_step() -> void:
	var s := roundi(off)
	if s != _last_step:
		_last_step = s
		ring_stepped.emit()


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


## Inner and outer radius (logical) of terrace r.
func _band(r: int) -> Vector2:
	return BANDS_SRC[r] * ART_SCALE


## Radius (logical) where the potatoes of terrace r sit.
func _ring_mid(r: int) -> float:
	var b := _band(r)
	return (b.x + b.y) / 2.0


## Terrace under logical radius d (walls go to the nearest terrace), or -1.
func _ring_at(d: float) -> int:
	if d < _band(0).x or d > _band(R - 1).y + 12.0:
		return -1
	for r in range(R - 1):
		if d < (_band(r).y + _band(r + 1).x) / 2.0:
			return r
	return R - 1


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



## On-board size of a potato sprite at scale k.
func _potato_size(c: int, k: float) -> Vector2:
	var tex := POTATO_TEXTURES[c]
	return Vector2(POTATO_HEIGHT * tex.get_width() / tex.get_height(), POTATO_HEIGHT) * k


## Every piece is the same potato drawing; only its colour changes. Sprites stay
## upright so the drawing's light (top-left) is the same all around the board.
func _potato(p: Vector2, c: int, k: float, lift: float) -> void:
	if k <= 0.01:
		return
	var tex := POTATO_TEXTURES[c]
	if lift > 0.02:
		var shadow := _potato_size(c, 1.0)
		draw_texture_rect(tex, Rect2(p + Vector2(4, 6) * lift - shadow / 2.0, shadow), false,
				Color(0.08, 0.04, 0, 0.35 * lift))
	var sz := _potato_size(c, k * (1.0 + 0.12 * lift))
	var q := p - Vector2(0, 5 * lift)
	draw_texture_rect(tex, Rect2(q - sz / 2.0, sz), false)


## The lit rays. While a move animates they stay where they were when it was made.
func _draw_rays() -> void:
	if not _anim.is_empty():
		for s: int in _anim["rays"]:
			_draw_ray(s, _anim["dark"].has(s), 1.0)
		return
	var bright := maxf(0.01, game.ray_seconds - game.ray_dark_seconds)
	for i in game.ray_columns.size():
		var s := game.ray_columns[i]
		_draw_ray(s, game.is_dark_column(s),
				clampf((game.ray_left[i] - game.ray_dark_seconds) / bright, 0.0, 1.0))


## One ray on column s: `brightness` falls from 1 to 0 before it turns dark.
func _draw_ray(s: int, dark: bool, brightness: float) -> void:
	if s < 0:
		return
	var color := COL_RAY_DARK if dark else COL_RAY_LATE.lerp(COL_RAY, brightness)
	var from := -PI / 2.0 + s * A
	var pts := PackedVector2Array()
	for i in 9:
		pts.append(_pt(from + A * i / 8.0, _band(R - 1).y))
	for i in 9:
		pts.append(_pt(from + A * (8 - i) / 8.0, _band(0).x))
	draw_colored_polygon(pts, color)
	if dark:
		pts.append(pts[0])
		draw_polyline(pts, COL_DANGER, 5.0, true)
	draw_circle(_pt(_ang(s), HALF_ARC_RADIUS), 12.0, COL_DANGER if dark else COL_HANAN)


## Countdown over the house while the player is paralysed.
func _draw_stun() -> void:
	if not game.is_stunned() or not _anim.is_empty():
		return
	draw_circle(Vector2(C, C), _band(0).x - 6.0, Color(COL_DANGER, 0.85))
	_text("⛔ %d" % ceili(game.stun_left), Vector2(C, C), 44, Color.WHITE)




## Sun arc over the upper half, Moon arc under the lower one, with their rewards.
func _draw_halves() -> void:
	draw_arc(Vector2(C, C), HALF_ARC_RADIUS, PI + 0.03, TAU - 0.03, 64, COL_HANAN, 6.0, true)
	draw_arc(Vector2(C, C), HALF_ARC_RADIUS, 0.03, PI - 0.03, 64, COL_HURIN, 6.0, true)
	_text("☀ Hanan", Vector2(78, 24), 30, COL_HANAN)
	_text("☾ Hurin", Vector2(78, SIDE - 24), 30, COL_HURIN)
	_text("×%d pts" % roundi(float(game.hurin_points_per_potato) / game.hanan_points_per_potato),
			Vector2(78, SIDE - 58), 26, COL_HURIN)


## Gold rim and stepped cross (chakana) marking the huaca potato.
func _huaca_mark(p: Vector2) -> void:
	draw_arc(p, 27.0, 0.0, TAU, 32, Color("#ffd24a"), 4.0, true)
	for half: Vector2 in [Vector2(11, 4), Vector2(4, 11), Vector2(7, 7)]:
		draw_rect(Rect2(p - half, half * 2.0), Color("#fff3b0"))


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

	var huaca := game.huaca_slot
	var painted: Array = []
	if animating:
		var current: Dictionary = _anim["steps"][_anim["i"]]
		huaca = _anim["huaca"] if _anim["phase"] == 0 else current["huaca_slot"]
		if _anim["phase"] == 1:
			painted = current["painted"]

	# Dirt terraces turn with their ring (with the cell lines); walls and house stay.
	for r in R:
		var turn := _ring_turn[r] + (off if turning and r == ring else 0.0)
		var tex := DIRT_TEXTURES[r]
		var half := Vector2(tex.get_size()) * ART_SCALE / 2.0
		draw_set_transform_matrix(_base * Transform2D(turn * A, Vector2(C, C)))
		draw_texture_rect(tex, Rect2(-half, half * 2.0), false,
				SELECTED_TINT if r == ring and not animating else Color.WHITE)
	draw_set_transform_matrix(_base)
	draw_texture_rect(FRAME_TEXTURE, Rect2(Vector2(C, C) - Vector2(FRAME_HALF, FRAME_HALF),
			Vector2(FRAME_HALF, FRAME_HALF) * 2.0), false)
	_draw_halves()
	_draw_rays()

	for r in R:
		for s in S:
			var on_ring := turning and r == ring
			var a := _ang(s) + (off * A if on_ring else 0.0)
			var p := _pt(a, _ring_mid(r))
			var col := AndenesGame.wrap_slot(s + roundi(off)) if on_ring else s
			var c: int = board[r][s]
			var half := _potato_size(c, 1.0) / 2.0
			if glow.has(col):
				var warn := game.is_dark_column(col)
				draw_colored_polygon(_ellipse(p, half.x + 5, half.y + 5, 0.0), COL_DANGER if warn else Color.WHITE)
			var grow := scale_cleared if cleared.has(s) else 1.0
			if flash > 0.0 and cleared.has(s):
				draw_colored_polygon(_ellipse(p, half.x + 7, half.y + 7, 0.0), Color(1, 1, 1, flash))
			var lift := absf(sin(off * PI)) if on_ring else 0.0
			if r < R - 1 and painted.has(s):
				draw_colored_polygon(_ellipse(p, half.x + 7, half.y + 7, 0.0), Color("#ffd24a"))
			_potato(p, c, grow, lift)
			if r == R - 1 and s == huaca:
				_huaca_mark(p)

	_draw_stun()

	# Points rising from each cleared column.
	if animating and _anim["phase"] == 0:
		var st: Dictionary = _anim["steps"][_anim["i"]]
		var rise: float = _anim["t"] / CLEAR_SECONDS * 24.0
		for i in cleared.size():
			var s: int = cleared[i]
			if st["column_points"][i] == 0:
				continue
			if st["column_points"][i] == 0:
				continue
			var label := "+%d" % st["column_points"][i]
			if int(st["chain"]) > 1:
				label += " ×%d" % int(st["chain"])
			_text(label, _pt(_ang(s), _band(R - 1).y + 14 + rise), 26, Color("#ffe27a"))
