-- worldmap.lua - a live world map that shows where every player is.
-- For ComputerCraft: Tweaked + Advanced Peripherals (Player Detector) on an Advanced Monitor / monitor table.
--
--   worldmap                       run the map
--   worldmap add <name> <x> <z> [overworld|nether|end]   pin a landmark (e.g. your base)
--   worldmap del <name>            remove a landmark
--   worldmap list                  list landmarks
--
--   worldmap origin X Y Z          where the Geo Scanner next to this computer really is (F3)
--   worldmap reset                 forget the drawn terrain
--
-- Players come from the Player Detector. The land under them is drawn from block scans: a Geo Scanner on
-- this computer (Scan button), scan posts (scanpost.lua) and survey turtles (survey.lua) that reach it by
-- modem. Players are listed on the right; tap a name to follow that player.

local VERSION = "1.0"
local CFG_FILE = "/worldmap.cfg"
local DB_FILE = "/worldmap.db"
local POLL_SECS = 2
local TERRAIN_DIM = "minecraft:overworld" -- scans carry no dimension, so the land is shown in the overworld

local cfg = { zi = 6, cx = 0, cz = 0, rot = 0, grid = true, trails = true, scale = 0.5, dim = nil,
  landmarks = {}, colors = {}, fitted = false, terrain = true, ox = 0, oy = 0, oz = 0, radius = 16 }

local function loadCfg()
  if fs.exists(CFG_FILE) then
    local f = fs.open(CFG_FILE, "r")
    local t = textutils.unserialize(f.readAll())
    f.close()
    if type(t) == "table" then for k, v in pairs(t) do cfg[k] = v end end
  end
end

local function saveCfg()
  local f = fs.open(CFG_FILE, "w")
  if not f then return end
  f.write(textutils.serialize(cfg))
  f.close()
end

---------------------------------------------------------------------------
-- Dimensions
---------------------------------------------------------------------------

local DIM_ALIAS = { overworld = "minecraft:overworld", nether = "minecraft:the_nether", the_nether = "minecraft:the_nether",
  ["end"] = "minecraft:the_end", the_end = "minecraft:the_end" }

local function dimLabel(d)
  local s = tostring(d or "?")
  s = s:gsub("^.*:", "")
  s = s:gsub("_", " ")
  return s:sub(1, 1):upper() .. s:sub(2)
end

---------------------------------------------------------------------------
-- Palette: 16 slots. Players get the 8 bright ones.
---------------------------------------------------------------------------

-- 16 slots: 7 bright ones for players, the rest for the land and the interface.
local PALETTE = {
  [colors.black] = 0x0b0e14, [colors.purple] = 0x1e2738, [colors.gray] = 0x4f5663, [colors.lightGray] = 0xaab2be,
  [colors.white] = 0xf2f4f8, [colors.green] = 0x2f6a35, [colors.brown] = 0x7a5a34, [colors.blue] = 0x24508f,
  [colors.pink] = 0x8a5a7a,
  [colors.red] = 0xff5a4a, [colors.orange] = 0xffa24a, [colors.yellow] = 0xf5e050, [colors.lime] = 0x6bff6b,
  [colors.cyan] = 0x4ae8e8, [colors.lightBlue] = 0x5aa8ff, [colors.magenta] = 0xff6bff,
}
local BG, GRID, GRID_MAJOR, AXIS, UI = colors.black, colors.purple, colors.gray, colors.pink, colors.purple
local PLAYER_COLORS = { colors.red, colors.orange, colors.yellow, colors.lime, colors.cyan, colors.lightBlue,
  colors.magenta }

local BLC = {}
local function bl(c)
  local b = BLC[c]
  if not b then b = colors.toBlit(c); BLC[c] = b end
  return b
end

---------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------

local detector
local players = {}       -- name -> { x, y, z, dim, color, trail = { {x,z}... } }
local lastErr
local follow             -- name of the player the view follows

local function colorFor(name)
  local c = cfg.colors[name]
  if not c then
    local used = {}
    for _, v in pairs(cfg.colors) do used[v] = (used[v] or 0) + 1 end
    local best, bestN = 1, 1e9
    for i = 1, #PLAYER_COLORS do
      if (used[i] or 0) < bestN then best, bestN = i, used[i] or 0 end
    end
    c = best
    cfg.colors[name] = c
  end
  return PLAYER_COLORS[c]
end

