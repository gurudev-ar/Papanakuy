extends SceneTree
## Rules test for AndenesGame, no framework needed. Exit code 1 on any failure.
## Run: godot --headless --path . -s res://tests/unit/andenes/andenes_rules_test.gd

const CFG := {
	"time_seconds": 37, "colors": 4,
	"hanan_points_per_potato": 10, "hurin_points_per_potato": 30,
	"ray_time_bonus": 8, "line_time_bonus": 4,
	"levels": [{"target": 100000}],
}

var _failures := 0


func _init() -> void:
	test_halves_split_six_and_six()
	test_line_on_the_ray_adds_time()
	test_line_outside_the_ray_gives_time_without_points()
	test_clock_never_exceeds_cap()
	test_move_without_line_adds_nothing()
	test_moving_ray_is_one_reachable_column()
	test_moving_ray_jumps_when_time_runs_out()
	test_moving_ray_scores_and_jumps_when_hit()
	test_huaca_paints_neighbours()
	test_huaca_travels_with_cayao()
	test_line_on_the_dark_ray_is_punished()
	test_line_on_the_bright_ray_is_not_punished()
	test_paralysis_blocks_moves_then_ends()
	test_level_lights_distinct_staggered_rays()
	test_only_the_dark_ray_punishes()
	print("andenes rules: %s" % ("OK" if _failures == 0 else "%d FAILED" % _failures))
	quit(1 if _failures > 0 else 0)


func test_halves_split_six_and_six() -> void:
	var upper: Array[int] = []
	for s in AndenesGame.SLOTS:
		if AndenesGame.is_hanan(s):
			upper.append(s)
	_check(upper == [0, 1, 2, 9, 10, 11], "halves: %s" % str(upper))


func test_line_on_the_ray_adds_time() -> void:
	var game := _rigged(5, 20.0)
	game.ray_columns.assign([5])
	game.ray_left.assign([6.0])
	var res := game.play(0, 1)
	_check(_points_of(res, 5) == 90, "hurin points")
	_check(res["seconds"] >= 8.0, "ray time: %s" % res["seconds"])


func test_line_outside_the_ray_gives_time_without_points() -> void:
	var game := _rigged(0, 20.0)
	game.ray_columns.assign([6])
	game.ray_left.assign([6.0])
	var res := game.play(0, 1)
	_check(_points_of(res, 0) == 0, "no points outside the ray")
	_check(res["seconds"] >= 4.0, "line time: %s" % res["seconds"])


func test_clock_never_exceeds_cap() -> void:
	var game := _rigged(0, 36.0)
	game.ray_columns.assign([0])
	game.ray_left.assign([6.0])
	_check(is_equal_approx(game.play(0, 1)["seconds"], 1.0), "cap")


func test_move_without_line_adds_nothing() -> void:
	var game := _rigged(5, 9.0)
	var res := game.play(0, 2)
	_check(res["steps"].is_empty() and res["seconds"] == 0.0 and game.score == 0, "no line")


func test_moving_ray_is_one_reachable_column() -> void:
	for seed_value in 50:
		var game := _ray_game(seed_value)
		_check(game.reachable_columns().has(game.ray_columns[0]), "ray %d" % seed_value)


func test_moving_ray_jumps_when_time_runs_out() -> void:
	var game := _ray_game(3)
	var first := game.ray_columns[0]
	game.tick(5.9)
	_check(game.ray_columns[0] == first, "ray stays")
	game.tick(0.2)
	_check(game.ray_columns[0] != first or game.reachable_columns().size() == 1, "ray jumps")
	_check(game.ray_left[0] == 6.0, "ray timer restarts")


func test_moving_ray_scores_and_jumps_when_hit() -> void:
	var game := _rigged(4, 20.0)
	game.ray_seconds = 6.0
	game.ray_columns.assign([4])
	game.ray_left.assign([6.0])
	game.ray_left.assign([1.0])
	_check(_points_of(game.play(0, 1), 4) == 90, "ray scores")
	_check(game.ray_left[0] == 6.0, "ray moved after the hit")


func _ray_game(seed_value: int) -> AndenesGame:
	var cfg := CFG.duplicate()
	cfg["ray_seconds"] = 6
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var game := AndenesGame.new(cfg, 1, rng)
	game.start()
	return game


