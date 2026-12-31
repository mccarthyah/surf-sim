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

var _person: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
var _torso: Node3D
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
	# Board: flattened, elongated sphere + deck stripe.
	var board := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	sm.radial_segments = 20
	sm.rings = 10
	board.mesh = sm
	board.scale = Vector3(0.62, 0.14, 2.9)
	board.position = Vector3(0, 0.08, 0)
	board.material_override = _mat(Color(0.97, 0.42, 0.3), 0.5)
	add_child(board)
	var stripe := MeshInstance3D.new()
	var sb := BoxMesh.new()
	sb.size = Vector3(0.14, 0.03, 2.3)
	stripe.mesh = sb
	stripe.position = Vector3(0, 0.16, 0)
	stripe.material_override = _mat(Color(1.0, 0.95, 0.8), 0.5)
	add_child(stripe)

	_person = Node3D.new()
	add_child(_person)
	var skin := _mat(Color(0.95, 0.72, 0.55), 0.7)
	var shirt := _mat(Color(0.1, 0.55, 0.62), 0.8)
	var shorts := _mat(Color(0.16, 0.24, 0.32), 0.85)

	# Legs on hip pivots (sit pose rotates them forward onto the board).
	_leg_l = Node3D.new()
	_leg_l.position = Vector3(-0.16, 0.95, 0.1)
	_person.add_child(_leg_l)
	_leg_r = Node3D.new()
	_leg_r.position = Vector3(0.16, 0.95, 0.1)
	_person.add_child(_leg_r)
	for leg in [_leg_l, _leg_r]:
		var thigh := MeshInstance3D.new()
		var cap := CapsuleMesh.new()
		cap.radius = 0.09
		cap.height = 0.8
		thigh.mesh = cap
		thigh.position = Vector3(0, -0.38, 0)
		thigh.material_override = shorts
		leg.add_child(thigh)

	# Torso on a hip pivot.
	_torso = Node3D.new()
	_torso.position = Vector3(0, 0.98, 0.08)
	_person.add_child(_torso)
	var chest := MeshInstance3D.new()
	var ccap := CapsuleMesh.new()
	ccap.radius = 0.17
	ccap.height = 0.72
	chest.mesh = ccap
	chest.position = Vector3(0, 0.34, 0)
	chest.material_override = shirt
	_torso.add_child(chest)
	var head := MeshInstance3D.new()
	var hsphere := SphereMesh.new()
	hsphere.radius = 0.16
	hsphere.height = 0.32
	hsphere.radial_segments = 14
	hsphere.rings = 8
	head.mesh = hsphere
	head.position = Vector3(0, 0.82, 0)
	head.material_override = skin
	_torso.add_child(head)
	var hair := MeshInstance3D.new()
	hair.mesh = hsphere
	hair.scale = Vector3(1.05, 0.72, 1.05)
	hair.position = Vector3(0, 0.9, 0.03)
	hair.material_override = _mat(Color(0.25, 0.16, 0.1), 0.9)
	_torso.add_child(hair)

	# Arms on shoulder pivots.
	_arm_l = Node3D.new()
	_arm_l.position = Vector3(-0.27, 0.58, 0)
	_torso.add_child(_arm_l)
	_arm_r = Node3D.new()
	_arm_r.position = Vector3(0.27, 0.58, 0)
	_torso.add_child(_arm_r)
	for arm in [_arm_l, _arm_r]:
		var limb := MeshInstance3D.new()
		var acap := CapsuleMesh.new()
		acap.radius = 0.06
		acap.height = 0.66
		limb.mesh = acap
		limb.position = Vector3(0, -0.3, 0)
		limb.material_override = skin
		arm.add_child(limb)

	# Wake spray while riding.
	_wake = CPUParticles3D.new()
	_wake.amount = 40
	_wake.lifetime = 0.55
	_wake.emitting = false
	_wake.local_coords = false
	# CPUParticles3D takes direct properties (no process material).
	_wake.direction = Vector3(0, 0.4, 1)
	_wake.spread = 28.0
	_wake.initial_velocity_min = 1.5
	_wake.initial_velocity_max = 3.5
	_wake.gravity = Vector3(0, -9.0, 0)
	_wake.scale_amount_min = 0.06
	_wake.scale_amount_max = 0.16
	_wake.color = Color(1, 1, 1, 0.75)
	var dm := SphereMesh.new()
	dm.radius = 0.5
	dm.height = 1.0
	dm.radial_segments = 6
	dm.rings = 3
	_wake.mesh = dm
	_wake.position = Vector3(0, 0.1, 1.1)
	add_child(_wake)


