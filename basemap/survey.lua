-- survey.lua - fly a turtle over your base, scan it with a Geo Scanner, send the data to basemap
--
--   survey <radius> <facing> [x y z [scanRadius [height]]]
--
--   radius      how many blocks out from the turtle's start to cover, in every direction
--   facing      the way the turtle is facing right now: north, east, south or west
--   x y z       the turtle's real coordinates (F3 screen) so the map lines up. Default 0 0 0
--   scanRadius  Geo Scanner radius (default 16, must not exceed the mod's config limit)
--   height      how far above the start to fly (default 10)
--
-- Needs: turtle with a Geo Scanner and a Wireless/Ender Modem, some fuel, and a basemap computer
-- (with a modem) running. The turtle never digs: if something is in the way it climbs over it.

local args = { ... }
local RADIUS = tonumber(args[1])
local FACING_NAME = args[2] and args[2]:lower()
local FACES = { north = 0, east = 1, south = 2, west = 3 }
if not RADIUS or not FACES[FACING_NAME or ""] then
  print("usage: survey <radius> <north|east|south|west> [x y z [scanRadius [height]]]")
  return
end
local OX, OY, OZ = tonumber(args[3]) or 0, tonumber(args[4]) or 0, tonumber(args[5]) or 0
local SR = math.max(1, math.min(48, tonumber(args[6]) or 16))
local HEIGHT = tonumber(args[7]) or 10

if not turtle then error("This has to run on a turtle.", 0) end
local scanner = peripheral.find("geo_scanner") or peripheral.find("geoScanner")
if not scanner then error("No Geo Scanner on this turtle.", 0) end
local function pickScan()
  for _, n in ipairs({ "scan", "scanBlocks", "scanArea", "blocks" }) do
    if type(scanner[n]) == "function" then return scanner[n] end
  end
  local ok, list = pcall(peripheral.getMethods, peripheral.getName(scanner))
  error("The scanner has no scan method. It offers: " .. (ok and type(list) == "table" and table.concat(list, ", ") or "?"), 0)
end
local scanFn = pickScan()

local opened = false
for _, n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n) == "modem" then pcall(rednet.open, n); opened = true end
end
if not opened then error("No modem on this turtle.", 0) end

-- navigation (x east+, z south+, y up+, relative to the start) --------------
local pos = { x = 0, y = 0, z = 0 }
local face = FACES[FACING_NAME] -- 0 N, 1 E, 2 S, 3 W
local DX = { [0] = 0, 1, 0, -1 }
local DZ = { [0] = -1, 0, 1, 0 }

local function turnTo(d)
  while face ~= d do
    if (d - face) % 4 == 3 then turtle.turnLeft(); face = (face - 1) % 4
    else turtle.turnRight(); face = (face + 1) % 4 end
  end
end

local function up()
  if turtle.up() then pos.y = pos.y + 1; return true end
  return false
end

local function down()
  if turtle.down() then pos.y = pos.y - 1; return true end
  return false
end

local function stepForward(targetY)
  for _ = 1, 80 do
    if turtle.forward() then
      pos.x, pos.z = pos.x + DX[face], pos.z + DZ[face]
      if pos.y > targetY then down() end
      return true
    end
    if turtle.detect() then
      if not up() then return false end -- blocked and can't climb: give up
    else
      sleep(0.5) -- an entity in the way
    end
  end
  return false
end

local function climbTo(y)
  while pos.y < y do if not up() then return false end end
  return true
end

local function goTo(tx, tz, targetY)
  climbTo(targetY)
  while pos.x ~= tx do
    turnTo(tx > pos.x and 1 or 3)
    if not stepForward(targetY) then return false end
  end
  while pos.z ~= tz do
    turnTo(tz > pos.z and 2 or 0)
    if not stepForward(targetY) then return false end
  end
  return true
end

local function fuelOk(need)
  local lvl = turtle.getFuelLevel()
  if lvl == "unlimited" then return true end
  if lvl < need then
    for s = 1, 16 do turtle.select(s); turtle.refuel() end
    turtle.select(1)
    lvl = turtle.getFuelLevel()
  end
  return lvl >= need, lvl
end

-- scan data -------------------------------------------------------------------
local function normBlock(b)
  if type(b) ~= "table" then return nil end
  local name = b.name or b.block or b.id
  if type(name) ~= "string" then return nil end
  if type(b.x) ~= "number" or type(b.y) ~= "number" or type(b.z) ~= "number" then return nil end
  return b.x, b.y, b.z, name
end

local function K(x, y, z) return ((x + 64) * 128 + (y + 64)) * 128 + (z + 64) end
local function isAir(n) return n == "minecraft:air" or n == "minecraft:cave_air" or n == "minecraft:void_air" end

