class_name SeatedCamera
extends Camera3D
## SeatedCamera — the player's eyes, locked to the swivel chair.
##
## Scene setup (see Cabin.tscn):
##   Head (Node3D, at eye position)          <- seat anchor, never moves
##     └─ SeatedCamera (Camera3D, this)      <- local transform = yaw/pitch only
##
## Behaviour
##   SEATED       Touch-drag rotates yaw/pitch (clamped, smoothed). A short tap
##                ray-casts against monitors (physics layer 2) and zooms in.
##   ZOOMING_IN   Tween of global_transform from the seat to the monitor's
##                FocusPoint marker. Input ignored.
##   FOCUSED      Mouse events (emulated from touch on Android) are ray-cast
##                onto the monitor and pushed into its SubViewport, so the 2D
##                UI on the screen is fully interactive. Tapping off the
##                monitor, the HUD back button, Android Back or Esc zooms out.
##   ZOOMING_OUT  Tween back to the seated pose, then resume look control.
##
## Input split (both project settings ON, see project.godot):
##   input_devices/pointing/emulate_mouse_from_touch = true  (Android)
##   input_devices/pointing/emulate_touch_from_mouse = true  (desktop testing)
## So every tap arrives as BOTH a ScreenTouch and a MouseButton event. We use
## ScreenTouch/ScreenDrag for looking + tap-to-focus, and MouseButton/Motion
## only for driving the monitor UI. Each path ignores the other's events, so
## nothing is double-handled.

## Emitted when a zoom-in starts (monitor) and when a zoom-out starts (null).
signal focus_changed(monitor: CabinMonitor)

enum State { SEATED, ZOOMING_IN, FOCUSED, ZOOMING_OUT }

@export_group("Look")
## Yaw limits in degrees (0 = facing the drone monitor, + = turn left/port).
@export_range(-180.0, 0.0) var yaw_min_deg: float = -140.0
@export_range(0.0, 180.0) var yaw_max_deg: float = 140.0
## Pitch limits in degrees (+ = look up at the curved ceiling).
@export_range(-89.0, 0.0) var pitch_min_deg: float = -50.0
@export_range(0.0, 89.0) var pitch_max_deg: float = 60.0
## Degrees turned when dragging a full screen height. Resolution independent.
@export var look_sensitivity: float = 110.0
## Flip horizontal / vertical drag direction.
@export var invert_look_x: bool = true
@export var invert_look_y: bool = true
## Exponential smoothing rate (1/s). Higher = snappier, lower = floatier.
@export var look_smoothing: float = 14.0
## Starting orientation.
@export var initial_yaw_deg: float = 0.0
@export var initial_pitch_deg: float = -6.0

@export_group("Tap")
## A touch counts as a tap if it travels less than this fraction of the screen
## height and lifts within tap_max_time seconds.
@export var tap_max_travel_fraction: float = 0.025
@export var tap_max_time: float = 0.35
## Physics layer(s) that monitor StaticBody3Ds live on.
@export_flags_3d_physics var monitor_collision_mask: int = 2
@export var ray_length: float = 4.0

@export_group("Zoom")
@export var zoom_in_duration: float = 0.6
@export var zoom_out_duration: float = 0.5
## Optional FOV change while focused (0 = keep current FOV).
@export var focused_fov: float = 0.0

@export_group("Chair")
## The chair's swivel node; it turns with the player's yaw so the seat stays
## under you while the sunbeam slides across it.
@export var chair_swivel: Node3D
@export_range(0.0, 1.0) var chair_follow: float = 0.85

var state: State = State.SEATED
var focused_monitor: CabinMonitor = null

var _yaw: float = 0.0            ## Current (smoothed) yaw, radians.
var _pitch: float = 0.0
var _target_yaw: float = 0.0     ## Where the finger wants us to be.
var _target_pitch: float = 0.0
var _rest_origin: Vector3        ## Camera's local origin under Head (normally 0).
var _seated_fov: float

# Look/tap tracking (first finger only; extra fingers are ignored).
var _touch_index: int = -1
var _touch_start_pos: Vector2
var _touch_start_ms: int = 0
var _touch_travel: float = 0.0

# UI forwarding while focused.
var _mouse_pressed_on_screen: bool = false

var _tween: Tween


