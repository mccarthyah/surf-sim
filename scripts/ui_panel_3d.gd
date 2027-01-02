extends CanvasLayer
## "Wave Lab 3D" control panel: spectrum / breaking / bathymetry sliders,
## presets, camera mode, live read-out. Built in code (scene stays a stub).

signal ocean_changed
signal camera_mode_requested(mode: int)
signal single_mode_requested(on: bool)
signal transport_play_toggled
signal transport_restart
signal transport_jump_ride
signal transport_skip(seconds: float)
signal transport_scrub(t: float)
signal transport_speed_cycled

const SINGLE_HELP := "Bottom bar: Play/Pause, -2s / +2s, Ride (jump to takeoff), drag the slider to scrub time, 1x cycles speed.\nMouse/touch: drag to orbit, wheel to zoom.\nKeys (click the water first): Space play/pause, arrow keys scrub, R restart, C camera, H panel."
const FREE_HELP := "WASD / arrow keys paddle and steer - you stand up automatically on takeoff. Space launches off the lip, L returns to the lineup, C cycles camera, drag orbits, wheel zooms.\n\nTouch: on-screen paddle/trim/air buttons, drag the water to orbit.\nTick Single wave ride above for the replay transport bar (play, scrub, rewind)."
const TOUCH_SINGLE_HELP := "Big buttons bottom-left: -2s, Play/Pause, +2s, Ride. Drag the slider in the bottom bar to scrub time. Drag empty water to orbit the camera. Camera and Wave Lab are top-right."

const INK := Color(0.09, 0.23, 0.29)
const TEAL := Color(0.05, 0.48, 0.62)
const TEAL_DARK := Color(0.03, 0.36, 0.48)
const CREAM := Color(1.0, 0.98, 0.93, 0.96)

var params: OceanParams
var _root: PanelContainer
var _fab: Button
var _summary: VBoxContainer
var _settings: VBoxContainer
var _hud: PanelContainer
var _shortcuts: Label
var _help: Label
var _touch: Control
var _status_label: Label
var _ride_state: Label
var _speed: Label
var _stats: Label
var _hint: Label
var _pause_button: Button
var _guides_check: CheckBox
var _shape_option: OptionButton
var _camera_buttons: Array[Button] = []
var _sliders: Dictionary = {}
var _preset_buttons: Array[Button] = []
var _random_button: Button
var _single_check: CheckBox
var _single_on := false
var _transport: PanelContainer
var _tl_slider: HSlider
var _tl_label: Label
var _play_button: Button
var _speed_button: Button
var _timeline_guard := false
var _help_card: PanelContainer
var _help_body: Label
var _value_labels: Dictionary = {}


func _box_style(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(16)
	s.content_margin_left = 14.0
	s.content_margin_right = 14.0
	s.content_margin_top = 12.0
	s.content_margin_bottom = 12.0
	s.shadow_color = Color(0.02, 0.12, 0.16, 0.35)
	s.shadow_size = 6
	s.shadow_offset = Vector2(0, 3)
	return s


func _make_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 13)
	var normal := StyleBoxFlat.new()
	normal.bg_color = TEAL
	normal.set_corner_radius_all(10)
	normal.content_margin_top = 7.0
	normal.content_margin_bottom = 7.0
	normal.content_margin_left = 10.0
	normal.content_margin_right = 10.0
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = TEAL_DARK.lightened(0.12)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = TEAL_DARK
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	return b


