class_name OxygenGenerator
extends StaticBody3D
## The oxygen generator in the life-support room. Two glass tanks of glowing
## fluid that bubble less (and dim toward amber/red) as efficiency drops, a
## readout, three pressure dials and a status lamp. Tapping it (collision
## layer 2) asks the camera to walk over; interact() then opens the mini-game.

signal use_requested

var _readout: Label3D
var _lamp: MeshInstance3D
var _lamp_mat: StandardMaterial3D
var _fluid_mat: StandardMaterial3D
var _fluids: Array[MeshInstance3D] = []
var _bubbles: Array[CPUParticles3D] = []
var _needles: Array[Node3D] = []
var _glow: OmniLight3D
var _t := 0.0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	_build()
	GameState.state_changed.connect(_refresh)
	_refresh()


func interact() -> void:
	use_requested.emit()


func _build() -> void:
	var body_mat := MeshKit.mat(Color(0.62, 0.68, 0.66), 0.55, 0.3)
	var dark := MeshKit.mat(Color(0.07, 0.09, 0.1), 0.6)
	var chrome := MeshKit.mat(Color(0.75, 0.78, 0.8), 0.25, 0.9)
	# Plinth + main cabinet (rounded, wide) with a dark front panel.
	MeshKit.add(self, MeshKit.rounded_box(Vector3(1.1, 0.12, 0.5), 0.04), dark, Vector3(0, 0.06, 0), "Plinth")
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.5, 1.35, 0.42), 0.07), body_mat, Vector3(0, 0.79, 0), "Core")
	MeshKit.add(self, MeshKit.rounded_box(Vector3(0.38, 0.5, 0.03), 0.02), dark, Vector3(0, 1.0, -0.21), "Panel")
	# Readout.
	_readout = Label3D.new()
	_readout.text = "O2 100%"
	_readout.font_size = 64
	_readout.pixel_size = 0.0011
	_readout.outline_size = 0
	_readout.position = Vector3(0, 1.17, -0.228)
	_readout.rotation_degrees = Vector3(0, 180, 0)
	add_child(_readout)
	var title := Label3D.new()
	title.text = "LIFE SUPPORT"
	title.font_size = 32
	title.pixel_size = 0.0011
	title.outline_size = 0
	title.modulate = Color(0.6, 0.75, 0.75)
	title.position = Vector3(0, 1.4, -0.215)
	title.rotation_degrees = Vector3(0, 180, 0)
	add_child(title)
	# Three pressure dials with needles.
	for k in 3:
		var x := -0.11 + 0.11 * k
		var face := CylinderMesh.new()
		face.top_radius = 0.04; face.bottom_radius = 0.04; face.height = 0.012
		var f := MeshKit.add(self, face, MeshKit.mat(Color(0.9, 0.9, 0.85), 0.5), Vector3(x, 0.93, -0.226), "Dial")
		f.rotation_degrees = Vector3(90, 0, 0)
		var ring := TorusMesh.new()
		ring.inner_radius = 0.038; ring.outer_radius = 0.048
		var rm := MeshKit.add(self, ring, chrome, Vector3(x, 0.93, -0.228), "DialRing")
		rm.rotation_degrees = Vector3(90, 0, 0)
		var pivot := Node3D.new()
		pivot.position = Vector3(x, 0.93, -0.234)
		add_child(pivot)
		var needle := MeshKit.add(pivot, MeshKit.capsule(0.003, 0.06), MeshKit.mat(Color(0.8, 0.1, 0.05), 0.5), Vector3(0, 0.02, 0), "Needle")
		needle.position = Vector3(0, 0.022, 0)
		_needles.append(pivot)
	# Status lamp.
	_lamp_mat = MeshKit.mat(Color(0.3, 1.0, 0.5), 0.3, 0.0, 3.0)
	_lamp = MeshKit.add(self, MeshKit.sphere(0.025), _lamp_mat, Vector3(0, 0.8, -0.225), "Lamp")
	# Vent grille.
	for k in 4:
		var slat := MeshKit.add(self, MeshKit.capsule(0.008, 0.3), dark, Vector3(0, 0.3 + 0.05 * k, -0.212), "Slat")
		slat.rotation_degrees = Vector3(0, 0, 90)
	# Tanks either side.
	_fluid_mat = MeshKit.mat(Color(0.3, 0.85, 1.0), 0.2, 0.0, 1.4)
	var glass := MeshKit.mat(Color(0.7, 0.9, 1.0, 0.25), 0.05, 0.1)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for sx in [-1.0, 1.0]:
		var x: float = sx * 0.4
		MeshKit.add(self, MeshKit.capsule(0.13, 1.2), glass, Vector3(x, 0.74, 0), "Tank")
		var fluid := MeshKit.add(self, MeshKit.capsule(0.11, 1.0), _fluid_mat, Vector3(x, 0.66, 0), "Fluid")
		_fluids.append(fluid)
		for y in [0.16, 1.32]:
			var band := TorusMesh.new()
			band.inner_radius = 0.12; band.outer_radius = 0.15
			MeshKit.add(self, band, chrome, Vector3(x, y, 0), "TankBand")
		var b := CPUParticles3D.new()
		b.amount = 18
		b.lifetime = 2.2
		b.local_coords = true
		b.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		b.emission_box_extents = Vector3(0.07, 0.02, 0.07)
		b.direction = Vector3.UP
		b.spread = 6.0
		b.gravity = Vector3.ZERO
		b.initial_velocity_min = 0.25
		b.initial_velocity_max = 0.4
		b.scale_amount_min = 0.5
		b.scale_amount_max = 1.0
		var bm := SphereMesh.new()
		bm.radius = 0.012; bm.height = 0.024; bm.radial_segments = 8; bm.rings = 4
		bm.material = MeshKit.mat(Color(0.85, 1.0, 1.0), 0.1, 0.0, 1.5)
		b.mesh = bm
		b.position = Vector3(x, 0.22, 0)
		add_child(b)
		_bubbles.append(b)
		# Pipe from the tank top into the ceiling.
		MeshKit.add(self, MeshKit.capsule(0.03, 1.1), chrome, Vector3(x, 1.85, 0.1), "Riser")
	_glow = OmniLight3D.new()
	_glow.light_color = Color(0.4, 0.85, 1.0)
	_glow.light_energy = 0.6
	_glow.omni_range = 1.6
	_glow.position = Vector3(0, 1.0, -0.5)
	add_child(_glow)
	# Collision box for taps.
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.1, 1.5, 0.5)
	shape.shape = box
	shape.position = Vector3(0, 0.75, 0)
	add_child(shape)


