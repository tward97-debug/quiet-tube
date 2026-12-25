class_name SmokeBreak
extends Node3D
## First-person smoke break. Lives under the camera. play(): the cigarette
## rises into view, three slow drags (the ember brightens, the cigarette burns
## down), each followed by an exhale of smoke that drifts in the cabin, then the
## butt drops out of view. Purely cosmetic; ~13 s.

const MOUTH := Vector3(0.012, -0.052, -0.092)   ## Filter end at the lips (camera space).
const AWAY := Vector3(0.065, -0.105, -0.15)   ## Held away between drags.
const HIDDEN := Vector3(0.09, -0.3, -0.25)   ## Below the bottom of the view.
const PUFFS := 3

var _cig: Node3D
var _paper: Node3D       ## Scaled along -Z to burn down (pivot at the filter end).
var _ember: MeshInstance3D
var _ember_mat: StandardMaterial3D
var _ember_light: OmniLight3D
var _trail: CPUParticles3D
var _exhale: CPUParticles3D
var _busy := false


func _ready() -> void:
	_cig = Node3D.new()
	_cig.position = HIDDEN
	_cig.rotation_degrees = Vector3(-20, 12, 0)
	_cig.visible = false
	add_child(_cig)
	# Filter: from the lips forward 2.2 cm.
	var filt := MeshKit.add(_cig, MeshKit.capsule(0.0045, 0.024), MeshKit.mat(Color(0.82, 0.52, 0.24), 0.7), Vector3(0, 0, -0.011), "Filter")
	filt.rotation_degrees = Vector3(90, 0, 0)
	_paper = Node3D.new()
	_paper.position = Vector3(0, 0, -0.022)
	_cig.add_child(_paper)
	var paper := MeshKit.add(_paper, MeshKit.capsule(0.0043, 0.064), MeshKit.mat(Color(0.95, 0.94, 0.9), 0.75), Vector3(0, 0, -0.032), "Paper")
	paper.rotation_degrees = Vector3(90, 0, 0)
	_ember_mat = MeshKit.mat(Color(1.0, 0.35, 0.08), 0.6, 0.0, 1.0)
	_ember = MeshKit.add(_cig, MeshKit.sphere(0.0046), _ember_mat, Vector3.ZERO, "Ember")
	_ember_light = OmniLight3D.new()
	_ember_light.light_color = Color(1.0, 0.45, 0.15)
	_ember_light.light_energy = 0.15
	_ember_light.omni_range = 0.25
	_cig.add_child(_ember_light)
	_trail = _make_smoke(10, 3.0, 0.004, 0.012, 0.25)
	_trail.direction = Vector3(0, 1, 0)
	_trail.spread = 8.0
	_trail.initial_velocity_min = 0.02
	_trail.initial_velocity_max = 0.04
	_cig.add_child(_trail)
	_exhale = _make_smoke(46, 2.8, 0.02, 0.045, 0.32)
	_exhale.one_shot = true
	_exhale.explosiveness = 0.35
	_exhale.direction = Vector3(0, 0.15, -1)
	_exhale.spread = 16.0
	_exhale.initial_velocity_min = 0.12
	_exhale.initial_velocity_max = 0.26
	_exhale.position = Vector3(0, -0.045, -0.06)
	add_child(_exhale)
	_set_burn(1.0)


func _make_smoke(amount: int, life: float, s_min: float, s_max: float, alpha: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.amount = amount
	p.lifetime = life
	p.local_coords = false       # smoke stays in the cabin when you look away
	p.gravity = Vector3(0, 0.025, 0)
	p.damping_min = 0.08
	p.damping_max = 0.15
	p.scale_amount_min = s_min * 25.0
	p.scale_amount_max = s_max * 25.0
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.4))
	grow.add_point(Vector2(1, 2.6))
	p.scale_amount_curve = grow
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.8, 0.8, 0.82, alpha))
	ramp.set_color(1, Color(0.8, 0.8, 0.82, 0.0))
	p.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(0.04, 0.04)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var tex := GradientTexture2D.new()
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var soft := Gradient.new()
	soft.set_color(0, Color(1, 1, 1, 1))
	soft.set_color(1, Color(1, 1, 1, 0))
	tex.gradient = soft
	m.albedo_texture = tex
	quad.material = m
	p.mesh = quad
	return p


## burn = 1 (fresh) .. 0.3 (butt). Moves the ember to the burning end.
func _set_burn(burn: float) -> void:
	_paper.scale = Vector3(1, 1, burn)
	var tip := Vector3(0, 0, -0.022 - 0.064 * burn - 0.002)
	_ember.position = tip
	_ember_light.position = tip
	_trail.position = tip


func is_playing() -> bool:
	return _busy


func play() -> void:
	if _busy:
		return
	_busy = true
	_set_burn(1.0)
	_cig.position = HIDDEN
	_cig.visible = true
	_trail.emitting = true
	var t := create_tween()
	t.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_property(_cig, "position", MOUTH, 0.9)
	for k in PUFFS:
		var burn_to := 1.0 - 0.22 * (k + 1)
		# Drag: ember flares, the cigarette burns down a little.
		t.tween_property(_ember_mat, "emission_energy_multiplier", 6.0, 1.1)
		t.parallel().tween_property(_ember_light, "light_energy", 1.0, 1.1)
		t.parallel().tween_method(_set_burn, 1.0 - 0.22 * k, burn_to, 1.1)
		t.parallel().tween_property(_cig, "position", MOUTH + Vector3(0, 0, 0.008), 1.1)
		# Hold it away and breathe out.
		t.tween_property(_cig, "position", AWAY, 0.55)
		t.parallel().tween_property(_ember_mat, "emission_energy_multiplier", 1.2, 0.8)
		t.parallel().tween_property(_ember_light, "light_energy", 0.15, 0.8)
		t.tween_callback(func() -> void: _exhale.restart())
		t.tween_interval(1.6)
		if k < PUFFS - 1:
			t.tween_property(_cig, "position", MOUTH, 0.6)
	t.tween_interval(0.4)
	t.tween_property(_cig, "position", HIDDEN, 0.8).set_ease(Tween.EASE_IN)
	t.tween_callback(func() -> void:
		_cig.visible = false
		_trail.emitting = false
		_busy = false)
