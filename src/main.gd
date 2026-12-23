extends Control
## Main screen of Andenes (portrait, touch first): level, score and clock,
## the board, turn buttons, and the start / end-of-level card.

const LEVELS_PATH := "res://assets/data/andenes_levels.json"
## Rings from the house outward.
const RING_NAMES: Array[String] = ["Collana", "Payan", "Cayao"]

const COL_BG := Color("#2b1f16")
const COL_TEXT := Color("#f7edd8")
const COL_CHIP := Color("#1a120c")
const COL_BUTTON := Color("#6b4b2f")
const COL_OK := Color("#e9a926")
const COL_URGENT := Color("#ff6b4a")
## Seconds left at which the clock turns red.
const URGENT_SECONDS := 5.0
const COL_SUN := Color("#ffd24a")
## Layout for a 720x1560 base (Galaxy A17, 1080x2340 at x1.5; 1 unit ≈ 0.57 dp there).
## Touch targets of 88 units ≈ 50 dp, above Android's 48 dp minimum.
const TOUCH_HEIGHT := 88
const SIDE_MARGIN := 18
## Top/bottom margin when there is no cutout to avoid.
const EDGE := 14
const GAP := 12
## Desktop: free space kept between the window and the screen edges, in pixels.
const WINDOW_SCREEN_GAP := 8

## Filled with the values of the level file by _help_text().
const HELP_TEXT := "[b]Arrastrá un anillo[/b] y soltalo: el giro se juega al instante.\n\n" \
	+ "Si quedan [b]3 papas del mismo color en línea hacia afuera[/b] (una en cada anillo), desaparecen y suman puntos. " \
	+ "Las papas nuevas que aparecen pueden formar otra línea: es una [b]cascada[/b] y vale el doble, el triple…\n\n" \
	+ "Llegá a la meta de puntos antes de que se apague el reloj, que arranca en [b]{time} segundos[/b]. Son {levels} niveles.\n\n" \
	+ "[b]☀ Hanan[/b] (mitad de arriba): {hanan} puntos por papa y [b]+{bonus} s[/b] por línea.\n" \
	+ "[b]☾ Hurin[/b] (mitad de abajo): {hurin} puntos por papa, sin tiempo extra.\n\n" \
	+ "[b]Modo Solsticios[/b] (de prueba): solo suma la línea en el rayo dorado. El rayo salta cada {ray} s, o antes si lo acertás, y parpadea cuando está por irse. Las demás líneas se borran igual y sirven para acomodar el tablero.\n\n" \
	+ "[b]Anillos unidos:[/b] Cayao (afuera) gira solo. Payan (medio) arrastra un paso a Cayao. Collana (adentro) hace girar a los otros dos un paso al revés.\n\n" \
	+ "[b]✨ Huaca[/b] (modo normal): una papa marcada en el anillo de afuera. Si borrás su radio, tiñe de ese color las papas interiores de los dos radios vecinos: completalos girando Cayao.\n\n" \
	+ "Con botones: elegí el anillo y girá un lugar por vez."

enum Card { READY, NEXT, RETRY, RESTART }

var _cfg: Dictionary
var _level: int = 1
## True while playing the solstice test mode.
var _solstice := false
var _card_mode: Card = Card.READY

var _margin: MarginContainer
var _board: BoardView
var _chip_level: Label
var _chip_score: Label
var _chip_time: Label
var _bar: ProgressBar
## Time left in the cycle (the "solar bar").
var _sun_bar: ProgressBar
var _sun_fill: StyleBoxFlat
var _msg: Label
var _btn_left: Button
var _btn_ring: Button
var _btn_right: Button
var _help: RichTextLabel
var _card: Control
var _card_title: Label
var _card_body: Label
var _card_button: Button
## Switches mode from the start card, which covers the button under the board.
var _card_mode_button: Button
var _mode_toggle: Button