func _make_label(text: String, size: int = 14, color: Color = INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func setup(p: OceanParams) -> void:
	params = p

	_root = PanelContainer.new()
	_root.anchor_left = 1.0
	_root.anchor_right = 1.0
	_root.anchor_top = 0.0
	_root.anchor_bottom = 1.0
	_root.offset_left = -308.0
	_root.offset_right = -12.0
	_root.offset_top = 12.0
	_root.offset_bottom = -12.0
	_root.add_theme_stylebox_override("panel", _box_style(CREAM, Color(0.05, 0.48, 0.62, 0.55)))
	add_child(_root)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	_root.add_child(outer)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	outer.add_child(header)
	var title_box := VBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 0)
	header.add_child(title_box)
	title_box.add_child(_make_label("WAVE LAB 3D", 22, TEAL_DARK))
	title_box.add_child(_make_label("Ocean + beach physics", 12, Color(0.35, 0.5, 0.55)))
	var hide_btn := _make_button("Hide")
	hide_btn.pressed.connect(func() -> void: set_panel_visible(false))
	header.add_child(hide_btn)

	_status_label = _make_label("", 13, INK)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.custom_minimum_size = Vector2(0, 56)
	_summary = VBoxContainer.new()
	_summary.add_theme_constant_override("separation", 8)
	outer.add_child(_summary)
	_summary.add_child(_status_label)
	_summary.add_child(HSeparator.new())
	_single_check = CheckBox.new()
	_single_check.text = "Single wave ride (scrub-able tube)"
	_single_check.focus_mode = Control.FOCUS_NONE
	_single_check.add_theme_font_size_override("font_size", 14)
	_single_check.add_theme_color_override("font_color", INK)
	_single_check.add_theme_color_override("font_unpressed_color", INK)
	_single_check.add_theme_color_override("font_pressed_color", INK)
	_single_check.add_theme_color_override("font_hover_color", INK)
	_single_check.toggled.connect(func(on: bool) -> void: single_mode_requested.emit(on))
	_summary.add_child(_single_check)
	_summary.add_child(HSeparator.new())

	_summary.add_child(_make_label("PRESETS", 13, TEAL_DARK))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	_summary.add_child(grid)
	for preset_name in OceanParams.preset_names():
		var btn := _make_button(preset_name)
		var pname: String = preset_name
		btn.pressed.connect(func() -> void:
			params.apply_preset(pname)
			ocean_changed.emit()
			refresh_from_params())
		_preset_buttons.append(btn)
		grid.add_child(btn)
	_summary.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	scroll.add_child(body)
	_settings = body

	_section(body, "WAVE SPECTRUM")
	_add_slider(body, "wave_height_m", "Wave height Hs", 0.3, 5.0, 0.05)
	_add_slider(body, "swell_period_s", "Swell period Tp", 4.0, 16.0, 0.1)
	_add_slider(body, "wave_direction_deg", "Wave direction", -45.0, 45.0, 1.0)
	_add_slider(body, "steepness", "Steepness / crest sharpness", 0.6, 1.5, 0.01)
	_add_slider(body, "set_punch", "Set-wave punch (groups)", 1.0, 1.9, 0.05)
	_add_slider(body, "wind", "Wind", -1.0, 1.0, 0.01)

	_section(body, "BREAKING & BATHYMETRY")
	var shape_row := HBoxContainer.new()
	shape_row.add_theme_constant_override("separation", 8)
	body.add_child(shape_row)
	var shape_label := _make_label("Break shape", 14)
	shape_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shape_row.add_child(shape_label)
	_shape_option = OptionButton.new()
	_shape_option.focus_mode = Control.FOCUS_NONE
	_shape_option.add_theme_font_size_override("font_size", 13)
	_shape_option.add_item("Spilling", OceanParams.BREAK_SPILLING)
	_shape_option.add_item("Plunging", OceanParams.BREAK_PLUNGING)
	_shape_option.add_item("Heavy closeout", OceanParams.BREAK_HEAVY)
	_shape_option.item_selected.connect(func(idx: int) -> void: params.break_shape = idx)
	shape_row.add_child(_shape_option)
	_add_slider(body, "break_intensity", "Break intensity (foam)", 0.0, 1.0, 0.01)
	_add_slider(body, "curl_pitch", "Curl / lip pitch", 0.0, 1.6, 0.01)
	_add_slider(body, "bar_position_m", "Sandbar position offshore", 25.0, 150.0, 1.0)
	_add_slider(body, "sandbar_height", "Sandbar height", 0.0, 2.5, 0.05)
	_add_slider(body, "deep_depth_m", "Offshore depth", 6.0, 40.0, 0.5)

	_section(body, "BEACH & LIGHT")
	_add_slider(body, "beach_slope", "Beach slope", 0.0, 1.0, 0.01)
	_add_slider(body, "tide", "Tide", -1.0, 1.0, 0.01)
	_add_slider(body, "sun_time", "Time of day", 0.0, 1.0, 0.01)
	_add_slider(body, "sim_speed", "Sim speed", 0.25, 2.0, 0.05)

	outer.add_child(HSeparator.new())

	_guides_check = CheckBox.new()
	_guides_check.text = "Show break-line guide"
	_guides_check.focus_mode = Control.FOCUS_NONE
	_guides_check.add_theme_font_size_override("font_size", 13)
	_guides_check.add_theme_color_override("font_color", INK)
	_guides_check.toggled.connect(func(on: bool) -> void: params.show_guides = on)
	outer.add_child(_guides_check)

	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 6)
	outer.add_child(cam_row)
	var cam_label := _make_label("CAMERA", 11, Color(0.35, 0.55, 0.6))
	cam_row.add_child(cam_label)
	for ci in 3:
		var b := _make_button(["Overview", "Follow", "Side"][ci])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.modulate = Color(1.3, 1.3, 1.3) if ci == 0 else Color(0.8, 0.85, 0.9)
		var mode := ci
		b.pressed.connect(func() -> void: camera_mode_requested.emit(mode))
		cam_row.add_child(b)
		_camera_buttons.append(b)

	var foot_row := HBoxContainer.new()
	foot_row.add_theme_constant_override("separation", 6)
	outer.add_child(foot_row)
	_pause_button = _make_button("Pause")
	_pause_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pause_button.pressed.connect(func() -> void:
		params.paused = not params.paused
		refresh_from_params())
	foot_row.add_child(_pause_button)
	var random_btn := _make_button("Random ocean")
	random_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	random_btn.pressed.connect(func() -> void:
		params.wave_seed = int(Time.get_unix_time_from_system()) % 100000 + randi() % 1000
		ocean_changed.emit())
	_random_button = random_btn
	foot_row.add_child(random_btn)

	_help = _make_label(SINGLE_HELP, 11, Color(0.4, 0.52, 0.56))
	_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_help)

	_fab = _make_button("Controls / Wave Lab  [H]")
	_fab.add_theme_font_size_override("font_size", 15)
	_fab.anchor_left = 1.0
	_fab.anchor_right = 1.0
	_fab.anchor_top = 0.0
	_fab.anchor_bottom = 0.0
	_fab.offset_left = -216.0
	_fab.offset_right = -12.0
	_fab.offset_top = 12.0
	_fab.offset_bottom = 52.0
	_fab.visible = false
	_fab.pressed.connect(func() -> void: set_panel_visible(true))
	add_child(_fab)

	_build_ride_hud()
	_build_transport()
	_build_help_card()
	refresh_from_params()


