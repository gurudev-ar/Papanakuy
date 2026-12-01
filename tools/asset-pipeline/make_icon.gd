extends SceneTree
## Builds the game icon from the potato sprites (assets/art/potatoes/, made by
## make_potatoes.gd): the terraces and the house are vector, the potatoes are
## the player's drawing.
##
## Writes, in the output folder:
##   andenes_icon.png             512x512, project icon (application/config/icon)
##   andenes_icon_foreground.png  432x432, Android adaptive foreground, content kept
##                                inside the central safe zone so launchers don't crop it
##   andenes_icon_background.png  432x432, Android adaptive background (solid)
##
## Run from the project root:
##   Godot.exe --headless -s tools/asset-pipeline/make_icon.gd -- assets/art/potatoes assets/icon

const SIZE := 512
const ADAPTIVE := 432
## Share of the adaptive canvas the board may use (Android's safe zone is 66%).
const SAFE_SHARE := 0.64
const BG := "#2b1f16"
## Colour index per slot, clockwise from the top; the top column shows a line of two yellows.
const OUTER := [1, 2, 0, 3, 1, 0, 2, 3]
const INNER := [1, 3, 2, 1, 0, 2, 3, 0]
const NAMES := ["red", "yellow", "purple", "blue"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("usage: -- <potatoes dir> <output dir>")
		quit(1)
		return
	var sprites: Array[Image] = []
	for n: String in NAMES:
		var img := Image.load_from_file(args[0].path_join("potato_%s.png" % n))
		img.convert(Image.FORMAT_RGBA8)
		sprites.append(img)
	DirAccess.make_dir_recursive_absolute(args[1])

	var icon := _board(sprites, true)
	icon.save_png(args[1].path_join("andenes_icon.png"))

	var fg := Image.create_empty(ADAPTIVE, ADAPTIVE, false, Image.FORMAT_RGBA8)
	var board := _board(sprites, false)
	var side := roundi(ADAPTIVE * SAFE_SHARE / (464.0 / SIZE))
	board.resize(side, side, Image.INTERPOLATE_LANCZOS)
	var at := (ADAPTIVE - side) / 2
	fg.blend_rect(board, Rect2i(Vector2i.ZERO, board.get_size()), Vector2i(at, at))
	fg.save_png(args[1].path_join("andenes_icon_foreground.png"))

	var bg := Image.create_empty(ADAPTIVE, ADAPTIVE, false, Image.FORMAT_RGBA8)
	bg.fill(Color(BG))
	bg.save_png(args[1].path_join("andenes_icon_background.png"))
	print("icon written to ", args[1])
	quit()


## The round board with potatoes; with_tile adds the rounded dark square behind it.
func _board(sprites: Array[Image], with_tile: bool) -> Image:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">'
	if with_tile:
		svg += '<rect width="512" height="512" rx="96" fill="%s"/>' % BG
	svg += '<circle cx="256" cy="256" r="232" fill="#4a3423"/>' \
		+ '<circle cx="256" cy="256" r="216" fill="#cdb893"/><circle cx="256" cy="256" r="210" fill="#6f5337"/>' \
		+ '<circle cx="256" cy="256" r="143" fill="#cdb893"/><circle cx="256" cy="256" r="137" fill="#8c6a45"/>' \
		+ '<circle cx="256" cy="256" r="72" fill="#cdb893"/><circle cx="256" cy="256" r="65" fill="#d9a85b"/>' \
		+ '<rect x="226" y="250" width="60" height="38" fill="#9a8268"/>' \
		+ '<polygon points="214,252 256,212 298,252" fill="#b8572f"/>' \
		+ '<rect x="248" y="264" width="16" height="24" fill="#3a2616"/></svg>'
	var img := Image.new()
	img.load_svg_from_string(svg)
	img.convert(Image.FORMAT_RGBA8)
	_ring(img, sprites, OUTER, 176.0, 84)
	_ring(img, sprites, INNER, 105.0, 56)
	if not with_tile:
		# Trim to the board circle (radius 232) so the adaptive layer scales the board itself.
		img = img.get_region(Rect2i(24, 24, 464, 464))
	return img


func _ring(img: Image, sprites: Array[Image], colors: Array, radius: float, height: int) -> void:
	for i in colors.size():
		var a := -PI / 2.0 + i * TAU / colors.size()
		var src: Image = sprites[colors[i]].duplicate()
		src.resize(roundi(height * src.get_width() / float(src.get_height())), height, Image.INTERPOLATE_LANCZOS)
		var center := Vector2(256, 256) + Vector2(cos(a), sin(a)) * radius
		img.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i(center - Vector2(src.get_size()) / 2.0))
