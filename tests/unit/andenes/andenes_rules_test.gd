extends SceneTree
## Rules test for AndenesGame, no framework needed. Exit code 1 on any failure.
## Run: godot --headless --path . -s res://tests/unit/andenes/andenes_rules_test.gd

const CFG := {
	"time_seconds": 37, "colors": 4,
	"hanan_points_per_potato": 10, "hurin_points_per_potato": 30,
	"hanan_seconds_per_line": 4,
	"levels": [{"target": 100000}],
}

var _failures := 0


func _init() -> void:
	test_halves_split_six_and_six()
	test_hanan_line_gives_few_points_and_time()
	test_hurin_line_gives_many_points_and_no_time()
	test_clock_never_exceeds_cap()
	test_move_without_line_adds_nothing()
	test_solstice_only_marked_columns_score()
	test_moving_ray_is_one_reachable_column()
	test_moving_ray_jumps_when_time_runs_out()
	test_moving_ray_scores_and_jumps_when_hit()
	test_linked_rings_move_together()
	test_turning_collana_can_still_make_a_line()
	test_huaca_paints_neighbours()
	test_huaca_travels_with_cayao()
	print("andenes rules: %s" % ("OK" if _failures == 0 else "%d FAILED" % _failures))
	quit(1 if _failures > 0 else 0)


func test_halves_split_six_and_six() -> void:
	var upper: Array[int] = []
	for s in AndenesGame.SLOTS:
		if AndenesGame.is_hanan(s):
			upper.append(s)
	_check(upper == [0, 1, 2, 9, 10, 11], "halves: %s" % str(upper))


func test_hanan_line_gives_few_points_and_time() -> void:
	var res := _rigged(0, 20.0).play(0, 1)
	_check(_points_of(res, 0) == 30, "hanan points")
	_check(res["seconds"] >= 4.0, "hanan time: %s" % res["seconds"])


func test_hurin_line_gives_many_points_and_no_time() -> void:
	var res := _rigged(5, 20.0).play(0, 1)
	_check(_points_of(res, 5) == 90, "hurin points")
	# Random cascades may add Hanan time; a move without cascade must not.
	if res["steps"].size() == 1:
		_check(res["seconds"] == 0.0, "hurin time: %s" % res["seconds"])


func test_clock_never_exceeds_cap() -> void:
	var res := _rigged(0, 36.0).play(0, 1)
	_check(is_equal_approx(res["seconds"], 1.0), "cap: %s" % res["seconds"])


func test_move_without_line_adds_nothing() -> void:
	var game := _rigged(5, 9.0)
	var res := game.play(0, 2)
	_check(res["steps"].is_empty() and res["seconds"] == 0.0 and game.score == 0, "no line")


func test_solstice_only_marked_columns_score() -> void:
	var marked: Array = [1, 4, 7, 10]
	var game := _rigged(4, 20.0)
	game.target_columns.assign(marked)
	_check(_points_of(game.play(0, 1), 4) == 90, "marked column scores")
	game = _rigged(0, 20.0)
	game.target_columns.assign(marked)
	var res := game.play(0, 1)
	_check(_points_of(res, 0) == 0, "unmarked column clears without points")
	_check(res["seconds"] >= 4.0, "unmarked Hanan line still adds time")


func test_moving_ray_is_one_reachable_column() -> void:
	for seed_value in 50:
		var game := _ray_game(seed_value)
		_check(game.target_columns.size() == 1
				and game.reachable_columns().has(game.target_columns[0]), "ray %d" % seed_value)


func test_moving_ray_jumps_when_time_runs_out() -> void:
	var game := _ray_game(3)
	var first := game.target_columns[0]
	game.tick(5.9)
	_check(game.target_columns[0] == first, "ray stays")
	game.tick(0.2)
	_check(game.target_columns[0] != first or game.reachable_columns().size() == 1, "ray jumps")
	_check(game.ray_left == 6.0, "ray timer restarts")


func test_moving_ray_scores_and_jumps_when_hit() -> void:
	var game := _rigged(4, 20.0)
	game.ray_seconds = 6.0
	game.target_columns.assign([4])
	game.ray_left = 1.0
	_check(_points_of(game.play(0, 1), 4) == 90, "ray scores")
	_check(game.ray_left == 6.0, "ray moved after the hit")


func _ray_game(seed_value: int) -> AndenesGame:
	var cfg := CFG.duplicate()
	cfg["ray_seconds"] = 6
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var game := AndenesGame.new(cfg, 1, rng)
	game.start()
	return game


func test_linked_rings_move_together() -> void:
	var game := _rigged(5, 30.0)
	game.payan_drags_cayao = 1
	game.collana_drags_others = -1
	_check(game.ring_shifts(2, 3) == [0, 0, 3], "cayao alone")
	_check(game.ring_shifts(1, 3) == [0, 3, 1], "payan drags cayao")
	_check(game.ring_shifts(1, 11) == [0, 11, -1], "drag follows direction")
	_check(game.ring_shifts(0, 2) == [2, -1, -1], "collana drags both")


func test_turning_collana_can_still_make_a_line() -> void:
	var game := _rigged(5, 30.0)
	game.collana_drags_others = -1
	for k in [1, 11]:
		var shifts := game.ring_shifts(0, k)
		_check(posmod(shifts[0] - shifts[1], AndenesGame.SLOTS) != 0, "relative turn %d" % k)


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
	game.play(2, 3)
	_check(game.huaca_slot == 5 or game.huaca_slot == -1, "huaca moved: %d" % game.huaca_slot)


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