func request_hop() -> void:
	if airborne or wiped_out:
		return
	if ride_factor > 0.35 and vel.length() > 7.0:
		airborne = true
		air_vy = 4.6
		air_y = 0.0


func update_physics(dt: float, input_world: Vector2, t: float) -> void:
	if params == null or spectrum == null:
		return
	var steps := maxi(1, int(ceil(dt / (1.0 / 120.0))))
	var sdt := dt / float(steps)
	for s in steps:
		_step(sdt, input_world, t)
	_refresh_visual(t, dt)


func _step(dt: float, input_world: Vector2, t: float) -> void:
	var shore := TerrainProfile.shore_z_at(pos.x, params)
	var depth := TerrainProfile.physics_depth_at(pos.x, pos.z, params)
	var smp := spectrum.sample_at(pos.x, pos.z, t, last_h)
	var h: float = smp["height"]
	var nrm: Vector3 = smp["normal"]
	last_h = h
	covered_now = float(smp["covered"]) > 0.25 and float(smp["pitch_on"]) > 0.3
	# Beached on the swash tongue: sheet thinner than the board's draft.
	var thick := h - TerrainProfile.seabed_elevation_at(pos.x, pos.z, params)
	var grounded := thick < 0.2 and depth < 0.05 ## 0.15 = clamp floor (dry sheet)
	var grad := Vector2(-nrm.x / maxf(nrm.y, 0.25), -nrm.z / maxf(nrm.y, 0.25))
	var slope_mag := grad.length()
	var speed := vel.length()
	var break_idx := spectrum.break_index_at(pos.x, pos.z, t)
	var crest_n := spectrum.crest_norm_at(pos.x, pos.z, t)

	if wiped_out:
		wipe_timer -= dt
		# Whitewash carries the board shoreward while they tumble.
		var wash_dir := spectrum.main_dir
		vel += wash_dir * 3.5 * dt
		vel *= exp(-1.4 * dt)
		pos.x += vel.x * dt
		pos.z += vel.y * dt
		_clamp_to_ocean(shore)
		if wipe_timer <= 0.0:
			wiped_out = false
			vel = Vector2.ZERO
		ride_factor = lerpf(ride_factor, 0.0, clampf(dt * 3.0, 0.0, 1.0))
		state_label = "Wiped out!"
		return

	# --- thrust --------------------------------------------------------------
	var paddle_accel := 7.5
	var input_len := input_world.length()
	if input_len > 0.001:
		var wish := input_world / input_len * minf(input_len, 1.0)
		var riding_boost := 1.0
		# gentle directional wander while paddling (stroke_phase is the clock)
		var sway := sin(stroke_phase * 0.21) * 0.35 * (1.0 - ride_factor)
		vel += wish.rotated(sway) * paddle_accel * riding_boost * dt
		if input_len > 0.1:
			stroke_phase += dt * (4.0 + speed * 0.55)

	# --- gravity down the face ----------------------------------------------
	var gravity_factor := 0.28 + 0.4 * ride_factor
	var slope_accel := -grad * 9.81 * gravity_factor
	if slope_accel.length() > 7.5:
		slope_accel = slope_accel.normalized() * 7.5
	if not airborne:
		vel += slope_accel * dt

	# --- surf-zone current -----------------------------------------------------
	if depth > 0.2 and depth < spectrum.break_depth + 1.5 and break_idx > 0.8:
		vel += spectrum.main_dir * 1.6 * dt

	# --- drag --------------------------------------------------------------------
	var base_drag := 0.5
	if ride_factor > 0.4:
		base_drag = 0.16 + 0.004 * speed
	elif airborne:
		base_drag = 0.05
	vel -= vel * (base_drag + 0.012 * speed) * dt
	if grounded and not airborne:
		vel *= exp(-3.2 * dt)
	if airborne:
		vel -= vel * 0.05 * dt

	# --- wipeout -----------------------------------------------------------------
	if not airborne and not covered_now and break_idx > 1.32 and crest_n > 0.84 and speed < 8.0:
		wiped_out = true
		wipe_timer = 2.4
		state_label = "Wiped out!"
		return

	pos.x += vel.x * dt
	pos.z += vel.y * dt
	_clamp_to_ocean(shore)

	# --- hopping -------------------------------------------------------------------
	if airborne:
		air_vy -= 15.0 * dt
		air_y += air_vy * dt
		if air_y <= 0.0:
			air_y = 0.0
			airborne = false
			air_vy = 0.0

	# --- ride detection --------------------------------------------------------------
	var target_ride := 0.0
	if not airborne and crest_n > 0.18 and slope_mag > 0.20:
		target_ride = clampf((slope_mag - 0.20) / 0.35, 0.0, 1.0) * clampf(speed / 9.0, 0.0, 1.0)
	ride_factor = lerpf(ride_factor, target_ride, clampf(dt * 4.0, 0.0, 1.0))
	# --- barrel ------------------------------------------------------------------
	if covered_now and ride_factor > 0.25 and not airborne:
		barrel_time += dt
		if vel.length() > 2.2:
			clamp_timer = 0.0
		else:
			clamp_timer += dt
			if clamp_timer > 0.8:
				wiped_out = true
				wipe_timer = 2.4
				barrel_time = 0.0
				clamp_timer = 0.0
				state_label = "Clamped by the lip!"
				return
	else:
		barrel_time = 0.0
		clamp_timer = maxf(clamp_timer - dt * 2.0, 0.0)
	if wiped_out:
		state_label = "Wiped out!"
	elif airborne:
		state_label = "Airborne!"
	elif covered_now and ride_factor > 0.25:
		state_label = "In the barrel  %.1f s" % barrel_time
	elif grounded and speed < 0.8:
		state_label = "Beached"
	elif ride_factor > 0.45:
		state_label = "Riding!"
	elif h > 0.4:
		state_label = "Catching…"
	else:
		state_label = "Paddling"


