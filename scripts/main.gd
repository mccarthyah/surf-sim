extends Node2D
## Surf Sim — Milestone 1: cartoon beach + wave generator ("Wave Lab").
##
## Rendering is all immediate-mode _draw() in a 1280x720 side-profile
## diorama: sky/sun/clouds, distant headland, layered ocean, one hero wave
## driven by WaveSim, whitewash + beach wash-up, and a dressed beach
## (palms, umbrella, towel, shells). WaveSim/WaveParams hold the model so a
## later milestone can put a surfer on the same wave without a rewrite.

const WORLD_W := 1280.0
const WORLD_H := 720.0
const UI_PANEL_SCRIPT := "res://scripts/ui_panel.gd"

var params: WaveParams
var sim: WaveSim
var panel: CanvasLayer
var font: Font

var _raw_time: float = 0.0
var _status_timer: float = 0.0
var _self_test_done: bool = false

var _particles: Array = []
var _particle_counter: int = 0
var _spray_acc: float = 0.0
var _mist_acc: float = 0.0

var _clouds: Array = []
var _birds: Array = []
var _grains: Array = []
var _shells: Array = []
var _starfishes: Array = []

var _palette_stops: Array = []


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func _ready() -> void:
	params = WaveParams.new()
	_build_palettes()

	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if args.has("--wave-self-test"):
		_self_test_done = true
		var code := _run_self_test()
		get_tree().quit(code)
		return

	sim = WaveSim.new()
	sim.setup(params)
	font = ThemeDB.fallback_font
	_reseed_decor()

	panel = CanvasLayer.new()
	panel.set_script(load(UI_PANEL_SCRIPT))
	add_child(panel)
	panel.connect("seed_changed", _reseed_decor)
	panel.call("setup", params)
	_build_title_badge()


func _build_title_badge() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var badge := PanelContainer.new()
	badge.anchor_left = 0.0
	badge.anchor_top = 0.0
	badge.offset_left = 12.0
	badge.offset_top = 12.0
	badge.offset_right = 308.0
	badge.offset_bottom = 66.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.3, 0.4, 0.82)
	style.border_color = Color(1, 1, 1, 0.35)
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	badge.add_theme_stylebox_override("panel", style)
	layer.add_child(badge)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	badge.add_child(vb)
	var title := Label.new()
	title.text = "SURF SIM"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color.WHITE)
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "Wave Lab · press H to hide the panel"
	sub.add_theme_font_size_override("font_size", 11)
	sub.add_theme_color_override("font_color", Color(0.78, 0.92, 0.97))
	vb.add_child(sub)


func _reseed_decor() -> void:
	if params == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = params.wave_seed + 12345
	_clouds.clear()
	for i in 6:
		_clouds.append({
			"x": rng.randf_range(-120.0, 1380.0), "y": rng.randf_range(38.0, 165.0),
			"s": rng.randf_range(0.7, 1.5), "speed": rng.randf_range(4.0, 12.0),
			"phase": rng.randf_range(0.0, TAU), "seed": float(i * 7 + 3),
		})
	_birds.clear()
	for i in 4:
		_birds.append({
			"x": rng.randf_range(-40.0, 1300.0), "y": rng.randf_range(85.0, 205.0),
			"speed": rng.randf_range(13.0, 30.0), "phase": rng.randf_range(0.0, TAU),
		})
	_grains.clear()
	for i in 120:
		_grains.append({
			"u": rng.randf(), "down": rng.randf_range(7.0, 100.0),
			"r": rng.randf_range(1.2, 3.0), "shade": rng.randf(),
		})
	_shells.clear()
	for i in 7:
		_shells.append({"u": rng.randf_range(0.08, 0.94), "kind": i % 3, "rot": rng.randf_range(0.0, TAU)})
	_starfishes.clear()
	for i in 2:
		_starfishes.append({"u": 0.3 + float(i) * 0.42, "rot": rng.randf_range(0.0, TAU)})


# ---------------------------------------------------------------------------
# Frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _self_test_done or sim == null:
		return
	_raw_time += delta
	var sdt := 0.0 if params.paused else delta
	sim.update(sdt)
	if not params.paused:
		_update_particles(delta * params.sim_speed)
	_status_timer += delta
	if _status_timer > 0.12:
		_status_timer = 0.0
		if panel != null:
			panel.call("set_status", _status_text())
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			match k.keycode:
				KEY_SPACE:
					params.paused = not params.paused
					panel.call("refresh_from_params")
				KEY_G:
					params.show_guides = not params.show_guides
					panel.call("refresh_from_params")
				KEY_H:
					var vis: bool = panel.call("is_panel_visible")
					panel.call("set_panel_visible", not vis)
				KEY_R:
					params.wave_seed = int(Time.get_unix_time_from_system()) % 100000 + randi() % 1000
					_reseed_decor()


func _status_text() -> String:
	var h := sim.target_height_m() if sim.phase == "gap" else sim.display_height_m()
	var ratio := int(round(params.wave_length_m / maxf(params.wave_height_m, 0.05)))
	var set_tag := " SET" if sim.is_set_wave and sim.phase != "gap" else ""
	var prefix := "PAUSED · " if params.paused else ""
	return "%sWave #%d%s — %s\nHeight %.1f m · %s · 1:%d" % [
		prefix, sim.wave_number, set_tag, sim.phase_label(), h,
		params.effective_break_name(), ratio,
	]


# ---------------------------------------------------------------------------
# Particles (spray off the lip, mist, shoreline splash)
# ---------------------------------------------------------------------------

func _next_hash() -> float:
	_particle_counter += 1
	return _hash01(float(_particle_counter) * 13.73 + float(_particle_counter % 7) * 3.1)


