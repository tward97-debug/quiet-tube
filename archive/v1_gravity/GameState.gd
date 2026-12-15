extends Node
## GameState — autoload singleton (Project Settings > Autoload, name "GameState").
##
## The single source of truth for the simulation. Everything time-based is
## driven by the wall clock (Time.get_unix_time_from_system()), NOT by frame
## delta, so the exact same code path handles:
##   * live play (a few ms elapsed per frame),
##   * the app being backgrounded on Android (process paused, then resumed),
##   * a cold start after the app was closed for hours or days.
##
## Systems:
##   * Drone runs   — 600 s base real-time timer, yields locked in at dispatch.
##   * Upgrades     — Cargo Capacity and Flight Time, bought with Scrap.
##   * Propulsion   — Ice -> Hydrogen (1:1), each Hydrogen burned = +25 km.
##   * Gravity      — continuous drain on Distance; Home well below 25,000 km,
##                    second (populated) planet's well beyond it.
##   * Persistence  — user://save_data.json, written atomically.
##
## Distance model: Distance is the ship's separation (km) from home, measured
## along its drift path. Both wells reel the ship back toward populated space,
## so in both zones gravity SUBTRACTS from Distance. Below 25,000 km the home
## planet pulls you back down toward the 1,000 km orbital floor. Beyond
## 25,000 km the second planet's well captures the ship and draws it in toward
## its own populated orbit, so the player must keep burning to stay clear.

# --------------------------------------------------------------------------
# Signals
# --------------------------------------------------------------------------
## Scrap / Ice / Hydrogen totals changed.
signal resources_changed
## Drone dispatched, became ready, or was collected.
signal drone_changed
## Cargo or Flight Time level changed.
signal upgrades_changed
## The dominant gravity well changed (Zone.HOME <-> Zone.SECOND_PLANET).
signal gravity_zone_changed(zone: int)
## Emitted after catching up a long gap (app resumed after > threshold).
## See _build_offline_report() for the dictionary keys.
signal offline_progress(report: Dictionary)

# --------------------------------------------------------------------------
# Tuning constants
# --------------------------------------------------------------------------
const SAVE_PATH := "user://save_data.json"
const SAVE_TMP_PATH := "user://save_data.json.tmp"
const SAVE_VERSION := 1

# --- Drone runs ---
const DRONE_BASE_DURATION_S := 600.0        ## 10 real-time minutes.
const FLIGHT_TIME_BONUS_S := 120.0          ## +2 min per Flight Time level above 1.
const BASE_SCRAP_HAUL := 20                 ## Scrap per run at Cargo L1.
const BASE_ICE_HAUL := 24                   ## Ice per run at Cargo L1 / Flight L1.
const CARGO_BONUS_PER_LEVEL := 0.25         ## +25% haul (Scrap and Ice) per level.
const FLIGHT_ICE_BONUS_PER_LEVEL := 0.40    ## +40% Ice yield per Flight Time level.

# --- Upgrade costs: floor(base * growth^(L-1)), L = current level ---
const CARGO_COST_BASE := 50.0
const CARGO_COST_GROWTH := 1.45
const FLIGHT_COST_BASE := 80.0
const FLIGHT_COST_GROWTH := 1.60

# --- Propulsion ---
const ICE_PER_HYDROGEN := 1                 ## 1 Ice -> 1 Hydrogen.
const KM_PER_HYDROGEN := 25.0               ## 1 Hydrogen burned = +25 km.

# --- Gravity ---
enum Zone { HOME, SECOND_PLANET }
const ORBITAL_FLOOR_KM := 1000.0            ## Can never fall below this.
const ZONE_BOUNDARY_KM := 25000.0           ## Home well ends / second well begins.
const HOME_BASE_PULL_KMS := 0.25            ## Pull at the orbital floor.
const HOME_TAPER := 0.40                    ## Home pull is 40% weaker at the boundary (0.25 -> 0.15).
const SECOND_BASE_PULL_KMS := 0.35          ## Pull just past the boundary.
const SECOND_FALLOFF_EXP := 0.5             ## Pull ~ (boundary / d)^0.5 — weakens slowly as you push out.
## Gravity is cross-faded over +/- this many km around the boundary so the
## pull never jumps discontinuously (keeps integration stable and the gauge sane).
const HANDOVER_BAND_KM := 500.0

const HOME_WELL_NAME := "Home Orbit"
const SECOND_WELL_NAME := "Tallis (populated)"

