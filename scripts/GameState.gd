extends Node
## GameState — autoload singleton. The whole economy simulation.
##
## Loop: drones GATHER ore (10 min) -> you craft it by pressing each step's
## button (melt -> cast -> machine ...) -> the SAME drones SELL the goods
## (another 10 min trip) -> credits buy cargo pods, more drones, automation
## and AI compute tokens -> tokens buy research -> new ores, recipes, automation.
##
## All rules/numbers live in GameData.gd. Everything time-based is driven by
## the wall clock, so live play, a backgrounded app and a cold start all run
## through the same _simulate() path (automation, drone returns, research and
## market recovery all keep going while you are away).

signal state_changed          ## Anything changed: UIs refresh.
signal research_completed(id: String)
signal offline_progress(report: Dictionary)
signal duck_found            ## Drone #3 came home with a rubber duck.
signal contract_completed(c: Dictionary)
signal machine_unlocked(id: String)
signal crafted(rid: String, n: int)   ## Any craft, by hand or automation.
signal trophy_found(id: String)       ## A drone brought home a rare find.
signal o2_serviced                    ## The oxygen generator was rebalanced.

const SAVE_PATH := "user://save_data.json"
const SAVE_TMP_PATH := "user://save_data.json.tmp"
const SAVE_VERSION := 3
const MAX_STEP_S := 10.0          ## Simulation resolution for catch-up.
const MAX_SIM_STEPS := 30000      ## Upper bound on catch-up work for long absences.
const OFFLINE_REPORT_THRESHOLD_S := 60.0
const AUTOSAVE_INTERVAL_S := 10.0

# --------------------------------------------------------------------------
# Persistent state
# --------------------------------------------------------------------------
var credits: float = 0.0
var inventory: Dictionary = {}          ## item id -> int
var drones: Array = []                  ## see _new_drone()
var cargo_level: int = 1
var drones_bought: int = 0              ## index into GameData.DRONE_PURCHASES
var tokens: int = 0
var tokens_bought: int = 0
var research_done: Dictionary = {}      ## id -> true
var research_active: Dictionary = {}    ## {"id", "start", "duration"} or {}
var auto_levels: Dictionary = {}        ## recipe id -> int
var auto_enabled: Dictionary = {}       ## recipe id -> bool
var auto_progress: Dictionary = {}      ## recipe id -> float (fractional ops)
var demand: Dictionary = {}             ## item id -> 0.25..1.0
var stats_sold: Dictionary = {}         ## item id -> int
var stats_made: Dictionary = {}         ## item id -> int
var stats_credits_earned: float = 0.0
var stats_trips: int = 0
var has_duck: bool = false
var machines: Dictionary = {}           ## machine id -> true
var contracts: Array = []               ## open contracts, see _new_contract()
var story_done: Dictionary = {}         ## story contract id -> true
var next_contract_id: int = 1
var next_order_at: float = 0.0
var stats_orders_done: int = 0
var stats_smokes: int = 0
var trophies: Dictionary = {}           ## collectable id -> true
var o2_serviced_at: float = 0.0         ## unix time the generator was last serviced
var stats_o2_services: int = 0

var _last_sim_unix: float = 0.0
var _autosave_timer: float = 0.0
var _pending_offline_report: Dictionary = {}


# ==========================================================================
# Lifecycle
# ==========================================================================
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_game()
	_tick()


func _process(delta: float) -> void:
	_tick()
	_autosave_timer += delta
	if _autosave_timer >= AUTOSAVE_INTERVAL_S:
		_autosave_timer = 0.0
		save_game()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST:
			_tick()
			save_game()
		NOTIFICATION_APPLICATION_RESUMED:
			_tick()


## Brings the simulation up to "now". Long gaps produce a report.
func _tick() -> void:
	var now := _now()
	var elapsed := now - _last_sim_unix
	if elapsed < 0.0:
		_last_sim_unix = now  # Clock went backwards: never simulate negative time.
		return
	if elapsed >= OFFLINE_REPORT_THRESHOLD_S:
		var before := _snapshot()
		_simulate(_last_sim_unix, elapsed)
		_last_sim_unix = now
		_pending_offline_report = _build_report(before, elapsed)
		offline_progress.emit(_pending_offline_report)
		save_game()
		state_changed.emit()
	elif elapsed > 0.0:
		_simulate(_last_sim_unix, elapsed)
		_last_sim_unix = now


# ==========================================================================
# Simulation (shared by live play and offline catch-up)
# ==========================================================================
func _simulate(t0: float, seconds: float) -> void:
	var steps := clampi(ceili(seconds / MAX_STEP_S), 1, MAX_SIM_STEPS)
	var h := seconds / steps
	var changed := false
	for i in steps:
		var t_end := t0 + h * (i + 1)
		var eff := o2_efficiency(t_end)
		if not research_active.is_empty() and eff < 1.0:
			research_active.start += h * (1.0 - eff)   # research runs at eff speed
		changed = _step_drones(t_end) or changed
		changed = _step_automation(h * eff) or changed
		changed = _step_research(t_end) or changed
		changed = _step_contracts(t_end) or changed
		_step_market(h)
	if changed:
		state_changed.emit()


