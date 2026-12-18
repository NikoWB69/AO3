-- basemap.lua - map your whole base on a table of Advanced Monitors
-- For ComputerCraft: Tweaked + Advanced Peripherals (Geo Scanner)
--
--   basemap                run the map (monitors + optional Geo Scanner next to this computer)
--   basemap origin X Y Z   tell it where the scanner really is (use F3 coordinates)
--   basemap radius N       scan radius (default 16, max 48; the mod's config may cap it lower)
--   basemap underground on|off   floor-plan cutaway view (default on) or surface view
--   basemap reset          forget the saved map
--
-- Turtles running survey.lua can fly over the base and send their scans here by modem.

local VERSION = "1.1"
local DB_FILE, CFG_FILE = "/basemap.db", "/basemap.cfg"

local cfg = { radius = 16, ox = 0, oy = 0, oz = 0, scale = 0.5, rot = 0, grid = false, auto = false, autoSecs = 30 }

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
  f.write(textutils.serialize(cfg))
  f.close()
end

---------------------------------------------------------------------------
-- Block store
---------------------------------------------------------------------------

local names, nameId = {}, {}
local cols = {} -- cols[x][z] = { top = y|nil, v = { [y] = id }, h = { [y] = true }|nil }
-- v = blocks that touch air (drawn with their real type), h = solid blocks buried inside the rock
-- (drawn as plain rock, so solid rock reads as rock instead of empty space).
local count = 0
local bounds = { minX = 1e9, maxX = -1e9, minZ = 1e9, maxZ = -1e9, minY = 1e9, maxY = -1e9 }

local function idFor(name)
  local id = nameId[name]
  if not id then
    id = #names + 1
    names[id] = name
    nameId[name] = id
  end
  return id
end

local function column(x, z)
  local row = cols[x]
  if not row then row = {}; cols[x] = row end
  local c = row[z]
  if not c then c = { v = {} }; row[z] = c end
  return c
end

local function putHidden(x, y, z)
  local c = column(x, z)
  if not c.h then c.h = {} end
  c.h[y] = true
end

local function put(x, y, z, id)
  local c = column(x, z)
  if c.v[y] == nil then count = count + 1 end
  c.v[y] = id
  if not c.top or y > c.top then c.top = y end
  if x < bounds.minX then bounds.minX = x end
  if x > bounds.maxX then bounds.maxX = x end
  if z < bounds.minZ then bounds.minZ = z end
  if z > bounds.maxZ then bounds.maxZ = z end
  if y < bounds.minY then bounds.minY = y end
  if y > bounds.maxY then bounds.maxY = y end
end

local function get(x, z)
  local row = cols[x]
  return row and row[z]
end

-- Forget everything stored inside a scan cube, so rescans also remove demolished blocks.
local function removeCube(cx, cy, cz, r)
  for x = cx - r, cx + r do
    local row = cols[x]
    if row then
      for z = cz - r, cz + r do
        local c = row[z]
        if c then
          for y = cy - r, cy + r do
            if c.v[y] ~= nil then c.v[y] = nil; count = count - 1 end
            if c.h then c.h[y] = nil end
          end
          local top
          for y in pairs(c.v) do if not top or y > top then top = y end end
          c.top = top
          if not top and not (c.h and next(c.h)) then row[z] = nil end
        end
      end
    end
  end
end

local HIDDEN = "basemap:hidden" -- stand-in for solid blocks buried inside the rock

local function K(x, y, z) return ((x + 64) * 128 + (y + 64)) * 128 + (z + 64) end

local function isAir(name)
  return name == "minecraft:air" or name == "minecraft:cave_air" or name == "minecraft:void_air"
end

local function normBlock(b)
  if type(b) ~= "table" then return nil end
  local name = b.name or b.block or b.id
  if type(name) ~= "string" then return nil end
  if type(b.x) ~= "number" or type(b.y) ~= "number" or type(b.z) ~= "number" then return nil end
  return b.x, b.y, b.z, name
end

-- Keep only blocks that touch air (or the edge of the scan). Hidden interior stone is useless on a map.
local function ingestBlocks(blocks, ox, oy, oz, r)
  local have, list = {}, {}
  for _, raw in ipairs(blocks) do
    local x, y, z, name = normBlock(raw)
    if name and not isAir(name) then
      have[K(x, y, z)] = true
      list[#list + 1] = { x = x, y = y, z = z, name = name }
    end
  end
  removeCube(ox, oy, oz, r)
  local n = 0
  for i, b in ipairs(list) do
    local x, y, z = b.x, b.y, b.z
    local exposed = math.abs(x) >= r or math.abs(y) >= r or math.abs(z) >= r
    if not exposed then
      exposed = not (have[K(x + 1, y, z)] and have[K(x - 1, y, z)] and have[K(x, y + 1, z)]
        and have[K(x, y - 1, z)] and have[K(x, y, z + 1)] and have[K(x, y, z - 1)])
    end
    if exposed then put(ox + x, oy + y, oz + z, idFor(b.name)); n = n + 1
    else putHidden(ox + x, oy + y, oz + z) end
    if i % 5000 == 0 then sleep(0) end
  end
  return n
end

local function saveDb()
  local f = fs.open(DB_FILE, "w")
  if not f then return end
  f.writeLine("basemap2")
  f.writeLine(tostring(#names))
  for i = 1, #names do f.writeLine(names[i]) end
  local n = 0
  for x, row in pairs(cols) do
    for z, c in pairs(row) do
      local parts = {}
      for y, id in pairs(c.v) do parts[#parts + 1] = y .. ":" .. id end
      local runs = {}
      if c.h then
        local ys = {}
        for y in pairs(c.h) do ys[#ys + 1] = y end
        table.sort(ys)
        local a, b
        for _, y in ipairs(ys) do
          if a and y == b + 1 then b = y
          else
            if a then runs[#runs + 1] = a .. ".." .. b end
            a, b = y, y
          end
        end
        if a then runs[#runs + 1] = a .. ".." .. b end
      end
      f.writeLine(x .. " " .. z .. " " .. table.concat(parts, ",") .. ";" .. table.concat(runs, ","))
      n = n + 1
      if n % 3000 == 0 then sleep(0) end
    end
  end
  f.close()
end

local function loadDb()
  if not fs.exists(DB_FILE) then return end
  local f = fs.open(DB_FILE, "r")
  local head = f.readLine()
  if head ~= "basemap1" and head ~= "basemap2" then f.close(); return end
  local nn = tonumber(f.readLine()) or 0
  for i = 1, nn do idFor(f.readLine()) end
  local n = 0
  while true do
    local line = f.readLine()
    if not line then break end
    local x, z, rest = line:match("^(-?%d+) (-?%d+) (.*)$")
    if x then
      x, z = tonumber(x), tonumber(z)
      local vpart, hpart = rest:match("^([^;]*);?(.*)$")
      for y, id in vpart:gmatch("(-?%d+):(%d+)") do put(x, tonumber(y), z, tonumber(id)) end
      for a, b in hpart:gmatch("(-?%d+)%.%.(-?%d+)") do
        for y = tonumber(a), tonumber(b) do putHidden(x, y, z) end
      end
    end
    n = n + 1
    if n % 3000 == 0 then sleep(0) end
  end
  f.close()
end

local function resetDb()
  names, nameId, cols, count = {}, {}, {}, 0
  bounds = { minX = 1e9, maxX = -1e9, minZ = 1e9, maxZ = -1e9, minY = 1e9, maxY = -1e9 }
end

---------------------------------------------------------------------------
-- Colours: 8 block families, each with a bright and a dark shade
---------------------------------------------------------------------------

-- 16 slots, every one used. Natural rock gets its own teal-slate pair (cyan = lit, pink = shadow) that is
-- clearly lighter than the empty/unscanned background (black) and clearly different from built stone
-- (neutral light grey). Glass shares the water blues; earth shares wood's dark brown.
local PALETTE = {
  [colors.black] = 0x05070b, [colors.pink] = 0x2e434b, [colors.cyan] = 0x5a8a98,
  [colors.gray] = 0x8c8c8c, [colors.lightGray] = 0xd6d6d6,
  [colors.lime] = 0x6bbf4e, [colors.green] = 0x3a7a35, [colors.lightBlue] = 0x4a9be0,
  [colors.blue] = 0x2a50a0, [colors.orange] = 0xd8934a, [colors.brown] = 0x7a4e2c,
  [colors.yellow] = 0xe6d58c, [colors.magenta] = 0xc064d6,
  [colors.purple] = 0x70408a, [colors.red] = 0xe8502c,
  [colors.white] = 0xf8f4ea,
}
local BG = colors.black        -- empty / unscanned
local UI = colors.pink         -- status bar and grid lines (dark slate)

local FAMILY = {
  grass = { colors.lime, colors.green }, water = { colors.lightBlue, colors.blue },
  stone = { colors.lightGray, colors.gray }, wood = { colors.orange, colors.brown },
  earth = { colors.yellow, colors.brown }, other = { colors.magenta, colors.purple },
  glass = { colors.lightBlue, colors.blue }, hot = { colors.red, colors.red },
  snow = { colors.white, colors.white }, rock = { colors.cyan, colors.pink },
}

-- Plain natural terrain, dimmed so built rooms stand out in an underground base.
local NATURAL = {
  stone = true, deepslate = true, tuff = true, andesite = true, diorite = true, granite = true, dirt = true,
  coarse_dirt = true, gravel = true, calcite = true, dripstone_block = true, smooth_basalt = true,
  bedrock = true, netherrack = true, basalt = true, blackstone = true,
}

local function anyOf(n, list)
  for _, s in ipairs(list) do if n:find(s, 1, true) then return true end end
  return false
end

local function classify(name)
  if name == HIDDEN then return "rock" end
  local ns, n = name:match("^([^:]+):(.+)$")
  if not n then ns, n = "minecraft", name end
  if ns == "minecraft" and (NATURAL[n] or n:find("_ore$")) then return "rock" end
  if anyOf(n, { "lava", "magma", "glowstone", "shroomlight", "torch", "lantern", "fire" }) then return "hot" end
  if anyOf(n, { "water", "kelp", "seagrass", "bubble" }) then return "water" end
  if anyOf(n, { "glass", "ice", "amethyst" }) then return "glass" end
  if anyOf(n, { "snow", "quartz", "white_" }) then return "snow" end
  if anyOf(n, { "grass", "leaves", "moss", "fern", "flower", "vine", "sapling", "wheat", "carrots", "potatoes",
        "crop", "bush", "tulip", "dandelion", "poppy", "mushroom", "azalea", "cactus", "bamboo", "lily" }) then return "grass" end
  if anyOf(n, { "planks", "log", "wood", "door", "fence", "ladder", "chest", "barrel", "bookshelf", "sign",
        "crafting_table", "stem", "hyphae", "scaffolding" }) then return "wood" end
  if ns ~= "minecraft" then return "other" end
  if anyOf(n, { "dirt", "sand", "gravel", "clay", "mud", "farmland", "path", "terracotta", "podzol", "mycelium" }) then return "earth" end
  if anyOf(n, { "stone", "cobble", "deepslate", "andesite", "diorite", "granite", "tuff", "brick", "basalt",
        "blackstone", "netherrack", "obsidian", "concrete", "slab", "stairs", "wall", "furnace", "ore" }) then return "stone" end
  return "other"
end

local idFam = {}
local function famOf(id)
  local f = idFam[id]
  if not f then
    f = FAMILY[classify(names[id] or "")] or FAMILY.other
    idFam[id] = f
  end
  return f
end

---------------------------------------------------------------------------
-- View + renderer (teletext characters: 2x3 square "pixels" per character)
---------------------------------------------------------------------------

local ZOOMS = { 0.25, 0.5, 1, 2, 4, 8, 16 } -- blocks per pixel
local V = { cx = 0, cz = 0, zi = 3, rot = 0, slice = nil }
local BLC = {}
local function bl(c)
  local b = BLC[c]
  if not b then b = colors.toBlit(c); BLC[c] = b end
  return b
end

local function rotv(dx, dz, r)
  if r == 0 then return dx, dz
  elseif r == 1 then return -dz, dx
  elseif r == 2 then return -dx, -dz
  end
  return dz, -dx
end

-- Top block of a column, or (with refY) the first block at or below that height: a real block if one
-- touches air there, else buried rock. Air above a floor therefore shows the floor, solid rock shows rock.
local function pickBlock(c, refY)
  if not refY then
    local y = c.top
    if y then return y, c.v[y] end
    return nil
  end
  for y = refY, refY - 48, -1 do
    local id = c.v[y]
    if id then return y, id end
    if c.h and c.h[y] then return y, nameId[HIDDEN] or idFor(HIDDEN) end
  end
  return nil
end

local function colorAt(px, py, pw, ph, shadeCut)
  local bpp = ZOOMS[V.zi]
  local dx = (px + 0.5 - pw / 2) * bpp
  local dz = (py + 0.5 - ph / 2) * bpp
  local n = bpp >= 2 and 2 or 1
  local bestY, bestId, gx, gz
  for sx = 1, n do
    for sz = 1, n do
      local offx = n == 1 and 0 or (sx - 1.5) * bpp / 2
      local offz = n == 1 and 0 or (sz - 1.5) * bpp / 2
      local rx, rz = rotv(dx + offx, dz + offz, V.rot)
      local wx, wz = math.floor(V.cx + rx), math.floor(V.cz + rz)
      if not gx then gx, gz = wx, wz end
      local col = get(wx, wz)
      if col then
        local y, id = pickBlock(col, V.slice)
        if y and (not bestY or y > bestY) then bestY, bestId = y, id end
      end
    end
  end
  if not bestY then
    if cfg.grid and (gx % 16 == 0 or gz % 16 == 0) then return UI end
    return BG
  end
  local fam = famOf(bestId)
  local bright
  if V.slice then bright = bestY >= V.slice else bright = bestY >= shadeCut end
  return bright and fam[1] or fam[2]
end

local mon
local mw, mh = 0, 0
local msg, msgUntil = nil, 0
local barInfo

-- button bar ----------------------------------------------------------------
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

local function drawBar(bar)
  local top = mh - bar.rows + 1
  bar.top = top
  mon.setBackgroundColor(colors.black)
  for r = 0, bar.rows - 1 do mon.setCursorPos(1, top + r); mon.clearLine() end
  for _, r in ipairs(bar.rects) do
    local bg, fg = colors.blue, colors.white
    if r.style == "play" then bg = colors.green
    elseif r.style == "stop" then bg = colors.red end
    mon.setBackgroundColor(bg); mon.setTextColor(fg)
    mon.setCursorPos(r.x1, top + r.row - 1)
    mon.write(" " .. r.label .. " ")
  end
end

local function barHit(bar, x, y)
  if not bar or not bar.top then return nil end
  local row = y - bar.top + 1
  if row < 1 or row > bar.rows then return nil end
  for _, r in ipairs(bar.rects) do
    if r.row == row and x >= r.x1 and x <= r.x2 then return r.id end
  end
  return nil
end

local scanner
local modemState = "none"
local function buttons()
  return {
    { label = "Scan", id = "scan", style = "play", show = scanner ~= nil },
    { label = "+", id = "zin" }, { label = "-", id = "zout" },
    { label = "<", id = "pl" }, { label = "^", id = "pu" }, { label = "v", id = "pd" }, { label = ">", id = "pr" },
    { label = "Y+", id = "yup" }, { label = "Y-", id = "ydn" },
    { label = "Top", id = "surf", show = V.slice ~= nil },
    { label = "Rot", id = "rot" }, { label = "Fit", id = "fit" },
    { label = "Grid", id = "grid", style = cfg.grid and "play" or nil },
    { label = "Auto", id = "auto", show = scanner ~= nil, style = cfg.auto and "play" or nil },
  }
end

local function flash(text, secs)
  msg, msgUntil = text, os.clock() + (secs or 6)
  os.startTimer((secs or 6) + 0.2)
end

local function render()
  mw, mh = mon.getSize()
  barInfo = layoutBar(buttons(), mw)
  local top, bottom = 2, mh - barInfo.rows
  local rows = bottom - top + 1
  mon.setCursorBlink(false)

  if rows >= 1 and count > 0 then
    local pw, ph = mw * 2, rows * 3
    local shadeCut = bounds.minY + (bounds.maxY - bounds.minY) * 0.35
    local P = {}
    for cy = 1, rows do
      local chars, fgs, bgs = {}, {}, {}
      local py0 = (cy - 1) * 3
      for cx = 1, mw do
        local px0 = (cx - 1) * 2
        P[1] = colorAt(px0, py0, pw, ph, shadeCut)
        P[2] = colorAt(px0 + 1, py0, pw, ph, shadeCut)
        P[3] = colorAt(px0, py0 + 1, pw, ph, shadeCut)
        P[4] = colorAt(px0 + 1, py0 + 1, pw, ph, shadeCut)
        P[5] = colorAt(px0, py0 + 2, pw, ph, shadeCut)
        P[6] = colorAt(px0 + 1, py0 + 2, pw, ph, shadeCut)
        local bg = P[6]
        local fg, best = bg, 0
        for i = 1, 5 do
          local c = P[i]
          if c ~= bg then
            local nn = 0
            for j = 1, 5 do if P[j] == c then nn = nn + 1 end end
            if nn > best then best, fg = nn, c end
          end
        end
        local bits = 0
        if P[1] ~= bg then bits = bits + 1 end
        if P[2] ~= bg then bits = bits + 2 end
        if P[3] ~= bg then bits = bits + 4 end
        if P[4] ~= bg then bits = bits + 8 end
        if P[5] ~= bg then bits = bits + 16 end
        chars[cx] = string.char(128 + bits)
        fgs[cx] = bl(fg)
        bgs[cx] = bl(bg)
      end
      mon.setCursorPos(1, top + cy - 1)
      mon.blit(table.concat(chars), table.concat(fgs), table.concat(bgs))
      if cy % 8 == 0 then sleep(0) end
    end
  else
    mon.setBackgroundColor(colors.black); mon.setTextColor(colors.lightGray)
    for y = top, bottom do mon.setCursorPos(1, y); mon.clearLine() end
    local lines = { "No map data yet.", "Tap Scan (needs a Geo Scanner),", "or fly a turtle with survey.lua." }
    for i, ln in ipairs(lines) do
      mon.setCursorPos(math.max(1, math.floor((mw - #ln) / 2) + 1), math.max(top, math.floor((top + bottom) / 2) - 1 + i))
      mon.write(ln:sub(1, mw))
    end
  end

  -- status row
  mon.setBackgroundColor(UI); mon.setTextColor(colors.white)
  mon.setCursorPos(1, 1); mon.clearLine()
  local text
  if msg and os.clock() < msgUntil then
    text = msg
  else
    text = (V.slice and ("Y=" .. V.slice) or "Surface") .. "  1px=" .. ZOOMS[V.zi] .. "b  rot " .. (V.rot * 90) ..
        "  " .. count .. " blocks"
  end
  mon.setCursorPos(2, 1); mon.write(text:sub(1, mw - 2))
  drawBar(barInfo)
end

local sliceInit = false
local function initSlice()
  if sliceInit or count == 0 then return end
  sliceInit = true
  if cfg.underground ~= false and V.slice == nil then
    V.slice = math.max(bounds.minY, math.min(bounds.maxY, (cfg.oy or 0) + 1))
  end
end

local function fit()
  if count == 0 then return end
  local pw, ph = mw * 2, (mh - 1 - (barInfo and barInfo.rows or 1)) * 3
  local sx, sz = bounds.maxX - bounds.minX + 1, bounds.maxZ - bounds.minZ + 1
  if V.rot % 2 == 1 then sx, sz = sz, sx end
  local need = math.max(sx / pw, sz / ph) * 1.05
  V.zi = #ZOOMS
  for i, z in ipairs(ZOOMS) do if z >= need then V.zi = i; break end end
  V.cx = (bounds.minX + bounds.maxX + 1) / 2
  V.cz = (bounds.minZ + bounds.maxZ + 1) / 2
end

---------------------------------------------------------------------------
-- Scanning, remote scans from turtles
---------------------------------------------------------------------------

local dirty = false

local SCAN_NAMES = { "scan", "scanBlocks", "scanArea", "blocks" }

local function methodList()
  local ok, list = pcall(peripheral.getMethods, peripheral.getName(scanner))
  return ok and type(list) == "table" and table.concat(list, ", ") or "?"
end

local function scanMethod()
  for _, n in ipairs(SCAN_NAMES) do
    if type(scanner[n]) == "function" then return scanner[n] end
  end
  return nil
end

local function localScan()
  if not scanner then return false, "no Geo Scanner attached" end
  local fn = scanMethod()
  if not fn then return false, "scanner has no scan method, it offers: " .. methodList() end
  local r = math.max(1, math.min(48, cfg.radius))
  local blocks, err = fn(r)
  if type(blocks) ~= "table" then return false, tostring(err or "scanner returned nothing") end
  local n = ingestBlocks(blocks, cfg.ox, cfg.oy, cfg.oz, r)
  dirty = true
  return true, n
end

local pending = {}
local function handleRemote(sender, m)
  if type(m) ~= "table" or m.type ~= "scan" or type(m.data) ~= "string" then return end
  if m.part == 1 then removeCube(m.cx, m.cy, m.cz, m.r) end
  local added = 0
  for line in m.data:gmatch("[^\n]+") do
    local x, y, z, n = line:match("^(-?%d+) (-?%d+) (-?%d+) (%d+)$")
    if x then
      local name = m.names and m.names[tonumber(n)]
      if name then put(tonumber(x), tonumber(y), tonumber(z), idFor(name)); added = added + 1 end
    else
      local hx, hz, y1, y2 = line:match("^h (-?%d+) (-?%d+) (-?%d+) (-?%d+)$")
      if hx then
        for y = tonumber(y1), tonumber(y2) do putHidden(tonumber(hx), y, tonumber(hz)) end
      end
    end
  end
  rednet.send(sender, { ok = true, part = m.part }, "basemap_ack")
  dirty = true
  if m.part == m.parts then flash("Survey scan received from #" .. sender .. " at " .. m.cx .. "," .. m.cy .. "," .. m.cz) end
  return true
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local function inspectAt(x, y)
  local rows = mh - 1 - barInfo.rows
  if y < 2 or y > 1 + rows then return end
  local pw, ph = mw * 2, rows * 3
  local bpp = ZOOMS[V.zi]
  local px, py = (x - 1) * 2 + 1, (y - 2) * 3 + 1.5
  local rx, rz = rotv((px - pw / 2) * bpp, (py - ph / 2) * bpp, V.rot)
  local wx, wz = math.floor(V.cx + rx), math.floor(V.cz + rz)
  local col = get(wx, wz)
  if not col then return flash("x " .. wx .. "  z " .. wz .. "  (nothing scanned here)", 4) end
  local by, id = pickBlock(col, V.slice)
  if not by then return flash("x " .. wx .. "  z " .. wz .. "  (empty at this level)", 4) end
  flash(wx .. ", " .. by .. ", " .. wz .. "  " .. (names[id] == HIDDEN and "solid rock (inside)" or names[id] or "?"), 8)
end

local function panBy(dxPx, dyPx)
  local bpp = ZOOMS[V.zi]
  local rx, rz = rotv(dxPx * bpp, dyPx * bpp, V.rot)
  V.cx, V.cz = V.cx + rx, V.cz + rz
end

local function doScan()
  flash("Scanning...", 30)
  render()
  local ok, res = localScan()
  if ok then
    flash("Scan done: " .. res .. " blocks kept, " .. count .. " total", 6)
  else
    flash("Scan failed: " .. res, 10)
  end
end

local function act(id)
  local pwHalf = mw * 2 / 4
  local phHalf = (mh - 2) * 3 / 4
  if id == "scan" then doScan(); initSlice(); if count > 0 and V.cx == 0 and V.cz == 0 then fit() end
  elseif id == "zin" then V.zi = math.max(1, V.zi - 1)
  elseif id == "zout" then V.zi = math.min(#ZOOMS, V.zi + 1)
  elseif id == "pl" then panBy(-pwHalf, 0)
  elseif id == "pr" then panBy(pwHalf, 0)
  elseif id == "pu" then panBy(0, -phHalf)
  elseif id == "pd" then panBy(0, phHalf)
  elseif (id == "yup" or id == "ydn") and count == 0 then flash("Scan something first", 3)
  elseif id == "yup" then V.slice = math.min(bounds.maxY, (V.slice or bounds.maxY) + 1)
  elseif id == "ydn" then V.slice = math.max(bounds.minY, (V.slice or bounds.maxY) - 1)
  elseif id == "surf" then V.slice = nil
  elseif id == "rot" then V.rot = (V.rot + 1) % 4; cfg.rot = V.rot; saveCfg(); fit()
  elseif id == "fit" then fit()
  elseif id == "grid" then cfg.grid = not cfg.grid; saveCfg()
  elseif id == "auto" then cfg.auto = not cfg.auto; saveCfg()
  end
end

local KEYMAP = { ["+"] = "zin", ["="] = "zin", ["-"] = "zout", ["["] = "ydn", ["]"] = "yup", r = "rot",
  s = "scan", f = "fit", g = "grid", a = "auto", t = "surf" }

local function setup()
  mon = peripheral.find("monitor")
  if not mon then error("No monitor found. Put Advanced Monitors next to this computer.", 0) end
  if not mon.isColor() then error("These monitors are not Advanced Monitors (gold). Colour is required.", 0) end
  mon.setTextScale(cfg.scale)
  for c, rgb in pairs(PALETTE) do mon.setPaletteColour(c, rgb) end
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
  V.rot = cfg.rot or 0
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
  print("basemap " .. VERSION .. ": " .. count .. " blocks loaded")
  print(scanner and "Geo Scanner: found" or "Geo Scanner: none (survey turtles only)")
  if scanner then print("Scanner methods: " .. methodList()) end
  print("This computer is #" .. os.getComputerID())
  if modemState == "wireless" then
    print("Modem: wireless, listening for scan posts and turtles")
  elseif modemState == "wired" then
    printError("Modem: only a WIRED modem. Scan posts can't reach this computer.")
    printError("Put a Wireless or Ender Modem on any free side of it.")
  else
    printError("Modem: none. Put a Wireless or Ender Modem on a free side to receive scan posts.")
  end
  print("Keys: arrows pan, +/- zoom, [ ] layer, r rotate, s scan, f fit, g grid, a auto. Ctrl+T quits.")
  if modemState ~= "wireless" then flash("No wireless modem: scan posts can't reach this computer", 20) end
  render()
  if count > 0 then initSlice(); fit(); render() end

  local autoTimer = cfg.auto and os.startTimer(cfg.autoSecs) or nil
  local saveTimer = os.startTimer(20)
  while true do
    local ev, a, b, c = os.pullEvent()
    local redraw = true
    if ev == "monitor_touch" then
      local id = barHit(barInfo, b, c)
      if id then act(id) else inspectAt(b, c) end
    elseif ev == "key" then
      if a == keys.left then act("pl") elseif a == keys.right then act("pr")
      elseif a == keys.up then act("pu") elseif a == keys.down then act("pd")
      else redraw = false end
    elseif ev == "char" then
      local id = KEYMAP[a]
      if id then act(id) else redraw = false end
    elseif ev == "timer" then
      if a == autoTimer then
        if cfg.auto then doScan(); autoTimer = os.startTimer(cfg.autoSecs) else autoTimer = nil end
      elseif a == saveTimer then
        if dirty then saveDb(); dirty = false end
        saveTimer = os.startTimer(20)
      end
    elseif ev == "rednet_message" then
      if c == "basemap" then
        if handleRemote(a, b) then
          local first = not sliceInit
          initSlice()
          if first and count > 0 then fit() end
        end
      else redraw = false end
    elseif ev == "monitor_resize" then
      mw, mh = mon.getSize()
    else
      redraw = false
    end
    if cfg.auto and not autoTimer then autoTimer = os.startTimer(cfg.autoSecs) end
    if redraw then render() end
  end
end

local args = { ... }
loadCfg()
if args[1] == "origin" and args[4] then
  cfg.ox, cfg.oy, cfg.oz = tonumber(args[2]) or 0, tonumber(args[3]) or 0, tonumber(args[4]) or 0
  saveCfg()
  print(("Scanner origin set to %d %d %d"):format(cfg.ox, cfg.oy, cfg.oz))
elseif args[1] == "radius" and args[2] then
  cfg.radius = math.max(1, math.min(48, tonumber(args[2]) or 16))
  saveCfg()
  print("Scan radius set to " .. cfg.radius)
elseif args[1] == "underground" and args[2] then
  cfg.underground = args[2] ~= "off"
  saveCfg()
  print("Underground view (floor-plan cutaway) " .. (cfg.underground and "on" or "off"))
elseif args[1] == "reset" then
  if fs.exists(DB_FILE) then fs.delete(DB_FILE) end
  print("Map cleared.")
elseif args[1] == "help" or args[1] == "?" then
  print("basemap | origin X Y Z | radius N | underground on/off | reset")
else
  local ok, err = pcall(run)
  if dirty then pcall(saveDb) end
  cleanup()
  if not ok and tostring(err) ~= "Terminated" then printError(err) end
end