func _build_ride_hud() -> void:
	_hud = PanelContainer.new()
	_hud.position = Vector2(16, 12)
	_hud.custom_minimum_size.x = 356
	var style := _box_style(Color(0.015, 0.12, 0.17, 0.9), Color(0.48, 0.94, 0.85))
	style.set_border_width_all(0)
	style.border_width_left = 4
	style.set_corner_radius_all(9)
	_hud.add_theme_stylebox_override("panel", style)
	add_child(_hud)
	var stack := VBoxContainer.new()
	_hud.add_child(stack)
	var row := HBoxContainer.new()
	stack.add_child(row)
	_ride_state = _make_label("", 21, Color.WHITE)
	_ride_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_ride_state)
	_speed = _make_label("", 18, Color(0.5, 1, 0.88))
	row.add_child(_speed)
	_stats = _make_label("", 14, Color(0.8, 0.9, 0.95))
	stack.add_child(_stats)
	_hint = _make_label("", 15, Color(1.0, 0.86, 0.56))
	stack.add_child(_hint)
	_shortcuts = _make_label("L  lineup     C  camera     H  wave lab     P  pause", 12, Color(0.61, 0.8, 0.85))
	stack.add_child(_shortcuts)


func enable_touch(controls: Control) -> void:
	_touch = controls
	_touch.call("set_single_mode", _single_on)
	if _single_on:
		if _help_card != null:
			_help_card.visible = false
		if _help_body != null:
			_help_body.text = TOUCH_SINGLE_HELP
	_push_touch_exclusions()
	_help.hide()
	_shortcuts.hide()
	_ride_state.add_theme_font_size_override("font_size", 29)
	_speed.add_theme_font_size_override("font_size", 26)
	_stats.add_theme_font_size_override("font_size", 21)
	_hint.add_theme_font_size_override("font_size", 23)
	# Scroll the presets along with the sliders on short screens.
	_summary.reparent(_settings)
	_settings.move_child(_summary, 0)
	_root.scale = Vector2(1.7, 1.7)
	_root.offset_left = -12.0 - 312.0 * _root.scale.x
	_root.offset_right = _root.offset_left + 312.0
	for b in _root.find_children("*", "Button", true, false):
		b.custom_minimum_size.y = 44
	for slider in _sliders.values():
		slider.custom_minimum_size.y = 36
	get_viewport().size_changed.connect(_fit_touch_ui)
	_fit_touch_ui()
	set_panel_visible(is_panel_visible())


