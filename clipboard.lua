-- Clipboard history: searchable clips with filters, previews and rich metadata.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local M = {}

local function scriptPath(name)
  local root = (Config.paths and (Config.paths.config or Config.paths.shellDir)) or ""
  return root .. "/scripts/" .. name
end

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function splitLine(line)
  local s = tostring(line or "")
  local id, preview = s:match("^([^\t]*)\t(.*)$")
  if not id then return "", s end
  return (id:gsub("[^%d]", "")), preview
end

local function isPic(preview)
  return tostring(preview or ""):match("^%[%[%s*[Bb][Ii][Nn][Aa][Rr][Yy]") ~= nil
end

local FUNCTION_NAMES = {}
for _, word in ipairs {
  "fn", "function", "local", "def", "class", "import", "from",
  "const", "let", "var", "pub", "struct", "enum", "impl", "trait", "use", "mod",
  "package", "return", "if", "else", "elseif", "then", "end", "for", "while",
  "in", "do", "match", "loop", "break", "continue", "true", "false", "nil",
  "null", "and", "or", "not", "self", "this", "new", "async", "await", "export",
  "default", "try", "except", "with", "lambda", "yield", "pass", "SELECT",
  "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
  "CREATE", "TABLE", "ALTER", "DROP", "JOIN", "ON", "AS", "ORDER", "BY",
  "LIMIT", "GROUP", "AND", "OR", "NOT", "NULL",
} do
  FUNCTION_NAMES[word] = true
end

local CODE_PATTERNS = {
  "^%s*fn%s", "^%s*function%s", "^%s*local%s", "^%s*def%s", "^%s*class%s",
  "^%s*import%s", "^%s*from%s", "^%s*const%s", "^%s*let%s", "^%s*var%s",
  "^%s*pub%s", "^%s*struct%s", "^%s*enum%s", "^%s*impl%s", "^%s*package%s",
  "^%s*use%s", "^%s*SELECT%s", "^%s*INSERT%s", "^%s*UPDATE%s", "^%s*DELETE%s",
  "^%s*CREATE%s", "^%s*ALTER%s", "^%s*DROP%s", "^%s*#!%s*", "^%s*git%s",
  "^%s*npm%s", "^%s*pnpm%s", "^%s*yarn%s", "^%s*docker%s", "^%s*kubectl%s",
  "^%s*cargo%s", "^%s*go%s", "^%s*python3?%s", "^%s*pip3?%s", "^%s*curl%s",
  "^%s*wget%s", "^%s*sudo%s", "^%s*ssh%s", "^%s*make%s", "^%s*nix%s",
  "^%s*systemctl%s", "^%s*wpctl%s",
}

local FILTERS = {
  { key = "all", label = "All" },
  { key = "pinned", label = "Pinned" },
  { key = "links", label = "Links" },
  { key = "code", label = "Code" },
  { key = "images", label = "Images" },
}

local function isHexColor(s)
  return s:match("^#%x%x%x$") ~= nil or s:match("^#%x%x%x%x%x%x$") ~= nil or s:match("^#%x%x%x%x%x%x%x%x$") ~= nil
end

local function linkHost(s)
  local host = s:match("^https?://([^/%?#:]+)") or s:match("^www%.([^/%?#:]+)")
  return host and host:lower() or ""
end

local function looksLikeLink(s)
  if s:find("%s") then return false end
  if s:match("^https?://%S+$") then return true end
  if s:match("^www%.[%w%-%.]+%.[%a]+/?%S*$") then return true end
  return false
end

local function looksLikeCode(raw, s)
  if s == "" then return false end
  if s:match("^[%{%[]") and (s:match("[\"']") or s:find("}", 1, true) or s:find("]", 1, true)) then
    return true
  end
  for _, pat in ipairs(CODE_PATTERNS) do
    if s:match(pat) then return true end
  end
  if s:find("=>", 1, true) or s:find("->", 1, true) or s:find(":=", 1, true) then return true end
  local lines = 0
  for _ in raw:gmatch("[^\r\n]+") do lines = lines + 1 end
  if lines > 1 then
    local _, braces = raw:gsub("[{}%(%)%[%]]", "")
    local _, semis = raw:gsub(";", "")
    local _, equals = raw:gsub("==", "")
    if (braces >= 2 and semis >= 1) or braces >= 4 or (equals >= 1 and braces >= 1) then return true end
    if raw:match("\n%s+local%s") or raw:match("\n%s+return%s") or raw:match("\n%s+if%s") then return true end
  end
  if s:match("^%s*<[%w/]") then return true end
  return false
end