func _ready() -> void:
	theme = _make_theme()
	_cfg = AndenesGame.load_config(LEVELS_PATH)
	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", GAP)
	_margin.add_child(col)

	var title := Label.new()
	title.text = "🥔 Andenes"
	title.add_theme_font_size_override("font_size", 38)
	col.add_child(_pad(title))

	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 8)
	col.add_child(_pad(stats))
	_chip_level = _chip(stats)
	_chip_score = _chip(stats)
	_chip_score.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chip_time = _chip(stats)
	_chip_time.custom_minimum_size = Vector2(130, 0)

	_sun_bar = ProgressBar.new()
	_sun_bar.show_percentage = false
	_sun_bar.step = 0.0
	_sun_bar.custom_minimum_size = Vector2(0, 16)
	_sun_bar.add_theme_stylebox_override("background", _box(COL_CHIP, 8, 0))
	_sun_fill = _box(COL_SUN, 8, 0)
	_sun_bar.add_theme_stylebox_override("fill", _sun_fill)
	col.add_child(_pad(_sun_bar))

	_bar = ProgressBar.new()
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 16)
	_bar.add_theme_stylebox_override("background", _box(COL_CHIP, 8, 0))
	_bar.add_theme_stylebox_override("fill", _box(COL_OK, 8, 0))
	col.add_child(_pad(_bar))

	# The board spans the full width; the extra height of tall phones goes around it.
	_board = BoardView.new()
	_board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_board.custom_minimum_size = Vector2(0, 560)
	col.add_child(_board)

	var msg_panel := PanelContainer.new()
	msg_panel.add_theme_stylebox_override("panel", _box(COL_TEXT, 10, 12))
	_msg = Label.new()
	_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_msg.custom_minimum_size = Vector2(0, 72)
	_msg.add_theme_color_override("font_color", COL_BG)
	_msg.add_theme_font_size_override("font_size", 26)
	msg_panel.add_child(_msg)
	col.add_child(_pad(msg_panel))

	var row := _row(col)
	_btn_left = _button(row, "↺ Girar", 1.0, func() -> void: _board.turn_by(-1))
	_btn_ring = _button(row, "", 1.4, func() -> void: _board.next_ring())
	_btn_right = _button(row, "Girar ↻", 1.0, func() -> void: _board.turn_by(1))

	var row2 := _row(col)
	_button(row2, "Reintentar nivel", 1.0, func() -> void: _load_level(_level))
	var help_toggle := _button(row2, "Cómo se juega ▾", 1.0, Callable())
	help_toggle.toggle_mode = true
	_mode_toggle = _button(_row(col), _mode_label(), 1.0, Callable())
	_mode_toggle.toggle_mode = true
	_mode_toggle.toggled.connect(func(on: bool) -> void:
		_solstice = on
		_mode_toggle.text = _mode_label()
		_load_level(1))

	_help = RichTextLabel.new()
	_help.bbcode_enabled = true
	_help.fit_content = true
	_help.text = _help_text()
	# The text is longer than the screen, so it scrolls (wheel or finger drag).
	_help.mouse_filter = Control.MOUSE_FILTER_PASS
	var help_scroll := ScrollContainer.new()
	help_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	help_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	help_scroll.visible = false
	var help_pad := _pad(_help)
	help_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_scroll.add_child(help_pad)
	col.add_child(help_scroll)
	# The board makes room for the text, which would not fit below it.
	help_toggle.toggled.connect(func(on: bool) -> void:
		help_scroll.visible = on
		_board.visible = not on)

	_build_card()
	_fit_window_to_screen.call_deferred()
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)
	var sfx := Sfx.new()
	add_child(sfx)
	_board.ring_stepped.connect(sfx.play_step)
	_board.line_cleared.connect(sfx.play_line)
	_board.state_changed.connect(_refresh)
	_board.level_ended.connect(_on_level_ended)
	_load_level(1)


func _help_text() -> String:
	return HELP_TEXT.format({
		"time": int(_cfg["time_seconds"]), "levels": _cfg["levels"].size(),
		"hanan": int(_cfg["hanan_points_per_potato"]), "hurin": int(_cfg["hurin_points_per_potato"]),
		"bonus": int(_cfg["hanan_seconds_per_line"]),
		"ray": int(_cfg["solstice"]["ray_seconds"]),
	})


