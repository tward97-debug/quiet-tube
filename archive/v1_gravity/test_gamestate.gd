extends SceneTree
func _initialize() -> void:
	var GS = load("res://scripts/GameState.gd")
	var g = GS.new()
	root.add_child(g)   # runs _ready -> load_game
	g.reset_save()
	var ok := true
	var cargo := []; var flight := []
	for L in range(1, 7):
		g.cargo_level = L; g.flight_level = L
		cargo.append(g.get_cargo_upgrade_cost()); flight.append(g.get_flight_upgrade_cost())
	print("cargo costs ", cargo, "  expected [50, 72, 105, 152, 221, 320]")
	print("flight costs ", flight, " expected [80, 128, 204, 327, 524, 838]")
	g.cargo_level = 1; g.flight_level = 1
	print("L1 haul scrap/ice ", g.get_scrap_haul(), "/", g.get_ice_haul(), " dur ", g.get_flight_duration_s())
	g.cargo_level = 3; g.flight_level = 3
	print("C3/F3 haul scrap/ice ", g.get_scrap_haul(), "/", g.get_ice_haul(), " dur ", g.get_flight_duration_s(), " (exp 30 / 24*1.5*1.8=65 / 840)")
	g.cargo_level = 1; g.flight_level = 1
	# pull curve
	for d in [1000.0, 13000.0, 24000.0, 24500.0, 25000.0, 25500.0, 26000.0, 50000.0, 100000.0]:
		print("pull(%d) = %.4f zone %d" % [d, g.get_gravity_pull(d), g.get_zone_for_distance(d)])
	# drone + offline
	g.dispatch_drone()
	print("drone remaining ", g.get_drone_remaining_s(), " ready ", g.is_drone_ready())
	g.distance_km = 5000.0
	g.debug_skip_time(601.0)
	print("after 601 s: ready ", g.is_drone_ready(), " dist ", g.distance_km, " (expect ~5000-~146)")
	var r = g.consume_offline_report(); print("report ", r)
	print("collect ", g.collect_drone(), " scrap ", g.scrap, " ice ", g.ice)
	# hydrogen
	g.ice = 1200
	print("converted ", g.convert_ice_to_hydrogen(-1), " H ", g.hydrogen)
	g.distance_km = 1000.0
	print("burn km ", g.burn_hydrogen(1000), " dist ", g.distance_km, " zone ", g.current_zone)
	var zones := []
	g.gravity_zone_changed.connect(func(z): zones.append(z))
	g.burn_hydrogen(-1)
	print("after burn all dist ", g.distance_km, " zone ", g.current_zone, " (", g.get_active_well_name(), ")")
	print("eta to fall back: ", g.format_duration(g.estimate_seconds_until_drift_target()))
	# Offline accuracy: compare big-step catch-up vs fine integration
	g.distance_km = 30000.0; g._update_zone()
	g.debug_skip_time(3600.0 * 6)
	print("6 h offline from 30,000 -> ", g.distance_km, " zones seen ", zones)
	var d := 30000.0
	for i in 3600 * 6:
		d = maxf(d - g.get_gravity_pull(d), 1000.0)
	print("fine 1-s Euler reference -> ", d)
	g.distance_km = 3000.0
	g.debug_skip_time(3600.0 * 24 * 365)
	print("1 year offline -> ", g.distance_km)
	# save / load roundtrip
	g.scrap = 777; g.cargo_level = 4; g.distance_km = 12345.5
	g.save_game()
	var g2 = GS.new(); root.add_child(g2)
	print("g2 inside tree: ", g2.is_inside_tree(), " ready: ", g2.is_node_ready())
	g2.load_game()
	print("reload: scrap ", g2.scrap, " cargo ", g2.cargo_level, " dist ", g2.distance_km)
	print(FileAccess.get_file_as_string("user://save_data.json").substr(0, 200))
	print("fmt ", GS.format_int(12345678), " ", GS.format_duration(754), " ", GS.format_duration(4000))
	g.reset_save()
	quit()
