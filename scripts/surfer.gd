class_name Surfer3D
extends Node3D
## A simple board + rider whose motion is constrained to the physics
## surface from WaveSpectrum3D: paddling thrust, gravity down the wave
## face, planing drag when riding, whitewash push in the surf zone,
## hops, and wipeouts when the depth-limited breaker collapses on them.

var params: OceanParams
var spectrum: WaveSpectrum3D

var pos := Vector3.ZERO ## board centre (x,z meaningful; y set from surface)
var vel := Vector2.ZERO ## world xz velocity m/s
var airborne: bool = false
var air_y: float = 0.0
var air_vy: float = 0.0
var wiped_out: bool = false
var wipe_timer: float = 0.0
var ride_factor: float = 0.0 ## smoothed 0 paddling .. 1 riding
var stroke_phase: float = 0.0
var state_label: String = "Paddling"
var last_h: float = 0.0 ## surface height last step (branch reference inside tubes)
var barrel_time: float = 0.0 ## continuous seconds spent covered by the lip
var clamp_timer: float = 0.0 ## stall-in-barrel timer before the lip clamps down
var covered_now: bool = false

# Controls are relative to the swell. Positive X turns the board right.
const PADDLE_SPEED := 2.8
var riding := false
var grounded := false
var can_catch := false
var can_hop := false
var ride_distance := 0.0
var ride_time := 0.0
var best_distance := 0.0
var wave_count := 0
var _bank := 0.0
var _crouch := 0.0
var _catch_time := 0.0
var _stall_time := 0.0
var _coast_time := 0.0
var _air_height := 0.0
var _normal := Vector3.UP

var _person: Node3D
var _thigh_f: MeshInstance3D
var _shin_f: MeshInstance3D
var _thigh_b: MeshInstance3D
var _shin_b: MeshInstance3D
var _shoulders: MeshInstance3D
var _torso: MeshInstance3D
var _neck: MeshInstance3D
var _uarm_f: MeshInstance3D
var _forearm_f: MeshInstance3D
var _uarm_b: MeshInstance3D
var _forearm_b: MeshInstance3D
var _pelvis_mesh: MeshInstance3D
var _head_mesh: MeshInstance3D
var _hair_mesh: MeshInstance3D
var _hand_f: MeshInstance3D
var _hand_b: MeshInstance3D
var _foot_f: MeshInstance3D
var _foot_b: MeshInstance3D
var _wake: CPUParticles3D


