extends Control
## Drone Dispatch & Upgrade screen. Lives inside the DroneMonitor's SubViewport.
## Pure view/controller: all rules live in GameState.

@onready var scrap_label: Label = %ScrapLabel
@onready var ice_label: Label = %IceLabel
@onready var status_label: Label = %StatusLabel
@onready var progress: ProgressBar = %RunProgress
@onready var dispatch_button: Button = %DispatchButton
@onready var cargo_label: Label = %CargoLabel
@onready var cargo_button: Button = %CargoButton
@onready var flight_label: Label = %FlightLabel
@onready var flight_button: Button = %FlightButton
@onready var log_label: Label = %LogLabel

var _refresh_accum: float = 0.0


func _ready() -> void:
	dispatch_button.pressed.connect(_on_dispatch_pressed)
	cargo_button.pressed.connect(func() -> void:
		if GameState.upgrade_cargo():
			_log("Cargo bay expanded to L%d." % GameState.cargo_level))
	flight_button.pressed.connect(func() -> void:
		if GameState.upgrade_flight():
			_log("Fuel cells extended to L%d." % GameState.flight_level))

	GameState.resources_changed.connect(_refresh)
	GameState.drone_changed.connect(_refresh)
	GameState.upgrades_changed.connect(_refresh)
	_refresh()


func _process(delta: float) -> void:
	# The countdown is the only thing that changes on its own; 4 Hz is plenty.
	_refresh_accum += delta
	if _refresh_accum >= 0.25:
		_refresh_accum = 0.0
		_refresh_drone()


func _on_dispatch_pressed() -> void:
	if GameState.is_drone_ready():
		var haul := GameState.collect_drone()
		if not haul.is_empty():
			_log("Drone docked: +%d scrap, +%d ice." % [haul.scrap, haul.ice])
	elif GameState.can_dispatch_drone():
		GameState.dispatch_drone()
		_log("Drone away. Bay doors sealed.")


func _refresh() -> void:
	scrap_label.text = "SCRAP  %s" % GameState.format_int(GameState.scrap)
	ice_label.text = "ICE  %s" % GameState.format_int(GameState.ice)

	var cargo_cost := GameState.get_cargo_upgrade_cost()
	cargo_label.text = "CARGO CAPACITY  L%d\nHaul x%.2f" % [
		GameState.cargo_level, GameState.get_cargo_multiplier()]
	cargo_button.text = "UPGRADE  %s" % GameState.format_int(cargo_cost)
	cargo_button.disabled = not GameState.can_upgrade_cargo()

	var flight_cost := GameState.get_flight_upgrade_cost()
	flight_label.text = "FLIGHT TIME  L%d\n%s run, ice x%.2f" % [
		GameState.flight_level,
		GameState.format_duration(GameState.get_flight_duration_s()),
		GameState.get_ice_yield_multiplier()]
	flight_button.text = "UPGRADE  %s" % GameState.format_int(flight_cost)
	flight_button.disabled = not GameState.can_upgrade_flight()

	_refresh_drone()


func _refresh_drone() -> void:
	if GameState.is_drone_ready():
		status_label.text = "DRONE DOCKED  +%d scrap / +%d ice" % [
			GameState.drone_pending_scrap, GameState.drone_pending_ice]
		progress.value = 1.0
		dispatch_button.text = "COLLECT HAUL"
		dispatch_button.disabled = false
	elif GameState.drone_active:
		status_label.text = "DRONE OUT  %s remaining" % GameState.format_duration(GameState.get_drone_remaining_s())
		progress.value = GameState.get_drone_progress()
		dispatch_button.text = "IN FLIGHT..."
		dispatch_button.disabled = true
	else:
		status_label.text = "BAY READY  next run: %s, +%d scrap / +%d ice" % [
			GameState.format_duration(GameState.get_flight_duration_s()),
			GameState.get_scrap_haul(), GameState.get_ice_haul()]
		progress.value = 0.0
		dispatch_button.text = "DISPATCH DRONE"
		dispatch_button.disabled = false


func _log(msg: String) -> void:
	log_label.text = "> " + msg
