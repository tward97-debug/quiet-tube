class_name GameData
extends RefCounted
## All tunable content in one place: items, recipes, research, drones, market.
## GameState holds the *state*; this file holds the *rules*. Balance the game
## by editing numbers here (then run tests/balance_sim.gd to see the pacing).

# --------------------------------------------------------------------------
# Drones
# --------------------------------------------------------------------------
const DRONE_FLIGHT_S := 600.0             ## Every trip (gather or sell) is 10 real minutes.
const SHORT_HOP_FLIGHT_MULT := 0.6        ## "Short-Hop Routing": trips 10 -> 6 min ...
const SHORT_HOP_CARGO_MULT := 1.2         ## ... and 20% more cargo per trip.
const ION_ENGINE_FLIGHT_MULT := 0.75      ## "Ion Engines": trips another 25% shorter.
const BOOST_S := 5.0                      ## Each BOOST tap brings a drone home this much sooner.
const DUCK_DRONE_INDEX := 2               ## The third drone's first trip home brings the duck.
const BASE_CARGO_UNITS := 20.0            ## Cargo units per trip at Cargo L1.
const CARGO_UNITS_PER_LEVEL := 5.0
const CARGO_COST_BASE := 60.0             ## Cost of Cargo L(n) -> L(n+1): base * growth^(n-1)
const CARGO_COST_GROWTH := 1.6
const MAX_DRONES := 8

## Drones you can BUY. Each needs a sales milestone first, then credits.
## Drones beyond this list can only be built from Drone Kits.
const DRONE_PURCHASES := [
	{"milestone_item": "bolt", "milestone_qty": 150, "cost": 300},
	{"milestone_item": "battery", "milestone_qty": 40, "cost": 1500},
	{"milestone_item": "chip", "milestone_qty": 1500, "cost": 8000},
	{"milestone_item": "circuit_board", "milestone_qty": 40, "cost": 20000},
]

# --------------------------------------------------------------------------
# Items. size = cargo units per item. price = base sale price (credits).
# sat = units sold that knock market demand down by 100%; demand floors at
# MARKET_MIN_DEMAND and recovers toward 1.0 over time. This is the main brake
# on "just spam the best item". "finished": false keeps an item out of the
# drones' SELL BEST job (raw ore and intermediates must be sold on purpose).
# --------------------------------------------------------------------------
const MARKET_MIN_DEMAND := 0.25
const MARKET_RECOVERY_TAU_S := 7200.0     ## Demand recovers ~63% of the gap per 2 h.

