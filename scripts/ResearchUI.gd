extends MonitorUI
## AI CORE monitor (starboard). Buy compute tokens with credits, spend them to
## start a research project, then wait for it in real time (it keeps going
## while the app is closed). One project at a time.

const ROWS_PER_PAGE := 3


func layout_key() -> String:
	return "%d|%s|%s" % [page, ",".join(GameState.available_research()),
		GameState.research_active.get("id", "")]


func build(root: VBoxContainer) -> void:
	header(root, "AI CORE")
	# Tokens.
	var t := hbox(root, 10)
	var tok := lbl(t, "", 24, GREEN, true)
	var b1 := btn(t, "", func() -> void: GameState.buy_tokens(1), 170, 20)
	var b5 := btn(t, "BUY 5", func() -> void: GameState.buy_tokens(5), 110, 20)
	live(func() -> void:
		var p := GameState.token_price()
		tok.text = "TOKENS  %d" % GameState.tokens
		b1.text = "BUY 1  %s cr" % GameState.format_int(p)
		b1.disabled = GameState.credits < p
		b5.disabled = GameState.credits < p * 5)
	sep(root)
	# Active project.
	var act := vbox(root, 4)
	if GameState.research_active.is_empty():
		lbl(act, "IDLE.  Choose a project below.", 21, AMBER)
	else:
		var r: Dictionary = GameData.RESEARCH[GameState.research_active.id]
		var h := hbox(act, 10)
		lbl(h, "THINKING:  " + String(r.name), 21, GREEN, true)
		var left := lbl(h, "", 21, AMBER)
		var pb := bar(act, 0, 14)
		live(func() -> void:
			if GameState.research_active.is_empty():
				return
			var rem := GameState.research_remaining_s()
			left.text = GameState.format_duration(rem)
			pb.value = 1.0 - rem / maxf(float(GameState.research_active.duration), 1.0))
	sep(root)
	# Available projects.
	var avail := GameState.available_research()
	var pages := maxi(ceili(avail.size() / float(ROWS_PER_PAGE)), 1)
	page = clampi(page, 0, pages - 1)
	var list := vbox(root, 8)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for i in range(page * ROWS_PER_PAGE, mini(avail.size(), (page + 1) * ROWS_PER_PAGE)):
		_project_row(list, avail[i])
	if avail.is_empty():
		lbl(list, "Nothing left to discover right now.", 19, DIM)
	var foot := hbox(root, 10)
	var hidden := GameData.RESEARCH.size() - GameState.research_done.size() - avail.size() \
		- (0 if GameState.research_active.is_empty() else 1)
	lbl(foot, "DISCOVERED %d/%d%s" % [GameState.research_done.size(), GameData.RESEARCH.size(),
		"   +%d hidden" % hidden if hidden > 0 else ""], 17, DIM, true)
	pager(foot, pages)


func _project_row(parent: Control, id: String) -> void:
	var r: Dictionary = GameData.RESEARCH[id]
	var h := hbox(parent, 10)
	var txt := vbox(h, 0)
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl(txt, String(r.name).to_upper(), 21, GREEN)
	var d := lbl(txt, String(r.desc), 16, DIM)
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl(h, "%d TK\n%s" % [r.tokens, GameState.format_duration(r.minutes * 60.0)], 17, AMBER).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var go := btn(h, "START", func() -> void: GameState.start_research(id), 110, 20)
	live(func() -> void: go.disabled = not GameState.can_start_research(id))
