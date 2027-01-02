class_name WaveSpectrum3D
extends RefCounted
## Directional wave spectrum + finite-depth wave physics.
##
## Deep-water components are generated from a JONSWAP-flavoured spectrum
## around the peak period: frequency gives wavenumber through the
## dispersion relation omega^2 = g*k (so period <-> wavelength <-> phase
## speed stay physically linked), phases/directions are seeded, and
## amplitudes are normalised so the significant height is Hs.
##
## Near shore the SAME formulas are evaluated in the water shader and
## here, so the CPU surface matches the rendered surface:
##   * phase warp   — integrate c_deep/c_local along the shore-normal so
##                    wavelengths compress as waves slow in shallow water
##   * shoaling     — Green's-law style amplification sqrt(cg_deep/cg)
##   * depth limit  — heights saturate at gamma*h (the breaking criterion)
##   * Stokes term  — crests sharpen / troughs flatten in shallow water
##   * wave groups  — a long modulation envelope for set waves
## Crest shape comes from Gerstner horizontal displacement per component.

const G := 9.81
## Scene-legibility scales (applied identically in CPU physics and the
## shader, so the surfer still rides the rendered surface): the whole
## ocean runs on a compressed clock so wavelengths fit the diorama,
## and amplitudes are exaggerated a little. The dispersion relation
## itself (period <-> wavelength <-> phase speed) is unchanged.
const TIME_SCALE := 0.62
const AMP_VIS := 1.35
const MAX_WAVES := 24
const N_MAIN := 14
const N_CHOP := 6

var params: OceanParams
var count: int = 0
var dir_x := PackedFloat32Array()
var dir_z := PackedFloat32Array()
var ks := PackedFloat32Array()
var amps := PackedFloat32Array()
var omegas := PackedFloat32Array()
var phases := PackedFloat32Array()
var qs := PackedFloat32Array()
var pitch_ws := PackedFloat32Array() ## per-component lip-pitch weight (misc.w in shader)

var hs: float = 1.9
var peak_period: float = 8.5
var peak_omega: float = 0.0
var peak_k: float = 0.0
var peak_length: float = 100.0
var main_dir := Vector2(0, 1)

var break_u: float = 60.0 ## offshore distance where Hs first hits gamma*h
var break_depth: float = 3.0

# One static map covers the rendered bay. Beyond 240 m the seabed
# has reached the offshore depth, so the phase extends linearly.
const COLS := 85
const ROWS := 161
const DX := 10.0
const DU := 1.5
const MAX_U := (ROWS - 1) * DU
var _propagation: Image
var _propagation_texture: ImageTexture
var _propagation_key: Array = []
var _offshore_rate := 1.0
var displacement_limit := 1.0

## Single-wave packet (params.single_wave): one crest travelling through
## travel space, its Gaussian envelope locked to its own sine peak so it
## shoals, pitches and collapses as a single wave. single_T is a whole
## number of peak periods, so the cycle wraps seamlessly. Envelope centre
## in travel space: s_c(t) = single_s0 + single_c * t.
var single_s0 := 0.0
var single_sigma := 1.0
var single_c := 1.0
var single_T := 0.0

var _group_kvec := Vector2.ZERO
var _group_omega: float = 0.0
var _group_phase: float = 0.0


