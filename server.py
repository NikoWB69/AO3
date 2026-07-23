local API = {}

API.BASE_URL = "https://docker-r4nv.onrender.com" -- Update if your AO3 bridge is on a different URL than TTS
API.MAX_TEXT_CHARS = 400000

local function httpGetJSON(url)
  local ok, response = pcall(http.get, url)
  if not ok or not response then
    return nil, "HTTP request failed: " .. tostring(response)
  end
  local body = response.readAll()
  response.close()
  local ok2, decoded = pcall(textutils.unserialiseJSON, body)
  if not ok2 or decoded == nil then
    return nil, "Failed to parse JSON response"
  end
  return decoded
end

-- Matches FastAPI @app.get("/search")
function API.search(query)
  local url = API.BASE_URL .. "/search?q=" .. textutils.urlEncode(query)
  local data, err = httpGetJSON(url)
  if not data then return nil, err end

  local results = {}
  for _, work in ipairs(data.results or {}) do
    table.insert(results, {
      id = work.id,
      title = work.title or "Untitled",
      author = work.author or "Anonymous",
      summary = "AO3 Fanfiction Work",
      formats = {},
    })
  end
  return results
end

-- Matches FastAPI @app.get("/work/{work_id}")
function API.getFullText(item)
  local url = API.BASE_URL .. "/work/" .. tostring(item.id)
  local data, err = httpGetJSON(url)
  if not data then return nil, err end

  local body = data.text or "No text content found."
  if #body > API.MAX_TEXT_CHARS then
    body = body:sub(1, API.MAX_TEXT_CHARS) .. "\n\n[... truncated ...]"
  end
  return body
end

return API