func _clamp_to_ocean(shore: float) -> void:
	pos.x = clampf(pos.x, -260.0, 260.0)
	pos.z = clampf(pos.z, -340.0, shore + 2.5)
	if pos.z >= shore + 2.4 and vel.y > 0.0:
		vel.y = 0.0


func _refresh_visual(t: float, dt: float) -> void:
	var smp := spectrum.sample_at(pos.x, pos.z, t, last_h)
	var h: float = smp["height"]
	var nrm: Vector3 = smp["normal"]
	var y := h + air_y
	if wiped_out:
		y += sin(t * 9.0) * 0.12 - 0.25
	global_position = Vector3(pos.x, y, pos.z)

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
	if wiped_out:
		desired = desired * Basis(Vector3(1, 0, 0), sin(t * 5.0) * 0.9)
	var target_q := desired.get_rotation_quaternion()
	var cur_q := global_transform.basis.get_rotation_quaternion()
	var w := clampf(dt * (6.0 if speed > 0.6 else 2.5), 0.0, 1.0)
	global_transform.basis = Basis(cur_q.slerp(target_q, w))

	# Pose: sitting/paddling <-> standing carve.
	var ride := ride_factor
	_leg_l.rotation.x = lerpf(1.25, 0.18, ride)
	_leg_r.rotation.x = lerpf(1.15, -0.12, ride)
	_torso.rotation.x = lerpf(0.12, 0.38, ride)
	_torso.rotation.y = lerpf(0.0, -0.5, ride) * clampf(vel.x * 0.06, -1.0, 1.0)
	if wiped_out:
		_person.rotation.x = sin(t * 6.0) * 0.7
		_person.position.y = -0.25
	elif airborne:
		_person.rotation.x = 0.0
		_person.position.y = 0.05
	else:
		_person.rotation.x = 0.0
		_person.position.y = lerpf(0.05, 0.16, ride)
	var paddle := 1.0 - ride
	_arm_l.rotation.x = sin(stroke_phase) * 0.95 * paddle + lerpf(0.0, -0.25, ride)
	_arm_r.rotation.x = sin(stroke_phase + PI) * 0.95 * paddle + lerpf(0.0, -0.25, ride)
	_arm_l.rotation.z = lerpf(0.15, 1.15, ride)
	_arm_r.rotation.z = lerpf(-0.15, -1.15, ride)
	_wake.emitting = ride_factor > 0.4 and speed > 6.0 and not airborne


func speed_kmh() -> float:
	return vel.length() * 3.6