func build(p: OceanParams) -> void:
	params = p
	hs = p.wave_height_m * AMP_VIS
	peak_period = p.swell_period_s
	peak_omega = TAU / (peak_period * TIME_SCALE)
	peak_k = peak_omega * peak_omega / G
	peak_length = TAU / peak_k
	main_dir = Vector2(sin(deg_to_rad(p.wave_direction_deg)), cos(deg_to_rad(p.wave_direction_deg)))

	var rng := RandomNumberGenerator.new()
	rng.seed = p.wave_seed * 7919 + 104729

	var dirs: Array[Vector2] = []
	var c_ks: Array[float] = []
	var c_oms: Array[float] = []
	var c_ph: Array[float] = []
	var raw_amps: Array[float] = []

	# Main swell: log-spaced frequencies around the peak, JONSWAP shape.
	var fp := peak_omega / TAU
	for i in N_MAIN:
		var t := float(i) / float(N_MAIN - 1)
		var ratio := exp(lerpf(log(0.58), log(1.70), t)) * (1.0 + (rng.randf() - 0.5) * 0.05)
		var f := fp * ratio
		var om := TAU * f
		var shape := pow(fp / f, 5.0) * exp(-1.25 * pow(fp / f, 4.0))
		shape *= 1.0 + 2.3 * exp(-pow(f - fp, 2.0) / (2.0 * pow(0.08 * fp, 2.0)))
		var spread_deg := rng.randf_range(-1.0, 1.0) * 17.0 * (1.15 - 0.35 * t)
		dirs.append(main_dir.rotated(deg_to_rad(spread_deg)))
		c_ks.append(om * om / G)
		c_oms.append(om)
		c_ph.append(rng.randf_range(0.0, TAU))
		raw_amps.append(sqrt(maxf(shape, 0.0)))
	# Normalise: Hs = 4*sqrt(sum(a^2)/2)  =>  scale = Hs / (2.828*sqrt(sum(raw^2)))
	var sum_sq := 0.0
	for a in raw_amps:
		sum_sq += a * a
	var scale_main := hs / (2.828427 * sqrt(maxf(sum_sq, 0.0001)))
	# Concentrate part of the swell variance at the peak. This gives
	# clean conditions long connected shoulders, with shorter, less
	# regular lines as onshore wind increases. Preserve total Hs.
	var peak := raw_amps.find(raw_amps.max())
	var ordered := lerpf(0.63, 0.12, smoothstep(-0.25, 0.95, p.wind))
	dirs[peak] = main_dir
	c_ks[peak] = peak_k
	c_oms[peak] = peak_omega
	var main_amps: Array[float] = []
	for i in N_MAIN:
		var variance := (1.0 - ordered) * raw_amps[i] * raw_amps[i]
		if i == peak:
			variance += ordered * sum_sq
		main_amps.append(sqrt(variance) * scale_main)

	# Wind chop: short components in the wind direction (onshore wind blows
	# with the swell, offshore wind blows against it).
	var wind_dir := main_dir if p.wind >= 0.0 else -main_dir
	var chop_amps: Array[float] = []
	var chop_raw: Array[float] = []
	for i in N_CHOP:
		var len_i := exp(lerpf(log(20.0), log(6.0), rng.randf()))
		var k_i := TAU / len_i
		dirs.append(wind_dir.rotated(rng.randf_range(-0.5, 0.5)))
		c_ks.append(k_i)
		c_oms.append(sqrt(G * k_i))
		c_ph.append(rng.randf_range(0.0, TAU))
		chop_raw.append(rng.randf_range(0.6, 1.3))
	var chop_sum := 0.0
	for a in chop_raw:
		chop_sum += a * a
	var hs_chop := hs * (0.03 + 0.20 * absf(p.wind)) * (0.75 + 0.25 * p.steepness_t())
	var scale_chop := hs_chop / (2.828427 * sqrt(maxf(chop_sum, 0.0001)))
	for a in chop_raw:
		chop_amps.append(a * scale_chop)

	var all_amps: Array[float] = []
	all_amps.append_array(main_amps)
	all_amps.append_array(chop_amps)

	count = all_amps.size()
	dir_x = PackedFloat32Array()
	dir_z = PackedFloat32Array()
	ks = PackedFloat32Array()
	amps = PackedFloat32Array()
	omegas = PackedFloat32Array()
	phases = PackedFloat32Array()
	qs = PackedFloat32Array()
	pitch_ws = PackedFloat32Array()
	var gerstner_steep := lerpf(0.35, 1.05, p.steepness_t())
	var max_main_amp := 0.001
	for a in main_amps:
		max_main_amp = maxf(max_main_amp, a)
	for i in count:
		var d: Vector2 = dirs[i]
		var a_i := all_amps[i]
		var k_i := c_ks[i]
		dir_x.append(d.x)
		dir_z.append(d.y)
		ks.append(k_i)
		amps.append(a_i)
		omegas.append(c_oms[i])
		phases.append(c_ph[i])
		# Tiny components must not move the sheet as far as the main swell.
		qs.append(minf(1.0, gerstner_steep / maxf(k_i * a_i * float(count), 0.000001)))
		# Pitch weight: big swell components carry the lip; chop barely pitches.
		pitch_ws.append((a_i / max_main_amp) * (1.0 if i < N_MAIN else 0.15))

	if p.single_wave:
		# One packet crest only: the peak component, amplitude keeping the
		# Hs variance convention (a = Hs_vis / sqrt(2)). Localisation comes
		# from _single_env in _scalars_at, locked to this crest's phase.
		count = 1
		dir_x = PackedFloat32Array([main_dir.x])
		dir_z = PackedFloat32Array([main_dir.y])
		ks = PackedFloat32Array([peak_k])
		amps = PackedFloat32Array([hs / sqrt(2.0)])
		omegas = PackedFloat32Array([peak_omega])
		phases = PackedFloat32Array([0.0])
		qs = PackedFloat32Array([minf(1.0, gerstner_steep / maxf(peak_k * hs / sqrt(2.0), 0.000001))])
		pitch_ws = PackedFloat32Array([1.0])

	# Wave-group envelope for set waves.
	# An oblique packet envelope makes successive sections of a
	# crest reach the breaking threshold at different times.
	_group_kvec = (main_dir * 0.45 + main_dir.orthogonal() * 0.28) * peak_k
	_group_omega = peak_omega * 0.225 # packets travel slower than individual crests
	_group_phase = rng.randf_range(0.0, TAU)

	displacement_limit = minf(2.1 * hs, 0.22 * peak_length)
	_build_propagation()
	if p.single_wave:
		_compute_single_cycle()
	break_u = break_u_at(0.0)
	break_depth = TerrainProfile.physics_depth_at(0.0, TerrainProfile.shore_z_at(0.0, p) - break_u, p)


