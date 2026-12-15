@tool
extends Node3D
## Procedurally generates the repetitive hull detail — structural ribs and
## wall cable runs — so the .tscn stays readable and tweakable.
##
## Ribs are square-section arcs hugging the inner hull wall. Where a rib would
## cross a window cutout, a gap is cut automatically (so keep `windows` in sync
## with the CSG window cutouts in Cabin.tscn).
##
## Angles are measured around the tube axis (Z): 0 deg = starboard (+X),
## 90 deg = ceiling (+Y), 180 deg = port (-X), 270 deg = floor.
##
## Runs in the editor too (@tool), so you see the ribs while laying out. The
## generated meshes are not saved into the scene (no owner).

@export var hull_inner_radius: float = 0.75
@export var tube_half_length: float = 1.25

@export_group("Ribs")
@export var rib_z_positions: PackedFloat32Array = [-1.05, -0.6, -0.12, 0.36, 0.84]
@export var rib_depth: float = 0.035        ## How far the rib stands off the wall.
@export var rib_width: float = 0.04         ## Along the tube axis.
@export var rib_material: Material

@export_group("Windows (keep in sync with CSG cutouts)")
## x = angle deg, y = z position, z = cutout radius (m).
@export var windows: PackedVector3Array = [Vector3(171.09, -0.15, 0.16), Vector3(40.0, 0.45, 0.16)]
@export var window_margin: float = 0.06     ## Extra clearance (frame thickness).

@export_group("Cables")
## x = angle deg, y = radius (m), z = colour index into cable_materials.
@export var cables: PackedVector3Array = [
	Vector3(100.0, 0.010, 0), Vector3(104.0, 0.010, 0), Vector3(108.0, 0.014, 1),
	Vector3(128.0, 0.008, 2), Vector3(-6.0, 0.012, 0), Vector3(-11.0, 0.009, 1),
	Vector3(4.0, 0.008, 2), Vector3(215.0, 0.016, 0), Vector3(222.0, 0.010, 0),
]
@export var cable_materials: Array[Material] = []
## Cables zig-zag slightly between rib clamps (zero-g slack), in metres.
@export var cable_slack: float = 0.012

@export var rebuild: bool = false:
	set(value):
		rebuild = false
		if is_inside_tree():
			_build()


func _ready() -> void:
	_build()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	var rib_r := hull_inner_radius - rib_depth * 0.5
	for z in rib_z_positions:
		for arc in _rib_arcs(z, rib_r):
			_add_mesh(_make_arc_rib(arc.x, arc.y, z, rib_r), rib_material, "Rib")
	for i in cables.size():
		var c := cables[i]
		var mat: Material = null
		if cable_materials.size() > 0:
			mat = cable_materials[int(c.z) % cable_materials.size()]
		_add_mesh(_make_cable(c.x, c.y, i), mat, "Cable")


func _add_mesh(mesh: Mesh, mat: Material, base_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = base_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)


## Returns angle ranges (degrees, x=start, y=end) for a rib at z, skipping
## every window it would cross.
func _rib_arcs(z: float, r: float) -> Array[Vector2]:
	var gaps: Array[Vector2] = []
	for w in windows:
		var dz := absf(z - w.y)
		var reach := w.z + window_margin + rib_width * 0.5
		if dz < reach:
			var half_chord := sqrt(reach * reach - dz * dz)
			var half_angle := rad_to_deg(asin(clampf(half_chord / r, 0.0, 1.0)))
			gaps.append(Vector2(w.x - half_angle, w.x + half_angle))
	if gaps.is_empty():
		return [Vector2(0.0, 360.0)]
	# Walk round the circle starting at the first gap's end.
	gaps.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var arcs: Array[Vector2] = []
	for i in gaps.size():
		var start := gaps[i].y
		var end := gaps[(i + 1) % gaps.size()].x
		if end <= start:
			end += 360.0
		arcs.append(Vector2(start, end))
	return arcs


func _ring_point(angle_deg: float, r: float, z: float) -> Vector3:
	var a := deg_to_rad(angle_deg)
	return Vector3(cos(a) * r, sin(a) * r, z)


## Square-section rib following an arc of the hull.
func _make_arc_rib(a0: float, a1: float, z: float, r: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)  # Flat normals: crisp, machined edges.
	var segs := maxi(int((a1 - a0) / 6.0), 2)
	var hd := rib_depth * 0.5
	var hw := rib_width * 0.5
	# Cross-section corners as (radial offset, z offset).
	var prof := [Vector2(-hd, -hw), Vector2(hd, -hw), Vector2(hd, hw), Vector2(-hd, hw)]
	var rings: Array = []
	for s in segs + 1:
		var a := lerpf(a0, a1, float(s) / segs)
		var radial := Vector3(cos(deg_to_rad(a)), sin(deg_to_rad(a)), 0.0)
		var ring: Array[Vector3] = []
		for p in prof:
			ring.append(radial * (r + p.x) + Vector3(0, 0, z + p.y))
		rings.append(ring)
	for s in segs:
		for k in 4:
			var k2 := (k + 1) % 4
			_quad(st, rings[s][k], rings[s][k2], rings[s + 1][k2], rings[s + 1][k])
	# End caps (only meaningful when the rib is broken by a window).
	if a1 - a0 < 359.0:
		_quad(st, rings[0][3], rings[0][2], rings[0][1], rings[0][0])
		_quad(st, rings[segs][0], rings[segs][1], rings[segs][2], rings[segs][3])
	st.generate_normals()
	return st.commit()


## A cable running the length of the tube, clamped at each rib and drifting
## slightly between them.
func _make_cable(angle_deg: float, radius: float, seed_i: int) -> ArrayMesh:
	var wall_r := hull_inner_radius - rib_depth - radius - 0.002
	var pts: PackedVector3Array = []
	var anchors: Array[float] = [-tube_half_length + 0.05]
	for z in rib_z_positions:
		anchors.append(z)
	anchors.append(tube_half_length - 0.05)
	anchors.sort()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1000 + seed_i
	for i in anchors.size() - 1:
		var z0 := anchors[i]
		var z1 := anchors[i + 1]
		var bulge := cable_slack * rng.randf_range(0.3, 1.0)
		var sub := 6
		for s in sub:
			var t := float(s) / sub
			var off := sin(t * PI) * bulge   # Drift inward off the wall.
			pts.append(_ring_point(angle_deg, wall_r - off, lerpf(z0, z1, t)))
	pts.append(_ring_point(angle_deg, wall_r, anchors[-1]))
	return _make_tube(pts, radius, 6)


## Generic tube along a polyline (used for cables).
func _make_tube(pts: PackedVector3Array, radius: float, sides: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for i in pts.size():
		var fwd := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var side := fwd.cross(Vector3.UP)
		if side.length_squared() < 0.001:
			side = fwd.cross(Vector3.RIGHT)
		side = side.normalized()
		var up := side.cross(fwd).normalized()
		var ring: Array[Vector3] = []
		for k in sides:
			var a := TAU * float(k) / sides
			ring.append(pts[i] + (side * cos(a) + up * sin(a)) * radius)
		rings.append(ring)
	for i in pts.size() - 1:
		for k in sides:
			var k2 := (k + 1) % sides
			_quad(st, rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k])
	st.generate_normals()
	return st.commit()


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
	st.add_vertex(a); st.add_vertex(c); st.add_vertex(d)