## Handles drones arriving home. A drone with the Flight Scheduler enabled
## unloads and relaunches by itself (from its exact return time, so nothing
## drifts during long catch-ups); others wait docked for the player.
func _step_drones(t_end: float) -> bool:
	var changed := false
	for i in drones.size():
		var d: Dictionary = drones[i]
		var guard := 0
		while guard < 1000:
			guard += 1
			if d.active:
				var ret: float = d.start + d.duration
				if ret > t_end:
					break
				if not d.returned:
					d.returned = true
					changed = true
				if not _drone_auto(d):
					break
				_unload(d, i)
				if not _launch(d, ret):
					break
			else:
				# Docked + auto: keep trying (e.g. a sell drone waiting for stock).
				if _drone_auto(d) and _launch(d, t_end):
					changed = true
				break
	return changed


func _step_automation(dt: float) -> bool:
	var changed := false
	for rid in GameData.RECIPES:
		var lvl: int = auto_levels.get(rid, 0)
		if lvl <= 0 or not auto_enabled.get(rid, true):
			continue
		var p: float = auto_progress.get(rid, 0.0) + dt * lvl / GameData.AUTO_INTERVAL_S
		var want := floori(p)
		if want > 0:
			var done := _craft_n(rid, want)
			if done > 0:
				changed = true
			# Leftover progress only carries over if inputs ran out mid-way is
			# not allowed to bank: a starved machine idles, it doesn't store work.
			p = p - want if done == want else minf(p - done, 1.0)
		auto_progress[rid] = p
	return changed


func _step_research(t_end: float) -> bool:
	if research_active.is_empty():
		return false
	if research_active.start + research_active.duration > t_end:
		return false
	var id: String = research_active.id
	research_done[id] = true
	research_active = {}
	research_completed.emit(id)
	return true


func _step_market(dt: float) -> void:
	var k := 1.0 - exp(-dt / GameData.MARKET_RECOVERY_TAU_S)
	for item in demand:
		demand[item] = demand[item] + (1.0 - demand[item]) * k


# ==========================================================================
# Inventory & crafting
# ==========================================================================
func inv(item: String) -> int:
	return inventory.get(item, 0)


func _add(item: String, qty: int) -> void:
	inventory[item] = inv(item) + qty


func is_recipe_unlocked(rid: String) -> bool:
	var r: Dictionary = GameData.RECIPES[rid]
	return (r.research == "" or research_done.has(r.research)) and recipe_has_machine(rid)


func recipe_has_machine(rid: String) -> bool:
	var m: String = GameData.RECIPES[rid].get("machine", "")
	return m == "" or machines.has(m)


## How many times the recipe could run right now with current stock.
func max_crafts(rid: String) -> int:
	var r: Dictionary = GameData.RECIPES[rid]
	var n := 1 << 30
	for item in r["in"]:
		n = mini(n, inv(item) / int(r["in"][item]))
	if r.get("makes_drone", false):
		n = mini(n, GameData.MAX_DRONES - drones.size())
	return maxi(n, 0)


func can_craft(rid: String) -> bool:
	return is_recipe_unlocked(rid) and max_crafts(rid) > 0


## One button press. Returns true if it worked.
func craft(rid: String) -> bool:
	if not can_craft(rid):
		return false
	_craft_n(rid, 1)
	state_changed.emit()
	return true


func _craft_n(rid: String, n: int) -> int:
	if not is_recipe_unlocked(rid):
		return 0
	n = mini(n, max_crafts(rid))
	if n <= 0:
		return 0
	var r: Dictionary = GameData.RECIPES[rid]
	for item in r["in"]:
		_add(item, -int(r["in"][item]) * n)
	for item in r["out"]:
		var q := int(r["out"][item]) * n
		_add(item, q)
		stats_made[item] = stats_made.get(item, 0) + q
	if r.get("makes_drone", false):
		for k in n:
			drones.append(_new_drone())
	crafted.emit(rid, n)
	return n


# ==========================================================================
# Automation
# ==========================================================================
func is_auto_unlocked(rid: String) -> bool:
	var r: Dictionary = GameData.RECIPES[rid]
	return r.auto_research != "" and research_done.has(r.auto_research) and is_recipe_unlocked(rid)


func get_auto_cost(rid: String) -> int:
	var r: Dictionary = GameData.RECIPES[rid]
	return floori(r.auto_cost * pow(GameData.AUTO_COST_GROWTH, auto_levels.get(rid, 0)) + 1e-6)


func buy_auto(rid: String) -> bool:
	if not is_auto_unlocked(rid):
		return false
	var cost := get_auto_cost(rid)
	if credits < cost:
		return false
	credits -= cost
	auto_levels[rid] = auto_levels.get(rid, 0) + 1
	auto_enabled[rid] = true
	save_game()
	state_changed.emit()
	return true


func toggle_auto(rid: String) -> void:
	auto_enabled[rid] = not auto_enabled.get(rid, true)
	state_changed.emit()


## Operations per minute for a recipe's automation.
func auto_rate_per_min(rid: String) -> float:
	return auto_levels.get(rid, 0) * 60.0 / GameData.AUTO_INTERVAL_S * o2_efficiency()


# ==========================================================================
# Life support
# ==========================================================================
## Oxygen generator efficiency (O2_FLOOR..1) at unix time `at` (default now).
func o2_efficiency(at: float = -1.0) -> float:
	if at < 0.0:
		at = _now()
	var k := clampf((at - o2_serviced_at) / GameData.O2_DECAY_S, 0.0, 1.0)
	return 1.0 - (1.0 - GameData.O2_FLOOR) * k