const ITEMS := {
	"iron_ore":      {"name": "Iron ore",      "short": "Fe ore",  "size": 0.5,  "price": 0.2,   "sat": 600.0, "sellable": true, "finished": false},
	"nickel_ore":    {"name": "Nickel ore",    "short": "Ni ore",  "size": 0.5,  "price": 0.2,   "sat": 600.0, "sellable": true, "finished": false},
	"silica":        {"name": "Silica",        "short": "Silica",  "size": 0.5,  "price": 0.2,   "sat": 600.0, "sellable": true, "finished": false},
	"molten_iron":   {"name": "Molten iron",   "short": "Molten",  "size": 1.0,  "price": 0.0,   "sat": 1.0,   "sellable": false},
	"steel_block":   {"name": "Steel block",   "short": "Steel",   "size": 1.0,  "price": 3.0,   "sat": 200.0, "sellable": true, "finished": false},
	"bolt":          {"name": "Bolt",          "short": "Bolts",   "size": 0.1,  "price": 1.5,   "sat": 500.0, "sellable": true},
	"nickel_ingot":  {"name": "Nickel ingot",  "short": "Ni ingot","size": 0.5,  "price": 5.0,   "sat": 150.0, "sellable": true, "finished": false},
	"battery":       {"name": "Battery",       "short": "Battery", "size": 0.5,  "price": 18.0,  "sat": 120.0, "sellable": true},
	"wafer":         {"name": "Silicon wafer", "short": "Wafer",   "size": 0.2,  "price": 6.0,   "sat": 150.0, "sellable": true, "finished": false},
	"chip":          {"name": "Chip",          "short": "Chips",   "size": 0.05, "price": 3.0,   "sat": 500.0, "sellable": true},
	"circuit_board": {"name": "Circuit board", "short": "Board",   "size": 0.3,  "price": 55.0,  "sat": 60.0,  "sellable": true},
	"servo":         {"name": "Servo motor",   "short": "Servo",   "size": 0.8,  "price": 70.0,  "sat": 50.0,  "sellable": true},
	"solar_panel":   {"name": "Solar panel",   "short": "Panel",   "size": 2.0,  "price": 80.0,  "sat": 40.0,  "sellable": true},
	"control_unit":  {"name": "Control unit",  "short": "Ctrl unit","size": 0.6, "price": 260.0, "sat": 25.0,  "sellable": true},
	"copper_ore":    {"name": "Copper ore",    "short": "Cu ore",  "size": 0.5,  "price": 0.2,   "sat": 600.0, "sellable": true, "finished": false},
	"copper_ingot":  {"name": "Copper ingot",  "short": "Cu ingot","size": 0.5,  "price": 4.0,   "sat": 150.0, "sellable": true, "finished": false},
	"copper_wire":   {"name": "Copper wire",   "short": "Wire",    "size": 0.05, "price": 1.2,   "sat": 600.0, "sellable": true},
	"motor":         {"name": "Electric motor","short": "Motor",   "size": 0.6,  "price": 90.0,  "sat": 40.0,  "sellable": true},
	"robot_arm":     {"name": "Robot arm",     "short": "Robot arm","size": 1.5, "price": 900.0, "sat": 15.0,  "sellable": true},
	"satellite":     {"name": "Satellite",     "short": "Satellite","size": 3.0, "price": 1100.0,"sat": 10.0,  "sellable": true},
	"habitat":       {"name": "Habitat module","short": "Habitat", "size": 6.0,  "price": 5500.0,"sat": 5.0,   "sellable": true},
}

# --------------------------------------------------------------------------
# Destinations: where a MINE job flies. time = trip-length multiplier,
# yield = cargo multiplier, wear = condition lost per trip, find = chance of a
# rare find per trip. Deep Belt brings a mix of whatever ores you've unlocked.
# --------------------------------------------------------------------------
const DESTINATIONS := {
	"near_belt":    {"name": "Near Belt", "short": "NEAR BELT", "ores": {"iron_ore": 1.0},
		"time": 1.0, "yield": 1.0, "wear": 0.003, "find": 0.0001, "research": ""},
	"nickel_reef":  {"name": "Nickel Reef", "short": "NICKEL REEF", "ores": {"nickel_ore": 1.0},
		"time": 1.0, "yield": 1.0, "wear": 0.004, "find": 0.0001, "research": "nickel_survey"},
	"silica_flats": {"name": "Silica Flats", "short": "SILICA FLATS", "ores": {"silica": 1.0},
		"time": 1.2, "yield": 1.15, "wear": 0.004, "find": 0.00012, "research": "silica_survey"},
	"copper_rock":  {"name": "Copper Rock", "short": "COPPER ROCK", "ores": {"copper_ore": 1.0},
		"time": 1.5, "yield": 1.35, "wear": 0.006, "find": 0.00015, "research": "copper_survey"},
	"deep_belt":    {"name": "Deep Belt", "short": "DEEP BELT",
		"ores": {"iron_ore": 0.35, "nickel_ore": 0.25, "silica": 0.2, "copper_ore": 0.2},
		"time": 2.0, "yield": 1.8, "wear": 0.015, "find": 0.002, "research": "deep_survey"},
}
const ORE_HOME := {"iron_ore": "near_belt", "nickel_ore": "nickel_reef", "silica": "silica_flats", "copper_ore": "copper_rock"}
const SELL_WEAR := 0.003                  ## Condition lost on a sell / delivery trip.
const WEAR_TIME_PENALTY := 0.3            ## At 0% condition trips take 30% longer ...
const WEAR_CARGO_PENALTY := 0.3           ## ... and carry 30% less. Drones never break.
const REPAIR_BOLTS_PER_PCT := 1.5         ## Full repair from 0%: 150 bolts.