## Desktop only: shrinks the window (keeping its aspect) so that it, title bar
## included, fits the usable area of the screen it opened on, then centers it.
## The 390x845 override in project.godot does not fit a 1366x768 TV.
func _fit_window_to_screen() -> void:
	if OS.has_feature("mobile") or DisplayServer.get_name() == "headless":
		return
	if Engine.is_embedded_in_editor():
		return
	var win := get_window()
	if win.mode != Window.MODE_WINDOWED:
		return
	var usable := DisplayServer.screen_get_usable_rect(win.current_screen)
	var outer_pos := DisplayServer.window_get_position_with_decorations()
	var frame := DisplayServer.window_get_size_with_decorations() - win.size
	var room := Vector2(usable.size - frame) - Vector2(WINDOW_SCREEN_GAP, WINDOW_SCREEN_GAP) * 2.0
	var k := minf(1.0, minf(room.x / win.size.x, room.y / win.size.y))
	var target := Vector2i((Vector2(win.size) * k).floor())
	var client_offset := win.position - outer_pos
	win.size = target
	win.position = usable.position + (usable.size - target - frame) / 2 + client_offset


## Keeps the HUD clear of the camera cutout and rounded corners on phones.
## On desktop the window is the screen, so only the base margin applies.
func _apply_safe_area() -> void:
	var top := EDGE
	var bottom := EDGE
	var left := 0
	var right := 0
	if OS.has_feature("mobile"):
		var screen := DisplayServer.screen_get_size()
		var safe := DisplayServer.get_display_safe_area()
		if screen.x > 0 and safe.size.x > 0:
			var k := get_viewport_rect().size.x / float(screen.x)
			top = maxi(EDGE, ceili(safe.position.y * k) + 4)
			bottom = maxi(EDGE, ceili((screen.y - safe.end.y) * k) + 4)
			left = ceili(safe.position.x * k)
			right = ceili((screen.x - safe.end.x) * k)
	_margin.add_theme_constant_override("margin_top", top)
	_margin.add_theme_constant_override("margin_bottom", bottom)
	_margin.add_theme_constant_override("margin_left", left)
	_margin.add_theme_constant_override("margin_right", right)


func _process(_delta: float) -> void:
	var g := _board.game
	if g == null:
		return
	var secs := ceili(g.time_left)
	_chip_time.text = "⏱ %d s" % secs
	var urgent := g.state == AndenesGame.State.PLAYING and g.time_left <= URGENT_SECONDS
	_chip_time.add_theme_color_override("font_color", COL_URGENT if urgent else COL_TEXT)
	_sun_bar.max_value = g.time_limit
	_sun_bar.value = g.time_left
	_sun_fill.bg_color = COL_URGENT if urgent else COL_SUN


# --- level flow ----------------------------------------------------------------

func _load_level(level: int) -> void:
	_level = level
	_board.start_level(_mode_cfg(), level)
	var title := "Nivel %d" % level
	var body := "Meta: %d puntos. El ciclo arranca en %d segundos." % [_board.game.target, int(_board.game.time_limit)]
	if _solstice:
		title = "Solsticios %d" % level
		body += " Solo suma la línea en el rayo dorado."
	_show_card(Card.READY, title, body, "Jugar")


func _mode_label() -> String:
	return "Volver al modo normal" if _solstice else "☀ Probar modo Solsticios"


## The level file, with the solstice overrides when that mode is on.
func _mode_cfg() -> Dictionary:
	if not _solstice:
		return _cfg
	var cfg := _cfg.duplicate()
	cfg.merge(_cfg["solstice"], true)
	return cfg


func _on_level_ended() -> void:
	var g := _board.game
	if g.state == AndenesGame.State.WON:
		if g.level >= g.level_count:
			_show_card(Card.RESTART, "🎉 ¡Cosecha completa!",
					"Superaste los %d niveles. Último nivel: %d puntos." % [g.level_count, g.score], "Jugar de nuevo")
		else:
			_show_card(Card.NEXT, "¡Nivel %d superado!" % g.level,
					"Hiciste %d puntos (meta %d) en %d giros." % [g.score, g.target, g.moves], "Siguiente nivel")
	else:
		_show_card(Card.RETRY, "⏱ Se acabó el tiempo",
				"Hiciste %d de %d puntos." % [g.score, g.target], "Reintentar")


