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

const SAVE_PATH := "user://save_data.json"
const SAVE_TMP_PATH := "user://save_data.json.tmp"
const SAVE_VERSION := 2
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
		changed = _step_drones(t_end) or changed
		changed = _step_automation(h) or changed
		changed = _step_research(t_end) or changed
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
	return r.research == "" or research_done.has(r.research)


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
	return auto_levels.get(rid, 0) * 60.0 / GameData.AUTO_INTERVAL_S


# ==========================================================================
# Drones
# ==========================================================================
func _new_drone() -> Dictionary:
	return {"job": "gather:iron_ore", "active": false, "returned": false,
		"start": 0.0, "duration": 0.0, "load": {}, "auto": false}


func flight_time_s() -> float:
	var t := GameData.DRONE_FLIGHT_S
	if research_done.has("short_hops"):
		t *= GameData.SHORT_HOP_FLIGHT_MULT
	if research_done.has("ion_engines"):
		t *= GameData.ION_ENGINE_FLIGHT_MULT
	return t


func cargo_capacity() -> float:
	var c := GameData.BASE_CARGO_UNITS + GameData.CARGO_UNITS_PER_LEVEL * (cargo_level - 1)
	if research_done.has("short_hops"):
		c *= GameData.SHORT_HOP_CARGO_MULT
	return c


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
	for ore in GameData.GATHER_JOBS:
		var req: String = GameData.GATHER_JOBS[ore]
		if req == "" or research_done.has(req):
			jobs.append("gather:" + ore)
	jobs.append("sell:mix")
	for item in GameData.ITEMS:
		var it: Dictionary = GameData.ITEMS[item]
		if it.sellable and (inv(item) > 0 or stats_made.has(item)):
			jobs.append("sell:" + item)
	return jobs


func job_label(job: String) -> String:
	var parts := job.split(":")
	if parts[0] == "gather":
		return "MINE " + String(GameData.ITEMS[parts[1]].short).to_upper()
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
func plan_sell_load(job: String) -> Dictionary:
	var cap := cargo_capacity()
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
		var ore := parts[1]
		var req: String = GameData.GATHER_JOBS.get(ore, "x")
		if req != "" and not research_done.has(req):
			return false
		load[ore] = floori(cargo_capacity() / GameData.ITEMS[ore].size)
	else:
		load = plan_sell_load(d.job)
		if load.is_empty():
			return false
		for item in load:
			_add(item, -load[item])
	d.load = load
	d.active = true
	d.returned = false
	d.start = at
	d.duration = flight_time_s()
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
	else:
		var earned := 0.0
		for item in d.load:
			earned += _sale_value(item, d.load[item], true)
			stats_sold[item] = stats_sold.get(item, 0) + d.load[item]
		credits += earned
		stats_credits_earned += earned
		result = {"sold": d.load.duplicate(), "credits": earned}
	stats_trips += 1
	if index == GameData.DUCK_DRONE_INDEX and not has_duck:
		has_duck = true
		result["duck"] = true
		duck_found.emit()
	d.load = {}
	d.active = false
	d.returned = false
	return result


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
	return maxf(0.0, research_active.start + research_active.duration - _now())


# ==========================================================================
# Offline report
# ==========================================================================
func _snapshot() -> Dictionary:
	return {"credits": credits, "made": stats_made.duplicate(), "trips": stats_trips,
		"research": research_done.size(), "returned": _docked_returned(), "duck": has_duck}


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
		"has_duck": has_duck,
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
	_last_sim_unix = _now()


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