func _update_particles(dt: float) -> void:
	if dt <= 0.0:
		return
	# Spray off the throwing lip ------------------------------------------
	if sim.phase == "breaking" and sim.foam_amount > 0.12:
		var rate := (14.0 + 90.0 * sim.foam_amount * (0.35 + params.break_intensity))
		_spray_acc += rate * dt
		while _spray_acc >= 1.0:
			_spray_acc -= 1.0
			var tip := sim.lip_tip()
			var h1 := _next_hash()
			var h2 := _next_hash()
			var vel := Vector2(45.0 + h1 * 135.0 + params.wind * 55.0, -55.0 - h2 * 95.0)
			_particles.append({
				"pos": tip + Vector2(h1 * 16.0 - 8.0, h2 * 8.0 - 4.0), "vel": vel,
				"life": 0.5 + h1 * 0.5, "max_life": 0.5 + h1 * 0.5,
				"r": 2.0 + h2 * 3.2, "kind": 0,
			})
		_mist_acc += 16.0 * sim.foam_amount * dt
		while _mist_acc >= 1.0:
			_mist_acc -= 1.0
			var tip2 := sim.lip_tip() + Vector2(_next_hash() * 24.0, 4.0)
			_particles.append({
				"pos": tip2, "vel": Vector2(25.0 + _next_hash() * 40.0, -18.0 - _next_hash() * 25.0),
				"life": 0.9, "max_life": 0.9, "r": 7.0 + _next_hash() * 8.0, "kind": 1,
			})
	# Splash where whitewash hits the shore --------------------------------
	if sim.phase == "whitewash" and sim.whitewash_front_x > sim.shoreline_x - 70.0:
		if _next_hash() < dt * 22.0:
			var x := sim.shoreline_x + _next_hash() * 24.0 - 12.0
			_particles.append({
				"pos": Vector2(x, sim.surface_y_at(x, sim.time)), "vel": Vector2((_next_hash() - 0.5) * 90.0, -50.0 - _next_hash() * 80.0),
				"life": 0.45, "max_life": 0.45, "r": 1.8 + _next_hash() * 2.4, "kind": 0,
			})
	# Integrate ---------------------------------------------------------------
	for i in range(_particles.size() - 1, -1, -1):
		var p: Dictionary = _particles[i]
		var vel: Vector2 = p["vel"]
		if int(p["kind"]) == 0:
			vel.y += 640.0 * dt
		else:
			vel *= pow(0.35, dt) ## mist drag
			vel.y -= 14.0 * dt
		p["vel"] = vel
		p["pos"] = (p["pos"] as Vector2) + vel * dt
		p["life"] = float(p["life"]) - dt
		_particles[i] = p
		if float(p["life"]) <= 0.0:
			_particles.remove_at(i)


# ---------------------------------------------------------------------------
# Drawing helpers
# ---------------------------------------------------------------------------

static func _hash01(n: float) -> float:
	var s := sin(n * 127.1 + 311.7) * 43758.5453
	return s - floor(s)


func _ellipse_points(center: Vector2, rx: float, ry: float, rot: float = 0.0, segments: int = 26) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in segments:
		var a := TAU * float(i) / float(segments)
		var p := Vector2(cos(a) * rx, sin(a) * ry).rotated(rot)
		pts.append(center + p)
	return pts


func _draw_ellipse(center: Vector2, rx: float, ry: float, color: Color, rot: float = 0.0) -> void:
	draw_colored_polygon(_ellipse_points(center, rx, ry, rot), color)