func service_o2() -> void:
	o2_serviced_at = _now()
	stats_o2_services += 1
	save_game()
	o2_serviced.emit()
	state_changed.emit()


# ==========================================================================
# Drones
# ==========================================================================
func _new_drone() -> Dictionary:
	return {"job": "gather:near_belt", "active": false, "returned": false,
		"start": 0.0, "duration": 0.0, "load": {}, "auto": false,
		"cond": 1.0, "pod": 0, "engine": 0, "armor": 0, "dest": ""}


## Trip length for drone `d` (or a fresh, unmodded drone if omitted), before
## the destination's own multiplier.
func flight_time_s(d: Dictionary = {}) -> float:
	var t := GameData.DRONE_FLIGHT_S
	if research_done.has("short_hops"):
		t *= GameData.SHORT_HOP_FLIGHT_MULT
	if research_done.has("ion_engines"):
		t *= GameData.ION_ENGINE_FLIGHT_MULT
	if not d.is_empty():
		t *= 1.0 - GameData.ENGINE_TIME_PER_LEVEL * int(d.engine)
		t *= 1.0 + GameData.WEAR_TIME_PENALTY * (1.0 - float(d.cond))
	return t


func cargo_capacity(d: Dictionary = {}) -> float:
	var c := GameData.BASE_CARGO_UNITS + GameData.CARGO_UNITS_PER_LEVEL * (cargo_level - 1)
	if research_done.has("short_hops"):
		c *= GameData.SHORT_HOP_CARGO_MULT
	if not d.is_empty():
		c *= 1.0 + GameData.POD_CARGO_PER_LEVEL * int(d.pod)
		c *= 1.0 - GameData.WEAR_CARGO_PENALTY * (1.0 - float(d.cond))
	return c


## Trip time of drone i on its current job.
func trip_time_s(i: int) -> float:
	var d: Dictionary = drones[i]
	var t := flight_time_s(d)
	var parts: PackedStringArray = String(d.job).split(":")
	if parts[0] == "gather" and GameData.DESTINATIONS.has(parts[1]):
		t *= float(GameData.DESTINATIONS[parts[1]].time)
	return t


# --- Destinations -----------------------------------------------------------
func is_destination_open(dest: String) -> bool:
	var req: String = GameData.DESTINATIONS[dest].research
	return req == "" or research_done.has(req)


func is_ore_open(ore: String) -> bool:
	return is_destination_open(GameData.ORE_HOME[ore])


## What a gather trip to `dest` brings home with drone d: ore -> qty.
func plan_gather_load(dest: String, d: Dictionary = {}) -> Dictionary:
	var info: Dictionary = GameData.DESTINATIONS[dest]
	var cap := cargo_capacity(d) * float(info.yield)
	var total_w := 0.0
	for ore in info.ores:
		if is_ore_open(ore) or info.ores.size() == 1:
			total_w += float(info.ores[ore])
	var load := {}
	for ore in info.ores:
		if not (is_ore_open(ore) or info.ores.size() == 1):
			continue
		var n := floori(cap * float(info.ores[ore]) / total_w / GameData.ITEMS[ore].size + 1e-6)
		if n > 0:
			load[ore] = n
	return load


## Condition lost by drone d on one trip of `job`.
func trip_wear(d: Dictionary, job: String) -> float:
	var parts := job.split(":")
	var w := GameData.SELL_WEAR
	if parts[0] == "gather" and GameData.DESTINATIONS.has(parts[1]):
		w = float(GameData.DESTINATIONS[parts[1]].wear)
	return w * maxf(0.0, 1.0 - GameData.ARMOR_WEAR_PER_LEVEL * int(d.armor))


# --- Repairs ------------------------------------------------------------------
## {bolt} needed to fully repair drone i.
func repair_cost(i: int) -> Dictionary:
	var missing := (1.0 - float(drones[i].cond)) * 100.0
	if missing < 0.5:
		return {}
	return {"bolt": ceili(missing * GameData.REPAIR_BOLTS_PER_PCT - 1e-6)}


## Repairs drone i as far as stock allows. Returns percentage points fixed.
func repair_drone(i: int) -> float:
	var fixed := _repair(drones[i], 1.0)
	if fixed > 0.0:
		save_game()
		state_changed.emit()
	return fixed


## Works while out too: the patch-up counts from the drone's next trip.
func _repair(d: Dictionary, upto: float) -> float:
	var missing := (upto - float(d.cond)) * 100.0
	if missing < 0.5:
		return 0.0
	var pct := minf(missing, inv("bolt") / GameData.REPAIR_BOLTS_PER_PCT)
	pct = floorf(pct)
	if pct < 1.0:
		return 0.0
	_add("bolt", -ceili(pct * GameData.REPAIR_BOLTS_PER_PCT - 1e-6))
	d.cond = minf(1.0, float(d.cond) + pct / 100.0)
	return pct


# --- Per-drone upgrades -----------------------------------------------------
func is_mod_open(mod: String) -> bool:
	var req: String = GameData.DRONE_MODS[mod].research
	return req == "" or research_done.has(req)