# --- Simulation housekeeping ---
const SIM_STEP_S := 60.0                    ## Max integration step for offline catch-up.
const MAX_SIM_STEPS := 20000                ## Upper bound on catch-up cost (any gap length).
const OFFLINE_REPORT_THRESHOLD_S := 60.0    ## Gaps longer than this produce a report.
const AUTOSAVE_INTERVAL_S := 10.0

# --------------------------------------------------------------------------
# Persistent state
# --------------------------------------------------------------------------
var scrap: int = 0
var ice: int = 0
var hydrogen: int = 0
var distance_km: float = ORBITAL_FLOOR_KM

var cargo_level: int = 1
var flight_level: int = 1

var drone_active: bool = false
var drone_start_unix: float = 0.0
var drone_duration_s: float = DRONE_BASE_DURATION_S  ## Locked in at dispatch.
var drone_pending_scrap: int = 0                     ## Locked in at dispatch.
var drone_pending_ice: int = 0                       ## Locked in at dispatch.

# Lifetime stats (flavour for the UI; also handy for balancing).
var stat_runs_completed: int = 0
var stat_km_burned: float = 0.0
var stat_km_lost_to_gravity: float = 0.0

# --------------------------------------------------------------------------
# Runtime-only state
# --------------------------------------------------------------------------
var current_zone: int = Zone.HOME
var _last_sim_unix: float = 0.0       ## Wall-clock time the simulation is caught up to.
var _autosave_timer: float = 0.0
var _drone_ready_announced: bool = false
var _pending_offline_report: Dictionary = {}


# ==========================================================================
# Lifecycle
# ==========================================================================
func _ready() -> void:
	# Keep simulating while the tree is paused (e.g. a pause menu).
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_game()
	# Cold-start catch-up: from the saved timestamp to right now.
	_tick()


func _process(delta: float) -> void:
	_tick()

	_autosave_timer += delta
	if _autosave_timer >= AUTOSAVE_INTERVAL_S:
		_autosave_timer = 0.0
		save_game()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, \
		NOTIFICATION_APPLICATION_FOCUS_OUT, \
		NOTIFICATION_WM_CLOSE_REQUEST:
			# Android may kill a paused app without warning: bring the sim up to
			# date and persist immediately so the next launch resumes correctly.
			_tick()
			save_game()
		NOTIFICATION_APPLICATION_RESUMED:
			# _process would catch up on the next frame anyway; doing it now means
			# the first rendered frame already shows the correct numbers.
			_tick()


# ==========================================================================
# Core simulation tick (live AND offline)
# ==========================================================================
## Advances the simulation from _last_sim_unix to "now". Gaps longer than
## OFFLINE_REPORT_THRESHOLD_S (cold start, Android resume) also store and emit
## a "while you were away" report; the cabin reads the cold-start one via
## consume_offline_report() because it is not in the tree yet at that point.
func _tick() -> void:
	var now := _now()
	var elapsed := now - _last_sim_unix

	if elapsed < 0.0:
		# System clock moved backwards (timezone/manual change/clock cheat).
		# Never simulate negative time; just re-anchor.
		_last_sim_unix = now
		_clamp_drone_to_clock(now)
		return

	if elapsed >= OFFLINE_REPORT_THRESHOLD_S:
		var before_distance := distance_km
		var before_zone := current_zone
		_advance_gravity(elapsed)
		_last_sim_unix = now
		_pending_offline_report = _build_offline_report(elapsed, before_distance, before_zone)
		offline_progress.emit(_pending_offline_report)
		save_game()
	else:
		_advance_gravity(elapsed)
		_last_sim_unix = now

	# Fire drone_changed exactly once when a run finishes (live or offline).
	if drone_active and not _drone_ready_announced and is_drone_ready():
		_drone_ready_announced = true
		drone_changed.emit()


## Integrates dDistance/dt = -pull(Distance) over `seconds`.
## Uses the midpoint method (RK2) with steps of at most SIM_STEP_S; for very
## long gaps the step count is capped and each step grows instead, so a month
## offline costs the same bounded work as a few hours. The pull changes slowly
## with distance, so RK2 is accurate to well under 1 km even with big steps.
func _advance_gravity(seconds: float) -> void:
	if seconds <= 0.0:
		return
	var steps := clampi(ceili(seconds / SIM_STEP_S), 1, MAX_SIM_STEPS)
	var h := seconds / float(steps)
	var start_distance := distance_km

	for i in steps:
		if distance_km <= ORBITAL_FLOOR_KM:
			distance_km = ORBITAL_FLOOR_KM
			break  # Resting on the floor: nothing more can happen.
		var k1 := get_gravity_pull(distance_km)
		var k2 := get_gravity_pull(distance_km - k1 * h * 0.5)
		distance_km = maxf(distance_km - k2 * h, ORBITAL_FLOOR_KM)

	stat_km_lost_to_gravity += start_distance - distance_km
	_update_zone()