func _quad_bezier(a: Vector2, b: Vector2, c: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return a * (u * u) + b * (2.0 * u * t) + c * (t * t)


func _thick_polyline(points: PackedVector2Array, width: float, color: Color) -> void:
	if points.size() < 2:
		return
	draw_polyline(points, color, width, true)
	for p in points:
		draw_circle(p, width * 0.5, color)


func _dashed_line(a: Vector2, b: Vector2, color: Color, width: float = 3.0, dash: float = 13.0, gap: float = 9.0) -> void:
	var total := a.distance_to(b)
	var dir := (b - a) / maxf(total, 0.001)
	var d := 0.0
	while d < total:
		var e := minf(d + dash, total)
		draw_line(a + dir * d, a + dir * e, color, width, true)
		d += dash + gap


func _build_palettes() -> void:
	_palette_stops = [
		{ ## morning
			"sky_top": Color(0.42, 0.72, 0.87), "sky_hor": Color(1.0, 0.85, 0.66),
			"sun": Color(1.0, 0.91, 0.64), "sea": Color(0.11, 0.58, 0.71),
			"sea_deep": Color(0.05, 0.38, 0.48), "sea_shallow": Color(0.39, 0.79, 0.71),
			"sand": Color(0.97, 0.89, 0.7), "sand_wet": Color(0.8, 0.66, 0.45),
			"cloud": Color(1, 1, 1), "hill": Color(0.37, 0.59, 0.66),
		},
		{ ## midday
			"sky_top": Color(0.18, 0.62, 0.85), "sky_hor": Color(0.75, 0.94, 0.97),
			"sun": Color(1.0, 0.97, 0.79), "sea": Color(0.08, 0.58, 0.72),
			"sea_deep": Color(0.03, 0.37, 0.49), "sea_shallow": Color(0.37, 0.83, 0.78),
			"sand": Color(0.98, 0.91, 0.73), "sand_wet": Color(0.86, 0.72, 0.49),
			"cloud": Color(1, 1, 1), "hill": Color(0.3, 0.53, 0.63),
		},
		{ ## sunset
			"sky_top": Color(0.34, 0.27, 0.5), "sky_hor": Color(1.0, 0.62, 0.42),
			"sun": Color(1.0, 0.7, 0.28), "sea": Color(0.11, 0.5, 0.62),
			"sea_deep": Color(0.13, 0.24, 0.36), "sea_shallow": Color(0.5, 0.69, 0.63),
			"sand": Color(0.94, 0.75, 0.52), "sand_wet": Color(0.74, 0.54, 0.35),
			"cloud": Color(1.0, 0.85, 0.77), "hill": Color(0.29, 0.29, 0.45),
		},
	]


func _palette() -> Dictionary:
	var t := clampf(params.sun_time, 0.0, 1.0)
	var a: Dictionary
	var b: Dictionary
	var f: float
	if t < 0.45:
		a = _palette_stops[0]
		b = _palette_stops[1]
		f = t / 0.45
	else:
		a = _palette_stops[1]
		b = _palette_stops[2]
		f = (t - 0.45) / 0.55
	var out := {}
	for key in (a as Dictionary).keys():
		out[key] = (a[key] as Color).lerp(b[key] as Color, f)
	return out


# ---------------------------------------------------------------------------
# Scene layers
# ---------------------------------------------------------------------------

func _draw() -> void:
	if sim == null or params == null:
		return
	var pal := _palette()
	var t := sim.time
	_draw_sky(pal, t)
	_draw_sun(pal, t)
	_draw_clouds(pal, t)
	_draw_birds(t)
	_draw_headland(pal, t)
	_draw_ground(pal)
	_draw_ocean(pal, t)
	_draw_dry_beach(pal, t)
	_draw_wave_shading(pal, t)
	_draw_buoy_and_surfer(pal, t)
	_draw_whitewash(pal, t)
	_draw_crest_and_lip(pal, t)
	_draw_shoreline_foam(pal, t)
	_draw_beach_dressing(pal, t)
	if params.show_guides:
		_draw_guides(t)
	_draw_particles()
	# gentle foreground depth strip
	draw_rect(Rect2(0, WORLD_H - 26, WORLD_W, 26), Color(0.02, 0.1, 0.14, 0.12))


func _draw_sky(pal: Dictionary, t: float) -> void:
	var horizon := sim.surface_y_base + 8.0
	var bands := 26
	var top: Color = pal["sky_top"]
	var hor: Color = pal["sky_hor"]
	for i in bands:
		var f := float(i) / float(bands)
		var y0 := horizon * float(i) / float(bands)
		var h := horizon / float(bands) + 1.0
		draw_rect(Rect2(0, y0, WORLD_W, h), top.lerp(hor, f))
	# early stars at sunset
	var star_a := clampf((params.sun_time - 0.72) / 0.28, 0.0, 1.0)
	if star_a > 0.02:
		for i in 42:
			var x := _hash01(float(i * 31 + 7)) * WORLD_W
			var y := _hash01(float(i * 17 + 3)) * 210.0
			var tw := 0.6 + 0.4 * sin(t * 2.0 + float(i))
			draw_circle(Vector2(x, y), 1.6, Color(1, 1, 1, star_a * 0.8 * tw))


func _draw_sun(pal: Dictionary, t: float) -> void:
	var st := clampf(params.sun_time, 0.0, 1.0)
	var x := lerpf(150.0, 880.0, st)
	var y := 235.0 - sin(st * PI) * 155.0
	var r := lerpf(30.0, 46.0, st * st)
	var center := Vector2(x, y)
	var sun_col: Color = pal["sun"]
	# rays
	for i in 8:
		var a := TAU * float(i) / 8.0 + t * 0.05
		var dir := Vector2.from_angle(a)
		draw_line(center + dir * (r + 8.0), center + dir * (r + 22.0 + sin(t * 1.4 + float(i)) * 3.0), Color(sun_col, 0.4), 4.0, true)
	# glow + core
	draw_circle(center, r * 2.1, Color(sun_col, 0.12))
	draw_circle(center, r * 1.45, Color(sun_col, 0.16))
	draw_circle(center, r, sun_col)
	draw_circle(center + Vector2(-r * 0.25, -r * 0.25), r * 0.55, Color(1, 1, 1, 0.55))


func _draw_clouds(pal: Dictionary, t: float) -> void:
	var cloud_col: Color = pal["cloud"]
	for c in _clouds:
		var drift := float(c["speed"]) * (0.7 + params.wind * 0.35)
		var x := fposmod(float(c["x"]) + t * drift + 260.0, 1660.0) - 260.0
		var y := float(c["y"]) + sin(t * 0.3 + float(c["phase"])) * 3.0
		var s := float(c["s"])
		var center := Vector2(x, y)
		var seed_v := float(c["seed"])
		# soft shadow puffs first
		for i in 4:
			var ox := (_hash01(seed_v + float(i) * 3.0) - 0.5) * 90.0 * s
			var oy := (_hash01(seed_v + float(i) * 5.0) - 0.5) * 14.0 * s + 12.0 * s
			_draw_ellipse(center + Vector2(ox, oy), (26.0 + _hash01(seed_v + float(i)) * 22.0) * s, 13.0 * s, Color(0.45, 0.6, 0.75, 0.16))
		for i in 5:
			var ox2 := (_hash01(seed_v + float(i) * 3.0) - 0.5) * 92.0 * s
			var oy2 := (_hash01(seed_v + float(i) * 5.0) - 0.5) * 16.0 * s
			var rx := (24.0 + _hash01(seed_v + float(i) * 1.7) * 26.0) * s
			_draw_ellipse(center + Vector2(ox2, oy2), rx, rx * 0.52, Color(cloud_col, 0.92))


func _draw_birds(t: float) -> void:
	for b in _birds:
		var x := fposmod(float(b["x"]) + t * float(b["speed"]) + 60.0, 1420.0) - 60.0
		var y := float(b["y"]) + sin(t * 0.9 + float(b["phase"])) * 6.0
		var flap := sin(t * 7.0 + float(b["phase"]) * 3.0) * 6.0
		var c := Vector2(x, y)
		var col := Color(0.12, 0.2, 0.28, 0.65)
		draw_line(c, c + Vector2(-15, -4 - flap), col, 2.5, true)
		draw_line(c, c + Vector2(15, -4 - flap), col, 2.5, true)
		draw_circle(c, 2.2, col)


func _draw_headland(pal: Dictionary, t: float) -> void:
	var base := sim.surface_y_base + 6.0
	var hill: Color = pal["hill"]
	# far ridge
	var far := PackedVector2Array([
		Vector2(0, base), Vector2(0, base - 34), Vector2(120, base - 58),
		Vector2(250, base - 40), Vector2(380, base - 66), Vector2(500, base - 30),
		Vector2(560, base),
	])
	draw_colored_polygon(far, Color(hill, 0.55).lightened(0.08))
	# near headland
	var near := PackedVector2Array([
		Vector2(0, base), Vector2(0, base - 22), Vector2(70, base - 48),
		Vector2(150, base - 30), Vector2(235, base - 58), Vector2(330, base - 34),
		Vector2(405, base - 18), Vector2(450, base),
	])
	draw_colored_polygon(near, hill)
	# lighthouse on the headland point
	var lb := Vector2(322, base - 36)
	var beacon_a := clampf((params.sun_time - 0.68) / 0.32, 0.0, 1.0)
	if beacon_a > 0.03:
		var ang := -0.1 + sin(t * 0.45) * 0.09
		var dir := Vector2.from_angle(PI + ang)
		var tip := lb + Vector2(0, -34) + dir * 175.0
		var perp := dir.rotated(PI * 0.5) * 9.0
		var lamp := lb + Vector2(0, -34)
		draw_colored_polygon(PackedVector2Array([lamp, tip + perp, tip - perp]), Color(1.0, 0.92, 0.6, beacon_a * 0.3))
	# tower bands (trapezoids)
	var bands := 4
	for i in bands:
		var f0 := float(i) / float(bands)
		var f1 := float(i + 1) / float(bands)
		var half := lerpf(7.0, 5.0, f0)
		var half2 := lerpf(7.0, 5.0, f1)
		var col := Color(0.95, 0.94, 0.9) if i % 2 == 0 else Color(0.9, 0.3, 0.24)
		var y0 := lb.y - 30.0 * f0
		var y1 := lb.y - 30.0 * f1
		draw_colored_polygon(PackedVector2Array([
			lb + Vector2(-half, y0 - lb.y), lb + Vector2(half, y0 - lb.y),
			lb + Vector2(half2, y1 - lb.y), lb + Vector2(-half2, y1 - lb.y),
		]), col)
	draw_rect(Rect2(lb.x - 6, lb.y - 38, 12, 8), Color(0.15, 0.2, 0.26))
	draw_colored_polygon(PackedVector2Array([
		lb + Vector2(-8, -38), lb + Vector2(8, -38), lb + Vector2(0, -47),
	]), Color(0.78, 0.24, 0.2))
	if beacon_a > 0.03:
		draw_circle(lb + Vector2(0, -34), 3.2, Color(1, 0.95, 0.65, beacon_a))


func _ground_polygon(y_off: float = 0.0) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var x := 0.0
	while x <= WORLD_W:
		pts.append(Vector2(x, sim.ground_y(x) + y_off))
		x += 32.0
	pts.append(Vector2(WORLD_W, WORLD_H))
	pts.append(Vector2(0, WORLD_H))
	return pts


func _draw_ground(pal: Dictionary) -> void:
	var sand: Color = pal["sand"]
	draw_colored_polygon(_ground_polygon(3.0), sand.darkened(0.42))


func _ocean_bottom_points(x_from: float, x_to: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var x := x_to
	while x >= x_from:
		pts.append(Vector2(x, maxf(sim.ground_y(x) + 2.0, WORLD_H - 4.0)))
		x -= 32.0
	return pts


func _draw_ocean(pal: Dictionary, t: float) -> void:
	var sea: Color = pal["sea"]
	var deep: Color = pal["sea_deep"]
	var shallow: Color = pal["sea_shallow"]
	var shore := sim.shoreline_x
	# main body: wavy surface -> shoreline -> back along the seabed
	var body := PackedVector2Array()
	var x := 0.0
	while x <= shore:
		body.append(Vector2(x, sim.surface_y_at(x, t)))
		x += 13.0
	body.append(Vector2(shore, sim.surface_y_at(shore, t)))
	for p in _ocean_bottom_points(0.0, shore):
		body.append(p)
	draw_colored_polygon(body, Color(sea, 0.97))
	# deep band
	var deep_poly := PackedVector2Array()
	var x2 := 0.0
	while x2 <= shore:
		deep_poly.append(Vector2(x2, minf(sim.surface_y_at(x2, t) + 130.0, WORLD_H - 2.0)))
		x2 += 26.0
	for p in _ocean_bottom_points(0.0, shore):
		deep_poly.append(p)
	draw_colored_polygon(deep_poly, Color(deep, 0.3))
	# shallow turquoise near shore (thinner when the water is deep)
	var depth_t := clampf((params.water_depth_m - 1.0) / 5.0, 0.0, 1.0)
	var sh_x0 := maxf(0.0, shore - 300.0)
	var sh_poly := PackedVector2Array()
	var x3 := sh_x0
	while x3 <= shore:
		sh_poly.append(Vector2(x3, sim.surface_y_at(x3, t)))
		x3 += 16.0
	for p in _ocean_bottom_points(sh_x0, shore):
		sh_poly.append(p)
	draw_colored_polygon(sh_poly, Color(shallow, lerpf(0.45, 0.2, depth_t)))
	# stylised contour lines inside the wave body
	if sim.crest_height_px > 6.0 and sim.phase != "gap":
		var cx0 := maxf(0.0, sim.crest_x - sim.back_width_px() - 30.0)
		var cx1 := minf(shore, sim.crest_x + sim.face_width_px() + 130.0)
		for off in [30.0, 62.0, 100.0]:
			var line := PackedVector2Array()
			var xx := cx0
			while xx <= cx1:
				line.append(Vector2(xx, sim.surface_y_at(xx, t) + float(off)))
				xx += 18.0
			draw_polyline(line, Color(1, 1, 1, 0.1), 2.0, true)
	# sparkles on the water
	for i in 26:
		var sx := _hash01(float(i * 19 + 1)) * maxf(shore - 50.0, 10.0)
		var sy := sim.surface_y_at(sx, t) + 16.0 + _hash01(float(i * 23 + 2)) * 80.0
		var tw := 0.5 + 0.5 * sin(t * 2.4 + float(i) * 1.7)
		if tw > 0.72:
			draw_line(Vector2(sx - 5, sy), Vector2(sx + 5, sy), Color(1, 1, 1, (tw - 0.72) * 0.9), 2.0, true)


func _draw_dry_beach(pal: Dictionary, t: float) -> void:
	var sand: Color = pal["sand"]
	var wet: Color = pal["sand_wet"]
	var shore := sim.shoreline_x
	# dry sand mass (right of the waterline)
	var poly := PackedVector2Array()
	poly.append(Vector2(shore, sim.ground_y(shore)))
	var x := shore
	while x <= WORLD_W:
		poly.append(Vector2(x, sim.ground_y(x) - 1.0))
		x += 24.0
	poly.append(Vector2(WORLD_W, WORLD_H))
	poly.append(Vector2(shore, WORLD_H))
	draw_colored_polygon(poly, sand)
	# wet-sand band hugging the waterline
	var band_top := PackedVector2Array()
	var band_bot := PackedVector2Array()
	var bx := shore - 24.0
	var bx_end := minf(shore + 130.0, WORLD_W)
	while bx <= bx_end:
		band_top.append(Vector2(bx, sim.ground_y(bx) - 1.0))
		band_bot.append(Vector2(bx, sim.ground_y(bx) + 15.0))
		bx += 16.0
	band_bot.reverse()
	var band := PackedVector2Array()
	band.append_array(band_top)
	band.append_array(band_bot)
	draw_colored_polygon(band, Color(wet, 0.55))


func _draw_wave_shading(pal: Dictionary, t: float) -> void:
	if sim.phase == "gap" or sim.crest_height_px < 6.0:
		return
	var deep: Color = pal["sea_deep"]
	var crest := sim.crest_point()
	var face := sim.face_width_px()
	var back := sim.back_width_px()
	# face shading (front slope, darkened)
	var face_poly := PackedVector2Array()
	var fx := crest.x
	var fx_end := crest.x + face * 1.05
	while fx <= fx_end:
		face_poly.append(Vector2(fx, sim.surface_y_at(fx, t)))
		fx += 10.0
	var rx := fx_end
	while rx >= crest.x:
		face_poly.append(Vector2(rx - 20.0, sim.surface_y_at(rx, t) + 52.0))
		rx -= 12.0
	var lip_norm := clampf(sim.lip_curl / 1.2, 0.0, 1.0)
	draw_colored_polygon(face_poly, Color(deep, 0.16 + lip_norm * 0.14))
	# back-slope light wash
	var back_poly := PackedVector2Array()
	var bx := crest.x - back * 0.7
	while bx <= crest.x:
		back_poly.append(Vector2(bx, sim.surface_y_at(bx, t)))
		bx += 12.0
	var bx2 := crest.x
	while bx2 >= crest.x - back * 0.7:
		back_poly.append(Vector2(bx2 - 8.0, sim.surface_y_at(bx2, t) + 34.0))
		bx2 -= 14.0
	draw_colored_polygon(back_poly, Color(1, 1, 1, 0.07))
	# glassy streaks running down the face
	for k in 3:
		var pts := PackedVector2Array()
		for s_i in 7:
			var s := lerpf(0.14, 0.84, float(s_i) / 6.0)
			var px := crest.x + face * pow(s, 0.85) - float(k) * 7.0
			pts.append(Vector2(px, sim.surface_y_at(px, t) + 9.0 + float(k) * 15.0))
		draw_polyline(pts, Color(1, 1, 1, 0.13), 4.0, true)
	# hollow pocket shadow under the lip
	if lip_norm > 0.05:
		var pocket_c := crest + Vector2(face * 0.24, sim.crest_height_px * 0.4)
		_draw_ellipse(pocket_c, face * 0.17 * (0.5 + lip_norm), sim.crest_height_px * 0.27, Color(deep, 0.3 * lip_norm), -0.35)


func _draw_buoy_and_surfer(pal: Dictionary, t: float) -> void:
	# buoy (scale reference, deep water)
	var bx := 132.0
	var by := sim.surface_y_at(bx, t)
	var tilt := atan2(sim.surface_y_at(bx + 12.0, t) - sim.surface_y_at(bx - 12.0, t), 24.0)
	var bob := Vector2(bx, by)
	var body_pts := PackedVector2Array()
	for p in [Vector2(-11, 6), Vector2(11, 6), Vector2(8, -9), Vector2(-8, -9)]:
		body_pts.append(bob + (p as Vector2).rotated(tilt))
	draw_colored_polygon(body_pts, Color(0.92, 0.32, 0.22))
	var band_pts := PackedVector2Array()
	for p in [Vector2(-9.5, 1), Vector2(9.5, 1), Vector2(9, -3), Vector2(-9, -3)]:
		band_pts.append(bob + (p as Vector2).rotated(tilt))
	draw_colored_polygon(band_pts, Color.WHITE)
	draw_circle(bob + Vector2(0, -13).rotated(tilt), 4.0, Color(0.9, 0.3, 0.2))
	draw_line(bob + Vector2(-16, 12).rotated(tilt), bob + Vector2(16, 12).rotated(tilt), Color(1, 1, 1, 0.35), 2.0, true)

	# waiting surfer sitting on a board (scale reference for later milestones)
	var sx := 232.0
	var sy := sim.surface_y_at(sx, t)
	var base := Vector2(sx, sy)
	_draw_ellipse(base + Vector2(0, 3), 27.0, 5.0, Color(0.98, 0.5, 0.3))
	_draw_ellipse(base + Vector2(0, 1), 27.0, 4.0, Color(0.99, 0.8, 0.45))
	var hip := base + Vector2(-3, -12)
	var shoulder := base + Vector2(2, -25)
	draw_line(hip, shoulder, Color(0.1, 0.55, 0.65), 6.0, true)
	draw_circle(hip, 3.5, Color(0.1, 0.55, 0.65))
	var head := base + Vector2(3, -31)
	draw_circle(head, 6.0, Color(0.95, 0.76, 0.6))
	_draw_ellipse(head + Vector2(-1, -2.5), 6.0, 3.4, Color(0.25, 0.16, 0.1))
	var knee := base + Vector2(13, -11)
	var foot := base + Vector2(18, -3)
	draw_line(hip, knee, Color(0.16, 0.3, 0.38), 4.5, true)
	draw_line(knee, foot, Color(0.95, 0.76, 0.6), 3.5, true)
	var paddle := sin(t * 1.8) * 6.0
	var elbow := shoulder + Vector2(9, 4)
	var hand := elbow + Vector2(7, 8 + paddle)
	draw_line(shoulder, elbow, Color(0.1, 0.55, 0.65), 4.0, true)
	draw_line(elbow, hand, Color(0.95, 0.76, 0.6), 3.5, true)
	draw_circle(hand, 2.6, Color(0.95, 0.76, 0.6))


func _draw_whitewash(pal: Dictionary, t: float) -> void:
	if sim.phase != "whitewash":
		return
	var front := sim.whitewash_front_x
	var start := sim.whitewash_start_x - 26.0
	var top := PackedVector2Array()
	var x := start
	while x <= front + 26.0:
		top.append(Vector2(x, sim.surface_y_at(x, t)))
		x += 13.0
	var depth := lerpf(22.0, 11.0, sim.whitewash_progress)
	var poly := PackedVector2Array()
	poly.append_array(top)
	var bot := top.duplicate()
	bot.reverse()
	for p in bot:
		poly.append(p + Vector2(0, depth))
	draw_colored_polygon(poly, Color(1, 1, 1, clampf(0.45 + sim.foam_amount * 0.5, 0.0, 0.95)))
	# bubbles riding the wash
	var sec := float(int(floor(t * 3.0)))
	var count := 20
	for i in count:
		var f := float(i) / float(maxi(count - 1, 1))
		var bx := lerpf(start + 10.0, front + 14.0, f)
		var by := sim.surface_y_at(bx, t) - 1.0 + (_hash01(float(i * 11) + sec * 7.0) - 0.5) * 6.0
		var r := (3.0 + _hash01(float(i * 5) + sec) * 6.5) * (1.0 - f * 0.3)
		draw_circle(Vector2(bx, by) + Vector2(0, 2), r * 1.12, Color(0.82, 0.94, 0.98, 0.75))
		draw_circle(Vector2(bx, by), r, Color(1, 1, 1, 0.95))
	# leading foam edge
	var edge := PackedVector2Array()
	var ex := front - 22.0
	while ex <= front + 22.0:
		edge.append(Vector2(ex, sim.surface_y_at(ex, t) - 2.0))
		ex += 8.0
	_thick_polyline(edge, 7.0, Color(1, 1, 1, 0.9))


func _draw_crest_and_lip(pal: Dictionary, t: float) -> void:
	if sim.phase == "gap" or sim.crest_height_px < 4.0:
		return
	var sea: Color = pal["sea"]
	var crest := sim.crest_point()
	var face := sim.face_width_px()
	var sec := float(int(floor(t * 3.0)))
	var foam := sim.foam_amount
	# trough foam where the face meets the flat water
	var trough_count := int(4.0 + foam * 12.0)
	for i in trough_count:
		var f := float(i) / float(maxi(trough_count - 1, 1))
		var tx := crest.x + face * lerpf(0.92, 1.38, f)
		var ty := sim.surface_y_at(tx, t) + 3.0
		var r := (2.5 + _hash01(float(i * 13) + sec * 3.0) * 4.5) * (0.5 + foam)
		draw_circle(Vector2(tx, ty), r, Color(1, 1, 1, 0.35 + foam * 0.6))
	# foam streaks pouring down the face while it breaks
	if foam > 0.25:
		for i in 5:
			var fx := crest.x + face * (0.1 + _hash01(float(i * 29 + 4)) * 0.42)
			var fy0 := sim.surface_y_at(fx, t) + 5.0
			var len_f := (14.0 + foam * 42.0) * (0.6 + _hash01(float(i * 7) + sec) * 0.7)
			draw_line(Vector2(fx, fy0), Vector2(fx + 4.0, fy0 + len_f), Color(1, 1, 1, foam * 0.45), 3.0, true)
	# ---- lip (the curling tongue) ----------------------------------------
	var tip := sim.lip_tip()
	if sim.lip_curl > 0.04 and sim.lip_len_px > 5.0:
		var a_pt := crest + Vector2(-5, -2)
		var ctrl := crest + Vector2(sim.lip_len_px * 0.45, -7.0 - sim.crest_height_px * 0.05)
		var under_ctrl := tip + Vector2(-sim.lip_len_px * 0.28, 11.0 + sim.lip_drop_px * 0.3)
		var attach := Vector2(crest.x + face * 0.34, crest.y + sim.crest_height_px * 0.48)
		var lip_poly := PackedVector2Array()
		for i in 9:
			lip_poly.append(_quad_bezier(a_pt, ctrl, tip, float(i) / 8.0))
		for i in range(7, -1, -1):
			lip_poly.append(_quad_bezier(tip, under_ctrl, attach, float(i) / 8.0))
		draw_colored_polygon(lip_poly, Color(sea, 0.97).lightened(0.16))
		# shadowed underside of the lip
		var under := PackedVector2Array()
		for i in 8:
			under.append(_quad_bezier(tip, under_ctrl, attach, float(i) / 7.0))
		draw_polyline(under, Color((pal["sea_deep"] as Color), 0.4), 5.0, true)
		# foam beads along the lip's top edge
		for i in 9:
			var f2 := float(i) / 8.0
			var p := _quad_bezier(a_pt, ctrl, tip, f2)
			var r2 := (3.0 + _hash01(float(i * 17) + sec * 5.0) * 5.0) * (0.6 + foam * 0.7)
			draw_circle(p + Vector2(0, 2), r2 * 1.15, Color(1, 1, 1, 0.55 + foam * 0.4))
	# ---- crest foam ---------------------------------------------------------
	var crest_count := int(5.0 + foam * 17.0 + clampf(sim.lip_curl, 0.0, 1.0) * 5.0)
	var back := sim.back_width_px()
	for i in crest_count:
		var f3 := float(i) / float(maxi(crest_count - 1, 1))
		var cxx := lerpf(crest.x - back * 0.4, crest.x + 2.0, f3)
		var cyy := sim.surface_y_at(cxx, t) - 2.0 + (_hash01(float(i * 23) + sec * 9.0) - 0.5) * 5.0
		var rr := lerpf(3.0, 8.5, foam) * (0.65 + _hash01(float(i * 31) + sec * 2.0) * 0.7) * (0.7 + f3 * 0.5)
		draw_circle(Vector2(cxx, cyy) + Vector2(0, 2), rr * 1.18, Color(0.84, 0.95, 0.99, 0.8))
		draw_circle(Vector2(cxx, cyy), rr, Color(1, 1, 1, 0.95))


func _draw_shoreline_foam(pal: Dictionary, t: float) -> void:
	var shore := sim.shoreline_x
	# wash tongue running up the sand
	if sim.wash_t > 0.03:
		var reach := sim.wash_reach_x()
		var pts := PackedVector2Array()
		var x := shore - 18.0
		while x <= reach:
			pts.append(Vector2(x, sim.ground_y(x) + 4.0))
			x += 12.0
		_thick_polyline(pts, 10.0, Color(1, 1, 1, 0.5 * sim.wash_t))
		_thick_polyline(pts, 5.0, Color(1, 1, 1, 0.85 * sim.wash_t))
		var tip := Vector2(reach, sim.ground_y(reach) + 4.0)
		_draw_ellipse(tip, 15.0, 5.5, Color(1, 1, 1, 0.75 * sim.wash_t))
	# gentle lapping edge all the time
	var lap := 0.5 + 0.5 * sin(t * 1.6)
	for i in 9:
		var f := float(i) / 8.0
		var lx := lerpf(shore - 24.0, shore + 10.0, f) + sin(t * 2.0 + float(i)) * 2.0
		var ly := sim.surface_y_at(lx, t) + 3.0
		var r := (2.0 + _hash01(float(i * 41)) * 2.6) * (0.7 + lap * 0.4)
		draw_circle(Vector2(lx, ly), r, Color(1, 1, 1, 0.65))


func _draw_beach_dressing(pal: Dictionary, t: float) -> void:
	var sand: Color = pal["sand"]
	var wet: Color = pal["sand_wet"]
	var shore := sim.shoreline_x
	# sand grains
	for g in _grains:
		var gx := lerpf(shore - 10.0, 1245.0, float(g["u"]))
		if gx < shore - 6.0:
			continue
		var gy := sim.ground_y(gx) + float(g["down"])
		var shade := float(g["shade"])
		var col := wet.lightened(0.25) if shade > 0.5 else wet.darkened(0.12)
		draw_circle(Vector2(gx, gy), float(g["r"]), Color(col, 0.5))
	# shells
	for sh in _shells:
		var sx2 := lerpf(shore + 30.0, 1210.0, float(sh["u"]))
		var sy2 := sim.ground_y(sx2) + 13.0
		var rot := float(sh["rot"])
		var cols := [Color(1.0, 0.9, 0.82), Color(1.0, 0.72, 0.66), Color(0.99, 0.83, 0.6)]
		var col2: Color = cols[int(sh["kind"]) % 3]
		_draw_ellipse(Vector2(sx2, sy2), 7.5, 5.0, col2, rot)
		draw_line(Vector2(sx2, sy2) + Vector2(-5, -2).rotated(rot), Vector2(sx2, sy2) + Vector2(5, -2).rotated(rot), Color(col2.darkened(0.25), 0.8), 1.6, true)
	# starfish
	for st in _starfishes:
		var tx2 := lerpf(shore + 36.0, 1180.0, float(st["u"]))
		var ty2 := sim.ground_y(tx2) + 16.0
		var rot2 := float(st["rot"])
		var pts := PackedVector2Array()
		for i in 10:
			var ang := rot2 + TAU * float(i) / 10.0
			var rad := 13.0 if i % 2 == 0 else 6.0
			pts.append(Vector2(tx2, ty2) + Vector2.from_angle(ang) * rad)
		draw_colored_polygon(pts, Color(0.99, 0.55, 0.3))
		draw_circle(Vector2(tx2, ty2), 2.4, Color(0.9, 0.42, 0.2))
	# palms behind the props
	_draw_palm(Vector2(shore + 168.0, sim.ground_y(shore + 168.0) + 6.0), 152.0, -0.17, 1.3, t)
	_draw_palm(Vector2(shore + 96.0, sim.ground_y(shore + 96.0) + 6.0), 104.0, -0.07, 3.4, t)
	# grass tufts on the dune face
	_draw_grass(Vector2(shore + 132.0, sim.ground_y(shore + 132.0) + 3.0), t, 2.1)
	_draw_grass(Vector2(shore + 196.0, sim.ground_y(shore + 196.0) + 3.0), t, 4.7)
	# towel + umbrella (drawn after the wash so they stay readable)
	_draw_towel(shore + 30.0)
	_draw_umbrella(Vector2(shore + 62.0, sim.ground_y(shore + 62.0) + 4.0), t)


func _draw_grass(base: Vector2, t: float, phase: float) -> void:
	var sway := sin(t * 1.7 + phase) * (2.0 + absf(params.wind) * 5.0) + params.wind * 7.0
	var greens := [Color(0.22, 0.58, 0.3), Color(0.3, 0.66, 0.34)]
	for i in 5:
		var f := float(i - 2) / 2.0
		var top := base + Vector2(f * 9.0 + sway * (0.5 + absf(f) * 0.5), -17.0 - (1.0 - absf(f)) * 7.0)
		var mid := base.lerp(top, 0.55) + Vector2(sway * 0.3, 0)
		var pts := PackedVector2Array()
		for s_i in 5:
			pts.append(_quad_bezier(base + Vector2(f * 4.0, 0), mid, top, float(s_i) / 4.0))
		draw_polyline(pts, greens[i % 2], 2.6, true)


func _draw_palm(base: Vector2, height: float, lean: float, phase: float, t: float) -> void:
	var sway := sin(t * 1.25 + phase) * (0.015 + absf(params.wind) * 0.035) + params.wind * 0.045
	var top := base + Vector2((lean + sway) * height, -height)
	var ctrl := base.lerp(top, 0.45) + Vector2(lean * height * 0.16, 0)
	var trunk_pts := PackedVector2Array()
	for i in 13:
		trunk_pts.append(_quad_bezier(base, ctrl, top, float(i) / 12.0))
	var brown := Color(0.5, 0.36, 0.22)
	var brown_dark := Color(0.4, 0.28, 0.17)
	for i in range(trunk_pts.size() - 1):
		var f := float(i) / float(trunk_pts.size() - 1)
		draw_line(trunk_pts[i], trunk_pts[i + 1], brown.lerp(brown_dark, f), lerpf(9.0, 4.0, f), true)
	for ring in [3, 6, 9]:
		var p: Vector2 = trunk_pts[ring]
		var dir: Vector2 = (trunk_pts[ring + 1] - trunk_pts[ring - 1]).normalized()
		var perp := dir.rotated(PI * 0.5) * lerpf(5.0, 3.0, float(ring) / 12.0)
		draw_line(p - perp, p + perp, Color(brown_dark, 0.7), 2.0, true)
	# fronds
	var frond_cols := [Color(0.16, 0.52, 0.26), Color(0.22, 0.62, 0.3), Color(0.13, 0.45, 0.24)]
	var angles := [-172.0, -142.0, -112.0, -80.0, -48.0, -18.0, 8.0]
	for i in angles.size():
		var a := deg_to_rad(float(angles[i]) + sin(t * 1.5 + phase + float(i) * 0.9) * 3.5 * (0.6 + absf(params.wind)))
		var len_f := height * lerpf(0.4, 0.52, _hash01(float(i * 13) + phase))
		var dir2 := Vector2.from_angle(a)
		var end := top + Vector2(dir2.x * len_f, dir2.y * len_f * 0.62 + height * 0.17)
		var fctrl := top + dir2 * len_f * 0.48 + Vector2(0, -height * 0.09)
		var pts := PackedVector2Array()
		for s_i in 8:
			pts.append(_quad_bezier(top, fctrl, end, float(s_i) / 7.0))
		draw_polyline(pts, frond_cols[i % 3], 4.5, true)
		draw_polyline(pts, frond_cols[i % 3].lightened(0.18), 2.0, true)
	# coconuts
	draw_circle(top + Vector2(-5, 5), 5.0, Color(0.42, 0.3, 0.18))
	draw_circle(top + Vector2(4, 7), 4.4, Color(0.48, 0.34, 0.2))


func _draw_towel(x: float) -> void:
	var p1 := Vector2(x, sim.ground_y(x) - 1.0)
	var p2 := Vector2(x + 54.0, sim.ground_y(x + 54.0) - 1.0)
	var n := (p2 - p1).rotated(PI * 0.5).normalized() * 21.0
	if n.y < 0.0:
		n = -n
	draw_colored_polygon(PackedVector2Array([p1, p2, p2 + n, p1 + n]), Color(0.99, 0.97, 0.9))
	var stripe_cols := [Color(0.95, 0.42, 0.32), Color(0.16, 0.62, 0.74)]
	for i in 3:
		var f0 := 0.14 + float(i) * 0.3
		var f1 := f0 + 0.11
		draw_colored_polygon(PackedVector2Array([
			p1.lerp(p1 + n, f0), p2.lerp(p2 + n, f0), p2.lerp(p2 + n, f1), p1.lerp(p1 + n, f1),
		]), stripe_cols[i % 2])


func _draw_umbrella(base: Vector2, t: float) -> void:
	var top := base + Vector2(-13.0 + sin(t * 1.3) * 2.0 + params.wind * 5.0, -56.0)
	# shadow
	_draw_ellipse(base + Vector2(16, 5), 36.0, 7.0, Color(0.4, 0.3, 0.15, 0.22))
	draw_line(base, top + Vector2(0, 8), Color(0.55, 0.42, 0.28), 4.0, true)
	var center := top + Vector2(0, 6)
	var cols := [Color(0.96, 0.42, 0.32), Color(0.99, 0.97, 0.9)]
	var slices := 6
	for i in slices:
		var a0 := PI + PI * float(i) / float(slices)
		var a1 := PI + PI * float(i + 1) / float(slices)
		var pts := PackedVector2Array([center])
		for s_i in 4:
			var a := lerpf(a0, a1, float(s_i) / 3.0)
			pts.append(center + Vector2(cos(a) * 47.0, sin(a) * 23.0))
		draw_colored_polygon(pts, cols[i % 2])
	draw_colored_polygon(PackedVector2Array([
		top + Vector2(-6, -2), top + Vector2(6, -2), top + Vector2(0, -11),
	]), Color(0.9, 0.35, 0.28))


func _draw_particles() -> void:
	for p in _particles:
		var life_f := clampf(float(p["life"]) / maxf(float(p["max_life"]), 0.01), 0.0, 1.0)
		var pos: Vector2 = p["pos"]
		if int(p["kind"]) == 0:
			draw_circle(pos, float(p["r"]), Color(1, 1, 1, 0.9 * life_f + 0.1))
		else:
			var r := float(p["r"]) * (1.0 + (1.0 - life_f) * 1.6)
			draw_circle(pos, r, Color(1, 1, 1, 0.16 * life_f))


func _draw_guides(t: float) -> void:
	var coral := Color(0.95, 0.35, 0.28, 0.9)
	var ink := Color(0.08, 0.25, 0.32, 0.85)
	var surf_b := sim.surface_y_at(sim.break_x, t)
	_dashed_line(Vector2(sim.break_x, surf_b - 18.0), Vector2(sim.break_x, sim.ground_y(sim.break_x) + 10.0), coral, 3.0)
	if sim.crest_height_px > 5.0 and sim.phase != "gap":
		var c := sim.crest_point()
		_dashed_line(Vector2(28, c.y), Vector2(c.x, c.y), Color(1, 1, 1, 0.85), 2.5)
		draw_circle(c, 5.0, coral)
		if font != null:
			draw_string(font, Vector2(32, c.y - 10), "CREST", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.9))
	# shoreline marker
	_dashed_line(Vector2(sim.shoreline_x, sim.surface_y_base - 16.0), Vector2(sim.shoreline_x, sim.ground_y(sim.shoreline_x) + 12.0), ink, 2.5)
	# depth ticks at the break point
	var gx := sim.break_x + 36.0
	var gy := surf_b + 12.0
	var g_end := sim.ground_y(gx)
	draw_line(Vector2(gx, gy), Vector2(gx, g_end), ink, 2.0, true)
	var tick := gy
	while tick < g_end:
		draw_line(Vector2(gx - 6, tick), Vector2(gx + 6, tick), ink, 2.0, true)
		tick += 42.0
	if font != null:
		draw_string(font, Vector2(sim.break_x - 26, surf_b - 26), "BREAK", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, coral)
		draw_string(font, Vector2(sim.shoreline_x - 30, sim.surface_y_base - 26), "SHORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ink)
		draw_string(font, Vector2(gx + 10, gy + 4), "depth", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ink)


# ---------------------------------------------------------------------------
# Self-test (headless): godot --headless --path . -- --wave-self-test
# ---------------------------------------------------------------------------

func _run_self_test() -> int:
	var p := WaveParams.new()
	var s := WaveSim.new()
	s.setup(p)
	var seen: Dictionary = {}
	var monotonic := true
	var prev_crest := -1.0e9
	var prev_phase := ""
	for i in 60 * 240:
		s.update(1.0 / 60.0)
		seen[s.phase] = true
		if is_nan(s.crest_x) or is_inf(s.crest_x) or is_nan(s.crest_height_px) or is_nan(s.shoreline_x):
			print("WAVE_SELF_TEST FAIL non-finite state at step ", i)
			return 1
		if s.phase == "approach" and prev_phase == "approach" and s.crest_x < prev_crest - 0.01:
			monotonic = false
		prev_crest = s.crest_x
		prev_phase = s.phase
	var ok := seen.has("approach") and seen.has("breaking") and seen.has("whitewash") and seen.has("gap") \
		and s.wave_number >= 4 and monotonic and s.shoreline_x > 550.0 and s.shoreline_x < 1150.0
	# Sweep every preset for finite, sane state (extremes included).
	var presets_ok := true
	for preset_name in WaveParams.preset_names():
		var pp := WaveParams.new()
		pp.apply_preset(String(preset_name))
		var ss2 := WaveSim.new()
		ss2.setup(pp)
		for j in 900:
			ss2.update(1.0 / 60.0)
			if is_nan(ss2.crest_x) or is_inf(ss2.crest_x) or is_nan(ss2.surface_y_at(ss2.crest_x, ss2.time)):
				presets_ok = false
				print("WAVE_SELF_TEST preset '", preset_name, "' went non-finite at step ", j)
				break
	print("WAVE_SELF_TEST ", "PASS" if ok and presets_ok else "FAIL",
		" waves=", s.wave_number, " phases=", seen.keys(),
		" shoreline=", snappedi(s.shoreline_x, 1), " monotonic=", monotonic,
		" presets_ok=", presets_ok)
	return 0 if ok and presets_ok else 1