## Cost of drone i's next level of `mod`: {"credits": n, "items": {...}}, or {} at max.
func mod_cost(i: int, mod: String) -> Dictionary:
	var m: Dictionary = GameData.DRONE_MODS[mod]
	var lvl: int = int(drones[i][mod])
	if lvl >= int(m.max):
		return {}
	var items := {}
	for item in m.items:
		items[item] = int(m.items[item]) * (lvl + 1)
	return {"credits": floori(float(m.credits) * pow(float(m.growth), lvl) + 1e-6), "items": items}


func can_buy_mod(i: int, mod: String) -> bool:
	var c := mod_cost(i, mod)
	if c.is_empty() or not is_mod_open(mod) or credits < c.credits:
		return false
	for item in c.items:
		if inv(item) < c.items[item]:
			return false
	return true


func buy_mod(i: int, mod: String) -> bool:
	if not can_buy_mod(i, mod):
		return false
	var c := mod_cost(i, mod)
	credits -= c.credits
	for item in c.items:
		_add(item, -c.items[item])
	drones[i][mod] = int(drones[i][mod]) + 1
	save_game()
	state_changed.emit()
	return true


func cargo_upgrade_cost() -> int:
	return floori(GameData.CARGO_COST_BASE * pow(GameData.CARGO_COST_GROWTH, cargo_level - 1) + 1e-6)


func upgrade_cargo() -> bool:
	var cost := cargo_upgrade_cost()
	if credits < cost:
		return false
	credits -= cost
	cargo_level += 1
	save_game()
	state_changed.emit()
	return true


## Every job a drone can be given right now, in cycle order.
func available_jobs() -> Array[String]:
	var jobs: Array[String] = []
	for dest in GameData.DESTINATIONS:
		if is_destination_open(dest):
			jobs.append("gather:" + dest)
	jobs.append("sell:mix")
	for c in contracts:
		jobs.append("deliver:" + String(c.id))
	for item in GameData.ITEMS:
		var it: Dictionary = GameData.ITEMS[item]
		if it.sellable and (inv(item) > 0 or stats_made.has(item)):
			jobs.append("sell:" + item)
	return jobs


func job_label(job: String) -> String:
	var parts := job.split(":")
	if parts[0] == "gather":
		return String(GameData.DESTINATIONS[parts[1]].short) if GameData.DESTINATIONS.has(parts[1]) else "MINE ?"
	if parts[0] == "deliver":
		var c := get_contract(parts[1])
		return "DELIVER\n" + (String(c.label) if not c.is_empty() else "(CLOSED)")
	if parts[1] == "mix":
		return "SELL GOODS"
	return "SELL " + String(GameData.ITEMS[parts[1]].short).to_upper()


## A drone's job is locked from launch until it is collected.
func can_change_job(i: int) -> bool:
	return not drones[i].active


func cycle_drone_job(i: int) -> void:
	var d: Dictionary = drones[i]
	if d.active:
		return
	var jobs := available_jobs()
	var k := jobs.find(d.job)
	d.job = jobs[(k + 1) % jobs.size()]
	state_changed.emit()


## Player taps BOOST on a drone in flight: it arrives BOOST_S sooner.
func boost_drone(i: int) -> bool:
	var d: Dictionary = drones[i]
	if not d.active or drone_remaining_s(i) <= 0.0:
		return false
	d.start -= minf(GameData.BOOST_S, drone_remaining_s(i))
	state_changed.emit()
	return true


func set_drone_auto(i: int, on: bool) -> void:
	drones[i].auto = on and has_scheduler()
	state_changed.emit()


func has_scheduler() -> bool:
	return research_done.has("flight_scheduler")


func _drone_auto(d: Dictionary) -> bool:
	return d.auto and has_scheduler()


func drone_remaining_s(i: int) -> float:
	var d: Dictionary = drones[i]
	if not d.active:
		return 0.0
	return maxf(0.0, d.start + d.duration - _now())


func drone_progress(i: int) -> float:
	var d: Dictionary = drones[i]
	if not d.active or d.duration <= 0.0:
		return 0.0
	return clampf(1.0 - drone_remaining_s(i) / d.duration, 0.0, 1.0)


func is_drone_back(i: int) -> bool:
	return drones[i].active and drone_remaining_s(i) <= 0.0


## What a sell job would load right now (item -> qty), respecting cargo space.
func plan_sell_load(job: String, d: Dictionary = {}) -> Dictionary:
	var cap := cargo_capacity(d)
	var load := {}
	var what := job.split(":")[1]
	var candidates: Array = []
	if what == "mix":
		for item in GameData.ITEMS:
			var it: Dictionary = GameData.ITEMS[item]
			if it.sellable and it.get("finished", true) and inv(item) > 0:
				candidates.append(item)
		# Best credits per cargo unit first, at today's demand.
		candidates.sort_custom(func(a: String, b: String) -> bool:
			return _unit_value(a) / GameData.ITEMS[a].size > _unit_value(b) / GameData.ITEMS[b].size)
	elif inv(what) > 0:
		candidates.append(what)
	for item in candidates:
		var size: float = GameData.ITEMS[item].size
		var n := mini(inv(item), floori(cap / size + 1e-6))
		if n > 0:
			load[item] = n
			cap -= n * size
	return load


## Estimated credits for selling `load` now.
func estimate_sale(load: Dictionary) -> float:
	var total := 0.0
	for item in load:
		total += _sale_value(item, load[item], false)
	return total


## Launches drone i on its current job (player button).
func launch_drone(i: int) -> bool:
	var d: Dictionary = drones[i]
	if d.active:
		return false
	var ok := _launch(d, _now())
	if ok:
		save_game()
		state_changed.emit()
	return ok


