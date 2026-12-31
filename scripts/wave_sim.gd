class_name WaveSim
extends RefCounted
## Pure wave-train simulation: no drawing, no nodes.
##
## Coordinate space is the 1280x720 cartoon diorama the renderer draws in
## (see main.gd). One "hero wave" is tracked through its life cycle:
##
##   approach -> breaking -> whitewash -> gap -> approach -> ...
##
## while the beach profile (ground_y) and the shoreline are derived from the
## tide / slope parameters every frame, so dragging those sliders reshapes
## the shore, the break point and the wash-up live.

const WORLD_W := 1280.0
const WORLD_H := 720.0
const SPAWN_X := -180.0
const SET_EVERY := 3 ## every Nth wave is a "set wave"

var params: WaveParams

var time: float = 0.0
var phase: String = "approach" ## approach | breaking | whitewash | gap
var phase_time: float = 0.0
var wave_number: int = 0
var is_set_wave: bool = false

# Hero wave state (pixels, in world space)
var crest_x: float = SPAWN_X
var crest_height_px: float = 0.0
var height_factor: float = 0.0 ## shoaling x decay envelope, 0..1
var approach_progress: float = 0.0
var break_progress: float = 0.0
var foam_amount: float = 0.0 ## 0..1
var lip_curl: float = 0.0 ## current lip overhang, dimensionless
var lip_len_px: float = 0.0
var lip_drop_px: float = 0.0
var whitewash_front_x: float = 0.0
var whitewash_start_x: float = 0.0
var whitewash_progress: float = 0.0
var wash_t: float = 0.0 ## 0..1 how far the wash has run up the beach

# Derived environment (recomputed each update)
var surface_y_base: float = 352.0
var shoreline_x: float = 780.0
var break_x: float = 450.0