func _fit_touch_ui() -> void:
	var screen := get_viewport().get_visible_rect().size
	_root.offset_bottom = (screen.y - 24) / _root.scale.y - screen.y + 12
	var wide := screen.x >= 1120.0
	_hud.position = Vector2(26 if wide else (screen.x - 536) * 0.5, 20)
	_hud.custom_minimum_size.x = 486 if wide else 536
	_hud.reset_size()


func update_ride_hud(rider: Surfer3D) -> void:
	_ride_state.text = "Paused" if params.paused else rider.state_label
	_speed.text = "%.0f km/h" % rider.speed_kmh()
	_stats.text = "Wave %d    /    %.1f s    /    %.0f m    /    Best %.0f m" % [
		rider.wave_count, rider.ride_time, rider.ride_distance, rider.best_distance]
	if _touch:
		if params.paused:
			_hint.text = "Tap Play to resume"
		elif rider.grounded or rider.wiped_out:
			_hint.text = "Tap Lineup for another wave"
		elif rider.airborne:
			_hint.text = "Land on the face"
		elif rider.can_hop:
			_hint.text = "Tap Air to launch off the lip"
		elif rider.riding:
			_hint.text = "Hold Trim and steer to carve"
		elif rider.can_catch:
			_hint.text = "Paddle now to catch the wave!"
		else:
			_hint.text = "Hold Paddle to catch a wave"
	elif params.paused:
		_hint.text = "Press P to resume"
	elif rider.wiped_out:
		_hint.text = "Recovering…   L for a fresh wave"
	elif rider.grounded:
		_hint.text = "S paddle out   ·   L return to the lineup"
	elif rider.airborne:
		_hint.text = "Land on the face"
	elif rider.can_hop:
		_hint.text = "Space launch   ·   A / D carve   ·   S brake"
	elif rider.riding:
		_hint.text = "A / D carve   ·   W trim   ·   S brake"
	elif rider.can_catch:
		_hint.text = "Paddle now!   Hold W to catch the wave"
	else:
		_hint.text = "Hold W to paddle in   ·   S paddle out"
	if _single_on:
		_hint.text = "Space play/pause · arrows scrub · C camera"


func _section(parent: VBoxContainer, title: String) -> void:
	parent.add_child(_make_label(title, 14, TEAL_DARK))


func _add_slider(parent: VBoxContainer, key: String, label_text: String, lo: float, hi: float, step: float) -> void:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 1)
	parent.add_child(block)
	var row := HBoxContainer.new()
	block.add_child(row)
	var lab := _make_label(label_text, 13)
	lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lab)
	var val := _make_label("", 13, TEAL_DARK)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val.custom_minimum_size = Vector2(88, 0)
	row.add_child(val)
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = float(params.get(key))
	slider.focus_mode = Control.FOCUS_NONE
	slider.custom_minimum_size = Vector2(0, 22)
	var k := key
	slider.value_changed.connect(func(v: float) -> void:
		params.set(k, v)
		_update_value_label(k))
	block.add_child(slider)
	_sliders[key] = slider
	_value_labels[key] = val
	_update_value_label(key)


func _update_value_label(key: String) -> void:
	if _value_labels.has(key):
		(_value_labels[key] as Label).text = _format_value(key, float(params.get(key)))


