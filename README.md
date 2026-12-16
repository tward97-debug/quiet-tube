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
   │      (all extend MonitorUI.gd: controls built in code, rebuilt only when the layout changes)
   └── Cabin.gd           HUD back button, "while you were away" report, LED blink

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
4. **Spend.** Drones (each gated by a sales milestone: 150 bolts, 40 batteries, 1500 chips,
   40 boards), cargo upgrades, per-recipe automation (1 op / 20 s per level), and tokens.
5. **Research.** Tokens start one project at a time; it runs in real time, offline too.

Items: bolts · batteries (Ni ingot + bolts) · chips (wafer) · circuit boards
(chips + Ni + bolts) · servos (steel + battery + Ni) · solar panels (wafers + steel + bolts)
· control units (board + 2 batteries + bolts) · Drone Fabrication (2 servos + control unit
+ panel + 4 steel = a new drone, up to 8).

## Balancing

Edit numbers in `scripts/GameData.gd`, then run the 14-day pacing simulation, which plays
the real GameState with a "checks in every 20 min while awake" player:

```
godot --headless --path . -s tests/balance_sim.gd
```

Current pacing (no BOOST taps): drone #2 about 6 h in, batteries on day 1, chips on day 2,
circuit boards around day 6, Drone Fabrication around day 9.

Easter egg: drone #3's first trip home brings back a rubber duck for the wall shelf.

## Saves

`user://save_data.json` (written via a temp file and rename). Version 2; older saves start
a new game. Offline time is simulated in 10 s steps (capped at 30k steps).

Screenshots: `docs/economy_v2/overview.png`. The old gravity-escape version is kept in
`archive/v1_gravity/` (ignored by Godot).
