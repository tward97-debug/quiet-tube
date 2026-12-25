extends MonitorUI
## FLEET monitor (centre): one row per drone.
##   [D1 %]    drone number + condition: tap for its repair / upgrade page
##   [job]     tap to cycle: NEAR BELT > NICKEL REEF > ... > SELL GOODS > SELL BOLTS ...
##   status    docked / out (timer + bar) / back
##   [action]  LAUNCH or COLLECT
##   [AUTO]    after Flight Scheduler research: relaunch the same job by itself
## Below: cargo upgrade and the next drone for sale (gated by a sales milestone).

const ROWS_PER_PAGE := 4

var _msg: String = "Tap a job to pick a destination. Tap D1, D2... for repairs and upgrades."
var _detail: int = -1   ## drone whose page is open, or -1 for the fleet list
var _msg_label: Label


func layout_key() -> String:
	return "%d|%s|%d|%s|%d|%s" % [GameState.drones.size(), GameState.has_scheduler(), page,
		GameState.next_drone_offer().is_empty(), _detail, GameState.is_mod_open("engine")]


func build(root: VBoxContainer) -> void:
	if _detail >= 0 and _detail < GameState.drones.size():
		_build_detail(root, _detail)
		return
	header(root, "DRONE BAY")
	sep(root)
	var n := GameState.drones.size()
	var pages := ceili(n / float(ROWS_PER_PAGE))
	page = clampi(page, 0, maxi(pages - 1, 0))
	var rows := vbox(root, 6)
	rows.custom_minimum_size = Vector2(0, ROWS_PER_PAGE * 52)
	for i in range(page * ROWS_PER_PAGE, mini(n, (page + 1) * ROWS_PER_PAGE)):
		_drone_row(rows, i)
	pager(root, pages)
	sep(root)
	_cargo_row(root)
	_offer_row(root)
	spacer(root)
	_msg_label = lbl(root, _msg, 18, DIM)
	_msg_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _drone_row(parent: Control, i: int) -> void:
	var h := hbox(parent, 10)
	var dbtn := btn(h, "", func() -> void: _open(i), 64)
	dbtn.add_theme_font_size_override("font_size", 14)
	var job := btn(h, "", func() -> void: GameState.cycle_drone_job(i), 176)
	job.clip_text = true
	var st := vbox(h, 2)
	st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var status := lbl(st, "", 19)
	status.clip_text = true
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var progress := bar(st, 0, 10)
	var action := btn(h, "", func() -> void: _act(i), 140)
	var auto: Button = null
	if GameState.has_scheduler():
		auto = btn(h, "AUTO", func() -> void: GameState.set_drone_auto(i, not GameState.drones[i].auto), 84)
		auto.toggle_mode = true
	live(func() -> void:
		if i >= GameState.drones.size():
			return
		var d: Dictionary = GameState.drones[i]
		dbtn.text = "D%d\n%d%%" % [i + 1, roundi(float(d.cond) * 100.0)]
		dbtn.add_theme_color_override("font_color", _cond_colour(float(d.cond)))
		job.text = GameState.job_label(d.job)
		job.add_theme_font_size_override("font_size", 15 if "\n" in job.text else 22 if job.text.length() <= 13 else 17)
		job.disabled = not GameState.can_change_job(i)  # locked while out
		if auto:
			auto.set_pressed_no_signal(d.auto)
		progress.visible = d.active
		if GameState.is_drone_back(i):
			status.text = "BACK  " + _load_text(d.load)
			status.add_theme_color_override("font_color", AMBER)
			action.text = "COLLECT"
			action.disabled = false
		elif d.active:
			status.text = "OUT  %s" % GameState.format_duration(GameState.drone_remaining_s(i))
			status.add_theme_color_override("font_color", GREEN)
			progress.value = GameState.drone_progress(i)
			action.text = "BOOST -%ds" % int(GameData.BOOST_S)
			action.disabled = false
		else:
			status.add_theme_color_override("font_color", DIM)
			action.text = "LAUNCH"
			if String(d.job).begins_with("gather"):
				var gl := GameState.plan_gather_load(String(d.job).split(":")[1], d)
				status.text = "%s  %s" % [_load_text(gl), GameState.format_duration(GameState.trip_time_s(i))]
				action.disabled = false
			elif String(d.job).begins_with("deliver"):
				var dl := GameState.plan_deliver_load(String(d.job).split(":")[1])
				status.text = "DOCKED  nothing to deliver" if dl.is_empty() else "DOCKED  %s for the contract" % _load_text(dl)
				action.disabled = dl.is_empty()
			else:
				var load := GameState.plan_sell_load(d.job)
				if load.is_empty():
					status.text = "DOCKED  nothing to sell"
					action.disabled = true
				else:
					status.text = "DOCKED  %s  ~%s cr" % [_load_text(load), GameState.format_int(roundi(GameState.estimate_sale(load)))]
					action.disabled = false)