func _launch(d: Dictionary, at: float) -> bool:
	var parts: PackedStringArray = d.job.split(":")
	var load := {}
	if parts[0] == "gather":
		if not GameData.DESTINATIONS.has(parts[1]) or not is_destination_open(parts[1]):
			return false
		if research_done.has("maintenance") and _drone_auto(d) and float(d.cond) < 0.75:
			_repair(d, 1.0)
		load = plan_gather_load(parts[1], d)
	elif parts[0] == "deliver":
		load = plan_deliver_load(parts[1], d)
		if load.is_empty():
			return false
		for item in load:
			_add(item, -load[item])
	else:
		if research_done.has("maintenance") and _drone_auto(d) and float(d.cond) < 0.75:
			_repair(d, 1.0)
		load = plan_sell_load(d.job, d)
		if load.is_empty():
			return false
		for item in load:
			_add(item, -load[item])
	d.load = load
	d.active = true
	d.returned = false
	d.start = at
	d.dest = parts[1] if parts[0] == "gather" else ""
	d.duration = flight_time_s(d) * (float(GameData.DESTINATIONS[parts[1]].time) if parts[0] == "gather" else 1.0)
	return true


## Player taps COLLECT on a returned drone. Returns what happened.
func collect_drone(i: int) -> Dictionary:
	if not is_drone_back(i):
		return {}
	var result := _unload(drones[i], i)
	save_game()
	state_changed.emit()
	return result


func _unload(d: Dictionary, index: int) -> Dictionary:
	var result := {}
	if String(d.job).begins_with("gather"):
		for item in d.load:
			_add(item, d.load[item])
		result = {"gathered": d.load.duplicate()}
		var dest: String = String(d.job).split(":")[1]
		if GameData.DESTINATIONS.has(dest):
			var found := _roll_find(float(GameData.DESTINATIONS[dest].find))
			if found != "":
				result["trophy"] = found
	elif String(d.job).begins_with("deliver"):
		result = _deliver(String(d.job).split(":")[1], d.load)
		if get_contract(String(d.job).split(":")[1]).is_empty():
			d.job = "gather:near_belt"   # contract closed: don't keep a dead job
	else:
		var earned := 0.0
		for item in d.load:
			earned += _sale_value(item, d.load[item], true)
			stats_sold[item] = stats_sold.get(item, 0) + d.load[item]
		credits += earned
		stats_credits_earned += earned
		result = {"sold": d.load.duplicate(), "credits": earned}
	stats_trips += 1
	d.cond = maxf(0.0, float(d.cond) - trip_wear(d, d.job))
	if index == GameData.DUCK_DRONE_INDEX and not has_duck:
		has_duck = true
		result["duck"] = true
		duck_found.emit()
	d.load = {}
	d.active = false
	d.returned = false
	return result


## One roll for a rare find. Returns the collectable id, or "".
func _roll_find(chance: float) -> String:
	if randf() >= chance:
		return ""
	var left: Array = GameData.COLLECTABLES.keys().filter(func(k): return not trophies.has(k))
	if left.is_empty():
		return ""
	var id: String = left[randi() % left.size()]
	trophies[id] = true
	trophy_found.emit(id)
	return id


# --- Buying drones ---------------------------------------------------------
## Info about the next drone for sale, or {} if none are left to buy.
func next_drone_offer() -> Dictionary:
	if drones_bought >= GameData.DRONE_PURCHASES.size() or drones.size() >= GameData.MAX_DRONES:
		return {}
	var o: Dictionary = GameData.DRONE_PURCHASES[drones_bought]
	var sold: int = stats_sold.get(o.milestone_item, 0)
	return {"cost": o.cost, "item": o.milestone_item, "need": o.milestone_qty,
		"sold": sold, "milestone_met": sold >= o.milestone_qty}


func buy_drone() -> bool:
	var o := next_drone_offer()
	if o.is_empty() or not o.milestone_met or credits < o.cost:
		return false
	credits -= o.cost
	drones_bought += 1
	drones.append(_new_drone())
	save_game()
	state_changed.emit()
	return true


# ==========================================================================
# Market
# ==========================================================================
func get_demand(item: String) -> float:
	return demand.get(item, 1.0)


func _unit_value(item: String) -> float:
	return GameData.ITEMS[item].price * get_demand(item)


## Selling pushes demand down linearly (to a floor); revenue integrates the
## falling price across the batch.
func _sale_value(item: String, qty: int, apply: bool) -> float:
	var it: Dictionary = GameData.ITEMS[item]
	var d := get_demand(item)
	var lo := GameData.MARKET_MIN_DEMAND
	var drop := qty / float(it.sat)
	var rev := 0.0
	if d - drop >= lo:
		rev = qty * (d + d - drop) * 0.5
		d -= drop
	else:
		var q1: float = maxf(d - lo, 0.0) * it.sat
		rev = q1 * (d + lo) * 0.5 + (qty - q1) * lo
		d = lo
	if apply:
		demand[item] = d
	return rev * it.price


# ==========================================================================
# Contracts
# ==========================================================================
func get_contract(cid: String) -> Dictionary:
	for c in contracts:
		if String(c.id) == cid:
			return c
	return {}


