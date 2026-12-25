class_name ShipBuilder
extends Node3D
## The rest of the ship, aft of the cockpit doorway (+Z):
##   corridor     a rounded-rectangle tube, z 0.8 .. 3.4
##   life support an upright tube room (r 1.4) centred at z = ROOM_Z, with the
##                oxygen generator against its far wall
## Also owns the walkable areas for tap-to-move (walk_target / walk_path).

const CORRIDOR_W := 1.0
const CORRIDOR_H := 2.0
const CORRIDOR_Z0 := 0.8      ## Air starts just behind the cockpit wall.
const CORRIDOR_Z1 := 3.4
const ROOM_Z := 4.85
const ROOM_R := 1.4
const ROOM_H := 2.4
const DOOR_W := 0.6
const DOOR_H := 1.85
const EYE_H := 1.58           ## Standing eye height.

## Walkable areas (XZ): the aisle from behind the chair down the corridor, and
## the room (a disc cut off in front of the generator).
const AISLE_X := 0.28
const AISLE_Z0 := 0.42
const AISLE_Z1 := 3.55
const ROOM_WALK_R := 0.95
const ROOM_WALK_ZMAX := 5.25
## Where you stand to use the generator / where you stand up from the chair.
const GENERATOR_SPOT := Vector3(0.0, 0.0, 5.2)
const CHAIR_SPOT := Vector3(0.0, 0.0, 0.48)

@export var hull_material: Material
@export var rib_material: Material
@export var frame_material: Material
@export var deck_material: Material
@export var glass_material: Material
@export var generator: Node3D

var _gen: Node3D
var _doorway: StaticBody3D
var _sign: Label3D
var _sign_t := 0.0


func _ready() -> void:
	_gen = Node3D.new()
	_gen.name = "Generated"
	add_child(_gen)
	_build_hull()
	_build_corridor_fittings()
	_build_room_fittings()
	if generator:
		generator.position = Vector3(0.0, 0.0, ROOM_Z + ROOM_R - 0.42)
	_build_doorway_trigger()
	_build_sign()


## Seated, a tap on the doorway stands you up and walks you aft.
func _build_doorway_trigger() -> void:
	_doorway = StaticBody3D.new()
	_doorway.name = "DoorwayTrigger"
	_doorway.add_to_group("doorway")
	_doorway.collision_layer = 2
	_doorway.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.56, 1.8, 0.1)
	cs.shape = box
	_doorway.add_child(cs)
	_doorway.position = Vector3(0, 0.9, 0.85)
	add_child(_doorway)


func set_doorway_active(on: bool) -> void:
	if _doorway:
		_doorway.collision_layer = 2 if on else 0


## Status sign above the cockpit doorway (seen when you swivel round).
func _build_sign() -> void:
	_sign = Label3D.new()
	_sign.font_size = 36
	_sign.pixel_size = 0.0012
	_sign.outline_size = 0
	_sign.position = Vector3(0, 1.822, 0.662)   # on the face of the door lintel
	_sign.rotation_degrees = Vector3(0, 180, 0)
	add_child(_sign)


func _process(delta: float) -> void:
	if _sign == null or Engine.is_editor_hint():
		return
	_sign_t += delta
	var e := GameState.o2_efficiency()
	_sign.text = "LIFE SUPPORT  %d%%" % roundi(e * 100.0)
	var col := Color(0.35, 1.0, 0.6) if e >= 0.75 else Color(1.0, 0.72, 0.2) if e >= 0.6 else Color(1.0, 0.3, 0.25)
	if e < 0.6 and fmod(_sign_t, 1.2) > 0.8:
		col = col.darkened(0.6)
	_sign.modulate = col


# ==========================================================================
# Walking
# ==========================================================================
## Nearest walkable floor point to p (y = 0).
func walk_target(p: Vector3) -> Vector3:
	var a := _clamp_aisle(p)
	var r := _clamp_room(p)
	var q := a if Vector2(p.x - a.x, p.z - a.z).length() <= Vector2(p.x - r.x, p.z - r.z).length() else r
	return Vector3(q.x, 0.0, q.z)


## Floor waypoints from a to b (both walkable), ending at b.
func walk_path(a: Vector3, b: Vector3) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var a_room := _in_room(a)
	var b_room := _in_room(b)
	if a_room != b_room:
		# Through the room doorway, lined up so we don't clip the jambs.
		var outside := Vector3(0.0, 0.0, CORRIDOR_Z1 - 0.15)
		var inside := Vector3(0.0, 0.0, ROOM_Z - ROOM_R + 0.45)
		if a_room:
			pts.append(inside)
			pts.append(outside)
		else:
			pts.append(outside)
			pts.append(inside)
	pts.append(b)
	return pts