func group_strength() -> float:
	return clampf((params.set_punch - 1.0) * 0.9, 0.0, 0.85)


func stokes_base() -> float:
	return 0.05 + 0.16 * params.steepness_t()


## Solve k*tanh(k*h) = omega²/g for the peak wave. The initial
## estimate approaches both the shallow and deep water limits.
func local_k(depth: float) -> float:
	var h := maxf(depth, 0.35)
	var k := peak_k / sqrt(tanh(peak_k * h))
	for i in 3:
		var th := tanh(k * h)
		k -= (k * th - peak_k) / (th + k * h * (1.0 - th * th))
	return k


func _shoal(depth: float, k: float) -> float:
	var x := 2.0 * k * maxf(depth, 0.35)
	var n := 1.0 if x > 20.0 else 1.0 + x / sinh(x)
	return clampf(sqrt(k / (peak_k * n)), 0.45, 2.4)


func shoal_factor(depth: float) -> float:
	return _shoal(depth, local_k(depth))


func hs_local(depth: float) -> float:
	return hs * shoal_factor(depth)


## Precompute travel distance and shoaling on fixed transects. Integrating
## from offshore keeps crests straight in deep water. A moving quadrature
## grid made the apparent wave speed change as samples crossed the bar.
func _build_propagation() -> void:
	var key := [peak_k, params.wave_seed, params.deep_depth_m, params.beach_slope,
		params.bar_position_m, params.sandbar_height, params.break_intensity]
	if key == _propagation_key:
		return
	_propagation_key = key
	_propagation = Image.create_empty(COLS, ROWS, false, Image.FORMAT_RGF)
	_offshore_rate = local_k(params.deep_depth_m) / peak_k
	for col in COLS:
		var x := (col - (COLS - 1) * 0.5) * DX
		var profile := TerrainProfile.transect(x, params)
		var previous := _offshore_rate
		var distance := MAX_U * _offshore_rate
		for row in range(ROWS - 1, -1, -1):
			var depth := TerrainProfile.transect_depth(row * DU, profile, params)
			var k := local_k(depth)
			var rate := minf(k / peak_k, 4.0)
			if row < ROWS - 1:
				distance -= 0.5 * DU * (rate + previous)
			_propagation.set_pixel(col, row, Color(distance, _shoal(depth, k), 0.0))
			previous = rate
	if _propagation_texture:
		_propagation_texture.update(_propagation)


## Manual bilinear sampling also works on WebGL devices without float filtering.
func _travel(u: float, x: float) -> Vector2:
	var col := clampf(x / DX + (COLS - 1) * 0.5, 0.0, COLS - 1)
	var row := clampf(u / DU, 0.0, ROWS - 1)
	var i := mini(int(col), COLS - 2)
	var j := mini(int(row), ROWS - 2)
	var a := _propagation.get_pixel(i, j).lerp(_propagation.get_pixel(i + 1, j), col - i)
	var b := _propagation.get_pixel(i, j + 1).lerp(_propagation.get_pixel(i + 1, j + 1), col - i)
	var v := a.lerp(b, row - j)
	return Vector2(v.r + maxf(u - MAX_U, 0.0) * _offshore_rate, v.g)


