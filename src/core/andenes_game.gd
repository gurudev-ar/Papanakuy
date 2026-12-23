class_name AndenesGame
extends RefCounted
## Pure rules for one level of "Andenes" (radial match-3 on rotating rings).
## No drawing, no input: BoardView animates what play() returns.
##
## Board: RINGS rings of SLOTS potatoes; board[0] is the ring nearest the house.
## A line is a column s whose potatoes are the same colour in every ring. Turning
## a ring is one move; lines vanish, new random potatoes fill the gaps, and any
## line those form clears too, as a cascade with a growing multiplier.
##
## Time is a cycle of at most time_limit seconds. Golden rays (columns) are
## lit, one or more per level, each with its own timer: only a line on it gives points, while every line refills the
## clock. It jumps elsewhere when hit or when its own time runs out. In its last seconds the ray is dark: making a
## line on it then pays nothing and paralyses the player for a moment. Columns in the lower half (Hurin) give more
## points than those in the upper half (Hanan).
##
## Each ring turns on its own (ring 0 Collana, 1 Payan, 2 Cayao). A huaca potato
## may appear on Cayao; clearing its column paints the Collana and Payan potatoes
## of both neighbouring columns with the colour of that line.
## Example:
##   var cfg := AndenesGame.load_config("res://assets/data/andenes_levels.json")
##   var game := AndenesGame.new(cfg, 1, rng)
##   game.start()
##   var result := game.play(0, 3)   # turn the inner ring 3 slots clockwise
##   game.tick(delta)                # every frame while playing

const SLOTS := 12
const RINGS := 3
## Safety stop for cascades and for dealing a playable board.
const MAX_CHAIN := 20
const MAX_DEAL_TRIES := 500

enum State { READY, PLAYING, WON, LOST }

## Level number, 1-based.
var level: int
var level_count: int
var colors: int
var hanan_points_per_potato: int
var hurin_points_per_potato: int
## Above 0, one lit ray moves around the board and lasts this long.
var ray_seconds: float
## The ray is dark, and punishes a line, during its last seconds.
var ray_dark_seconds: float
## Seconds without moves after a line on the dark ray.
var paralysis_seconds: float
## Seconds of paralysis left.
var stun_left: float
## Seconds a line on the ray adds to the clock.
var ray_time_bonus: float
## Seconds a line anywhere else adds.
var line_time_bonus: float
## Lit column of each ray (empty when the level has none; -1 while a ray finds
## no column that a single turn can complete).
var ray_columns: Array[int] = []
## Seconds before each ray jumps.
var ray_left: Array[float] = []
## Chance that a move with a line leaves a huaca, when there is none.
var huaca_chance: float
## Cayao slot holding the huaca, -1 when there is none.
var huaca_slot: int = -1
## Seconds on the clock at the start, and its cap.
var time_limit: float
var target: int
var score: int = 0
var moves: int = 0
var time_left: float
var state: State = State.READY
## RINGS rows of SLOTS colour indices.
var board: Array[Array] = []

var _rng: RandomNumberGenerator


## Loads the level table (res://assets/data/andenes_levels.json).
## Schema: { "time_seconds": float (starting clock and its cap),
##   "colors": int 2-5 (potato colours),
##   "hanan_points_per_potato", "hurin_points_per_potato": int (score per cleared potato),
##   "ray_seconds": optional float (how long the lit ray stays put),
##   "ray_dark_seconds": optional float (the last part of the ray's time),
##   "paralysis_seconds": optional float (penalty for a line on the dark ray),
##   "ray_time_bonus": optional float (seconds a line on the ray adds),
##   "line_time_bonus": optional float (seconds any other line adds),
##   "huaca_chance": optional float 0-1,
##   "levels": [ { "target": int (score needed to pass),
##     "rays": optional int (rays lit at once, default 1) }, ... ] } — one entry per level, in order.
static func load_config(path: String) -> Dictionary:
	var res := load(path) as JSON
	if res == null or not (res.data is Dictionary):
		push_error("AndenesGame: cannot read levels from %s" % path)
		return {}
	return res.data


