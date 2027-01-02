extends SceneTree
## Run with --headless --script tests/touch.gd to exercise first-touch detection.
var sim
var pad
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func point(key: String) -> Vector2:
	return pad._buttons[key].get_global_rect().get_center()


func touch(id: int, key: String, down := true, canceled := false) -> void:
	var event := InputEventScreenTouch.new()
	event.index = id
	event.position = point(key)
	event.pressed = down
	event.canceled = canceled
	root.push_input(event, true)


func drag(id: int, p: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = id
	event.position = p
	event.relative = Vector2(20, 0)
	root.push_input(event, true)


func run() -> void:
	sim = load("res://scenes/main.tscn").instantiate()
	root.add_child(sim)
	sim.set_process(false)
	await process_frame
	if not sim._touch:
		var first := InputEventScreenTouch.new()
		first.pressed = true
		root.push_input(first, true)
		first.pressed = false
		root.push_input(first, true)
		await process_frame
	pad = sim._touch
	if not pad:
		push_error("Touch controls missing")
		quit(1)
		return
	# The sim now boots into single-wave playback; this free-surf flow
	# (paddle/takeoff/carve) needs it off.
	sim._set_single_mode(false)
	var yaw: float = sim._cam_yaw
	touch(1, "paddle")
	check(sim._read_move_input() == Vector2.DOWN, "Paddle did not register")
	for i in 90:
		sim._process(1.0 / 60.0)
	check(sim.surfer.riding, "No takeoff")
	touch(2, "right")
	check(sim._read_move_input() == Vector2.ONE, "Could not hold Trim and steer")
	for i in 24:
		sim._process(1.0 / 60.0)
	check(sim.surfer.vel.x < -1.0, "No carve")
	drag(2, point("left"))
	check(sim._read_move_input() == Vector2(-1, 1), "Slide did not switch rails")
	drag(2, pad.size / 2)
	check(sim._read_move_input() == Vector2.DOWN, "Left pad stuck after drag")
	check(sim._cam_yaw == yaw, "Steering moved camera")
	touch(2, "left", false)
	drag(1, point("out"))
	check(sim._read_move_input() == Vector2.UP, "Brake did not register")
	touch(1, "out", false, true)
	check(sim._read_move_input() == Vector2.ZERO, "Canceled finger stuck")
	sim.surfer.can_hop = true
	pad.update_state(sim.surfer, false)
	touch(3, "paddle")
	drag(3, point("air"))
	check(sim.surfer.airborne and sim._read_move_input() == Vector2.ZERO, "Slide to Air failed")
	touch(3, "air", false)
	touch(0, "paddle")
	touch(1, "pause")
	check(sim.params.paused and sim._read_move_input() == Vector2.ZERO, "Pause kept input")
	touch(1, "pause", false)
	touch(0, "paddle", false)
	touch(1, "pause")
	touch(1, "pause", false)
	check(not sim.params.paused, "Resume failed")
	touch(0, "camera")
	touch(0, "camera", false)
	check(sim._cam_mode == 2, "Camera switch failed")
	touch(0, "lineup")
	touch(0, "lineup", false)
	sim._process(1.0 / 60.0)
	check(not sim.surfer.riding and sim.surfer.best_distance > 0, "Lineup reset failed")
	touch(0, "paddle")
	pad.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(sim._read_move_input() == Vector2.ZERO, "Lost focus kept input")
	touch(0, "paddle")
	touch(1, "lab")
	check(sim.panel.is_panel_visible() and not pad.visible, "Lab did not open")
	check(sim._read_move_input() == Vector2.ZERO, "Lab kept input")
	sim.panel.set_panel_visible(false)
	check(pad.visible, "Lab did not restore controls")
	# Single-wave mode on touch: surf pads hidden, transport cluster shown.
	sim._set_single_mode(true)
	check(not pad._buttons["paddle"].visible and pad._buttons["back2"].visible,
		"Single-mode touch cluster missing")
	sim._play_t = 10.0
	touch(4, "back2")
	touch(4, "back2", false)
	check(sim._play_t == 8.0, "Touch -2s skip failed")
	var was_playing: bool = sim._play_playing
	touch(5, "pause")
	touch(5, "pause", false)
	check(sim._play_playing != was_playing, "Touch Play/Pause failed")
	# Touches on the panel transport bar must reach the GUI (scrub),
	# not be claimed as a camera orbit by the touch tracker.
	sim.panel._push_touch_exclusions()
	var tcenter: Vector2 = sim.panel._transport.get_global_rect().get_center()
	var yaw2: float = sim._cam_yaw
	var ev := InputEventScreenTouch.new()
	ev.index = 9
	ev.position = tcenter
	ev.pressed = true
	root.push_input(ev, true)
	drag(9, tcenter + Vector2(60, 0))
	check(sim._cam_yaw == yaw2 and not pad._fingers.has(9), "Touch claimed transport-bar touch")
	ev.pressed = false
	root.push_input(ev, true)
	print("TOUCH_TEST ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
