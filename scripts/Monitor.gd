class_name CabinMonitor
extends StaticBody3D
## A physical cabin monitor that displays a 2D UI scene living in a SubViewport.
##
## Expected children (see Cabin.tscn):
##   Bezel          MeshInstance3D   frame / housing
##   Screen         MeshInstance3D   QuadMesh of size `screen_size`, faces +Z
##   CollisionShape3D                thin box covering the screen (layer 2)
##   SubViewport                     hosts DroneMonitorUI / TelemetryUI
##   FocusPoint     Marker3D         camera pose when zoomed in (looks down -Z)
##
## The SubViewport's texture is mapped onto the Screen quad, and the
## SeatedCamera calls forward_input() with world-space hit points so the UI
## receives correctly positioned mouse events.

@export var monitor_id: StringName = &"monitor"
## Physical size of the screen quad in metres. Must match the QuadMesh size.
@export var screen_size: Vector2 = Vector2(0.40, 0.25)
## Brightness of the screen (it is unshaded; >1 lets it feed the glow pass).
@export var screen_energy: float = 1.15

@onready var screen: MeshInstance3D = $Screen
@onready var viewport: SubViewport = $SubViewport
@onready var focus_point: Marker3D = $FocusPoint

var _last_pixel: Vector2 = Vector2.ZERO


func _ready() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = viewport.get_texture()
	mat.albedo_color = Color(screen_energy, screen_energy, screen_energy)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	screen.material_override = mat
	# A lit screen should not cast a shadow onto its own bezel.
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Global transform the camera should tween to when focusing this monitor.
func get_focus_transform() -> Transform3D:
	return focus_point.global_transform


## Converts a world-space hit on the screen into SubViewport pixels and pushes
## the event into the SubViewport. Pass Vector3.INF to reuse the last position
## (e.g. a release after the finger slid off the screen).
func forward_input(event: InputEvent, hit_global: Vector3) -> void:
	var pixel := _last_pixel
	if hit_global != Vector3.INF:
		pixel = world_to_pixel(hit_global)
		_last_pixel = pixel

	var ev := event.duplicate() as InputEventMouse
	if ev == null:
		return
	ev.position = pixel
	ev.global_position = pixel
	viewport.push_input(ev)


## World point on the screen quad -> SubViewport pixel coordinate.
func world_to_pixel(hit_global: Vector3) -> Vector2:
	var local := screen.global_transform.affine_inverse() * hit_global
	# QuadMesh: x right, y up, centred. UV v grows downward.
	var uv := Vector2(local.x / screen_size.x + 0.5, 0.5 - local.y / screen_size.y)
	uv = uv.clamp(Vector2.ZERO, Vector2.ONE)
	return uv * Vector2(viewport.size)


## Called when the camera leaves: move the virtual pointer off-screen so no
## button is left in a hover/pressed state.
func release_input() -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = Vector2(-100, -100)
	ev.global_position = ev.position
	viewport.push_input(ev)
