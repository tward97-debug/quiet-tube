@tool
extends Node3D
## CabinBuilder — lays out the UPRIGHT cabin from a handful of numbers.
##
## The tube stands vertically (axis = Y): floor at y = 0, ceiling at
## y = interior_height. A floor-level cabinet wraps the whole way round the
## wall, and the monitors stand on its top. Everything that depends on the
## cabinet size (monitor positions, LEDs, window cut-outs, the sun direction)
## is placed from here, so changing cabinet_depth / cabinet_height in the
## inspector re-lays the room.
##
## Angles are "yaw" degrees seen from the chair: 0 = straight ahead (-Z),
## +90 = left (port), -90 = right (starboard), 180 = behind you.
##
## Runs in the editor (@tool). Generated nodes have no owner, so they are not
## saved into the .tscn — only the parameters are.

@export_group("Tube")
@export var inner_radius: float = 0.75
@export var interior_height: float = 2.0

@export_group("Cabinet")
## How far the cabinet sticks out from the wall (~1 ft).
@export var cabinet_depth: float = 0.30
## Height of the cabinet top above the floor (1.5 ft = 0.46 m).
@export var cabinet_height: float = 0.46
@export var door_width_target: float = 0.2
@export var toe_kick_height: float = 0.08
@export var toe_kick_depth: float = 0.06
@export var top_thickness: float = 0.03
@export var top_overhang: float = 0.02

@export_group("Structure")
@export var rib_heights: PackedFloat32Array = [0.98, 1.62, 1.9]
@export var rib_depth: float = 0.035
@export var rib_width: float = 0.04
## Fraction of the smaller cross-section side used as corner radius (0.5 = fully round).
@export_range(0.0, 0.5) var corner_roundness: float = 0.45
@export var stringer_yaws: PackedFloat32Array = [22.5, 67.5, 112.5, 157.5, -157.5, -112.5, -67.5, -22.5]
## x = yaw, y = radius (m), z = material index.
@export var cables: PackedVector3Array = [
	Vector3(122.0, 0.010, 0), Vector3(125.0, 0.010, 0), Vector3(128.0, 0.014, 1),
	Vector3(135.0, 0.012, 0), Vector3(138.0, 0.009, 2),
	Vector3(142.0, 0.016, 0), Vector3(145.0, 0.010, 1),
]

@export_group("Doorway")
## Opening in the wall (and a gap in the cabinet) leading aft to the corridor.
@export var door_yaw: float = 180.0
@export var door_half_deg: float = 22.0
@export var door_height: float = 1.8

@export_group("Shelf")
## Small rounded wall shelf above the monitors (holds the rubber duck).
@export var shelf_yaw: float = -12.0
@export var shelf_height: float = 1.06
@export var shelf_width: float = 0.17
@export var shelf_depth: float = 0.09

@export_group("Windows")
## x = yaw, y = centre height, z = cut-out radius.
@export var windows: PackedVector3Array = [Vector3(90.0, 1.32, 0.36), Vector3(-118.0, 1.35, 0.36)]
@export var hull: CSGCombiner3D

@export_group("Placement")
@export var eye: Node3D
@export var monitors: Array[Node3D] = []
@export var monitor_yaws: PackedFloat32Array = [0.0, 48.0, -48.0, -87.0]
## Screen heights (m), to stand each monitor on the cabinet top.
@export var monitor_screen_heights: PackedFloat32Array = [0.25, 0.25, 0.25, 0.25]
@export var monitor_screen_widths: PackedFloat32Array = [0.4, 0.4, 0.4, 0.4]
@export var monitor_wall_inset: float = 0.13
@export var monitor_lift: float = 0.06
@export var blink_led: Node3D
@export var instrument_glow: Node3D
## Ornament placed on the wall shelf (the rubber duck).
@export var shelf_ornament: Node3D
## Rare-find shelves: (yaw, height, width) each, filled left to right.
@export var trophy_shelves: PackedVector3Array = [Vector3(36.0, 1.06, 0.3), Vector3(-45.0, 1.06, 0.3)]
@export var trophy_node: Node3D
## Contract machines that sit on the worktop.
@export var assembler_node: Node3D
@export var dispenser_node: Node3D
@export var assembler_yaw: float = 102.0
@export var dispenser_yaw: float = 138.0
@export var sun: DirectionalLight3D
@export var sun_window: int = 0
## The beam enters through windows[sun_window] and passes through this point.
@export var sun_target: Vector3 = Vector3(0.0, 1.1, 0.0)

