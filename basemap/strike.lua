-- strike.lua - orbital strike targeting map for an Advanced Monitor / monitor table.
-- ComputerCraft: Tweaked (+ Advanced Peripherals Player Detector, optional).
--
--   strike                        run the targeting map
--   strike safe <name> <x> <z> [radius]   protect a place (default radius 48): the strike refuses to fire near it
--   strike unsafe <name>          remove a protected place
--   strike side <side|none>       redstone side that pulses when you fire (default none)
--   strike radius <blocks>        blast radius drawn on the map (default 8)
--   strike y <height>             height of the strike (Y+ / Y- buttons change it too; default 70)
--   strike cooldown <seconds>     recharge time between shots (default 30)
--   strike list                   show settings and protected places
--
-- The ground view is a picture made on your PC from JourneyMap's map files with tools/jm2cc.py, copied to this
-- computer as /strike.img. Tap the map to place the target (or tap a player's name to lock onto them), ARM,
-- then FIRE twice to confirm. Firing sends a
-- {type="strike", x, y, z, radius} message (protocol "orbital") to any launcher computer in range (see
-- strikelauncher.lua) and pulses the redstone side if one is set. What the launcher does is up to your build.

local VERSION = "1.0"
local CFG_FILE, IMG_FILE = "/strike.cfg", "/strike.img"
local POLL_SECS = 2

local cfg = { zi = 6, cx = 0, cz = 0, rot = 0, y = 70, radius = 8, cooldown = 30, side = nil, safe = {}, target = nil,
  scale = 0.5, log = {} }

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
-- Palette: 11 slots for the picture, 5 for the interface
---------------------------------------------------------------------------

local IMG_SLOTS = { colors.orange, colors.magenta, colors.lightBlue, colors.yellow, colors.lime, colors.pink,
  colors.gray, colors.lightGray, colors.cyan, colors.purple, colors.brown }
local BG, TEXT, RETICLE, ARMED, BUTTON = colors.black, colors.white, colors.red, colors.green, colors.blue
local FIXED = { [BG] = 0x000000, [TEXT] = 0xffffff, [RETICLE] = 0xff2a2a, [ARMED] = 0x2f9f3f, [BUTTON] = 0x2a50a0 }

local BLC = {}
local function bl(c)
  local b = BLC[c]
  if not b then b = colors.toBlit(c); BLC[c] = b end
  return b
end

---------------------------------------------------------------------------
-- The ground picture
---------------------------------------------------------------------------

local IMG -- { w, h, x0, z0, bpp, rows = { [y] = { [x] = colour } }, rgb = { ... } }

local function loadImage()
  if not fs.exists(IMG_FILE) then return false, "no " .. IMG_FILE end
  local f = fs.open(IMG_FILE, "r")
  local head = f.readLine()
  local w, h, x0, z0, bpp = (head or ""):match("^strikemap1 (%d+) (%d+) (-?%d+) (-?%d+) (%d+)$")
  if not w then f.close(); return false, "not a strike map picture" end
  local rgb, slotOf = {}, {}
  for hex in (f.readLine() or ""):gmatch("%x%x%x%x%x%x") do
    rgb[#rgb + 1] = tonumber(hex, 16)
    slotOf[#rgb] = IMG_SLOTS[#rgb]
  end
  if #rgb == 0 or #rgb > #IMG_SLOTS then f.close(); return false, "bad palette line" end
  local rows = {}
  for y = 1, tonumber(h) do
    local line = f.readLine()
    if not line then break end
    local row, x = {}, 1
    for letter, n in line:gmatch("(%a)(%d*)") do
      local c = slotOf[letter:byte() - 96] or BG
      for _ = 1, (n == "" and 1 or tonumber(n)) do row[x] = c; x = x + 1 end
    end
    rows[y] = row
    if y % 40 == 0 then sleep(0) end
  end
  f.close()
  IMG = { w = tonumber(w), h = tonumber(h), x0 = tonumber(x0), z0 = tonumber(z0), bpp = tonumber(bpp), rows = rows, rgb = rgb }
  return true
end

---------------------------------------------------------------------------
-- Players (optional Player Detector): shown on the map and used by the safety check
---------------------------------------------------------------------------

local detector
local players = {}
local locked        -- name of the player the target is locked onto (follows them until FIRE)
local lostNotice    -- set by poll() when the locked player disappears

local function poll()
  if not detector then return end
  local ok, list = pcall(detector.getOnlinePlayers)
  if not ok or type(list) ~= "table" then return end
  local fn = detector.getPlayerPos or detector.getPlayer
  local seen = {}
  for _, name in ipairs(list) do
    if type(name) == "string" and fn then
      local ok2, res = pcall(fn, name)
      if ok2 and type(res) == "table" and type(res.x) == "number" and type(res.z) == "number" then
        players[name] = { x = res.x, y = res.y, z = res.z, dim = type(res.dimension) == "string" and res.dimension or "minecraft:overworld" }
        seen[name] = true
      end
    end
  end
  for n in pairs(players) do if not seen[n] then players[n] = nil end end
  if locked then
    local p = players[locked]
    if p and p.dim == "minecraft:overworld" then
      cfg.target = { math.floor(p.x), math.floor(p.z) }
      if p.y then cfg.y = math.max(-60, math.min(320, math.floor(p.y))) end
    else
      lostNotice, locked = locked, nil
    end
  end
end

---------------------------------------------------------------------------
-- Safety: refuses to fire near players or protected places
---------------------------------------------------------------------------

local function dist(ax, az, bx, bz) return math.sqrt((ax - bx) ^ 2 + (az - bz) ^ 2) end

-- returns nil when it is fine to fire, otherwise the reason
local function blocker(t)
  for _, s in ipairs(cfg.safe) do
    if dist(t[1], t[2], s.x, s.z) <= s.r + cfg.radius then return "inside protected place " .. s.name end
  end
  for name, p in pairs(players) do
    if name ~= locked and p.dim == "minecraft:overworld" and dist(t[1], t[2], p.x, p.z) <= cfg.radius + 16 then
      return name .. " is too close to the target"
    end
  end
  return nil
end

local function countPlayers()
  local n = 0
  for _ in pairs(players) do n = n + 1 end
  return n
end

-- a player in the overworld close enough to the target that FIRE would refuse
local function inDanger(p)
  return cfg.target ~= nil and p.dim == "minecraft:overworld" and p ~= players[locked or ""]
      and dist(cfg.target[1], cfg.target[2], p.x, p.z) <= cfg.radius + 16
end

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local ZOOMS = { 0.5, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32 } -- blocks per screen pixel
local V = { cx = 0, cz = 0, zi = 6, rot = 0 }

local function rotv(dx, dz, r)
  if r == 0 then return dx, dz
  elseif r == 1 then return -dz, dx
  elseif r == 2 then return -dx, -dz
  end
  return dz, -dx
end

local mon
local mw, mh = 0, 0
local bar
local panelW, mapW = 0, 0   -- player list on the right when the monitor is wide enough
local panelHits = {}
local msg, msgUntil = nil, 0
local armed, confirmUntil, readyAt = false, 0, 0

local function flash(text, secs)
  msg, msgUntil = text, os.clock() + (secs or 6)
  os.startTimer((secs or 6) + 0.2)
end

local function mapSize()
  panelW = mw >= 40 and math.min(26, math.floor(mw * 0.3)) or 0
  mapW = mw - panelW
  local rows = mh - 1 - (bar and bar.rows or 1)
  return mapW * 2, math.max(1, rows) * 3, rows
end

local function toPixel(x, z)
  local pw, ph = mapSize()
  local bpp = ZOOMS[V.zi]
  local sx, sz = rotv(x - V.cx, z - V.cz, (4 - V.rot) % 4)
  return math.floor(pw / 2 + sx / bpp), math.floor(ph / 2 + sz / bpp)
end

local function toWorld(px, py)
  local pw, ph = mapSize()
  local bpp = ZOOMS[V.zi]
  local rx, rz = rotv((px - pw / 2) * bpp, (py - ph / 2) * bpp, V.rot)
  return V.cx + rx, V.cz + rz
end

local function fit()
  if not IMG then V.cx, V.cz, V.zi = 0, 0, 6; return end
  local pw, ph = mapSize()
  local sx, sz = IMG.w * IMG.bpp, IMG.h * IMG.bpp
  if V.rot % 2 == 1 then sx, sz = sz, sx end
  local need = math.max(sx / pw, sz / ph)
  V.zi = #ZOOMS
  for i, z in ipairs(ZOOMS) do if z >= need then V.zi = i; break end end
  V.cx, V.cz = IMG.x0 + IMG.w * IMG.bpp / 2, IMG.z0 + IMG.h * IMG.bpp / 2
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

local function recharge() return math.max(0, math.ceil(readyAt - os.clock())) end

local function buttons()
  local b = {
    { label = "+", id = "zin" }, { label = "-", id = "zout" },
    { label = "<", id = "pl" }, { label = "^", id = "pu" }, { label = "v", id = "pd" }, { label = ">", id = "pr" },
    { label = "Y+", id = "yup" }, { label = "Y-", id = "ydn" },
    { label = "Fit", id = "fit" }, { label = "Rot", id = "rot" },
    { label = "Unlock", id = "unlock", show = locked ~= nil and not armed },
    { label = "Clear", id = "clear", show = cfg.target ~= nil and not armed },
    { label = armed and "DISARM" or "ARM", id = "arm", style = armed and "armed" or nil, show = cfg.target ~= nil },
    { label = recharge() > 0 and ("WAIT " .. recharge()) or (os.clock() < confirmUntil and "CONFIRM" or "FIRE"),
      id = "fire", style = "fire", show = armed },
  }
  return b
end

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

local function drawBar()
  local top = mh - bar.rows + 1
  bar.top = top
  mon.setBackgroundColor(BG)
  for r = 0, bar.rows - 1 do mon.setCursorPos(1, top + r); mon.clearLine() end
  for _, r in ipairs(bar.rects) do
    local bg = BUTTON
    if r.style == "armed" then bg = ARMED elseif r.style == "fire" then bg = RETICLE end
    mon.setBackgroundColor(bg); mon.setTextColor(TEXT)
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
  local top, bottom = 2, mh - bar.rows
  local rows = bottom - top + 1
  mon.setCursorBlink(false)

  if rows >= 1 then
    local pw, ph = mapSize()
    local bpp = ZOOMS[V.zi]
    -- overlay pixels: reticle, safe zones, players
    local O = {}
    local function put(px, py, c)
      if px >= 0 and px < pw and py >= 0 and py < ph then O[py * 8192 + px] = c end
    end
    local function ring(cx, cz, rBlocks, c, minPx)
      local px, py = toPixel(cx, cz)
      local r = math.max(minPx, rBlocks / bpp)
      local steps = math.max(12, math.floor(r * 6))
      for i = 0, steps - 1 do
        local a = i / steps * 6.2832
        put(math.floor(px + r * math.cos(a)), math.floor(py + r * math.sin(a)), c)
      end
      return px, py, r
    end
    for _, s in ipairs(cfg.safe) do ring(s.x, s.z, s.r, ARMED, 2) end
    -- players: a 4x4 ring (white, red when inside the danger zone) around a black centre, visible on any ground
    for _, p in pairs(players) do
      if p.dim == "minecraft:overworld" then
        local px, py = toPixel(p.x, p.z)
        local c = (inDanger(p) or p == players[locked or ""]) and RETICLE or TEXT
        for dy = -1, 2 do for dx = -1, 2 do put(px + dx, py + dy, c) end end
        put(px, py, BG); put(px + 1, py, BG); put(px, py + 1, BG); put(px + 1, py + 1, BG)
      end
    end
    local tx, ty
    if cfg.target then
      local px, py, r = ring(cfg.target[1], cfg.target[2], cfg.radius, RETICLE, 3)
      tx, ty = px, py
      for d = -math.floor(r) - 3, math.floor(r) + 3 do
        if math.abs(d) > 1 then put(px + d, py, RETICLE); put(px, py + d, RETICLE) end
      end
      put(px, py, RETICLE)
    end

    local P = {}
    for cy = 1, rows do
      local chars, fgs, bgs = {}, {}, {}
      local py0 = (cy - 1) * 3
      for cx = 1, mapW do
        local px0 = (cx - 1) * 2
        for i = 0, 5 do
          local px, py = px0 + (i % 2), py0 + math.floor(i / 2)
          local c = O[py * 8192 + px]
          if not c then
            local c2
            if IMG then
              local wx, wz = toWorld(px + 0.5, py + 0.5)
              local ix = math.floor((wx - IMG.x0) / IMG.bpp) + 1
              local iy = math.floor((wz - IMG.z0) / IMG.bpp) + 1
              local row = IMG.rows[iy]
              c2 = row and row[ix]
            end
            c = c2 or BG
          end
          P[i + 1] = c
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
    -- player names next to their marker
    mon.setBackgroundColor(BG)
    for name, p in pairs(players) do
      if p.dim == "minecraft:overworld" then
        local px, py = toPixel(p.x, p.z)
        local cx0, cy0 = math.floor(px / 2) + 3, top + math.floor(py / 3)
        if cx0 + #name - 1 > mapW then cx0 = math.floor(px / 2) - #name end
        if cy0 >= top and cy0 <= bottom and cx0 >= 1 and cx0 + #name - 1 <= mapW then
          local mark = p == players[locked or ""]
          mon.setTextColor((inDanger(p) or mark) and RETICLE or TEXT)
          mon.setCursorPos(cx0, cy0); mon.write((mark and "*" or "") .. name)
        end
      end
    end
    if not IMG then
      mon.setTextColor(colors.white)
      local lines = { "No ground picture yet.", "Make /strike.img with tools/jm2cc.py", "(see the README) and copy it here." }
      for i, ln in ipairs(lines) do
        mon.setCursorPos(math.max(1, math.floor((mapW - #ln) / 2) + 1), top + math.floor(rows / 2) - 2 + i)
        mon.write(ln:sub(1, mapW))
      end
    end
  end

  -- player list
  panelHits = {}
  if panelW > 0 then
    mon.setBackgroundColor(BG)
    for y = top, bottom do mon.setCursorPos(mapW + 1, y); mon.write(string.rep(" ", panelW)) end
    mon.setBackgroundColor(BUTTON); mon.setTextColor(TEXT)
    mon.setCursorPos(mapW + 1, top); mon.write((" PLAYERS" .. (detector and (" (" .. countPlayers() .. ")") or "")):sub(1, panelW) .. string.rep(" ", panelW))
    mon.setBackgroundColor(BG)
    local y = top + 1
    if not detector then
      mon.setTextColor(TEXT)
      for i, ln in ipairs({ "No Player Detector.", "Put an Advanced", "Peripherals Player", "Detector next to", "this computer to", "see players here." }) do
        mon.setCursorPos(mapW + 2, y + i - 1); mon.write(ln:sub(1, panelW - 1))
      end
    else
      local names = {}
      for n in pairs(players) do names[#names + 1] = n end
      table.sort(names, function(a, b) return a:lower() < b:lower() end)
      for _, n in ipairs(names) do
        if y + 1 > bottom then break end
        local p = players[n]
        local here = p.dim == "minecraft:overworld"
        local bad = here and inDanger(p)
        local sel = n == locked
        mon.setBackgroundColor(sel and BUTTON or BG)
        mon.setCursorPos(mapW + 1, y); mon.write(string.rep(" ", panelW))
        mon.setCursorPos(mapW + 1, y + 1); mon.write(string.rep(" ", panelW))
        mon.setTextColor((bad or sel) and RETICLE or TEXT)
        if sel then mon.setTextColor(TEXT) end
        mon.setCursorPos(mapW + 2, y); mon.write(((sel and "> " or (bad and "! " or "")) .. n):sub(1, panelW - 1))
        mon.setTextColor(TEXT)
        mon.setCursorPos(mapW + 2, y + 1)
        local line
        if not here then line = (p.dim:gsub("^.*:", "")):gsub("_", " ")
        elseif cfg.target then line = fmt(p.x) .. ", " .. fmt(p.z) .. "  " .. fmt(dist(p.x, p.z, cfg.target[1], cfg.target[2])) .. "b"
        else line = fmt(p.x) .. ", " .. fmt(p.z) end
        mon.write(line:sub(1, panelW - 1))
        mon.setBackgroundColor(BG)
        if here then panelHits[y], panelHits[y + 1] = n, n end
        y = y + 2
      end
      if countPlayers() == 0 then
        mon.setTextColor(TEXT); mon.setCursorPos(mapW + 2, y); mon.write("nobody online")
      end
    end
  end

  -- status row
  mon.setBackgroundColor(armed and ARMED or BUTTON); mon.setTextColor(TEXT)
  mon.setCursorPos(1, 1); mon.clearLine()
  local text
  if msg and os.clock() < msgUntil then
    text = msg
  elseif cfg.target then
    text = (armed and "ARMED  " or "Target ") .. (locked and ("LOCKED on " .. locked .. "  ") or "") .. fmt(cfg.target[1]) .. ", " .. fmt(cfg.target[2]) ..
        "  y" .. cfg.y .. "  radius " .. cfg.radius .. (recharge() > 0 and ("  recharging " .. recharge() .. "s") or "")
  else
    text = "ORBITAL STRIKE MAP - tap the map to choose a target" .. (detector and ("  |  " .. countPlayers() .. " online") or "")
  end
  mon.setCursorPos(2, 1); mon.write(text:sub(1, mw - 2))
  drawBar()
end

---------------------------------------------------------------------------
-- Firing
---------------------------------------------------------------------------

local pulseTimer, pulseSide

local function fire()
  local t = cfg.target
  local why = blocker(t)
  if why then flash("REFUSED: " .. why, 8); return false end
  if recharge() > 0 then flash("Recharging, " .. recharge() .. "s left", 3); return false end
  local m = { type = "strike", x = t[1], y = cfg.y, z = t[2], radius = cfg.radius, from = os.getComputerID(), id = os.epoch and os.epoch("utc") or os.clock() }
  if rednet.isOpen() then pcall(rednet.broadcast, m, "orbital") end
  if cfg.side and cfg.side ~= "none" then
    pcall(redstone.setOutput, cfg.side, true)
    pulseSide = cfg.side
    pulseTimer = os.startTimer(1)
  end
  readyAt = os.clock() + (cfg.cooldown or 30)
  os.startTimer((cfg.cooldown or 30) + 0.2)
  cfg.log[#cfg.log + 1] = { x = t[1], z = t[2], t = os.epoch and os.epoch("utc") or 0 }
  while #cfg.log > 10 do table.remove(cfg.log, 1) end
  armed = false
  confirmUntil = 0
  saveCfg()
  flash("FIRED at " .. fmt(t[1]) .. ", " .. fmt(t[2]) .. "  (signal sent)", 10)
  return true
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local function panBy(dxPx, dyPx)
  local bpp = ZOOMS[V.zi]
  local rx, rz = rotv(dxPx * bpp, dyPx * bpp, V.rot)
  V.cx, V.cz = V.cx + rx, V.cz + rz
end

local function act(id)
  local pw, ph = mapSize()
  if id == "zin" then V.zi = math.max(1, V.zi - 1)
  elseif id == "zout" then V.zi = math.min(#ZOOMS, V.zi + 1)
  elseif id == "pl" then panBy(-pw / 4, 0)
  elseif id == "pr" then panBy(pw / 4, 0)
  elseif id == "pu" then panBy(0, -ph / 4)
  elseif id == "pd" then panBy(0, ph / 4)
  elseif id == "fit" then fit()
  elseif id == "yup" then cfg.y = math.min(320, cfg.y + 5); saveCfg(); flash("Strike height y=" .. cfg.y, 3)
  elseif id == "ydn" then cfg.y = math.max(-60, cfg.y - 5); saveCfg(); flash("Strike height y=" .. cfg.y, 3)
  elseif id == "rot" then V.rot = (V.rot + 1) % 4; cfg.rot = V.rot; saveCfg()
  elseif id == "unlock" then locked = nil; flash("Target unlocked", 3)
  elseif id == "clear" then cfg.target = nil; locked = nil; saveCfg()
  elseif id == "arm" then
    armed = not armed
    confirmUntil = 0
    if armed then
      local why = cfg.target and blocker(cfg.target)
      if why then flash("Warning: " .. why .. " (FIRE will refuse)", 8) end
    end
  elseif id == "fire" then
    if recharge() > 0 then flash("Recharging, " .. recharge() .. "s left", 3)
    elseif os.clock() < confirmUntil then fire()
    else
      confirmUntil = os.clock() + 5
      os.startTimer(5.2)
      flash("Press again within 5s to FIRE at " .. fmt(cfg.target[1]) .. ", " .. fmt(cfg.target[2]), 5)
    end
  end
  cfg.zi, cfg.cx, cfg.cz = V.zi, V.cx, V.cz
end

local KEYMAP = { ["]"] = "yup", ["["] = "ydn", ["+"] = "zin", ["="] = "zin", ["-"] = "zout", r = "rot", f = "fit" }

local function onTouch(x, y)
  local id = barHit(x, y)
  if id then return act(id) end
  local pw, ph, rows = mapSize()
  if y < 2 or y > 1 + rows then return end
  if x > mapW then
    local n = panelHits[y]
    if n and players[n] then
      if armed then return flash("Disarm first to change the target", 3) end
      if locked == n then
        locked = nil
        flash("Unlocked from " .. n, 4)
      else
        locked = n
        cfg.target = { math.floor(players[n].x), math.floor(players[n].z) }
        if players[n].y then cfg.y = math.max(-60, math.min(320, math.floor(players[n].y))) end
        V.cx, V.cz = players[n].x, players[n].z
        cfg.cx, cfg.cz = V.cx, V.cz
        confirmUntil = 0
        saveCfg()
        local why = blocker(cfg.target)
        flash(why and ("Locked on " .. n .. ". Warning: " .. why) or ("Locked on " .. n .. ", following until FIRE"), 6)
      end
    end
    return
  end
  if armed then return flash("Disarm first to change the target", 3) end
  local wx, wz = toWorld((x - 1) * 2 + 1, (y - 2) * 3 + 1.5)
  locked = nil
  cfg.target = { math.floor(wx), math.floor(wz) }
  confirmUntil = 0
  saveCfg()
  local why = blocker(cfg.target)
  flash(why and ("Target set. Warning: " .. why) or ("Target " .. fmt(wx) .. ", " .. fmt(wz)), 5)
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
  for c, rgb in pairs(FIXED) do mon.setPaletteColour(c, rgb) end
  if IMG then for i, rgb in ipairs(IMG.rgb) do mon.setPaletteColour(IMG_SLOTS[i], rgb) end end
  detector = peripheral.find("player_detector") or peripheral.find("playerDetector")
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "modem" then pcall(rednet.open, n) end
  end
  mw, mh = mon.getSize()
  V.cx, V.cz, V.zi, V.rot = cfg.cx or 0, cfg.cz or 0, cfg.zi or 6, cfg.rot or 0
end

local function cleanup()
  pcall(function()
    if mon then
      for c in pairs(FIXED) do mon.setPaletteColour(c, mon.nativePaletteColour(c)) end
      for _, c in ipairs(IMG_SLOTS) do mon.setPaletteColour(c, mon.nativePaletteColour(c)) end
      mon.setBackgroundColor(colors.black); mon.clear()
    end
  end)
  if pulseSide then pcall(redstone.setOutput, pulseSide, false) end
end

local function run()
  local ok, err = loadImage()
  setup()
  print("strike " .. VERSION)
  print(ok and ("Ground picture: " .. IMG.w .. "x" .. IMG.h .. " px, 1 px = " .. IMG.bpp .. " blocks") or ("Ground picture: " .. tostring(err)))
  print(detector and "Player Detector: found (players are shown and protected)" or "Player Detector: none (players are not checked)")
  print(rednet.isOpen() and "Modem: open, launchers on protocol 'orbital' will receive the strike" or "Modem: none (only the redstone output will fire)")
  print("Redstone output side: " .. tostring(cfg.side or "none") .. ", radius " .. cfg.radius .. ", cooldown " .. cfg.cooldown .. "s")
  poll()
  if ok and (cfg.cx == 0 and cfg.cz == 0) then fit() end
  render()
  if cfg.target and not armed then render() end

  local pollTimer = os.startTimer(POLL_SECS)
  while true do
    local ev, a, b, c = os.pullEvent()
    local redraw = true
    if ev == "monitor_touch" or ev == "mouse_click" then onTouch(b, c)
    elseif ev == "char" then
      local id = KEYMAP[a]
      if id then act(id) else redraw = false end
    elseif ev == "key" then
      if a == keys.left then act("pl") elseif a == keys.right then act("pr")
      elseif a == keys.up then act("pu") elseif a == keys.down then act("pd") else redraw = false end
    elseif ev == "timer" then
      if a == pollTimer then
        poll()
        if lostNotice then flash("Lost " .. lostNotice .. " (offline or left the overworld)", 8); armed = false; lostNotice = nil end
        pollTimer = os.startTimer(POLL_SECS)
      elseif a == pulseTimer then
        if pulseSide then pcall(redstone.setOutput, pulseSide, false); pulseSide = nil end
      end
    elseif ev == "rednet_message" then
      if c == "orbital_ack" and type(b) == "table" then
        if b.ok then flash("Launcher #" .. a .. " fired at " .. tostring(b.x) .. ", " .. tostring(b.y) .. ", " .. tostring(b.z), 10)
        else flash("Launcher #" .. a .. " REFUSED: " .. tostring(b.why), 10) end
      else redraw = false end
    elseif ev == "monitor_resize" then mw, mh = mon.getSize()
    else redraw = false end
    if redraw then render() end
  end
end

local args = { ... }
loadCfg()
if args[1] == "safe" and args[2] and tonumber(args[3]) and tonumber(args[4]) then
  for i = #cfg.safe, 1, -1 do if cfg.safe[i].name == args[2] then table.remove(cfg.safe, i) end end
  cfg.safe[#cfg.safe + 1] = { name = args[2], x = tonumber(args[3]), z = tonumber(args[4]), r = tonumber(args[5]) or 48 }
  saveCfg()
  print("Protected " .. args[2] .. " at " .. args[3] .. ", " .. args[4] .. " radius " .. (args[5] or 48))
elseif args[1] == "unsafe" and args[2] then
  for i = #cfg.safe, 1, -1 do if cfg.safe[i].name == args[2] then table.remove(cfg.safe, i) end end
  saveCfg()
  print("Removed " .. args[2])
elseif args[1] == "side" and args[2] then
  cfg.side = args[2] ~= "none" and args[2] or nil
  saveCfg()
  print("Redstone side: " .. tostring(cfg.side or "none"))
elseif args[1] == "y" and tonumber(args[2]) then
  cfg.y = math.max(-60, math.min(320, tonumber(args[2])))
  saveCfg()
  print("Strike height y=" .. cfg.y)
elseif args[1] == "radius" and tonumber(args[2]) then
  cfg.radius = math.max(1, math.min(64, tonumber(args[2])))
  saveCfg()
  print("Radius " .. cfg.radius)
elseif args[1] == "cooldown" and tonumber(args[2]) then
  cfg.cooldown = math.max(0, tonumber(args[2]))
  saveCfg()
  print("Cooldown " .. cfg.cooldown .. "s")
elseif args[1] == "list" then
  print("y " .. cfg.y .. ", radius " .. cfg.radius .. ", cooldown " .. cfg.cooldown .. "s, side " .. tostring(cfg.side or "none"))
  if #cfg.safe == 0 then print("No protected places. Add one: strike safe Base 331 1496") end
  for _, s in ipairs(cfg.safe) do print(s.name .. "  " .. s.x .. ", " .. s.z .. "  r" .. s.r) end
elseif args[1] == "help" or args[1] == "?" then
  print("strike | safe <name> <x> <z> [r] | unsafe <name> | side <side|none> | radius N | y N | cooldown S | list")
else
  local ok, err = pcall(run)
  cleanup()
  if not ok and tostring(err) ~= "Terminated" then printError(err) end
end
