class_name TrophyShelf
extends Node3D
## Rare finds from drone trips, shown on the wall shelves. CabinBuilder calls
## place() with one transform per slot (on a shelf top, +Z toward the seat);
## each collectable is a small procedural model that pops in when it's found.

const ORDER := ["meteorite", "probe", "geode", "blue_duck", "astronaut", "bottle", "dice"]

var _models: Dictionary = {}   ## id -> Node3D


func _ready() -> void:
	GameState.trophy_found.connect(_on_found)
	_sync()


## slots: Array of Transform3D (global), at least ORDER.size() of them.
func place(slots: Array) -> void:
	for c in get_children():
		c.queue_free()
	_models.clear()
	for k in mini(slots.size(), ORDER.size()):
		var id: String = ORDER[k]
		var n := Node3D.new()
		n.name = id
		add_child(n)
		n.global_transform = slots[k]
		call("_build_" + id, n)
		_models[id] = n
	_sync()


func _sync() -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	for id in _models:
		_models[id].visible = GameState.trophies.has(id)


func _on_found(id: String) -> void:
	if not _models.has(id):
		return
	var n: Node3D = _models[id]
	var s := n.scale
	n.visible = true
	n.scale = s * 0.01
	var t := create_tween()
	t.tween_property(n, "scale", s, 0.7).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# --- Models (all ~4-6 cm, sitting on y = 0, facing +Z) -----------------------
func _build_meteorite(n: Node3D) -> void:
	var rock := MeshKit.mat(Color(0.22, 0.2, 0.19), 0.95, 0.3)
	var body := MeshKit.add(n, MeshKit.sphere(0.024), rock, Vector3(0, 0.019, 0), "Rock")
	body.scale = Vector3(1.25, 0.8, 1.0)
	body.rotation_degrees = Vector3(0, 30, 12)
	for p in [Vector3(0.018, 0.026, 0.008), Vector3(-0.02, 0.014, 0.012), Vector3(0.006, 0.01, -0.02)]:
		MeshKit.add(n, MeshKit.sphere(0.011), rock, p, "Lump")
	# A polished face catching the light.
	var face := MeshKit.add(n, MeshKit.sphere(0.012), MeshKit.mat(Color(0.6, 0.58, 0.55), 0.25, 0.9), Vector3(0.004, 0.024, 0.017), "Polish")
	face.scale = Vector3(1.0, 0.8, 0.3)


func _build_probe(n: Node3D) -> void:
	var gold := MeshKit.mat(Color(0.85, 0.65, 0.2), 0.3, 0.9)
	var white := MeshKit.mat(Color(0.85, 0.85, 0.82), 0.6)
	MeshKit.add(n, MeshKit.rounded_box(Vector3(0.034, 0.026, 0.03), 0.006), gold, Vector3(0, 0.013, 0), "Bus")
	var dish := MeshKit.add(n, MeshKit.sphere(0.017), white, Vector3(0, 0.035, 0.004), "Dish")
	dish.scale = Vector3(1.0, 0.35, 1.0)
	dish.rotation_degrees = Vector3(35, 0, 0)
	var rod := CylinderMesh.new()
	rod.top_radius = 0.0015; rod.bottom_radius = 0.0015; rod.height = 0.05
	var r := MeshKit.add(n, rod, white, Vector3(0.026, 0.03, 0), "Antenna")
	r.rotation_degrees = Vector3(0, 0, -30)
	MeshKit.add(n, MeshKit.sphere(0.003), MeshKit.mat(Color(1, 0.3, 0.2), 0.5, 0, 2.0), Vector3(0.039, 0.052, 0), "Tip")
	# Folded solar wing.
	MeshKit.add(n, MeshKit.rounded_box(Vector3(0.004, 0.022, 0.026), 0.0015), MeshKit.mat(Color(0.1, 0.15, 0.4), 0.3, 0.5), Vector3(-0.021, 0.013, 0), "Wing")


func _build_geode(n: Node3D) -> void:
	var shell := MeshKit.mat(Color(0.45, 0.4, 0.36), 0.9)
	var half := SphereMesh.new()
	half.radius = 0.026; half.height = 0.026; half.is_hemisphere = true
	half.radial_segments = 20; half.rings = 8
	var h := MeshKit.add(n, half, shell, Vector3(0, 0.024, -0.004), "Shell")
	h.rotation_degrees = Vector3(-75, 0, 0)       # open side toward the seat
	var inner := MeshKit.add(n, MeshKit.sphere(0.021), MeshKit.mat(Color(0.95, 0.9, 0.95), 0.5), Vector3(0, 0.024, -0.002), "Rim")
	inner.scale = Vector3(1, 1, 0.15)
	var crystal := MeshKit.mat(Color(0.55, 0.2, 0.85), 0.15, 0.2, 0.6)
	for p in [Vector3(0, 0.024, 0.002), Vector3(0.008, 0.03, 0.001), Vector3(-0.008, 0.019, 0.001),
			Vector3(0.007, 0.016, 0.0), Vector3(-0.006, 0.032, 0.0)]:
		var c := MeshKit.add(n, MeshKit.sphere(0.0055), crystal, p, "Crystal")
		c.scale = Vector3(0.8, 1.3, 0.8)