## Units of each needed item still missing, minus what drones already carry there.
func contract_remaining(c: Dictionary) -> Dictionary:
	var rem := {}
	for item in c.needs:
		rem[item] = int(c.needs[item]) - int(c.delivered.get(item, 0))
	for d in drones:
		if d.active and String(d.job) == "deliver:" + String(c.id):
			for item in d.load:
				if rem.has(item):
					rem[item] -= int(d.load[item])
	return rem


func plan_deliver_load(cid: String, d: Dictionary = {}) -> Dictionary:
	var c := get_contract(cid)
	if c.is_empty():
		return {}
	var cap := cargo_capacity(d)
	var load := {}
	var rem := contract_remaining(c)
	for item in rem:
		var size: float = GameData.ITEMS[item].size
		var n := mini(mini(rem[item], inv(item)), floori(cap / size + 1e-6))
		if n > 0:
			load[item] = n
			cap -= n * size
	return load


func _deliver(cid: String, load: Dictionary) -> Dictionary:
	var c := get_contract(cid)
	if c.is_empty():
		for item in load:          # contract expired while in flight: bring it home
			_add(item, load[item])
		return {"returned": load.duplicate()}
	for item in load:
		var need: int = int(c.needs.get(item, 0)) - int(c.delivered.get(item, 0))
		var used := mini(need, int(load[item]))
		c.delivered[item] = int(c.delivered.get(item, 0)) + used
		if load[item] > used:
			_add(item, load[item] - used)
	var result := {"delivered": load.duplicate(), "contract": c.duplicate(true)}
	if _contract_done(c):
		_complete_contract(c)
		result["completed"] = true
	return result


func _contract_done(c: Dictionary) -> bool:
	for item in c.needs:
		if int(c.delivered.get(item, 0)) < int(c.needs[item]):
			return false
	return true


func _complete_contract(c: Dictionary) -> void:
	contracts.erase(c)
	credits += float(c.credits)
	stats_credits_earned += float(c.credits)
	if c.story:
		story_done[c.id] = true
	else:
		stats_orders_done += 1
	if String(c.machine) != "" and not machines.has(c.machine):
		machines[c.machine] = true
		machine_unlocked.emit(String(c.machine))
	contract_completed.emit(c)


## Hand a contract to the first docked drone and launch it. Returns the drone or -1.
func send_drone_to_contract(cid: String) -> int:
	for i in drones.size():
		if not drones[i].active and not plan_deliver_load(cid, drones[i]).is_empty():
			var old: String = drones[i].job
			drones[i].job = "deliver:" + cid
			if launch_drone(i):
				return i
			drones[i].job = old
	return -1


func has_docked_drone() -> bool:
	for d in drones:
		if not d.active:
			return true
	return false


func contract_time_left(c: Dictionary) -> float:
	if float(c.deadline) <= 0.0:
		return -1.0
	return maxf(0.0, float(c.deadline) - _now())


func _step_contracts(t_end: float) -> bool:
	var changed := false
	# Story contracts appear when their condition is met.
	for sc in GameData.STORY_CONTRACTS:
		if story_done.has(sc.id) or not get_contract(sc.id).is_empty():
			continue
		if sc.when_research != "" and not research_done.has(sc.when_research):
			continue
		var ok := true
		for item in sc.when_sold:
			if stats_sold.get(item, 0) < int(sc.when_sold[item]):
				ok = false
		if ok:
			contracts.append({"id": sc.id, "client": sc.client, "label": sc.label, "text": sc.text,
				"needs": sc.needs.duplicate(), "delivered": {}, "credits": sc.credits,
				"machine": sc.machine, "posted": t_end, "deadline": 0.0, "story": true})
			changed = true
	# Expire orders.
	for c in contracts.duplicate():
		if float(c.deadline) > 0.0 and float(c.deadline) <= t_end:
			var pay := 0.0
			for item in c.delivered:
				pay += int(c.delivered[item]) * float(GameData.ITEMS[item].price) * GameData.ORDER_EXPIRED_PAY
			credits += pay
			stats_credits_earned += pay
			contracts.erase(c)
			changed = true
	# New orders, once the player has sold something.
	if stats_sold.is_empty():
		return changed
	if next_order_at <= 0.0:
		next_order_at = t_end + 600.0
	while t_end >= next_order_at:
		var open := 0
		for c in contracts:
			if not c.story:
				open += 1
		if open < GameData.ORDER_SLOTS:
			var o := _make_order(next_order_at)
			if not o.is_empty():
				contracts.append(o)
				changed = true
		next_order_at += GameData.ORDER_INTERVAL_S
	return changed


func _make_order(at: float) -> Dictionary:
	var pool: Array = []
	for item in GameData.ITEMS:
		var it: Dictionary = GameData.ITEMS[item]
		if not it.sellable or not it.get("finished", true) or not stats_made.has(item):
			continue
		var taken := false
		for c in contracts:
			if not c.story and c.needs.has(item):
				taken = true
		if not taken:
			pool.append(item)
	if pool.is_empty():
		return {}
	var item: String = pool[randi() % pool.size()]
	var it: Dictionary = GameData.ITEMS[item]
	var qty := maxi(1, roundi(float(it.sat) * randf_range(GameData.ORDER_QTY_OF_SAT.x, GameData.ORDER_QTY_OF_SAT.y)))
	var pay := roundi(qty * float(it.price) * randf_range(GameData.ORDER_PAY_MULT.x, GameData.ORDER_PAY_MULT.y))
	var hours := randf_range(GameData.ORDER_DEADLINE_H.x, GameData.ORDER_DEADLINE_H.y)
	var cid := "o%d" % next_contract_id
	next_contract_id += 1
	return {"id": cid, "client": GameData.ORDER_CLIENTS[randi() % GameData.ORDER_CLIENTS.size()],
		"label": "#%d %s" % [next_contract_id - 1, String(it.short).to_upper()],
		"text": "Need %d %s, quick." % [qty, _plural(String(it.name).to_lower(), qty)],
		"needs": {item: qty}, "delivered": {}, "credits": pay, "machine": "",
		"posted": at, "deadline": at + hours * 3600.0, "story": false}


