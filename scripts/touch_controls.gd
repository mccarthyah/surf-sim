extends Control
## Gameplay touches are tracked by finger, independently of Godot's
## single emulated mouse pointer (still used for the Wave Lab widgets).

signal launch
signal lineup
signal camera
signal pause
signal lab
signal orbit(delta: Vector2)

const NORMAL := Color(0.02, 0.15, 0.21, 0.82)
const MINT := Color(0.42, 0.96, 0.83)
const GOLD := Color(1.0, 0.79, 0.39)
const HELD := Color(0.06, 0.59, 0.65)
const MOUSE := -1

var _buttons: Dictionary[String, Button] = {}
var _fingers: Dictionary[int, String] = {}
var _paused := false
var _air_ready := false


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for action in ["left", "right", "out", "paddle", "air", "lineup", "camera", "pause", "lab"]:
		var b := Button.new()
		b.mouse_filter = MOUSE_FILTER_IGNORE
		b.focus_mode = FOCUS_NONE
		b.toggle_mode = true
		b.text = action.capitalize()
		b.add_theme_font_size_override("font_size", 24)
		b.add_theme_stylebox_override("normal", _style(NORMAL))
		b.add_theme_stylebox_override("pressed", _style(HELD))
		b.add_theme_color_override("font_pressed_color", Color.WHITE)
		add_child(b)
		_buttons[action] = b
	for key in ["left", "right"]:
		_buttons[key].text = "‹" if key == "left" else "›"
		_buttons[key].add_theme_font_size_override("font_size", 86)
	_buttons.lab.text = "Wave Lab"
	_buttons.paddle.add_theme_stylebox_override("normal", _style(MINT))
	_buttons.paddle.add_theme_color_override("font_color", NORMAL.darkened(0.4))
	_buttons.paddle.add_theme_font_size_override("font_size", 28)
	resized.connect(_layout)
	visibility_changed.connect(release_all)
	_layout()


func _style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(36)
	style.set_border_width_all(2)
	style.border_color = Color(1, 1, 1, 0.55)
	return style


func _layout() -> void:
	release_all()
	var w := size.x
	var h := size.y
	var edge := 36.0
	var bottom := h - 54.0
	_place("left", edge, bottom - 126, 124, 126)
	_place("right", edge + 138, bottom - 126, 124, 126)
	_place("paddle", w - edge - 166, bottom - 144, 166, 144)
	_place("out", w - edge - 302, bottom - 106, 122, 106)
	_place("air", w - edge - 284, bottom - 228, 104, 104)
	var wide := w >= 1120.0
	var x := w - edge - 536 if wide else (w - 536) * 0.5
	var y := 24.0 if wide else 164.0
	for key in ["lineup", "camera", "pause", "lab"]:
		var width := 146 if key == "lab" else 120
		_place(key, x, y, width, 80)
		x += width + 10


func _place(key: String, x: float, y: float, w: float, h: float) -> void:
	_buttons[key].position = Vector2(x, y)
	_buttons[key].size = Vector2(w, h)


func update_state(rider: Surfer3D, paused: bool) -> void:
	if paused != _paused:
		release_all()
		_paused = paused
		_buttons.pause.text = "Play" if paused else "Pause"
	_buttons.paddle.text = "Trim" if rider.riding else "Paddle"
	_buttons.out.text = "Brake" if rider.riding else "Out"
	var ready := rider.can_hop and not paused
	if ready != _air_ready:
		_air_ready = ready
		_buttons.air.add_theme_stylebox_override("normal", _style(GOLD if ready else NORMAL))
		_buttons.air.add_theme_color_override("font_color", NORMAL if ready else Color.WHITE)


func movement() -> Vector2:
	return Vector2(
		int(_buttons.right.button_pressed) - int(_buttons.left.button_pressed),
		int(_buttons.paddle.button_pressed) - int(_buttons.out.button_pressed))


func release_all() -> void:
	_fingers.clear()
	for b in _buttons.values():
		b.set_pressed_no_signal(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		release_all()


func _hit(point: Vector2) -> String:
	for key in _buttons:
		if _buttons[key].get_global_rect().has_point(point):
			return key
	return ""


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		_press(event.index, event.position, event.pressed and not event.canceled)
	elif event is InputEventScreenDrag:
		_drag(event.index, event.position, event.relative)
	elif event is InputEventMouse and event.device != InputEvent.DEVICE_ID_EMULATION:
		# A hybrid device can also use the on-screen controls with a mouse.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_press(MOUSE, event.position, event.pressed)
		elif event is InputEventMouseMotion and _fingers.has(MOUSE):
			_drag(MOUSE, event.position, event.relative)
		else:
			return
	else:
		return
	get_viewport().set_input_as_handled()


func _press(id: int, point: Vector2, down: bool) -> void:
	if not down:
		_fingers.erase(id)
		_sync_buttons()
		return
	var key := _hit(point)
	if _paused and key not in ["pause", "camera", "lab", "lineup"]:
		return
	_fingers[id] = key
	_sync_buttons()
	match key:
		"air": launch.emit()
		"lineup": lineup.emit()
		"camera": camera.emit()
		"pause": pause.emit()
		"lab": lab.emit()


func _drag(id: int, point: Vector2, delta: Vector2) -> void:
	if not _fingers.has(id):
		return
	var key := _fingers[id]
	if key == "":
		orbit.emit(delta)
		return
	# A thumb can slide between the two directions. Never convert a
	# button press into a camera gesture, even when it leaves its pad.
	var next := _hit(point)
	if key in ["left", "right", "steer"]:
		_fingers[id] = next if next in ["left", "right"] else "steer"
	elif key in ["paddle", "out", "speed", "air"]:
		_fingers[id] = next if next in ["paddle", "out", "air"] else "speed"
		if key != "air" and next == "air" and _air_ready:
			launch.emit()
	_sync_buttons()


func _sync_buttons() -> void:
	var held := _fingers.values()
	for key in _buttons:
		_buttons[key].set_pressed_no_signal(key in held)