func _in_room(p: Vector3) -> bool:
	return p.z > AISLE_Z1 - 0.05 and Vector2(p.x, p.z - ROOM_Z).length() <= ROOM_WALK_R + 0.05


func _clamp_aisle(p: Vector3) -> Vector3:
	return Vector3(clampf(p.x, -AISLE_X, AISLE_X), 0.0, clampf(p.z, AISLE_Z0, AISLE_Z1))


func _clamp_room(p: Vector3) -> Vector3:
	var v := Vector2(p.x, p.z - ROOM_Z)
	if v.length() > ROOM_WALK_R:
		v = v.normalized() * ROOM_WALK_R
	var q := Vector3(v.x, 0.0, v.y + ROOM_Z)
	if q.z > ROOM_WALK_ZMAX:
		q.z = ROOM_WALK_ZMAX
	return q


# ==========================================================================
# Hull (CSG: solids first, then the air carved out of them)
# ==========================================================================
func _build_hull() -> void:
	var hull := CSGCombiner3D.new()
	hull.name = "ShipHull"
	add_child(hull)
	# Corridor shell.
	var shell := CSGPolygon3D.new()
	shell.polygon = _stadium(CORRIDOR_W + 0.1, CORRIDOR_H + 0.1, 0.4, -0.05)
	shell.depth = 3.5 - 0.72
	shell.position.z = 3.5
	shell.material = hull_material
	hull.add_child(shell)
	# Room shell.
	var room := CSGCylinder3D.new()
	room.radius = ROOM_R + 0.05
	room.height = ROOM_H + 0.1
	room.sides = 48
	room.position = Vector3(0.0, ROOM_H * 0.5, ROOM_Z)
	room.material = hull_material
	hull.add_child(room)
	# Air.
	var air := CSGPolygon3D.new()
	air.operation = CSGShape3D.OPERATION_SUBTRACTION
	air.polygon = _stadium(CORRIDOR_W, CORRIDOR_H, 0.35, 0.0)
	air.depth = CORRIDOR_Z1 - CORRIDOR_Z0
	air.position.z = CORRIDOR_Z1
	air.material = hull_material
	hull.add_child(air)
	var room_air := CSGCylinder3D.new()
	room_air.operation = CSGShape3D.OPERATION_SUBTRACTION
	room_air.radius = ROOM_R
	room_air.height = ROOM_H
	room_air.sides = 48
	room_air.position = Vector3(0.0, ROOM_H * 0.5, ROOM_Z)
	room_air.material = hull_material
	hull.add_child(room_air)
	# Doorways: cockpit end (matches the cockpit's own cut) and the room.
	for z in [CORRIDOR_Z0, ROOM_Z - ROOM_R]:
		var d := CSGBox3D.new()
		d.operation = CSGShape3D.OPERATION_SUBTRACTION
		var w := 0.562 if z == CORRIDOR_Z0 else DOOR_W   # cockpit door: 2 * 0.75 * sin(22 deg)
		var h := 1.8 if z == CORRIDOR_Z0 else DOOR_H
		d.size = Vector3(w, h, 0.4)
		d.position = Vector3(0.0, h * 0.5, z)
		d.material = frame_material
		hull.add_child(d)
	# Dark backing just outside the walls, so any hairline crack in the CSG
	# shows hull, not stars.
	var back_mat := StandardMaterial3D.new()
	back_mat.albedo_color = Color(0.05, 0.06, 0.08)
	back_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var cbox := BoxMesh.new()
	cbox.size = Vector3(CORRIDOR_W + 0.3, CORRIDOR_H + 0.3, CORRIDOR_Z1 - CORRIDOR_Z0 - 0.1)
	var cb := MeshKit.add(self, cbox, back_mat, Vector3(0, CORRIDOR_H * 0.5, (CORRIDOR_Z0 + CORRIDOR_Z1) * 0.5 + 0.05), "CorridorBacking")
	# (It casts shadows too: that stops sunlight leaking through the cracks.)
	# Room window (port side of the room).
	var win := CSGCylinder3D.new()
	win.operation = CSGShape3D.OPERATION_SUBTRACTION
	win.radius = 0.3
	win.height = 0.4
	win.sides = 32
	win.transform = Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3(-ROOM_R, 1.35, ROOM_Z))
	win.material = frame_material
	hull.add_child(win)