# ==========================================================================
# Gravity model
# ==========================================================================
## Magnitude of the inward pull (km/s) at a given distance. Always >= 0 and
## always applied as a DECREASE of distance (both wells pull you back toward
## populated space).
func get_gravity_pull(d: float) -> float:
	var home := _home_pull(d)
	var second := _second_pull(d)
	var lo := ZONE_BOUNDARY_KM - HANDOVER_BAND_KM
	var hi := ZONE_BOUNDARY_KM + HANDOVER_BAND_KM
	if d <= lo:
		return home
	if d >= hi:
		return second
	# Smooth hand-over between the two wells around 25,000 km.
	return lerpf(home, second, smoothstep(lo, hi, d))


## Zone 1: 0.25 km/s at the floor, tapering linearly to 0.15 km/s at 25,000 km.
func _home_pull(d: float) -> float:
	var t := clampf((d - ORBITAL_FLOOR_KM) / (ZONE_BOUNDARY_KM - ORBITAL_FLOOR_KM), 0.0, 1.0)
	return HOME_BASE_PULL_KMS * (1.0 - HOME_TAPER * t)


## Zone 2: 0.35 km/s at the boundary, weakening as (boundary / d)^0.5.
func _second_pull(d: float) -> float:
	return SECOND_BASE_PULL_KMS * pow(ZONE_BOUNDARY_KM / maxf(d, ZONE_BOUNDARY_KM), SECOND_FALLOFF_EXP)


func get_zone_for_distance(d: float) -> int:
	return Zone.SECOND_PLANET if d > ZONE_BOUNDARY_KM else Zone.HOME


func get_active_well_name() -> String:
	return SECOND_WELL_NAME if current_zone == Zone.SECOND_PLANET else HOME_WELL_NAME


func get_current_pull() -> float:
	return get_gravity_pull(distance_km)


## Seconds until the ship drifts down to the floor (Zone 1) or back across the
## 25,000 km boundary (Zone 2) if the player does nothing. Integrated with the
## same pull curve, coarse but plenty for a "time to impact" readout.
func estimate_seconds_until_drift_target() -> float:
	var target := ZONE_BOUNDARY_KM if current_zone == Zone.SECOND_PLANET else ORBITAL_FLOOR_KM
	if distance_km <= target + 0.01:
		return 0.0
	var d := distance_km
	var t := 0.0
	var dd := maxf((d - target) / 200.0, 1.0)  # 200 slices
	while d > target:
		t += dd / maxf(get_gravity_pull(d), 0.0001)
		d -= dd
	return t


func _update_zone() -> void:
	var z := get_zone_for_distance(distance_km)
	if z != current_zone:
		current_zone = z
		gravity_zone_changed.emit(z)


# ==========================================================================
# Drone runs
# ==========================================================================
func get_flight_duration_s() -> float:
	return DRONE_BASE_DURATION_S + FLIGHT_TIME_BONUS_S * float(flight_level - 1)


func get_cargo_multiplier() -> float:
	return 1.0 + CARGO_BONUS_PER_LEVEL * float(cargo_level - 1)


func get_ice_yield_multiplier() -> float:
	return 1.0 + FLIGHT_ICE_BONUS_PER_LEVEL * float(flight_level - 1)


## Scrap a run dispatched right now would return.
func get_scrap_haul() -> int:
	return roundi(BASE_SCRAP_HAUL * get_cargo_multiplier())


## Ice a run dispatched right now would return (Cargo and Flight bonuses stack).
func get_ice_haul() -> int:
	return roundi(BASE_ICE_HAUL * get_cargo_multiplier() * get_ice_yield_multiplier())


func can_dispatch_drone() -> bool:
	return not drone_active


## Launches a run. Duration and yields are locked in now, so upgrading
## mid-flight never changes a run already underway.
func dispatch_drone() -> bool:
	if not can_dispatch_drone():
		return false
	drone_active = true
	drone_start_unix = _now()
	drone_duration_s = get_flight_duration_s()
	drone_pending_scrap = get_scrap_haul()
	drone_pending_ice = get_ice_haul()
	_drone_ready_announced = false
	save_game()
	drone_changed.emit()
	return true


func get_drone_remaining_s() -> float:
	if not drone_active:
		return 0.0
	return maxf(0.0, drone_start_unix + drone_duration_s - _now())


## 0..1 progress of the current run (0 when idle).
func get_drone_progress() -> float:
	if not drone_active or drone_duration_s <= 0.0:
		return 0.0
	return clampf(1.0 - get_drone_remaining_s() / drone_duration_s, 0.0, 1.0)


