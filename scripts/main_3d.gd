extends Node3D
## Surf Sim — 3D surfing and wave lab.
##
## Real-time 3D scene driven by physics:
##   * TerrainProfile  — procedural bathymetry (sandbar, rip channel,
##     beach face, dunes, headlands) that waves shoal and break over.
##   * WaveSpectrum3D  — directional wave spectrum from deep-water
##     dispersion, finite-depth shoaling/phase-warp/depth-limit breaking.
##   * water.gdshader  — GPU rendering of the same spectrum (Gerstner
##     crests, breaking foam, whitewash, fresnel + sun glitter).
##   * Surfer3D        — paddle/ride/hop/wipeout on the CPU surface,
##     which mirrors the shader wave-for-wave.
## Controls: Wave Lab 3D panel + WASD/arrows, right-mouse orbit, wheel
## zoom, C follow/overview camera, Space hop, H/G/P shortcuts.

const TouchControls := preload("res://scripts/touch_controls.gd")
const UI_PANEL_SCRIPT := "res://scripts/ui_panel_3d.gd"
const SINGLE_RIDE := preload("res://scripts/single_wave_ride.gd")
const WATER_SHADER := "res://scripts/water.gdshader"

var params: OceanParams
var spectrum: WaveSpectrum3D
var sim_time: float = 0.0
var _raw_time: float = 0.0
var _self_test_done: bool = false

var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _sun_light: DirectionalLight3D
var _camera: Camera3D
var _ocean_mat: ShaderMaterial
var _terrain_instance: MeshInstance3D
var _terrain_material: StandardMaterial3D
var _decor_root: Node3D
var _guide_instance: MeshInstance3D
var _guide_material: StandardMaterial3D
var _touch: TouchControls
var panel: CanvasLayer
var surfer: Surfer3D

var _palms: Array = []
var _clouds: Array = []
var _buoys: Array = []

var _palette_stops: Array = []
var _current_pal: Dictionary = {}
var _sun_dir := Vector3(0, 0.8, 0.4)
var _sun_color := Color(1, 0.95, 0.8)

var _wave_sig: String = ""
var _terrain_sig: String = ""
var _sun_sig: float = -1.0
var _terrain_rebuild_at: float = -1.0
var _guide_timer: float = 0.0
var _status_timer: float = 0.0

var _cam_mode: int = 0 ## 0 overview, 1 follow/chase, 2 side profile
var _cam_yaw: float = 0.0
var _cam_pitch: float = 0.42
var _cam_dist: float = 72.0
var _cam_target_smooth := Vector3(0, 1, -20)
var _cam_snap: bool = true
var _orbit_dragging: bool = false
var _orbit_btns: int = 0
var _lineup_pending := false
var _follow_angle := 0.0
var _track := PackedVector4Array()
var _next_track_sample := 0.0

## Single Wave playback mode: one packet wave, baked ride, scrub-able time.
var _single_mode := false
var _play_t := 0.0
var _play_playing := true
var _play_speeds: Array[float] = [0.25, 0.5, 1.0, 2.0, 4.0]
var _play_speed_idx := 2
var _saved_params: Dictionary = {}
var _last_delta := 0.0


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func _ready() -> void:
	params = OceanParams.new()
	_build_palettes()

	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if args.has("--wave-self-test"):
		_self_test_done = true
		get_tree().quit(_run_self_test())
		return

	spectrum = WaveSpectrum3D.new()
	spectrum.build(params)

	_create_environment_and_lights()
	_create_camera()
	_build_ocean()
	_build_terrain()
	_create_guides()
	_create_decor()
	_create_buoys()

	surfer = Surfer3D.new()
	add_child(surfer)
	surfer.setup(params, spectrum, Vector3.ZERO)
	surfer.return_to_lineup(sim_time)
	_update_wake()

	panel = CanvasLayer.new()
	panel.set_script(load(UI_PANEL_SCRIPT))
	add_child(panel)
	panel.connect("ocean_changed", _queue_lineup)
	panel.connect("camera_mode_requested", _set_camera_mode)
	panel.connect("single_mode_requested", _set_single_mode)
	panel.connect("transport_play_toggled", _on_transport_play_toggled)
	panel.connect("transport_restart", _on_transport_restart)
	panel.connect("transport_jump_ride", _on_transport_jump_ride)
	panel.connect("transport_skip", _on_transport_skip)
	panel.connect("transport_scrub", _on_transport_scrub)
	panel.connect("transport_speed_cycled", _on_transport_speed_cycled)
	panel.call("setup", params)
	panel.call("set_panel_visible", false)
	if DisplayServer.is_touchscreen_available() or args.has("--touch-controls"):
		_enable_touch()
	panel.call("update_ride_hud", surfer)
	_set_camera_mode(1)
	_update_camera(0.0)

	_apply_sun()
	_apply_water_uniforms()
	_refresh_signatures()
	_update_guides()
	_set_single_mode(true)


