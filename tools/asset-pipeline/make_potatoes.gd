extends SceneTree
## Builds the four potato sprites from the reference drawing (assets/art/source/papa.jpg).
##
## Crops the potato, removes the white background (keeping the anti-aliased
## outline as partial alpha), then writes one recoloured PNG per piece colour.
## Recolouring shifts hue and scales saturation/value, so light, shade, shine
## and spots are kept; the dark outline is left untouched.
##
## Run from the project root:
##   Godot.exe --headless -s tools/asset-pipeline/make_potatoes.gd -- assets/art/source/papa.jpg assets/art/potatoes

## Output sprite height in pixels (about 2x the on-screen size on a phone).
const OUT_HEIGHT := 160
const MARGIN := 6
## Pixels lighter than this (min channel) and connected to the border are background.
const BG_MIN := 0.80
## Measured on papa.jpg: outline brown and the body's mid hue (degrees).
const OUTLINE := Color("#603313")
const SOURCE_HUE := 40.0
## Darker than this value is outline: never recoloured.
const OUTLINE_V := 0.45

## Index order matches the piece colours in BoardView: hue shift (deg), saturation x, value x.
const VARIANTS := [
	{"name": "red", "hue": -35.0, "sat": 1.15, "val": 0.97},
	{"name": "yellow", "hue": 5.0, "sat": 1.10, "val": 1.0},
	{"name": "purple", "hue": -125.0, "sat": 0.95, "val": 0.82},
	{"name": "blue", "hue": 170.0, "sat": 1.10, "val": 0.88},
]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("usage: -- <source.jpg> <output dir>")
		quit(1)
		return
	var src := Image.load_from_file(args[0])
	if src == null:
		quit(1)
		return
	src.convert(Image.FORMAT_RGBA8)
	var cut := _cut_out(_crop(src))
	DirAccess.make_dir_recursive_absolute(args[1])
	for v: Dictionary in VARIANTS:
		var img := _recolor(cut, v["hue"], v["sat"], v["val"])
		var w := roundi(img.get_width() * float(OUT_HEIGHT) / img.get_height())
		img.resize(w, OUT_HEIGHT, Image.INTERPOLATE_LANCZOS)
		var path: String = args[1].path_join("potato_%s.png" % v["name"])
		img.save_png(path)
		print("wrote ", path, " ", img.get_size())
	quit()


func _crop(img: Image) -> Image:
	var r := Rect2i()
	var first := true
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if minf(c.r, minf(c.g, c.b)) < BG_MIN:
				if first:
					r = Rect2i(x, y, 1, 1)
					first = false
				else:
					r = r.expand(Vector2i(x, y))
	r = r.grow(MARGIN).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	return img.get_region(r)


## Flood-fills the light background from the border and turns it transparent;
## the soft edge becomes outline colour with partial alpha.
func _cut_out(img: Image) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var bg := PackedByteArray()
	bg.resize(w * h)
	var stack: Array[Vector2i] = []
	for x in w:
		stack.append(Vector2i(x, 0))
		stack.append(Vector2i(x, h - 1))
	for y in h:
		stack.append(Vector2i(0, y))
		stack.append(Vector2i(w - 1, y))
	while not stack.is_empty():
		var p: Vector2i = stack.pop_back()
		if p.x < 0 or p.y < 0 or p.x >= w or p.y >= h or bg[p.y * w + p.x] == 1:
			continue
		var c := img.get_pixelv(p)
		if minf(c.r, minf(c.g, c.b)) < BG_MIN:
			continue
		bg[p.y * w + p.x] = 1
		stack.append(p + Vector2i.RIGHT)
		stack.append(p + Vector2i.LEFT)
		stack.append(p + Vector2i.DOWN)
		stack.append(p + Vector2i.UP)
	var out := img.duplicate() as Image
	var outline_lum := OUTLINE.get_luminance()
	for y in h:
		for x in w:
			if bg[y * w + x] == 1:
				var lum := img.get_pixel(x, y).get_luminance()
				var a := clampf((1.0 - lum) / (1.0 - outline_lum), 0.0, 1.0)
				out.set_pixel(x, y, Color(OUTLINE, a if a > 0.05 else 0.0))
	return out


func _recolor(img: Image, hue_shift: float, sat_k: float, val_k: float) -> Image:
	var out := img.duplicate() as Image
	for y in out.get_height():
		for x in out.get_width():
			var c := out.get_pixel(x, y)
			if c.a < 0.99 or c.v < OUTLINE_V:
				continue
			var hue := fposmod(c.h * 360.0 + hue_shift, 360.0) / 360.0
			out.set_pixel(x, y, Color.from_hsv(hue, clampf(c.s * sat_k, 0, 1), clampf(c.v * val_k, 0, 1), 1.0))
	return out
