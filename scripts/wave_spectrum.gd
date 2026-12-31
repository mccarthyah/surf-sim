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
##   * phase warp   — integrate c_local/c_deep along the shore-normal so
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

var _group_kvec := Vector2.ZERO
var _group_omega: float = 0.0
var _group_phase: float = 0.0


static func _hash01(n: float) -> float:
	var s := sin(n * 127.1 + 311.7) * 43758.5453
	return s - floor(s)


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
	var main_amps: Array[float] = []
	for a in raw_amps:
		main_amps.append(a * scale_main)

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
		# GPU-Gems style: Q = steep / (k * A * N) per component.
		qs.append(gerstner_steep / maxf(k_i * a_i * float(count), 0.000001))
		# Pitch weight: big swell components carry the lip; chop barely pitches.
		pitch_ws.append((a_i / max_main_amp) * (1.0 if i < N_MAIN else 0.15))

	# Wave-group envelope for set waves.
	_group_kvec = main_dir * (peak_k * 0.45)
	_group_omega = peak_omega * 0.45
	_group_phase = rng.randf_range(0.0, TAU)

	_solve_break_at(0.0)


func group_strength() -> float:
	return clampf((params.set_punch - 1.0) * 0.9, 0.0, 0.85)


func stokes_base() -> float:
	return 0.05 + 0.16 * params.steepness_t()


## Green's-law shoaling factor for the peak component at this depth.
func shoal_factor(depth: float) -> float:
	if depth <= 0.05:
		return 1.0
	var h := maxf(depth, 0.35)
	var k := peak_k
	for i in 3:
		var th := tanh(k * h)
		if th < 0.01:
			th = 0.01
		k = peak_omega * peak_omega / (G * th)
	var c := peak_omega / maxf(k, 0.000001)
	var x := 2.0 * k * h
	var cg := 0.5 * c if x > 20.0 else 0.5 * c * (1.0 + x / sinh(x))
	var cg_deep := 0.5 * peak_omega / peak_k
	return clampf(sqrt(cg_deep / maxf(cg, 0.000001)), 0.45, 2.4)


func hs_local(depth: float) -> float:
	return hs * shoal_factor(depth)


## Depth-limit saturation: 1 in deep water, easing down as Hs approaches
## gamma*h (the wave can no longer stand taller than the water is deep).
func _limit_scale(depth: float, hs_loc: float) -> float:
	var limit := params.gamma() * maxf(depth, 0.3) / maxf(hs_loc, 0.01)
	var sat := 1.0 - TerrainProfile.ss(0.65, 1.25, limit)
	var capped := clampf(limit, 0.35, 1.0)
	return lerpf(1.0, capped, sat * 0.85)


func _warp_integrand(u: float, x: float) -> float:
	var shore := TerrainProfile.shore_z_at(x, params)
	var depth := TerrainProfile.physics_depth_at(x, shore - u, params)
	return 1.0 / maxf(sqrt(tanh(peak_k * maxf(depth, 0.02))), 0.33)


## Phase-warped offshore distance: integral of c_deep/c_local from the
## shoreline out to u. Wavelengths compress shoreward because the
## integrand rises above 1 in shallow water (waves slow down, crests
## bunch). Clamped to 3x compression at the waterline. (Mirrored in shader.)
func warp_offshore(u: float, x: float) -> float:
	if u <= 0.0:
		return 0.0
	var steps := 6
	var sum := 0.0
	var prev_u := 0.0
	var prev_f := _warp_integrand(0.0, x)
	for i in range(1, steps + 1):
		var uu := u * float(i) / float(steps)
		var f := _warp_integrand(uu, x)
		sum += (prev_f + f) * 0.5 * (uu - prev_u)
		prev_u = uu
		prev_f = f
	return sum


func group_env_at(warped_pos: Vector2, t: float) -> float:
	var phase := _group_kvec.dot(warped_pos) - _group_omega * t + _group_phase
	var e := 0.5 + 0.5 * cos(phase)
	return clampf(1.0 + group_strength() * (e * e - 0.38), 0.5, 1.7)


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
	var shoal := shoal_factor(depth)
	var warp_u := warp_offshore(u, x) if u > 0.0 else 0.0
	var wpos := Vector2(x, shore - warp_u)
	var env := group_env_at(wpos, t)
	var hs_loc := hs * shoal * env
	var limit := _limit_scale(depth, hs_loc)
	var sat := 1.0 - TerrainProfile.ss(0.65, 1.25, params.gamma() * maxf(depth, 0.3) / maxf(hs_loc, 0.01))
	var b := 0.0
	if depth > 0.05:
		b = hs_loc / (params.gamma() * maxf(depth, 0.35))
	# Lip pitch lives in a band around the breaking limit: it winds up as
	# the wave approaches gamma*h, then collapses into foam past ~1.4.
	var pitch_on := TerrainProfile.ss(0.5, 0.88, b) * (1.0 - 0.85 * TerrainProfile.ss(1.15, 1.6, b))
	pitch_on *= TerrainProfile.ss(1.2, 2.6, depth)
	return {
		"depth": depth, "shoal": shoal, "warp_u": warp_u, "wpos": wpos,
		"env": env, "hs_loc": hs_loc, "limit": limit, "sat": sat,
		"b": b, "pitch_on": pitch_on, "shore": shore, "u": u,
	}