local function poll()
  if not detector then return false end
  local ok, list = pcall(detector.getOnlinePlayers)
  if not ok or type(list) ~= "table" then
    lastErr = "getOnlinePlayers failed: " .. tostring(list)
    return false
  end
  lastErr = nil
  local fn = detector.getPlayerPos or detector.getPlayer
  local seen = {}
  for _, name in ipairs(list) do
    if type(name) == "string" and fn then
      local ok2, res = pcall(fn, name)
      if ok2 and type(res) == "table" and type(res.x) == "number" and type(res.z) == "number" then
        local p = players[name]
        local dim = type(res.dimension) == "string" and res.dimension or "minecraft:overworld"
        if not p then p = { trail = {} }; players[name] = p end
        if p.dim ~= dim then p.trail = {} end
        p.x, p.y, p.z, p.dim = res.x, res.y or 0, res.z, dim
        p.color = colorFor(name)
        local last = p.trail[#p.trail]
        if not last or math.abs(last[1] - p.x) + math.abs(last[2] - p.z) >= 4 then
          p.trail[#p.trail + 1] = { p.x, p.z }
          if #p.trail > 60 then table.remove(p.trail, 1) end
        end
        seen[name] = true
      end
    end
  end
  for name in pairs(players) do
    if not seen[name] then players[name] = nil end
  end
  return true
end

local function sortedNames()
  local t = {}
  for n in pairs(players) do t[#t + 1] = n end
  table.sort(t, function(a, b) return a:lower() < b:lower() end)
  return t
end

-- dimensions that currently hold a player or a landmark, overworld first
local function dimList()
  local set, list = {}, {}
  local function add(d) if d and not set[d] then set[d] = true; list[#list + 1] = d end end
  for _, p in pairs(players) do add(p.dim) end
  for _, l in ipairs(cfg.landmarks) do add(l.dim) end
  table.sort(list, function(a, b)
    if a == "minecraft:overworld" then return b ~= a end
    if b == "minecraft:overworld" then return false end
    return a < b
  end)
  return list
end

local function ensureDim()
  local list = dimList()
  if #list == 0 then return end
  for _, d in ipairs(list) do if d == cfg.dim then return end end
  -- the selected dimension is empty now: prefer the followed player's, else the most populated
  if follow and players[follow] then cfg.dim = players[follow].dim; return end
  local counts, best, bestN = {}, list[1], -1
  for _, p in pairs(players) do counts[p.dim] = (counts[p.dim] or 0) + 1 end
  for _, d in ipairs(list) do
    if (counts[d] or 0) > bestN then best, bestN = d, counts[d] or 0 end
  end
  cfg.dim = best
end

local function visiblePlayers()
  local t = {}
  for _, n in ipairs(sortedNames()) do
    if players[n].dim == cfg.dim then t[#t + 1] = n end
  end
  return t
end

---------------------------------------------------------------------------
-- Terrain: the top block of every scanned column
---------------------------------------------------------------------------

local names, nameId = {}, {}
local cols = {}            -- cols[x][z] = { y, id }
local tcount, terrainVer, dirty = 0, 0, false

local function idFor(name)
  local id = nameId[name]
  if not id then id = #names + 1; names[id] = name; nameId[name] = id end
  return id
end

local function isAir(name)
  return name == "minecraft:air" or name == "minecraft:cave_air" or name == "minecraft:void_air"
end

local function anyOf(n, list)
  for _, s in ipairs(list) do if n:find(s, 1, true) then return true end end
  return false
end

local function terrainColorOf(name)
  local ns = name:match("^([^:]+):") or "minecraft"
  local n = name:gsub("^[^:]*:", "")
  if anyOf(n, { "water", "kelp", "seagrass", "bubble", "ice" }) then return colors.blue end
  if anyOf(n, { "snow", "powder" }) then return colors.white end
  if anyOf(n, { "grass", "leaves", "moss", "fern", "flower", "vine", "sapling", "wheat", "carrots", "potatoes",
        "crop", "bush", "tulip", "dandelion", "poppy", "mushroom", "azalea", "cactus", "bamboo", "lily" }) then return colors.green end
  if anyOf(n, { "planks", "log", "wood", "door", "fence", "dirt", "sand", "gravel", "clay", "mud", "farmland", "path",
        "terracotta", "podzol", "mycelium", "lava", "magma", "coal", "scaffolding" }) then return colors.brown end
  if ns ~= "minecraft" then return colors.lightGray end
  if anyOf(n, { "stone", "cobble", "deepslate", "andesite", "diorite", "granite", "tuff", "basalt", "blackstone",
        "netherrack", "obsidian", "bedrock", "ore", "calcite", "dripstone" }) then return colors.gray end
  return colors.lightGray
end

local idColor = {}
local function colorOfId(id)
  local c = idColor[id]
  if not c then c = terrainColorOf(names[id] or ""); idColor[id] = c end
  return c
end

local function putTop(x, y, z, id)
  local row = cols[x]
  if not row then row = {}; cols[x] = row end
  local c = row[z]
  if not c then row[z] = { y, id }; tcount = tcount + 1
  elseif y > c[1] then c[1], c[2] = y, id end
end

-- Forget the columns whose top lies inside a scan cube, so a rescan replaces what was there.
local function clearCube(cx, cy, cz, r)
  for x = cx - r, cx + r do
    local row = cols[x]
    if row then
      for z = cz - r, cz + r do
        local c = row[z]
        if c and c[1] >= cy - r and c[1] <= cy + r then row[z] = nil; tcount = tcount - 1 end
      end
      if next(row) == nil then cols[x] = nil end
    end
  end
end

local function normBlock(b)
  if type(b) ~= "table" then return nil end
  local name = b.name or b.block or b.id
  if type(name) ~= "string" then return nil end
  if type(b.x) ~= "number" or type(b.y) ~= "number" or type(b.z) ~= "number" then return nil end
  return b.x, b.y, b.z, name
end

local function ingestLocal(blocks, ox, oy, oz, r)
  clearCube(ox, oy, oz, r)
  local n = 0
  for i, raw in ipairs(blocks) do
    local x, y, z, name = normBlock(raw)
    if name and not isAir(name) then putTop(ox + x, oy + y, oz + z, idFor(name)); n = n + 1 end
    if i % 5000 == 0 then sleep(0) end
  end
  terrainVer = terrainVer + 1
  dirty = true
  return n
end

local function saveDb()
  local f = fs.open(DB_FILE, "w")
  if not f then return end
  f.writeLine("worldmap1")
  f.writeLine(tostring(#names))
  for i = 1, #names do f.writeLine(names[i]) end
  local n = 0
  for x, row in pairs(cols) do
    local zs = {}
    for z in pairs(row) do zs[#zs + 1] = z end
    table.sort(zs)
    local i = 1
    while i <= #zs do -- runs of neighbouring columns with the same top block: "x z0 z1 y id"
      local z0 = zs[i]
      local c = row[z0]
      local j = i
      while zs[j + 1] == zs[j] + 1 and row[zs[j + 1]][1] == c[1] and row[zs[j + 1]][2] == c[2] do j = j + 1 end
      f.writeLine(x .. " " .. z0 .. " " .. zs[j] .. " " .. c[1] .. " " .. c[2])
      i = j + 1
      n = n + 1
      if n % 3000 == 0 then sleep(0) end
    end
  end
  f.close()
end

local function loadDb()
  if fs.exists(DB_FILE) then
    local f = fs.open(DB_FILE, "r")
    if f.readLine() == "worldmap1" then
      local nn = tonumber(f.readLine()) or 0
      for _ = 1, nn do idFor(f.readLine()) end
      local n = 0
      while true do
        local line = f.readLine()
        if not line then break end
        local x, z0, z1, y, id = line:match("^(-?%d+) (-?%d+) (-?%d+) (-?%d+) (%d+)$")
        if x then
          for z = tonumber(z0), tonumber(z1) do putTop(tonumber(x), tonumber(y), z, tonumber(id)) end
        end
        n = n + 1
        if n % 3000 == 0 then sleep(0) end
      end
    end
    f.close()
  elseif fs.exists("/basemap.db") then
    -- first run: borrow the terrain the basemap program already scanned
    local f = fs.open("/basemap.db", "r")
    local head = f.readLine()
    if head == "basemap1" or head == "basemap2" then
      local nn = tonumber(f.readLine()) or 0
      local old = {}
      for i = 1, nn do old[i] = f.readLine() end
      local n = 0
      while true do
        local line = f.readLine()
        if not line then break end
        local x, z, rest = line:match("^(-?%d+) (-?%d+) (.*)$")
        if x then
          for y, id in (rest:match("^[^;]*")):gmatch("(-?%d+):(%d+)") do
            if old[tonumber(id)] then putTop(tonumber(x), tonumber(y), tonumber(z), idFor(old[tonumber(id)])) end
          end
        end
        n = n + 1
        if n % 3000 == 0 then sleep(0) end
      end
      if tcount > 0 then dirty = true end
    end
    f.close()
  end
end

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local ZOOMS = { 0.5, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512 } -- blocks per pixel
local V = { cx = 0, cz = 0, zi = 6, rot = 0 }
local STEPS = { 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768 }

local function rotv(dx, dz, r)
  if r == 0 then return dx, dz
  elseif r == 1 then return -dz, dx
  elseif r == 2 then return -dx, -dz
  end
  return dz, -dx
end

local scanner
local mon
local mw, mh = 0, 0
local msg, msgUntil = nil, 0
local bar, mapW, panelW = nil, 0, 0
local panelHits = {}

local function flash(text, secs)
  msg, msgUntil = text, os.clock() + (secs or 6)
  os.startTimer((secs or 6) + 0.2)
end

local function mapPixels()
  local rows = mh - 1 - (bar and bar.rows or 1)
  return math.max(1, mapW) * 2, math.max(1, rows) * 3, rows
end

-- world -> pixel on the map (unclipped)
local function toPixel(x, z)
  local pw, ph = mapPixels()
  local bpp = ZOOMS[V.zi]
  local sx, sz = rotv(x - V.cx, z - V.cz, (4 - V.rot) % 4)
  return math.floor(pw / 2 + sx / bpp), math.floor(ph / 2 + sz / bpp)
end

local function fit()
  local names = visiblePlayers()
  local pts = {}
  for _, n in ipairs(names) do pts[#pts + 1] = { players[n].x, players[n].z } end
  if #pts == 0 then
    for _, l in ipairs(cfg.landmarks) do if l.dim == cfg.dim then pts[#pts + 1] = { l.x, l.z } end end
  end
  if #pts == 0 then V.cx, V.cz, V.zi = 0, 0, 6; return end
  local x1, x2, z1, z2 = 1e12, -1e12, 1e12, -1e12
  for _, p in ipairs(pts) do
    x1, x2 = math.min(x1, p[1]), math.max(x2, p[1])
    z1, z2 = math.min(z1, p[2]), math.max(z2, p[2])
  end
  local pw, ph = mapPixels()
  local sx, sz = x2 - x1 + 40, z2 - z1 + 40
  if V.rot % 2 == 1 then sx, sz = sz, sx end
  local need = math.max(sx / (pw * 0.8), sz / (ph * 0.8), 4) -- never closer than 1 pixel = 4 blocks
  V.zi = #ZOOMS
  for i, z in ipairs(ZOOMS) do if z >= need then V.zi = i; break end end
  V.cx, V.cz = (x1 + x2) / 2, (z1 + z2) / 2
  follow = nil
end

---------------------------------------------------------------------------
-- Background layer (grid), cached until the view changes
---------------------------------------------------------------------------

local bgSig, bgRows

local function lineIn(w, bpp, step)
  return math.floor((w - bpp / 2) / step) ~= math.floor((w + bpp / 2) / step)
end

local function buildBg(pw, ph)
  local showLand = cfg.terrain and (cfg.dim == nil or cfg.dim == TERRAIN_DIM)
  local sig = table.concat({ V.cx, V.cz, V.zi, V.rot, tostring(cfg.grid), pw, ph, tostring(showLand), terrainVer }, "|")
  if sig == bgSig then return bgRows end
  local bpp = ZOOMS[V.zi]
  local step = STEPS[#STEPS]
  for _, s in ipairs(STEPS) do if s / bpp >= 12 then step = s; break end end
  local major = step * 4
  local rows = {}
  for py = 0, ph - 1 do
    local row = {}
    local dz = (py + 0.5 - ph / 2) * bpp
    for px = 0, pw - 1 do
      local c = BG
      if cfg.grid then
        local dx = (px + 0.5 - pw / 2) * bpp
        local rx, rz = rotv(dx, dz, V.rot)
        local wx, wz = V.cx + rx, V.cz + rz
        if (wx - bpp / 2 <= 0 and 0 < wx + bpp / 2) or (wz - bpp / 2 <= 0 and 0 < wz + bpp / 2) then c = AXIS
        elseif lineIn(wx, bpp, major) or lineIn(wz, bpp, major) then c = GRID_MAJOR
        elseif lineIn(wx, bpp, step) or lineIn(wz, bpp, step) then c = GRID end
      end
      row[px] = c
    end
    rows[py] = row
    if py % 24 == 23 then sleep(0) end
  end
  if showLand then
    local R = math.max(pw, ph) * bpp * 0.75 + 2
    local s = math.max(1, math.ceil(1 / bpp - 1e-9))
    local inv = (4 - V.rot) % 4
    local seen = 0
    for x, row in pairs(cols) do
      if x >= V.cx - R and x <= V.cx + R then
        for z, c in pairs(row) do
          if z >= V.cz - R and z <= V.cz + R then
            local sx, sz = rotv(x + 0.5 - V.cx, z + 0.5 - V.cz, inv)
            local px = math.floor(pw / 2 + sx / bpp - s / 2 + 0.5)
            local py = math.floor(ph / 2 + sz / bpp - s / 2 + 0.5)
            local col = colorOfId(c[2])
            for dy = 0, s - 1 do
              local r = rows[py + dy]
              if r then
                for dx = 0, s - 1 do
                  if px + dx >= 0 and px + dx < pw then r[px + dx] = col end
                end
              end
            end
          end
          seen = seen + 1
          if seen % 20000 == 0 then sleep(0) end
        end
      end
    end
  end
  bgSig, bgRows = sig, rows
  return rows
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

local function layoutBar(btns, width)
  local rows, x, rects = 1, 2, {}
  for _, b in ipairs(btns) do
    if b.show ~= false then
      local w = #b.label + 2
      if x + w - 1 > width - 1 and x > 2 then rows = rows + 1; x = 2 end
      rects[#rects + 1] = { x1 = x, x2 = x + w - 1, row = rows, id = b.id, label = b.label, style = b.style }
      x = x + w + 1
    end
  end
  return { rows = rows, rects = rects }
end

local function buttons()
  return {
    { label = "Scan", id = "scan", style = "play", show = scanner ~= nil },
    { label = "+", id = "zin" }, { label = "-", id = "zout" },
    { label = "<", id = "pl" }, { label = "^", id = "pu" }, { label = "v", id = "pd" }, { label = ">", id = "pr" },
    { label = "Fit", id = "fit" }, { label = "Dim", id = "dim" }, { label = "Rot", id = "rot" },
    { label = "Land", id = "land", style = cfg.terrain and "play" or nil },
    { label = "Grid", id = "grid", style = cfg.grid and "play" or nil },
    { label = "Trail", id = "trail", style = cfg.trails and "play" or nil },
  }
end

local function drawBar()
  local top = mh - bar.rows + 1
  bar.top = top
  mon.setBackgroundColor(BG)
  for r = 0, bar.rows - 1 do mon.setCursorPos(1, top + r); mon.clearLine() end
  for _, r in ipairs(bar.rects) do
    local bg = r.style == "play" and colors.green or colors.blue
    mon.setBackgroundColor(bg); mon.setTextColor(colors.white)
    mon.setCursorPos(r.x1, top + r.row - 1)
    mon.write(" " .. r.label .. " ")
  end
end

local function barHit(x, y)
  if not bar or not bar.top then return nil end
  local row = y - bar.top + 1
  if row < 1 or row > bar.rows then return nil end
  for _, r in ipairs(bar.rects) do
    if r.row == row and x >= r.x1 and x <= r.x2 then return r.id end
  end
  return nil
end

---------------------------------------------------------------------------
-- Rendering (teletext characters: 2x3 square "pixels" per character)
---------------------------------------------------------------------------

local function fmt(n) return tostring(math.floor(n + 0.5)) end

local function render()
  mw, mh = mon.getSize()
  bar = layoutBar(buttons(), mw)
  panelW = mw >= 40 and math.min(26, math.floor(mw * 0.3)) or 0
  mapW = mw - panelW
  local top, bottom = 2, mh - bar.rows
  local rows = bottom - top + 1
  mon.setCursorBlink(false)
  panelHits = {}

  ensureDim()
  if follow and players[follow] and players[follow].dim == cfg.dim then
    V.cx, V.cz = players[follow].x, players[follow].z
  end
  local names = visiblePlayers()

  if rows >= 1 and mapW >= 4 then
    local pw, ph = mapW * 2, rows * 3
    local bg = buildBg(pw, ph)
    -- overlay: trails < landmarks < players
    local O = {}
    local function dot(px, py, c, size)
      for dy = 0, size - 1 do
        for dx = 0, size - 1 do
          local x, y = px + dx, py + dy
          if x >= 0 and x < pw and y >= 0 and y < ph then O[y * 8192 + x] = c end
        end
      end
    end
    if cfg.trails then
      for _, n in ipairs(names) do
        for _, t in ipairs(players[n].trail) do
          local px, py = toPixel(t[1], t[2])
          dot(px, py, players[n].color, 1)
        end
      end
    end
    local labels = {}
    for _, l in ipairs(cfg.landmarks) do
      if l.dim == cfg.dim then
        local px, py = toPixel(l.x, l.z)
        dot(px - 1, py, colors.white, 1); dot(px + 1, py, colors.white, 1)
        dot(px, py - 1, colors.white, 1); dot(px, py + 1, colors.white, 1)
        labels[#labels + 1] = { px = px, py = py, text = l.name, fg = colors.lightBlue, fgDim = true }
      end
    end
    for _, n in ipairs(names) do
      local p = players[n]
      local px, py = toPixel(p.x, p.z)
      dot(px - 1, py - 1, colors.white, 4)
      dot(px, py, p.color, 2)
      labels[#labels + 1] = { px = px, py = py, text = n, fg = p.color }
    end

    local P = {}
    for cy = 1, rows do
      local chars, fgs, bgs = {}, {}, {}
      local py0 = (cy - 1) * 3
      for cx = 1, mapW do
        local px0 = (cx - 1) * 2
        for i = 0, 5 do
          local px, py = px0 + (i % 2), py0 + math.floor(i / 2)
          P[i + 1] = O[py * 8192 + px] or bg[py][px]
        end
        local b6 = P[6]
        local fg, best = b6, 0
        for i = 1, 5 do
          local c = P[i]
          if c ~= b6 then
            local nn = 0
            for j = 1, 5 do if P[j] == c then nn = nn + 1 end end
            if nn > best then best, fg = nn, c end
          end
        end
        local bits = 0
        for i = 1, 5 do if P[i] ~= b6 then bits = bits + 2 ^ (i - 1) end end
        chars[cx] = string.char(128 + bits)
        fgs[cx] = bl(fg)
        bgs[cx] = bl(b6)
      end
      mon.setCursorPos(1, top + cy - 1)
      mon.blit(table.concat(chars), table.concat(fgs), table.concat(bgs))
      if cy % 10 == 0 then sleep(0) end
    end
    -- name labels, to the right of the marker (left if it would run off the map)
    mon.setBackgroundColor(BG)
    local placed = {}
    for _, lb in ipairs(labels) do
      local cx0 = math.floor(lb.px / 2) + 3
      local text = lb.text
      if cx0 + #text - 1 > mapW then cx0 = math.floor(lb.px / 2) - #text end
      -- nudge down a row (up to 3) when another label already sits there
      for shift = 0, 3 do
        local cy0 = top + math.floor(lb.py / 3) + shift
        local clash = false
        for _, q in ipairs(placed) do
          if q.row == cy0 and cx0 <= q.c2 + 1 and cx0 + #text - 1 >= q.c1 - 1 then clash = true; break end
        end
        if not clash then
          if cy0 >= top and cy0 <= bottom and cx0 >= 1 and cx0 + #text - 1 <= mapW then
            mon.setTextColor(lb.fg)
            mon.setCursorPos(cx0, cy0)
            mon.write(text)
            placed[#placed + 1] = { row = cy0, c1 = cx0, c2 = cx0 + #text - 1 }
          end
          break
        end
      end
    end
  else
    mon.setBackgroundColor(BG)
    for y = top, bottom do mon.setCursorPos(1, y); mon.clearLine() end
  end

  -- player panel
  if panelW > 0 then
    mon.setBackgroundColor(UI)
    for y = top, bottom do mon.setCursorPos(mapW + 1, y); mon.write(string.rep(" ", panelW)) end
    local y = top
    local others = 0
    for _, n in ipairs(sortedNames()) do if players[n].dim ~= cfg.dim then others = others + 1 end end
    if not detector then
      mon.setTextColor(colors.orange)
      local lines = { "No Player", "Detector found.", "Put one next to", "this computer." }
      for i, ln in ipairs(lines) do mon.setCursorPos(mapW + 2, top + i - 1); mon.write(ln:sub(1, panelW - 1)) end
    else
      for _, n in ipairs(names) do
        if y + 1 > bottom then break end
        local p = players[n]
        local bgc = (follow == n) and colors.blue or UI
        mon.setBackgroundColor(bgc)
        mon.setCursorPos(mapW + 1, y); mon.write(string.rep(" ", panelW))
        mon.setCursorPos(mapW + 1, y + 1); mon.write(string.rep(" ", panelW))
        mon.setTextColor(p.color); mon.setCursorPos(mapW + 2, y); mon.write(("\7 " .. n):sub(1, panelW - 2))
        mon.setTextColor(colors.lightGray); mon.setCursorPos(mapW + 2, y + 1)
        mon.write((fmt(p.x) .. ", " .. fmt(p.z) .. "  y" .. fmt(p.y)):sub(1, panelW - 2))
        panelHits[y], panelHits[y + 1] = n, n
        y = y + 2
      end
      mon.setBackgroundColor(UI); mon.setTextColor(colors.lightGray)
      if #names == 0 and y <= bottom then
        mon.setCursorPos(mapW + 2, y); mon.write(("nobody in " .. dimLabel(cfg.dim)):sub(1, panelW - 2)); y = y + 1
      end
      if others > 0 and y <= bottom then
        mon.setCursorPos(mapW + 2, bottom); mon.write(("+" .. others .. " in other dims (Dim)"):sub(1, panelW - 2))
      end
    end
  end

  -- status row
  mon.setBackgroundColor(UI); mon.setTextColor(colors.white)
  mon.setCursorPos(1, 1); mon.clearLine()
  local text
  if msg and os.clock() < msgUntil then
    text = msg
  elseif not detector then
    text = "World map: no Player Detector attached"
  elseif lastErr then
    text = lastErr
  else
    text = "World map | " .. dimLabel(cfg.dim) .. " | 1px=" .. ZOOMS[V.zi] .. "b | " .. #names .. " player" ..
        (#names == 1 and "" or "s") .. (follow and (" | following " .. follow) or "")
  end
  mon.setCursorPos(2, 1); mon.write(text:sub(1, mw - 2))
  drawBar()
end

---------------------------------------------------------------------------
-- Scans: local Geo Scanner, and scan posts / survey turtles over the modem
---------------------------------------------------------------------------

local modemState = "none"
local SCAN_NAMES = { "scan", "scanBlocks", "scanArea", "blocks" }

local function methodList()
  local ok, list = pcall(peripheral.getMethods, peripheral.getName(scanner))
  return ok and type(list) == "table" and table.concat(list, ", ") or "?"
end

local function localScan()
  if not scanner then return false, "no Geo Scanner attached" end
  local fn
  for _, n in ipairs(SCAN_NAMES) do
    if type(scanner[n]) == "function" then fn = scanner[n]; break end
  end
  if not fn then return false, "scanner has no scan method, it offers: " .. methodList() end
  local r = math.max(1, math.min(48, cfg.radius or 16))
  local blocks, err = fn(r)
  if type(blocks) ~= "table" then return false, tostring(err or "scanner returned nothing") end
  return true, ingestLocal(blocks, cfg.ox, cfg.oy, cfg.oz, r)
end

local function handleRemote(sender, m)
  if type(m) ~= "table" or m.type ~= "scan" or type(m.data) ~= "string" then return false end
  if m.part == 1 and type(m.cx) == "number" and type(m.cy) == "number" and type(m.cz) == "number"
      and type(m.r) == "number" then
    clearCube(m.cx, m.cy, m.cz, m.r)
  end
  for line in m.data:gmatch("[^\n]+") do
    local x, y, z, n = line:match("^(-?%d+) (-?%d+) (-?%d+) (%d+)$")
    if x then
      local name = m.names and m.names[tonumber(n)]
      if name and not isAir(name) then putTop(tonumber(x), tonumber(y), tonumber(z), idFor(name)) end
    end
  end
  pcall(rednet.send, sender, { ok = true, part = m.part }, "basemap_ack")
  terrainVer = terrainVer + 1
  dirty = true
  if m.part == m.parts then flash("Scan received from #" .. sender .. " at " .. tostring(m.cx) .. "," .. tostring(m.cy) .. "," .. tostring(m.cz)) end
  return true
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local function panBy(dxPx, dyPx)
  local bpp = ZOOMS[V.zi]
  local rx, rz = rotv(dxPx * bpp, dyPx * bpp, V.rot)
  V.cx, V.cz = V.cx + rx, V.cz + rz
  follow = nil
end

local function act(id)
  local pwHalf = mapW * 2 / 4
  local phHalf = (mh - 2) * 3 / 4
  if id == "zin" then V.zi = math.max(1, V.zi - 1)
  elseif id == "zout" then V.zi = math.min(#ZOOMS, V.zi + 1)
  elseif id == "pl" then panBy(-pwHalf, 0)
  elseif id == "pr" then panBy(pwHalf, 0)
  elseif id == "pu" then panBy(0, -phHalf)
  elseif id == "pd" then panBy(0, phHalf)
  elseif id == "fit" then fit()
  elseif id == "scan" then
    flash("Scanning...", 30)
    render()
    local ok, res = localScan()
    if ok then
      flash("Scan done: " .. res .. " blocks, " .. tcount .. " columns of land", 6)
      if V.cx == 0 and V.cz == 0 and #visiblePlayers() == 0 then V.cx, V.cz, V.zi = cfg.ox, cfg.oz, 3 end
    else
      flash("Scan failed: " .. res, 10)
    end
  elseif id == "land" then cfg.terrain = not cfg.terrain; saveCfg()
  elseif id == "rot" then V.rot = (V.rot + 1) % 4; cfg.rot = V.rot; saveCfg()
  elseif id == "grid" then cfg.grid = not cfg.grid; saveCfg()
  elseif id == "trail" then cfg.trails = not cfg.trails; saveCfg()
  elseif id == "dim" then
    local list = dimList()
    if #list > 1 then
      local at = 1
      for i, d in ipairs(list) do if d == cfg.dim then at = i end end
      cfg.dim = list[at % #list + 1]
      follow = nil
      fit()
      saveCfg()
    else
      flash("Only one dimension has players or landmarks", 3)
    end
  end
  cfg.zi, cfg.cx, cfg.cz = V.zi, V.cx, V.cz
end

local KEYMAP = { s = "scan", l = "land", ["+"] = "zin", ["="] = "zin", ["-"] = "zout", r = "rot", f = "fit", g = "grid", t = "trail", d = "dim" }

local function onTouch(x, y)
  local id = barHit(x, y)
  if id then return act(id) end
  if panelW > 0 and x > mapW and panelHits[y] then
    local n = panelHits[y]
    if follow == n then follow = nil else follow = n end
    return
  end
  -- a tap on the map selects the nearest player within a few characters
  local px, py = (x - 1) * 2 + 1, (y - 2) * 3 + 1.5
  local best, bestD = nil, 12
  for _, n in ipairs(visiblePlayers()) do
    local qx, qy = toPixel(players[n].x, players[n].z)
    local d = math.abs(qx - px) + math.abs(qy - py)
    if d < bestD then best, bestD = n, d end
  end
  if best then
    local p = players[best]
    flash(best .. "  " .. fmt(p.x) .. ", " .. fmt(p.y) .. ", " .. fmt(p.z) .. "  " .. dimLabel(p.dim), 8)
  end
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local function setup()
  mon = peripheral.find("monitor")
  if mon then
    if not mon.isColor() then error("These monitors are not Advanced Monitors (gold). Colour is required.", 0) end
    mon.setTextScale(cfg.scale or 0.5)
  else
    mon = term.current()
    if not mon.isColor() then error("No monitor found and this is not an Advanced Computer.", 0) end
  end
  for c, rgb in pairs(PALETTE) do mon.setPaletteColour(c, rgb) end
  detector = peripheral.find("player_detector") or peripheral.find("playerDetector")
  scanner = peripheral.find("geo_scanner") or peripheral.find("geoScanner")
  modemState = "none"
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "modem" then
      pcall(rednet.open, n)
      local ok, wl = pcall(peripheral.call, n, "isWireless")
      if ok and wl then modemState = "wireless"
      elseif modemState == "none" then modemState = "wired" end
    end
  end
  if rednet.isOpen() then pcall(rednet.host, "basemap", "map1") end
  mw, mh = mon.getSize()
  V.cx, V.cz, V.zi, V.rot = cfg.cx or 0, cfg.cz or 0, cfg.zi or 6, cfg.rot or 0
end

local function cleanup()
  pcall(function()
    if mon then
      for c in pairs(PALETTE) do mon.setPaletteColour(c, mon.nativePaletteColour(c)) end
      mon.setBackgroundColor(colors.black); mon.clear()
    end
  end)
end

local function run()
  setup()
  loadDb()
  print("worldmap " .. VERSION)
  print(detector and "Player Detector: found" or "Player Detector: NONE. Put an Advanced Peripherals Player Detector next to this computer.")
  print(scanner and "Geo Scanner: found (Scan button; set its position with: worldmap origin X Y Z)" or "Geo Scanner: none (land comes from scan posts / survey turtles)")
  print("This computer is #" .. os.getComputerID() .. ", " .. tcount .. " land columns loaded")
  if modemState == "wireless" then print("Modem: wireless, listening for scan posts and turtles")
  else print("Modem: " .. modemState .. " (scan posts need a Wireless or Ender Modem on this computer)") end
  print("Keys: +/- zoom, arrows pan, f fit, d dimension, r rotate, g grid, t trails, l land, s scan. Ctrl+T quits.")
  local ok = poll()
  ensureDim()
  render()
  if not cfg.fitted and #visiblePlayers() > 0 then fit(); cfg.fitted = true; saveCfg() end
  render()

  local pollTimer = os.startTimer(POLL_SECS)
  local saveTimer = os.startTimer(20)
  while true do
    local ev, a, b, c = os.pullEvent()
    local redraw = true
    if ev == "monitor_touch" then onTouch(b, c)
    elseif ev == "mouse_click" then onTouch(b, c)
    elseif ev == "key" then
      if a == keys.left then act("pl") elseif a == keys.right then act("pr")
      elseif a == keys.up then act("pu") elseif a == keys.down then act("pd")
      else redraw = false end
    elseif ev == "char" then
      local id = KEYMAP[a]
      if id then act(id) else redraw = false end
    elseif ev == "timer" then
      if a == pollTimer then
        poll()
        pollTimer = os.startTimer(POLL_SECS)
      elseif a == saveTimer then
        if dirty then saveDb(); dirty = false end
        saveTimer = os.startTimer(20)
      end
    elseif ev == "rednet_message" then
      if c == "basemap" then handleRemote(a, b) else redraw = false end
    elseif ev == "monitor_resize" then
      mw, mh = mon.getSize()
      bgSig = nil
    else
      redraw = false
    end
    if redraw then render() end
  end
end

local function dimArg(s)
  s = (s or "overworld"):lower()
  return DIM_ALIAS[s] or (s:find(":", 1, true) and s) or ("minecraft:" .. s)
end

local args = { ... }
loadCfg()
if args[1] == "add" and args[2] and tonumber(args[3]) and tonumber(args[4]) then
  local name = args[2]
  for i = #cfg.landmarks, 1, -1 do if cfg.landmarks[i].name == name then table.remove(cfg.landmarks, i) end end
  cfg.landmarks[#cfg.landmarks + 1] = { name = name, x = tonumber(args[3]), z = tonumber(args[4]), dim = dimArg(args[5]) }
  saveCfg()
  print("Pinned " .. name .. " at " .. args[3] .. ", " .. args[4])
elseif args[1] == "del" and args[2] then
  local n = 0
  for i = #cfg.landmarks, 1, -1 do
    if cfg.landmarks[i].name == args[2] then table.remove(cfg.landmarks, i); n = n + 1 end
  end
  saveCfg()
  print(n > 0 and ("Removed " .. args[2]) or ("No landmark called " .. args[2]))
elseif args[1] == "origin" and args[4] then
  cfg.ox, cfg.oy, cfg.oz = tonumber(args[2]) or 0, tonumber(args[3]) or 0, tonumber(args[4]) or 0
  saveCfg()
  print(("Scanner origin set to %d %d %d"):format(cfg.ox, cfg.oy, cfg.oz))
elseif args[1] == "reset" then
  if fs.exists(DB_FILE) then fs.delete(DB_FILE) end
  print("Terrain cleared.")
elseif args[1] == "list" then
  if #cfg.landmarks == 0 then print("No landmarks. Add one: worldmap add Base 120 -300") end
  for _, l in ipairs(cfg.landmarks) do print(l.name .. "  " .. l.x .. ", " .. l.z .. "  " .. dimLabel(l.dim)) end
elseif args[1] == "help" or args[1] == "?" then
  print("worldmap | add <name> <x> <z> [dim] | del <name> | list | origin X Y Z | reset")
else
  local ok, err = pcall(run)
  if dirty then pcall(saveDb) end
  cleanup()
  if not ok and tostring(err) ~= "Terminated" then printError(err) end
end