## Prepares level `level_number` (1-based) from `cfg`. `rng` is injected so tests can seed it.
func _init(cfg: Dictionary, level_number: int, rng: RandomNumberGenerator) -> void:
	var levels: Array = cfg["levels"]
	level = level_number
	level_count = levels.size()
	colors = int(cfg["colors"])
	hanan_points_per_potato = int(cfg["hanan_points_per_potato"])
	hurin_points_per_potato = int(cfg["hurin_points_per_potato"])
	time_limit = float(cfg["time_seconds"])
	target = int(levels[level_number - 1]["target"])
	time_left = time_limit
	_rng = rng
	huaca_chance = float(cfg.get("huaca_chance", 0.0))
	ray_seconds = float(cfg.get("ray_seconds", 0.0))
	ray_dark_seconds = float(cfg.get("ray_dark_seconds", 0.0))
	paralysis_seconds = float(cfg.get("paralysis_seconds", 0.0))
	ray_time_bonus = float(cfg.get("ray_time_bonus", 0.0))
	line_time_bonus = float(cfg.get("line_time_bonus", 0.0))
	_deal()
	if ray_seconds > 0.0:
		var count := int(levels[level_number - 1].get("rays", 1))
		ray_columns.resize(count)
		ray_columns.fill(-1)
		ray_left.resize(count)
		for i in count:
			_move_ray(i)
			# Staggered, so they do not all go dark at once.
			ray_left[i] -= i * (ray_seconds - ray_dark_seconds) / count


## Starts the clock.
func start() -> void:
	if state == State.READY:
		state = State.PLAYING


## Advances the clock; the level is lost when time runs out below the target.
func tick(delta: float) -> void:
	if state != State.PLAYING:
		return
	time_left = maxf(0.0, time_left - delta)
	stun_left = maxf(0.0, stun_left - delta)
	for i in ray_columns.size():
		ray_left[i] -= delta
		if ray_left[i] <= 0.0:
			_move_ray(i)
	if time_left <= 0.0:
		state = State.WON if score >= target else State.LOST


## Plays one move: turn ring r by k slots. Returns {} when not allowed, otherwise
## { "board": board right after the turn,
##   "steps": [ { "cleared": columns, "chain": n, "points": p,
##                "column_points": points of each cleared column, "board": board after refill } ],
##   "seconds": time actually added to the clock,
##   "penalty": true when the move made a line on a dark ray,
##   "punished": the dark ray columns of that line,
##   "shuffled": true when no move was left and the board was re-dealt,
##   "final": the board now in play }.
func play(r: int, k: int) -> Dictionary:
	if state != State.PLAYING or stun_left > 0.0 or wrap_slot(k) == 0:
		return {}
	var bonus := 0.0
	var rays := ray_columns.duplicate()
	var dark: Array = rays.filter(func(s: int) -> bool: return is_dark_column(s))
	var punished: Array[int] = []
	var hit: Array[int] = []
	board = rotated(board, r, k)
	if huaca_slot >= 0 and r == RINGS - 1:
		huaca_slot = wrap_slot(huaca_slot + k)
	var huaca_after_turn := huaca_slot
	moves += 1
	var turned := _snapshot()
	var steps: Array[Dictionary] = []
	var chain := 1
	while chain <= MAX_CHAIN:
		var cols := find_lines(board)
		if cols.is_empty():
			break
		# Only the line the player makes is punished, never a later cascade.
		if chain == 1:
			for s in cols:
				if dark.has(s):
					punished.append(s)
		var column_points: Array[int] = []
		var points := 0
		for s in cols:
			var per_potato := hanan_points_per_potato if is_hanan(s) else hurin_points_per_potato
			var pays := rays.is_empty() or (rays.has(s) and not punished.has(s))
			column_points.append(RINGS * per_potato * chain if pays else 0)
			points += column_points[-1]
			if not rays.has(s):
				bonus += line_time_bonus
			elif not punished.has(s):
				bonus += ray_time_bonus
		score += points
		hit.append_array(cols)
		var huaca := huaca_slot >= 0 and cols.has(huaca_slot)
		var line_colour: int = board[0][huaca_slot] if huaca else 0
		_refill(cols)
		var painted: Array[int] = []
		if huaca:
			painted = _paint_neighbours(huaca_slot, line_colour)
			huaca_slot = -1
		steps.append({"cleared": cols, "chain": chain, "points": points,
				"column_points": column_points, "painted": painted,
				"huaca_slot": huaca_slot, "board": _snapshot()})
		chain += 1
	if not steps.is_empty() and huaca_slot < 0 and huaca_chance > 0.0 \
			and _rng.randf() < huaca_chance:
		huaca_slot = _pick(SLOTS)
	var before := time_left
	if not steps.is_empty():
		time_left = minf(time_left + bonus, time_limit)
	var shuffled := false
	if not has_move():
		_deal()
		huaca_slot = -1
		shuffled = true
	# A ray jumps once hit, and never stays where no turn can reach it.
	if not ray_columns.is_empty():
		var reachable := reachable_columns()
		for i in ray_columns.size():
			if shuffled or hit.has(ray_columns[i]) or not reachable.has(ray_columns[i]):
				_move_ray(i)
	if not punished.is_empty():
		stun_left = paralysis_seconds
	if score >= target:
		state = State.WON
	return {"board": turned, "steps": steps, "shuffled": shuffled, "final": _snapshot(),
			"seconds": time_left - before, "penalty": not punished.is_empty(), "punished": punished, "huaca": huaca_after_turn}


