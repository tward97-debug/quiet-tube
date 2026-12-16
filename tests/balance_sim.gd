extends SceneTree
## Balance simulator: plays the real GameState code with a scripted player
## for N days and prints when each milestone happens.
##   godot --headless --path . -s tests/balance_sim.gd
## Player model: checks in every CHECKIN_MIN minutes while awake (AWAKE_H per
## day), sleeps the rest. Each check-in: collect drones, press every craft
## button it can, buy things by priority, start research, relaunch drones.

const DAYS := 14
const CHECKIN_MIN := 20.0
const AWAKE_H := 14.0
const RESEARCH_ORDER := ["nickel_survey", "short_hops", "furnace_auto", "battery_chem", "caster_auto", "flight_scheduler",
	"mill_auto", "silica_survey", "lithography", "assembler_auto", "ion_engines", "photovoltaics",
	"litho_auto", "servo_design", "circuit_design", "control_systems", "drone_fab"]

var g
var t := 0.0              ## simulated seconds since start
var clicks := 0
var log_lines: Array[String] = []
var seen := {}


func _initialize() -> void:
	g = load("res://scripts/GameState.gd").new()
	g._new_game()
	g.research_completed.connect(func(id): _mark("research: " + GameData.RESEARCH[id].name))
	var day_s := 86400.0
	while t < DAYS * day_s:
		var day_t := fmod(t, day_s)
		_checkin()
		if fmod(t, day_s) < 1.0:
			log_lines.append("   inv=%s sold=%s auto=%s" % [g.inventory, g.stats_sold, g.auto_levels])
		if day_t + CHECKIN_MIN * 60.0 <= AWAKE_H * 3600.0:
			_advance(CHECKIN_MIN * 60.0)
		else:
			_advance(day_s - day_t)  # sleep until next morning
	_mark("END")
	for l in log_lines:
		print(l)
	print("total button presses: ", clicks)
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
	# 2. Craft everything, upstream first (twice so outputs feed the next step).
	for pass_i in 2:
		for rid in GameData.RECIPES:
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
		if best != "" and best_cost <= spare:
			if best == "cargo":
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
	for i in g.drones.size():
		var d: Dictionary = g.drones[i]
		var job := ""
		if i == 0 and g.drones.size() > 1:
			job = "sell:mix"
		elif g.drones.size() == 1:
			job = "sell:mix" if sellable_units >= g.cargo_capacity() * 0.5 else _pick_ore(ores)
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
	for item in ["battery", "chip", "circuit_board", "servo", "solar_panel", "control_unit"]:
		if g.stats_sold.get(item, 0) > 0:
			_mark("first sale: " + item)


func _pick_ore(ores: Array) -> String:
	# Mine whatever we hold least of (relative to what recipes eat); rotate ties.
	var best: String = ores[int(t / 600.0) % ores.size()]
	var lowest := 1e9
	for k in ores.size():
		var j: String = ores[(k + int(t / 600.0)) % ores.size()]
		var ore: String = j.split(":")[1]
		var stock: float = g.inv(ore) / (5.0 if ore == "iron_ore" else 4.0 if ore == "nickel_ore" else 6.0)
		if stock < lowest - 0.5:
			lowest = stock; best = j
	return best


func _next_research() -> String:
	for id in RESEARCH_ORDER:
		if g.is_research_available(id):
			return id
	return ""