static func _plural(noun: String, n: int) -> String:
	if n == 1 or noun.ends_with("wire"):
		return noun
	return noun.left(-1) + "ies" if noun.ends_with("y") else noun + "s"


# --------------------------------------------------------------------------
func smoke() -> void:
	stats_smokes += 1
	state_changed.emit()


# ==========================================================================
# Research & tokens
# ==========================================================================
func token_price() -> int:
	return ceili(GameData.TOKEN_BASE_PRICE * pow(GameData.TOKEN_PRICE_GROWTH, tokens_bought))


func buy_tokens(n: int) -> int:
	var bought := 0
	for k in n:
		var p := token_price()
		if credits < p:
			break
		credits -= p
		tokens += 1
		tokens_bought += 1
		bought += 1
	if bought > 0:
		save_game()
		state_changed.emit()
	return bought


func is_research_available(id: String) -> bool:
	if research_done.has(id) or (not research_active.is_empty() and research_active.id == id):
		return false
	for req in GameData.RESEARCH[id].req:
		if not research_done.has(req):
			return false
	return true


func available_research() -> Array[String]:
	var out: Array[String] = []
	for id in GameData.RESEARCH:
		if is_research_available(id):
			out.append(id)
	return out


func can_start_research(id: String) -> bool:
	return research_active.is_empty() and is_research_available(id) and tokens >= GameData.RESEARCH[id].tokens


func start_research(id: String) -> bool:
	if not can_start_research(id):
		return false
	var r: Dictionary = GameData.RESEARCH[id]
	tokens -= r.tokens
	research_active = {"id": id, "start": _now(), "duration": r.minutes * 60.0}
	save_game()
	state_changed.emit()
	return true


func research_remaining_s() -> float:
	if research_active.is_empty():
		return 0.0
	return maxf(0.0, research_active.start + research_active.duration - _now()) / o2_efficiency()


# ==========================================================================
# Offline report
# ==========================================================================
func _snapshot() -> Dictionary:
	return {"credits": credits, "made": stats_made.duplicate(), "trips": stats_trips,
		"research": research_done.size(), "returned": _docked_returned(), "duck": has_duck,
		"orders": stats_orders_done, "machines": machines.keys(), "trophies": trophies.keys(),
		"o2": o2_efficiency()}


func _docked_returned() -> int:
	var n := 0
	for i in drones.size():
		if drones[i].active and drones[i].start + drones[i].duration <= _now():
			n += 1
	return n


func _build_report(before: Dictionary, elapsed: float) -> Dictionary:
	var made := {}
	for item in stats_made:
		var diff: int = stats_made[item] - before.made.get(item, 0)
		if diff > 0:
			made[item] = diff
	return {
		"elapsed_s": elapsed,
		"credits": credits - before.credits,
		"made": made,
		"trips": stats_trips - before.trips,
		"research": research_done.size() - before.research,
		"drones_waiting": _docked_returned(),
		"duck": has_duck and not before.duck,
		"orders": stats_orders_done - before.orders,
		"new_machines": machines.keys().filter(func(m): return not before.machines.has(m)),
		"trophies": trophies.keys().filter(func(t): return not before.trophies.has(t)),
		"o2": o2_efficiency(),
	}


func consume_offline_report() -> Dictionary:
	var r := _pending_offline_report
	_pending_offline_report = {}
	return r


# ==========================================================================
# Persistence
# ==========================================================================
func save_game() -> void:
	var data := {
		"version": SAVE_VERSION, "last_unix": _last_sim_unix,
		"credits": credits, "inventory": inventory, "drones": drones,
		"cargo_level": cargo_level, "drones_bought": drones_bought,
		"tokens": tokens, "tokens_bought": tokens_bought,
		"research_done": research_done, "research_active": research_active,
		"auto_levels": auto_levels, "auto_enabled": auto_enabled, "auto_progress": auto_progress,
		"demand": demand, "stats_sold": stats_sold, "stats_made": stats_made,
		"stats_credits_earned": stats_credits_earned, "stats_trips": stats_trips,
		"has_duck": has_duck, "machines": machines, "contracts": contracts,
		"story_done": story_done, "next_contract_id": next_contract_id,
		"next_order_at": next_order_at, "stats_orders_done": stats_orders_done,
		"stats_smokes": stats_smokes, "trophies": trophies,
		"o2_serviced_at": o2_serviced_at, "stats_o2_services": stats_o2_services,
	}
	var f := FileAccess.open(SAVE_TMP_PATH, FileAccess.WRITE)
	if f == null:
		push_error("GameState: cannot write save (%s)" % error_string(FileAccess.get_open_error()))
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	var dir := DirAccess.open("user://")
	if dir == null:
		return
	if dir.file_exists(SAVE_PATH.get_file()):
		dir.remove(SAVE_PATH.get_file())
	dir.rename(SAVE_TMP_PATH.get_file(), SAVE_PATH.get_file())