## Rounded-rectangle cross-section, flat floor at y = y0.
func _stadium(w: float, h: float, r: float, y0: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var hw := w * 0.5
	var fr := 0.06   # small floor fillet
	var corners := [
		[Vector2(hw - fr, y0 + fr), fr, -90.0],
		[Vector2(hw - r, y0 + h - r), r, 0.0],
		[Vector2(-hw + r, y0 + h - r), r, 90.0],
		[Vector2(-hw + fr, y0 + fr), fr, 180.0],
	]
	for c in corners:
		for k in 7:
			var a := deg_to_rad(float(c[2]) + 90.0 * k / 6.0)
			pts.append(c[0] + Vector2(cos(a), sin(a)) * float(c[1]))
	return pts


# ==========================================================================
# Fittings
# ==========================================================================
func _build_corridor_fittings() -> void:
	var len := CORRIDOR_Z1 - CORRIDOR_Z0
	var mid := (CORRIDOR_Z0 + CORRIDOR_Z1) * 0.5
	# Deck grating.
	var deck := BoxMesh.new()
	deck.size = Vector3(CORRIDOR_W - 0.06, 0.012, len + 0.1)
	MeshKit.add(_gen, deck, deck_material, Vector3(0, 0.006, mid), "CorridorDeck")
	# Ribs: rounded portal frames every 0.65 m.
	var z := CORRIDOR_Z0 + 0.45
	while z < CORRIDOR_Z1 - 0.2:
		_portal_rib(z)
		z += 0.65
	# Handrails along both walls.
	for sx in [-1.0, 1.0]:
		var rail := MeshKit.add(_gen, MeshKit.capsule(0.018, len - 0.3), frame_material,
			Vector3(sx * (CORRIDOR_W * 0.5 - 0.06), 1.0, mid), "Handrail")
		rail.rotation_degrees = Vector3(90, 0, 0)
		# Ceiling light strips.
		var strip := MeshKit.add(_gen, MeshKit.capsule(0.012, len - 0.4), MeshKit.mat(Color(0.75, 0.95, 1.0), 0.4, 0.0, 2.2),
			Vector3(sx * 0.2, CORRIDOR_H - 0.03, mid), "LightStrip")
		strip.rotation_degrees = Vector3(90, 0, 0)
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for lz in [CORRIDOR_Z0 + 0.7, CORRIDOR_Z1 - 0.6]:
		var l := OmniLight3D.new()
		l.light_color = Color(0.75, 0.9, 1.0)
		l.light_energy = 0.55
		l.omni_range = 1.8
		l.position = Vector3(0, CORRIDOR_H - 0.25, lz)
		_gen.add_child(l)
	# Room doorway frame.
	_door_frame(ROOM_Z - ROOM_R + 0.02, DOOR_W, DOOR_H)


## One smooth rounded frame hugging the corridor profile (posts, corners, beam).
func _portal_rib(z: float) -> void:
	var inset := 0.025
	var hw := CORRIDOR_W * 0.5 - inset
	var r := 0.35 - inset
	var cy := CORRIDOR_H - 0.35
	var pts := PackedVector3Array()
	pts.append(Vector3(-hw, 0.0, z))
	for k in 17:
		var a := deg_to_rad(180.0 - 90.0 * k / 16.0)
		pts.append(Vector3(-(CORRIDOR_W * 0.5 - 0.35) + cos(a) * r, cy + sin(a) * r, z))
	for k in 17:
		var a := deg_to_rad(90.0 - 90.0 * k / 16.0)
		pts.append(Vector3((CORRIDOR_W * 0.5 - 0.35) + cos(a) * r, cy + sin(a) * r, z))
	pts.append(Vector3(hw, 0.0, z))
	var mi := MeshInstance3D.new()
	mi.name = "Rib"
	mi.mesh = _tube(pts, 0.02, 10)
	mi.material_override = rib_material
	_gen.add_child(mi)


## Tube mesh along a polyline (normals smooth around the tube).
func _tube(pts: PackedVector3Array, radius: float, sides: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for i in pts.size():
		var fwd := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var side := fwd.cross(Vector3.BACK).normalized()
		if side.length_squared() < 0.001:
			side = Vector3.RIGHT
		var up := side.cross(fwd).normalized()
		var ring: Array = []
		for k in sides:
			var a := TAU * k / sides
			var n := side * cos(a) + up * sin(a)
			ring.append([pts[i] + n * radius, n])
		rings.append(ring)
	for i in rings.size() - 1:
		for k in sides:
			var a: Array = rings[i][k]
			var b: Array = rings[i][(k + 1) % sides]
			var c: Array = rings[i + 1][(k + 1) % sides]
			var d: Array = rings[i + 1][k]
			for v in [a, c, b, a, d, c]:
				st.set_normal(v[1])
				st.add_vertex(v[0])
	return st.commit()


func _door_frame(z: float, w: float, h: float) -> void:
	var t := 0.06
	for sx in [-1.0, 1.0]:
		MeshKit.add(_gen, MeshKit.rounded_box(Vector3(t, h + t, 0.14), 0.025), frame_material,
			Vector3(sx * (w * 0.5 + t * 0.35), (h + t) * 0.5, z), "DoorJamb")
	MeshKit.add(_gen, MeshKit.rounded_box(Vector3(w + t * 1.7, t, 0.14), 0.025), frame_material,
		Vector3(0, h + t * 0.35, z), "DoorLintel")


func _build_room_fittings() -> void:
	var c := Vector3(0, 0, ROOM_Z)
	# Deck.
	var deck := CylinderMesh.new()
	deck.top_radius = ROOM_R - 0.02
	deck.bottom_radius = ROOM_R - 0.02
	deck.height = 0.012
	deck.radial_segments = 48
	MeshKit.add(_gen, deck, deck_material, c + Vector3(0, 0.006, 0), "RoomDeck")
	# Ring ribs (above the doorway so they don't cross it) and a ceiling ring.
	for y in [2.0, 2.3]:
		var ring := TorusMesh.new()
		ring.inner_radius = ROOM_R - 0.045
		ring.outer_radius = ROOM_R - 0.005
		ring.rings = 64
		ring.ring_segments = 8
		MeshKit.add(_gen, ring, rib_material, c + Vector3(0, y, 0), "RoomRib")
	# Vertical stringers, skipping the doorway, window and generator.
	for yaw in [40.0, 140.0, -40.0, -140.0]:
		var a := deg_to_rad(yaw)
		var dir := Vector3(sin(a), 0, -cos(a))
		var s := MeshKit.add(_gen, MeshKit.capsule(0.02, 2.0), rib_material, c + dir * (ROOM_R - 0.03) + Vector3(0, 1.08, 0), "RoomStringer")
		s.scale = Vector3(1, 1, 0.8)
	# Window frame + glass on the port wall.
	var wb := Basis(Vector3.BACK, PI * 0.5)
	var frame := TorusMesh.new()
	frame.inner_radius = 0.275
	frame.outer_radius = 0.36
	frame.rings = 40
	frame.ring_segments = 10
	var fm := MeshKit.add(_gen, frame, frame_material, Vector3(-ROOM_R + 0.015, 1.35, ROOM_Z), "RoomWindowFrame")
	fm.basis = wb
	var glass := CylinderMesh.new()
	glass.top_radius = 0.31; glass.bottom_radius = 0.31; glass.height = 0.006
	var gm := MeshKit.add(_gen, glass, glass_material, Vector3(-ROOM_R - 0.02, 1.35, ROOM_Z), "RoomWindowGlass")
	gm.basis = wb
	gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Ceiling light ring + lamp.
	var lamp := TorusMesh.new()
	lamp.inner_radius = 0.34
	lamp.outer_radius = 0.38
	lamp.rings = 48
	lamp.ring_segments = 8
	var lm := MeshKit.add(_gen, lamp, MeshKit.mat(Color(0.8, 0.95, 1.0), 0.4, 0.0, 2.5), c + Vector3(0, ROOM_H - 0.02, 0), "CeilingLamp")
	lm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var l := OmniLight3D.new()
	l.light_color = Color(0.8, 0.92, 1.0)
	l.light_energy = 0.9
	l.omni_range = 3.2
	l.position = c + Vector3(0, ROOM_H - 0.3, 0)
	_gen.add_child(l)
	# Pipes from the generator up and round the ceiling.
	var pipe_mat := MeshKit.mat(Color(0.55, 0.6, 0.62), 0.35, 0.8)
	for sx in [-0.38, 0.38]:
		var p := MeshKit.add(_gen, MeshKit.capsule(0.03, 0.75), pipe_mat, Vector3(sx, 1.95, ROOM_Z + ROOM_R - 0.25), "Pipe")
		p.position.y = 1.95
