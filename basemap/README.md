# strike - orbital strike targeting map

`strike.lua` turns a monitor (or a table of Advanced Monitors) into a targeting map. It shows a real ground view of
your world, you tap a spot to place the red reticle, **ARM**, then **FIRE** twice to confirm. Firing broadcasts
`{type="strike", x, z, radius}` over a modem (protocol `orbital`) and pulses a redstone side if you set one. It
**does not include a weapon**: what happens next is whatever you build on the receiving end (see below).

**1. Make the ground picture (on your PC).** JourneyMap already saves a top-down map of everything you explored.
`tools/jm2cc.py` turns it into a small 11-colour file. Needs Python and `pip install pillow`:
```
python tools/jm2cc.py "<instance>/minecraft/journeymap/data/mp/<world>/overworld" -o strike.img --center 331 1496 --radius 480
```
`--center X Z` and `--radius` pick the area (1 pixel ends up as a few blocks); `--size 320` is the longest side
in pixels. Look inside `journeymap/data/mp` for the world folder with the most `day` pictures.
Copy `strike.img` to the computer's folder (`saves/<world>/computercraft/computer/<id>/` in a single-player or
LAN world, or via your server host's file manager), or host it somewhere and `wget` it. Don't push your map to a
public repository if you want it private.

**2. Run it** on the computer under the monitors: `strike`. Optional, one command each:
- `strike safe Base 331 1496 48` - protect a place: FIRE refuses to hit inside it (blast radius counts).
- `strike radius 8`, `strike cooldown 30`, `strike side top` (redstone pulse side), `strike list`.
- With an Advanced Peripherals **Player Detector** on the computer, every online player is shown on the map as a
  white ring with their name, and in a list on the right (x, z and distance to the target; players in other
  dimensions are listed with the dimension). Tap a name to **lock the target onto that player**: the reticle follows them (and the strike
  height follows their Y) until you FIRE, **Unlock** or tap the map. A locked player is marked in red with a `*`.
  Other players near them, and protected places, still block FIRE. Anyone within the blast
  radius + 16 blocks of the target turns red, and FIRE refuses while they are there. Without a detector the list
  says so.

**3. Building the launcher (Ars Nouveau + Ars Controle).** Read from the mod files in an ATM10 1.21.1 install
(Ars Controle 1.6.16, Ars Nouveau 5.14.0). Not yet tried in-game, so test it gently first.

The idea: a **Spell Turret** fires a spell at a **Warping Spell Prism**. The prism sends the spell to any
position in the world instead of redirecting it, and a computer sets that position. No moving parts.

Parts and recipes (from the jars):
- **Basic Spell Turret**: 3 Source Gems on top; Source Gem, Redstone Block, Gold Ingot in the middle; 3 Gold Ingots
  below. The **Spell Turret** (half the Source cost) is made in an Enchanting Apparatus from a Basic Spell Turret,
  a Source Block and 2 Blaze Rods.
- **Spell Prism**: Gold Ingots in the corners, Archwood Planks on the four edges, a Quartz Block in the middle.
- **Warping Spell Prism**: Enchanting Apparatus with a Spell Prism, 4 Ender Pearls and 4 Popped Chorus Fruit.
- **Source Jar**: Archwood Slabs in a ring with 2 Glass Blocks, filled by a Sourcelink. Keep one near the turret.
- **Spell Parchment** with the spell *Projectile > Explosion*, plus Amplify or AOE (AOE makes the blast much larger).
  Inscribe it at a Scribe's Table, then use it on the turret. Turrets take Projectile and Touch spells.
- An **Advanced Computer** and a **Wireless or Ender Modem** (running `strikelauncher`).

Layout: put the turret facing the Warping Spell Prism, one block apart. Put the computer touching the prism (the
computer then sees it as a peripheral) and run a redstone line from the computer to the turret.