func is_drone_ready() -> bool:
	return drone_active and get_drone_remaining_s() <= 0.0


## Collects a finished run. Returns {"scrap": int, "ice": int}, or {} if the
## drone is not back yet.
func collect_drone() -> Dictionary:
	if not is_drone_ready():
		return {}
	var haul := {"scrap": drone_pending_scrap, "ice": drone_pending_ice}
	scrap += drone_pending_scrap
	ice += drone_pending_ice
	stat_runs_completed += 1
	drone_active = false
	drone_pending_scrap = 0
	drone_pending_ice = 0
	_drone_ready_announced = false
	save_game()
	resources_changed.emit()
	drone_changed.emit()
	return haul


## If the clock went backwards, a run could appear to have started in the
## future (and so take longer than its duration). Clamp it.
func _clamp_drone_to_clock(now: float) -> void:
	if drone_active and drone_start_unix > now:
		drone_start_unix = now


# ==========================================================================
# Upgrades
# ==========================================================================
## Cost to go from the CURRENT level L to L+1: floor(50 * 1.45^(L-1)).
func get_cargo_upgrade_cost() -> int:
	return _cost(CARGO_COST_BASE, CARGO_COST_GROWTH, cargo_level)


## Cost to go from the CURRENT level L to L+1: floor(80 * 1.60^(L-1)).
func get_flight_upgrade_cost() -> int:
	return _cost(FLIGHT_COST_BASE, FLIGHT_COST_GROWTH, flight_level)


func _cost(base: float, growth: float, level: int) -> int:
	# Tiny epsilon so values like 80*1.6 = 127.99999... floor to 128 as intended.
	return floori(base * pow(growth, float(level - 1)) + 1e-6)


func can_upgrade_cargo() -> bool:
	return scrap >= get_cargo_upgrade_cost()


func can_upgrade_flight() -> bool:
	return scrap >= get_flight_upgrade_cost()


func upgrade_cargo() -> bool:
	var cost := get_cargo_upgrade_cost()
	if scrap < cost:
		return false
	scrap -= cost
	cargo_level += 1
	save_game()
	resources_changed.emit()
	upgrades_changed.emit()
	return true


func upgrade_flight() -> bool:
	var cost := get_flight_upgrade_cost()
	if scrap < cost:
		return false
	scrap -= cost
	flight_level += 1
	save_game()
	resources_changed.emit()
	upgrades_changed.emit()
	return true


# ==========================================================================
# Propulsion: Ice -> Hydrogen -> Distance
# ==========================================================================
## Electrolyses up to `amount` Hydrogen worth of Ice (1:1). Pass -1 for "all".
## Returns how much Hydrogen was produced.
func convert_ice_to_hydrogen(amount: int = -1) -> int:
	var possible := ice / ICE_PER_HYDROGEN
	var n := possible if amount < 0 else mini(amount, possible)
	if n <= 0:
		return 0
	ice -= n * ICE_PER_HYDROGEN
	hydrogen += n
	save_game()
	resources_changed.emit()
	return n


## Burns up to `amount` Hydrogen (-1 = all). Each unit adds +25 km.
## Returns the km gained.
func burn_hydrogen(amount: int = -1) -> float:
	var n := hydrogen if amount < 0 else mini(amount, hydrogen)
	if n <= 0:
		return 0.0
	# Settle gravity up to this instant first so the burn lands on the
	# correct, up-to-date distance.
	_tick()
	hydrogen -= n
	var km := float(n) * KM_PER_HYDROGEN
	distance_km += km
	stat_km_burned += km
	_update_zone()
	save_game()
	resources_changed.emit()
	return km


# ==========================================================================
# Offline report
# ==========================================================================
func _build_offline_report(elapsed: float, before_distance: float, before_zone: int) -> Dictionary:
	return {
		"elapsed_s": elapsed,
		"distance_before_km": before_distance,
		"distance_after_km": distance_km,
		"km_lost": before_distance - distance_km,
		"zone_before": before_zone,
		"zone_after": current_zone,
		"hit_floor": distance_km <= ORBITAL_FLOOR_KM + 0.001,
		"drone_ready": is_drone_ready(),
	}


## The UI calls this once on load to show the "while you were away" panel.
## Returns {} if there is nothing to report. Clears the stored report.
func consume_offline_report() -> Dictionary:
	var r := _pending_offline_report
	_pending_offline_report = {}
	return r