func _peak_coordinate(x: float, z: float) -> float:
	var shore := TerrainProfile.shore_z_at(x, params)
	return main_dir.dot(Vector2(x, shore * _offshore_rate - _travel(shore - z, x).x))


## Speed along the swell heading, measured from the same phase field as
## the visible waves. Account for oblique swell and the curved sandbar.
func phase_speed_at(x: float, z: float) -> float:
	var d := main_dir * 0.5
	var stretch := _peak_coordinate(x + d.x, z + d.y) - _peak_coordinate(x - d.x, z - d.y)
	return peak_omega / (peak_k * clampf(stretch, 0.8, 4.0))


func group_env_at(warped_pos: Vector2, t: float) -> float:
	var phase := _group_kvec.dot(warped_pos) - _group_omega * t + _group_phase
	var e := 0.5 + 0.5 * cos(phase)
	return clampf(1.0 + group_strength() * (e * e - 0.38), 0.5, 1.7)


func _compute_single_cycle() -> void:
	single_c = peak_omega / peak_k
	single_sigma = 0.62 * peak_length
	# Snap the start so the envelope centre sits exactly on a sine peak
	# (k*s0 = pi/2 + 2*pi*n), just offshore of the visible field.
	var s_raw := -205.0
	var n := roundf((peak_k * s_raw - PI * 0.5) / TAU)
	single_s0 = (PI * 0.5 + TAU * n) / peak_k
	var s_shore := _peak_coordinate(0.0, TerrainProfile.shore_z_at(0.0, params))
	var t_raw := (s_shore + 2.0 * single_sigma - single_s0) / single_c
	var t_sim := TAU / peak_omega
	single_T = maxf(ceili(t_raw / t_sim), 1) * t_sim


func _wrap_single_t(t: float) -> float:
	if params != null and params.single_wave and single_T > 0.0:
		return fposmod(t, single_T)
	return t


## Gaussian packet envelope in travel space, centred on the crest peak.
## Mirrored in water.gdshader sample_surface() via u_single.
func _single_env(wpos: Vector2, t: float) -> float:
	if params == null or not params.single_wave:
		return 1.0
	var te := _wrap_single_t(t)
	var d := (main_dir.dot(wpos) - (single_s0 + single_c * te)) / single_sigma
	return exp(-0.5 * d * d)


## -- Parametric surface ---------------------------------------------------
## The drawn surface is parametric: grid point (px, pz) maps to world
## P(px, pz) via Gerstner displacement + lip pitch/throw + swash clamp.
## Once a wave pitches, the surface folds (a tube), so a heightfield query
## is meaningless inside the barrel: height_at() inverse-solves the
## parametric map and picks the branch nearest a reference height (the
## surfer passes its current height, so it stays on the face it is riding
## even with lip overhead). All formulas mirror water.gdshader.

func _scalars_at(x: float, z: float, t: float) -> Dictionary:
	var shore := TerrainProfile.shore_z_at(x, params)
	var u := shore - z
	var depth := TerrainProfile.physics_depth_at(x, z, params)
	var travel := _travel(u, x)
	var shoal := travel.y
	var wpos := Vector2(x, shore * _offshore_rate - travel.x)
	var env := group_env_at(wpos, t) * _single_env(wpos, t)
	var hs_loc := hs * shoal * env
	var ratio := params.gamma() * maxf(depth, 0.3) / maxf(hs_loc, 0.01)
	var sat := 1.0 - TerrainProfile.ss(0.65, 1.25, ratio)
	# Dissipate the broken wave, retaining a small bore for runup.
	var limit := lerpf(1.0, minf(ratio, 1.0), sat)
	limit = maxf(limit, minf(1.0, 0.95 / hs_loc))
	var b := 0.0
	if depth > 0.05:
		b = hs_loc / (params.gamma() * maxf(depth, 0.35))
	# Lip pitch lives in a band around the breaking limit: it winds up as
	# the wave approaches gamma*h, then collapses into foam past ~1.4.
	var pitch_on := TerrainProfile.ss(0.5, 0.88, b) * (1.0 - 0.85 * TerrainProfile.ss(1.15, 1.6, b))
	pitch_on *= TerrainProfile.ss(1.2, 2.6, depth)
	return {
		"depth": depth, "shoal": shoal, "wpos": wpos,
		"env": env, "hs_loc": hs_loc, "limit": limit, "sat": sat,
		"b": b, "pitch_on": pitch_on, "shore": shore, "u": u,
	}