On that computer: `strikelauncher top 0.5 331 1496 1000` (redstone side facing the turret, 0.5 s pulse, the prism's
x z, and a range guard). On the map computer: `strike`. A strike sets the prism's target to the x, y, z you chose
and pulses the turret.
- **Height:** the map is flat, so the strike height is a setting: the `Y+` / `Y-` buttons or `strike y 70`.
  Stand near the target, read the Y of the ground in F3, and set it.
- **Cost:** your Ars Controle config makes distances up to 1024 blocks free, then 0.03125 Source per block, and 2000
  to cross dimensions. The target area stays loaded for 600 ticks. The range guard keeps you under the free limit.
- **Check first** on a spot a few blocks away with a harmless spell (Light, say): in the computer's Lua prompt,
  `p = peripheral.find("warping_spell_prism")` then `p.setTarget(x, y, z)` and `print(textutils.serialize(p.target()))`.
  Then try Explosion at a safe distance from your base.

---

# worldmap - see where every player is, on a drawn map

`worldmap.lua` is a live world map for an Advanced Monitor (or a table of them). It draws a coloured, named
marker with a short trail for every online player, a player list on the right (x, z, y), a coordinate grid, and
the **land** under them: grass, water, stone, earth and built blocks, drawn from block scans.

What you need: an **Advanced Computer**, **Advanced Monitors**, and one **Player Detector** from Advanced
Peripherals touching the computer (or on its network). Then:
```
worldmap
```
**Where the land comes from.** A computer can't read the game's own map, so the land only appears where
something has scanned it:
- a **Geo Scanner** touching the computer: tell it where it is with `worldmap origin X Y Z` (F3 coordinates),
  then tap **Scan** (radius 16 by default);
- **scan posts** (`scanpost.lua`) and **survey turtles** (`survey.lua`) anywhere in the world: they send their
  scans to this computer, which needs a **Wireless or Ender Modem** (an Ender Modem has no range limit).
  Post and turtle commands are described under `basemap` below and work unchanged;
- on first run it also borrows whatever `basemap` already scanned (`/basemap.db`).
Scans carry no dimension, so land is drawn in the Overworld. Each tile shows the top block of every scanned
column with no height shading. Scans are saved in `/worldmap.db`.

**Controls**
- Tap a name in the list to follow that player; tap again to stop. Tap a marker to see its coordinates.
- `+` `-` zoom, `<` `^` `v` `>` pan, `Fit` frames everyone, `Rot` turns the map for a table monitor.
- `Land`, `Grid`, `Trail` toggle those layers. `Scan` appears when a Geo Scanner is attached.
- `Dim` switches between dimensions (Overworld, The Nether, The End, modded ones). Each dimension has its own
  coordinates, so only one is shown at a time; the panel says how many players are elsewhere.
- Pin places such as your base: `worldmap add Base 120 -300` (add `nether` or `end` as a last word for other
  dimensions), `worldmap del Base`, `worldmap list`. `worldmap reset` forgets the drawn land.

If the status bar says it can't read players, check the Advanced Peripherals config for the Player
Detector (it has range and dimension options). The rest of this page covers `basemap`, the block-scanning map.

---

# basemap - map your whole base on a table of monitors

A ComputerCraft: Tweaked program that draws a top-down, colour map of your base on Advanced Monitors
(including a table of monitors lying face-up). Touch controls on the monitor.

CC:Tweaked computers cannot see blocks by themselves, so scanning needs the **Geo Scanner** from
**Advanced Peripherals**. Without one, the map has nothing to draw.

## What you need
- **Advanced Monitors** (the gold ones) in a rectangle, touching the computer or on a wired modem
- An **Advanced Computer** next to them
- A **Geo Scanner** touching the computer. It maps a cube around itself (radius 16 by default,
  so about 33 x 33 blocks). The Advanced Peripherals config can lower or raise that limit.
- For a base bigger than one scan: a **turtle with a Geo Scanner and a Wireless or Ender Modem** (the
  Ender Modem has no range limit), plus a modem on the map computer