static func _mat(color: Color, rough: float = 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	return m


func setup(p: OceanParams, spec: WaveSpectrum3D, start_pos: Vector3) -> void:
	params = p
	spectrum = spec
	pos = start_pos
	vel = Vector2.ZERO
	_build_visuals()


func _build_visuals() -> void:
	# Board: flattened, elongated sphere + deck stripe. Node origin is
	# the waterline; the deck top sits at ~y=0.09-0.10 where feet plant.
	var board := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	sm.radial_segments = 20
	sm.rings = 10
	board.mesh = sm
	board.scale = Vector3(0.62, 0.14, 2.9)
	board.position = Vector3(0, 0.02, 0)
	board.material_override = _mat(Color(0.94, 0.22, 0.1), 0.5)
	add_child(board)
	var stripe := MeshInstance3D.new()
	var sb := BoxMesh.new()
	sb.size = Vector3(0.14, 0.02, 2.3)
	stripe.mesh = sb
	stripe.position = Vector3(0, 0.085, 0)
	stripe.material_override = _mat(Color(1.0, 0.95, 0.8), 0.5)
	add_child(stripe)

	_person = Node3D.new()
	add_child(_person)
	var skin := _mat(Color(0.76, 0.43, 0.26), 0.7)
	var shirt := _mat(Color(0.03, 0.38, 0.51), 0.8)
	var shorts := _mat(Color(0.16, 0.24, 0.32), 0.85)

	# Limbs are capsule meshes stretched joint-to-joint every frame
	# (see _refresh_visual), so the feet stay planted on the deck in
	# every pose: prone paddling, pop-up, crouched stance.
	_thigh_f = _limb(0.09, shorts)
	_shin_f = _limb(0.062, skin)
	_thigh_b = _limb(0.09, shorts)
	_shin_b = _limb(0.062, skin)
	_torso = _limb(0.165, shirt)
	_shoulders = _limb(0.115, shirt)
	_neck = _limb(0.055, skin)
	_uarm_f = _limb(0.055, skin)
	_forearm_f = _limb(0.047, skin)
	_uarm_b = _limb(0.055, skin)
	_forearm_b = _limb(0.047, skin)
	_pelvis_mesh = MeshInstance3D.new()
	var psm := SphereMesh.new()
	psm.radius = 0.5
	psm.height = 1.0
	psm.radial_segments = 14
	psm.rings = 8
	_pelvis_mesh.mesh = psm
	_pelvis_mesh.material_override = shorts
	_person.add_child(_pelvis_mesh)
	_head_mesh = MeshInstance3D.new()
	var hsm := SphereMesh.new()
	hsm.radius = 0.16
	hsm.height = 0.32
	hsm.radial_segments = 14
	hsm.rings = 8
	_head_mesh.mesh = hsm
	_head_mesh.material_override = skin
	_person.add_child(_head_mesh)
	_hair_mesh = MeshInstance3D.new()
	_hair_mesh.mesh = hsm
	_hair_mesh.material_override = _mat(Color(0.25, 0.16, 0.1), 0.9)
	_person.add_child(_hair_mesh)
	_hand_f = _ball(0.11, skin)
	_hand_b = _ball(0.11, skin)
	_foot_f = _foot_mesh(skin)
	_foot_b = _foot_mesh(skin)

	# Wake spray while riding.
	_wake = CPUParticles3D.new()
	_wake.amount = 80
	_wake.lifetime = 0.55
	_wake.emitting = false
	_wake.local_coords = false
	# CPUParticles3D takes direct properties (no process material).
	_wake.direction = Vector3(0, 0.4, 1)
	_wake.spread = 28.0
	_wake.initial_velocity_min = 1.5
	_wake.initial_velocity_max = 3.5
	_wake.gravity = Vector3(0, -9.0, 0)
	_wake.scale_amount_min = 0.025
	_wake.scale_amount_max = 0.08
	_wake.color = Color(1, 1, 1, 0.75)
	var dm := SphereMesh.new()
	dm.radius = 0.5
	dm.height = 1.0
	dm.radial_segments = 6
	dm.rings = 3
	_wake.mesh = dm
	_wake.position = Vector3(0, 0.1, 1.1)
	add_child(_wake)


func _limb(r: float, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = r
	cap.height = 1.0
	cap.radial_segments = 10
	cap.rings = 4
	m.mesh = cap
	m.material_override = mat
	_person.add_child(m)
	return m


func _ball(diam: float, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = diam * 0.5
	s.height = diam
	s.radial_segments = 10
	s.rings = 6
	m.mesh = s
	m.material_override = mat
	_person.add_child(m)
	return m


func _foot_mesh(mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.27, 0.06, 0.11)
	m.mesh = b
	m.material_override = mat
	_person.add_child(m)
	return m


func _place_limb(mesh: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	## Stretch the unit capsule between joints a and b (board space).
	var d := b - a
	var len := d.length()
	if len < 0.001:
		mesh.visible = false
		return
	mesh.visible = true
	var y := d / len
	var helper := Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.BACK
	var x := (helper - y * helper.dot(y)).normalized()
	var z := x.cross(y)
	mesh.transform = Transform3D(Basis(x, y * len, z), (a + b) * 0.5)


func _place_foot(mesh: MeshInstance3D, p: Vector3, fwd: Vector3) -> void:
	var x := fwd.normalized()
	var y := Vector3.UP
	var z := x.cross(y).normalized()
	x = y.cross(z).normalized()
	mesh.transform = Transform3D(Basis(x, y, z), p)


func _prone_joints() -> Dictionary:
	## Paddling pose: body stretched along the board, head to the nose.
	var j := {}
	j["foot_f"] = Vector3(-0.10, 0.17, 1.02)
	j["foot_b"] = Vector3(0.10, 0.17, 1.05)
	j["knee_f"] = Vector3(-0.11, 0.21, 0.62)
	j["knee_b"] = Vector3(0.11, 0.21, 0.65)
	j["hip_f"] = Vector3(-0.10, 0.29, 0.24)
	j["hip_b"] = Vector3(0.10, 0.29, 0.27)
	j["pelvis"] = Vector3(0.0, 0.31, 0.25)
	j["chest"] = Vector3(0.0, 0.39, -0.30)
	j["neck"] = Vector3(0.0, 0.47, -0.52)
	j["head"] = Vector3(0.0, 0.54, -0.69)
	j["sh_f"] = Vector3(-0.21, 0.41, -0.36)
	j["sh_b"] = Vector3(0.21, 0.41, -0.36)
	var ph_l := stroke_phase
	var ph_r := stroke_phase + PI
	j["hand_f"] = Vector3(-0.40, 0.12 + 0.13 * cos(ph_l), -0.08 - 0.50 * sin(ph_l))
	j["hand_b"] = Vector3(0.40, 0.12 + 0.13 * cos(ph_r), -0.08 - 0.50 * sin(ph_r))
	j["elb_f"] = (j["sh_f"] as Vector3).lerp(j["hand_f"] as Vector3, 0.5) + Vector3(-0.09, -0.03, 0.05)
	j["elb_b"] = (j["sh_b"] as Vector3).lerp(j["hand_b"] as Vector3, 0.5) + Vector3(0.09, -0.03, 0.05)
	return j


func _stand_joints() -> Dictionary:
	## Riding stance: sideways, feet along the board, knees bent
	# toward +X (the wave face), hips low, arms spread along the wave.
	var j := {}
	j["foot_f"] = Vector3(0.03, 0.10, -0.45)
	j["foot_b"] = Vector3(0.01, 0.10, 0.50)
	j["knee_f"] = Vector3(0.30, 0.40, -0.32)
	j["knee_b"] = Vector3(0.28, 0.42, 0.36)
	j["hip_f"] = Vector3(-0.05, 0.70, -0.16)
	j["hip_b"] = Vector3(-0.05, 0.70, 0.20)
	j["pelvis"] = Vector3(-0.05, 0.72, 0.02)
	j["chest"] = Vector3(0.05, 1.16, 0.02)
	j["neck"] = Vector3(0.08, 1.32, 0.0)
	j["head"] = Vector3(0.09, 1.50, -0.01)
	j["sh_f"] = Vector3(0.06, 1.17, -0.22)
	j["sh_b"] = Vector3(0.06, 1.17, 0.25)
	j["elb_f"] = Vector3(0.17, 1.00, -0.58)
	j["hand_f"] = Vector3(0.25, 0.80, -0.84)
	j["elb_b"] = Vector3(0.03, 1.02, 0.60)
	j["hand_b"] = Vector3(-0.05, 0.84, 0.80)
	return j


func return_to_lineup(t: float) -> void:
	# Look for a shoulder that a short paddle will reach. Keep ocean time
	# running so successive attempts see different waves in the same set.
	var best := -INF
	pos = Vector3(0.0, 0.0, TerrainProfile.shore_z_at(0.0, params) - 65.0)
	for x in [-25.0, 0.0, 25.0, -50.0, 50.0, -75.0, 75.0]:
		var shore := TerrainProfile.shore_z_at(x, params)
		var outside := maxf(spectrum.break_u_at(x), 24.0)
		for extra in [7.0, 16.0, 25.0]:
			var start := Vector2(x, shore - outside - extra)
			# Score a short stretch of face rather than a single steep
			# point. A lone spike often leaves the board behind the crest.
			var quality := 0.0
			for k in 3:
				var aim := start + spectrum.main_dir * (1.2 + k * 2.2)
				var s := spectrum.sample_at(aim.x, aim.y, t + 0.8 + k * 0.55, 0.0)
				var n: Vector3 = s.normal
				var face := Vector2(n.x, n.z).dot(spectrum.main_dir) * maxf(n.y, 0.0)
				quality += clampf(face, -0.18, 0.22) - absf(s.height / s.hs_local - 0.04) * 0.34
				quality -= absf(s.break_index - 0.9) * 0.22 + float(s.covered)
			if quality > best:
				best = quality
				pos = Vector3(start.x, 0.0, start.y)
	_end_ride()
	wiped_out = false
	wipe_timer = 0.0
	vel = Vector2.ZERO
	ride_factor = 0.0
	_crouch = 0.0
	_bank = 0.0
	grounded = false
	covered_now = false
	state_label = "Lineup"
	var surface := spectrum.sample_at(pos.x, pos.z, t, 0.0)
	last_h = surface.height
	_normal = surface.normal
	_refresh_visual(t, 1.0)
	if is_inside_tree():
		_wake.restart()
		_wake.emitting = false


func request_hop() -> void:
	if not can_hop or params.paused:
		return
	can_hop = false
	airborne = true
	_air_height = last_h
	air_vy = 3.2


func _end_ride() -> void:
	riding = false
	can_catch = false
	can_hop = false
	airborne = false
	air_y = 0.0
	air_vy = 0.0
	_catch_time = 0.0
	_stall_time = 0.0
	_coast_time = 0.0
	barrel_time = 0.0
	clamp_timer = 0.0


func _wipeout(reason: String) -> void:
	_end_ride()
	wiped_out = true
	wipe_timer = 2.4
	state_label = reason


func update_physics(dt: float, controls: Vector2, t: float) -> void:
	_wake.speed_scale = 0.0 if params.paused else params.sim_speed
	if dt <= 0.0 or params.paused:
		return
	var steps := maxi(1, ceili(dt * 60.0))
	var sdt := dt / float(steps)
	for i in steps:
		_step(sdt, controls, t - (steps - i - 1) * sdt)
	_refresh_visual(t, dt)


## Scrub-able playback pose (Single Wave mode): place the rider from
## baked data without integrating physics, then refresh visuals. The
## surface is re-sampled on the baked branch so board orientation and
## cover always match the rendered wave at time t.
func apply_playback_pose(p_pos: Vector3, p_vel: Vector2, p_ride: float, p_stroke: float,
		p_bank: float, p_crouch: float, p_label: String, t: float, dt: float) -> void:
	pos = Vector3(p_pos.x, 0.0, p_pos.z)
	vel = p_vel
	ride_factor = clampf(p_ride, 0.0, 1.0)
	stroke_phase = p_stroke
	_bank = p_bank
	_crouch = p_crouch
	airborne = false
	air_y = 0.0
	wiped_out = false
	grounded = false
	can_hop = false
	can_catch = false
	riding = ride_factor > 0.5
	state_label = p_label
	last_h = p_pos.y
	var smp := spectrum.sample_at(pos.x, pos.z, t, last_h)
	last_h = float(smp.height)
	_normal = smp.normal
	covered_now = float(smp.covered) > 0.25
	_refresh_visual(t, dt)


func _step(dt: float, controls: Vector2, t: float) -> void:
	# Advance to the new contact point before sampling. Use this same
	# branch for forces, pose, takeoff and lip clearance.
	var prev := pos
	pos.x += vel.x * dt
	pos.z += vel.y * dt
	_clamp_to_ocean(TerrainProfile.shore_z_at(pos.x, params))
	var s := spectrum.sample_at(pos.x, pos.z, t, last_h)
	last_h = s.height
	_normal = s.normal
	covered_now = s.covered > 0.25
	grounded = s.depth < 0.25 and last_h - TerrainProfile.seabed_elevation_at(pos.x, pos.z, params) < 0.22
	ride_factor = move_toward(ride_factor, float(riding), dt * 2.6)
	var lean := controls.x if riding and not airborne else 0.0
	_bank = lerpf(_bank, lean, 1.0 - exp(-dt * 8.0))
	var tuck := riding and (controls.y > 0.0 or covered_now or airborne)
	_crouch = move_toward(_crouch, float(tuck), dt * 4.0)
	if wiped_out:
		wipe_timer -= dt
		vel = vel.lerp(spectrum.main_dir * 1.8, 1.0 - exp(-dt * 1.8))
		if wipe_timer <= 0.0:
			wiped_out = false
			vel = Vector2.ZERO
			state_label = "Recovered"
		return

	if riding:
		ride_distance += pos.distance_to(prev)
		ride_time += dt
		best_distance = maxf(best_distance, ride_distance)
	if airborne:
		air_vy -= 9.81 * dt
		_air_height += air_vy * dt
		air_y = maxf(0.0, _air_height - last_h)
		if air_y > 0.0:
			state_label = "Airborne"
			return
		airborne = false
		if air_vy < -6.0 or _normal.y < 0.35:
			_wipeout("Hard landing")
			return
		vel *= 0.91
	if grounded:
		_end_ride()
		vel = vel.lerp(-spectrum.main_dir * maxf(-controls.y, 0.0), 1.0 - exp(-dt * 6.0))
		state_label = "Beached"
		return

	var downhill := Vector2(_normal.x, _normal.z) * maxf(_normal.y, 0.0)
	var face := downhill.dot(spectrum.main_dir)
	var elevation := last_h / maxf(s.hs_local, 0.01)
	if not covered_now and s.break_index > 1.25 and elevation > 0.42 and vel.length() < 4.5:
		_wipeout("Caught by the lip")
		return
	if not riding:
		_paddle(dt, controls, downhill, face, elevation, s)
		return
	_ride(dt, controls, downhill, face, elevation, s)


func _paddle(dt: float, controls: Vector2, downhill: Vector2, face: float, elevation: float, s: Dictionary) -> void:
	var swell := spectrum.main_dir
	var wish := (swell * controls.y + swell.rotated(PI / 2.0) * controls.x).limit_length()
	stroke_phase += dt * 6.0 * wish.length()
	var stroke := PADDLE_SPEED + 0.25 * sin(stroke_phase * 2.0)
	vel = vel.lerp(wish * stroke + downhill * 1.3, 1.0 - exp(-dt * 2.2))

	# Require a sustained shore-facing slope near the break and forward
	# strokes. Chop, the back of a wave and idle drift cannot pop you up.
	can_catch = s.depth > 0.65 and s.break_index > 0.46 and face > 0.065 \
		and elevation > -0.13 and not covered_now and _normal.y > 0.35
	if can_catch and controls.y > 0.0 and vel.dot(swell) > 1.45 and vel.length() < 3.6:
		_catch_time += dt
	else:
		_catch_time = maxf(0.0, _catch_time - dt * 2.0)
	state_label = "Paddling" if wish.length() > 0.0 else "Lineup"
	if _catch_time >= 0.12:
		riding = true
		can_catch = false
		wave_count += 1
		ride_distance = 0.0
		ride_time = 0.0
		state_label = "Takeoff"


func _ride(dt: float, controls: Vector2, downhill: Vector2, face: float, elevation: float, s: Dictionary) -> void:
	# Fins resist sideslip. Banking redirects momentum with a turn cost.
	# Project gravity along the rail, so climbing spends speed.
	var speed := vel.length()
	var turn := _bank * clampf(speed * 0.42, 0.0, 1.85)
	var heading := vel.normalized().rotated(turn * dt)
	var gravity := 9.81 * downhill.dot(heading)
	var drag := 0.085 + 0.012 * speed + 0.12 * _bank * _bank
	drag *= 1.0 - 0.32 * _crouch
	drag += maxf(-controls.y, 0.0) * 0.95

	# The moving face can carry a board up to the local wave speed.
	# Angling across it gives more room to accelerate before outrunning it.
	var wave_speed := spectrum.phase_speed_at(pos.x, pos.z)
	var along := heading.dot(spectrum.main_dir)
	var support := smoothstep(0.0, 0.15, face) * smoothstep(-0.32, -0.05, elevation)
	var wash := smoothstep(1.0, 1.45, s.break_index) * smoothstep(-0.08, 0.16, elevation)
	var drive := maxf(support, wash * 0.65) * smoothstep(-0.2, 0.45, along)
	var push := clampf((wave_speed - speed * along) * 2.8, 0.0, 5.0) * drive
	speed = clampf(speed + (gravity + push - drag * speed) * dt, 0.0, 14.0)
	vel = heading * speed

	can_hop = speed > 4.0 and ride_factor > 0.9 and elevation > 0.08 and not covered_now
	barrel_time = barrel_time + dt if covered_now else 0.0
	clamp_timer = clamp_timer + dt if covered_now and speed < 2.2 else 0.0
	_stall_time = _stall_time + dt if speed < 2.1 else 0.0
	# Let the rider cross a trough or finish a cutback, but don't
	# count a long glide out behind the wave as part of the ride.
	if drive > 0.08 or covered_now:
		_coast_time = 0.0
	else:
		_coast_time += dt
	if clamp_timer > 0.8:
		_wipeout("Clamped by the lip")
	elif _coast_time > 2.5 or _stall_time > 0.9:
		_end_ride()
		state_label = "Wave finished"
	elif covered_now:
		state_label = "In the barrel  %.1f s" % barrel_time
	elif ride_time < 0.6:
		state_label = "Takeoff"
	elif controls.y < 0.0:
		state_label = "Braking"
	elif absf(_bank) > 0.4:
		state_label = "Carving"
	else:
		state_label = "Trimming" if controls.y > 0.0 else "Riding"


func _clamp_to_ocean(shore: float) -> void:
	pos.x = clampf(pos.x, -260.0, 260.0)
	pos.z = clampf(pos.z, -340.0, shore + 2.5)
	if pos.z >= shore + 2.4 and vel.y > 0.0:
		vel.y = 0.0


func _refresh_visual(t: float, dt: float) -> void:
	var nrm := _normal
	# Keep the board upright when the sampled sheet curls overhead.
	if nrm.y < 0.5:
		nrm = Vector3(nrm.x, 0.65, nrm.z).normalized()
	if airborne:
		nrm = Vector3.UP
	var y := last_h + air_y
	if wiped_out:
		y += sin(t * 9.0) * 0.12 - 0.25
	position = Vector3(pos.x, y, pos.z)

	# Orientation: face travel direction (or shore when slow), up = surface.
	var speed := vel.length()
	var fwd3 := Vector3(0, 0, 1)
	if speed > 0.6:
		fwd3 = Vector3(vel.x, 0, vel.y).normalized()
	else:
		fwd3 = Vector3(spectrum.main_dir.x, 0, spectrum.main_dir.y)
	var fwd_flat := fwd3 - nrm * fwd3.dot(nrm)
	if fwd_flat.length() < 0.05:
		fwd_flat = fwd3
	var desired := Basis.looking_at(fwd_flat.normalized(), nrm)
	desired *= Basis(Vector3.FORWARD, _bank * ride_factor * 0.34)
	if wiped_out:
		desired = desired * Basis(Vector3(1, 0, 0), sin(t * 5.0) * 0.9)
	var target_q := desired.get_rotation_quaternion()
	var cur_q := basis.get_rotation_quaternion()
	var w := clampf(dt * (6.0 if speed > 0.6 else 2.5), 0.0, 1.0)
	basis = Basis(cur_q.slerp(target_q, w))

	# Pose: blend prone paddling <-> sideways standing stance by
	# ride_factor (joints in board space, feet planted on the deck).
	var ride := ride_factor
	if airborne:
		ride = 1.0
	if wiped_out:
		ride = 0.0
	# Keep a fixed stance through cutbacks instead of mirroring the rider.
	var prone := _prone_joints()
	var stand := _stand_joints()
	var j := {}
	var bend := maxf(_crouch, absf(_bank) * 0.65) * ride
	for k in stand.keys():
		var v: Vector3 = (prone[k] as Vector3).lerp(stand[k] as Vector3, ride)
		v.y -= maxf(v.y - 0.14, 0.0) * 0.28 * bend
		v.x += _bank * ride * maxf(v.y - 0.2, 0.0) * 0.15
		j[k] = v
	_place_limb(_thigh_f, j["hip_f"], j["knee_f"])
	_place_limb(_shin_f, j["knee_f"], j["foot_f"])
	_place_limb(_thigh_b, j["hip_b"], j["knee_b"])
	_place_limb(_shin_b, j["knee_b"], j["foot_b"])
	_place_limb(_torso, j["pelvis"], j["chest"])
	_place_limb(_shoulders, j["sh_f"], j["sh_b"])
	_place_limb(_neck, j["chest"], j["head"])
	_place_limb(_uarm_f, j["sh_f"], j["elb_f"])
	_place_limb(_forearm_f, j["elb_f"], j["hand_f"])
	_place_limb(_uarm_b, j["sh_b"], j["elb_b"])
	_place_limb(_forearm_b, j["elb_b"], j["hand_b"])
	_pelvis_mesh.position = j["pelvis"]
	_pelvis_mesh.scale = Vector3(0.36, 0.24, 0.32)
	_head_mesh.position = j["head"]
	_hair_mesh.position = (j["head"] as Vector3) + Vector3(-0.045 * ride, 0.055, 0.05 * (1.0 - ride))
	_hair_mesh.scale = Vector3(1.06, 0.75, 1.06)
	_hand_f.position = j["hand_f"]
	_hand_b.position = j["hand_b"]
	var foot_fwd := (Vector3(1.0, 0.0, 0.0) * ride + Vector3(0.0, 0.0, 1.0) * (1.0 - ride)).normalized()
	_place_foot(_foot_f, j["foot_f"], foot_fwd)
	_place_foot(_foot_b, j["foot_b"], foot_fwd)
	if wiped_out:
		_person.rotation.x = sin(t * 6.0) * 0.7
		_person.position.y = -0.25
	else:
		_person.rotation.x = 0.0
		_person.position.y = 0.0
	_wake.direction = Vector3(-_bank, 0.4 + absf(_bank) * 0.6, 1.0)
	_wake.emitting = is_inside_tree() and riding and speed > 3.4 and not airborne

func speed_kmh() -> float:
	return vel.length() * 3.6
