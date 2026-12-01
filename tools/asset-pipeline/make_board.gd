extends SceneTree
## Builds the board art from the player's drawing (assets/art/source/Tablero2.jpg).
##
## The drawing has potatoes painted on the three dirt terraces, and terraces must
## turn on their own, so it is split in two:
##   board_frame.png   the drawing with the dirt terraces (and the dark backdrop)
##                     cut out: stone walls, moss, gates and house stay. Static.
##   dirt_ring_N.png   one dirt annulus per terrace, synthesised from the colour
##                     of the drawing's dirt, with the 12 cell lines. Turns with its ring.
##
## Measured on Tablero2.jpg (926x1152): centre (464, 570); dirt terraces between
## radii 114-201, 211-294 and 307-398 px; walls between them.
##
## Run from the project root:
##   Godot.exe --headless -s tools/asset-pipeline/make_board.gd -- assets/art/source/Tablero2.jpg assets/art/board

const CENTER := Vector2(464, 570)
## Half side of the square crop around CENTER (covers the outer wall's 3D lip).
const HALF := 482
const BANDS: Array[Vector2] = [Vector2(114, 201), Vector2(211, 294), Vector2(307, 398)]
## Dirt rings extend under the walls by this much, so no gap shows while turning.
const UNDERLAP := 8.0
## Pixels this dark, connected to the crop border, are backdrop.
const BACKDROP_V := 0.2
const SLOTS := 12


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("usage: -- <board.jpg> <output dir>")
		quit(1)
		return
	var src := Image.load_from_file(args[0])
	src.convert(Image.FORMAT_RGBA8)
	DirAccess.make_dir_recursive_absolute(args[1])

	var frame := _crop(src)
	_clear_backdrop(frame)
	var dirt_colors := _dirt_colors(frame)
	_cut_bands(frame)
	frame.save_png(args[1].path_join("board_frame.png"))
	print("board_frame.png ", frame.get_size())

	for i in BANDS.size():
		var ring := _dirt_ring(i, dirt_colors[i])
		ring.save_png(args[1].path_join("dirt_ring_%d.png" % i))
		print("dirt_ring_%d.png %s base %s" % [i, ring.get_size(), dirt_colors[i].to_html(false)])
	quit()


func _crop(src: Image) -> Image:
	var out := Image.create_empty(HALF * 2, HALF * 2, false, Image.FORMAT_RGBA8)
	var origin := Vector2i(CENTER) - Vector2i(HALF, HALF)
	var region := Rect2i(origin, out.get_size()).intersection(Rect2i(Vector2i.ZERO, src.get_size()))
	out.blit_rect(src, region, region.position - origin)
	# Pad outside the source with the backdrop colour so the flood fill removes it too.
	var pad := src.get_pixel(2, 2)
	for y in out.get_height():
		for x in out.get_width():
			var p := Vector2i(x, y) + origin
			if not Rect2i(Vector2i.ZERO, src.get_size()).has_point(p):
				out.set_pixel(x, y, pad)
	return out


