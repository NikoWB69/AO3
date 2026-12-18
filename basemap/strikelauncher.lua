-- strikelauncher.lua - the receiving end of the orbital strike map (strike.lua), built for the Ars Nouveau
-- Warping Spell Prism (Ars Controle) + a Spell Turret. See the README, "Building the launcher".
--
--   strikelauncher <redstoneSide> [pulseSeconds [originX originZ [maxRange]]]
--
--   redstoneSide   the side of THIS computer that touches the Spell Turret
--   pulseSeconds   how long to hold the signal (default 0.5)
--   originX/Z      where the prism stands; with maxRange (default 1000) strikes further away are refused,
--                  so you never pay Source for distance (your Ars Controle config makes the first 1024 free)
--
-- The Warping Spell Prism must be attached to this computer (touching it, or on a wired modem network) and
-- a Wireless or Ender Modem must be attached so the map can reach it.

local args = { ... }
local SIDE = args[1]
local PULSE = tonumber(args[2]) or 0.5
local OX, OZ, RANGE = tonumber(args[3]), tonumber(args[4]), tonumber(args[5]) or 1000
if not SIDE then
  print("usage: strikelauncher <redstoneSide> [pulseSeconds [originX originZ [maxRange]]]")
  return
end

local modem = false
for _, n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n) == "modem" then pcall(rednet.open, n); modem = true end
end
if not modem then error("No modem on this computer.", 0) end

local function findPrism()
  for _, n in ipairs(peripheral.getNames()) do
    local t = peripheral.getType(n) or ""
    if t:find("warping_spell_prism", 1, true) then return peripheral.wrap(n), n end
  end
end

local prism, pname = findPrism()
print("Launcher #" .. os.getComputerID() .. ", redstone side " .. SIDE .. ", pulse " .. PULSE .. "s")
print(prism and ("Warping Spell Prism: " .. pname) or "Warping Spell Prism: NOT FOUND (strikes will be refused)")
if OX then print("Range guard: " .. RANGE .. " blocks from " .. OX .. ", " .. OZ) end

local lastId
while true do
  local from, m = rednet.receive("orbital")
  if type(m) == "table" and m.type == "strike" and type(m.x) == "number" and type(m.z) == "number" and m.id ~= lastId then
    lastId = m.id
    local x, y, z = math.floor(m.x), math.floor(m.y or 70), math.floor(m.z)
    local ok, why = true, nil
    prism = prism or findPrism()
    if not prism then ok, why = false, "no Warping Spell Prism attached"
    elseif OX and math.sqrt((x - OX) ^ 2 + (z - OZ) ^ 2) > RANGE then ok, why = false, "target is out of range" end
    if ok then
      local set, err = pcall(prism.setTarget, x, y, z)
      if not set then ok, why = false, tostring(err) end
    end
    if ok then
      local need = pcall(prism.sourceNeeded) and prism.sourceNeeded() or 0
      print(("STRIKE x=%d y=%d z=%d (source needed: %s)"):format(x, y, z, tostring(need)))
      redstone.setOutput(SIDE, true)
      sleep(PULSE)
      redstone.setOutput(SIDE, false)
    else
      print("REFUSED: " .. tostring(why))
    end
    rednet.send(from, { ok = ok, x = x, y = y, z = z, why = why }, "orbital_ack")
  end
end