func _surface_point(px: float, pz: float, t: float, sc: Dictionary, full_y: bool = true) -> Vector3:
	t = _wrap_single_t(t)
	if count == 0:
		return Vector3(px, 0.0, pz)
	if sc.is_empty():
		sc = _scalars_at(px, pz, t)
	var wpos: Vector2 = sc["wpos"]
	var pitch_on: float = sc["pitch_on"]
	var q_gain := params.pitch_gain()
	var t_gain := params.throw_gain()
	var h_sum := 0.0
	var horiz_base := Vector2.ZERO
	var horiz_pitch := Vector2.ZERO
	for i in count:
		var phase := ks[i] * (dir_x[i] * wpos.x + dir_z[i] * wpos.y) - omegas[i] * t + phases[i]
		var sn := sin(phase)
		var cs := cos(phase)
		var a := amps[i]
		h_sum += a * sn
		var pw: float = pitch_ws[i] if i < pitch_ws.size() else 0.0
		# Q amplification near the limit: the crest leans forward over the
		# face (Gerstner pitching). Big components pitch most.
		horiz_base += Vector2(dir_x[i], dir_z[i]) * (qs[i] * a * cs)
		# Per-component Q lean (crest sharpening). The main lip throw is
		# applied once, below, from the summed surface crest factor so
		# the whole crest pitches as one sheet.
		horiz_pitch += Vector2(dir_x[i], dir_z[i]) * (qs[i] * a * cs * q_gain * pitch_on * pw)
	var total_scale: float = float(sc["shoal"]) * float(sc["limit"]) * float(sc["env"])
	var h := h_sum * total_scale
	# Crest factor of the summed surface (0 in troughs, ~1 at the crest
	# of the total wave). Throw + lip drop key off this, not per-component
	# phase, so components pitch together as one lip.
	var cf := clampf((h / maxf(float(sc["hs_loc"]), 0.05) + 0.09) / 0.52, 0.0, 1.0)
	var cf3 := cf * cf * cf
	var depth: float = sc["depth"]
	var shallow_t := 1.0 - TerrainProfile.ss(2.0, 14.0, depth)
	var stokes := stokes_base() * (0.35 + 0.65 * shallow_t)
	h += stokes * h * h / maxf(float(sc["hs_loc"]), 0.05)
	h -= pitch_on * cf3 * cf3 * cf * cf * t_gain * 0.012 * hs * total_scale
	# Tip drop: grows past the crest ((1-cf)^2, band-limited to the outer
	# lip) so the lip tip hooks down instead of extending flat.
	var tip_f := (1.0 - cf) * TerrainProfile.ss(0.32, 0.55, cf)
	h -= pitch_on * tip_f * tip_f * t_gain * 0.08 * hs * total_scale
	var sat: float = sc["sat"]
	# Saturation damps the base Gerstner motion in the collapsed
	# breaker, but only lightly damps the pitch/throw: folding the lip
	# IS the breaking, so saturation must not strangle it.
	var horiz := horiz_base * total_scale * (1.0 - 0.65 * sat) + horiz_pitch * total_scale * (1.0 - 0.25 * sat)
	# Lip throw: the pitched crest is shoved forward (propagation
	# direction) as one sheet, opening the tube over the face.
	horiz += main_dir * (t_gain * pitch_on * 0.28 * hs * cf3) * total_scale * (1.0 - 0.25 * sat)
	# Smoothly bound the entire displacement, including the pitched lip.
	horiz /= sqrt(1.0 + horiz.length_squared() / (displacement_limit * displacement_limit))
	# Horizontal motion dies out at the waterline (the sheet roots to sand).
	horiz *= 0.15 + 0.85 * TerrainProfile.ss(0.0, 3.0, depth)
	var wx := px + horiz.x
	var wz := pz + horiz.y
	if not full_y:
		return Vector3(wx, 0.0, wz)
	# Swash clamp: the sheet can never sink below the seabed. Near shore it
	# rides up the beach face and recedes — the waterline moves with the waves.
	var bed := TerrainProfile.seabed_elevation_at(wx, wz, params)
	var wy := maxf(h, bed + 0.15)
	return Vector3(wx, wy, wz)


## Raw parametric surface point for param-grid coords (px, pz). Mirrors the
## shader's displaced vertex; used by the inverse solves and self-test.
func surface_point_raw(px: float, pz: float, t: float) -> Vector3:
	return _surface_point(px, pz, t, {})


