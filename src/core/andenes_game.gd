class_name AndenesGame
extends RefCounted
## Pure rules for one level of "Andenes" (radial match-3 on rotating rings).
## No drawing, no input: BoardView animates what play() returns.
##
## Board: RINGS rings of SLOTS potatoes; board[0] is the ring nearest the house.
## A line is a column s whose potatoes are the same colour in every ring. Turning
## a ring is one move; lines vanish, new random potatoes fill the gaps, and any
## line those form clears too, as a cascade with a growing multiplier.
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
var points_per_potato: int
## Seconds the level lasts.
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
## Schema: { "time_seconds": float (length of every level),
##   "colors": int 2-5 (potato colours), "points_per_potato": int (score per cleared potato),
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
	points_per_potato = int(cfg["points_per_potato"])
	time_limit = float(cfg["time_seconds"])
	target = int(levels[level_number - 1]["target"])
	time_left = time_limit
	_rng = rng
	_deal()


## Starts the clock.
func start() -> void:
	if state == State.READY:
		state = State.PLAYING


## Advances the clock; the level is lost when time runs out below the target.
func tick(delta: float) -> void:
	if state != State.PLAYING:
		return
	time_left = maxf(0.0, time_left - delta)
	if time_left <= 0.0:
		state = State.WON if score >= target else State.LOST


## Plays one move: turn ring r by k slots. Returns {} when not allowed, otherwise
## { "board": board right after the turn,
##   "steps": [ { "cleared": columns, "chain": n, "points": p, "board": board after refill } ],
##   "shuffled": true when no move was left and the board was re-dealt,
##   "final": the board now in play }.
func play(r: int, k: int) -> Dictionary:
	if state != State.PLAYING or wrap_slot(k) == 0:
		return {}
	board = rotated(board, r, k)
	moves += 1
	var turned := _snapshot()
	var steps: Array[Dictionary] = []
	var chain := 1
	while chain <= MAX_CHAIN:
		var cols := find_lines(board)
		if cols.is_empty():
			break
		var points := cols.size() * RINGS * points_per_potato * chain
		score += points
		_refill(cols)
		steps.append({"cleared": cols, "chain": chain, "points": points, "board": _snapshot()})
		chain += 1
	var shuffled := false
	if not has_move():
		_deal()
		shuffled = true
	if score >= target:
		state = State.WON
	return {"board": turned, "steps": steps, "shuffled": shuffled, "final": _snapshot()}


# --- board queries -----------------------------------------------------------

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
