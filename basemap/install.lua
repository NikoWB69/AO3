-- install.lua - downloads strike.lua, strikelauncher.lua, worldmap.lua, basemap.lua, survey.lua and scanpost.lua onto this computer/turtle
local base = "https://raw.githubusercontent.com/NikoWB69/ao3/main/basemap/"
for _, name in ipairs({ "strike.lua", "strikelauncher.lua", "worldmap.lua", "basemap.lua", "survey.lua", "scanpost.lua" }) do
  local res = http.get(base .. name .. "?v=" .. tostring(os.epoch and os.epoch("utc") or os.clock()))
  if not res then
    printError("Couldn't download " .. name)
  else
    local f = fs.open(name, "w")
    f.write(res.readAll())
    f.close()
    res.close()
    print("Installed " .. name)
  end
end