func _snap_param(p: Vector2, target: Vector2, t: float) -> Array:
	## Newton-solve param p so the displaced point lands on target (xz).
	## Returns [point, param, ok]. Needed inside folds where fixed-point
	## iteration diverges; the numeric 2x2 Jacobian handles the fold.
	var pt := _surface_point(p.x, p.y, t, {}, false)
	for it in 5:
		var delta := target - Vector2(pt.x, pt.z)
		if delta.length() < 0.01:
			break
		var e := 0.35
		var px1 := _surface_point(p.x + e, p.y, t, {}, false)
		var px0 := _surface_point(p.x - e, p.y, t, {}, false)
		var pz1 := _surface_point(p.x, p.y + e, t, {}, false)
		var pz0 := _surface_point(p.x, p.y - e, t, {}, false)
		var j00 := (px1.x - px0.x) / (2.0 * e)
		var j01 := (pz1.x - pz0.x) / (2.0 * e)
		var j10 := (px1.z - px0.z) / (2.0 * e)
		var j11 := (pz1.z - pz0.z) / (2.0 * e)
		var det := j00 * j11 - j01 * j10
		if absf(det) < 0.01:
			break
		var step := Vector2((j11 * delta.x - j01 * delta.y) / det, (-j10 * delta.x + j00 * delta.y) / det)
		if step.length() > 2.5:
			step = step.normalized() * 2.5
		p += step
		pt = _surface_point(p.x, p.y, t, {}, false)
	pt = _surface_point(p.x, p.y, t, {})
	return [pt, p, Vector2(pt.x, pt.z).distance_to(target) <= 0.35]


func _solve_branches(x: float, z: float, t: float) -> Array:
	var out: Array = []
	if count == 0:
		return out
	var sc0 := _scalars_at(x, z, t)
	var target := Vector2(x, z)
	if float(sc0["pitch_on"]) <= 0.25:
		# Open water: the map is a contraction, plain fixed-point converges.
		var p := target
		var pt := Vector3.ZERO
		for it in 4:
			pt = _surface_point(p.x, p.y, t, {})
			var delta := target - Vector2(pt.x, pt.z)
			p += delta
			if delta.length() < 0.01:
				break
		pt = _surface_point(p.x, p.y, t, {})
		if Vector2(pt.x, pt.z).distance_to(target) <= 0.2:
			out.append({"pt": pt, "param": p})
		return out
	# Pitching zone: the surface folds. Sweep the parametric line through
	# the target along propagation, then Newton-snap each candidate that
	# passes near it. The displacement bound guarantees every possible
	# branch lies within this radius, independent of the swell period.
	var w := displacement_limit + 0.5
	var steps := 2 * ceili(w / 0.7) + 1
	# Refine local minima of world-space error along the transect.
	# The first and last samples are eligible near the displacement bound.
	var previous := INF
	var current := INF
	for si in range(steps + 1):
		var next := INF
		if si < steps:
			var probe := target + main_dir * lerpf(-w, w, float(si) / (steps - 1))
			var world := _surface_point(probe.x, probe.y, t, {}, false)
			next = Vector2(world.x, world.z).distance_squared_to(target)
		var candidate := current <= previous and current <= next and current < 36.0
		previous = current
		current = next
		if not candidate:
			continue
		var p0 := target + main_dir * lerpf(-w, w, float(si - 1) / (steps - 1))
		var res := _snap_param(p0, target, t)
		if not res[2]:
			continue
		var pt: Vector3 = res[0]
		var dup := false
		for b in out:
			if absf((b["pt"] as Vector3).y - pt.y) < 0.12 or (b["param"] as Vector2).distance_to(res[1]) < 0.8:
				dup = true
				break
		if not dup:
			out.append({"pt": pt, "param": res[1]})
	return out

func _pick_branch(branches: Array, ref_y: float) -> Dictionary:
	var best: Dictionary = {}
	if is_inf(ref_y):
		if ref_y > 0.0:
			var best_y := -INF
			for b in branches:
				var pt: Vector3 = b["pt"]
				if pt.y > best_y:
					best_y = pt.y
					best = b
		else:
			var low_y := INF
			for b in branches:
				var pt2: Vector3 = b["pt"]
				if pt2.y < low_y:
					low_y = pt2.y
					best = b
		return best
	var best_d := INF
	for b in branches:
		var pt3: Vector3 = b["pt"]
		var d := absf(pt3.y - ref_y)
		if d < best_d:
			best_d = d
			best = b
	return best

