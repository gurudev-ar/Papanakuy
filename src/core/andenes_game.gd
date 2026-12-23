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
## Time is a cycle of at most time_limit seconds that lines can refill. Columns in
## the upper half (Hanan) give few points and add time; columns in the lower half
## (Hurin) give many points and no time. In the last eclipse_seconds (Eclipse)
## points are multiplied and any line brings the clock back above the eclipse.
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
## Seconds each cleared Hanan column adds to the clock.
var hanan_seconds_per_line: float
## The eclipse is on while time_left is at or below this.
var eclipse_seconds: float
var eclipse_multiplier: int
## Least time a move that clears a line adds during the eclipse.
var eclipse_min_seconds: float
## Only lines on these columns score; empty means every column does.
var target_columns: Array[int] = []
## Above 0, a single target ray moves around the board and lasts this long.
var ray_seconds: float
## The ray warns (blinks) during its last seconds.
var ray_warning_seconds: float
## Seconds before the moving ray jumps.
var ray_left: float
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
##   "hanan_seconds_per_line": float (time added per cleared Hanan column),
##   "eclipse_seconds": float (the eclipse covers the last N seconds),
##   "eclipse_multiplier": int (score multiplier for moves made in eclipse),
##   "eclipse_min_seconds": float (least time such a move adds),
##   "target_columns": optional Array of int 0-11 (only lines there score),
##   "ray_seconds": optional float (one moving target ray that lasts this long),
##   "ray_warning_seconds": optional float (how long it warns before jumping),
##   "solstice": optional overrides of "levels" and the ray keys for that mode,
##   "levels": [ { "target": int (score needed to pass) }, ... ] } — one entry per level, in order.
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
	hanan_seconds_per_line = float(cfg["hanan_seconds_per_line"])
	eclipse_seconds = float(cfg["eclipse_seconds"])
	eclipse_multiplier = int(cfg["eclipse_multiplier"])
	eclipse_min_seconds = float(cfg["eclipse_min_seconds"])
	for s in cfg.get("target_columns", []):
		target_columns.append(int(s))
	time_limit = float(cfg["time_seconds"])
	target = int(levels[level_number - 1]["target"])
	time_left = time_limit
	_rng = rng
	ray_seconds = float(cfg.get("ray_seconds", 0.0))
	ray_warning_seconds = float(cfg.get("ray_warning_seconds", 0.0))
	_deal()
	if ray_seconds > 0.0:
		_move_ray()


## Starts the clock.
func start() -> void:
	if state == State.READY:
		state = State.PLAYING


## Advances the clock; the level is lost when time runs out below the target.
func tick(delta: float) -> void:
	if state != State.PLAYING:
		return
	time_left = maxf(0.0, time_left - delta)
	if ray_seconds > 0.0:
		ray_left -= delta
		if ray_left <= 0.0:
			_move_ray()
	if time_left <= 0.0:
		state = State.WON if score >= target else State.LOST


## Plays one move: turn ring r by k slots. Returns {} when not allowed, otherwise
## { "board": board right after the turn,
##   "steps": [ { "cleared": columns, "chain": n, "points": p,
##                "column_points": points of each cleared column, "board": board after refill } ],
##   "eclipse": true when the move was made during the eclipse,
##   "seconds": time actually added to the clock,
##   "shuffled": true when no move was left and the board was re-dealt,
##   "final": the board now in play }.
func play(r: int, k: int) -> Dictionary:
	if state != State.PLAYING or wrap_slot(k) == 0:
		return {}
	var eclipse := is_eclipse()
	var mult := eclipse_multiplier if eclipse else 1
	var bonus := 0.0
	var ray := target_columns[0] if ray_seconds > 0.0 else -1
	var ray_hit := false
	board = rotated(board, r, k)
	moves += 1
	var turned := _snapshot()
	var steps: Array[Dictionary] = []
	var chain := 1
	while chain <= MAX_CHAIN:
		var cols := find_lines(board)
		if cols.is_empty():
			break
		var column_points: Array[int] = []
		var points := 0
		for s in cols:
			var per_potato := hanan_points_per_potato if is_hanan(s) else hurin_points_per_potato
			column_points.append(RINGS * per_potato * chain * mult if scores(s) else 0)
			points += column_points[-1]
			if is_hanan(s):
				bonus += hanan_seconds_per_line
		score += points
		ray_hit = ray_hit or cols.has(ray)
		_refill(cols)
		steps.append({"cleared": cols, "chain": chain, "points": points,
				"column_points": column_points, "board": _snapshot()})
		chain += 1
	var before := time_left
	if not steps.is_empty():
		_add_time(bonus, eclipse)
	var shuffled := false
	if not has_move():
		_deal()
		shuffled = true
	# The ray jumps once hit, and never stays where no turn can reach it.
	if ray_seconds > 0.0 and (ray_hit or shuffled or not reachable_columns().has(ray)):
		_move_ray()
	if score >= target:
		state = State.WON
	return {"board": turned, "steps": steps, "shuffled": shuffled, "final": _snapshot(),
			"eclipse": eclipse, "seconds": time_left - before}


# --- board queries -----------------------------------------------------------

## True when a line on column s gives points.
func scores(s: int) -> bool:
	return target_columns.is_empty() or target_columns.has(wrap_slot(s))


## True while the level is running on its last eclipse_seconds.
func is_eclipse() -> bool:
	return state == State.PLAYING and time_left <= eclipse_seconds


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

## Puts the ray on another column that a single turn can complete.
func _move_ray() -> void:
	var options := reachable_columns()
	if options.size() > 1 and not target_columns.is_empty():
		options.erase(target_columns[0])
	ray_left = ray_seconds
	if not options.is_empty():
		target_columns.assign([options[_pick(options.size())]])


## Refills the clock after a line. In eclipse the bonus is at least
## eclipse_min_seconds and always enough to bring the light back.
func _add_time(bonus: float, eclipse: bool) -> void:
	var t := time_left + bonus
	if eclipse:
		t = maxf(time_left + maxf(bonus, eclipse_min_seconds), eclipse_seconds + 1.0)
	time_left = minf(t, time_limit)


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