# --- board queries -----------------------------------------------------------

## True when column s holds a ray in its last seconds, when a line is punished.
func is_dark_column(s: int) -> bool:
	var i := ray_columns.find(s)
	return i >= 0 and ray_dark_seconds > 0.0 and ray_left[i] <= ray_dark_seconds


## True while the player is paralysed and cannot move.
func is_stunned() -> bool:
	return stun_left > 0.0


## True for columns in the upper half of the board (slot 0 starts at 12 o'clock
## and slots run clockwise); false for the lower half (Hurin).
static func is_hanan(s: int) -> bool:
	var w := wrap_slot(s)
	return w < SLOTS / 4 or w >= SLOTS * 3 / 4


## Slot index wrapped to 0..SLOTS-1.
static func wrap_slot(v: int) -> int:
	return posmod(v, SLOTS)


## True when column s is a single colour across every ring.
static func line_done(b: Array, s: int) -> bool:
	var c: int = b[0][wrap_slot(s)]
	for row in b:
		if row[wrap_slot(s)] != c:
			return false
	return true


## Columns that form a line on board b.
static func find_lines(b: Array) -> Array[int]:
	var cols: Array[int] = []
	for s in SLOTS:
		if line_done(b, s):
			cols.append(s)
	return cols


## Returns a copy of b with ring r turned k slots (potato at s moves to s+k).
static func rotated(b: Array, r: int, k: int) -> Array[Array]:
	var out: Array[Array] = []
	for i in b.size():
		var row: Array = b[i]
		if i == r:
			var turned: Array[int] = []
			for s in SLOTS:
				turned.append(row[wrap_slot(s - k)])
			out.append(turned)
		else:
			out.append(row.duplicate())
	return out


## Columns that turning ring r by k would complete (for the drag preview).
func preview(r: int, k: int) -> Array[int]:
	return find_lines(rotated(board, r, k))


## Columns that some single turn can complete right now.
func reachable_columns() -> Array[int]:
	var cols: Array[int] = []
	for r in RINGS:
		for k in range(1, SLOTS):
			for s in preview(r, k):
				if not cols.has(s):
					cols.append(s)
	return cols


## True when at least one turn completes a line.
func has_move() -> bool:
	for r in RINGS:
		for k in range(1, SLOTS):
			if not preview(r, k).is_empty():
				return true
	return false


## The turn that clears the most columns right now: {r, k, cols}; cols 0 when none.
func best_move() -> Dictionary:
	var best := {"r": 0, "k": 1, "cols": 0}
	for r in RINGS:
		for k in range(1, SLOTS):
			var n := preview(r, k).size()
			if n > best["cols"]:
				best = {"r": r, "k": k, "cols": n}
	return best


# --- internals -------------------------------------------------------------

## Puts ray i on a column, free of other rays, that a single turn can complete.
func _move_ray(i: int) -> void:
	var options := reachable_columns()
	for j in ray_columns.size():
		if j != i:
			options.erase(ray_columns[j])
	if options.size() > 1:
		options.erase(ray_columns[i])
	ray_left[i] = ray_seconds
	ray_columns[i] = -1 if options.is_empty() else options[_pick(options.size())]


## Paints the Collana and Payan potatoes beside column s; returns those columns.
func _paint_neighbours(s: int, colour: int) -> Array[int]:
	var cols: Array[int] = [wrap_slot(s - 1), wrap_slot(s + 1)]
	for n in cols:
		for r in RINGS - 1:
			board[r][n] = colour
	return cols


func _pick(n: int) -> int:
	return _rng.randi_range(0, n - 1)


func _snapshot() -> Array[Array]:
	var copy: Array[Array] = []
	for row in board:
		copy.append(row.duplicate())
	return copy


## Deals a board with no line already made and at least one move available.
func _deal() -> void:
	for attempt in MAX_DEAL_TRIES:
		board = []
		for r in RINGS:
			var row: Array[int] = []
			for s in SLOTS:
				row.append(_pick(colors))
			board.append(row)
		for s in find_lines(board):
			# Break a ready-made line by recolouring the outer potato.
			board[RINGS - 1][s] = (board[RINGS - 1][s] + 1 + _pick(colors - 1)) % colors
		if find_lines(board).is_empty() and has_move():
			return
	push_warning("AndenesGame: no playable board after %d tries" % MAX_DEAL_TRIES)


## Cleared columns get new random potatoes in every ring.
func _refill(cols: Array[int]) -> void:
	for s in cols:
		for row in board:
			row[s] = _pick(colors)