@export_group("Materials")
@export var cabinet_material: Material
@export var door_material: Material
@export var backing_material: Material
@export var handle_material: Material
@export var rib_material: Material
@export var frame_material: Material
@export var glass_material: Material
@export var floor_material: Material
@export var led_strip_material: Material
@export var led_materials: Array[Material] = []
@export var cable_materials: Array[Material] = []

@export var rebuild: bool = false:
	set(value):
		rebuild = false
		if is_inside_tree():
			build()

const SEGMENTS := 96
var _gen: Node3D


func _ready() -> void:
	build()


func build() -> void:
	if _gen:
		_gen.free()
	_gen = Node3D.new()
	_gen.name = "Generated"
	add_child(_gen)
	if hull:
		for c in hull.get_children():
			if c.has_meta("generated"):
				c.free()

	_build_cabinet()
	_build_floor_and_ceiling()
	_build_ribs()
	_build_stringers()
	_build_cables()
	_build_windows()
	_place_monitors()
	_place_lights()
	_build_shelf()
	_place_props()
	_build_doorway()


# ==========================================================================
# Helpers
# ==========================================================================
func _dir(yaw_deg: float) -> Vector3:
	var a := deg_to_rad(yaw_deg)
	return Vector3(-sin(a), 0.0, -cos(a))


func _pt(yaw_deg: float, r: float, y: float) -> Vector3:
	return _dir(yaw_deg) * r + Vector3(0.0, y, 0.0)


func _r_in() -> float:
	return inner_radius - cabinet_depth


## Adds a quad whose front face points along `n` (flat normal).
func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	# Godot's front-face normal for triangle (p0,p1,p2) is (p0-p2)x(p0-p1).
	if (a - c).cross(a - b).dot(n) < 0.0:
		var t := b
		b = d
		d = t
	st.set_normal(n)
	for v in [a, b, c, a, c, d]:
		st.add_vertex(v)


## A band of a cylinder between two heights, facing inward or outward.
func _cyl_band(st: SurfaceTool, r: float, y0: float, y1: float, a0: float, a1: float, inward: bool, segs: int = SEGMENTS) -> void:
	var n := maxi(int(segs * absf(a1 - a0) / 360.0), 1)
	for i in n:
		var t0 := lerpf(a0, a1, float(i) / n)
		var t1 := lerpf(a0, a1, float(i + 1) / n)
		var nrm := _dir((t0 + t1) * 0.5) * (-1.0 if inward else 1.0)
		_quad(st, _pt(t0, r, y0), _pt(t1, r, y0), _pt(t1, r, y1), _pt(t0, r, y1), nrm)


## A flat ring (annulus) at height y facing up or down.
func _annulus(st: SurfaceTool, r0: float, r1: float, y: float, up: bool, a0: float = -180.0, a1: float = 180.0) -> void:
	var n := maxi(int(SEGMENTS * absf(a1 - a0) / 360.0), 1)
	var nrm := Vector3.UP if up else Vector3.DOWN
	for i in n:
		var t0 := lerpf(a0, a1, float(i) / n)
		var t1 := lerpf(a0, a1, float(i + 1) / n)
		_quad(st, _pt(t0, r0, y), _pt(t1, r0, y), _pt(t1, r1, y), _pt(t0, r1, y), nrm)


