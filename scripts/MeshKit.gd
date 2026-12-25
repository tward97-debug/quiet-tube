class_name MeshKit
extends RefCounted
## Small procedural mesh helpers for ship props (everything rounded, nothing sharp).


## A box with every edge and corner rounded by radius r (a box "inflated" by a
## sphere). Flat faces come from splitting the sphere at its axis seams.
static func rounded_box(size: Vector3, r: float, seg: int = 4) -> ArrayMesh:
	r = clampf(r, 0.0005, minf(size.x, minf(size.y, size.z)) * 0.5 - 0.0005)
	var half := size * 0.5 - Vector3.ONE * r
	var lats: Array = []   # [angle, sign y]
	for i in seg + 1:
		lats.append([-PI * 0.5 + PI * 0.5 * i / seg, -1.0])
	for i in seg + 1:
		lats.append([PI * 0.5 * i / seg, 1.0])
	var quad_signs := [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]
	var lons: Array = []   # [angle, sign x, sign z]
	for q in 4:
		for i in seg + 1:
			lons.append([q * PI * 0.5 + PI * 0.5 * i / seg, quad_signs[q].x, quad_signs[q].y])
	var grid: Array = []   # rows of [pos, normal]
	for la in lats:
		var row: Array = []
		for lo in lons:
			var n := Vector3(cos(la[0]) * cos(lo[0]), sin(la[0]), cos(la[0]) * sin(lo[0]))
			var c := Vector3(lo[1] * half.x, la[1] * half.y, lo[2] * half.z)
			row.append([c + n * r, n])
		grid.append(row)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := lons.size()
	for y in grid.size() - 1:
		for x in cols:
			var x2 := (x + 1) % cols
			_tri(st, grid[y][x], grid[y + 1][x], grid[y + 1][x2])
			_tri(st, grid[y][x], grid[y + 1][x2], grid[y][x2])
	# Flat caps over the top and bottom.
	for sy in [1.0, -1.0]:
		var n: Vector3 = Vector3(0, sy, 0)
		var y: float = sy * (half.y + r)
		var a := [Vector3(half.x, y, half.z), n]
		var b := [Vector3(-half.x, y, half.z), n]
		var c := [Vector3(-half.x, y, -half.z), n]
		var d := [Vector3(half.x, y, -half.z), n]
		_tri(st, a, b, c)
		_tri(st, a, c, d)
	return st.commit()


static func _tri(st: SurfaceTool, a: Array, b: Array, c: Array) -> void:
	var p0: Vector3 = a[0]
	var p1: Vector3 = b[0]
	var p2: Vector3 = c[0]
	var face := (p0 - p2).cross(p0 - p1)
	if face.length_squared() < 1e-14:
		return
	var avg: Vector3 = a[1] + b[1] + c[1]
	if face.dot(avg) < 0.0:
		var t := b
		b = c
		c = t
	for v in [a, b, c]:
		st.set_normal(v[1])
		st.add_vertex(v[0])


static func mat(color: Color, rough: float = 0.5, metal: float = 0.0, emission: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emission
	return m


static func add(parent: Node3D, mesh: Mesh, material: Material, pos: Vector3, node_name: String = "Part") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	parent.add_child(mi)
	return mi


static func capsule(r: float, h: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = r
	c.height = h
	c.radial_segments = 16
	c.rings = 4
	return c


static func sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 16
	s.rings = 8
	return s
