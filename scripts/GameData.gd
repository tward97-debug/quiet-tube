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
}

## Gather jobs: which ore a drone brings back, and the research that unlocks it.
const GATHER_JOBS := {
	"iron_ore": "",
	"nickel_ore": "nickel_survey",
	"silica": "silica_survey",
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

const PAGES := ["IRON", "NICKEL", "SILICON", "ASSEMBLY"]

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

	"make_board":    {"page": "ASSEMBLY", "verb": "BUILD", "in": {"chip": 3, "nickel_ingot": 1, "bolt": 4}, "out": {"circuit_board": 1},
		"research": "circuit_design", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_servo":    {"page": "ASSEMBLY", "verb": "BUILD", "in": {"steel_block": 1, "battery": 1, "nickel_ingot": 1}, "out": {"servo": 1},
		"research": "servo_design", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_panel":    {"page": "ASSEMBLY", "verb": "BUILD", "in": {"wafer": 3, "steel_block": 1, "bolt": 6}, "out": {"solar_panel": 1},
		"research": "photovoltaics", "auto_research": "assembler_auto", "auto_cost": 4000.0},
	"make_control":  {"page": "ASSEMBLY", "verb": "BUILD", "in": {"circuit_board": 1, "battery": 2, "bolt": 6}, "out": {"control_unit": 1},
		"research": "control_systems", "auto_research": "assembler_auto", "auto_cost": 12000.0},
	"make_drone":    {"page": "ASSEMBLY", "verb": "BUILD", "in": {"servo": 2, "control_unit": 1, "solar_panel": 1, "steel_block": 4}, "out": {},
		"research": "drone_fab", "auto_research": "", "auto_cost": 0.0, "makes_drone": true},
}

# --------------------------------------------------------------------------
# Research: bought with AI compute tokens, then runs in real time.
# --------------------------------------------------------------------------
const TOKEN_BASE_PRICE := 20.0
const TOKEN_PRICE_GROWTH := 1.005          ## Each token bought makes the next 0.5% dearer.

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
	"drone_fab":       {"name": "Drone Fabrication", "desc": "Build your own drones from parts.",
		"tokens": 250, "minutes": 1080, "req": ["control_systems", "servo_design", "photovoltaics"]},
}

## Inventory you start a new game with, so the first craft can happen at once.
const STARTING_INVENTORY := {"iron_ore": 40}
const STARTING_CREDITS := 0.0