func _std_mat(color: Color, rough: float = 0.9, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metallic
	return m


# ---------------------------------------------------------------------------
# Environment, sun, sky
# ---------------------------------------------------------------------------

func _build_palettes() -> void:
	_palette_stops = [
		{
			"sky_top": Color(0.42, 0.72, 0.87), "sky_hor": Color(1.0, 0.85, 0.66),
			"sun": Color(1.0, 0.91, 0.64), "sea_deep": Color(0.02, 0.30, 0.42),
			"sea_shallow": Color(0.32, 0.70, 0.62), "sand": Color(0.93, 0.82, 0.58),
			"sand_wet": Color(0.74, 0.60, 0.40), "grass": Color(0.20, 0.44, 0.20),
			"rock": Color(0.45, 0.46, 0.50),
		},
		{
			"sky_top": Color(0.18, 0.62, 0.85), "sky_hor": Color(0.75, 0.94, 0.97),
			"sun": Color(1.0, 0.97, 0.79), "sea_deep": Color(0.01, 0.28, 0.42),
			"sea_shallow": Color(0.30, 0.74, 0.68), "sand": Color(0.94, 0.84, 0.60),
			"sand_wet": Color(0.78, 0.62, 0.41), "grass": Color(0.16, 0.42, 0.18),
			"rock": Color(0.50, 0.51, 0.55),
		},
		{
			"sky_top": Color(0.34, 0.27, 0.50), "sky_hor": Color(1.0, 0.62, 0.42),
			"sun": Color(1.0, 0.70, 0.28), "sea_deep": Color(0.10, 0.20, 0.32),
			"sea_shallow": Color(0.42, 0.60, 0.54), "sand": Color(0.90, 0.68, 0.45),
			"sand_wet": Color(0.68, 0.48, 0.31), "grass": Color(0.15, 0.34, 0.17),
			"rock": Color(0.40, 0.38, 0.45),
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
	# Palette stops are authored display-referred; ground/sea entries are
	# converted to linear here so they don't blow out under the sun.
	for key in ["sand", "sand_wet", "grass", "rock"]:
		var c: Color = out[key]
		out[key] = Color(c.r * c.r, c.g * c.g, c.b * c.b, c.a)
	for key in ["sea_deep", "sea_shallow"]:
		out[key] = (out[key] as Color).darkened(0.35)
	return out


func _create_environment_and_lights() -> void:
	_current_pal = _palette()
	var we := WorldEnvironment.new()
	add_child(we)
	_env = Environment.new()
	var sky := Sky.new()
	_sky_mat = ProceduralSkyMaterial.new()
	sky.sky_material = _sky_mat
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_energy = 0.38
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = 0.95
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 1.08
	_env.adjustment_contrast = 1.03
	_env.fog_enabled = true
	_env.fog_density = 0.00028
	_env.fog_sky_affect = 0.35
	we.environment = _env

	_sun_light = DirectionalLight3D.new()
	_sun_light.shadow_enabled = true
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun_light.directional_shadow_max_distance = 500.0
	add_child(_sun_light)


func _apply_sun() -> void:
	var pal := _palette()
	_current_pal = pal
	var st := clampf(params.sun_time, 0.0, 1.0)
	var el := lerpf(0.16, 0.72, sin(st * PI))
	var az := lerpf(-1.05, 1.05, st)
	# Sun over the ocean (behind the default camera) so wave faces and the
	# beach face are lit toward the viewer; glitter path included.
	_sun_dir = Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el)).normalized()
	_sun_color = pal["sun"]
	if _sun_light != null:
		_sun_light.look_at_from_position(Vector3.ZERO, -_sun_dir, Vector3.UP)
		_sun_light.light_color = _sun_color
		_sun_light.light_energy = lerpf(0.78, 1.05, sin(st * PI))
	if _sky_mat != null:
		_sky_mat.sky_top_color = pal["sky_top"]
		_sky_mat.sky_horizon_color = pal["sky_hor"]
		_sky_mat.ground_bottom_color = (pal["sea_deep"] as Color).darkened(0.3)
		_sky_mat.ground_horizon_color = pal["sky_hor"]
	if _env != null:
		var hor: Color = pal["sky_hor"]
		_env.ambient_light_color = hor.lerp(pal["sky_top"] as Color, 0.4)
		_env.fog_light_color = hor
	_sun_sig = params.sun_time
	if _ocean_mat != null:
		_apply_water_uniforms()


func _create_camera() -> void:
	_camera = Camera3D.new()
	_camera.fov = 55.0
	_camera.far = 2000.0
	_camera.current = true
	add_child(_camera)


# ---------------------------------------------------------------------------
# Ocean + terrain meshes
# ---------------------------------------------------------------------------

func _grid_indices(nx: int, nz: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	for iz in nz:
		for ix in nx:
			var a := iz * (nx + 1) + ix
			var b := a + 1
			var c := a + nx + 1
			var d := c + 1
			idx.append_array([a, b, c, b, d, c])
	return idx


func _build_ocean() -> void:
	# Concentrate the mesh around the lineup and the sandbar. Roughly
	# the same vertex budget, with more than twice the detail across a lip.
	var nx := 380
	var row_z := PackedFloat32Array()
	for i in 42:
		row_z.append(lerpf(-420.0, -140.0, float(i) / 42.0))
	for i in 330:
		row_z.append(lerpf(-140.0, 18.0, float(i) / 330.0))
	for i in 18:
		row_z.append(lerpf(18.0, 70.0, float(i) / 17.0))
	var nz := row_z.size() - 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for iz in range(nz + 1):
		var z := row_z[iz]
		for ix in range(nx + 1):
			var t := 2.0 * float(ix) / float(nx) - 1.0
			var x := 152.0 * t + 268.0 * t * t * t * t * t
			verts.append(Vector3(x, 0, z))
			normals.append(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = _grid_indices(nx, nz)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	_ocean_mat = ShaderMaterial.new()
	_ocean_mat.shader = load(WATER_SHADER)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _ocean_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _apply_water_uniforms() -> void:
	if spectrum == null or _ocean_mat == null or _current_pal.is_empty():
		return
	var sky_reflect: Color = (_current_pal["sky_hor"] as Color).lerp(_current_pal["sky_top"] as Color, 0.35)
	spectrum.apply_to_material(_ocean_mat, _sun_dir, _sun_color, sky_reflect, _current_pal["sea_deep"], _current_pal["sea_shallow"])
	_ocean_mat.set_shader_parameter("u_time", sim_time)


func _build_terrain() -> void:
	var pal := _current_pal if not _current_pal.is_empty() else _palette()
	var nx := 140
	var nz := 100
	var x0 := -420.0
	var x1 := 420.0
	var z0 := -420.0
	var z1 := 110.0
	var elevs := PackedFloat32Array()
	elevs.resize((nx + 1) * (nz + 1))
	for iz in range(nz + 1):
		var z := lerpf(z0, z1, float(iz) / float(nz))
		for ix in range(nx + 1):
			var x := lerpf(x0, x1, float(ix) / float(nx))
			elevs[iz * (nx + 1) + ix] = TerrainProfile.elevation_at(x, z, params)

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var ph := TerrainProfile.seed_phases(params)
	var sand: Color = pal["sand"]
	var wet: Color = pal["sand_wet"]
	var grass: Color = pal["grass"]
	var rock: Color = pal["rock"]
	var shallow_tint: Color = pal["sea_shallow"]
	for iz in range(nz + 1):
		var z := lerpf(z0, z1, float(iz) / float(nz))
		for ix in range(nx + 1):
			var x := lerpf(x0, x1, float(ix) / float(nx))
			var e := elevs[iz * (nx + 1) + ix]
			verts.append(Vector3(x, e, z))
			var ix0 := maxi(ix - 1, 0)
			var ix1 := mini(ix + 1, nx)
			var iz0 := maxi(iz - 1, 0)
			var iz1 := mini(iz + 1, nz)
			var gx := (elevs[iz * (nx + 1) + ix1] - elevs[iz * (nx + 1) + ix0]) / maxf((ix1 - ix0) * (x1 - x0) / float(nx), 0.001)
			var gz := (elevs[iz1 * (nx + 1) + ix] - elevs[iz0 * (nx + 1) + ix]) / maxf((iz1 - iz0) * (z1 - z0) / float(nz), 0.001)
			var nrm := Vector3(-gx, 1.0, -gz).normalized()
			normals.append(nrm)
			var grad_mag := Vector2(gx, gz).length()
			var patch := clampf(0.5 + 0.5 * sin(x * 0.11 + ph.x) * sin(z * 0.09 + ph.y) + 0.25 * sin(x * 0.03 - z * 0.05), 0.0, 1.0)
			var col: Color
			if e < -0.35:
				col = wet.lerp(sand, clampf((e + 1.2) / 1.2, 0.0, 1.0))
				col = col.lerp(shallow_tint.darkened(0.45), clampf(-e / 5.0, 0.0, 0.8))
			elif e < 0.28:
				col = wet
			elif e < 2.4:
				col = sand.lightened(patch * 0.06 - 0.03)
			else:
				col = grass.lerp(sand, clampf(patch * 0.55 - 0.38, 0.0, 1.0))
			var head := TerrainProfile.ss(175.0, 260.0, absf(x))
			var rock_f := head * maxf(TerrainProfile.ss(0.55, 1.15, grad_mag), TerrainProfile.ss(2.0, 6.0, e) * 0.35)
			if rock_f > 0.01:
				col = col.lerp(rock.lerp(rock.darkened(0.35), patch), clampf(rock_f, 0.0, 0.9))
			colors.append(col)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = _grid_indices(nx, nz)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	if _terrain_instance == null:
		_terrain_material = StandardMaterial3D.new()
		_terrain_material.vertex_color_use_as_albedo = true
		_terrain_material.roughness = 0.95
		_terrain_material.metallic = 0.0
		_terrain_instance = MeshInstance3D.new()
		_terrain_instance.material_override = _terrain_material
		# Terrain receives (palm/prop shadows) but must not cast: its huge
		# triangles self-shadow into acne bands across the beach face.
		_terrain_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_terrain_instance)
	_terrain_instance.mesh = mesh


# ---------------------------------------------------------------------------
# Decor: palms, rocks, grass, props, clouds (rebuilt on seed / terrain change)
# ---------------------------------------------------------------------------

func _create_decor() -> void:
	_decor_root = Node3D.new()
	add_child(_decor_root)
	_rebuild_decor()


func _rebuild_decor() -> void:
	if _decor_root == null:
		return
	for child in _decor_root.get_children():
		_decor_root.remove_child(child)
		child.queue_free()
	_palms.clear()
	_clouds.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = params.wave_seed * 31 + 777

	# Palms on the dune face.
	var palm_specs := [
		[-150.0, 16.0, 13.0, -0.16], [-62.0, 24.0, 10.5, -0.08],
		[88.0, 20.0, 12.0, 0.1], [168.0, 15.0, 9.0, 0.16],
	]
	for spec in palm_specs:
		var px: float = spec[0]
		var pz := TerrainProfile.shore_z_at(px, params) + float(spec[1])
		var palm := _build_palm(float(spec[2]), float(spec[3]), rng)
		palm.position = Vector3(px, TerrainProfile.elevation_at(px, pz, params) - 0.15, pz)
		_decor_root.add_child(palm)
		_palms.append({"node": palm, "phase": rng.randf_range(0.0, TAU)})

	# Headland rocks.
	var rock_mat := _std_mat(Color(0.48, 0.49, 0.52), 0.95)
	for i in 8:
		var side := -1.0 if i % 2 == 0 else 1.0
		var rx := side * rng.randf_range(198.0, 262.0)
		var rz := TerrainProfile.shore_z_at(rx, params) + rng.randf_range(-14.0, 16.0)
		var rock := MeshInstance3D.new()
		var rms := SphereMesh.new()
		rms.radial_segments = 8
		rms.rings = 5
		rms.radius = 0.5
		rms.height = 1.0
		rock.mesh = rms
		var rs := rng.randf_range(2.2, 5.2)
		rock.scale = Vector3(rs * rng.randf_range(0.8, 1.4), rs * rng.randf_range(0.45, 0.75), rs * rng.randf_range(0.8, 1.3))
		rock.position = Vector3(rx, TerrainProfile.elevation_at(rx, rz, params) + rs * 0.16, rz)
		rock.rotation = Vector3(rng.randf_range(0, TAU), rng.randf_range(0, TAU), rng.randf_range(0, TAU))
		rock.material_override = rock_mat
		_decor_root.add_child(rock)

	# Grass tufts on the dunes.
	var grass_mat := _std_mat(Color(0.3, 0.62, 0.3), 0.95)
	for i in 18:
		var gx2 := rng.randf_range(-245.0, 245.0)
		var gz2 := TerrainProfile.shore_z_at(gx2, params) + rng.randf_range(24.0, 62.0)
		var ge := TerrainProfile.elevation_at(gx2, gz2, params)
		if ge < 1.0:
			continue
		for j in 3:
			var tuft := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.0
			cm.bottom_radius = 0.16
			cm.height = rng.randf_range(0.6, 1.0)
			cm.radial_segments = 5
			tuft.mesh = cm
			tuft.position = Vector3(gx2 + rng.randf_range(-0.5, 0.5), ge + 0.3, gz2 + rng.randf_range(-0.5, 0.5))
			tuft.rotation.z = rng.randf_range(-0.3, 0.3)
			tuft.material_override = grass_mat
			_decor_root.add_child(tuft)

	# Umbrella + towel.
	var ux := 58.0
	var uz := TerrainProfile.shore_z_at(ux, params) + 10.0
	var umb_root := Node3D.new()
	umb_root.position = Vector3(ux, TerrainProfile.elevation_at(ux, uz, params), uz)
	_decor_root.add_child(umb_root)
	var pole_pivot := Node3D.new()
	pole_pivot.rotation.z = 0.18
	umb_root.add_child(pole_pivot)
	var pole := MeshInstance3D.new()
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.035
	pole_mesh.bottom_radius = 0.035
	pole_mesh.height = 2.3
	pole_mesh.radial_segments = 6
	pole.mesh = pole_mesh
	pole.position = Vector3(0, 1.15, 0)
	pole.material_override = _std_mat(Color(0.6, 0.48, 0.34), 0.7)
	pole_pivot.add_child(pole)
	var canopy := MeshInstance3D.new()
	var can_mesh := CylinderMesh.new()
	can_mesh.top_radius = 0.12
	can_mesh.bottom_radius = 1.5
	can_mesh.height = 0.5
	can_mesh.radial_segments = 10
	canopy.mesh = can_mesh
	canopy.position = Vector3(0, 2.3, 0)
	canopy.material_override = _std_mat(Color(0.95, 0.42, 0.32), 0.7)
	pole_pivot.add_child(canopy)

	var tx := -46.0
	var tz := TerrainProfile.shore_z_at(tx, params) + 7.0
	var towel := MeshInstance3D.new()
	var tow_mesh := BoxMesh.new()
	tow_mesh.size = Vector3(1.1, 0.05, 2.0)
	towel.mesh = tow_mesh
	towel.position = Vector3(tx, TerrainProfile.elevation_at(tx, tz, params) + 0.08, tz)
	towel.rotation.y = 0.5
	towel.material_override = _std_mat(Color(0.16, 0.62, 0.74), 0.9)
	_decor_root.add_child(towel)

	# Clouds: flattened sphere clusters drifting on sim time.
	var cloud_mat := _std_mat(Color(1, 1, 1), 1.0)
	for i in 6:
		var cloud := Node3D.new()
		var cx := rng.randf_range(-300.0, 300.0)
		var cy := rng.randf_range(55.0, 85.0)
		var cz := rng.randf_range(-280.0, 120.0)
		cloud.position = Vector3(cx, cy, cz)
		for j in 4:
			var puff := MeshInstance3D.new()
			var ps := SphereMesh.new()
			ps.radial_segments = 10
			ps.rings = 6
			ps.radius = 0.5
			ps.height = 1.0
			puff.mesh = ps
			puff.scale = Vector3(rng.randf_range(10.0, 22.0), rng.randf_range(2.4, 4.0), rng.randf_range(6.0, 11.0))
			puff.position = Vector3(rng.randf_range(-8.0, 8.0), rng.randf_range(-0.8, 0.8), rng.randf_range(-2.5, 2.5))
			puff.material_override = cloud_mat
			puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cloud.add_child(puff)
		_decor_root.add_child(cloud)
		_clouds.append({"node": cloud, "base_x": cx, "speed": rng.randf_range(1.2, 3.2)})


func _build_palm(height: float, lean: float, rng: RandomNumberGenerator) -> Node3D:
	var root := Node3D.new()
	var top := Vector3(lean * height * 0.55, height, 0)
	var ctrl := Vector3(lean * height * 0.18, height * 0.5, 0)
	var pts: Array[Vector2] = []
	for i in range(6):
		var t := float(i) / 5.0
		var u := 1.0 - t
		var px2 := ctrl.x * (2.0 * u * t) + top.x * (t * t)
		var py2 := ctrl.y * (2.0 * u * t) + top.y * (t * t)
		pts.append(Vector2(px2, py2))
	var browns := [_std_mat(Color(0.55, 0.4, 0.25), 0.95), _std_mat(Color(0.45, 0.32, 0.2), 0.95)]
	for i in range(pts.size() - 1):
		var a3 := Vector3(pts[i].x, pts[i].y, 0)
		var b3 := Vector3(pts[i + 1].x, pts[i + 1].y, 0)
		var seg := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = lerpf(0.22, 0.13, float(i + 1) / float(pts.size() - 1))
		cm.bottom_radius = lerpf(0.28, 0.16, float(i) / float(pts.size() - 1))
		cm.height = a3.distance_to(b3) + 0.05
		cm.radial_segments = 7
		seg.mesh = cm
		var q := Quaternion(Vector3.UP, (b3 - a3).normalized())
		seg.transform = Transform3D(Basis(q), (a3 + b3) * 0.5)
		seg.material_override = browns[i % 2]
		root.add_child(seg)
	# Fronds.
	var greens := [_std_mat(Color(0.18, 0.55, 0.27), 0.9), _std_mat(Color(0.24, 0.64, 0.3), 0.9), _std_mat(Color(0.14, 0.47, 0.24), 0.9)]
	var crown := Node3D.new()
	crown.position = Vector3(top.x, top.y, top.z)
	root.add_child(crown)
	for i in 7:
		var holder := Node3D.new()
		holder.rotation.y = TAU * float(i) / 7.0 + rng.randf_range(-0.15, 0.15)
		holder.rotation.x = -rng.randf_range(0.12, 0.85)
		crown.add_child(holder)
		var leaf := MeshInstance3D.new()
		var lm := SphereMesh.new()
		lm.radial_segments = 8
		lm.rings = 4
		lm.radius = 0.5
		lm.height = 1.0
		leaf.mesh = lm
		var llen := height * rng.randf_range(0.3, 0.4)
		leaf.scale = Vector3(0.9, 0.16, llen * 1.15)
		leaf.position = Vector3(0, 0, -llen * 0.52)
		leaf.material_override = greens[i % 3]
		holder.add_child(leaf)
	for i in 2:
		var nut := MeshInstance3D.new()
		var nm := SphereMesh.new()
		nm.radial_segments = 8
		nm.rings = 5
		nm.radius = 0.17
		nm.height = 0.34
		nut.mesh = nm
		nut.position = Vector3(rng.randf_range(-0.2, 0.2), -0.2, rng.randf_range(-0.2, 0.2))
		nut.material_override = _std_mat(Color(0.42, 0.3, 0.18), 0.9)
		crown.add_child(nut)
	return root


func _create_buoys() -> void:
	var anchors := [Vector3(-110, 0, -170), Vector3(80, 0, -215), Vector3(175, 0, -75)]
	for i in anchors.size():
		var node := Node3D.new()
		var base_c := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.18
		cm.bottom_radius = 0.55
		cm.height = 1.1
		cm.radial_segments = 10
		base_c.mesh = cm
		base_c.material_override = _std_mat(Color(0.92, 0.32, 0.22), 0.6)
		node.add_child(base_c)
		var band := MeshInstance3D.new()
		var bm := CylinderMesh.new()
		bm.top_radius = 0.42
		bm.bottom_radius = 0.48
		bm.height = 0.3
		bm.radial_segments = 10
		band.mesh = bm
		band.position = Vector3(0, 0.1, 0)
		band.material_override = _std_mat(Color.WHITE, 0.6)
		node.add_child(band)
		var tip := MeshInstance3D.new()
		var tm := SphereMesh.new()
		tm.radial_segments = 8
		tm.rings = 5
		tm.radius = 0.18
		tm.height = 0.36
		tip.mesh = tm
		tip.position = Vector3(0, 0.68, 0)
		tip.material_override = _std_mat(Color(0.92, 0.32, 0.22), 0.6)
		node.add_child(tip)
		add_child(node)
		_buoys.append({"node": node, "anchor": anchors[i], "phase": float(i) * 2.1})


# ---------------------------------------------------------------------------
# Break-line guide
# ---------------------------------------------------------------------------

func _create_guides() -> void:
	_guide_material = StandardMaterial3D.new()
	_guide_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_guide_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_guide_material.albedo_color = Color(0.98, 0.4, 0.3, 0.85)
	_guide_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_guide_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_guide_instance = MeshInstance3D.new()
	_guide_instance.material_override = _guide_material
	_guide_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_guide_instance.visible = false
	add_child(_guide_instance)


func _update_guides() -> void:
	if _guide_instance == null:
		return
	_guide_instance.visible = params.show_guides
	if not params.show_guides:
		return
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	var steps := 49
	for i in steps:
		var x := lerpf(-240.0, 240.0, float(i) / float(steps - 1))
		var bu := spectrum.break_u_at(x)
		var z := TerrainProfile.shore_z_at(x, params) - maxf(bu, 2.0)
		var y := spectrum.height_at(x, z, sim_time) + 0.6
		verts.append(Vector3(x, y, z - 1.0))
		verts.append(Vector3(x, y, z + 1.0))
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)
		if i > 0:
			var a := (i - 1) * 2
			idx.append_array([a, a + 2, a + 1, a + 1, a + 2, a + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_guide_instance.mesh = mesh


# ---------------------------------------------------------------------------
# Frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _self_test_done:
		return
	_raw_time += delta
	_last_delta = delta
	var sdt := 0.0 if params.paused else minf(delta, 0.1) * params.sim_speed
	if _single_mode:
		if _play_playing:
			_play_t = fposmod(_play_t + delta * _play_speed_value(), maxf(spectrum.single_T, 0.001))
		if Input.is_physical_key_pressed(KEY_LEFT):
			_play_t = clampf(_play_t - delta * _scrub_rate(), 0.0, spectrum.single_T - 0.02)
		if Input.is_physical_key_pressed(KEY_RIGHT):
			_play_t = clampf(_play_t + delta * _scrub_rate(), 0.0, spectrum.single_T - 0.02)
		sim_time = _play_t
		sdt = 0.0
	else:
		sim_time += sdt

	# Parameter signatures -> spectrum / terrain / sun refresh.
	var wave_sig := _wave_signature()
	if wave_sig != _wave_sig:
		_wave_sig = wave_sig
		spectrum.build(params)
		_apply_water_uniforms()
		_guide_timer = 0.0
	var terr_sig := _terrain_signature()
	if terr_sig != _terrain_sig:
		_terrain_sig = terr_sig
		_terrain_rebuild_at = _raw_time + 0.15
	if _terrain_rebuild_at > 0.0 and _raw_time >= _terrain_rebuild_at:
		_terrain_rebuild_at = -1.0
		_build_terrain()
		_rebuild_decor()
		_apply_water_uniforms()
		_guide_timer = 0.0
	if _lineup_pending:
		_lineup_pending = false
		surfer.return_to_lineup(sim_time)
		_track.clear()
		_cam_snap = true
	if absf(params.sun_time - _sun_sig) > 0.0005:
		_apply_sun()

	# Water uniforms that change with intensity/sets every frame.
	if _ocean_mat != null:
		_ocean_mat.set_shader_parameter("u_time", sim_time)
		_ocean_mat.set_shader_parameter("u_gamma", params.gamma())
		_ocean_mat.set_shader_parameter("u_foam_intensity", params.break_intensity)
		_ocean_mat.set_shader_parameter("u_group_strength", spectrum.group_strength())
		_ocean_mat.set_shader_parameter("u_stokes_base", spectrum.stokes_base())

	if _single_mode:
		_apply_playback()
		if _touch:
			_touch.update_state(surfer, not _play_playing)
	elif _touch:
		_touch.update_state(surfer, params.paused)
		surfer.update_physics(sdt, _read_move_input(), sim_time)
	_update_wake()

	# Ambience: clouds drift, palms sway, buoys bob on the physics surface.
	for c in _clouds:
		var node: Node3D = c["node"]
		node.position.x = fposmod(float(c["base_x"]) + sim_time * float(c["speed"]) + 320.0, 640.0) - 320.0
	for entry in _palms:
		var pnode: Node3D = entry["node"]
		var ph: float = entry["phase"]
		var sway := sin(sim_time * 1.15 + ph) * (0.012 + absf(params.wind) * 0.03) + params.wind * 0.02
		pnode.rotation.z = sway
		pnode.rotation.x = sin(sim_time * 0.9 + ph * 1.7) * 0.008
	for b in _buoys:
		var bnode: Node3D = b["node"]
		var anchor: Vector3 = b["anchor"]
		var bphase: float = b["phase"]
		var bx := anchor.x + sin(sim_time * 0.05 + bphase) * 3.0
		var bz := anchor.z + cos(sim_time * 0.04 + bphase) * 2.0
		var sample := spectrum.sample_at(bx, bz, sim_time)
		var by: float = sample.height + 0.05
		bnode.global_position = Vector3(bx, by, bz)
		var bn: Vector3 = sample.normal
		var bfwd := Vector3(spectrum.main_dir.x, 0, spectrum.main_dir.y)
		var bflat := bfwd - bn * bfwd.dot(bn)
		if bflat.length() > 0.05:
			var desired := Basis.looking_at(bflat.normalized(), bn) * Basis(Vector3.UP, bphase + sim_time * 0.05)
			var wgt := clampf(delta * 4.0, 0.0, 1.0)
			bnode.global_transform.basis = Basis(bnode.global_transform.basis.get_rotation_quaternion().slerp(desired.get_rotation_quaternion(), wgt))

	_guide_timer += delta
	if params.show_guides and _guide_timer > 0.35:
		_guide_timer = 0.0
		_update_guides()
	elif not params.show_guides and _guide_instance.visible:
		_guide_instance.visible = false

	_poll_camera_keys(delta)
	_update_camera(delta)

	_status_timer += delta
	if _status_timer > 0.08:
		_status_timer = 0.0
		panel.call("update_ride_hud", surfer)
		if panel.call("is_panel_visible"):
			panel.call("set_status", _status_text())
		if _single_mode:
			panel.call("set_timeline", _play_t, spectrum.single_T, _play_playing, _play_speed_value())


func _update_wake() -> void:
	var board := surfer.position
	var nose := -surfer.basis.z
	var tail := board - nose * 0.85
	var strength := 0.0 if surfer.airborne else smoothstep(0.4, 5.0, surfer.vel.length())
	var point := Vector4(tail.x, tail.y, tail.z, strength)
	if _track.is_empty():
		_track.resize(10)
		_track.fill(point)
	if sim_time >= _next_track_sample:
		for i in range(_track.size() - 1, 0, -1):
			_track[i] = _track[i - 1]
		_next_track_sample = sim_time + 0.09
	_track[0] = point
	_ocean_mat.set_shader_parameter("u_board", board)
	_ocean_mat.set_shader_parameter("u_heading", Vector2(nose.x, nose.z).normalized())
	_ocean_mat.set_shader_parameter("u_track", _track)


func _read_move_input() -> Vector2:
	# Steering shouldn't change when the camera turns or orbits.
	var along := 0.0
	var strafe := 0.0
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		along += 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		along -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		strafe += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		strafe -= 1.0
	var movement := Vector2(strafe, along)
	if _touch:
		movement += _touch.movement()
	return movement.clamp(Vector2(-1, -1), Vector2.ONE)


func _status_text() -> String:
	var hgt := surfer.last_h
	var prefix := "PAUSED · " if params.paused else ""
	var cam: String = ["Overview cam", "Follow cam", "Side cam"][_cam_mode]
	return "%s%s · %.0f km/h · face %.1f m\nHs %.1f m · Tp %.1f s · L %.0f m · gamma %.2f · break %.0f m out · %s" % [
		prefix, surfer.state_label, surfer.speed_kmh(), hgt,
		params.wave_height_m, params.swell_period_s, spectrum.peak_length,
		params.gamma(), spectrum.break_u, cam,
	]


# ---------------------------------------------------------------------------
# Input: orbit camera, keys
# ---------------------------------------------------------------------------

func _wave_signature() -> String:
	return _terrain_signature() + "|%.3f|%.2f|%.1f|%.3f|%.3f|%d|%.3f" % [
		params.wave_height_m, params.swell_period_s,
		params.wave_direction_deg, params.steepness, params.wind, params.break_shape, params.curl_pitch,
	]


func _terrain_signature() -> String:
	return "%d|%.3f|%.3f|%.1f|%.2f|%.1f|%.3f" % [
		params.wave_seed, params.tide, params.beach_slope,
		params.bar_position_m, params.sandbar_height, params.deep_depth_m,
		params.break_intensity,
	]


func _refresh_signatures() -> void:
	_wave_sig = _wave_signature()
	_terrain_sig = _terrain_signature()


func _set_camera_mode(m: int) -> void:
	_cam_mode = m
	if panel != null:
		panel.call("set_camera_mode", m)
	match m:
		1: # chase: behind the surfer, looking shoreward at the incoming break
			_cam_yaw = 0.0
			_cam_pitch = 0.31
			_cam_dist = 7.0
		2: # side profile: alongside the surfer so the pitching lip reads in profile
			_cam_yaw = 1.45
			_cam_pitch = 0.14
			_cam_dist = 13.5
		_: # overview of the whole break zone + beach
			_cam_yaw = 0.0
			_cam_pitch = 0.42
			_cam_dist = 72.0
	_cam_snap = true


func _cycle_camera() -> void:
	_set_camera_mode((_cam_mode + 1) % 3)


func _poll_camera_keys(delta: float) -> void:
	if Input.is_physical_key_pressed(KEY_Q):
		_cam_yaw += 1.7 * delta
	if Input.is_physical_key_pressed(KEY_E):
		_cam_yaw -= 1.7 * delta
	if Input.is_physical_key_pressed(KEY_T):
		_cam_pitch = clampf(_cam_pitch + 0.9 * delta, 0.08, 1.35)
	if Input.is_physical_key_pressed(KEY_F):
		_cam_pitch = clampf(_cam_pitch - 0.9 * delta, 0.08, 1.35)
	if Input.is_physical_key_pressed(KEY_Z):
		_cam_dist = clampf(_cam_dist * exp(-1.4 * delta), 6.0, 420.0)
	if Input.is_physical_key_pressed(KEY_X):
		_cam_dist = clampf(_cam_dist * exp(1.4 * delta), 6.0, 420.0)


func _queue_lineup() -> void:
	# Wait until the new spectrum and break location are available.
	_lineup_pending = true
	if _touch:
		_touch.release_all()


func _enable_touch() -> void:
	# Keep the shorter dimension constant as the browser rotates.
	get_window().content_scale_size = Vector2i(720, 720)
	get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	_orbit_dragging = false
	_orbit_btns = 0
	_touch = TouchControls.new()
	panel.add_child(_touch)
	_touch.launch.connect(surfer.request_hop)
	_touch.lineup.connect(_queue_lineup)
	_touch.camera.connect(_cycle_camera)
	_touch.pause.connect(_toggle_pause)
	_touch.lab.connect(func() -> void: panel.call("set_panel_visible", true))
	_touch.orbit.connect(_orbit)
	_touch.skip.connect(_on_transport_skip)
	_touch.ride.connect(_on_transport_jump_ride)
	_touch.set_single_mode(_single_mode)
	panel.call("enable_touch", _touch)
	panel.call("update_ride_hud", surfer)
	_touch.update_state(surfer, params.paused)


func _input(event: InputEvent) -> void:
	# Some browsers only reveal touch capability on first contact.
	if not _touch and event is InputEventScreenTouch and event.pressed and panel != null:
		_enable_touch()
		get_viewport().set_input_as_handled()


func _toggle_pause() -> void:
	if _single_mode:
		_play_playing = not _play_playing
		return
	params.paused = not params.paused
	panel.call("refresh_from_params")
	if _touch:
		_touch.update_state(surfer, params.paused)


func _play_speed_value() -> float:
	return _play_speeds[_play_speed_idx]


func _scrub_rate() -> float:
	return 18.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 6.0


## Single Wave mode on/off. On: force the Single Wave preset (one packet
## wave) and play the baked ride on a scrub-able timeline. Off: restore
## the exact ocean-lab params in effect before, return to lineup.
func _set_single_mode(on: bool) -> void:
	if on == _single_mode:
		return
	var keys := ["wave_height_m", "swell_period_s", "wave_direction_deg", "steepness",
		"set_punch", "wind", "break_intensity", "break_shape", "curl_pitch",
		"bar_position_m", "sandbar_height", "deep_depth_m", "tide", "beach_slope",
		"sun_time", "single_wave"]
	if on:
		_saved_params.clear()
		for k in keys:
			_saved_params[k] = params.get(k)
		params.apply_preset("Single Wave")
		params.paused = false
		spectrum.build(params)
		_build_terrain()
		_rebuild_decor()
		_apply_water_uniforms()
		_refresh_signatures()
		_single_mode = true
		_play_t = 0.0
		_play_playing = true
		_play_speed_idx = 2
		sim_time = 0.0
		_set_camera_mode(2)
		# Elevated profile from just off the rider's shoulder: the
		# curl throws over behind him and the pocket stays visible.
		_cam_yaw = 1.35
		_cam_pitch = 0.10
		_cam_dist = 13.0
		if panel != null:
			panel.call("set_single_mode", true)
			panel.call("refresh_from_params")
			panel.call("set_timeline", 0.0, spectrum.single_T, true, 1.0)
		if _touch != null:
			_touch.set_single_mode(true)
	else:
		for k in keys:
			if _saved_params.has(k):
				params.set(k, _saved_params[k])
		params.single_wave = false
		spectrum.build(params)
		_build_terrain()
		_rebuild_decor()
		_apply_water_uniforms()
		_refresh_signatures()
		_single_mode = false
		if panel != null:
			panel.call("set_single_mode", false)
			panel.call("refresh_from_params")
		if _touch != null:
			_touch.set_single_mode(false)
		_set_camera_mode(1)
		_queue_lineup()


func _apply_playback() -> void:
	var st: Dictionary = SINGLE_RIDE.sample_at_time(sim_time)
	if st.is_empty():
		return
	surfer.ride_distance = float(st["ride_distance"])
	surfer.ride_time = float(st["ride_time"])
	surfer.best_distance = float(st["best_distance"])
	surfer.wave_count = int(st["wave_count"])
	surfer.barrel_time = float(st["barrel_time"])
	surfer.apply_playback_pose(st["pos"], st["vel"], float(st["ride_factor"]),
		float(st["stroke_phase"]), float(st["bank"]), float(st["crouch"]),
		String(st["label"]), sim_time, _last_delta)


func _on_transport_play_toggled() -> void:
	if _single_mode:
		_play_playing = not _play_playing


func _on_transport_restart() -> void:
	_play_t = 0.0
	_cam_snap = true


func _on_transport_jump_ride() -> void:
	_play_t = clampf(float(SINGLE_RIDE.RIDE_START_T), 0.0, spectrum.single_T - 0.02)
	_cam_snap = true


func _on_transport_skip(seconds: float) -> void:
	_play_t = clampf(_play_t + seconds, 0.0, spectrum.single_T - 0.02)
	_cam_snap = true


func _on_transport_scrub(t: float) -> void:
	_play_t = clampf(t, 0.0, spectrum.single_T - 0.02)
	_cam_snap = true


func _on_transport_speed_cycled() -> void:
	_play_speed_idx = (_play_speed_idx + 1) % _play_speeds.size()


func _orbit(delta: Vector2) -> void:
	_cam_yaw -= delta.x * 0.005
	_cam_pitch = clampf(_cam_pitch - delta.y * 0.004, 0.08, 1.35)


func _unhandled_input(event: InputEvent) -> void:
	if _touch and event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_orbit_btns |= 1 << int(mb.button_index)
			else:
				_orbit_btns &= ~(1 << int(mb.button_index))
			_orbit_dragging = _orbit_btns != 0
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_dist = clampf(_cam_dist * 0.9, 6.0, 420.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_dist = clampf(_cam_dist * 1.1, 6.0, 420.0)
	elif event is InputEventMouseMotion and _orbit_dragging:
		var mm := event as InputEventMouseMotion
		_orbit(mm.relative)
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			match k.keycode:
				KEY_C:
					_cycle_camera()
				KEY_H:
					if panel != null:
						var vis: bool = panel.call("is_panel_visible")
						panel.call("set_panel_visible", not vis)
				KEY_G:
					params.show_guides = not params.show_guides
					if panel != null:
						panel.call("refresh_from_params")
					_update_guides()
				KEY_P:
					_toggle_pause()
				KEY_R:
					if _single_mode:
						_play_t = 0.0
					else:
						params.wave_seed = randi_range(1, 100000)
						_queue_lineup()
				KEY_L:
					_queue_lineup()
				KEY_SPACE:
					if _single_mode:
						_play_playing = not _play_playing
					else:
						surfer.request_hop()


func _update_camera(delta: float) -> void:
	if _camera == null:
		return
	var target := Vector3(surfer.pos.x, 1.0, surfer.pos.z + 16.0)
	var yaw := _cam_yaw
	if _cam_mode != 0:
		target = surfer.position + Vector3.UP * 0.85
	if _cam_mode == 1:
		# Look into the turn without swinging all the way round on a cutback.
		var swell := spectrum.main_dir
		var angle := 0.0
		if surfer.riding:
			# Move alongside the shoulder as the board turns across the
			# wave, so the crest behind the rider doesn't hide the board.
			angle = 1.5 * clampf(1.4 * swell.cross(surfer.vel.normalized()), -1.0, 1.0)
			target += Vector3(surfer.vel.x, 0, surfer.vel.y) * 0.22
		_follow_angle = angle if _cam_snap else lerpf(_follow_angle, angle, 1.0 - exp(-delta * 3.5))
		yaw += Vector2.DOWN.angle_to(swell) + _follow_angle
	var pitch := _cam_pitch
	if _cam_mode == 1:
		pitch = minf(pitch + 0.10 * surfer.ride_factor, 1.35)
	var offset := Vector3(
		sin(yaw) * cos(pitch),
		sin(pitch),
		-cos(yaw) * cos(pitch),
	) * _cam_dist
	if _cam_snap:
		_cam_target_smooth = target
		_camera.global_position = target + offset
		_cam_snap = false
	else:
		var wt := 1.0 - exp(-delta * 5.0)
		_cam_target_smooth = _cam_target_smooth.lerp(target, wt)
		var desired := _cam_target_smooth + offset
		var wc := 1.0 - exp(-delta * 9.0)
		_camera.global_position = _camera.global_position.lerp(desired, wc)
	if _cam_mode == 1:
		_camera.position.y = maxf(_camera.position.y, 1.5)
	if _camera.global_position.distance_squared_to(_cam_target_smooth) > 0.01:
		_camera.look_at(_cam_target_smooth, Vector3.UP)


# ---------------------------------------------------------------------------
# Self-test (headless): godot --headless --path . -- --wave-self-test
# ---------------------------------------------------------------------------


func _check_surface_normals() -> bool:
	var spec := WaveSpectrum3D.new()
	spec.build(params)
	# In deep water there is just one branch. Compare the parametric
	# normal with the slope measured directly in world coordinates.
	var steepest := 0.0
	for i in 12:
		var z := -260.0 + i * 3.0
		var n := spec.normal_at(0.0, z, 1.0)
		var slope := spec.height_at(0.0, z + 0.5, 1.0) - spec.height_at(0.0, z - 0.5, 1.0)
		if not n.is_finite() or absf(slope * n.y + n.z) > 0.035:
			return false
		steepest = maxf(steepest, absf(n.z))
	return steepest > 0.03


func _check_propagation(spec: WaveSpectrum3D) -> bool:
	var p := spec.params
	var variance := 0.0
	for i in WaveSpectrum3D.N_MAIN:
		variance += 0.5 * spec.amps[i] * spec.amps[i]
	if absf(4.0 * sqrt(variance) - spec.hs) > 0.001:
		return false
	for depth in [0.5, 1.0, 4.0, 15.0, 35.0]:
		var k := spec.local_k(depth)
		if absf(k * tanh(k * depth) - spec.peak_k) > 0.00001:
			return false
	if absf(spec.break_u - spec.break_u_at(0.0)) > 0.01:
		return false
	if absf(spec.hs_local(spec.break_depth) - p.gamma() * spec.break_depth) > 0.01:
		return false
	for x in [-75.0, 0.0, 75.0]:
		var shore := TerrainProfile.shore_z_at(x, p)
		var previous := INF
		for i in range(1, 270):
			var z := shore - i
			var phase := spec._peak_coordinate(x, z)
			if not is_finite(phase) or phase >= previous:
				return false
			previous = phase
			var pt := spec.surface_point_raw(x, z, 2.0)
			if Vector2(pt.x - x, pt.z - z).length() > spec.displacement_limit + 0.001:
				return false
	return true


func _run_self_test() -> int:
	var ok := _check_surface_normals()
	if not ok:
		print("WAVE3D_SELF_TEST wave normals disagree with measured slopes")
	for preset_name in OceanParams.preset_names():
		var p := OceanParams.new()
		p.apply_preset(String(preset_name))
		var spec := WaveSpectrum3D.new()
		spec.build(p)
		if not _check_propagation(spec):
			print("WAVE3D_SELF_TEST propagation failed on ", preset_name)
			ok = false
		var finite := true
		var x := -200.0
		while x <= 200.0 and finite:
			var z := -260.0
			while z <= 60.0:
				var h := spec.height_at(x, z, 1.37)
				var e := TerrainProfile.elevation_at(x, z, p)
				if is_nan(h) or is_inf(h) or is_nan(e) or is_inf(e):
					finite = false
					break
				z += 40.0
			x += 40.0
		if not finite:
			ok = false
			print("WAVE3D_SELF_TEST preset '", preset_name, "' non-finite heights")
			continue
		# --- curl + shoreline diagnostics -----------------------------------
		var shore0 := TerrainProfile.shore_z_at(0.0, p)
		var pitch_max := 0.0
		var overhang_pts := 0
		var covered_pts := 0
		var max_sep := 0.0
		var below_bed := 0
		var runup := 0.0
		for tt in [0.7, 2.6]:
			var gx := -24.0
			while gx <= 24.0:
				var gz := shore0 - spec.break_u - 30.0
				var gz_end := shore0 + 20.0
				while gz <= gz_end:
					var sample := spec.sample_at(gx, gz, tt, -INF)
					var hh: float = sample.height + sample.overhead
					var bed := TerrainProfile.seabed_elevation_at(gx, gz, p)
					if hh < bed - 0.03:
						below_bed += 1
					if hh - bed > 0.4:
						runup = maxf(runup, gz - shore0)
					pitch_max = maxf(pitch_max, sample.pitch_on)
					if sample.covered > 0.25:
						covered_pts += 1
					var e := 0.6
					var pa := spec.surface_point_raw(gx - e, gz, tt)
					var pb := spec.surface_point_raw(gx + e, gz, tt)
					var pc := spec.surface_point_raw(gx, gz - e, tt)
					var pd := spec.surface_point_raw(gx, gz + e, tt)
					if (pd - pc).cross(pb - pa).y < 0.0:
						overhang_pts += 1
						var pc0 := spec.surface_point_raw(gx, gz, tt)
						var cc2 := spec.curl_at(pc0.x, pc0.z, tt)
						max_sep = maxf(max_sep, cc2.y)
						if cc2.z > 0.25:
							covered_pts += 1
					gz += 1.5
				gx += 8.0
		print("WAVE3D preset '", preset_name, "' curl pitch_max=", snappedf(pitch_max, 0.01),
			" overhang=", overhang_pts, " covered=", covered_pts,
			" max_sep=", snappedf(max_sep, 2), " runup_m=", snappedf(runup, 1), " below_bed=", below_bed)
		if below_bed > 0:
			ok = false
			print("WAVE3D_SELF_TEST preset '", preset_name, "' surface sank below seabed")
		if String(preset_name) == "Heavy Barrel" and covered_pts == 0:
			ok = false
			print("WAVE3D_SELF_TEST Heavy Barrel produced no covered (tube) points")
		var s := Surfer3D.new()
		s.setup(p, spec, Vector3(0, 0, -90))
		s.return_to_lineup(0.0)
		var start := s.pos
		var carved := false
		var launched := false
		for i in 60 * 25:
			var inp := Vector2.DOWN # positive y = paddle in / trim
			if i >= 60 * 8:
				inp = Vector2(sin(float(i) * 0.01), cos(float(i) * 0.008))
			elif s.riding and s.ride_time >= 0.9 and s.ride_time < 1.35:
				inp.x = 1.0
			# A lip can arrive mid-turn. Space is independent of steering.
			if s.can_hop and not launched:
				s.request_hop()
				launched = s.airborne
			s.update_physics(1.0 / 60.0, inp, float(i + 1) / 60.0)
			if s.riding and spec.main_dir.angle_to(s.vel) > 0.45:
				carved = true
			if not s.pos.is_finite() or not s.vel.is_finite() or not s.basis.is_finite():
				ok = false
				print("WAVE3D_SELF_TEST preset '", preset_name, "' surfer non-finite")
				break
		var moved := Vector2(s.pos.x - start.x, s.pos.z - start.z).length()
		print("WAVE3D preset '", preset_name, "' Hs=", p.wave_height_m,
			" L=", snappedi(spec.peak_length, 1), " break_u=", snappedi(spec.break_u, 1),
			" break_depth=", snappedf(spec.break_depth, 0.1),
			" surfer_moved=", snappedi(moved, 1), " best_m=", roundi(s.best_distance))
		if moved < 3.0 or s.best_distance < 8.0 or not carved:
			ok = false
			print("WAVE3D_SELF_TEST failed takeoff or carve on ", preset_name)
		if preset_name == "Fun Beach Break" and not launched:
			ok = false
			print("WAVE3D_SELF_TEST failed lip launch")
		var best := s.best_distance
		s.return_to_lineup(25.0)
		var reset_pos := s.pos
		p.paused = true
		s.update_physics(0.1, Vector2.DOWN, 25.0)
		p.paused = false
		if s.riding or s.airborne or s.wiped_out or s.pos != reset_pos or s.vel != Vector2.ZERO or s.best_distance != best:
			ok = false
			print("WAVE3D_SELF_TEST lineup or pause failed")
		for i in 60:
			s.update_physics(1.0 / 60.0, Vector2.ZERO, 25.0 + (i + 1) / 60.0)
		if s.riding:
			ok = false
			print("WAVE3D_SELF_TEST caught a wave without paddling")
		s.free()
	# --- Single Wave mode: the packet must tube, and the baked ride be sane.
	var sp := OceanParams.new()
	sp.apply_preset("Single Wave")
	var sspec := WaveSpectrum3D.new()
	sspec.build(sp)
	var tube_found := false
	var stt := 0.0
	while stt <= sspec.single_T and not tube_found:
		var sgx := -60.0
		while sgx <= 60.0 and not tube_found:
			var sshore := TerrainProfile.shore_z_at(sgx, sp)
			var sgz := sshore - sspec.break_u - 12.0
			while sgz <= sshore + 10.0:
				var ssmp := sspec.sample_at(sgx, sgz, stt, -INF)
				if float(ssmp.covered) > 0.25 and float(ssmp.overhead) > 1.2:
					tube_found = true
					break
				sgz += 2.0
			sgx += 10.0
		stt += 0.5
	if not tube_found:
		ok = false
		print("WAVE3D_SELF_TEST Single Wave produced no tube in its cycle")
	var ride_mid: Dictionary = SINGLE_RIDE.sample_at_time(sspec.single_T * 0.5)
	var barrel_found := false
	for ri in SINGLE_RIDE.sample_count():
		if "barrel" in String(SINGLE_RIDE.STATE[ri]):
			barrel_found = true
			break
	if SINGLE_RIDE.sample_count() < 100 or ride_mid.is_empty() \
			or not (ride_mid["pos"] as Vector3).is_finite() or not barrel_found:
		ok = false
		print("WAVE3D_SELF_TEST baked Single Wave ride data invalid")
	print("WAVE3D Single Wave tube=", tube_found, " ride_samples=", SINGLE_RIDE.sample_count(),
		" barrel=", barrel_found, " T=", snappedf(sspec.single_T, 0.1))
	print("WAVE3D_SELF_TEST ", "PASS" if ok else "FAIL")
	return 0 if ok else 1