## Per-drone upgrades. Level n+1 costs credits * growth^n plus items * (n+1).
const DRONE_MODS := {
	"pod":    {"name": "Cargo pod", "per_level": "+20% cargo", "max": 5,
		"items": {"steel_block": 4}, "credits": 150.0, "growth": 2.5, "research": ""},
	"engine": {"name": "Engine", "per_level": "-8% trip time", "max": 5,
		"items": {"battery": 3}, "credits": 250.0, "growth": 2.5, "research": "battery_chem"},
	"armor":  {"name": "Armour", "per_level": "-15% wear", "max": 5,
		"items": {"steel_block": 3, "bolt": 20}, "credits": 120.0, "growth": 2.5, "research": ""},
}
const POD_CARGO_PER_LEVEL := 0.2
const ENGINE_TIME_PER_LEVEL := 0.08
const ARMOR_WEAR_PER_LEVEL := 0.15

## Life support: the oxygen generator's efficiency slides from 100% to the
## floor over O2_DECAY_S unless serviced (the pressure mini-game, aft room).
## Automation and research run at that efficiency. Drones don't care.
const O2_DECAY_S := 86400.0
const O2_FLOOR := 0.5

## Rare finds: one of each, brought home by gather trips (mostly the Deep Belt).
## They go on the wall shelves. (The rubber duck is separate: drone #3's gift.)
const COLLECTABLES := {
	"meteorite": {"name": "Iron meteorite", "text": "Pitted, heavy and still cold. Older than the Sun, probably."},
	"probe":     {"name": "Old survey probe", "text": "Dead for a century. The gold foil is still shiny."},
	"blue_duck": {"name": "Blue rubber duck", "text": "Another duck. Out here. Blue, this time."},
	"geode":     {"name": "Crystal geode", "text": "Cracked open, it's full of violet crystals."},
	"astronaut": {"name": "Little astronaut", "text": "A plastic astronaut figurine. Somebody's lost mascot."},
	"bottle":    {"name": "Message in a bottle", "text": "The note inside just says: KEEP GOING."},
	"dice":      {"name": "Lucky dice", "text": "A pair of red dice. They always seem to land on six."},
}

# --------------------------------------------------------------------------
# Recipes. Each is one button press (instant). page groups them on the
# Fabricator monitor. auto_cost = price of the first automation level
# (each level = one operation every AUTO_INTERVAL_S), x AUTO_COST_GROWTH after.
# research = project that unlocks it ("" = from the start).
# auto_research = project that allows buying automation for it.
# --------------------------------------------------------------------------
const AUTO_INTERVAL_S := 20.0
const AUTO_COST_GROWTH := 1.75

const PAGES := ["IRON", "NICKEL", "SILICON", "COPPER", "PARTS", "SYSTEMS"]

## Machines are won from contracts and appear in the ship. A recipe with
## "machine" set can't be used until you own that machine.
const MACHINES := {
	"assembler": {"name": "Assembler", "desc": "Builds multi-part components (PARTS and SYSTEMS pages)."},
	"dispenser": {"name": "Cigarette dispenser", "desc": "Tap it to take a smoke break."},
}

