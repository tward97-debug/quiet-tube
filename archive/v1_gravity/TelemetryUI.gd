extends Control
## Telemetry & Gravity screen. Lives inside the TelemetryMonitor's SubViewport.
## Glanceable readouts (distance, pull, active well) plus the propulsion
## controls: electrolyse Ice into Hydrogen, then burn Hydrogen for distance.

const WARN_COLOR := Color(1.0, 0.55, 0.3)
const OK_COLOR := Color(0.55, 1.0, 0.75)

@onready var distance_label: Label = %DistanceLabel
@onready var pull_label: Label = %PullLabel
@onready var well_label: Label = %WellLabel
@onready var drift_label: Label = %DriftLabel
@onready var well_bar: ProgressBar = %WellBar
@onready var fuel_label: Label = %FuelLabel
@onready var electrolyze_button: Button = %ElectrolyzeButton
@onready var electrolyze_all_button: Button = %ElectrolyzeAllButton
@onready var burn_button: Button = %BurnButton
@onready var burn_all_button: Button = %BurnAllButton

var _refresh_accum: float = 0.0


func _ready() -> void:
	electrolyze_button.pressed.connect(func() -> void: GameState.convert_ice_to_hydrogen(10))
	electrolyze_all_button.pressed.connect(func() -> void: GameState.convert_ice_to_hydrogen(-1))
	burn_button.pressed.connect(func() -> void: GameState.burn_hydrogen(10))
	burn_all_button.pressed.connect(func() -> void: GameState.burn_hydrogen(-1))
	GameState.resources_changed.connect(_refresh_fuel)
	GameState.gravity_zone_changed.connect(func(_z: int) -> void: _refresh_live())
	_refresh_fuel()
	_refresh_live()


func _process(delta: float) -> void:
	# Distance drains continuously; ~6 Hz keeps the last digit visibly ticking.
	_refresh_accum += delta
	if _refresh_accum >= 0.16:
		_refresh_accum = 0.0
		_refresh_live()


func _refresh_live() -> void:
	var d := GameState.distance_km
	distance_label.text = "DISTANCE   %s km" % GameState.format_int(roundi(d))
	pull_label.text = "GRAVITY PULL   -%.3f km/s" % GameState.get_current_pull()

	var in_second := GameState.current_zone == GameState.Zone.SECOND_PLANET
	well_label.text = "WELL   %s" % GameState.get_active_well_name().to_upper()
	well_label.modulate = WARN_COLOR if in_second else OK_COLOR

	var eta := GameState.estimate_seconds_until_drift_target()
	if d <= GameState.ORBITAL_FLOOR_KM + 0.5:
		drift_label.text = "Parked at %s km orbital floor" % GameState.format_int(int(GameState.ORBITAL_FLOOR_KM))
	elif in_second:
		drift_label.text = "Falls back past 25,000 km in %s" % GameState.format_duration(eta)
	else:
		drift_label.text = "%s km to well edge / floor in %s" % [
			GameState.format_int(roundi(GameState.ZONE_BOUNDARY_KM - d)),
			GameState.format_duration(eta)]

	# Bar: floor..boundary fills the first half, boundary..2x boundary the second.
	var b := GameState.ZONE_BOUNDARY_KM
	var f := GameState.ORBITAL_FLOOR_KM
	if d <= b:
		well_bar.value = 0.5 * (d - f) / (b - f)
	else:
		well_bar.value = 0.5 + 0.5 * clampf((d - b) / b, 0.0, 1.0)


func _refresh_fuel() -> void:
	fuel_label.text = "ICE %s     H2 %s   (+%s km)" % [
		GameState.format_int(GameState.ice),
		GameState.format_int(GameState.hydrogen),
		GameState.format_int(roundi(GameState.hydrogen * GameState.KM_PER_HYDROGEN))]
	electrolyze_button.disabled = GameState.ice <= 0
	electrolyze_all_button.disabled = GameState.ice <= 0
	burn_button.disabled = GameState.hydrogen <= 0
	burn_all_button.disabled = GameState.hydrogen <= 0
