extends Node3D
## The Assembler: a squat machine on the worktop with a little robot arm.
## Won from the Kessler Salvage contract. Whenever a PARTS/SYSTEMS recipe runs
## (by hand or automation) the arm swings over the work plate and spot-welds.
## Origin: bottom centre, front faces +Z.

var _turret: Node3D
var _shoulder: Node3D
var _elbow: Node3D
var _spark: OmniLight3D
var _tip_mat: StandardMaterial3D
var _status_mat: StandardMaterial3D
var _busy := false


func _ready() -> void:
	var body_mat := MeshKit.mat(Color(0.16, 0.19, 0.22), 0.45, 0.6)
	var plate_mat := MeshKit.mat(Color(0.42, 0.45, 0.47), 0.35, 0.8)
	var arm_mat := MeshKit.mat(Color(0.95, 0.55, 0.12), 0.4, 0.2)
	var joint_mat := MeshKit.mat(Color(0.1, 0.1, 0.11), 0.5, 0.5)
	_status_mat = MeshKit.mat(Color(0.3, 1.0, 0.55), 0.3, 0.0, 2.0)
	_tip_mat = MeshKit.mat(Color(0.6, 0.85, 1.0), 0.2, 0.0, 0.0)

	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.30, 0.10, 0.22), 0.025), body_mat, Vector3(0, 0.05, 0), "Body")
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.16, 0.014, 0.12), 0.006), plate_mat, Vector3(0.01, 0.105, 0.02), "WorkPlate")
	var strip := MeshKit.add(self, MeshKit.capsule(0.006, 0.12), _status_mat, Vector3(0.03, 0.055, 0.111), "StatusStrip")
	strip.rotation_degrees = Vector3(0, 0, 90)
	# A part sitting on the plate.
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.05, 0.025, 0.04), 0.008), MeshKit.mat(Color(0.2, 0.5, 0.35), 0.5, 0.3), Vector3(0.0, 0.125, 0.02), "Workpiece")

	# Arm: turret (yaw) > shoulder (pitch) > upper arm > elbow (pitch) > forearm > tool.
	_turret = Node3D.new()
	_turret.position = Vector3(-0.09, 0.1, -0.05)
	add_child(_turret)
	var base := CylinderMesh.new()
	base.top_radius = 0.028
	base.bottom_radius = 0.034
	base.height = 0.03
	MeshKit.add(_turret, base, joint_mat, Vector3(0, 0.015, 0), "Turret")
	_shoulder = Node3D.new()
	_shoulder.position = Vector3(0, 0.035, 0)
	_turret.add_child(_shoulder)
	MeshKit.add(_shoulder, MeshKit.sphere(0.018), joint_mat, Vector3.ZERO, "ShoulderJoint")
	MeshKit.add(_shoulder, MeshKit.capsule(0.013, 0.14), arm_mat, Vector3(0, 0.06, 0), "UpperArm")
	_elbow = Node3D.new()
	_elbow.position = Vector3(0, 0.12, 0)
	_shoulder.add_child(_elbow)
	MeshKit.add(_elbow, MeshKit.sphere(0.015), joint_mat, Vector3.ZERO, "ElbowJoint")
	var fore := MeshKit.add(_elbow, MeshKit.capsule(0.011, 0.12), arm_mat, Vector3(0, 0, 0.05), "Forearm")
	fore.rotation_degrees = Vector3(90, 0, 0)
	MeshKit.add(_elbow, MeshKit.sphere(0.008), _tip_mat, Vector3(0, 0, 0.11), "Tool")
	_spark = OmniLight3D.new()
	_spark.position = Vector3(0, 0, 0.12)
	_spark.light_color = Color(0.6, 0.85, 1.0)
	_spark.light_energy = 0.0
	_spark.omni_range = 0.5
	_elbow.add_child(_spark)
	_pose_rest()


func _pose_rest() -> void:
	_turret.rotation_degrees = Vector3(0, 0, 0)
	_shoulder.rotation_degrees = Vector3(-15, 0, 0)
	_elbow.rotation_degrees = Vector3(10, 0, 0)


## Swing over the plate, spot-weld three times, swing back. Ignored if busy.
func work() -> void:
	if _busy or not is_visible_in_tree():
		return
	_busy = true
	var t := create_tween()
	t.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_property(_turret, "rotation_degrees:y", 52.0, 0.35)
	t.parallel().tween_property(_shoulder, "rotation_degrees:x", 35.0, 0.35)
	t.parallel().tween_property(_elbow, "rotation_degrees:x", 40.0, 0.35)
	for k in 3:
		t.tween_callback(_flash.bind(true))
		t.tween_interval(0.07)
		t.tween_callback(_flash.bind(false))
		t.tween_interval(0.12)
	t.tween_property(_turret, "rotation_degrees:y", 0.0, 0.4)
	t.parallel().tween_property(_shoulder, "rotation_degrees:x", -15.0, 0.4)
	t.parallel().tween_property(_elbow, "rotation_degrees:x", 10.0, 0.4)
	t.tween_callback(func() -> void: _busy = false)


func _flash(on: bool) -> void:
	_spark.light_energy = 2.5 if on else 0.0
	_tip_mat.emission_enabled = true
	_tip_mat.emission = Color(0.7, 0.9, 1.0)
	_tip_mat.emission_energy_multiplier = 6.0 if on else 0.0
