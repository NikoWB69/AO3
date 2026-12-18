-- scanpost.lua - a fixed Geo Scanner station that feeds the basemap computer by modem.
-- Put one in each part of an underground base (a computer, a Geo Scanner touching it, a modem).
--
--   scanpost <x> <y> <z> [radius [everySeconds [mapComputerId]]]
--
--   x y z         this scanner's real coordinates (F3 screen)
--   radius        scan radius (default 16)
--   everySeconds  rescan interval (default 60, 0 = scan once and stop)
--   mapComputerId the basemap computer's ID (basemap prints "This computer is #N"). Optional: without it
--                 the post searches for the map computer by name, which needs both to be in modem range.
-- Name it "startup" to resume automatically after a reboot.

local args = { ... }
local OX, OY, OZ = tonumber(args[1]), tonumber(args[2]), tonumber(args[3])
if not (OX and OY and OZ) then
  print("usage: scanpost <x> <y> <z> [radius [everySeconds]]")
  return
end
local R = math.max(1, math.min(48, tonumber(args[4]) or 16))
local EVERY = tonumber(args[5]) or 60
local FIXED_ID = tonumber(args[6])

local scanner = peripheral.find("geo_scanner") or peripheral.find("geoScanner")
if not scanner then error("No Geo Scanner attached to this computer.", 0) end
local function pickScan()
  for _, n in ipairs({ "scan", "scanBlocks", "scanArea", "blocks" }) do
    if type(scanner[n]) == "function" then return scanner[n] end
  end
  local ok, list = pcall(peripheral.getMethods, peripheral.getName(scanner))
  error("The scanner has no scan method. It offers: " .. (ok and type(list) == "table" and table.concat(list, ", ") or "?"), 0)
end
local scanFn = pickScan()

local opened, wireless = false, false
for _, n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n) == "modem" then
    pcall(rednet.open, n); opened = true
    local ok, wl = pcall(peripheral.call, n, "isWireless")
    if ok and wl then wireless = true end
  end
end
if not opened then error("No modem attached to this computer.", 0) end
if not wireless then
  printError("Warning: only a wired modem here. Use a Wireless or Ender Modem to reach the map computer.")
end

local function normBlock(b)
  if type(b) ~= "table" then return nil end
  local name = b.name or b.block or b.id
  if type(name) ~= "string" then return nil end
  if type(b.x) ~= "number" or type(b.y) ~= "number" or type(b.z) ~= "number" then return nil end
  return b.x, b.y, b.z, name
end

local function K(x, y, z) return ((x + 64) * 128 + (y + 64)) * 128 + (z + 64) end
local function isAir(n) return n == "minecraft:air" or n == "minecraft:cave_air" or n == "minecraft:void_air" end

local function packScan(blocks)
  local have, list = {}, {}
  for _, raw in ipairs(blocks) do
    local x, y, z, name = normBlock(raw)
    if name and not isAir(name) then
      have[K(x, y, z)] = true
      list[#list + 1] = { x = x, y = y, z = z, name = name }
    end
  end
  local names, nameIdx, lines = {}, {}, {}
  local hidden = {} -- hidden[x][z] = list of y: solid blocks buried inside the rock
  for i, b in ipairs(list) do
    local x, y, z = b.x, b.y, b.z
    local exposed = math.abs(x) >= R or math.abs(y) >= R or math.abs(z) >= R
    if not exposed then
      exposed = not (have[K(x + 1, y, z)] and have[K(x - 1, y, z)] and have[K(x, y + 1, z)]
        and have[K(x, y - 1, z)] and have[K(x, y, z + 1)] and have[K(x, y, z - 1)])
    end
    if exposed then
      local ni = nameIdx[b.name]
      if not ni then ni = #names + 1; names[ni] = b.name; nameIdx[b.name] = ni end
      lines[#lines + 1] = (OX + x) .. " " .. (OY + y) .. " " .. (OZ + z) .. " " .. ni
    else
      local hx = hidden[x]
      if not hx then hx = {}; hidden[x] = hx end
      local hz = hx[z]
      if not hz then hz = {}; hx[z] = hz end
      hz[#hz + 1] = y
    end
    if i % 5000 == 0 then sleep(0) end
  end
  -- hidden blocks go out as runs: "h x z y1 y2"
  for x, hx in pairs(hidden) do
    for z, ys in pairs(hx) do
      table.sort(ys)
      local a, b
      for _, y in ipairs(ys) do
        if a and y == b + 1 then b = y
        else
          if a then lines[#lines + 1] = "h " .. (OX + x) .. " " .. (OZ + z) .. " " .. (OY + a) .. " " .. (OY + b) end
          a, b = y, y
        end
      end
      if a then lines[#lines + 1] = "h " .. (OX + x) .. " " .. (OZ + z) .. " " .. (OY + a) .. " " .. (OY + b) end
    end
  end
  return names, lines
end

local function send(mapId, blocks)
  local names, lines = packScan(blocks)
  local PER = 1500
  local parts = math.max(1, math.ceil(#lines / PER))
  for p = 1, parts do
    local slice = {}
    for i = (p - 1) * PER + 1, math.min(#lines, p * PER) do slice[#slice + 1] = lines[i] end
    local m = { type = "scan", part = p, parts = parts, cx = OX, cy = OY, cz = OZ, r = R,
      names = names, data = table.concat(slice, "\n") }
    local ok = false
    for _ = 1, 4 do
      rednet.send(mapId, m, "basemap")
      local id, reply = rednet.receive("basemap_ack", 10)
      if id == mapId and type(reply) == "table" and reply.ok then ok = true; break end
    end
    if not ok then return false end
  end
  return true, #lines
end

while true do
  local mapId = FIXED_ID or rednet.lookup("basemap", "map1")
  if not mapId then
    print("Can't find the basemap computer. Check: 'basemap' is running there, it has a Wireless/Ender")
    print("Modem on a free side (wired modems don't count), and it is in range (wireless ~64 blocks, ender any).")
    print("Or pass its ID as the 6th argument: scanpost x y z 16 60 <id>")
  else
    local blocks, err = scanFn(R)
    if type(blocks) ~= "table" then
      print("Scan failed: " .. tostring(err))
    else
      local ok, n = send(mapId, blocks)
      print(ok and ("Sent scan (" .. n .. " records) from " .. OX .. "," .. OY .. "," .. OZ) or "Map computer didn't answer: check range and that it has a Wireless/Ender Modem")
    end
  end
  if EVERY <= 0 then break end
  sleep(EVERY)
end
