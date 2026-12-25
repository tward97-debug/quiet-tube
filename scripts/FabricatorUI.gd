extends MonitorUI
## FABRICATOR monitor (port side). Crafting is instant, one press per step:
##   IRON:  MELT (5 ore > molten) > CAST (molten > steel block) > MACHINE (steel > 3 bolts)
## Further pages unlock through research. Each recipe can be automated
## (one operation every 20 s per level) once its automation is researched.

var _flash: Dictionary = {}   ## recipe id -> Button, for a brief "done" flash


func layout_key() -> String:
	var k := "p%d" % page
	for rid in GameData.RECIPES:
		k += "|%s%s%s" % [int(GameState.is_recipe_unlocked(rid)), int(GameState.is_auto_unlocked(rid)),
			int(GameState.auto_levels.get(rid, 0) > 0)]
	return k


func _page_unlocked(p: String) -> bool:
	for rid in GameData.RECIPES:
		if GameData.RECIPES[rid].page == p and GameState.is_recipe_unlocked(rid):
			return true
	return false


func build(root: VBoxContainer) -> void:
	header(root, "FABRICATOR")
	var tabs := hbox(root, 8)
	for i in GameData.PAGES.size():
		var p: String = GameData.PAGES[i]
		var open := _page_unlocked(p)
		var b := btn(tabs, p if open else "????", func() -> void: set_page(i), 0, 17)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.toggle_mode = true
		b.set_pressed_no_signal(i == page)
		b.disabled = not open
	if not _page_unlocked(GameData.PAGES[page]):
		page = 0
	sep(root)
	var cur: String = GameData.PAGES[page]
	var items_on_page: Array[String] = []
	for rid in GameData.RECIPES:
		var r: Dictionary = GameData.RECIPES[rid]
		if r.page != cur:
			continue
		_recipe_row(root, rid)
		for item in r["in"]:
			if not items_on_page.has(item):
				items_on_page.append(item)
		for item in r["out"]:
			if not items_on_page.has(item):
				items_on_page.append(item)
	spacer(root)
	sep(root)
	var stock := lbl(root, "", 19, GREEN)
	stock.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	live(func() -> void:
		var parts: PackedStringArray = []
		for item in items_on_page:
			if GameState.inv(item) > 0 or GameState.stats_made.has(item) or item.ends_with("_ore") or item == "silica":
				parts.append("%s %s" % [short(item), GameState.format_int(GameState.inv(item))])
		stock.text = "STOCK   " + "   ".join(parts))


func _recipe_row(root: Control, rid: String) -> void:
	var r: Dictionary = GameData.RECIPES[rid]
	var h := hbox(root, 10)
	if not GameState.is_recipe_unlocked(rid):
		var b := btn(h, "????", func() -> void: pass, 150)
		b.disabled = true
		var why := ""
		if r.research != "" and not GameState.research_done.has(r.research):
			why = "Unknown process. Research: " + String(GameData.RESEARCH[r.research].name)
		else:
			why = "Needs the %s. Look for a deal on COMMS." % String(GameData.MACHINES[r.machine].name)
		var wl := lbl(h, why, 18, FAINT, true)
		wl.clip_text = true
		return
	var go := btn(h, r.verb, func() -> void: _craft(rid), 150)
	var mid := vbox(h, 0)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var out_text := "1 Drone" if r.get("makes_drone", false) else io_text(r["out"])
	var recipe_text := "%s  >  %s" % [io_text(r["in"]), out_text]
	var rl := lbl(mid, recipe_text, 16 if r.has("machine") else 19, GREEN)
	rl.clip_text = true
	var sub := lbl(mid, "", 16, DIM)
	sub.clip_text = true
	# Automation controls.
	var lvl: int = GameState.auto_levels.get(rid, 0)
	var auto_buy: Button = null
	var auto_toggle: Button = null
	if GameState.is_auto_unlocked(rid):
		auto_buy = btn(h, "", func() -> void: GameState.buy_auto(rid), 196, 18)
		if lvl > 0:
			auto_toggle = btn(h, "AUTO", func() -> void: GameState.toggle_auto(rid), 84, 18)
			auto_toggle.toggle_mode = true
	live(func() -> void:
		var n := GameState.max_crafts(rid)
		go.disabled = n <= 0
		var l: int = GameState.auto_levels.get(rid, 0)
		var s := "can make %d" % n if n > 0 else "missing inputs"
		if l > 0:
			var on: bool = GameState.auto_enabled.get(rid, true)
			s += "    auto L%d: %s/min%s" % [l, _num(GameState.auto_rate_per_min(rid)), "" if on else " (paused)"]
		elif r.auto_research != "" and not GameState.research_done.has(r.auto_research):
			s += "    auto: research " + String(GameData.RESEARCH[r.auto_research].name)
		sub.text = s
		if auto_buy:
			var c := GameState.get_auto_cost(rid)
			auto_buy.text = ("AUTOMATE " if l == 0 else "+1 LVL  ") + GameState.format_int(c) + " cr"
			auto_buy.disabled = GameState.credits < c
		if auto_toggle:
			auto_toggle.set_pressed_no_signal(GameState.auto_enabled.get(rid, true)))
	_flash[rid] = go


func _craft(rid: String) -> void:
	if GameState.craft(rid):
		var b: Button = _flash.get(rid)
		if b and is_instance_valid(b):
			b.modulate = Color(1.6, 1.6, 1.6)
			create_tween().tween_property(b, "modulate", Color.WHITE, 0.25)


static func _num(v: float) -> String:
	return str(roundi(v)) if is_equal_approx(v, roundf(v)) else "%.1f" % v