local function langFor(raw, s)
  local low = raw:lower()
  local sl = s:lower()
  if s:match("^%s*[%{%[]") and (low:find('":', 1, true) or sl:find("true", 1, true) or sl:find("null", 1, true)) then
    return "JSON"
  end
  if sl:match("^%s*select%s") or sl:match("^%s*insert%s") or sl:match("^%s*update%s") or sl:match("^%s*delete%s") then
    return "SQL"
  end
  if low:find("local ", 1, true) or low:find("function", 1, true) or low:find("elseif", 1, true)
    or (low:find(" then", 1, true) and low:find(" end", 1, true)) then
    return "Lua"
  end
  if s:match("^%s*#!") or sl:match("^%s*(git|docker|kubectl|cargo|npm|pnpm|yarn|sudo|ssh|curl|wget)%s") then
    return "Shell"
  end
  if low:find("fn ", 1, true) or low:find("let ", 1, true) or low:find("pub fn", 1, true) then return "Rust" end
  if low:find("def ", 1, true) or low:find("import ", 1, true) or low:find("class ", 1, true) then return "Python" end
  return "Code"
end

local function classify(preview, pic)
  if pic then return "image", nil end
  local s = trim(preview)
  if isHexColor(s) then return "color", nil end
  if looksLikeLink(s) then return "link", linkHost(s) end
  if looksLikeCode(preview, s) then return "code", langFor(preview, s) end
  return "text", nil
end

local metaFile = ((Config.paths and Config.paths.stateDir) or "") .. "/clipboard.json"

local function readMeta()
  local pins, seen = {}, {}
  if type(__read) == "function" then
    local ok, raw = pcall(__read, metaFile)
    if ok and type(raw) == "string" and #raw > 0 then
      local good, data = pcall(json.decode, raw)
      if good and type(data) == "table" then
        if type(data.pins) == "table" then
          for k, v in pairs(data.pins) do if v == true then pins[tostring(k)] = true end end
        end
        if type(data.seen) == "table" then
          for k, v in pairs(data.seen) do
            local n = tonumber(v)
            if n and n > 0 then seen[tostring(k)] = n end
          end
        end
      end
    end
  end
  return pins, seen
end

local initialPins, initialSeen = readMeta()

local C = state {
  rows = {},
  index = 1,
  filter = "all",
  query = "",
  loaded = false,
  loading = false,
  thumbs = {},
  previews = {},
  imageDims = {},
  activeId = "",
  pins = initialPins,
  seen = initialSeen,
  error = "",
}

local loadGen = 0
local decoding = {}
local previewLoading = {}

local function saveMeta()
  local pins, seen = {}, {}
  for k, v in pairs(C.pins or {}) do if v == true then pins[tostring(k)] = true end end
  for k, v in pairs(C.seen or {}) do
    local n = tonumber(v)
    if n and n > 0 then seen[tostring(k)] = n end
  end
  pcall(file.write, metaFile, json.encode { pins = pins, seen = seen } .. "\n")
end