func _refresh() -> void:
	var e := GameState.o2_efficiency()
	var col := Color(0.3, 1.0, 0.5) if e >= 0.75 else Color(1.0, 0.7, 0.15) if e >= 0.6 else Color(1.0, 0.25, 0.15)
	_readout.text = "O2 %d%%" % roundi(e * 100.0)
	_readout.modulate = col
	_lamp_mat.albedo_color = col
	_lamp_mat.emission = col
	var fluid := Color(0.3, 0.85, 1.0).lerp(Color(0.55, 0.6, 0.45), clampf((1.0 - e) * 2.0, 0.0, 1.0))
	_fluid_mat.albedo_color = fluid
	_fluid_mat.emission = fluid
	_fluid_mat.emission_energy_multiplier = lerpf(0.4, 1.4, (e - 0.5) * 2.0)
	_glow.light_energy = lerpf(0.2, 0.6, (e - 0.5) * 2.0)
	for b in _bubbles:
		b.speed_scale = lerpf(0.25, 1.0, (e - 0.5) * 2.0)


func _process(delta: float) -> void:
	_t += delta
	var e := GameState.o2_efficiency()
	for k in _needles.size():
		var wobble := sin(_t * (1.3 + k * 0.7)) * lerpf(25.0, 4.0, (e - 0.5) * 2.0)
		_needles[k].rotation_degrees.z = lerpf(-80.0, 0.0, (e - 0.5) * 2.0) + wobble
	# Low efficiency: the lamp blinks.
	_lamp.visible = e >= 0.6 or fmod(_t, 1.0) < 0.6