func _clear_backdrop(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var seen := PackedByteArray()
	seen.resize(w * h)
	var stack: Array[Vector2i] = [Vector2i(0, 0), Vector2i(w - 1, 0), Vector2i(0, h - 1), Vector2i(w - 1, h - 1)]
	while not stack.is_empty():
		var p: Vector2i = stack.pop_back()
		if p.x < 0 or p.y < 0 or p.x >= w or p.y >= h or seen[p.y * w + p.x] == 1:
			continue
		seen[p.y * w + p.x] = 1
		var c := img.get_pixelv(p)
		if c.v >= BACKDROP_V:
			continue
		img.set_pixelv(p, Color(0, 0, 0, 0))
		stack.append(p + Vector2i.RIGHT)
		stack.append(p + Vector2i.LEFT)
		stack.append(p + Vector2i.DOWN)
		stack.append(p + Vector2i.UP)


func _is_dirt(c: Color) -> bool:
	var hue := c.h * 360.0
	return hue < 45.0 and c.s > 0.3 and c.v > 0.3 and c.v < 0.75


## Median dirt colour of each terrace (potatoes, walls and moss excluded).
func _dirt_colors(img: Image) -> Array[Color]:
	var out: Array[Color] = []
	var mid := Vector2(HALF, HALF)
	for b in BANDS:
		var rs: Array[float] = []
		var gs: Array[float] = []
		var bs: Array[float] = []
		for i in 2000:
			var a := TAU * i / 2000.0
			for r in range(int(b.x) + 6, int(b.y) - 6, 3):
				var c := img.get_pixelv(Vector2i(mid + Vector2.from_angle(a) * r))
				if _is_dirt(c):
					rs.append(c.r)
					gs.append(c.g)
					bs.append(c.b)
		rs.sort()
		gs.sort()
		bs.sort()
		out.append(Color(rs[rs.size() / 2], gs[gs.size() / 2], bs[bs.size() / 2]))
	return out


## Makes the dirt terraces transparent so the turning dirt rings show through.
func _cut_bands(img: Image) -> void:
	var mid := Vector2(HALF, HALF) - Vector2(0.5, 0.5)
	for y in img.get_height():
		for x in img.get_width():
			var d := Vector2(x, y).distance_to(mid)
			for b in BANDS:
				if d >= b.x and d <= b.y:
					# 1.5 px feather at each edge keeps the wall edges soft.
					var edge := minf(d - b.x, b.y - d)
					var keep := clampf(1.0 - edge / 1.5, 0.0, 1.0)
					var c := img.get_pixel(x, y)
					img.set_pixel(x, y, Color(c, c.a * keep) if keep > 0.0 else Color(0, 0, 0, 0))
					break


## A dirt annulus for terrace i: noisy base colour, darker near the walls,
## scattered pebbles and the 12 cell lines (boundaries at -90° + k*30°).
func _dirt_ring(i: int, base: Color) -> Image:
	var b := BANDS[i]
	var r_in := b.x - UNDERLAP
	var r_out := b.y + UNDERLAP
	var size := int(ceil(r_out)) * 2 + 2
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var mid := Vector2(size, size) / 2.0
	var coarse := FastNoiseLite.new()
	coarse.seed = 11 + i
	coarse.frequency = 0.035
	var fine := FastNoiseLite.new()
	fine.seed = 97 + i
	fine.frequency = 0.25
	var line_col := base.darkened(0.38)
	for y in size:
		for x in size:
			var v := Vector2(x + 0.5, y + 0.5) - mid
			var d := v.length()
			if d < r_in or d > r_out:
				continue
			var k := 1.0 + 0.07 * coarse.get_noise_2d(x, y) + 0.05 * fine.get_noise_2d(x, y)
			# Shade toward both walls.
			var t := (d - b.x) / (b.y - b.x)
			k *= 1.0 - 0.16 * pow(absf(t * 2.0 - 1.0), 3.0)
			var c := Color(base.r * k, base.g * k, base.b * k)
			# Cell lines: distance (px) to the nearest boundary angle.
			var ang := fposmod(v.angle() + PI / 2.0, TAU / SLOTS)
			var dist := minf(ang, TAU / SLOTS - ang) * d
			if dist < 1.6:
				c = c.lerp(line_col, clampf(1.6 - dist, 0.0, 1.0) * 0.85)
			img.set_pixel(x, y, c)
	# Pebbles: small light and dark specks.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7 + i
	for n in int(40 * (b.y + b.x) / 300.0):
		var a := rng.randf() * TAU
		var r := rng.randf_range(b.x + 6, b.y - 6)
		var p := mid + Vector2.from_angle(a) * r
		var col := base.lightened(0.25) if rng.randf() < 0.5 else base.darkened(0.3)
		var rad := rng.randf_range(1.2, 2.6)
		for yy in range(int(p.y - 3), int(p.y + 4)):
			for xx in range(int(p.x - 3), int(p.x + 4)):
				var q := Vector2(xx + 0.5, yy + 0.5)
				if q.distance_to(p) <= rad:
					img.set_pixel(xx, yy, col)
	return img