func load_game() -> void:
	_new_game()
	var path := SAVE_PATH
	if not FileAccess.file_exists(path):
		if not FileAccess.file_exists(SAVE_TMP_PATH):
			return
		path = SAVE_TMP_PATH
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY or int(parsed.get("version", 0)) != SAVE_VERSION:
		push_warning("GameState: no compatible save, starting a new game.")
		return
	var d: Dictionary = parsed
	credits = float(d.get("credits", 0.0))
	inventory = _int_dict(d.get("inventory", {}))
	drones = []
	for raw in d.get("drones", []):
		var nd := _new_drone()
		for k in nd:
			if raw.has(k):
				nd[k] = raw[k]
		nd.load = _int_dict(nd.load)
		nd.job = _migrate_job(String(nd.job))
		drones.append(nd)
	if drones.is_empty():
		drones.append(_new_drone())
	cargo_level = int(d.get("cargo_level", 1))
	drones_bought = int(d.get("drones_bought", 0))
	tokens = int(d.get("tokens", 0))
	tokens_bought = int(d.get("tokens_bought", 0))
	research_done = d.get("research_done", {})
	research_active = d.get("research_active", {})
	auto_levels = _int_dict(d.get("auto_levels", {}))
	auto_enabled = d.get("auto_enabled", {})
	auto_progress = d.get("auto_progress", {})
	demand = d.get("demand", {})
	stats_sold = _int_dict(d.get("stats_sold", {}))
	stats_made = _int_dict(d.get("stats_made", {}))
	stats_credits_earned = float(d.get("stats_credits_earned", 0.0))
	stats_trips = int(d.get("stats_trips", 0))
	has_duck = bool(d.get("has_duck", false))
	machines = d.get("machines", {})
	story_done = d.get("story_done", {})
	next_contract_id = int(d.get("next_contract_id", 1))
	next_order_at = float(d.get("next_order_at", 0.0))
	stats_orders_done = int(d.get("stats_orders_done", 0))
	stats_smokes = int(d.get("stats_smokes", 0))
	trophies = d.get("trophies", {})
	o2_serviced_at = float(d.get("o2_serviced_at", _now()))   # older saves: freshly serviced
	stats_o2_services = int(d.get("stats_o2_services", 0))
	contracts = []
	for c in d.get("contracts", []):
		c.needs = _int_dict(c.needs)
		c.delivered = _int_dict(c.delivered)
		contracts.append(c)
	var saved := float(d.get("last_unix", 0.0))
	if saved > 0.0 and saved <= _now():
		_last_sim_unix = saved


func _new_game() -> void:
	credits = GameData.STARTING_CREDITS
	inventory = GameData.STARTING_INVENTORY.duplicate()
	drones = [_new_drone()]
	cargo_level = 1
	drones_bought = 0
	tokens = 0
	tokens_bought = 0
	research_done = {}
	research_active = {}
	auto_levels = {}
	auto_enabled = {}
	auto_progress = {}
	demand = {}
	stats_sold = {}
	stats_made = {}
	stats_credits_earned = 0.0
	stats_trips = 0
	has_duck = false
	machines = {}
	contracts = []
	story_done = {}
	next_contract_id = 1
	next_order_at = 0.0
	stats_orders_done = 0
	stats_smokes = 0
	trophies = {}
	o2_serviced_at = _now()
	stats_o2_services = 0
	_last_sim_unix = _now()


## Build 3 saves named ores ("gather:iron_ore"); now jobs name destinations.
static func _migrate_job(job: String) -> String:
	var parts := job.split(":")
	if parts.size() == 2 and parts[0] == "gather" and GameData.ORE_HOME.has(parts[1]):
		return "gather:" + String(GameData.ORE_HOME[parts[1]])
	return job


func reset_save() -> void:
	_new_game()
	save_game()
	state_changed.emit()


## Debug: pretend `seconds` passed while the app was closed.
func debug_skip_time(seconds: float) -> void:
	_last_sim_unix -= seconds
	for d in drones:
		if d.active:
			d.start -= seconds
	if not research_active.is_empty():
		research_active.start -= seconds
	for c in contracts:
		c.posted = float(c.posted) - seconds
		if float(c.deadline) > 0.0:
			c.deadline = float(c.deadline) - seconds
	if next_order_at > 0.0:
		next_order_at -= seconds
	o2_serviced_at -= seconds
	_tick()


static func _int_dict(src: Dictionary) -> Dictionary:
	var out := {}
	for k in src:
		out[k] = int(src[k])
	return out


func _now() -> float:
	return Time.get_unix_time_from_system()


# ==========================================================================
# Formatting helpers (used by the UIs)
# ==========================================================================
static func format_int(value: int) -> String:
	var s := str(absi(value))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if value < 0 else "") + s + out


static func format_duration(seconds: float) -> String:
	var total := maxi(ceili(seconds), 0)
	var h := total / 3600
	var m := (total % 3600) / 60
	var s := total % 60
	if h > 0:
		return "%d:%02d:%02d" % [h, m, s]
	return "%02d:%02d" % [m, s]
