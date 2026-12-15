class_name MonitorUI
extends Control
## Base for the cabin monitor screens (800x500 SubViewports).
##
## Screens build their controls in code. A screen rebuilds only when its
## *layout* changes (layout_key() returns something new: a page flip, a recipe
## unlocked, a drone bought); otherwise it just re-runs the small "live"
## callbacks registered with live(), which update text, bars and disabled
## states in place. That way a button is never freed under the player's finger
## when an automated furnace ticks in the background.

const GREEN := Color(0.55, 1.0, 0.75)
const DIM := Color(0.3, 0.6, 0.46)
const FAINT := Color(0.18, 0.36, 0.28)
const AMBER := Color(1.0, 0.75, 0.3)
const RED := Color(1.0, 0.42, 0.35)

const REFRESH_S := 0.25

var page: int = 0

var _body: VBoxContainer
var _live: Array[Callable] = []
var _key: String = "<unbuilt>"
var _refresh_timer: float = 0.0
var _dirty: bool = true


func _ready() -> void:
	theme = preload("res://ui/monitor_theme.tres")
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	_body = VBoxContainer.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_theme_constant_override("separation", 6)
	margin.add_child(_body)
	GameState.state_changed.connect(func() -> void: _dirty = true)
	_refresh()


func _process(delta: float) -> void:
	_refresh_timer += delta
	if _dirty or _refresh_timer >= REFRESH_S:
		_refresh()


func _refresh() -> void:
	_refresh_timer = 0.0
	_dirty = false
	var k := layout_key()
	if k != _key:
		_key = k
		_rebuild()
	for f in _live:
		f.call()


func _rebuild() -> void:
	_live.clear()
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	build(_body)


## Flip pages from a button (forces a rebuild).
func set_page(p: int) -> void:
	page = p
	_dirty = true


# --------------------------------------------------------------------------
# Overridden by each screen
# --------------------------------------------------------------------------
func layout_key() -> String:
	return ""


func build(_root: VBoxContainer) -> void:
	pass


# --------------------------------------------------------------------------
# Little widget helpers
# --------------------------------------------------------------------------
func live(f: Callable) -> void:
	_live.append(f)


func lbl(parent: Control, text: String, size: int = 22, color: Color = GREEN, expand: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if expand:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(l)
	return l


func btn(parent: Control, text: String, on_press: Callable, min_w: int = 0, size: int = 22) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", size)
	b.custom_minimum_size = Vector2(min_w, 46)
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func hbox(parent: Control, sep: int = 10) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", sep)
	parent.add_child(h)
	return h


func vbox(parent: Control, sep: int = 4) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", sep)
	parent.add_child(v)
	return v


func bar(parent: Control, w: int = 0, h: int = 18) -> ProgressBar:
	var p := ProgressBar.new()
	p.show_percentage = false
	p.max_value = 1.0
	p.step = 0.0
	p.custom_minimum_size = Vector2(w, h)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if w == 0:
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(p)
	return p


func sep(parent: Control) -> void:
	var s := HSeparator.new()
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(s)


func spacer(parent: Control) -> void:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(c)


## Standard header: title on the left, credits on the right.
func header(root: Control, title: String) -> HBoxContainer:
	var h := hbox(root, 16)
	lbl(h, title, 28, GREEN, true)
	var cr := lbl(h, "", 26, AMBER)
	live(func() -> void: cr.text = "CR " + GameState.format_int(floori(GameState.credits)))
	return h


## Pager: "<  2/3  >" (only shown when there is more than one page).
func pager(parent: Control, pages: int) -> void:
	if pages <= 1:
		return
	page = clampi(page, 0, pages - 1)
	var h := hbox(parent, 8)
	var prev := btn(h, "<", func() -> void: set_page(page - 1), 52)
	prev.disabled = page == 0
	lbl(h, "%d/%d" % [page + 1, pages], 20, DIM)
	var nxt := btn(h, ">", func() -> void: set_page(page + 1), 52)
	nxt.disabled = page >= pages - 1


static func short(item: String) -> String:
	return String(GameData.ITEMS[item].short)


static func io_text(items: Dictionary) -> String:
	var parts: PackedStringArray = []
	for item in items:
		parts.append("%d %s" % [items[item], short(item)])
	return " + ".join(parts)