func _act(i: int) -> void:
	if GameState.drones[i].active and not GameState.is_drone_back(i):
		GameState.boost_drone(i)
		return
	if GameState.is_drone_back(i):
		var r := GameState.collect_drone(i)
		if r.has("credits"):
			_msg = "D%d sold %s for %s cr." % [i + 1, _load_text(r.sold), GameState.format_int(roundi(r.credits))]
		elif r.has("delivered"):
			_msg = "D%d delivered %s." % [i + 1, _load_text(r.delivered)]
			if r.get("completed", false):
				var c: Dictionary = r.contract
				_msg += "  Contract done: " + (("%s installed!" % GameData.MACHINES[c.machine].name) if String(c.machine) != "" else "+%s cr." % GameState.format_int(int(c.credits)))
		elif r.has("returned"):
			_msg = "D%d came back: the contract had closed." % [i + 1]
		elif r.has("gathered"):
			_msg = "D%d unloaded %s." % [i + 1, _load_text(r.gathered)]
		if r.has("trophy"):
			_msg += "  RARE FIND: %s! It's on the shelf." % GameData.COLLECTABLES[r.trophy].name
		if r.get("duck", false):
			_msg += "  ...and a small rubber duck? It's on the shelf now."
	elif GameState.launch_drone(i):
		_msg = "D%d launched: %s. Back in %s." % [i + 1, GameState.job_label(GameState.drones[i].job).replace("\n", " "),
			GameState.format_duration(GameState.drones[i].duration)]
	if _msg_label:
		_msg_label.text = _msg


func _open(i: int) -> void:
	_detail = i
	_dirty = true


static func _cond_colour(c: float) -> Color:
	return GREEN if c >= 0.6 else AMBER if c >= 0.3 else RED


# --- One drone's page: condition, repair, upgrades --------------------------------
func _build_detail(root: VBoxContainer, i: int) -> void:
	var top := hbox(root, 12)
	lbl(top, "DRONE D%d" % (i + 1), 30, GREEN, true)
	btn(top, "< FLEET", func() -> void:
		_detail = -1
		_dirty = true, 150)
	sep(root)
	# Condition + repair.
	var ch := hbox(root, 12)
	var cl := lbl(ch, "", 20, GREEN)
	cl.custom_minimum_size = Vector2(190, 0)
	var cb := bar(ch, 0, 16)
	cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var rep := btn(ch, "", func() -> void: GameState.repair_drone(i), 270)
	rep.add_theme_font_size_override("font_size", 17)
	var stats := lbl(root, "", 17, DIM)
	sep(root)
	# Upgrades.
	for mod in GameData.DRONE_MODS:
		_mod_row(root, i, mod)
	spacer(root)
	var note := lbl(root, "Worn drones fly slower and carry less (30% worse at 0%). Repairs use bolts and count from the next trip.", 16, FAINT)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	live(func() -> void:
		if i >= GameState.drones.size():
			return
		var d: Dictionary = GameState.drones[i]
		var c := float(d.cond)
		cl.text = "CONDITION  %d%%" % roundi(c * 100.0)
		cl.add_theme_color_override("font_color", _cond_colour(c))
		cb.value = c
		var cost := GameState.repair_cost(i)
		if cost.is_empty():
			rep.text = "NO REPAIR NEEDED"
			rep.disabled = true
		else:
			rep.text = "REPAIR  %d bolts" % cost.bolt
			rep.disabled = GameState.inv("bolt") < 2
		stats.text = "%s:  trip %s   cargo %d units   wear %.1f%% per trip" % [
			GameState.job_label(d.job).replace("\n", " "), GameState.format_duration(GameState.trip_time_s(i)),
			roundi(GameState.cargo_capacity(d)), GameState.trip_wear(d, d.job) * 100.0])


