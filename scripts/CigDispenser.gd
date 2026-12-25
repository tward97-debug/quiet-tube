class_name CigDispenser
extends StaticBody3D
## A small red cigarette machine on the worktop, traded for 60 bolts.
## Tap it (SeatedCamera calls interact()): the knob clunks, a cigarette pops
## into the tray, and `used` fires so the camera can play the smoke break.
## Origin: bottom centre, front faces +Z.

signal used

const SIZE := Vector3(0.16, 0.28, 0.11)

var _knob: MeshInstance3D
var _cig: Node3D
var _busy := false
var _shape: CollisionShape3D


func _ready() -> void:
	var red := MeshKit.mat(Color(0.55, 0.07, 0.06), 0.25, 0.1)
	var dark := MeshKit.mat(Color(0.03, 0.03, 0.035), 0.6)
	var chrome := MeshKit.mat(Color(0.85, 0.86, 0.88), 0.12, 1.0)
	MeshKit.add(self, MeshKit.rounded_box(SIZE, 0.02), red, Vector3(0, SIZE.y * 0.5, 0), "Body")
	# Display window with three packs behind it.
	var front := SIZE.z * 0.5
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.12, 0.09, 0.012), 0.008), dark, Vector3(0, 0.165, front - 0.003), "Window")
	var pack_colors := [Color(0.92, 0.92, 0.88), Color(0.8, 0.15, 0.12), Color(0.15, 0.3, 0.7)]
	for k in 3:
		var pc: Color = pack_colors[k]
		MeshKit.add(self, MeshKit.rounded_box(Vector3(0.026, 0.045, 0.008), 0.004),
			MeshKit.mat(pc, 0.5, 0.0, 0.35), Vector3(-0.035 + 0.035 * k, 0.165, front + 0.002), "Pack")
	# Glowing sign.
	var sign := Label3D.new()
	sign.text = "SMOKES"
	sign.font_size = 48
	sign.pixel_size = 0.0004
	sign.outline_size = 0
	sign.modulate = Color(1.0, 0.85, 0.55)
	sign.position = Vector3(0, 0.243, front + 0.002)
	add_child(sign)
	var glow := OmniLight3D.new()
	glow.light_color = Color(1.0, 0.6, 0.4)
	glow.light_energy = 0.12
	glow.omni_range = 0.35
	glow.position = Vector3(0, 0.32, front + 0.12)
	add_child(glow)
	# Pull knob and the tray at the bottom.
	_knob = MeshKit.add(self, MeshKit.sphere(0.012), chrome, Vector3(0.045, 0.085, front + 0.008), "Knob")
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.09, 0.03, 0.02), 0.008), dark, Vector3(0, 0.035, front - 0.002), "Tray")
	# The cigarette that drops into the tray.
	_cig = Node3D.new()
	_cig.position = Vector3(0, 0.035, front - 0.01)
	_cig.visible = false
	add_child(_cig)
	var paper := MeshKit.add(_cig, MeshKit.capsule(0.0035, 0.06), MeshKit.mat(Color(0.95, 0.94, 0.9), 0.7), Vector3.ZERO, "Paper")
	paper.rotation_degrees = Vector3(0, 0, 90)
	var filt := MeshKit.add(_cig, MeshKit.capsule(0.0037, 0.018), MeshKit.mat(Color(0.85, 0.55, 0.25), 0.7), Vector3(0.022, 0, 0), "Filter")
	filt.rotation_degrees = Vector3(0, 0, 90)
	# Tap target.
	_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = SIZE + Vector3(0.02, 0.02, 0.02)
	_shape.shape = box
	_shape.position = Vector3(0, SIZE.y * 0.5, 0)
	add_child(_shape)
	collision_mask = 0


## Shown and tappable only once the player owns it.
func set_owned(owned: bool) -> void:
	visible = owned
	collision_layer = 2 if owned else 0


func interact() -> void:
	if _busy or not visible:
		return
	_busy = true
	var front := SIZE.z * 0.5
	var t := create_tween()
	t.tween_property(_knob, "position:z", front - 0.002, 0.08)
	t.tween_property(_knob, "position:z", front + 0.008, 0.15)
	t.tween_callback(func() -> void:
		_cig.visible = true
		_cig.position.z = front - 0.01)
	t.tween_property(_cig, "position:z", front + 0.012, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_interval(0.25)
	t.tween_callback(func() -> void:
		_cig.visible = false
		GameState.smoke()
		used.emit())
	t.tween_interval(1.0)
	t.tween_callback(func() -> void: _busy = false)