func _ready() -> void:
	_rest_origin = position
	_seated_fov = fov
	_yaw = deg_to_rad(initial_yaw_deg)
	_pitch = deg_to_rad(initial_pitch_deg)
	_target_yaw = _yaw
	_target_pitch = _pitch
	_apply_seated_transform()


func _process(delta: float) -> void:
	if state != State.SEATED:
		return
	# Frame-rate independent exponential smoothing toward the drag target.
	var w := 1.0 - exp(-look_smoothing * delta)
	_yaw = lerpf(_yaw, _target_yaw, w)
	_pitch = lerpf(_pitch, _target_pitch, w)
	_apply_seated_transform()


# ==========================================================================
# Input
# ==========================================================================
func _unhandled_input(event: InputEvent) -> void:
	# Keyboard / Android Back while focused.
	if event.is_action_pressed("ui_cancel") and state == State.FOCUSED:
		zoom_out()
		get_viewport().set_input_as_handled()
		return

	match state:
		State.SEATED:
			_handle_seated_input(event)
		State.FOCUSED:
			_handle_focused_input(event)
		_:
			pass  # Mid-tween: swallow nothing, react to nothing.


func _notification(what: int) -> void:
	# Android system back button / gesture (needs application/config/quit_on_go_back = false).
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and state == State.FOCUSED:
		zoom_out()


func _handle_seated_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _touch_index == -1:
			_touch_index = t.index
			_touch_start_pos = t.position
			_touch_start_ms = Time.get_ticks_msec()
			_touch_travel = 0.0
		elif not t.pressed and t.index == _touch_index:
			_touch_index = -1
			if _is_tap(t.position):
				_try_focus_at(t.position)
		get_viewport().set_input_as_handled()

	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index != _touch_index:
			return
		_touch_travel += d.relative.length()
		# Degrees per pixel, normalised by screen height so every phone feels the same.
		var deg_per_px := look_sensitivity / _screen_height()
		# Default (not inverted): drag right -> look right, drag down -> look down.
		# Inverted: you "grab" the scene, so drag right -> look left, drag down -> look up.
		var sx := -1.0 if invert_look_x else 1.0
		var sy := -1.0 if invert_look_y else 1.0
		_target_yaw -= deg_to_rad(d.relative.x * deg_per_px) * sx
		_target_pitch -= deg_to_rad(d.relative.y * deg_per_px) * sy
		_target_yaw = clampf(_target_yaw, deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
		_target_pitch = clampf(_target_pitch, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))
		get_viewport().set_input_as_handled()


func _handle_focused_input(event: InputEvent) -> void:
	# --- Mouse path: drive the monitor's SubViewport UI ---------------------
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		var m := event as InputEventMouse
		var hit := _raycast(m.position)
		var on_screen: bool = not hit.is_empty() and hit.collider == focused_monitor
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed and on_screen:
				_mouse_pressed_on_screen = true
				focused_monitor.forward_input(event, hit.position)
			elif not mb.pressed and _mouse_pressed_on_screen:
				# Always deliver the release, even if the finger slid off the
				# screen, so buttons/scrollbars never get stuck pressed.
				_mouse_pressed_on_screen = false
				focused_monitor.forward_input(event, hit.position if on_screen else Vector3.INF)
		elif on_screen or _mouse_pressed_on_screen:
			focused_monitor.forward_input(event, hit.position if on_screen else Vector3.INF)
		get_viewport().set_input_as_handled()
		return

	# --- Touch path: taps that MISS the focused monitor ---------------------
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _touch_index == -1:
			_touch_index = t.index
			_touch_start_pos = t.position
			_touch_start_ms = Time.get_ticks_msec()
			_touch_travel = 0.0
		elif not t.pressed and t.index == _touch_index:
			_touch_index = -1
			if _is_tap(t.position):
				var hit := _raycast(t.position)
				var other := _monitor_from_hit(hit)
				if other == null:
					zoom_out()            # Tapped empty cabin: back to the seat.
				elif other != focused_monitor:
					focus_monitor(other)  # Tapped the other monitor: hop to it.
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _touch_index:
			_touch_travel += d.relative.length()