func test_huaca_paints_neighbours() -> void:
	var game := _rigged(5, 30.0)
	game.huaca_slot = 5
	var step: Dictionary = game.play(0, 1)["steps"][0]
	_check(step["painted"] == [4, 6] and step["huaca_slot"] == -1, "huaca used")
	for s in [4, 6]:
		_check(step["board"][0][s] == 3 and step["board"][1][s] == 3, "painted %d" % s)


func test_huaca_travels_with_cayao() -> void:
	var game := _rigged(5, 30.0)
	game.huaca_slot = 2
	game.play(0, 3)
	_check(game.huaca_slot == 2 or game.huaca_slot == -1, "other rings leave it")
	game.huaca_slot = 2
	game.play(2, 3)
	_check(game.huaca_slot == 5 or game.huaca_slot == -1, "huaca moved: %d" % game.huaca_slot)


func test_line_on_the_dark_ray_is_punished() -> void:
	var game := _dark_ray_game(1.5)
	var res := game.play(0, 1)
	_check(res["penalty"] and _points_of(res, 5) == 0, "dark line pays nothing")
	if res["steps"].size() == 1:
		_check(res["seconds"] == 0.0, "dark line adds no time: %s" % res["seconds"])


func test_line_on_the_bright_ray_is_not_punished() -> void:
	var game := _dark_ray_game(4.0)
	var res := game.play(0, 1)
	_check(not res["penalty"] and _points_of(res, 5) == 90 and not game.is_stunned(), "bright line")


func test_paralysis_blocks_moves_then_ends() -> void:
	var game := _dark_ray_game(1.5)
	game.play(0, 1)
	_check(game.is_stunned() and game.play(0, 1).is_empty(), "moves blocked")
	game.tick(2.1)
	_check(not game.is_stunned() and not game.play(0, 1).is_empty(), "moves again")


func test_level_lights_distinct_staggered_rays() -> void:
	var cfg := CFG.duplicate()
	cfg["ray_seconds"] = 6
	cfg["ray_dark_seconds"] = 2
	cfg["levels"] = [{"target": 100, "rays": 3}]
	for seed_value in 30:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var game := AndenesGame.new(cfg, 1, rng)
		var lit: Array = game.ray_columns.filter(func(s: int) -> bool: return s >= 0)
		for s in lit:
			_check(lit.count(s) == 1 and game.reachable_columns().has(s), "ray column %d" % seed_value)
			_check(not game.is_dark_column(s), "no ray starts dark")
		_check(game.ray_left[0] > game.ray_left[1] and game.ray_left[1] > game.ray_left[2], "staggered")


func test_only_the_dark_ray_punishes() -> void:
	var game := _dark_ray_game(5.0)
	game.ray_columns.assign([5, 9])
	game.ray_left.assign([5.0, 1.0])
	var res := game.play(0, 1)
	_check(not res["penalty"] and _points_of(res, 5) == 90, "bright ray beside a dark one")


## A game whose ray sits on the column that one turn lines up.
func _dark_ray_game(ray_left: float) -> AndenesGame:
	var game := _rigged(5, 20.0)
	game.ray_seconds = 6.0
	game.ray_dark_seconds = 2.0
	game.paralysis_seconds = 2.0
	game.ray_columns.assign([5])
	game.ray_left.assign([6.0])
	game.ray_left.assign([ray_left])
	return game


## A playing game where turning ring 0 by one slot lines up column `s` only.
func _rigged(s: int, seconds: float) -> AndenesGame:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var game := AndenesGame.new(CFG, 1, rng)
	game.start()
	for r in AndenesGame.RINGS:
		for i in AndenesGame.SLOTS:
			# Each ring is one colour of its own, so nothing matches by chance.
			game.board[r][i] = r
	game.board[0][AndenesGame.wrap_slot(s - 1)] = 3
	game.board[1][s] = 3
	game.board[2][s] = 3
	game.time_left = seconds
	return game


## Points the first step gave to column `s`, or -1 when it did not clear.
func _points_of(res: Dictionary, s: int) -> int:
	var first: Dictionary = res["steps"][0]
	var i: int = first["cleared"].find(s)
	return -1 if i < 0 else first["column_points"][i]


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL " + what)