# ==========================================================================
# Persistence
# ==========================================================================
func save_game() -> void:
	var data := {
		"version": SAVE_VERSION,
		"last_unix": _last_sim_unix,
		"scrap": scrap,
		"ice": ice,
		"hydrogen": hydrogen,
		"distance_km": distance_km,
		"cargo_level": cargo_level,
		"flight_level": flight_level,
		"drone": {
			"active": drone_active,
			"start_unix": drone_start_unix,
			"duration_s": drone_duration_s,
			"pending_scrap": drone_pending_scrap,
			"pending_ice": drone_pending_ice,
		},
		"stats": {
			"runs_completed": stat_runs_completed,
			"km_burned": stat_km_burned,
			"km_lost_to_gravity": stat_km_lost_to_gravity,
		},
	}
	# Atomic write: write a temp file, then rename over the real one, so a
	# kill mid-write (common on Android) can never leave a corrupt save.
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
	var err := dir.rename(SAVE_TMP_PATH.get_file(), SAVE_PATH.get_file())
	if err != OK:
		push_error("GameState: save rename failed (%s)" % error_string(err))


func load_game() -> void:
	_last_sim_unix = _now()  # Default for a brand-new game: no offline time.

	var path := SAVE_PATH
	if not FileAccess.file_exists(path):
		# A crash between remove() and rename() leaves only the temp file.
		if FileAccess.file_exists(SAVE_TMP_PATH):
			path = SAVE_TMP_PATH
		else:
			_update_zone()
			return

	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("GameState: save file unreadable, starting fresh.")
		_update_zone()
		return
	var d: Dictionary = parsed

	# JSON numbers come back as float: cast explicitly. Missing keys fall back
	# to defaults so older save versions still load.
	scrap = int(d.get("scrap", 0))
	ice = int(d.get("ice", 0))
	hydrogen = int(d.get("hydrogen", 0))
	distance_km = maxf(float(d.get("distance_km", ORBITAL_FLOOR_KM)), ORBITAL_FLOOR_KM)
	cargo_level = maxi(int(d.get("cargo_level", 1)), 1)
	flight_level = maxi(int(d.get("flight_level", 1)), 1)

	var drone: Dictionary = d.get("drone", {})
	drone_active = bool(drone.get("active", false))
	drone_start_unix = float(drone.get("start_unix", 0.0))
	drone_duration_s = float(drone.get("duration_s", DRONE_BASE_DURATION_S))
	drone_pending_scrap = int(drone.get("pending_scrap", 0))
	drone_pending_ice = int(drone.get("pending_ice", 0))

	var stats: Dictionary = d.get("stats", {})
	stat_runs_completed = int(stats.get("runs_completed", 0))
	stat_km_burned = float(stats.get("km_burned", 0.0))
	stat_km_lost_to_gravity = float(stats.get("km_lost_to_gravity", 0.0))

	var saved_unix := float(d.get("last_unix", 0.0))
	var now := _now()
	if saved_unix > 0.0 and saved_unix <= now:
		_last_sim_unix = saved_unix  # _tick() will simulate the gap.
	_clamp_drone_to_clock(now)
	current_zone = get_zone_for_distance(distance_km)


## Wipes progress (debug / settings menu).
func reset_save() -> void:
	scrap = 0
	ice = 0
	hydrogen = 0
	distance_km = ORBITAL_FLOOR_KM
	cargo_level = 1
	flight_level = 1
	drone_active = false
	drone_pending_scrap = 0
	drone_pending_ice = 0
	stat_runs_completed = 0
	stat_km_burned = 0.0
	stat_km_lost_to_gravity = 0.0
	_last_sim_unix = _now()
	_update_zone()
	save_game()
	resources_changed.emit()
	drone_changed.emit()
	upgrades_changed.emit()


## Debug helper: pretend the app was closed for `seconds`. Rewinds every stored
## timestamp, then runs the normal catch-up path — exactly what a real offline
## gap does. Handy for testing from a debug button or the remote debugger.
func debug_skip_time(seconds: float) -> void:
	_last_sim_unix -= seconds
	if drone_active:
		drone_start_unix -= seconds
	_tick()


# ==========================================================================
# Helpers
# ==========================================================================
func _now() -> float:
	return Time.get_unix_time_from_system()


## 12345678 -> "12,345,678"
static func format_int(value: int) -> String:
	var s := str(absi(value))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if value < 0 else "") + s + out


## 754 -> "12:34", 4000 -> "1:06:40"
static func format_duration(seconds: float) -> String:
	var total := maxi(ceili(seconds), 0)
	var h := total / 3600
	var m := (total % 3600) / 60
	var s := total % 60
	if h > 0:
		return "%d:%02d:%02d" % [h, m, s]
	return "%02d:%02d" % [m, s]