func _build_blue_duck(n: Node3D) -> void:
	var blue := MeshKit.mat(Color(0.2, 0.45, 0.95), 0.35)
	var body := MeshKit.add(n, MeshKit.sphere(0.02), blue, Vector3(0, 0.017, -0.003), "Body")
	body.scale = Vector3(1.0, 0.8, 1.25)
	MeshKit.add(n, MeshKit.sphere(0.012), blue, Vector3(0, 0.038, 0.01), "Head")
	var beak := MeshKit.add(n, MeshKit.sphere(0.006), MeshKit.mat(Color(1.0, 0.55, 0.1), 0.4), Vector3(0, 0.036, 0.022), "Beak")
	beak.scale = Vector3(1.2, 0.5, 1.2)
	var eye := MeshKit.mat(Color(0.03, 0.03, 0.03), 0.2)
	for x in [-0.006, 0.006]:
		MeshKit.add(n, MeshKit.sphere(0.0022), eye, Vector3(x, 0.042, 0.02), "Eye")
	var tail := MeshKit.add(n, MeshKit.sphere(0.008), blue, Vector3(0, 0.026, -0.025), "Tail")
	tail.scale = Vector3(0.8, 1.0, 0.8)
	n.rotate_y(deg_to_rad(-25))


func _build_astronaut(n: Node3D) -> void:
	var suit := MeshKit.mat(Color(0.92, 0.92, 0.9), 0.55)
	MeshKit.add(n, MeshKit.capsule(0.011, 0.034), suit, Vector3(0, 0.03, 0), "Body")
	for x in [-0.0055, 0.0055]:
		MeshKit.add(n, MeshKit.capsule(0.0045, 0.02), suit, Vector3(x, 0.01, 0), "Leg")
	for x in [-0.014, 0.014]:
		var arm := MeshKit.add(n, MeshKit.capsule(0.0038, 0.02), suit, Vector3(x, 0.033, 0), "Arm")
		arm.rotation_degrees = Vector3(0, 0, 20 if x > 0 else -20)
	MeshKit.add(n, MeshKit.sphere(0.011), suit, Vector3(0, 0.054, 0), "Helmet")
	var visor := MeshKit.add(n, MeshKit.sphere(0.0085), MeshKit.mat(Color(0.95, 0.7, 0.2), 0.1, 1.0), Vector3(0, 0.055, 0.0075), "Visor")
	visor.scale = Vector3(1.0, 0.75, 0.7)
	MeshKit.add(n, MeshKit.rounded_box(Vector3(0.016, 0.018, 0.007), 0.003), suit, Vector3(0, 0.035, -0.011), "Pack")
	n.rotate_y(deg_to_rad(15))


func _build_bottle(n: Node3D) -> void:
	var glass := MeshKit.mat(Color(0.25, 0.6, 0.35, 0.45), 0.08, 0.1)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var b := MeshKit.add(n, MeshKit.capsule(0.012, 0.058), glass, Vector3(0, 0.012, 0), "Bottle")
	b.rotation_degrees = Vector3(0, 0, 90)       # lying on its side, across the shelf
	var cork := CylinderMesh.new()
	cork.top_radius = 0.0045; cork.bottom_radius = 0.005; cork.height = 0.012
	var c := MeshKit.add(n, cork, MeshKit.mat(Color(0.55, 0.38, 0.2), 0.9), Vector3(0, 0, 0), "Cork")
	c.rotation_degrees = Vector3(0, 0, 90)
	c.position = Vector3(0.033, 0.012, 0)
	var note := CylinderMesh.new()
	note.top_radius = 0.004; note.bottom_radius = 0.004; note.height = 0.03
	var nt := MeshKit.add(n, note, MeshKit.mat(Color(0.95, 0.9, 0.75), 0.9), Vector3(0, 0.01, 0), "Note")
	nt.rotation_degrees = Vector3(0, 0, 90)
	n.rotate_y(deg_to_rad(-20))


func _build_dice(n: Node3D) -> void:
	var red := MeshKit.mat(Color(0.8, 0.08, 0.08), 0.3)
	var pip := MeshKit.mat(Color(0.97, 0.97, 0.95), 0.4)
	for k in 2:
		var die := Node3D.new()
		n.add_child(die)
		die.position = Vector3(-0.011 + 0.024 * k, 0.0, 0.004 - 0.01 * k)
		die.rotation_degrees = Vector3(0, 20 + 35 * k, 0)
		MeshKit.add(die, MeshKit.rounded_box(Vector3(0.018, 0.018, 0.018), 0.0035), red, Vector3(0, 0.009, 0), "Die")
		# Six on top.
		for x in [-0.0045, 0.0045]:
			for z in [-0.005, 0.0, 0.005]:
				var p := MeshKit.add(die, MeshKit.sphere(0.0016), pip, Vector3(x, 0.018, z), "Pip")
				p.scale = Vector3(1, 0.4, 1)
