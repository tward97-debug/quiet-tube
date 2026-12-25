extends Node3D
## Cabin root: wires the camera to the screen-space HUD, shows the
## "while you were away" report, blinks the status LED, and handles Android
## Back when seated (quit).

@onready var camera: SeatedCamera = %SeatedCamera
@onready var back_button: Button = %BackButton
@onready var report_panel: PanelContainer = %OfflineReport
@onready var report_label: Label = %OfflineReportLabel
@onready var hint_label: Label = %HintLabel
@onready var blink_led: MeshInstance3D = %BlinkLed
@onready var duck: Node3D = %RubberDuck
@onready var assembler: Node3D = %Assembler
@onready var dispenser: CigDispenser = %CigDispenser
@onready var smoke_break: SmokeBreak = %SmokeBreak

var _report_tween: Tween


func _ready() -> void:
	back_button.visible = false
	back_button.pressed.connect(camera.zoom_out)
	camera.focus_changed.connect(_on_focus_changed)

	report_panel.visible = false
	report_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameState.offline_progress.connect(_show_report)
	var cold_start := GameState.consume_offline_report()
	if not cold_start.is_empty():
		_show_report(cold_start)

	# Fade the control hint after a few seconds.
	var t := create_tween()
	t.tween_interval(6.0)
	t.tween_property(hint_label, "modulate:a", 0.0, 1.5)

	_start_led_blink()

	duck.visible = GameState.has_duck
	GameState.duck_found.connect(_on_duck_found)
	GameState.trophy_found.connect(_on_trophy_found)

	assembler.visible = GameState.machines.has("assembler")
	dispenser.set_owned(GameState.machines.has("dispenser"))
	GameState.machine_unlocked.connect(_on_machine_unlocked)
	GameState.crafted.connect(_on_crafted)
	GameState.contract_completed.connect(_on_contract_completed)
	dispenser.used.connect(smoke_break.play)


func _notification(what: int) -> void:
	# Seated + Android Back = leave the game (we disabled auto-quit so that
	# Back can zoom out of a monitor first). GameState saves on close.
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and camera and camera.state == SeatedCamera.State.SEATED:
		GameState.save_game()
		get_tree().quit()


func _on_focus_changed(monitor: CabinMonitor) -> void:
	back_button.visible = monitor != null
	if monitor:
		hint_label.modulate.a = 0.0


func _on_machine_unlocked(id: String) -> void:
	var node: Node3D = assembler if id == "assembler" else dispenser
	if id == "dispenser":
		dispenser.set_owned(true)
	node.visible = true
	_pop_in(node)
	if id == "assembler":
		_show_text("The Assembler has been installed behind you, under the port window.\nPARTS and SYSTEMS are open on the Fabricator.")
	else:
		_show_text("Captain Oduya's cigarette machine is bolted to the worktop behind you.\nTap it for a smoke break.")


func _on_crafted(rid: String, _n: int) -> void:
	if GameData.RECIPES[rid].get("machine", "") == "assembler":
		assembler.work()


func _on_contract_completed(c: Dictionary) -> void:
	if not c.story:
		_show_text("%s: order complete.\n+%s cr" % [c.client, GameState.format_int(int(c.credits))])


func _pop_in(node: Node3D) -> void:
	var final_scale := node.scale
	node.scale = final_scale * 0.01
	create_tween().tween_property(node, "scale", final_scale, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_duck_found() -> void:
	var final_scale := duck.scale
	duck.visible = true
	duck.scale = final_scale * 0.01
	var t := create_tween()
	t.tween_property(duck, "scale", final_scale, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	# If this happened during an offline catch-up, the report that follows replaces this text.
	_show_text("Drone 3 came home with... a small rubber duck.\nIt's on the shelf now.")


func _on_trophy_found(id: String) -> void:
	var c: Dictionary = GameData.COLLECTABLES[id]
	_show_text("RARE FIND: %s\n%s\n(%d of %d on the shelves)" % [String(c.name).to_upper(), c.text,
		GameState.trophies.size(), GameData.COLLECTABLES.size()])


func _show_report(r: Dictionary) -> void:
	var lines: PackedStringArray = []
	lines.append("AWAY FOR %s" % GameState.format_duration(r.elapsed_s))
	if r.credits >= 1.0:
		lines.append("Drones sold goods: +%s cr" % GameState.format_int(roundi(r.credits)))
	if r.trips > 0:
		lines.append("Drone trips completed: %d" % r.trips)
	var made: PackedStringArray = []
	for item in r.made:
		made.append("%s %s" % [GameState.format_int(r.made[item]), GameData.ITEMS[item].short])
	if not made.is_empty():
		lines.append("Fabricated: " + ", ".join(made))
	if r.research > 0:
		lines.append("AI core finished %d project%s" % [r.research, "" if r.research == 1 else "s"])
	if r.get("duck", false):
		lines.append("Drone 3 brought back... a rubber duck? It's on the shelf.")
	for t in r.get("trophies", []):
		lines.append("Rare find: %s. It's on the shelf." % GameData.COLLECTABLES[t].name)
	if r.drones_waiting > 0:
		lines.append("%d drone%s waiting in the bay" % [r.drones_waiting, "" if r.drones_waiting == 1 else "s"])
	_show_text("\n".join(lines))


func _show_text(text: String) -> void:
	report_label.text = text
	report_panel.visible = true
	report_panel.modulate.a = 1.0
	if _report_tween and _report_tween.is_valid():
		_report_tween.kill()
	_report_tween = create_tween()
	_report_tween.tween_interval(7.0)
	_report_tween.tween_property(report_panel, "modulate:a", 0.0, 1.2)
	_report_tween.tween_callback(func() -> void: report_panel.visible = false)


## Slow heartbeat on one status LED — the only "motion" in a still cabin.
func _start_led_blink() -> void:
	var mat := blink_led.get_active_material(0)
	if mat == null:
		return
	mat = mat.duplicate() as StandardMaterial3D
	blink_led.material_override = mat
	var t := create_tween().set_loops()
	t.tween_property(mat, "emission_energy_multiplier", 3.0, 0.15)
	t.tween_property(mat, "emission_energy_multiplier", 0.1, 0.6)
	t.tween_interval(2.2)
