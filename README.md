# Quiet Tube — Godot 4 (Mobile renderer, GDScript)

A seated first-person incremental game inside a 1.5 m-diameter upright spacecraft
cabin. You never leave the swivel chair. Drones go out to mine ore; you turn the ore
into parts on the Fabricator; the same drones fly the parts out to sell. Credits buy
more drones, crafting automation, and compute tokens for the AI core, which researches
new materials and recipes.

Open `project.godot` in Godot 4.3+ and press Play. On desktop the mouse emulates touch.
Android export: Mobile renderer, landscape (sensor).

## Architecture

```
GameData  (scripts/GameData.gd)   ── all rules and numbers: items, recipes, research, drones, market
GameState (autoload)              ── all state; wall-clock simulation (live and offline share one code path)
   ▲ signals: state_changed, research_completed(id), offline_progress(report)
   │
   ├── DroneMonitorUI.gd  centre monitor  DRONE BAY: job per drone, launch/collect, auto, cargo, buy drone
   ├── FabricatorUI.gd    left monitor    FABRICATOR: one button per crafting step, automation
   ├── ResearchUI.gd      right monitor   AI CORE: buy tokens, start research, progress
   ├── ContractsUI.gd     far right       COMMS: story deals (win machines) and timed orders
   │      (all extend MonitorUI.gd: controls built in code, rebuilt only when the layout changes)
   └── Cabin.gd           HUD, away report, LED blink, duck, machines appearing, smoke break

The ship: ShipBuilder.gd (corridor + life-support room aft of the cockpit doorway,
walkable areas), OxygenGenerator.gd, PressureGame.gd (the service mini-game).
SeatedCamera.gd also handles standing up, tap-to-move walking and sitting down.

Ship props: TrophyShelf.gd (rare finds on two wall shelves), Assembler.gd (robot arm welds on every PARTS/SYSTEMS craft), CigDispenser.gd
(tap it), SmokeBreak.gd (first-person cigarette under the camera), MeshKit.gd (rounded boxes).

SeatedCamera.gd ── touch look + tap ray-cast (layer 2) → tween to Monitor.FocusPoint
               └─ while focused: mouse events → ray-cast → CabinMonitor.forward_input() → SubViewport.push_input()
CabinBuilder.gd (@tool) ── generates cabinet, ribs, stringers, cables, windows; places monitors, LEDs, sun
```

## The loop

1. **Mine.** A drone trip takes 10 min (6 after Short-Hop Routing, which also adds 20%
   cargo; Ion Engines cut another 25%). A drone's job is locked until it is collected.
   Tap BOOST on a drone in flight to bring it home 5 s sooner. You start with iron only.
2. **Craft.** Every step is a separate instant button: MELT (5 ore → molten) → CAST
   (→ steel block) → MACHINE (→ 3 bolts). Nickel and silicon chains unlock through research.
3. **Sell.** Give a drone a SELL job (SELL GOODS = finished goods, best value per cargo unit
   first; or one specific item). Every sale lowers that item's demand (floor 25%),
   which recovers over ~2 h. That stops the "just spam one item" strategy.
4. **Drones.** MINE jobs pick a destination: Near Belt (iron), Nickel Reef, Silica Flats,
   Copper Rock (far, bigger loads) and the Deep Belt (Deep Survey research: double-length
   trips, mixed ore, more wear, best odds of a rare find). Every trip wears a drone down;
   at 0% it is 30% slower and carries 30% less. Tap D1, D2... for that drone's page:
   repair with bolts (150 for a full repair, works while out) and buy its own cargo pod,
   engine and armour levels (5 each). Maintenance Routines research makes auto drones
   repair themselves. Seven rare finds turn up on gather trips and go on the wall shelves.
5. **Life support.** STAND UP (or tap the doorway behind the seat) and tap the floor to
   walk aft down the corridor to the life-support room. The oxygen generator slides from
   100% to 50% over a day; automation and research run at that speed (drones don't
   care). Tap it to service it: pump and vent three pressure chambers until all three
   needles sit in the green band and the seal holds. O2 shows top right and above the
   cockpit doorway. SIT DOWN walks you back to the chair.
6. **Contracts (COMMS).** Story deals trade goods for machines that appear in the ship:
   60 bolts get Captain Oduya's **cigarette dispenser** (tap it for a smoke break);
   30 batteries + 200 bolts get Kessler's **Assembler**, which unlocks the PARTS and
   SYSTEMS pages. Timed orders pay 1.8-2.6x base price for a pile of one item and don't
   hurt market demand. Drones carry deliveries (DELIVER job, or SEND DRONE on COMMS).
7. **Spend.** Drones (each gated by a sales milestone: 150 bolts, 40 batteries, 1500 chips,
   40 boards), cargo upgrades, per-recipe automation (1 op / 20 s per level), and tokens.
8. **Research.** Tokens start one project at a time; it runs in real time, offline too.

Items: bolts · batteries (Ni ingot + bolts) · chips (wafer) · copper wire · circuit boards
(chips + Ni + bolts) · servos (steel + battery + Ni) · solar panels (wafers + steel + bolts)
· motors (wire + steel + Ni) · control units (board + 2 batteries + bolts) · robot arms
(2 servos + motor + control unit) · satellites (2 panels + control unit + 2 batteries + wire)
· habitat modules (2 robot arms + 4 panels + 2 control units + wire + steel) · Drone
Fabrication (2 servos + control unit + panel + 4 steel = a new drone, up to 8).

## Balancing

Edit numbers in `scripts/GameData.gd`, then run the 14-day pacing simulation, which plays
the real GameState with a "checks in every 20 min while awake" player:

```
godot --headless --path . -s tests/balance_sim.gd
```

Current pacing (no BOOST taps): dispenser and drone #2 on day 1, Assembler on day 2,
circuit boards and motors around day 5, control units around day 7, robotics around day 8,
Habitat Engineering around day 20.

Easter egg: drone #3's first trip home brings back a rubber duck for the wall shelf.

## Saves

`user://save_data.json` (written via a temp file and rename). Version 3; older saves start
a new game. Offline time is simulated in 10 s steps (capped at 30k steps).

Screenshots: `docs/economy_v2/overview.png`. The old gravity-escape version is kept in
`archive/v1_gravity/` (ignored by Godot).