func _mod_row(root: Control, i: int, mod: String) -> void:
	var m: Dictionary = GameData.DRONE_MODS[mod]
	var h := hbox(root, 12)
	var info := vbox(h, 0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := lbl(info, "", 21, GREEN)
	var sub := lbl(info, "", 16, DIM)
	var buy := btn(h, "", func() -> void: GameState.buy_mod(i, mod), 300)
	buy.add_theme_font_size_override("font_size", 17)
	buy.custom_minimum_size.y = 52
	live(func() -> void:
		if i >= GameState.drones.size():
			return
		var lvl := int(GameState.drones[i][mod])
		title.text = "%s  %s" % [String(m.name).to_upper(), "■".repeat(lvl) + "□".repeat(int(m.max) - lvl)]
		if not GameState.is_mod_open(mod):
			sub.text = "Research %s first" % GameData.RESEARCH[m.research].name
			buy.text = "LOCKED"
			buy.disabled = true
			return
		sub.text = "%s per level" % m.per_level
		var c := GameState.mod_cost(i, mod)
		if c.is_empty():
			buy.text = "MAXED"
			buy.disabled = true
			return
		var parts: PackedStringArray = ["%s cr" % GameState.format_int(c.credits)]
		for item in c.items:
			parts.append("%d %s" % [c.items[item], short(item)])
		buy.text = "  ".join(parts)
		buy.disabled = not GameState.can_buy_mod(i, mod))


func _cargo_row(root: Control) -> void:
	var h := hbox(root, 12)
	var info := lbl(h, "", 20, GREEN, true)
	var up := btn(h, "", func() -> void: GameState.upgrade_cargo(), 230)
	live(func() -> void:
		info.text = "CARGO HOLD  %d units / trip   (L%d)" % [roundi(GameState.cargo_capacity()), GameState.cargo_level]
		var c := GameState.cargo_upgrade_cost()
		up.text = "+5 UNITS  %s cr" % GameState.format_int(c)
		up.disabled = GameState.credits < c)


func _offer_row(root: Control) -> void:
	var h := hbox(root, 12)
	var info := lbl(h, "", 20, GREEN, true)
	if GameState.next_drone_offer().is_empty():
		info.text = "NO MORE DRONES FOR SALE" if GameState.drones.size() < GameData.MAX_DRONES else "DRONE BAY FULL"
		info.add_theme_color_override("font_color", DIM)
		return
	var buy := btn(h, "", _buy_drone, 230)
	live(func() -> void:
		var o := GameState.next_drone_offer()
		if o.is_empty():
			return
		var item := _plural(String(GameData.ITEMS[o.item].name).to_lower())
		if o.milestone_met:
			info.text = "DRONE #%d  available" % (GameState.drones.size() + 1)
			info.add_theme_color_override("font_color", GREEN)
		else:
			info.text = "DRONE #%d  sell %d %s first  (%d/%d)" % [GameState.drones.size() + 1,
				o.need, item, mini(o.sold, o.need), o.need]
			info.add_theme_color_override("font_color", DIM)
		buy.text = "BUY  %s cr" % GameState.format_int(o.cost)
		buy.disabled = not o.milestone_met or GameState.credits < o.cost)


func _buy_drone() -> void:
	if GameState.buy_drone():
		_msg = "New drone delivered. Give it a job."
		if _msg_label:
			_msg_label.text = _msg


static func _plural(s: String) -> String:
	return s.left(-1) + "ies" if s.ends_with("y") else s + "s"


static func _load_text(load: Dictionary) -> String:
	if load.is_empty():
		return "empty"
	var parts: PackedStringArray = []
	var k := 0
	for item in load:
		if k == 2:
			parts.append("+%d more" % (load.size() - 2))
			break
		parts.append("%d %s" % [load[item], short(item)])
		k += 1
	return ", ".join(parts)