func _surface_point(px: float, pz: float, t: float, sc: Dictionary, full_y: bool = true) -> Vector3:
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
	var cf := clampf((h / maxf(float(sc["hs_loc"]), 0.05) + 0.10) / 0.60, 0.0, 1.0)
	var cf3 := cf * cf * cf
	var depth: float = sc["depth"]
	var shallow_t := 1.0 - TerrainProfile.ss(2.0, 14.0, depth)
	var stokes := stokes_base() * (0.35 + 0.65 * shallow_t)
	h += stokes * h * absf(h) / maxf(float(sc["hs_loc"]), 0.05)
	h -= pitch_on * cf3 * cf3 * cf * cf * t_gain * 0.012 * float(sc["hs_loc"]) * total_scale
	var sat: float = sc["sat"]
	# Saturation damps the base Gerstner motion in the collapsed
	# breaker, but only lightly damps the pitch/throw: folding the lip
	# IS the breaking, so saturation must not strangle it.
	var horiz := horiz_base * total_scale * (1.0 - 0.65 * sat) + horiz_pitch * total_scale * (1.0 - 0.25 * sat)
	# Lip throw: the pitched crest is shoved forward (propagation
	# direction) as one sheet, opening the tube over the face.
	horiz += main_dir * (t_gain * pitch_on * 0.28 * float(sc["hs_loc"]) * cf3) * total_scale * (1.0 - 0.25 * sat)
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
	# passes near it and collect the distinct branches. The sweep must span
	# the maximum horizontal displacement (sheets crossing the target can
	# originate ~0.3L away in param space on heavy waves), so candidates
	# are greedily thinned to the 8 best-separated nearest ones to bound
	# the Newton cost.
	var w: float = maxf(peak_length * 0.28, 8.0)
	var steps := 45
	var samples: Array = [] ## [sd, world_dist, param] for every sweep sample
	for si in steps:
		var sd := lerpf(-w, w, float(si) / float(steps - 1))
		var p0 := target + main_dir * sd
		var pt0 := _surface_point(p0.x, p0.y, t, {}, false)
		var dd := Vector2(pt0.x, pt0.z).distance_to(target)
		samples.append([sd, dd, p0])
	# Sheet crossings appear as local minima of world distance along the
	# sweep. Snap each local minimum (nearest first, capped) — robust
	# even where the sweep image hovers near the target across a fold.
	var cand: Array = []
	var global_i := 0
	for i in samples.size():
		if float(samples[i][1]) < float(samples[global_i][1]):
			global_i = i
	for i in samples.size():
		var dd2: float = float(samples[i][1])
		if dd2 > 6.0:
			continue
		var is_min := true
		if i > 0 and float(samples[i - 1][1]) < dd2:
			is_min = false
		if i < samples.size() - 1 and float(samples[i + 1][1]) < dd2:
			is_min = false
		if is_min or i == global_i:
			cand.append(samples[i])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) < float(b[1]))
	var picked: Array = []
	for r in cand:
		picked.append(r[2])
		if picked.size() >= 8:
			break
	for p0 in picked:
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
	var depth := TerrainProfile.physics_depth_at(x, z, params)
	if depth <= 0.05:
		return 0.0
	var shore := TerrainProfile.shore_z_at(x, params)
	var warp_u := warp_offshore(shore - z, x) if z < shore else 0.0
	var env := group_env_at(Vector2(x, shore - warp_u), t)
	var hs_loc := hs * shoal_factor(depth) * env
	return hs_loc / (params.gamma() * maxf(depth, 0.35))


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

## First depth-limit crossing walking in from deep water at along-shore x.
func _solve_break_at(x: float) -> void:
	break_u = 0.0
	break_depth = 0.0
	var prev_u := 280.0
	var prev_over := false
	var u := 280.0
	while u >= 0.0:
		var z := TerrainProfile.shore_z_at(x, params) - u
		var depth := TerrainProfile.physics_depth_at(x, z, params)
		var over := hs_local(depth) >= params.gamma() * maxf(depth, 0.35)
		if over and not prev_over and u < 279.0:
			var f := clampf((u - prev_u) / 4.0, 0.0, 1.0)
			break_u = lerpf(prev_u, u, f)
			break_depth = depth
			return
		prev_over = over
		prev_u = u
		u -= 2.0
	break_u = 0.0
	break_depth = 0.0


## Offshore distance where the breaker trips at along-shore x (for guides).
func break_u_at(x: float) -> float:
	var prev_over := false
	var u := 260.0
	while u >= 0.0:
		var z := TerrainProfile.shore_z_at(x, params) - u
		var depth := TerrainProfile.physics_depth_at(x, z, params)
		var over := hs_local(depth) >= params.gamma() * maxf(depth, 0.35)
		if over and not prev_over and u < 259.0:
			return u
		prev_over = over
		u -= 4.0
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
	mat.set_shader_parameter("u_peak_k", peak_k)
	mat.set_shader_parameter("u_peak_omega", peak_omega)
	mat.set_shader_parameter("u_gamma", params.gamma())
	mat.set_shader_parameter("u_stokes_base", stokes_base())
	mat.set_shader_parameter("u_pitch", Vector3(params.pitch_gain(), params.throw_gain() * 0.012, params.throw_gain()))
	mat.set_shader_parameter("u_main_dir", main_dir)
	mat.set_shader_parameter("u_foam_intensity", params.break_intensity)
	mat.set_shader_parameter("u_group", Vector4(_group_kvec.x, _group_kvec.y, _group_omega, _group_phase))
	mat.set_shader_parameter("u_group_strength", group_strength())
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