## Install
On the computer, run each line on its own:
```
wget https://raw.githubusercontent.com/NikoWB69/ao3/main/basemap/install.lua install.lua
install
```
That downloads `basemap.lua`, `survey.lua` and `scanpost.lua`. Run the same two lines on any turtle or scan post computer.

## Underground bases
Underground is the default view. Instead of the surface (which would just be solid rock), the map is a
**floor-plan cutaway** at the scanner's height + 1. Colours:
- **black** = empty air or never scanned
- **teal-slate** = natural rock (stone, deepslate, dirt, ores...). Lit teal at the cut height, dark teal below it.
  Solid rock buried inside the scan is drawn too, so rock always reads as rock and never as empty space.
- **light grey** = built stone and bricks, **orange/brown** = wood, **magenta/purple** = modded machines,
  **red** = lava and light sources, **blue** = water and glass
Use `Y+` / `Y-` to move up and down through the floors, `Top` for the surface view, `Fit` to frame everything,
and `basemap underground off` for the surface view as the default.

A turtle can't fly through tunnels, so for a big underground base use **scan posts** instead: a computer
with a Geo Scanner and a **Wireless or Ender Modem** in each area (use different heights for different levels).
Each one reports to the map computer, so the whole base builds up on the table.
```
scanpost 120 40 -300
```
That is the post's own coordinates (F3). Add a radius and an interval if you like: `scanpost 120 40 -300 16 60`
rescans every 60 seconds, `0` scans once. Name the file `startup` to resume after a reboot.
A scan covers a cube around the post, so a post also sees the floors above and below it within the radius.

**The map computer needs a Wireless or Ender Modem too**, on a free side of the computer itself. A wired modem or
a peripheral hub does not count. When `basemap` starts it prints `This computer is #N` and says whether it found
a wireless modem. A Wireless Modem reaches about 64 blocks; an Ender Modem reaches any distance in the same
dimension. If a post says "Can't find the basemap computer", give it the ID directly as the 6th argument:
```
scanpost 404 -34 1513 16 60 N
```

## Use
```
basemap
```
- `basemap origin X Y Z` - set the scanner's real coordinates (from F3) so the map and the block
  readouts use world coordinates. Do this once, before scanning.
- `basemap radius N` - scan radius. Must not be above what the mod's config allows.
- `basemap reset` - forget the saved map. Do this after changing the origin or upgrading from an older version, then scan again.

### Open-air bases: mapping with a turtle
Place the turtle somewhere open, facing a known direction, with fuel in its inventory, and run:
```
survey 60 north 120 64 -300
```
That covers 60 blocks out from the turtle in every direction. `north` is the way it faces now, and
`120 64 -300` are its real coordinates. It flies a snake pattern about 10 blocks up, scans, sends
each scan to the map computer, and lands back where it started. It never digs; it climbs over
anything in its way. Needed fuel is estimated up front.

## Monitor controls
Tap the buttons along the bottom:
- `Scan` scan now. `Auto` rescans every 30 seconds so the map updates as you build.
- `+` `-` zoom. `<` `^` `v` `>` pan. `Fit` shows the whole base.
- `Y+` `Y-` cut the map at a height (see each floor of a multi-storey base). `Top` goes back to the surface view.
- `Rot` turns the map 90 degrees. Floor monitors have no fixed "up", so press it until north is where you want it.
- `Grid` shows a 16-block grid.
- Tap anywhere on the map to see the block's coordinates and name.

Keyboard on the computer: arrow keys pan, `+` `-` zoom, `[` `]` height, `r` rotate, `s` scan, `f` fit, `g` grid, `a` auto.

## Notes
- Blocks that touch air are stored with their real type; solid blocks buried inside the rock are stored as
  compact ranges, so the file stays small.
- Colours are by block family (grass, water, stone, wood, earth, snow, glass, light/lava, and
  everything else for machines and modded blocks). Darker shade means lower down.
- Rescanning an area replaces what was stored there, so removed blocks disappear from the map.
- The map is saved to `/basemap.db` on the computer.