func _on_card_button() -> void:
	match _card_mode:
		Card.READY:
			_card.visible = false
			_board.begin()
		Card.NEXT:
			_load_level(_level + 1)
		Card.RETRY:
			_load_level(_level)
		Card.RESTART:
			_load_level(1)


func _show_card(mode: Card, title: String, body: String, button: String) -> void:
	_card_mode = mode
	_card_title.text = title
	_card_body.text = body
	_card_button.text = button
	_card_mode_button.text = _mode_label()
	_card_mode_button.visible = mode == Card.READY
	_card.visible = true
	_card_button.grab_focus()


func _refresh() -> void:
	var g := _board.game
	if g == null:
		return
	_chip_level.text = "Nivel %d/%d" % [g.level, g.level_count]
	_chip_score.text = "⭐ %d / %d" % [g.score, g.target]
	_bar.max_value = g.target
	_bar.value = mini(g.score, g.target)
	_msg.text = _board.note
	var busy := _board.is_busy()
	_btn_left.disabled = busy
	_btn_right.disabled = busy
	_btn_ring.text = "%s ⇅" % RING_NAMES[_board.ring]


# --- layout helpers ------------------------------------------------------------

func _build_card() -> void:
	_card = Control.new()
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_card)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(620, 0)
	panel.add_theme_stylebox_override("panel", _box(COL_CHIP, 16, 28))
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	panel.add_child(box)
	_card_title = Label.new()
	_card_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_card_title.add_theme_font_size_override("font_size", 46)
	box.add_child(_card_title)
	_card_body = Label.new()
	_card_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_card_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_card_body)
	_card_button = Button.new()
	_card_button.custom_minimum_size = Vector2(0, TOUCH_HEIGHT + 8)
	_card_button.pressed.connect(_on_card_button)
	_style_ok(_card_button)
	box.add_child(_card_button)
	_card_mode_button = Button.new()
	_card_mode_button.custom_minimum_size = Vector2(0, TOUCH_HEIGHT)
	_card_mode_button.pressed.connect(func() -> void: _mode_toggle.button_pressed = not _solstice)
	box.add_child(_card_mode_button)


func _chip(parent: Control) -> Label:
	var chip := Label.new()
	chip.add_theme_stylebox_override("normal", _box(COL_CHIP, 8, 8))
	chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(chip)
	return chip


## Wraps a control with the side margin (the board alone goes edge to edge).
func _pad(c: Control) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", SIDE_MARGIN)
	m.add_theme_constant_override("margin_right", SIDE_MARGIN)
	m.add_child(c)
	return m


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(_pad(row))
	return row


func _button(parent: Control, text: String, ratio: float, action: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, TOUCH_HEIGHT)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_stretch_ratio = ratio
	if action.is_valid():
		btn.pressed.connect(action)
	parent.add_child(btn)
	return btn


func _box(color: Color, radius: int, pad: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(pad)
	return sb


func _style_ok(btn: Button) -> void:
	var dark := Color("#241800")
	for state: String in ["normal", "hover", "pressed", "focus"]:
		btn.add_theme_stylebox_override(state, _box(COL_OK.lightened(0.1) if state == "hover" else COL_OK, 10, 14))
	for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		btn.add_theme_color_override(c, dark)


func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 28
	t.set_color("font_color", "Label", COL_TEXT)
	t.set_stylebox("normal", "Button", _box(COL_BUTTON, 10, 14))
	t.set_stylebox("hover", "Button", _box(COL_BUTTON.lightened(0.1), 10, 14))
	t.set_stylebox("pressed", "Button", _box(COL_BUTTON.darkened(0.15), 10, 14))
	t.set_stylebox("disabled", "Button", _box(Color(COL_BUTTON, 0.4), 10, 14))
	var focus := _box(Color(0, 0, 0, 0), 10, 14)
	focus.border_color = Color.WHITE
	focus.set_border_width_all(3)
	t.set_stylebox("focus", "Button", focus)
	for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		t.set_color(c, "Button", COL_TEXT)
	t.set_color("font_disabled_color", "Button", Color(COL_TEXT, 0.4))
	t.set_color("default_color", "RichTextLabel", COL_TEXT)
	return t