func refresh_from_params() -> void:
	if params == null:
		return
	for key in _sliders.keys():
		(_sliders[key] as HSlider).set_value_no_signal(float(params.get(key)))
		_update_value_label(key)
	if _shape_option != null:
		_shape_option.selected = params.break_shape
	if _guides_check != null:
		_guides_check.set_pressed_no_signal(params.show_guides)
	if _pause_button != null:
		_pause_button.text = "Resume" if params.paused else "Pause"


func set_camera_mode(mode: int) -> void:
	for i in _camera_buttons.size():
		_camera_buttons[i].modulate = Color(1.3, 1.3, 1.3) if i == mode else Color(0.8, 0.85, 0.9)


func set_status(text: String) -> void:
	if _status_label != null and _status_label.text != text:
		_status_label.text = text


func set_panel_visible(v: bool) -> void:
	if _root != null:
		_root.visible = v
	if _fab != null:
		_fab.visible = not v and not _touch
	if _touch:
		_touch.visible = not v
		_hud.visible = not v


func is_panel_visible() -> bool:
	return _root != null and _root.visible


func _format_value(key: String, v: float) -> String:
	match key:
		"wave_height_m":
			return "%.2f m" % v
		"swell_period_s":
			return "%.1f s" % v
		"wave_direction_deg":
			return "%+d°" % int(round(v))
		"steepness", "set_punch", "sim_speed":
			return "%.2f×" % v
		"break_intensity":
			return "%d%%" % int(round(v * 100.0))
		"bar_position_m":
			return "%d m" % int(round(v))
		"sandbar_height":
			return "%.2f m" % v
		"deep_depth_m":
			return "%.1f m" % v
		"wind":
			if absf(v) < 0.12:
				return "Calm"
			if v < 0.0:
				return "Offshore %d%%" % int(round(-v * 100.0))
			return "Onshore %d%%" % int(round(v * 100.0))
		"tide":
			var name := "Mid"
			if v < -0.45:
				name = "Low"
			elif v > 0.45:
				name = "High"
			return "%s %+d%%" % [name, int(round(v * 100.0))]
		"beach_slope":
			var name2 := "Medium"
			if v < 0.33:
				name2 = "Gentle"
			elif v > 0.66:
				name2 = "Steep"
			return "%s %d%%" % [name2, int(round(v * 100.0))]
		"sun_time":
			if v < 0.22:
				return "Morning"
			if v < 0.6:
				return "Midday"
			if v < 0.85:
				return "Afternoon"
			return "Sunset"
	return "%.2f" % v

func _build_transport() -> void:
	_transport = PanelContainer.new()
	_transport.anchor_left = 0.5
	_transport.anchor_right = 0.5
	_transport.anchor_top = 1.0
	_transport.anchor_bottom = 1.0
	_transport.offset_left = -352.0
	_transport.offset_right = 352.0
	_transport.offset_top = -68.0
	_transport.offset_bottom = -12.0
	_transport.add_theme_stylebox_override("panel", _box_style(Color(0.015, 0.12, 0.17, 0.92), Color(0.48, 0.94, 0.85, 0.9)))
	add_child(_transport)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_transport.add_child(row)
	var restart_btn := _make_button("Restart")
	restart_btn.custom_minimum_size.x = 64
	restart_btn.pressed.connect(func() -> void: transport_restart.emit())
	row.add_child(restart_btn)
	var back_btn := _make_button("-2s")
	back_btn.custom_minimum_size.x = 42
	back_btn.pressed.connect(func() -> void: transport_skip.emit(-2.0))
	row.add_child(back_btn)
	_play_button = _make_button("Pause")
	_play_button.custom_minimum_size.x = 58
	_play_button.pressed.connect(func() -> void: transport_play_toggled.emit())
	row.add_child(_play_button)
	var fwd_btn := _make_button("+2s")
	fwd_btn.custom_minimum_size.x = 42
	fwd_btn.pressed.connect(func() -> void: transport_skip.emit(2.0))
	row.add_child(fwd_btn)
	var ride_btn := _make_button("Ride")
	ride_btn.custom_minimum_size.x = 48
	ride_btn.pressed.connect(func() -> void: transport_jump_ride.emit())
	row.add_child(ride_btn)
	_tl_slider = HSlider.new()
	_tl_slider.min_value = 0.0
	_tl_slider.max_value = 40.0
	_tl_slider.step = 0.05
	_tl_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tl_slider.focus_mode = Control.FOCUS_NONE
	_tl_slider.value_changed.connect(func(v: float) -> void:
		if not _timeline_guard:
			transport_scrub.emit(v))
	row.add_child(_tl_slider)
	_tl_label = _make_label("0.0s / 0.0s", 13, Color.WHITE)
	_tl_label.custom_minimum_size.x = 108
	_tl_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(_tl_label)
	_speed_button = _make_button("1x")
	_speed_button.custom_minimum_size.x = 44
	_speed_button.pressed.connect(func() -> void: transport_speed_cycled.emit())
	row.add_child(_speed_button)
	var help_btn := _make_button("? Controls")
	help_btn.custom_minimum_size.x = 78
	help_btn.pressed.connect(func() -> void:
		if _help_card != null:
			_help_card.visible = not _help_card.visible
		_push_touch_exclusions())
	row.add_child(help_btn)
	_transport.visible = false