## World-space surface height at (x, z, t) — identical math to the shader.
## Inverse-solves the parametric surface; pass ref_y (e.g. the surfer's
## current riding height) to stay on one branch inside a curling tube.
## Default ref_y picks the highest branch (crest/lip top).
func height_at(x: float, z: float, t: float, ref_y: float = INF) -> float:
	if count == 0:
		return 0.0
	for i in count:
		if is_nan(dir_x[i]) or is_nan(amps[i]):
			return 0.0
	var branches := _solve_branches(x, z, t)
	if branches.is_empty():
		return _surface_point(x, z, t, {}).y
	var chosen := _pick_branch(branches, ref_y)
	return (chosen["pt"] as Vector3).y


## Crest-normalised height 0..1 (trough..crest) for foam/gameplay logic.
func crest_norm_at(x: float, z: float, t: float) -> float:
	var sc := _scalars_at(x, z, t)
	var hs_loc: float = sc["hs_loc"]
	return clampf(height_at(x, z, t) / maxf(hs_loc, 0.01) * 0.5 + 0.5, 0.0, 1.0)


## Breaking index: >>1 means the depth-limited criterion is exceeded.
func break_index_at(x: float, z: float, t: float) -> float:
	return float(_scalars_at(x, z, t)["b"])


## One-shot surface query: height + normal + pitch + overhead/covered at a
## world point, branch chosen nearest ref_y. The surfer calls this once per
## physics substep instead of solving the surface three separate times.
func sample_at(x: float, z: float, t: float, ref_y: float = INF) -> Dictionary:
	var sc := _scalars_at(x, z, t)
	var out := {
		"height": 0.0, "normal": Vector3.UP, "pitch_on": float(sc["pitch_on"]),
		"overhead": 0.0, "covered": 0.0, "depth": float(sc["depth"]),
		"break_index": float(sc["b"]), "hs_local": float(sc["hs_loc"]),
	}
	if count == 0:
		return out
	var branches := _solve_branches(x, z, t)
	if branches.is_empty():
		out["height"] = _surface_point(x, z, t, {}).y
		return out
	var chosen := _pick_branch(branches, ref_y)
	var cpt: Vector3 = chosen["pt"]
	var param: Vector2 = chosen["param"]
	out["height"] = cpt.y
	var sc2 := _scalars_at(param.x, param.y, t)
	out["pitch_on"] = float(sc2["pitch_on"])
	var e := 0.5
	# Each neighbour needs its own warped position. Reusing sc2 freezes
	# every wave phase across the stencil and gives an always-flat normal.
	var px1 := surface_point_raw(param.x + e, param.y, t)
	var px0 := surface_point_raw(param.x - e, param.y, t)
	var pz1 := surface_point_raw(param.x, param.y + e, t)
	var pz0 := surface_point_raw(param.x, param.y - e, t)
	var ddx := (px1 - px0) / (2.0 * e)
	var ddz := (pz1 - pz0) / (2.0 * e)
	var cr := ddz.cross(ddx)
	var cl := cr.length()
	if cl >= 0.00001 and not is_nan(cl):
		out["normal"] = cr / cl
	var overhead := 0.0
	for b in branches:
		var by := (b["pt"] as Vector3).y
		if by > cpt.y + 0.05:
			overhead = maxf(overhead, by - cpt.y)
	out["overhead"] = overhead
	out["covered"] = clampf((overhead - 0.6) / 1.0, 0.0, 1.0)
	return out


## Parametric surface normal at a world point (branch chosen by ref_y).
func normal_at(x: float, z: float, t: float, ref_y: float = INF) -> Vector3:
	return sample_at(x, z, t, ref_y)["normal"]


func pitch_on_at(x: float, z: float, t: float) -> float:
	return float(_scalars_at(x, z, t)["pitch_on"])


## (pitch_on, overhead_clearance_m, covered_01) at a world point.
## Overhead clearance = how far the highest surface branch sits above the
## branch at ref_y — large values with pitch mean the point is under the
## lip, inside the tube. Default ref_y=-INF measures from the lowest
## branch (face base); the surfer passes its riding height.
func curl_at(x: float, z: float, t: float, ref_y: float = -INF) -> Vector3:
	var smp := sample_at(x, z, t, ref_y)
	return Vector3(float(smp["pitch_on"]), float(smp["overhead"]), float(smp["covered"]))

## Water thickness above the seabed (<= ~0 at the moving waterline / dry sand).
func thickness_at(x: float, z: float, t: float, ref_y: float = INF) -> float:
	return height_at(x, z, t, ref_y) - TerrainProfile.seabed_elevation_at(x, z, params)