local function packScan(blocks, ox, oy, oz, r)
  local have, list = {}, {}
  for _, raw in ipairs(blocks) do
    local x, y, z, name = normBlock(raw)
    if name and not isAir(name) then
      have[K(x, y, z)] = true
      list[#list + 1] = { x = x, y = y, z = z, name = name }
    end
  end
  local names, nameIdx, lines = {}, {}, {}
  for i, b in ipairs(list) do
    local x, y, z = b.x, b.y, b.z
    local exposed = math.abs(x) >= r or math.abs(y) >= r or math.abs(z) >= r
    if not exposed then
      exposed = not (have[K(x + 1, y, z)] and have[K(x - 1, y, z)] and have[K(x, y + 1, z)]
        and have[K(x, y - 1, z)] and have[K(x, y, z + 1)] and have[K(x, y, z - 1)])
    end
    if exposed then
      local ni = nameIdx[b.name]
      if not ni then ni = #names + 1; names[ni] = b.name; nameIdx[b.name] = ni end
      lines[#lines + 1] = (ox + x) .. " " .. (oy + y) .. " " .. (oz + z) .. " " .. ni
    end
    if i % 5000 == 0 then sleep(0) end
  end
  return names, lines
end

local mapId
local function findMap()
  for _ = 1, 10 do
    mapId = rednet.lookup("basemap", "map1")
    if mapId then return true end
    sleep(1)
  end
  return false
end

local function sendScan(cx, cy, cz, r, blocks)
  local names, lines = packScan(blocks, cx, cy, cz, r)
  local PER = 1500
  local parts = math.max(1, math.ceil(#lines / PER))
  for p = 1, parts do
    local slice = {}
    for i = (p - 1) * PER + 1, math.min(#lines, p * PER) do slice[#slice + 1] = lines[i] end
    local m = { type = "scan", part = p, parts = parts, cx = cx, cy = cy, cz = cz, r = r,
      names = names, data = table.concat(slice, "\n") }
    local delivered = false
    for _ = 1, 4 do
      rednet.send(mapId, m, "basemap")
      local id, reply = rednet.receive("basemap_ack", 10)
      if id == mapId and type(reply) == "table" and reply.ok then delivered = true; break end
    end
    if not delivered then return false end
  end
  return true, #lines
end

local function scanHere()
  local blocks, err
  for _ = 1, 30 do
    blocks, err = scanFn(SR)
    if blocks then break end
    local cd = scanner.getOperationCooldown and scanner.getOperationCooldown("scanBlocks") or 3000
    sleep(math.max(1, (cd or 3000) / 1000))
  end
  if not blocks then return false, tostring(err) end
  return sendScan(OX + pos.x, OY + pos.y, OZ + pos.z, SR, blocks)
end

-- plan --------------------------------------------------------------------------
local function axisPoints(R, r)
  if R <= r then return { 0 } end
  local pts, p = {}, -R + r
  while true do
    pts[#pts + 1] = p
    if p + r >= R then break end
    p = math.min(p + 2 * r, R - r)
  end
  return pts
end

if not findMap() then error("Can't find a basemap computer. It needs a modem and must be running 'basemap'.", 0) end

local xs, zs = axisPoints(RADIUS, SR), axisPoints(RADIUS, SR)
local total = #xs * #zs
local route = total * (2 * SR) + RADIUS * 4 + HEIGHT * 2
local ok, lvl = fuelOk(route + 20)
if not ok then
  error(("Not enough fuel: need about %d, have %s. Put fuel in the turtle's inventory."):format(route + 20, tostring(lvl)), 0)
end

print(("Surveying %dx%d blocks in %d scans (scan radius %d, flying %d up)"):format(RADIUS * 2 + 1, RADIUS * 2 + 1, total, SR, HEIGHT))
local done = 0
local aborted = false
for i, x in ipairs(xs) do
  local order = {}
  for j = 1, #zs do order[j] = (i % 2 == 1) and zs[j] or zs[#zs - j + 1] end
  for _, z in ipairs(order) do
    if not goTo(x, z, HEIGHT) then print("Path blocked, stopping."); aborted = true; break end
    local sent, n = scanHere()
    done = done + 1
    if sent then print(("%d/%d scan at %d,%d: %d blocks sent"):format(done, total, pos.x, pos.z, n))
    else print(("%d/%d scan failed: %s"):format(done, total, tostring(n))) end
  end
  if aborted then break end
end

goTo(0, 0, HEIGHT)
turnTo(FACES[FACING_NAME])
while pos.y > 0 and down() do end
print(aborted and "Survey stopped early." or "Survey complete. Landed back at the start.")