const RECIPES := {
	"melt_iron":     {"page": "IRON", "verb": "MELT", "in": {"iron_ore": 5}, "out": {"molten_iron": 1},
		"research": "", "auto_research": "furnace_auto", "auto_cost": 120.0},
	"cast_steel":    {"page": "IRON", "verb": "CAST", "in": {"molten_iron": 1}, "out": {"steel_block": 1},
		"research": "", "auto_research": "caster_auto", "auto_cost": 160.0},
	"machine_bolts": {"page": "IRON", "verb": "MACHINE", "in": {"steel_block": 1}, "out": {"bolt": 3},
		"research": "", "auto_research": "mill_auto", "auto_cost": 220.0},

	"refine_nickel": {"page": "NICKEL", "verb": "REFINE", "in": {"nickel_ore": 4}, "out": {"nickel_ingot": 1},
		"research": "nickel_survey", "auto_research": "furnace_auto", "auto_cost": 300.0},
	"make_battery":  {"page": "NICKEL", "verb": "ASSEMBLE", "in": {"nickel_ingot": 1, "bolt": 2}, "out": {"battery": 1},
		"research": "battery_chem", "auto_research": "assembler_auto", "auto_cost": 900.0},

	"grow_wafer":    {"page": "SILICON", "verb": "GROW", "in": {"silica": 6}, "out": {"wafer": 1},
		"research": "silica_survey", "auto_research": "furnace_auto", "auto_cost": 800.0},
	"etch_chips":    {"page": "SILICON", "verb": "ETCH", "in": {"wafer": 1}, "out": {"chip": 4},
		"research": "lithography", "auto_research": "litho_auto", "auto_cost": 1500.0},

	"make_board":    {"page": "PARTS", "machine": "assembler", "verb": "BUILD", "in": {"chip": 3, "nickel_ingot": 1, "bolt": 4}, "out": {"circuit_board": 1},
		"research": "circuit_design", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_servo":    {"page": "PARTS", "machine": "assembler", "verb": "BUILD", "in": {"steel_block": 1, "battery": 1, "nickel_ingot": 1}, "out": {"servo": 1},
		"research": "servo_design", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_panel":    {"page": "PARTS", "machine": "assembler", "verb": "BUILD", "in": {"wafer": 3, "steel_block": 1, "bolt": 6}, "out": {"solar_panel": 1},
		"research": "photovoltaics", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_control":  {"page": "SYSTEMS", "machine": "assembler", "verb": "BUILD", "in": {"circuit_board": 1, "battery": 2, "bolt": 6}, "out": {"control_unit": 1},
		"research": "control_systems", "auto_research": "assembler_auto", "auto_cost": 12000.0},
	"smelt_copper":  {"page": "COPPER", "verb": "SMELT", "in": {"copper_ore": 5}, "out": {"copper_ingot": 1},
		"research": "copper_survey", "auto_research": "furnace_auto", "auto_cost": 1500.0},
	"draw_wire":     {"page": "COPPER", "verb": "DRAW", "in": {"copper_ingot": 1}, "out": {"copper_wire": 6},
		"research": "copper_survey", "auto_research": "mill_auto", "auto_cost": 2000.0},
	"make_motor":    {"page": "PARTS", "machine": "assembler", "verb": "BUILD", "in": {"copper_wire": 6, "steel_block": 1, "nickel_ingot": 1}, "out": {"motor": 1},
		"research": "motor_design", "auto_research": "assembler_auto", "auto_cost": 8000.0},
	"make_arm":      {"page": "SYSTEMS", "machine": "assembler", "verb": "BUILD", "in": {"servo": 2, "motor": 1, "control_unit": 1, "bolt": 4}, "out": {"robot_arm": 1},
		"research": "robotics", "auto_research": "assembler_auto", "auto_cost": 30000.0},
	"make_satellite":{"page": "SYSTEMS", "machine": "assembler", "verb": "BUILD", "in": {"solar_panel": 2, "control_unit": 1, "battery": 2, "copper_wire": 8}, "out": {"satellite": 1},
		"research": "satellites", "auto_research": "assembler_auto", "auto_cost": 30000.0},
	"make_habitat":  {"page": "SYSTEMS", "machine": "assembler", "verb": "BUILD", "in": {"robot_arm": 2, "solar_panel": 4, "control_unit": 2, "copper_wire": 20, "steel_block": 6}, "out": {"habitat": 1},
		"research": "habitats", "auto_research": "assembler_auto", "auto_cost": 90000.0},
	"make_drone":    {"page": "SYSTEMS", "machine": "assembler", "verb": "BUILD", "in": {"servo": 2, "control_unit": 1, "solar_panel": 1, "steel_block": 4}, "out": {},
		"research": "drone_fab", "auto_research": "", "auto_cost": 0.0, "makes_drone": true},
}