static func ss(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func setup(p: WaveParams) -> void:
	params = p
	time = 0.0
	wave_number = 0
	_begin_wave()
	_refresh_environment()


func _begin_wave() -> void:
	wave_number += 1
	is_set_wave = (wave_number % SET_EVERY) == 1
	phase = "approach"
	phase_time = 0.0
	approach_progress = 0.0
	break_progress = 0.0
	foam_amount = 0.0
	lip_curl = 0.0
	height_factor = 0.0
	crest_x = SPAWN_X
	whitewash_front_x = SPAWN_X
	whitewash_start_x = SPAWN_X
	whitewash_progress = 0.0
	wash_t = 0.0


# --------------------------------------------------------------------------
# Environment: surface level, beach profile, shoreline, break point
# --------------------------------------------------------------------------

func _refresh_environment() -> void:
	surface_y_base = 352.0 - params.tide * 16.0
	shoreline_x = _solve_shoreline()
	var break_t := params.effective_break_t()
	break_x = lerpf(170.0, shoreline_x - 120.0, break_t)
	break_x = clampf(break_x, 150.0, shoreline_x - 70.0)


## The ground/shore profile the renderer fills. Monotonic: deep seabed at the
## left, rising through the shallows, crossing the surface at the shoreline,
## then continuing up the dry beach face to the dune at the right edge.
## Control points are anchored to the *solved* shoreline estimate so the
## profile stays coherent while tide/slope sliders move.
func ground_y(x: float) -> float:
	var shore := lerpf(845.0, 715.0, params.beach_slope) - params.tide * 45.0
	var surf := 352.0 - params.tide * 16.0
	var rise_dry := lerpf(46.0, 96.0, params.beach_slope)
	var dune_rise := lerpf(30.0, 135.0, params.beach_slope)
	var pts: Array[Vector2] = [
		Vector2(0.0, 716.0),
		Vector2(330.0, 704.0),
		Vector2(shore - 175.0, surf + 138.0),
		Vector2(shore, surf + 2.0),
		Vector2(shore + 150.0, surf + 2.0 - rise_dry),
		Vector2(WORLD_W, surf + 2.0 - rise_dry - dune_rise),
	]
	if x <= pts[0].x:
		return pts[0].y
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		if x <= b.x:
			var t := clampf((x - a.x) / maxf(b.x - a.x, 0.001), 0.0, 1.0)
			var e := t * t * (3.0 - 2.0 * t) ## smoothstep between control points
			## ease only mildly: keep the beach face fairly straight
			return lerpf(a.y, b.y, lerpf(t, e, 0.45))
	return pts[pts.size() - 1].y


func _solve_shoreline() -> float:
	var surf := 352.0 - params.tide * 16.0
	var x := 380.0
	while x < WORLD_W:
		if ground_y(x) <= surf:
			return x
		x += 4.0
	return WORLD_W - 20.0


func wash_reach_x() -> float:
	## How far up the dry beach the wash tongue gets. Gentle slopes let the
	## wash run further (visually); tide height adds a little run-up.
	var reach := lerpf(150.0, 70.0, params.beach_slope) + params.tide * 22.0
	return shoreline_x + wash_t * reach


# --------------------------------------------------------------------------
# Hero wave geometry (shared by renderer + particles via main)
# --------------------------------------------------------------------------

func back_width_px() -> float:
	return lerpf(210.0, 470.0, params.length_t())


func face_width_px() -> float:
	var w := lerpf(240.0, 470.0, params.length_t()) * lerpf(0.44, 0.2, params.steepness_t())
	if phase == "breaking":
		w *= 1.0 - 0.22 * break_progress * clampf(params.lip_curl_max(), 0.0, 1.0)
	return maxf(w, 34.0)


func target_height_m() -> float:
	var h := params.wave_height_m
	if is_set_wave:
		h *= params.set_punch
	return h


func _compute_crest_height() -> void:
	var target_px := clampf(target_height_m() * 54.0, 12.0, 215.0)
	if phase == "approach":
		var shoal := lerpf(0.3, 1.0, ss(0.05, 0.95, approach_progress))
		height_factor = shoal
	elif phase == "breaking":
		height_factor = lerpf(1.0, 0.4, ss(0.0, 1.0, break_progress))
	elif phase == "whitewash":
		height_factor = lerpf(0.4, 0.12, whitewash_progress)
	else:
		height_factor = 0.0
	crest_height_px = target_px * height_factor


func crest_point() -> Vector2:
	return Vector2(crest_x, surface_y_base - crest_height_px)


func lip_tip() -> Vector2:
	var c := crest_point()
	return c + Vector2(lip_len_px, lip_drop_px)


## Height (px above the still-water surface) of the hero wave at world x.
func hero_profile(x: float) -> float:
	if phase == "gap" or crest_height_px <= 0.5:
		return 0.0
	var h := crest_height_px
	var back := back_width_px()
	var face := face_width_px()
	if x < crest_x:
		var d := (crest_x - x) / back
		if d >= 1.0:
			return 0.0
		return h * (0.5 + 0.5 * cos(d * PI))
	var d2 := (x - crest_x) / face
	var face_h := 0.0
	if d2 < 1.0:
		face_h = h * pow(1.0 - d2, 1.35)
	## trough dip just in front of the face
	var trough_x := crest_x + face * 1.12
	var trough_w := maxf(face * 0.35, 12.0)
	var tt := (x - trough_x) / trough_w
	face_h -= h * 0.1 * exp(-tt * tt)
	return face_h


func whitewash_profile(x: float) -> float:
	if phase != "whitewash":
		return 0.0
	var h := crest_height_px * 0.55 * (1.0 - whitewash_progress * 0.45)
	var width := 190.0
	var d := (whitewash_front_x - x) / width
	if d < 0.0:
		## bumpy little front just ahead of the front position
		var ahead := (x - whitewash_front_x) / 46.0
		if ahead >= 1.0:
			return 0.0
		return h * 0.55 * (0.5 + 0.5 * cos(ahead * PI))
	if d >= 1.0:
		return 0.0
	return h * (0.5 + 0.5 * cos(d * PI)) * 0.8


## Full rendered surface height at world x, including wind chop.
func surface_y_at(x: float, t: float) -> float:
	var chop_factor := 0.55 + absf(params.wind) * 1.15
	if params.wind > 0.25:
		chop_factor += (params.wind - 0.25) * 0.7 ## onshore chop rides up the face
	var y := surface_y_base
	y -= sin(x * 0.016 - t * 1.8) * 2.0 * chop_factor
	y -= sin(x * 0.043 + t * 2.7) * 1.15 * chop_factor
	y -= hero_profile(x)
	y -= whitewash_profile(x)
	return y


# --------------------------------------------------------------------------
# Timeline
# --------------------------------------------------------------------------

func update(delta: float) -> void:
	if params == null:
		return
	var dt := delta * params.sim_speed
	time += dt
	phase_time += dt
	_refresh_environment()

	match phase:
		"approach":
			var dur := params.travel_duration_s()
			approach_progress = clampf(phase_time / dur, 0.0, 1.0)
			crest_x = lerpf(SPAWN_X, break_x, approach_progress)
			## the wave stands up and starts to feather just before it trips
			var peaking := ss(0.72, 1.0, approach_progress)
			lip_curl = peaking * 0.28 * params.lip_curl_max()
			foam_amount = ss(0.86, 1.0, approach_progress) * 0.3 * params.break_intensity
			if phase_time >= dur:
				phase = "breaking"
				phase_time = 0.0
				break_progress = 0.0
		"breaking":
			var dur2 := params.break_duration_s()
			break_progress = clampf(phase_time / dur2, 0.0, 1.0)
			var travel := lerpf(115.0, 55.0, clampf(params.lip_curl_max(), 0.0, 1.2))
			crest_x = break_x + break_progress * travel * (0.5 + params.break_intensity * 0.6)
			var throw_curve := sin(break_progress * PI * 0.92)
			lip_curl = maxf(0.28 * params.lip_curl_max() * (1.0 - break_progress), params.lip_curl_max() * throw_curve)
			foam_amount = clampf(break_progress * 1.5, 0.0, 1.0) * (0.4 + 0.6 * params.break_intensity)
			if phase_time >= dur2:
				phase = "whitewash"
				phase_time = 0.0
				whitewash_progress = 0.0
				whitewash_start_x = crest_x
				whitewash_front_x = crest_x
		"whitewash":
			var dur3 := params.whitewash_duration_s()
			whitewash_progress = clampf(phase_time / dur3, 0.0, 1.0)
			var eased := 1.0 - pow(1.0 - whitewash_progress, 2.0)
			whitewash_front_x = lerpf(whitewash_start_x, shoreline_x + 24.0, eased)
			crest_x = whitewash_start_x + whitewash_progress * 30.0
			foam_amount = lerpf(0.85, 0.3, whitewash_progress) * (0.5 + 0.5 * params.break_intensity)
			lip_curl = lerpf(lip_curl, 0.0, clampf(dt * 3.0, 0.0, 1.0))
			wash_t = ss(0.5, 0.88, whitewash_progress)
			if phase_time >= dur3:
				phase = "gap"
				phase_time = 0.0
		"gap":
			foam_amount = lerpf(foam_amount, 0.0, clampf(dt * 1.5, 0.0, 1.0))
			lip_curl = 0.0
			wash_t = clampf(1.0 - phase_time / maxf(params.gap_duration_s() * 0.7, 0.01), 0.0, 1.0) * 0.85
			if phase_time >= params.gap_duration_s():
				_begin_wave()
				_refresh_environment()

	_compute_crest_height()
	var curl_norm := clampf(lip_curl, 0.0, 1.4)
	lip_len_px = face_width_px() * 0.34 * curl_norm
	lip_drop_px = crest_height_px * 0.42 * curl_norm


func phase_label() -> String:
	match phase:
		"approach":
			return "Approaching"
		"breaking":
			return "BREAKING"
		"whitewash":
			return "Whitewash"
		"gap":
			return "Lull — next set coming"
	return phase


## Peak height of the current wave in metres (for the read-out).
func display_height_m() -> float:
	if phase == "gap":
		return 0.0
	return target_height_m() * height_factor
