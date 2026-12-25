extends SceneTree
## Balance simulator: plays the real GameState code with a scripted player
## for N days and prints when each milestone happens.
##   godot --headless --path . -s tests/balance_sim.gd
## Player model: checks in every CHECKIN_MIN minutes while awake (AWAKE_H per
## day), sleeps the rest. Each check-in: collect drones, press every craft
## button it can, buy things by priority, start research, relaunch drones.

const DAYS := 24
const CHECKIN_MIN := 20.0
const AWAKE_H := 14.0
const RESEARCH_ORDER := ["nickel_survey", "short_hops", "furnace_auto", "battery_chem", "caster_auto", "flight_scheduler",
	"mill_auto", "silica_survey", "maintenance", "lithography", "deep_survey", "assembler_auto", "ion_engines", "photovoltaics",
	"litho_auto", "servo_design", "copper_survey", "circuit_design", "motor_design", "control_systems",
	"satellites", "robotics", "drone_fab", "habitats"]

const CRAFT_ORDER := ["melt_iron", "cast_steel", "refine_nickel", "grow_wafer", "smelt_copper",
	"make_habitat", "make_drone", "make_satellite", "make_arm", "make_control", "make_motor",
	"make_servo", "make_panel", "make_board", "make_battery", "etch_chips", "draw_wire", "machine_bolts"]

var g
var t := 0.0              ## simulated seconds since start
var clicks := 0
var orders_done := 0
var log_lines: Array[String] = []
var seen := {}
var repairs := 0
var mods := 0


func _initialize() -> void:
	g = load("res://scripts/GameState.gd").new()
	g._new_game()
	g.research_completed.connect(func(id): _mark("research: " + GameData.RESEARCH[id].name))
	g.machine_unlocked.connect(func(id): _mark("MACHINE: " + id))
	g.contract_completed.connect(func(c): if not c.story: orders_done += 1)
	g.trophy_found.connect(func(id): _mark("RARE FIND %d/7: %s" % [g.trophies.size(), id]))
	var day_s := 86400.0
	while t < DAYS * day_s:
		var day_t := fmod(t, day_s)
		_checkin()
		if fmod(t, day_s) < 1.0:
			var dj := []
			for d in g.drones:
				dj.append("%s%s%s" % [d.job, "/A" if d.auto else "", "/out" if d.active else ""])
			log_lines.append("   day %d drones=%s contracts=%s" % [int(t / 86400.0), dj, g.contracts.map(func(c): return [c.id, c.needs, c.delivered])])
			log_lines.append("   inv=%s sold=%s auto=%s" % [g.inventory, g.stats_sold, g.auto_levels])
		if day_t + CHECKIN_MIN * 60.0 <= AWAKE_H * 3600.0:
			_advance(CHECKIN_MIN * 60.0)
		else:
			_advance(day_s - day_t)  # sleep until next morning
	_mark("END")
	for l in log_lines:
		print(l)
	print("total button presses: ", clicks, "   orders completed: ", orders_done)
	var conds := []
	for d in g.drones:
		conds.append("%d%% p%d e%d a%d" % [roundi(d.cond * 100), d.pod, d.engine, d.armor])
	print("o2 services: ", g.stats_o2_services)
	print("drones: ", conds, "   repairs: ", repairs, "   mods bought: ", mods)
	quit()


func _advance(s: float) -> void:
	t += s
	g.debug_skip_time(s)


func _mark(what: String) -> void:
	if seen.has(what):
		return
	seen[what] = true
	var d := int(t / 86400.0)
	var h := fmod(t, 86400.0) / 3600.0
	log_lines.append("day %d %5.1fh | %-34s | cr %8d | drones %d | tok %d | earned %d" % [
		d + 1, h, what, int(g.credits), g.drones.size(), g.tokens, int(g.stats_credits_earned)])