# --------------------------------------------------------------------------
# Research: bought with AI compute tokens, then runs in real time.
# --------------------------------------------------------------------------
const TOKEN_BASE_PRICE := 20.0
const TOKEN_PRICE_GROWTH := 1.003          ## Each token bought makes the next 0.3% dearer.

const RESEARCH := {
	"nickel_survey":   {"name": "Nickel Prospecting", "desc": "Drones can mine nickel. Refine it into ingots.",
		"tokens": 4, "minutes": 10, "req": []},
	"short_hops":      {"name": "Short-Hop Routing", "desc": "Trips take 6 min instead of 10 and carry 20% more.",
		"tokens": 6, "minutes": 20, "req": ["nickel_survey"]},
	"furnace_auto":    {"name": "Furnace Automation", "desc": "Buy automatic furnaces (melt / refine / grow).",
		"tokens": 3, "minutes": 5, "req": []},
	"caster_auto":     {"name": "Casting Automation", "desc": "Buy automatic steel casters.",
		"tokens": 6, "minutes": 15, "req": ["furnace_auto"]},
	"mill_auto":       {"name": "CNC Milling", "desc": "Buy automatic bolt mills.",
		"tokens": 10, "minutes": 30, "req": ["caster_auto"]},
	"battery_chem":    {"name": "Battery Chemistry", "desc": "Assemble batteries: nickel ingot + 2 bolts.",
		"tokens": 10, "minutes": 30, "req": ["nickel_survey"]},
	"flight_scheduler":{"name": "Flight Scheduler", "desc": "Drones can relaunch the same job by themselves.",
		"tokens": 14, "minutes": 45, "req": []},
	"silica_survey":   {"name": "Silica Prospecting", "desc": "Drones can mine silica. Grow silicon wafers.",
		"tokens": 24, "minutes": 120, "req": ["battery_chem"]},
	"lithography":     {"name": "Lithography", "desc": "Etch wafers into chips.",
		"tokens": 36, "minutes": 180, "req": ["silica_survey"]},
	"assembler_auto":  {"name": "Robotic Assembly", "desc": "Buy automatic assemblers.",
		"tokens": 40, "minutes": 180, "req": ["battery_chem", "mill_auto"]},
	"litho_auto":      {"name": "Etching Automation", "desc": "Buy automatic chip etchers.",
		"tokens": 50, "minutes": 240, "req": ["lithography", "mill_auto"]},
	"ion_engines":     {"name": "Ion Engines", "desc": "All drone trips are 25% shorter.",
		"tokens": 60, "minutes": 240, "req": ["battery_chem", "flight_scheduler"]},
	"circuit_design":  {"name": "Circuit Design", "desc": "Build circuit boards: chips + nickel + bolts.",
		"tokens": 90, "minutes": 360, "req": ["lithography"]},
	"servo_design":    {"name": "Servo Design", "desc": "Build servo motors: steel + battery + nickel.",
		"tokens": 70, "minutes": 300, "req": ["battery_chem", "mill_auto"]},
	"photovoltaics":   {"name": "Photovoltaics", "desc": "Build solar panels: wafers + steel + bolts.",
		"tokens": 70, "minutes": 300, "req": ["silica_survey"]},
	"control_systems": {"name": "Control Systems", "desc": "Build control units: board + 2 batteries + bolts.",
		"tokens": 150, "minutes": 600, "req": ["circuit_design"]},
	"copper_survey":   {"name": "Copper Prospecting", "desc": "Drones can mine copper. Smelt it and draw wire.",
		"tokens": 30, "minutes": 150, "req": ["battery_chem"]},
	"motor_design":    {"name": "Motor Design", "desc": "Build electric motors: wire + steel + nickel.",
		"tokens": 80, "minutes": 300, "req": ["copper_survey", "mill_auto"]},
	"robotics":        {"name": "Robotics", "desc": "Build robot arms: 2 servos + motor + control unit.",
		"tokens": 220, "minutes": 720, "req": ["servo_design", "motor_design", "control_systems"]},
	"satellites":      {"name": "Satellite Bus", "desc": "Build satellites: panels + control unit + batteries + wire.",
		"tokens": 240, "minutes": 720, "req": ["photovoltaics", "control_systems"]},
	"habitats":        {"name": "Habitat Engineering", "desc": "Build habitat modules. Someday: a bigger ship.",
		"tokens": 350, "minutes": 1440, "req": ["robotics", "satellites"]},
	"deep_survey":     {"name": "Deep Survey", "desc": "Fly to the Deep Belt: long trips, mixed ore, rare finds.",
		"tokens": 40, "minutes": 240, "req": ["silica_survey"]},
	"maintenance":     {"name": "Maintenance Routines", "desc": "Auto drones repair themselves from stock when they dock below 75%.",
		"tokens": 50, "minutes": 300, "req": ["flight_scheduler", "caster_auto"]},
	"drone_fab":       {"name": "Drone Fabrication", "desc": "Build your own drones from parts.",
		"tokens": 250, "minutes": 1080, "req": ["control_systems", "servo_design", "photovoltaics"]},
}