local function filteredRows()
  local q = trim(C.query):lower()
  local f = C.filter or "all"
  local out = {}
  for _, row in ipairs(C.rows or {}) do
    local ok = true
    if f == "pinned" then
      ok = C.pins[row.id] == true
    elseif f == "links" then
      ok = row.kind == "link"
    elseif f == "code" then
      ok = row.kind == "code"
    elseif f == "images" then
      ok = row.pic == true
    end
    if ok and q ~= "" then
      local hay = tostring(row.text or "") .. "\n" .. tostring(row.kind or "") .. "\n"
        .. tostring(row.host or "") .. "\n" .. tostring(row.lang or "") .. "\n" .. tostring(row.line or "")
      ok = hay:lower():find(q, 1, true) ~= nil
    end
    if ok then out[#out + 1] = row end
  end
  return out
end

local function selection()
  local rows = filteredRows()
  local n = #rows
  if n == 0 then return nil, 0, rows end
  local i = math.max(1, math.min(n, tonumber(C.index) or 1))
  return rows[i], i, rows
end

local function syncActive(reset)
  if reset then C.index = 1 end
  local row, i = selection()
  if i > 0 then C.index = i end
  C.activeId = row and row.id or ""
  return row, i
end

local function parseRow(line)
  local id, preview = splitLine(line)
  if id == "" then return nil end
  local pic = isPic(preview)
  local kind, extra = classify(preview, pic)
  return {
    key = "clip:" .. id,
    id = id,
    line = line,
    text = preview,
    pic = pic,
    kind = kind,
    host = kind == "link" and extra or nil,
    lang = kind == "code" and extra or nil,
  }
end

local function requestPreview(row)
  if not row or row.id == nil or row.id == "" then return end
  local id = row.id
  local gen = loadGen
  if row.pic then
    if C.thumbs[id] or decoding[id] then return end
    decoding[id] = true
    local job = spawn {
      cmd = { "bash", scriptPath("clip-decode.sh") },
      stdin = true,
      on_exit = function(out, code)
        decoding[id] = nil
        if gen ~= loadGen or (code and code ~= 0) then return end
        local path = trim(out or "")
        if path == "" then return end
        local nt = {}
        for k, v in pairs(C.thumbs or {}) do nt[k] = v end
        nt[id] = path
        C.thumbs = nt
        local w, h = 0, 0
        pcall(function() w, h = image_size(path) end)
        if w and h and w > 0 and h > 0 then
          local nd = {}
          for k, v in pairs(C.imageDims or {}) do nd[k] = v end
          nd[id] = { w = w, h = h }
          C.imageDims = nd
        end
      end,
    }
    job:write(id .. "\n")
    job:close()
  else
    if C.previews[id] ~= nil or previewLoading[id] then return end
    previewLoading[id] = true
    exec({ "cliphist", "decode", id }, function(out, code)
      previewLoading[id] = nil
      if gen ~= loadGen or (code and code ~= 0) then return end
      local text = tostring(out or "")
      if text:sub(-2) == "\r\n" then
        text = text:sub(1, -3)
      elseif text:sub(-1) == "\n" then
        text = text:sub(1, -2)
      end
      if #text > 30000 then text = text:sub(1, 30000) end
      local np = {}
      for k, v in pairs(C.previews or {}) do np[k] = v end
      np[id] = text
      C.previews = np
    end)
  end
end

watch(function() return C.activeId end, function(id)
  if type(id) ~= "string" or id == "" then return end
  local row
  for _, r in ipairs(C.rows or {}) do
    if r.id == id then row = r; break end
  end
  if row then requestPreview(row) end
end)

local function doLoad()
  loadGen = loadGen + 1
  local my = loadGen
  C.loading = true
  C.loaded = false
  C.error = ""
  C.rows = {}
  C.index = 1
  C.thumbs = {}
  C.previews = {}
  C.imageDims = {}
  C.activeId = ""
  decoding = {}
  previewLoading = {}
  exec({ "bash", scriptPath("clip-decode.sh"), "--gc" })
  exec({ "cliphist", "list" }, function(out, code, err)
    if my ~= loadGen then return end
    C.loading = false
    C.loaded = true
    if code and code ~= 0 then
      C.error = trim(err or "") ~= "" and trim(err) or "cliphist list failed"
      C.rows = {}
      C.activeId = ""
      return
    end
    local rows = {}
    for line in tostring(out or ""):gmatch("[^\r\n]+") do
      if #rows >= 80 then break end
      local row = parseRow(line)
      if row then rows[#rows + 1] = row end
    end
    local now = math.floor(time.now())
    local changed = false
    local nextSeen = {}
    for _, row in ipairs(rows) do
      local t = tonumber(C.seen[row.id])
      if not t then t = now; changed = true end
      nextSeen[row.id] = t
    end
    local present = {}
    for _, row in ipairs(rows) do present[row.id] = true end
    local nextPins = {}
    for id, v in pairs(C.pins or {}) do
      if v and present[id] then nextPins[id] = true
      elseif v then changed = true end
    end
    for id in pairs(C.seen or {}) do
      if not present[id] then changed = true end
    end
    C.seen = nextSeen
    C.pins = nextPins
    if changed then saveMeta() end
    C.rows = rows
    syncActive(true)
  end)
end

function M.open()
  C.query = ""
  C.filter = "all"
  C.index = 1
  C.error = ""
  C.loaded = false
  C.loading = true
  doLoad()
end

function M.setQuery(q)
  local nextQ = tostring(q or "")
  if C.query == nextQ then return end
  C.query = nextQ
  C.index = 1
  syncActive(false)
end

function M.setFilter(key)
  local ok = false
  for _, f in ipairs(FILTERS) do if f.key == key then ok = true; break end end
  if not ok or C.filter == key then return end
  C.filter = key
  C.index = 1
  syncActive(false)
end

function M.cycleFilter(dir)
  local at = 1
  for i, f in ipairs(FILTERS) do
    if f.key == C.filter then at = i; break end
  end
  local n = #FILTERS
  at = ((at - 1 + (dir or 1)) % n) + 1
  M.setFilter(FILTERS[at].key)
end

function M.select(i)
  local rows = filteredRows()
  if #rows == 0 then return end
  C.index = math.max(1, math.min(#rows, tonumber(i) or 1))
  syncActive(false)
end

function M.move(dir)
  local rows = filteredRows()
  local n = #rows
  if n == 0 then return end
  local at = math.max(1, math.min(n, tonumber(C.index) or 1))
  if dir > 0 then at = math.min(n, at + 1) else at = math.max(1, at - 1) end
  C.index = at
  syncActive(false)
end

local function copyRow(row)
  if not row or row.id == "" then return end
  exec({ "bash", "-c", 'cliphist decode "$1" | wl-copy', "_", row.id })
  Ui.closeMenus()
end

function M.activate(row)
  copyRow(row)
end

function M.activateSelected()
  local row = selection()
  copyRow(row)
end

function M.openLink(row)
  if not row or row.kind ~= "link" then return end
  local url = trim(row.text or "")
  if not url:match("^https?://") then url = "https://" .. url end
  exec({ "xdg-open", url })
  Ui.closeMenus()
end

function M.togglePin()
  local row = selection()
  if not row then return end
  local np = {}
  for k, v in pairs(C.pins or {}) do np[k] = v end
  if np[row.id] then np[row.id] = nil else np[row.id] = true end
  C.pins = np
  saveMeta()
  syncActive(false)
end

function M.deleteSelected()
  local row = selection()
  if not row or row.id == "" then return end
  local id = row.id
  local gen = loadGen
  local job = spawn {
    cmd = { "cliphist", "delete" },
    stdin = true,
    on_exit = function(out, code)
      if gen ~= loadGen then return end
      if code and code ~= 0 then
        local why = trim(out or "")
        C.error = why ~= "" and why or "Could not remove clip"
        return
      end
      local rows = {}
      for _, r in ipairs(C.rows or {}) do
        if r.id ~= id then rows[#rows + 1] = r end
      end
      C.rows = rows
      local np, ns = {}, {}
      for k, v in pairs(C.pins or {}) do if k ~= id then np[k] = v end end
      for k, v in pairs(C.seen or {}) do if k ~= id then ns[k] = v end end
      C.pins = np
      C.seen = ns
      saveMeta()
      syncActive(false)
    end,
  }
  job:write(tostring(row.line or "") .. "\n")
  job:close()
end

---------------------------------------------------------------- rendering

local function typeGlyph(kind)
  if kind == "code" then return "󰅩" end
  if kind == "link" then return "󰌷" end
  if kind == "image" then return "󰋩" end
  if kind == "color" then return "󰏘" end
  return "󰈙"
end

local function typeLabel(row)
  if row.kind == "code" then return row.lang or "Code" end
  if row.kind == "link" then return row.host and row.host ~= "" and row.host or "Link" end
  if row.kind == "image" then return "Image" end
  if row.kind == "color" then return "Color" end
  return "Text"
end

local function tagLabel(row)
  if row.kind == "code" then return "code" end
  if row.kind == "link" then return "link" end
  if row.kind == "image" then return "img" end
  if row.kind == "color" then return "hex" end
  return "txt"
end

local function relTime(ts)
  local t = tonumber(ts)
  if not t then return "recently" end
  local dt = math.max(0, math.floor(time.now() - t))
  if dt < 5 then return "just now" end
  if dt < 60 then return dt .. "s ago" end
  if dt < 3600 then return math.floor(dt / 60) .. " min ago" end
  if dt < 86400 then return math.floor(dt / 3600) .. " h ago" end
  return math.floor(dt / 86400) .. " d ago"
end

local function hexParts(hex)
  hex = tostring(hex or "#000000"):gsub("^#", "")
  if #hex == 3 then
    hex = hex:sub(1, 1) .. hex:sub(1, 1) .. hex:sub(2, 2) .. hex:sub(2, 2) .. hex:sub(3, 3) .. hex:sub(3, 3)
  elseif #hex == 8 then
    hex = hex:sub(1, 6)
  end
  local r = tonumber(hex:sub(1, 2), 16) or 0
  local g = tonumber(hex:sub(3, 4), 16) or 0
  local b = tonumber(hex:sub(5, 6), 16) or 0
  return r, g, b
end

local function rgbText(hex)
  local r, g, b = hexParts(hex)
  return "R " .. r .. "  G " .. g .. "  B " .. b
end

local function colorValue(hex)
  local r, g, b = hexParts(hex)
  return string.format("#%02x%02x%02x", r, g, b)
end

local function imageInfo(row)
  local inside = tostring(row.text or ""):match("binary%s+data%s+(.-)%]%]") or ""
  local tokens = {}
  for t in inside:gmatch("%S+") do tokens[#tokens + 1] = t end
  local size, format, dims = "", "", ""
  if #tokens >= 3 then
    size = tokens[1] .. " " .. tokens[2]
    format = tokens[3] and string.upper(tokens[3]) or ""
    if tokens[4] then dims = tokens[4]:gsub("[xX]", " × ") end
  else
    size = trim(inside)
  end
  local d = (C.imageDims or {})[row.id]
  if d and d.w and d.h then dims = tostring(d.w) .. " × " .. tostring(d.h) end
  return size, format, dims
end

local function metaFor(row)
  local content = not row.pic and (C.previews or {})[row.id] or nil
  local text = content or row.text or ""
  local typeText, sizeText
  if row.pic then
    local size, fmt, dims = imageInfo(row)
    typeText = "Image" .. (fmt ~= "" and (" · " .. fmt) or "")
    local bits = {}
    if size ~= "" then bits[#bits + 1] = size end
    if dims ~= "" then bits[#bits + 1] = dims end
    sizeText = #bits > 0 and table.concat(bits, " · ") or "Image"
  elseif row.kind == "color" then
    local value = colorValue(trim(text))
    typeText = "Color · Hex"
    sizeText = rgbText(value) .. " · " .. #trim(text) .. " chars"
  else
    local lines = 1
    local nl = select(2, text:gsub("\n", ""))
    if nl > 0 then lines = nl + 1 end
    local chars = #text
    if row.kind == "code" then
      typeText = "Code" .. ((row.lang and row.lang ~= "" and row.lang ~= "Code") and (" · " .. row.lang) or "")
    elseif row.kind == "link" then
      typeText = "Link" .. ((row.host and row.host ~= "") and (" · " .. row.host) or "")
    else
      typeText = "Text"
    end
    sizeText = lines .. (lines == 1 and " line" or " lines") .. " · "
      .. chars .. (chars == 1 and " char" or " chars")
  end
  return typeText, sizeText, relTime((C.seen or {})[row.id])
end

local function tokenizeLine(line, c)
  local out = {}
  local function push(text, color, opts)
    if text == nil or text == "" then return end
    out[#out + 1] = { text = text, color = color, italic = opts and opts.italic, weight = opts and opts.weight }
  end
  local i, len = 1, #line
  while i <= len do
    local rest = line:sub(i)
    local ws = rest:match("^%s+")
    if ws then
      local spaces = ws:gsub("\t", "    ")
      push(spaces, c.fg)
      i = i + #ws
    else
      local comment = rest:match("^%-%-.*") or rest:match("^//.*")
      if not comment and rest:sub(1, 1) == "#" then
        if not rest:match("^#%x%x%x%f[^%x]") and not rest:match("^#%x%x%x%x%x%x") then
          comment = rest
        end
      end
      if comment then
        push(comment, c.fgSub, { italic = true })
        break
      end
      local q = rest:sub(1, 1)
      if q == '"' or q == "'" or q == "`" then
        local j = i + 1
        while j <= len do
          local ch = line:sub(j, j)
          if ch == "\\" then j = j + 2
          elseif ch == q then j = j + 1; break
          else j = j + 1 end
        end
        push(line:sub(i, math.min(len, j - 1)), c.good)
        i = j
      else
        local num = rest:match("^%d+%.?%d*")
        if num then
          push(num, c.warning)
          i = i + #num
        else
          local ident = rest:match("^[%a_][%w_]*")
          if ident then
            local kw = FUNCTION_NAMES[ident] == true
            push(ident, kw and c.accent or c.fg, kw and { weight = 600 } or nil)
            i = i + #ident
          else
            push(rest:sub(1, 1), c.fgSub)
            i = i + 1
          end
        end
      end
    end
  end
  return out
end

local function codeLineNode(line, c, size)
  local built = { gap = 0, align = "center", h = math.max(16, math.floor(size * 1.45 + 0.5)), clip = true }
  local tokens = tokenizeLine(line, c)
  if #tokens == 0 then
    built[#built + 1] = text { " ", size = size, font = Theme.fontUi(), color = c.fg, lines = 1 }
  else
    for _, tok in ipairs(tokens) do
      built[#built + 1] = text {
        tok.text, size = size, font = Theme.fontUi(), color = tok.color,
        italic = tok.italic, weight = tok.weight, lines = 1,
      }
    end
  end
  return row(built)
end

local function textLineNode(line, c, size, maxW, fontFor)
  return text {
    line ~= "" and line or " ",
    size = size, font = fontFor or Theme.fontUi(), color = c.fg,
    lines = 1, elide = true, max_w = maxW,
  }
end

local function splitLines(text)
  text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines > 1 and lines[#lines] == "" and text:sub(-1) ~= "\n" then lines[#lines] = nil end
  return lines
end

local function renderContent(clip, maxW, maxH, c)
  if clip.pic then
    local path = (C.thumbs or {})[clip.id]
    if type(path) == "string" and path ~= "" then
      local d = (C.imageDims or {})[clip.id]
      local boxW = math.max(40, maxW - 16)
      local boxH = math.max(40, maxH - 16)
      if d and d.w and d.h and d.w > 0 and d.h > 0 then
        local scale = math.min(boxW / d.w, boxH / d.h)
        local w = math.max(1, math.floor(d.w * scale + 0.5))
        local h = math.max(1, math.floor(d.h * scale + 0.5))
        return col {
          w = maxW, h = maxH, align = "center", justify = "center",
          image { src = path, w = w, h = h, fit = "contain", radius = Theme.radius, clip = true },
        }
      end
      return col {
        w = maxW, h = maxH, align = "center", justify = "center",
        image { src = path, w = boxW, h = boxH, fit = "contain", radius = Theme.radius },
      }
    end
    return col {
      w = maxW, h = maxH, align = "center", justify = "center", gap = 8,
      spinner { size = 20, color = c.accent },
      text { "Decoding image…", size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub },
    }
  end

  if clip.kind == "color" then
    local value = colorValue(trim((C.previews or {})[clip.id] or clip.text))
    local swatchH = math.max(60, math.min(140, maxH - 78))
    return col {
      w_frac = 1, gap = 10,
      col {
        w_frac = 1, h = swatchH, bg = value, radius = Theme.radius,
        border = Theme.hairline(), border_width = 1,
      },
      text {
        value, size = Theme.typeTitle() + 1, weight = 600, font = Theme.fontUi(),
        color = c.fg, lines = 1,
      },
      text { rgbText(value), size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1 },
    }
  end

  local content = (C.previews or {})[clip.id]
  if content == nil then
    return col {
      w = maxW, h = maxH, align = "center", justify = "center", gap = 8,
      spinner { size = 18, color = c.accent },
      text { "Loading preview…", size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub },
    }
  end

  if clip.kind == "link" then
    local value = trim(content)
    local host = linkHost(value)
    local out = {
      w_frac = 1, gap = 8, align = "stretch",
      row {
        gap = 8, align = "center",
        text { typeGlyph("link"), font = Theme.fontIcons(), size = 15, color = c.fgSub },
        text {
          host ~= "" and host or "Link", size = Theme.typeTitle(),
          font = Theme.fontFor(host ~= "" and host or "Link"), weight = 600, color = c.fg, lines = 1, elide = true, grow = 1,
        },
      },
      text {
        value, size = Theme.typeBody(), font = Theme.fontUi(), color = c.accent,
        lines = 5, elide = true, max_w = math.max(80, maxW - 8),
      },
      button {
        h = 28, pad_x = 10, align = "center", justify = "center",
        bg = Theme.hotSoft(), hover_bg = Theme.hot(),
        border = Theme.hairline(), border_width = 1, radius = Theme.radius,
        cursor = "pointer", animate = Motion.fast,
        on_click = function() M.openLink(clip) end,
        text { "Open link", size = Theme.typeCaption(), font = Theme.fontUi(), color = c.accent },
      },
    }
    return col(out)
  end

  local lines = splitLines(content)
  local size = Theme.typeBody()
  local lineH = math.max(16, math.floor(size * 1.45 + 0.5))
  local maxLines = math.max(1, math.floor(maxH / lineH))
  local out = { w_frac = 1, gap = 2, align = "stretch", clip = true }
  local shown = 0
  for _, line in ipairs(lines) do
    if shown >= maxLines then break end
    if clip.kind == "code" then
      out[#out + 1] = codeLineNode(line, c, size)
    else
      out[#out + 1] = textLineNode(line, c, size, math.max(80, maxW - 4), Theme.fontFor(line))
    end
    shown = shown + 1
  end
  if #lines > shown then
    out[#out + 1] = text {
      "… " .. tostring(#lines - shown) .. " more lines",
      size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1,
    }
  end
  return col(out)
end

local function keycap(label, c)
  return row {
    h = 20, pad_x = 6, align = "center", justify = "center",
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
    text { label, size = math.max(9, Theme.typeCaption() - 1), font = Theme.fontUi(), color = c.fgSub, lines = 1 },
  }
end

local function hint(label, keys, on_click, c)
  local parts = { gap = 5, align = "center" }
  parts[#parts + 1] = text { label, size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1 }
  for _, k in ipairs(keys) do parts[#parts + 1] = keycap(k, c) end
  local content = row(parts)
  if on_click then
    return button {
      h = 24, pad_x = 4, bg = "transparent", hover_bg = Theme.hot(),
      radius = Theme.radius, cursor = "pointer", on_click = on_click, content,
    }
  end
  return content
end

local function metaRow(label, value, c)
  return row {
    h = 20, align = "center", gap = 10,
    text { label, size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1, grow = 1 },
    text {
      value, size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fg,
      lines = 1, elide = true, text_align = "end",
    },
  }
end

local function renderBody(opts)
  opts = opts or {}
  local width = math.max(300, tonumber(opts.width) or 700)
  local height = math.max(200, tonumber(opts.height) or 480)
  local c = Theme.colors()
  local caption = Theme.typeCaption()
  local bodySize = Theme.typeBody()
  local gap = Theme.gap

  local rows = filteredRows()
  local n = #rows
  local idx = n > 0 and math.max(1, math.min(n, tonumber(C.index) or 1)) or 0
  local selected = idx > 0 and rows[idx] or nil
  local loaded = C.loaded == true
  local loading = C.loading == true

  local tabsRow = row { h = 28, align = "center", gap = 4, shrink = 1 }
  for _, f in ipairs(FILTERS) do
    local active = (C.filter or "all") == f.key
    tabsRow[#tabsRow + 1] = button {
      key = "clip-tab:" .. f.key,
      h = 26, pad_x = 11, align = "center", justify = "center",
      radius = Theme.radius, animate = Motion.fast,
      bg = active and c.surfaceHover or "transparent",
      hover_bg = active and c.surfaceHover or Theme.hot(),
      border = active and Theme.hairline() or nil,
      border_width = active and 1 or 0,
      color = active and c.fg or c.fgSub,
      size = bodySize, font = Theme.fontUi(), text = f.label,
      on_click = function() M.setFilter(f.key) end,
    }
  end
  tabsRow[#tabsRow + 1] = spacer()
  tabsRow[#tabsRow + 1] = text {
    tostring(n) .. (n == 1 and " item" or " items"),
    size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1, tnum = true,
  }

  local tabsH = 28
  local footerH = 26
  local mainH = math.max(150, height - tabsH - footerH - gap * 2)
  local leftW = math.max(150, math.floor((width - gap) * 0.43))
  local rightW = math.max(150, width - leftW - gap)

  local listNode
  if n == 0 then
    local message
    if not loaded and loading then
      message = "Loading clipboard…"
    elseif trim(C.query) ~= "" then
      message = "No matching clips"
    elseif (C.filter or "all") == "pinned" then
      message = "No pinned clips"
    elseif loaded then
      message = "No clipboard history"
    else
      message = "Loading clipboard…"
    end
    listNode = col {
      w = leftW, h = mainH, align = "center", justify = "center", gap = 10,
      (not loaded and loading) and spinner { size = 20, color = c.accent } or nil,
      text { message, size = bodySize, font = Theme.fontUi(), color = c.fgSub },
    }
  else
    listNode = list {
      items = rows,
      row = 50,
      h = mainH,
      w = leftW,
      gap = 3,
      selected = idx,
      render = function(item, i)
        local active = i == idx
        local pinned = (C.pins or {})[item.id] == true
        local icon
        if item.kind == "image" then
          local thumb = (C.thumbs or {})[item.id]
          if type(thumb) == "string" and thumb ~= "" then
            icon = image { src = thumb, w = 30, h = 30, fit = "cover", radius = Theme.radius, clip = true }
          else
            icon = text { typeGlyph("image"), font = Theme.fontIcons(), size = 15, color = c.fgSub }
          end
        elseif item.kind == "color" then
          local value = colorValue(trim(item.text or ""))
          icon = row { w = 16, h = 16, bg = value, radius = 3, border = Theme.hairline(), border_width = 1 }
        else
          icon = text { typeGlyph(item.kind), font = Theme.fontIcons(), size = 15, color = active and c.accent or c.fgSub }
        end
        local primary = item.kind == "image" and "Image"
          or item.kind == "color" and colorValue(trim(item.text or ""))
          or tostring(item.text or "")
        if trim(primary) == "" then primary = "(empty)" end
        local sub = item.kind == "link" and (item.host and item.host ~= "" and item.host or "Link")
          or item.kind == "code" and ((item.lang or "Code") .. " · code")
          or item.kind == "image" and "Image"
          or item.kind == "color" and "Color"
          or "Text"
        return stack {
          key = item.key,
          h = 50,
          bg = active and c.surfaceHover or nil,
          hover_bg = c.surfaceHover,
          radius = Theme.radius,
          cursor = "pointer",
          animate = Motion.fast,
          on_click = function()
            if active then
              copyRow(item)
            else
              C.index = i
              syncActive(false)
            end
          end,
          active and row { w = 1, h = 32, bg = c.accent } or nil,
          row {
            h = 50, pad_x = 8, gap = 8, align = "center", w_frac = 1,
            row {
              w = 34, h = 34, radius = Theme.radius, bg = c.surface,
              align = "center", justify = "center",
              icon,
            },
            col {
              gap = 1, grow = 1, shrink = 1,
              text {
                primary, size = bodySize, font = Theme.fontFor(primary),
                color = c.fg, lines = 1, elide = true,
              },
              text {
                sub, size = math.max(9, caption - 1), font = Theme.fontUi(),
                color = c.fgSub, lines = 1, elide = true,
              },
            },
            pinned and text {
              "󰐃", font = Theme.fontIcons(), size = 11, color = c.accent, lines = 1,
            } or text {
              tagLabel(item), size = math.max(9, caption - 1), font = Theme.fontUi(),
              color = c.fgSub, lines = 1, elide = false,
            },
          },
        }
      end,
    }
  end

  local metaH = 72
  local previewH = math.max(100, mainH - metaH - gap)
  local previewBox
  if selected then
    local content = renderContent(selected, rightW - 24, previewH - 24, c)
    previewBox = col {
      w = rightW, h = previewH, pad = 12, gap = 4, align = "stretch", clip = true,
      bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
      content,
    }
  else
    previewBox = col {
      w = rightW, h = previewH, pad = 12, align = "center", justify = "center", gap = 8,
      bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
      (not loaded and loading) and spinner { size = 20, color = c.accent } or nil,
      text {
        (not loaded and loading) and "Loading clipboard…"
          or (C.error ~= "" and C.error or "Select a clip to preview"),
        size = bodySize, font = Theme.fontUi(), color = C.error ~= "" and c.critical or c.fgSub,
      },
    }
  end

  local metaCol = col { w = rightW, h = metaH, gap = 4, align = "stretch", justify = "start" }
  if selected then
    local typeText, sizeText, copiedText = metaFor(selected)
    metaCol[#metaCol + 1] = metaRow("Type", typeText, c)
    metaCol[#metaCol + 1] = metaRow("Size", sizeText, c)
    metaCol[#metaCol + 1] = metaRow("Copied", copiedText, c)
  end
  local rightCol = col { w = rightW, h = mainH, gap = gap, align = "stretch", previewBox, metaCol }

  local mainNode = row { h = mainH, gap = gap, align = "start", listNode, rightCol }

  local footer
  local pinnedSel = selected and (C.pins or {})[selected.id] == true
  if C.error ~= "" then
    footer = row {
      h = footerH, align = "center", gap = 8,
      text {
        C.error, size = caption, font = Theme.fontUi(), color = c.critical,
        lines = 1, elide = true, grow = 1, shrink = 1,
      },
      hint("copy", { "Enter" }, function() M.activateSelected() end, c),
      hint("remove", { "Ctrl", "Del" }, function() M.deleteSelected() end, c),
    }
  else
    footer = row {
      h = footerH, align = "center", gap = 8,
      row {
        gap = 6, align = "center", grow = 1, shrink = 1,
        text { typeGlyph("code"), font = Theme.fontIcons(), size = 12, color = c.fgSub },
        text { "Clipboard", size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1 },
      },
      hint("copy", { "Enter" }, function() M.activateSelected() end, c),
      hint(pinnedSel and "unpin" or "pin", { "Ctrl", "P" }, function() M.togglePin() end, c),
      hint("remove", { "Ctrl", "Del" }, function() M.deleteSelected() end, c),
    }
  end

  return col {
    w = width, h = height, gap = gap, align = "stretch",
    tabsRow,
    mainNode,
    footer,
  }
end

---------------------------------------------------------------- overlay and keys

local function handleKey(key)
  if key == "Escape" then
    Ui.closeMenus()
  elseif key == "Down" then
    M.move(1)
  elseif key == "Up" then
    M.move(-1)
  elseif key == "ctrl+p" then
    M.togglePin()
  elseif key == "ctrl+Delete" or key == "Delete" then
    M.deleteSelected()
  elseif key == "ctrl+Tab" then
    M.cycleFilter(1)
  elseif key == "ctrl+shift+Tab" then
    M.cycleFilter(-1)
  end
end

watch(function() return Ui.clipboard == true end, function(open)
  if open then
    M.open()
  else
    loadGen = loadGen + 1
    C.loading = false
  end
end)

overlay {
  name = "clipboard",
  each = "monitor",
  visible = function(monitor)
    return Ui.clipboard and Ui.clipboardMonitor == monitor.name
  end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-clipboard",
  on_key = function(key) handleKey(key) end,
  view = function(monitor)
    local c = Theme.colors()
    local mw = tonumber(monitor and monitor.width) or 1280
    local mh = tonumber(monitor and monitor.height) or 800
    local cardW = math.min(940, math.max(320, mw - 48))
    local cardH = math.min(640, math.max(280, mh - 64))
    if cardH > mh - 24 then cardH = math.max(240, mh - 24) end
    local pad = 16
    local innerW = math.max(280, cardW - pad * 2)
    local topH = 36
    local bodyH = math.max(160, cardH - pad * 2 - topH - Theme.gap)

    local top = row {
      h = topH, gap = 8, align = "center",
      button {
        key = "clipboard-back",
        w = 34, h = topH, pad_x = 0, align = "center", justify = "center",
        bg = c.surface, hover_bg = Theme.hot(), border = Theme.hairline(), border_width = 1,
        radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
        on_click = function() Ui.closeMenus() end,
        text { "‹", size = 22, font = Theme.fontUi(), color = c.fg, lines = 1 },
      },
      input {
        key = "clipboard-input",
        text = C.query,
        placeholder = "Search clipboard…",
        placeholder_color = c.fgSub,
        focus = true,
        h = topH,
        grow = 1,
        shrink = 1,
        pad_x = 11,
        bg = c.surface,
        border = c.accent,
        border_width = 1,
        radius = Theme.radius,
        color = c.fg,
        font = Theme.fontUi(),
        size = Theme.typeBody(),
        selection_color = Theme.alpha(c.accent, 0.35),
        on_change = function(t) M.setQuery(t) end,
        on_submit = function() M.activateSelected() end,
      },
    }

    local cardBg = Theme.glass() and Theme.glassSurface() or c.bg
    local card = col {
      key = "clipboard-card",
      w = cardW, h = cardH, pad = pad, gap = Theme.gap,
      bg = cardBg, blur = Theme.glass(),
      border = Theme.popBorder(), border_width = 1, radius = Theme.radius,
      shadow = { y = 8, blur = 24, color = "#00000080" },
      animate = Motion.panel,
      ease = Motion.enterEase,
      enter = { opacity = 0, y = Motion.panelY },
      exit = { opacity = 0, y = Motion.panelY },
      on_click = function() end,
      top,
      renderBody { width = innerW, height = bodyH },
    }
    return stack {
      w_frac = 1, h_frac = 1, align = "center", bg = "transparent",
      on_click = function() Ui.closeMenus() end,
      card,
    }
  end,
}

M.renderBody = renderBody
M.state = function() return C end
M.handleKey = handleKey

function M.toggle()
  Ui.toggleClipboard()
end

function M.close()
  Ui.closeMenus()
end

return M