## First depth-limit crossing from offshore. Use the same solve for
## the lineup, the guide and the depth reported in Wave Lab.
func break_u_at(x: float) -> float:
	var shore := TerrainProfile.shore_z_at(x, params)
	var gamma := params.gamma()
	var u := MAX_U
	while u >= 0.0:
		var depth := TerrainProfile.physics_depth_at(x, shore - u, params)
		if hs_local(depth) >= gamma * maxf(depth, 0.35):
			if u == MAX_U:
				return MAX_U
			var outer := u + 2.0
			for i in 8:
				var mid := (u + outer) * 0.5
				var h := TerrainProfile.physics_depth_at(x, shore - mid, params)
				if hs_local(h) >= gamma * maxf(h, 0.35):
					u = mid
				else:
					outer = mid
			return (u + outer) * 0.5
		u -= 2.0
	return 0.0


## Push spectrum + environment uniforms into the water shader.
## (u_time is set separately every frame from main.)
func apply_to_material(mat: ShaderMaterial, sun_dir: Vector3, sun_color: Color, sky_color: Color, deep_color: Color, shallow_color: Color) -> void:
	var waves := PackedVector4Array()
	var misc := PackedVector4Array()
	for i in count:
		waves.append(Vector4(dir_x[i], dir_z[i], ks[i], amps[i]))
		misc.append(Vector4(omegas[i], phases[i], qs[i], pitch_ws[i] if i < pitch_ws.size() else 0.0))
	while waves.size() < MAX_WAVES:
		waves.append(Vector4.ZERO)
		misc.append(Vector4.ZERO)
	mat.set_shader_parameter("u_waves", waves)
	mat.set_shader_parameter("u_wave_misc", misc)
	mat.set_shader_parameter("u_wave_count", count)
	mat.set_shader_parameter("u_hs", hs)
	if not _propagation_texture:
		_propagation_texture = ImageTexture.create_from_image(_propagation)
	mat.set_shader_parameter("u_propagation", _propagation_texture)
	mat.set_shader_parameter("u_grid", Vector3(DX, DU, _offshore_rate))
	mat.set_shader_parameter("u_displacement_limit", displacement_limit)
	mat.set_shader_parameter("u_gamma", params.gamma())
	mat.set_shader_parameter("u_stokes_base", stokes_base())
	mat.set_shader_parameter("u_pitch", Vector3(params.pitch_gain(), params.throw_gain() * 0.012, params.throw_gain()))
	mat.set_shader_parameter("u_tip_drop", params.throw_gain() * 0.08)
	mat.set_shader_parameter("u_main_dir", main_dir)
	mat.set_shader_parameter("u_foam_intensity", params.break_intensity)
	mat.set_shader_parameter("u_group", Vector4(_group_kvec.x, _group_kvec.y, _group_omega, _group_phase))
	mat.set_shader_parameter("u_group_strength", group_strength())
	mat.set_shader_parameter("u_single", Vector4(1.0 if params.single_wave else 0.0, single_s0, single_sigma, single_c))
	mat.set_shader_parameter("u_single_T", single_T)
	mat.set_shader_parameter("u_tide", params.tide)
	mat.set_shader_parameter("u_beach_slope", params.beach_slope)
	mat.set_shader_parameter("u_deep_depth", params.deep_depth_m)
	mat.set_shader_parameter("u_bar_position", params.bar_position_m)
	mat.set_shader_parameter("u_bar_height", params.sandbar_height)
	mat.set_shader_parameter("u_break_intensity", params.break_intensity)
	mat.set_shader_parameter("u_seed_phases", TerrainProfile.seed_phases(params))
	mat.set_shader_parameter("u_break_depth", maxf(break_depth, 0.8))
	mat.set_shader_parameter("u_wind_chop", absf(params.wind))
	mat.set_shader_parameter("u_sun_dir", sun_dir)
	mat.set_shader_parameter("u_sun_color", Vector3(sun_color.r, sun_color.g, sun_color.b))
	mat.set_shader_parameter("u_sky_color", Vector3(sky_color.r, sky_color.g, sky_color.b))
	mat.set_shader_parameter("u_deep_color", Vector3(deep_color.r, deep_color.g, deep_color.b))
	mat.set_shader_parameter("u_shallow_color", Vector3(shallow_color.r, shallow_color.g, shallow_color.b))
