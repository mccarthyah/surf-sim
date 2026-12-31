class_name TerrainProfile
extends RefCounted
## Procedural beach / seabed bathymetry — the bottom topography that real
## waves shoal, refract and break over.
##
## World convention (metres, Y up):
##   +Z = toward the beach (onshore), -Z = out to sea
##   shoreline (depth = 0) sits near z = shore_z_at(x), which breathes with
##   tide and curves along-shore into a bay with rocky points at the edges.
##
## physics_depth_at() is the canonical depth used by the wave physics AND
## mirrored in the water shader. elevation_at() adds small cosmetic
## ripples on top for the terrain mesh only.

const G := 9.81


static func ss(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func seed_phases(p: OceanParams) -> Vector3:
	var s := float(p.wave_seed)
	return Vector3(
		fposmod(s * 0.371, TAU),
		fposmod(s * 0.913 + 1.7, TAU),
		fposmod(s * 0.529 + 0.4, TAU),
	)


## Waterline (depth = 0) cross-shore position as a function of along-shore x.
static func shore_z_at(x: float, p: OceanParams) -> float:
	var ph := seed_phases(p)
	return p.tide * 14.0 \
		+ 16.0 * sin(x * 0.006 + ph.x) \
		+ 10.0 * sin(x * 0.017 + ph.y) \
		- 20.0 * ss(140.0, 260.0, absf(x))


## Canonical water depth (metres, >= 0 seaward of the waterline).
## = beach-face slope deepening into the offshore depth cap, minus a
## sandbar (shallows -> the break zone), plus a rip channel (deepens a
## narrow path back out to sea, so waves break less there).
static func physics_depth_at(x: float, z: float, p: OceanParams) -> float:
	var shore := shore_z_at(x, p)
	var u := shore - z ## metres offshore from the waterline
	if u <= 0.0:
		return 0.0
	return transect_depth(u, transect(x, p), p)


## Bar position, bar height and rip strength stay constant along one
## cross-shore transect. Reuse them when building the travel map.
static func transect(x: float, p: OceanParams) -> Vector3:
	var ph := seed_phases(p)
	var bar_pos := p.bar_position_m + 22.0 * sin(x * 0.011 + ph.z) + 10.0 * sin(x * 0.031 + ph.x)
	var bar_factor := 0.75 + 0.25 * sin(x * 0.009 + 1.3 + ph.y)
	var dx := x - 130.0 * sin(ph.z * 1.7)
	var rip_depth := 1.1 * (0.4 + 0.6 * p.break_intensity) * exp(-(dx * dx) / (2.0 * 18.0 * 18.0))
	return Vector3(bar_pos, p.sandbar_height * bar_factor, rip_depth)


static func transect_depth(u: float, profile: Vector3, p: OceanParams) -> float:
	if u <= 0.0:
		return 0.0
	var slope_rate := lerpf(0.030, 0.105, p.beach_slope)
	var depth := lerpf(slope_rate * u, p.deep_depth_m, ss(80.0, 240.0, u))
	var d_bar := u - profile.x
	depth -= profile.y * exp(-(d_bar * d_bar) / (2.0 * 22.0 * 22.0))
	var du := u - 55.0
	depth += profile.z * exp(-(du * du) / (2.0 * 28.0 * 28.0))
	# Keep the bar crest submerged: beyond 30 m offshore the bottom never
	# shallows above ~1.15 m (no awash sand smears through the surf zone).
	return maxf(depth, maxf(u * 0.004, lerpf(0.0, 1.15, ss(6.0, 55.0, u))))


## Terrain surface elevation (metres vs sea level y=0). Negative = seabed.
static func elevation_at(x: float, z: float, p: OceanParams) -> float:
	var ph := seed_phases(p)
	var shore := shore_z_at(x, p)
	var u := shore - z
	if u >= 0.0:
		var e := -physics_depth_at(x, z, p)
		var ripple := 0.10 * sin(x * 0.85 + z * 0.62 + ph.x) + 0.06 * sin(x * 0.23 - z * 0.41 + ph.y)
		# Fade ripples out at the waterline so the mesh shoreline exactly
		# matches the physics depth the waves/shader use (no dry bumps).
		e += ripple * exp(-maxf(-e, 0.0) * 0.12) * ss(0.25, 1.4, absf(e)) * ss(5.0, 8.0, absf(e))
		return e
	# Landward: beach face, then dune field, plus rocky headland uplift
	# toward the along-shore edges.
	var v := -u
	var face_rate := lerpf(0.055, 0.16, p.beach_slope)
	var e2: float
	if v < 22.0:
		e2 = face_rate * v
	else:
		e2 = face_rate * 22.0 + lerpf(2.0, 6.5, p.beach_slope) * ss(22.0, 80.0, v)
	var dune_mask := ss(18.0, 60.0, v)
	e2 += (sin(x * 0.045 + ph.y) * 0.6 + sin(x * 0.013 + v * 0.09 + ph.x) * 0.8) * dune_mask
	var head := ss(175.0, 265.0, absf(x))
	var dv := v - 14.0
	e2 += head * (7.0 * exp(-(dv * dv) / (2.0 * 32.0 * 32.0)) + 3.0 * ss(10.0, 60.0, v))
	return e2


## Physics-exact seabed elevation (no ripples/dune noise): -depth seaward
## of the waterline, beach-face rise landward. Shared by the wave model's
## swash clamp (CPU + shader) so the water sheet never sinks below sand
## and the waterline runs up/down the beach with the waves.
static func seabed_elevation_at(x: float, z: float, p: OceanParams) -> float:
	var shore := shore_z_at(x, p)
	var u := shore - z
	if u >= 0.0:
		return -physics_depth_at(x, z, p)
	var v := -u
	var face_rate := lerpf(0.055, 0.16, p.beach_slope)
	if v < 22.0:
		return face_rate * v
	return face_rate * 22.0 + lerpf(2.0, 6.5, p.beach_slope) * ss(22.0, 80.0, v)


static func normal_at(x: float, z: float, p: OceanParams, eps: float = 2.0) -> Vector3:
	var hx := elevation_at(x + eps, z, p) - elevation_at(x - eps, z, p)
	var hz := elevation_at(x, z + eps, p) - elevation_at(x, z - eps, p)
	return Vector3(-hx / (2.0 * eps), 1.0, -hz / (2.0 * eps)).normalized()


static func rip_x_at(p: OceanParams) -> float:
	return 130.0 * sin(seed_phases(p).z * 1.7)
