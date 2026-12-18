-- strikelauncher.lua - the receiving end of the orbital strike map (strike.lua).
-- Put it on a computer near your launch build, with a Wireless or Ender Modem. When the map fires it prints the
-- target and drives a redstone side; wire that side to whatever your build uses (a Create clutch, a dispenser
-- bank, a PneumaticCraft drone launch pad...). Edit onStrike() for anything smarter.
--
--   strikelauncher [side [seconds]]      defaults: back, 2

local args = { ... }
local SIDE = args[1] or "back"
local SECS = tonumber(args[2]) or 2

local opened = false
for _, n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n) == "modem" then pcall(rednet.open, n); opened = true end
end
if not opened then error("No modem on this computer.", 0) end

local function onStrike(m)
  print(("STRIKE at x=%d z=%d radius %d"):format(m.x, m.z, m.radius or 0))
  redstone.setOutput(SIDE, true)
  sleep(SECS)
  redstone.setOutput(SIDE, false)
end

print("Launcher #" .. os.getComputerID() .. " waiting on protocol 'orbital', redstone side " .. SIDE)
local lastId
while true do
  local from, m = rednet.receive("orbital")
  if type(m) == "table" and m.type == "strike" and type(m.x) == "number" and type(m.z) == "number" and m.id ~= lastId then
    lastId = m.id
    rednet.send(from, { ok = true, x = m.x, z = m.z }, "orbital_ack")
    onStrike(m)
  end
end