# --------------------------------------------------------------------------
# Contracts (COMMS monitor). Drones deliver them with DELIVER jobs.
# Story contracts appear once their condition is met and reward a machine.
# Orders are generated over time: a pile of one finished good for a premium,
# with a deadline. An expired order pays half price for what was delivered.
# --------------------------------------------------------------------------
const STORY_CONTRACTS := [
	{"id": "dispenser", "client": "Freighter captain Oduya", "label": "SMOKES DEAL",
		"text": "Out of bolts. I've got a cigarette machine I'm sick of looking at. Trade?",
		"needs": {"bolt": 60}, "credits": 0, "machine": "dispenser",
		"when_sold": {"bolt": 20}, "when_research": ""},
	{"id": "assembler", "client": "Kessler Salvage Co-op", "label": "ASSEMBLER DEAL",
		"text": "Spare assembler, barely used. Send batteries and bolts and it's yours.",
		"needs": {"battery": 30, "bolt": 200}, "credits": 0, "machine": "assembler",
		"when_sold": {}, "when_research": "battery_chem"},
]
const ORDER_SLOTS := 3                    ## Open generated orders at most.
const ORDER_INTERVAL_S := 5400.0          ## A new order arrives every 90 min (if a slot is free).
const ORDER_DEADLINE_H := Vector2(6.0, 16.0)
const ORDER_PAY_MULT := Vector2(1.8, 2.6) ## x base price, and no market slump.
const ORDER_QTY_OF_SAT := Vector2(0.2, 0.4)
const ORDER_EXPIRED_PAY := 0.5
const ORDER_CLIENTS := ["Mining outpost K-4", "Belt hauler Mirabel", "Relay station Tamsin",
	"The ice monks", "Survey crew 9", "Free trader Okonkwo", "Habitat Lyra", "Dock foreman Vasquez"]

## Inventory you start a new game with, so the first craft can happen at once.
const STARTING_INVENTORY := {"iron_ore": 40}
const STARTING_CREDITS := 0.0
