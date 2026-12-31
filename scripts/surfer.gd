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
var _thigh_f: MeshInstance3D
var _shin_f: MeshInstance3D
var _thigh_b: MeshInstance3D
var _shin_b: MeshInstance3D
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
var _face_sign := 1.0 ## +1 rider faces local +X, -1 mirrored (wave-face side)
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
	board.material_override = _mat(Color(0.97, 0.42, 0.3), 0.5)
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
	var skin := _mat(Color(0.95, 0.72, 0.55), 0.7)
	var shirt := _mat(Color(0.1, 0.55, 0.62), 0.8)
	var shorts := _mat(Color(0.16, 0.24, 0.32), 0.85)

	# Limbs are capsule meshes stretched joint-to-joint every frame
	# (see _refresh_visual), so the feet stay planted on the deck in
	# every pose: prone paddling, pop-up, crouched stance.
	_thigh_f = _limb(0.09, shorts)
	_shin_f = _limb(0.062, skin)
	_thigh_b = _limb(0.09, shorts)
	_shin_b = _limb(0.062, skin)
	_torso = _limb(0.165, shirt)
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
	j["sh_f"] = Vector3(0.06, 1.28, -0.26)
	j["sh_b"] = Vector3(0.06, 1.28, 0.30)
	j["elb_f"] = Vector3(0.17, 1.00, -0.58)
	j["hand_f"] = Vector3(0.25, 0.80, -0.84)
	j["elb_b"] = Vector3(0.03, 1.02, 0.60)
	j["hand_b"] = Vector3(-0.05, 0.84, 0.80)
	return j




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
	covered_now = float(smp["covered"]) > 0.25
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

	# Pose: blend prone paddling <-> sideways standing stance by
	# ride_factor (joints in board space, feet planted on the deck).
	# Facing mirrors toward the wave face (uphill of the surface).
	var ride := ride_factor
	if airborne:
		ride = 1.0
	if wiped_out:
		ride = 0.0
	var up_face := Vector3(-nrm.x, 0.0, -nrm.z)
	if up_face.length() > 0.12:
		var fl: Vector3 = global_transform.basis.inverse() * up_face.normalized()
		if absf(fl.x) > 0.25:
			var tgt := 1.0 if fl.x >= 0.0 else -1.0
			_face_sign = lerpf(_face_sign, tgt, clampf(dt * 3.0, 0.0, 1.0))
	var prone := _prone_joints()
	var stand := _stand_joints()
	var j := {}
	for k in stand.keys():
		var v: Vector3 = (prone[k] as Vector3).lerp(stand[k] as Vector3, ride)
		v.x *= _face_sign
		j[k] = v
	_place_limb(_thigh_f, j["hip_f"], j["knee_f"])
	_place_limb(_shin_f, j["knee_f"], j["foot_f"])
	_place_limb(_thigh_b, j["hip_b"], j["knee_b"])
	_place_limb(_shin_b, j["knee_b"], j["foot_b"])
	_place_limb(_torso, j["pelvis"], j["chest"])
	_place_limb(_neck, j["chest"], j["head"])
	_place_limb(_uarm_f, j["sh_f"], j["elb_f"])
	_place_limb(_forearm_f, j["elb_f"], j["hand_f"])
	_place_limb(_uarm_b, j["sh_b"], j["elb_b"])
	_place_limb(_forearm_b, j["elb_b"], j["hand_b"])
	_pelvis_mesh.position = j["pelvis"]
	_pelvis_mesh.scale = Vector3(0.36, 0.24, 0.32)
	_head_mesh.position = j["head"]
	_hair_mesh.position = (j["head"] as Vector3) + Vector3(-0.045 * _face_sign * ride, 0.055, 0.05 * (1.0 - ride))
	_hair_mesh.scale = Vector3(1.06, 0.75, 1.06)
	_hand_f.position = j["hand_f"]
	_hand_b.position = j["hand_b"]
	var foot_fwd := (Vector3(_face_sign, 0.0, 0.0) * ride + Vector3(0.0, 0.0, 1.0) * (1.0 - ride)).normalized()
	_place_foot(_foot_f, j["foot_f"], foot_fwd)
	_place_foot(_foot_b, j["foot_b"], foot_fwd)
	if wiped_out:
		_person.rotation.x = sin(t * 6.0) * 0.7
		_person.position.y = -0.25
	else:
		_person.rotation.x = 0.0
		_person.position.y = 0.0
	_wake.emitting = ride_factor > 0.4 and speed > 6.0 and not airborne

func speed_kmh() -> float:
	return vel.length() * 3.6