func _checkin() -> void:
	# 1. Collect.
	for i in g.drones.size():
		if g.is_drone_back(i):
			g.collect_drone(i)
			clicks += 1
	# 1a. Walk aft and service the oxygen generator when it's below 80%.
	if g.o2_efficiency() < 0.8:
		g.service_o2()
		clicks += 12
	# 1b. Repair anything docked below 70%.
	for i in g.drones.size():
		if g.drones[i].cond < 0.7 and g.repair_drone(i) > 0.0:
			repairs += 1
			clicks += 1
	# 2. Craft: refine raw ore first, then build top-down so the most valuable
	#    recipes get first pick of the parts (twice, so outputs feed onward).
	for pass_i in 2:
		for rid in CRAFT_ORDER:
			while g.can_craft(rid):
				g.craft(rid)
				clicks += 1
				if GameData.RECIPES[rid].get("makes_drone", false):
					_mark("built a drone from a kit")
	# 3. Spend.
	var offer: Dictionary = g.next_drone_offer()
	if not offer.is_empty() and offer.milestone_met and g.credits >= offer.cost:
		g.buy_drone(); clicks += 1
		_mark("bought drone #%d" % g.drones.size())
	var saving_for_drone: bool = not offer.is_empty() and offer.milestone_met and g.credits < offer.cost
	var next_r := _next_research()
	if g.research_active.is_empty() and next_r != "" and not saving_for_drone:
		var need: int = GameData.RESEARCH[next_r].tokens - g.tokens
		if need > 0:
			clicks += g.buy_tokens(need)
		if g.start_research(next_r):
			clicks += 1
	# Reserve for the next drone / research, spend the rest on automation + cargo.
	var reserve := 0.0
	if saving_for_drone:
		reserve += offer.cost
	var spare: float = g.credits - reserve
	var bought := true
	while bought:
		bought = false
		var best := ""
		var best_cost := 1e18
		for rid in GameData.RECIPES:
			if g.is_auto_unlocked(rid) and g.auto_levels.get(rid, 0) < 6 and g.get_auto_cost(rid) < best_cost:
				best = rid; best_cost = g.get_auto_cost(rid)
		if g.cargo_upgrade_cost() < best_cost and g.cargo_level < 12:
			best = "cargo"; best_cost = g.cargo_upgrade_cost()
		for i in g.drones.size():
			for mod in ["pod", "engine", "armor"]:
				if g.machines.has("assembler") and g.can_buy_mod(i, mod) and g.mod_cost(i, mod).credits * 1.5 < best_cost:
					best = "mod:%d:%s" % [i, mod]; best_cost = g.mod_cost(i, mod).credits
		if best != "" and best_cost <= spare:
			if best.begins_with("mod:"):
				var parts := best.split(":")
				g.buy_mod(int(parts[1]), parts[2])
				mods += 1
				_mark("first drone upgrade: " + parts[2])
			elif best == "cargo":
				g.upgrade_cargo()
				_mark("cargo L%d" % g.cargo_level)
			else:
				g.buy_auto(best)
				_mark("auto: " + best + " L1")
			clicks += 1
			spare -= best_cost
			bought = true
	# 4. Jobs + launch.
	var sellable_units := 0.0
	for item in GameData.ITEMS:
		if GameData.ITEMS[item].sellable and not item.ends_with("ore") and item != "silica":
			sellable_units += g.inv(item) * GameData.ITEMS[item].size
	var ores: Array = []
	for j in g.available_jobs():
		if j.begins_with("gather"):
			ores.append(j)
	var trade_job := "sell:mix"
	for story in [true, false]:
		for c in g.contracts:
			if c.story == story and trade_job == "sell:mix" and _can_fill(c):
				trade_job = "deliver:" + String(c.id)
	for i in g.drones.size():
		var d: Dictionary = g.drones[i]
		var job := ""
		if i == 0 and g.drones.size() > 1:
			job = trade_job
		elif g.drones.size() == 1:
			job = trade_job if trade_job != "sell:mix" else "sell:mix" if sellable_units >= g.cargo_capacity() * 0.5 else _pick_ore(ores)
		else:
			job = ores[(i + int(t / 3600.0)) % ores.size()]
		if d.active:
			# Jobs are locked in flight: switch auto off so it docks, re-task next time.
			if d.job != job and (i == 0 or int(t / 3600.0) % 3 == 0):
				g.set_drone_auto(i, false)
			continue
		d.job = job
		if g.has_scheduler() and g.drones.size() > 1:
			g.set_drone_auto(i, true)
		if g.launch_drone(i):
			clicks += 1
		elif job.begins_with("sell"):
			d.job = _pick_ore(ores)
			g.launch_drone(i)
			clicks += 1
	for item in ["battery", "chip", "circuit_board", "servo", "solar_panel", "control_unit", "copper_wire", "motor", "robot_arm", "satellite", "habitat"]:
		if g.stats_sold.get(item, 0) > 0:
			_mark("first sale: " + item)


## Only ship to a contract once we hold everything it still needs.
func _can_fill(c: Dictionary) -> bool:
	var rem: Dictionary = g.contract_remaining(c)
	var any := false
	for item in rem:
		if rem[item] > 0:
			any = true
			if g.inv(item) < rem[item]:
				return false
	return any


func _pick_ore(ores: Array) -> String:
	# Mine whatever we hold least of (relative to what recipes eat); rotate ties.
	var best: String = ores[int(t / 600.0) % ores.size()]
	var lowest := 1e9
	for k in ores.size():
		var j: String = ores[(k + int(t / 600.0)) % ores.size()]
		var dest_ores: Dictionary = GameData.DESTINATIONS[j.split(":")[1]].ores
		if dest_ores.size() != 1:
			continue
		var ore: String = dest_ores.keys()[0]
		# Stock in "refined units", weighted by how much of each the recipes eat.
		var stock := 0.0
		match ore:
			"iron_ore": stock = g.inv(ore) / 5.0 + g.inv("molten_iron") + g.inv("steel_block") + g.inv("bolt") / 6.0
			"nickel_ore": stock = (g.inv(ore) / 4.0 + g.inv("nickel_ingot")) * 2.0
			"silica": stock = g.inv(ore) / 6.0 + g.inv("wafer")
			"copper_ore": stock = (g.inv(ore) / 5.0 + g.inv("copper_ingot") + g.inv("copper_wire") / 6.0) * 1.5
		if stock < lowest - 0.5:
			lowest = stock; best = j
	return best


func _next_research() -> String:
	for id in RESEARCH_ORDER:
		if g.is_research_available(id):
			return id
	return ""
