extends MonitorUI
## COMMS monitor: open contracts. Story deals (no deadline) trade goods for a
## machine; orders pay a premium for a pile of one item before a deadline.
## SEND DRONE loads what you have toward a contract and launches a docked drone.

const ROWS_PER_PAGE := 3

var _msg_label: Label


func layout_key() -> String:
	var ids: PackedStringArray = []
	for c in GameState.contracts:
		ids.append(String(c.id))
	return "%d|%s" % [page, ",".join(ids)]


func build(root: VBoxContainer) -> void:
	header(root, "COMMS // CONTRACTS")
	sep(root)
	var list: Array = GameState.contracts
	var pages := maxi(ceili(list.size() / float(ROWS_PER_PAGE)), 1)
	page = clampi(page, 0, pages - 1)
	var body := vbox(root, 6)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if list.is_empty():
		var l := lbl(body, "No traffic on the channel.\nSell something and the requests will start coming in.", 20, DIM)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for i in range(page * ROWS_PER_PAGE, mini(list.size(), (page + 1) * ROWS_PER_PAGE)):
		_card(body, list[i])
		if i < mini(list.size(), (page + 1) * ROWS_PER_PAGE) - 1:
			sep(body)
	var foot := hbox(root, 10)
	_msg_label = lbl(foot, "", 17, DIM, true)
	_msg_label.clip_text = true
	live(func() -> void:
		if _msg_label.text == "" or _msg_label.text.begins_with("ORDERS"):
			var t := "ORDERS DONE %d" % GameState.stats_orders_done
			if GameState.next_order_at > 0.0:
				t += "   next request in %s" % GameState.format_duration(maxf(0.0, GameState.next_order_at - Time.get_unix_time_from_system()))
			_msg_label.text = t)
	pager(foot, pages)


func _card(parent: Control, c: Dictionary) -> void:
	var cid := String(c.id)
	var h := hbox(parent, 10)
	var txt := vbox(h, 0)
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := hbox(txt, 10)
	lbl(top, String(c.client).to_upper(), 20, GREEN, true).clip_text = true
	var timer := lbl(top, "", 18, AMBER)
	var needs := lbl(txt, "", 18, GREEN)
	needs.clip_text = true
	var reward := lbl(txt, "", 17, AMBER)
	reward.clip_text = true
	if String(c.machine) != "":
		reward.text = "REWARD: %s  (%s)" % [String(GameData.MACHINES[c.machine].name).to_upper(), String(c.text)]
	else:
		reward.text = "PAYS %s cr  \"%s\"" % [GameState.format_int(int(c.credits)), String(c.text)]
	var send := btn(h, "SEND\nDRONE", func() -> void: _send(cid), 120, 18)
	send.custom_minimum_size.y = 64
	live(func() -> void:
		var cc := GameState.get_contract(cid)
		if cc.is_empty():
			return
		var left := GameState.contract_time_left(cc)
		timer.text = "NO DEADLINE" if left < 0.0 else "%s LEFT" % GameState.format_duration(left)
		timer.add_theme_color_override("font_color", RED if left >= 0.0 and left < 1800.0 else AMBER)
		var parts: PackedStringArray = []
		var rem := GameState.contract_remaining(cc)
		for item in cc.needs:
			var got: int = int(cc.delivered.get(item, 0))
			var flying: int = int(cc.needs[item]) - got - int(rem[item])
			var s := "%s %d/%d" % [short(item), got, int(cc.needs[item])]
			if flying > 0:
				s += " (+%d en route)" % flying
			s += "  have %d" % GameState.inv(item)
			parts.append(s)
		needs.text = "    ".join(parts)
		send.disabled = not GameState.has_docked_drone() or GameState.plan_deliver_load(cid).is_empty())


func _send(cid: String) -> void:
	var load := GameState.plan_deliver_load(cid)
	var i := GameState.send_drone_to_contract(cid)
	if i >= 0 and _msg_label:
		var parts: PackedStringArray = []
		for item in load:
			parts.append("%d %s" % [load[item], short(item)])
		_msg_label.text = "D%d away with %s. Back in %s." % [i + 1, ", ".join(parts),
			GameState.format_duration(GameState.flight_time_s())]