func _is_tap(release_pos: Vector2) -> bool:
	var max_travel := tap_max_travel_fraction * _screen_height()
	var quick := Time.get_ticks_msec() - _touch_start_ms <= int(tap_max_time * 1000.0)
	var still := _touch_travel <= max_travel and release_pos.distance_to(_touch_start_pos) <= max_travel
	return quick and still


# ==========================================================================
# Focus / zoom
# ==========================================================================
## Smoothly flies the camera to `monitor`'s FocusPoint and hands it input.
func focus_monitor(monitor: CabinMonitor) -> void:
	if monitor == null or state == State.ZOOMING_IN or state == State.ZOOMING_OUT:
		return
	focused_monitor = monitor
	_mouse_pressed_on_screen = false
	_touch_index = -1

	# Re-aim the seated look direction at the monitor, so that zooming back
	# out leaves you looking at the screen you just used (no snap).
	_aim_seated_at(monitor.global_position)

	state = State.ZOOMING_IN
	focus_changed.emit(monitor)
	_start_tween(monitor.get_focus_transform(), zoom_in_duration,
			focused_fov if focused_fov > 0.0 else _seated_fov)
	_tween.finished.connect(func() -> void: state = State.FOCUSED, CONNECT_ONE_SHOT)


## Flies back to the chair and restores touch-look. Safe to call any time.
func zoom_out() -> void:
	if state != State.FOCUSED and state != State.ZOOMING_IN:
		return
	if focused_monitor:
		focused_monitor.release_input()
	focused_monitor = null
	_mouse_pressed_on_screen = false
	_touch_index = -1

	state = State.ZOOMING_OUT
	focus_changed.emit(null)
	var head := get_parent() as Node3D
	var seated_global := head.global_transform * _seated_local_transform()
	_start_tween(seated_global, zoom_out_duration, _seated_fov)
	_tween.finished.connect(func() -> void:
		state = State.SEATED
		_apply_seated_transform(), CONNECT_ONE_SHOT)


func is_focused() -> bool:
	return state == State.FOCUSED or state == State.ZOOMING_IN


func _start_tween(target: Transform3D, duration: float, target_fov: float) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_parallel(true)
	_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	# Transform3D tweens interpolate the basis with a slerp, so the camera
	# rotates and travels in one smooth arc.
	_tween.tween_property(self, "global_transform", target, duration)
	_tween.tween_property(self, "fov", target_fov, duration)
	_tween.set_parallel(false)


func _aim_seated_at(world_point: Vector3) -> void:
	var head := get_parent() as Node3D
	var dir := head.global_transform.affine_inverse() * world_point - _rest_origin
	if dir.length_squared() < 0.0001:
		return
	_target_yaw = clampf(atan2(-dir.x, -dir.z), deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
	_target_pitch = clampf(atan2(dir.y, Vector2(dir.x, dir.z).length()),
			deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))
	_yaw = _target_yaw
	_pitch = _target_pitch


# ==========================================================================
# Helpers
# ==========================================================================
func _try_focus_at(screen_pos: Vector2) -> void:
	var hit := _raycast(screen_pos)
	var monitor := _monitor_from_hit(hit)
	if monitor:
		focus_monitor(monitor)
	elif not hit.is_empty() and hit.collider.has_method("interact"):
		hit.collider.interact()  # e.g. the cigarette dispenser


func _raycast(screen_pos: Vector2) -> Dictionary:
	var from := project_ray_origin(screen_pos)
	var to := from + project_ray_normal(screen_pos) * ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to, monitor_collision_mask)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	# Physics runs on the main thread by default, so querying from input is safe.
	return get_world_3d().direct_space_state.intersect_ray(query)


func _monitor_from_hit(hit: Dictionary) -> CabinMonitor:
	if hit.is_empty():
		return null
	return hit.collider as CabinMonitor


func _seated_local_transform() -> Transform3D:
	# Basis.from_euler uses YXZ order: yaw about Y, then pitch about local X.
	return Transform3D(Basis.from_euler(Vector3(_pitch, _yaw, 0.0)), _rest_origin)


func _apply_seated_transform() -> void:
	transform = _seated_local_transform()
	if chair_swivel:
		chair_swivel.rotation.y = _yaw * chair_follow


func _screen_height() -> float:
	return maxf(get_viewport().get_visible_rect().size.y, 1.0)