## Single Wave mode UI state: transport bar shown, ocean-lab controls
## locked (the baked ride is tuned to the Single Wave preset).
func set_single_mode(on: bool) -> void:
	_single_on = on
	if _single_check != null:
		_single_check.set_pressed_no_signal(on)
	if _transport != null:
		_transport.visible = on
	for b in _preset_buttons:
		b.disabled = on
	if _random_button != null:
		_random_button.disabled = on
	if _pause_button != null:
		_pause_button.disabled = on
	if _shape_option != null:
		_shape_option.disabled = on
	for key in _sliders.keys():
		(_sliders[key] as HSlider).editable = not on
	if _help_body != null:
		_help_body.text = (TOUCH_SINGLE_HELP if _touch != null else SINGLE_HELP) if on else FREE_HELP
	if _help != null:
		_help.text = _help_body.text if _help_body != null else _help.text
	if on and _touch != null and _help_card != null:
		_help_card.visible = false
	_push_touch_exclusions()


func set_timeline(t: float, total: float, playing: bool, speed_mult: float) -> void:
	if _transport == null:
		return
	_push_touch_exclusions()
	_timeline_guard = true
	_tl_slider.max_value = total
	_tl_slider.set_value_no_signal(t)
	_timeline_guard = false
	_tl_label.text = "%.1fs / %.1fs" % [t, total]
	_play_button.text = "Pause" if playing else "Play"
	_speed_button.text = "%sx" % str(speed_mult)

## On-screen controls card, visible at load so the transport bar, camera
## and keyboard shortcuts are discoverable without opening the panel.
## Reopen any time with the "? Controls" button on the transport bar
## (or the panel button in free-surf mode).
func _build_help_card() -> void:
	_help_card = PanelContainer.new()
	_help_card.anchor_left = 0.0
	_help_card.anchor_right = 0.0
	_help_card.anchor_top = 1.0
	_help_card.anchor_bottom = 1.0
	_help_card.offset_left = 12.0
	_help_card.offset_right = 432.0
	_help_card.offset_top = -302.0
	_help_card.offset_bottom = -84.0
	_help_card.add_theme_stylebox_override("panel", _box_style(Color(0.015, 0.12, 0.17, 0.95), Color(0.48, 0.94, 0.85, 0.9)))
	add_child(_help_card)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_help_card.add_child(vbox)
	vbox.add_child(_make_label("How to control the sim", 16, Color(0.55, 0.95, 0.88)))
	_help_body = _make_label(SINGLE_HELP, 13, Color.WHITE)
	_help_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_help_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_help_body)
	var close_row := HBoxContainer.new()
	vbox.add_child(close_row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_row.add_child(spacer)
	var got_btn := _make_button("Got it - hide")
	got_btn.pressed.connect(func() -> void:
		_help_card.visible = false
		_push_touch_exclusions())
	close_row.add_child(got_btn)

## Tell the touch tracker which rects belong to GUI widgets so touches
## on the transport bar / help card scrub and tap instead of orbiting.
func _push_touch_exclusions() -> void:
	if _touch == null:
		return
	var rects: Array = []
	if _transport != null and _transport.visible:
		rects.append(_transport.get_global_rect())
	if _help_card != null and _help_card.visible:
		rects.append(_help_card.get_global_rect())
	_touch.call("set_exclusions", rects)