func _commit(st: SurfaceTool, mat: Material, node_name: String, shadows: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gen.add_child(mi)
	return mi


func _new_st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


func _add_box(size: Vector3, xform: Transform3D, mat: Material, node_name: String) -> void:
	var box := BoxMesh.new()
	box.size = size
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = box
	mi.material_override = mat
	mi.transform = xform
	_gen.add_child(mi)


## Basis whose -Z points along `forward` (horizontal), +Y up.
func _facing(forward: Vector3) -> Basis:
	return Basis.looking_at(forward, Vector3.UP)


## Quad with per-vertex (smooth) normals; winding follows the averaged normal.
func _quad_smooth(st: SurfaceTool, v: Array, n: Array) -> void:
	var avg: Vector3 = n[0] + n[1] + n[2] + n[3]
	var a: Vector3 = v[0]
	if (a - v[2]).cross(a - v[1]).dot(avg) < 0.0:
		v = [v[0], v[3], v[2], v[1]]
		n = [n[0], n[3], n[2], n[1]]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_normal(n[i])
		st.add_vertex(v[i])


## Rounded-rectangle outline: [points, normals], counter-clockwise.
func _rounded_rect(w: float, h: float, r: float, seg: int = 4) -> Array:
	r = clampf(r, 0.0, minf(w, h) * 0.5)
	var pts := PackedVector2Array()
	var nrm := PackedVector2Array()
	var cx := w * 0.5 - r
	var cy := h * 0.5 - r
	var centres := [Vector2(cx, cy), Vector2(-cx, cy), Vector2(-cx, -cy), Vector2(cx, -cy)]
	for c in 4:
		for i in seg + 1:
			var ang := deg_to_rad(90.0 * c + 90.0 * float(i) / seg)
			var dir := Vector2(cos(ang), sin(ang))
			pts.append(centres[c] + dir * r)
			nrm.append(dir)
	return [pts, nrm]


## Sweeps a 2D profile along a list of frames. Each frame is
## [origin, x_axis, y_axis, scale]; profile x/y map onto those axes.
func _sweep(st: SurfaceTool, frames: Array, prof: Array, closed_path: bool, closed_profile: bool = true) -> void:
	var pts: PackedVector2Array = prof[0]
	var nrm: PackedVector2Array = prof[1]
	var rings_v: Array = []
	var rings_n: Array = []
	for f in frames:
		var o: Vector3 = f[0]
		var ax: Vector3 = f[1]
		var ay: Vector3 = f[2]
		var sc: float = f[3]
		var rv: Array[Vector3] = []
		var rn: Array[Vector3] = []
		for i in pts.size():
			rv.append(o + (ax * pts[i].x + ay * pts[i].y) * sc)
			rn.append((ax * nrm[i].x + ay * nrm[i].y).normalized())
		rings_v.append(rv)
		rings_n.append(rn)
	var nf := frames.size()
	var np := pts.size()
	var f_count := nf if closed_path else nf - 1
	var p_count := np if closed_profile else np - 1
	for i in f_count:
		var i2 := (i + 1) % nf
		for j in p_count:
			var j2 := (j + 1) % np
			_quad_smooth(st,
				[rings_v[i][j], rings_v[i][j2], rings_v[i2][j2], rings_v[i2][j]],
				[rings_n[i][j], rings_n[i][j2], rings_n[i2][j2], rings_n[i2][j]])


func _add_mesh(mesh: Mesh, xform: Transform3D, mat: Material, node_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = xform
	_gen.add_child(mi)


# ==========================================================================
# Cabinet: a ring of cupboards round the base of the wall
# ==========================================================================
func _build_cabinet() -> void:
	var r_in := _r_in()
	var h := cabinet_height
	var t := top_thickness
	var lip := r_in - top_overhang

	# Worktop with a fully rounded (bullnose) front edge.
	var nose_r := t * 0.5
	var nose_c := lip + nose_r
	var top := _new_st()
	var c0 := _cab_a0()
	var c1 := _cab_a1()
	_annulus(top, nose_c, inner_radius, h, true, c0, c1)
	if nose_c < r_in:
		_annulus(top, nose_c, r_in, h - t, false, c0, c1)
	var half := PackedVector2Array()
	var half_n := PackedVector2Array()
	for i in 9:
		var ang := deg_to_rad(90.0 + 180.0 * i / 8.0)
		half_n.append(Vector2(cos(ang), sin(ang)))
		half.append(half_n[i] * nose_r)
	var nose_frames: Array = []
	for i in SEGMENTS + 1:
		var a := lerpf(c0, c1, float(i) / SEGMENTS)
		nose_frames.append([_pt(a, nose_c, h - nose_r), _dir(a), Vector3.UP, 1.0])
	_sweep(top, nose_frames, [half, half_n], false, false)
	_commit(top, cabinet_material, "CabinetTop")

	# Carcass behind the doors (dark, shows through the door gaps) + toe kick.
	var body := _new_st()
	_cyl_band(body, r_in, toe_kick_height, h - t, c0, c1, true)
	_annulus(body, r_in, r_in + toe_kick_depth, toe_kick_height, false, c0, c1)
	_cyl_band(body, r_in + toe_kick_depth, 0.0, toe_kick_height, c0, c1, true)
	_commit(body, backing_material, "CabinetCarcass")
	# End panels where the cabinet stops at the doorway.
	var ends := _new_st()
	_quad(ends, _pt(c0, inner_radius, 0.0), _pt(c0, r_in, 0.0), _pt(c0, r_in, h), _pt(c0, inner_radius, h), _dir(c0 - 90.0))
	_quad(ends, _pt(c1, r_in, 0.0), _pt(c1, inner_radius, 0.0), _pt(c1, inner_radius, h), _pt(c1, r_in, h), _dir(c1 + 90.0))
	_commit(ends, cabinet_material, "CabinetEnds")

	# Doors: slightly proud panels with hairline gaps, one handle each.
	var span := c1 - c0
	var count := maxi(roundi(deg_to_rad(span) * r_in / door_width_target), 6)
	var step := span / count
	var gap_deg := rad_to_deg(0.004 / r_in)
	var door_r := r_in - 0.006
	var y0 := toe_kick_height + 0.015
	var y1 := h - t - 0.015
	var doors := _new_st()
	for i in count:
		var a0 := c0 + i * step + gap_deg
		var a1 := c0 + (i + 1) * step - gap_deg
		_cyl_band(doors, door_r, y0, y1, a0, a1, true, SEGMENTS * 2)
		# Door edges (thickness), so the gaps read as real gaps.
		_quad(doors, _pt(a0, door_r, y0), _pt(a0, r_in, y0), _pt(a0, r_in, y1), _pt(a0, door_r, y1), _dir(a0 - 90.0))
		_quad(doors, _pt(a1, door_r, y0), _pt(a1, r_in, y0), _pt(a1, r_in, y1), _pt(a1, door_r, y1), _dir(a1 + 90.0))
		var mid := (a0 + a1) * 0.5
		var hp := _pt(mid, door_r - 0.012, y1 - 0.06)
		var bar := CapsuleMesh.new()
		bar.radius = 0.006
		bar.height = 0.075
		bar.radial_segments = 12
		bar.rings = 4
		var along := _dir(mid - 90.0)  # tangential
		_add_mesh(bar, Transform3D(Basis(along.cross(Vector3.UP), along, Vector3.UP), hp), handle_material, "Handle")
	_commit(doors, door_material, "CabinetDoors")

	# Faint LED strip under the worktop lip: the cabin's "night light".
	var strip := _new_st()
	_cyl_band(strip, r_in - 0.001, h - t - 0.006, h - t - 0.002, c0, c1, true)
	_commit(strip, led_strip_material, "CabinetLedStrip", false)


func _build_floor_and_ceiling() -> void:
	# Floor grate over the free floor inside the cabinet ring.
	var floor_mesh := CylinderMesh.new()
	floor_mesh.top_radius = _r_in() + toe_kick_depth
	floor_mesh.bottom_radius = floor_mesh.top_radius
	floor_mesh.height = 0.01
	floor_mesh.radial_segments = 48
	var f := MeshInstance3D.new()
	f.name = "FloorGrate"
	f.mesh = floor_mesh
	f.material_override = floor_material
	f.position = Vector3(0, 0.005, 0)
	_gen.add_child(f)

	# Ceiling hatch ring.
	var hatch := TorusMesh.new()
	hatch.inner_radius = 0.24
	hatch.outer_radius = 0.29
	hatch.rings = 48
	hatch.ring_segments = 8
	var hm := MeshInstance3D.new()
	hm.name = "CeilingHatch"
	hm.mesh = hatch
	hm.material_override = frame_material
	hm.position = Vector3(0, interior_height - 0.012, 0)
	_gen.add_child(hm)


## The cabinet runs round the wall from c0 to c1, leaving the doorway clear.
func _cab_a0() -> float:
	return door_yaw + door_half_deg - 360.0


func _cab_a1() -> float:
	return door_yaw - door_half_deg


## Cuts the aft doorway through the hull, floors it, and frames it with
## rounded jambs and a lintel.
func _build_doorway() -> void:
	var out := _dir(door_yaw)
	var side := _dir(door_yaw - 90.0)
	var half_w := inner_radius * sin(deg_to_rad(door_half_deg))
	var inner_z := inner_radius * cos(deg_to_rad(door_half_deg))
	if hull:
		var cut := CSGBox3D.new()
		cut.set_meta("generated", true)
		cut.operation = CSGShape3D.OPERATION_SUBTRACTION
		cut.size = Vector3(half_w * 2.0, door_height, 0.4)
		cut.material = frame_material
		cut.transform = Transform3D(_facing(out), out * (inner_radius + 0.05) + Vector3.UP * door_height * 0.5)
		hull.add_child(cut)
	# Floor plate across the cabinet gap, out to the corridor deck.
	var plate := BoxMesh.new()
	plate.size = Vector3(half_w * 2.0 + 0.04, 0.01, inner_radius + 0.1 - (_r_in() + toe_kick_depth) + 0.05)
	var mid_r := (_r_in() + toe_kick_depth - 0.05 + inner_radius + 0.1) * 0.5
	_add_mesh(plate, Transform3D(_facing(out), out * mid_r + Vector3.UP * 0.005), floor_material, "DoorPlate")
	# Jambs + lintel: rounded bars that hide the raw cut edges.
	var t := 0.06
	for sgn in [-1.0, 1.0]:
		var jamb := MeshKit.rounded_box(Vector3(t, door_height + t, 0.12), 0.025)
		var pos: Vector3 = out * (inner_z + 0.03) + side * sgn * (half_w + t * 0.35) + Vector3.UP * (door_height + t) * 0.5
		_add_mesh(jamb, Transform3D(_facing(out), pos), frame_material, "DoorJamb")
	var lintel := MeshKit.rounded_box(Vector3(half_w * 2.0 + t * 1.7, t, 0.12), 0.025)
	_add_mesh(lintel, Transform3D(_facing(out), out * (inner_z + 0.03) + Vector3.UP * (door_height + t * 0.35)), frame_material, "DoorLintel")


# ==========================================================================
# Hull structure
# ==========================================================================
func _build_ribs() -> void:
	var r := inner_radius - rib_depth * 0.5
	var prof := _rounded_rect(rib_depth, rib_width, minf(rib_depth, rib_width) * corner_roundness)
	for y in rib_heights:
		for arc in _rib_arcs(y, r):
			var full := arc.y - arc.x >= 359.0
			var frames: Array = []
			var n := maxi(int(SEGMENTS * (arc.y - arc.x) / 360.0), 2)
			var cap_deg := rad_to_deg(rib_width * 0.5 / r)
			if not full:
				_rib_cap_frames(frames, arc.x, -cap_deg, r, y, true)
			for i in (n if full else n + 1):
				var a := lerpf(arc.x, arc.y, float(i) / n)
				frames.append([_pt(a, r, y), _dir(a), Vector3.UP, 1.0])
			if not full:
				_rib_cap_frames(frames, arc.y, cap_deg, r, y, false)
			var st := _new_st()
			_sweep(st, frames, prof, full)
			_commit(st, rib_material, "Rib")


## Rounded end for a rib that stops at a window: the profile shrinks to a
## point over a short distance, like the end of a bar of soap.
func _rib_cap_frames(frames: Array, a_end: float, span: float, r: float, y: float, leading: bool) -> void:
	var steps := 4
	var order := range(steps, 0, -1) if leading else range(1, steps + 1)
	for k in order:
		var t := float(k) / steps
		var a := a_end + span * t
		frames.append([_pt(a, r, y), _dir(a), Vector3.UP, sqrt(maxf(1.0 - t * t, 0.0))])


## Angle ranges for a rib at height y, leaving gaps where it would cross a window.
func _rib_arcs(y: float, r: float) -> Array[Vector2]:
	var gaps: Array[Vector2] = []
	for w in windows:
		var dy := absf(y - w.y)
		var reach := w.z + 0.07 + rib_width * 0.5
		if dy < reach:
			var half := rad_to_deg(asin(clampf(sqrt(reach * reach - dy * dy) / r, 0.0, 1.0)))
			gaps.append(Vector2(w.x - half, w.x + half))
	if y < door_height + 0.08:
		var dh := door_half_deg + rad_to_deg((0.06 + rib_width * 0.5) / r)
		gaps.append(Vector2(door_yaw - dh, door_yaw + dh))
	if gaps.is_empty():
		return [Vector2(-180.0, 180.0)]
	gaps.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
	var arcs: Array[Vector2] = []
	for i in gaps.size():
		var s := gaps[i].y
		var e := gaps[(i + 1) % gaps.size()].x
		if e <= s:
			e += 360.0
		arcs.append(Vector2(s, e))
	return arcs


## Vertical stringers from the worktop to the ceiling, skipping windows.
func _build_stringers() -> void:
	var length := interior_height - cabinet_height
	for yaw in stringer_yaws:
		var blocked := false
		for w in windows:
			if absf(wrapf(yaw - w.x, -180.0, 180.0)) < rad_to_deg((w.z + 0.08) / inner_radius):
				blocked = true
		if absf(wrapf(yaw - door_yaw, -180.0, 180.0)) < door_half_deg + 6.0:
			blocked = true
		if blocked:
			continue
		var r := inner_radius - rib_depth * 0.5
		var prof := _rounded_rect(rib_depth, rib_width, minf(rib_depth, rib_width) * corner_roundness)
		var tangent := _dir(yaw - 90.0)
		var frames := [
			[_pt(yaw, r, cabinet_height), _dir(yaw), tangent, 1.0],
			[_pt(yaw, r, cabinet_height + length), _dir(yaw), tangent, 1.0],
		]
		var st := _new_st()
		_sweep(st, frames, prof, false)
		_commit(st, rib_material, "Stringer")


## Cables run up the wall from the worktop, then across the ceiling to the hatch.
func _build_cables() -> void:
	for i in cables.size():
		var c := cables[i]
		var wall_r := inner_radius - rib_depth - c.y - 0.003
		var pts: PackedVector3Array = []
		var rng := RandomNumberGenerator.new()
		rng.seed = 500 + i
		var y0 := cabinet_height + 0.01
		var y1 := interior_height - 0.06
		var anchors: Array[float] = [y0]
		for ry in rib_heights:
			if ry > y0 and ry < y1:
				anchors.append(ry)
		anchors.append(y1)
		for k in anchors.size() - 1:
			var bulge := 0.006 * rng.randf_range(0.3, 1.0)
			for s in 8:
				var t := float(s) / 8.0
				pts.append(_pt(c.x, wall_r - sin(t * PI) * bulge, lerpf(anchors[k], anchors[k + 1], t)))
		# Bend over onto the ceiling and run in to the hatch.
		var ceil_y := interior_height - c.y - 0.004
		pts.append(_pt(c.x, wall_r - 0.03, ceil_y))
		pts.append(_pt(c.x, 0.3, ceil_y))
		var mat: Material = null
		if cable_materials.size() > 0:
			mat = cable_materials[int(c.z) % cable_materials.size()]
		var mi := MeshInstance3D.new()
		mi.name = "Cable"
		mi.mesh = _make_tube(pts, c.y, 8)
		mi.material_override = mat
		_gen.add_child(mi)


func _make_tube(pts: PackedVector3Array, radius: float, sides: int) -> ArrayMesh:
	var st := _new_st()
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
			var a: Vector3 = rings[i][k]
			var b: Vector3 = rings[i][k2]
			var c: Vector3 = rings[i + 1][k2]
			var d: Vector3 = rings[i + 1][k]
			_quad(st, a, b, c, d, ((a + b + c + d) * 0.25 - (pts[i] + pts[i + 1]) * 0.5).normalized())
	return st.commit()


# ==========================================================================
# Windows (CSG cut-outs in the hull + thick frames + glass)
# ==========================================================================
func _window_basis(yaw: float) -> Basis:
	# Local Y = outward radial (cylinder/torus axis), local Z = world up.
	var y := _dir(yaw)
	var z := Vector3.UP
	return Basis(y.cross(z), y, z)


func _build_windows() -> void:
	for w in windows:
		var b := _window_basis(w.x)
		var centre := _pt(w.x, 0.0, w.y)
		if hull:
			var cut := CSGCylinder3D.new()
			cut.set_meta("generated", true)
			cut.operation = CSGShape3D.OPERATION_SUBTRACTION
			cut.radius = w.z
			cut.height = 0.3
			cut.sides = 32
			cut.material = frame_material
			cut.transform = Transform3D(b, centre + _dir(w.x) * (inner_radius + 0.025))
			hull.add_child(cut)

		var frame := TorusMesh.new()
		# The ring overlaps the hole a little so it hides the raw cut edge of the hull.
		frame.inner_radius = w.z - 0.025
		frame.outer_radius = w.z + 0.065
		frame.rings = 40
		frame.ring_segments = 10
		var fm := MeshInstance3D.new()
		fm.name = "WindowFrame"
		fm.mesh = frame
		fm.material_override = frame_material
		fm.transform = Transform3D(b, centre + _dir(w.x) * (inner_radius - 0.012))
		_gen.add_child(fm)

		var glass := CylinderMesh.new()
		glass.top_radius = w.z + 0.01
		glass.bottom_radius = w.z + 0.01
		glass.height = 0.006
		glass.radial_segments = 32
		var gm := MeshInstance3D.new()
		gm.name = "WindowGlass"
		gm.mesh = glass
		gm.material_override = glass_material
		gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gm.transform = Transform3D(b, centre + _dir(w.x) * (inner_radius + 0.01))
		_gen.add_child(gm)


# ==========================================================================
# Things that sit on / depend on the cabinet
# ==========================================================================
func _place_monitors() -> void:
	if eye == null:
		return
	var eye_pos := eye.global_position
	for i in monitors.size():
		var m := monitors[i]
		if m == null:
			continue
		var yaw := monitor_yaws[i] if i < monitor_yaws.size() else 0.0
		var sh := monitor_screen_heights[i] if i < monitor_screen_heights.size() else 0.25
		var foot := _pt(yaw, inner_radius - monitor_wall_inset, cabinet_height)
		var pos := foot + Vector3(0, monitor_lift + sh * 0.5 + 0.015, 0)
		# Screen faces +Z, so point -Z away from the eye.
		m.global_transform = Transform3D(Basis.looking_at((pos - eye_pos).normalized(), Vector3.UP), pos)
		var arm := m.get_node_or_null("Arm")
		if arm:
			arm.visible = false
		var sw := monitor_screen_widths[i] if i < monitor_screen_widths.size() else 0.4
		var bezel := m.get_node_or_null("Bezel") as MeshInstance3D
		if bezel:
			var mat := bezel.get_active_material(0)
			bezel.mesh = _rounded_bezel(sw + 0.03, sh + 0.03, 0.02, 0.025)
			bezel.position = Vector3.ZERO
			bezel.material_override = mat
		# Stand: rounded post + pebble foot on the worktop.
		var back := _dir(yaw) * 0.035
		var post_h := pos.y - cabinet_height
		var post := CapsuleMesh.new()
		post.radius = 0.016
		post.height = post_h + 0.032
		_add_mesh(post, Transform3D(Basis.IDENTITY, foot + back + Vector3(0, post_h * 0.5, 0)), handle_material, "MonitorPost")
		var pebble := SphereMesh.new()
		pebble.radius = 0.075
		pebble.height = 0.024
		_add_mesh(pebble, Transform3D(Basis.IDENTITY, foot + back), handle_material, "MonitorFoot")


## Monitor housing: rounded-rectangle slab whose front face sits at z = 0
## (around the screen) with a softly rounded front and back edge.
func _rounded_bezel(w: float, h: float, r: float, depth: float) -> ArrayMesh:
	var prof := _rounded_rect(w, h, r, 6)
	var st := _new_st()
	var e := 0.006
	var frames := [
		[Vector3(0, 0, -depth), Vector3.RIGHT, Vector3.UP, 1.0 - e / w * 2.0],
		[Vector3(0, 0, -depth + e * 0.4), Vector3.RIGHT, Vector3.UP, 1.0],
		[Vector3(0, 0, -e * 0.4), Vector3.RIGHT, Vector3.UP, 1.0],
		[Vector3(0, 0, -0.0005), Vector3.RIGHT, Vector3.UP, 1.0 - e / w * 2.0],
	]
	_sweep(st, frames, prof, false)
	# Flat front and back faces (fans from the centre).
	var pts: PackedVector2Array = prof[0]
	for side in [[-0.0005, 1.0 - e / w * 2.0, Vector3.BACK], [-depth, 1.0 - e / w * 2.0, Vector3.FORWARD]]:
		var z: float = side[0]
		var sc: float = side[1]
		var n: Vector3 = side[2]
		for i in pts.size():
			var p0 := Vector3(pts[i].x * sc, pts[i].y * sc, z)
			var p1 := Vector3(pts[(i + 1) % pts.size()].x * sc, pts[(i + 1) % pts.size()].y * sc, z)
			var c := Vector3(0, 0, z)
			if (c - p1).cross(c - p0).dot(n) < 0.0:
				var tmp := p0
				p0 = p1
				p1 = tmp
			st.set_normal(n)
			st.add_vertex(c)
			st.add_vertex(p0)
			st.add_vertex(p1)
	return st.commit()


## A flat pill-shaped shelf (a squashed capsule, so no sharp edges) on two
## pebble brackets, just above a rib.
func _build_shelf() -> void:
	var sh := _make_shelf(shelf_yaw, shelf_height, shelf_width, "Shelf")
	if shelf_ornament:
		var top: Vector3 = sh.top + sh.radial * 0.008
		# The duck faces +Z: turn it toward the seat, then a little to one side.
		var face := _face_eye(top).rotated(Vector3.UP, deg_to_rad(25.0))
		shelf_ornament.global_transform = Transform3D(face.scaled(Vector3.ONE * 1.15), top)
	# Trophy shelves: slots spread along each shelf, models facing the seat.
	var slots: Array = []
	for k in trophy_shelves.size():
		var t := trophy_shelves[k]
		var ts := _make_shelf(t.x, t.y, t.z, "TrophyShelf%d" % k)
		var count := 4 if k == 0 else 3
		for j in count:
			var off := (j - (count - 1) * 0.5) * t.z / (count + 0.3)
			var p: Vector3 = ts.top + ts.tangent * off + ts.radial * 0.006
			slots.append(Transform3D(_face_eye(p), p))
	if trophy_node and trophy_node.has_method("place"):
		trophy_node.place(slots)


func _face_eye(p: Vector3) -> Basis:
	var to_eye := Vector3.BACK
	if eye:
		to_eye = eye.global_position - p
	to_eye.y = 0.0
	return Basis.looking_at(-to_eye.normalized(), Vector3.UP)


## Builds one pill-shaped shelf; returns {top, radial, tangent}.
func _make_shelf(yaw: float, height: float, width: float, node_name: String) -> Dictionary:
	var wall_r := inner_radius - rib_depth - 0.004
	var r := wall_r - shelf_depth * 0.5
	var radial := -_dir(yaw)          # points from wall toward the centre
	var tangent := _dir(yaw - 90.0)
	var thick := 0.014
	var cap := CapsuleMesh.new()
	cap.radius = shelf_depth * 0.5
	cap.height = width
	cap.radial_segments = 24
	cap.rings = 6
	# Capsule axis (local Y) runs along the wall; squash local Z into the thickness.
	var basis := Basis(radial, tangent, Vector3.UP * (thick / shelf_depth))
	var centre := _pt(yaw, r, height)
	_add_mesh(cap, Transform3D(basis, centre), handle_material, node_name)
	for side in [-1.0, 1.0]:
		var b := SphereMesh.new()
		b.radius = 0.016
		b.height = 0.05
		var pos: Vector3 = _pt(yaw, wall_r - 0.012, height - 0.02) + tangent * side * width * 0.3
		_add_mesh(b, Transform3D(Basis.IDENTITY, pos), handle_material, node_name + "Bracket")
	return {"top": centre + Vector3(0, thick * 0.5 - 0.001, 0), "radial": radial, "tangent": tangent}


## Machines stand on the worktop, turned to face the seat.
func _place_props() -> void:
	for pair in [[assembler_node, assembler_yaw, 0.11], [dispenser_node, dispenser_yaw, 0.055]]:
		var node: Node3D = pair[0]
		if node == null:
			continue
		var yaw: float = pair[1]
		var half_depth: float = pair[2]
		var pos := _pt(yaw, inner_radius - 0.03 - half_depth, cabinet_height + 0.002)
		var to_eye := Vector3(-pos.x, 0.0, -pos.z)
		node.global_transform = Transform3D(Basis.looking_at(-to_eye.normalized(), Vector3.UP), pos)


func _place_lights() -> void:
	var r_in := _r_in()
	var front_r := r_in + 0.03
	var top_y := cabinet_height + 0.004
	# A short row of status LEDs on the worktop edge, between the monitors.
	var led_yaws := [-22.0, -24.5, -27.0, 27.0]
	for i in led_yaws.size():
		var s := SphereMesh.new()
		s.radius = 0.006
		s.height = 0.012
		s.radial_segments = 8
		s.rings = 4
		var mi := MeshInstance3D.new()
		mi.name = "StatusLed"
		mi.mesh = s
		if led_materials.size() > 0:
			mi.material_override = led_materials[mini(i / 3, led_materials.size() - 1)]
		mi.position = _pt(led_yaws[i], front_r, top_y)
		_gen.add_child(mi)
	if blink_led:
		blink_led.global_position = _pt(24.0, front_r, top_y)
	if instrument_glow:
		instrument_glow.global_position = _pt(0.0, r_in + 0.05, cabinet_height + 0.3)
	if sun and sun_window < windows.size():
		var w := windows[sun_window]
		var wc := _pt(w.x, inner_radius, w.y)
		var d := (sun_target - wc).normalized()
		sun.global_transform = Transform3D(Basis.looking_at(d, Vector3.UP), Vector3(0, 3, 0))
