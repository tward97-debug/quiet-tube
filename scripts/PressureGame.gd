class_name PressureGame
extends Control
## Oxygen generator service: balance the pressure.
## Three chambers drift on their own. PUMP pushes a chamber up (and borrows a
## little from its neighbours), VENT lets it down (and spills a little into
## them). Get all three needles into the green band and hold them there until
## the SEAL meter fills. Close any time with LATER; nothing is lost.

signal finished(success: bool)

const BAND_LO := 45.0
const BAND_HI := 60.0
const TAP := 7.0
const SPILL := 2.5
const DRIFT := 2.6          ## max drift, %/s
const HOLD_S := 3.0

const GREEN := Color(0.35, 1.0, 0.6)
const DIM := Color(0.35, 0.65, 0.5)
const AMBER := Color(1.0, 0.75, 0.25)
const RED := Color(1.0, 0.35, 0.3)

var _p: Array[float] = [0.0, 0.0, 0.0]
var _v: Array[float] = [0.0, 0.0, 0.0]
var _retarget := 0.0
var _seal := 0.0
var _done := false
var _gauges: Array[Control] = []
var _labels: Array[Label] = []
var _seal_bar: ProgressBar
var _status: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var theme_res := load("res://ui/monitor_theme.tres")
	if theme_res:
		theme = theme_res
	var bg := ColorRect.new()
	bg.color = Color(0.0, 0.03, 0.03, 0.88)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 36)
	add_child(m)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	m.add_child(root)
	var top := HBoxContainer.new()
	root.add_child(top)
	var title := _lbl(top, "OXYGEN GENERATOR  //  BALANCE THE PRESSURE", 30, GREEN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var later := Button.new()
	later.text = "LATER"
	later.custom_minimum_size = Vector2(170, 64)
	later.add_theme_font_size_override("font_size", 24)
	later.pressed.connect(func() -> void: _close(false))
	top.add_child(later)
	_status = _lbl(root, "Bring all three needles into the green band and hold them steady.", 22, DIM)
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 40)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(row)
	for k in 3:
		_chamber(row, k)
	var sh := HBoxContainer.new()
	sh.add_theme_constant_override("separation", 16)
	root.add_child(sh)
	_lbl(sh, "SEAL", 26, GREEN)
	_seal_bar = ProgressBar.new()
	_seal_bar.show_percentage = false
	_seal_bar.max_value = 1.0
	_seal_bar.custom_minimum_size = Vector2(0, 28)
	_seal_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seal_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sh.add_child(_seal_bar)
	start()


func start() -> void:
	_done = false
	_seal = 0.0
	for k in 3:
		# Start every chamber clearly out of the band, some high, some low.
		_p[k] = randf_range(12.0, 32.0) if randf() < 0.5 else randf_range(72.0, 92.0)
		_v[k] = randf_range(-DRIFT, DRIFT)


func _chamber(parent: Control, k: int) -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(col)
	var cap := _lbl(col, "CHAMBER %s" % ["A", "B", "C"][k], 22, DIM)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var pump := _big_btn(col, "PUMP  +", func() -> void: _push(k, TAP))
	var g := Control.new()
	g.custom_minimum_size = Vector2(150, 240)
	g.size_flags_vertical = Control.SIZE_EXPAND_FILL
	g.draw.connect(_draw_gauge.bind(g, k))
	col.add_child(g)
	_gauges.append(g)
	var val := _lbl(col, "", 24, GREEN)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_labels.append(val)
	_big_btn(col, "VENT  -", func() -> void: _push(k, -TAP))
	pump.size_flags_horizontal = Control.SIZE_FILL


func _big_btn(parent: Control, text: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(200, 72)
	b.add_theme_font_size_override("font_size", 26)
	b.pressed.connect(f)
	parent.add_child(b)
	return b


func _lbl(parent: Control, text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func _push(k: int, amount: float) -> void:
	if _done:
		return
	_p[k] += amount
	# Pumping one chamber draws from its neighbours; venting spills into them.
	for j in 3:
		if j != k:
			_p[j] -= signf(amount) * SPILL
	for j in 3:
		_p[j] = clampf(_p[j], 0.0, 100.0)


func _process(delta: float) -> void:
	if _done:
		return
	_retarget -= delta
	if _retarget <= 0.0:
		_retarget = randf_range(0.8, 1.6)
		for k in 3:
			_v[k] = clampf(_v[k] + randf_range(-1.8, 1.8), -DRIFT, DRIFT)
	var all_in := true
	for k in 3:
		_p[k] = clampf(_p[k] + _v[k] * delta, 0.0, 100.0)
		if _p[k] <= 0.0 or _p[k] >= 100.0:
			_v[k] = -_v[k]
		var inside := _p[k] >= BAND_LO and _p[k] <= BAND_HI
		all_in = all_in and inside
		_labels[k].text = "%d%%" % roundi(_p[k])
		_labels[k].add_theme_color_override("font_color", GREEN if inside else AMBER)
		_gauges[k].queue_redraw()
	_seal = clampf(_seal + (delta if all_in else -delta * 1.5) / HOLD_S, 0.0, 1.0)
	_seal_bar.value = _seal
	if all_in:
		_status.text = "Holding... keep them steady."
		_status.add_theme_color_override("font_color", GREEN)
	else:
		_status.text = "Bring all three needles into the green band and hold them steady."
		_status.add_theme_color_override("font_color", DIM)
	if _seal >= 1.0:
		_done = true
		_status.text = "SEALED. Oxygen output back to 100%."
		GameState.service_o2()
		var t := create_tween()
		t.tween_interval(1.4)
		t.tween_callback(func() -> void: _close(true))


func _draw_gauge(g: Control, k: int) -> void:
	var s := g.size
	var w := minf(s.x, 110.0)
	var x0 := (s.x - w) * 0.5
	var frame := Rect2(x0, 0, w, s.y)
	g.draw_rect(frame, Color(0.02, 0.08, 0.06), true)
	# Green band.
	var y_hi := s.y * (1.0 - BAND_HI / 100.0)
	var y_lo := s.y * (1.0 - BAND_LO / 100.0)
	g.draw_rect(Rect2(x0, y_hi, w, y_lo - y_hi), Color(0.2, 0.8, 0.45, 0.35), true)
	# Fill + needle.
	var y := s.y * (1.0 - _p[k] / 100.0)
	var inside := _p[k] >= BAND_LO and _p[k] <= BAND_HI
	g.draw_rect(Rect2(x0 + 10, y, w - 20, s.y - y), Color(0.2, 0.55, 0.45, 0.5) if inside else Color(0.5, 0.4, 0.15, 0.5), true)
	g.draw_rect(Rect2(x0 - 8, y - 3, w + 16, 6), GREEN if inside else AMBER, true)
	g.draw_rect(frame, DIM, false, 2.0)


func _close(success: bool) -> void:
	finished.emit(success)
	queue_free()
