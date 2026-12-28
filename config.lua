-- Tanjun pins. The file is ~/.config/tanjun/config.json, sparse like the
-- Quickshell shell wrote it, so a migration keeps every pin and wallpaper.
local home = env.HOME or ""
local function dir(var, fallback)
  local v = env[var]
  return (v and v ~= "") and v or (home .. fallback)
end

local shell_dir = (type(paths) == "table" and paths.config) or ""
local paths = {
  home = home,
  configHome = dir("XDG_CONFIG_HOME", "/.config"),
  stateHome = dir("XDG_STATE_HOME", "/.local/state"),
  cacheHome = dir("XDG_CACHE_HOME", "/.cache"),
  dataHome = dir("XDG_DATA_HOME", "/.local/share"),
  shellDir = shell_dir,
  config = shell_dir,
}
paths.configDir = paths.configHome .. "/tanjun"
paths.configFile = paths.configDir .. "/config.json"
paths.stateDir = paths.stateHome .. "/tanjun"
paths.stateFile = paths.stateDir .. "/state.json"
paths.legacyStateFile = paths.configDir .. "/state.json"
paths.wallsDir = paths.stateDir .. "/walls"
paths.legacyWallsDir = paths.configHome .. "/hypr/assets/wallpapers"
paths.pamDir = paths.configDir .. "/pam"
paths.dataDir = paths.dataHome .. "/tanjun-desktop"
paths.cacheDir = paths.cacheHome .. "/tanjun-desktop"

local DEFAULTS = {
  clock = { zones = {}, twelveHour = false },
  services = { weatherCity = "", backlight = "", keyboard = "", budsMac = "", budsName = "" },
  appearance = {
    fontUi = "JetBrains Mono", fontJp = "Noto Sans CJK JP", fontIcons = "Symbols Nerd Font", fontPx = 13,
    style = "chrome", motion = "quiet", motionSpeed = 100, barEdge = "top", hoverMenus = true, glass = true,
  },
  theme = { sampleWall = true },
  screens = { gamma = 150, nightAt = "21:00", dayAt = "5:30", nightTemp = 5500, nightOn = true },
  idle = { dimMin = 2, lockMin = 5, dpmsMin = 10, sleepMin = 15, hibernateMin = 30 },
  notifications = { dnd = false },
}

local function clone(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = clone(x) end
  return out
end

local function merge(base, over)
  local out = clone(base)
  if type(over) ~= "table" then return out end
  for k, v in pairs(over) do
    if type(v) == "table" and type(out[k]) == "table" and not (v[1] ~= nil or out[k][1] ~= nil) then
      out[k] = merge(out[k], v)
    else
      out[k] = clone(v)
    end
  end
  return out
end

local function trim(s)
  if type(s) ~= "string" then return "" end
  return (s:match("^%s*(.-)%s*$")) or ""
end

local function finite(v)
  local n = tonumber(v)
  if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local function readZoneFile()
  if type(__read) ~= "function" then return "" end
  local text = __read("/etc/timezone")
  if type(text) ~= "string" or text == "" then return "" end
  local line = (text:match("^%s*([^\r\n]+)") or "")
  line = trim(line)
  if line == "" or line:sub(1, 1) == "/" then return "" end
  return line
end

-- Keep the raw file as parsed so unknown top-level and nested keys survive a
-- write, the way Quickshell's mergedSparse did. A malformed file is left
-- untouched until the user fixes it.
local raw = {}
local parseError = false
if type(__read) == "function" then
  local text = __read(paths.configFile)
  if text ~= nil then
    if type(text) == "string" and #text > 0 then
      local ok, decoded = pcall(json.decode, text)
      if ok and type(decoded) == "table" then
        raw = decoded
      elseif ok and decoded == nil then
        if text:match("^%s*null%s*$") then
          raw = {}
        else
          parseError = true
        end
      elseif ok then
        -- Valid JSON scalar: the shell's object adapter saw no keys.
        raw = {}
      else
        parseError = true
      end
    else
      parseError = true
    end
  end
end

-- Older flat pins: zones, weatherCity, backlight, keyboard at the top.
local function normalize(v)
  local out = {}
  if type(v) ~= "table" then return out end
  for k, x in pairs(v) do out[k] = clone(x) end
  if out.zones ~= nil then
    out.clock = out.clock or {}
    if out.clock.zones == nil then out.clock.zones = out.zones end
    out.zones = nil
  end
  if out.weatherCity ~= nil then
    out.services = out.services or {}
    if out.services.weatherCity == nil then out.services.weatherCity = out.weatherCity end
    out.weatherCity = nil
  end
  if out.backlight ~= nil then
    out.services = out.services or {}
    if out.services.backlight == nil then out.services.backlight = out.backlight end
    out.backlight = nil
  end
  if out.keyboard ~= nil then
    out.services = out.services or {}
    if out.services.keyboard == nil then out.services.keyboard = out.keyboard end
    out.keyboard = nil
  end
  out.themeHook = nil
  return out
end

local values = merge(DEFAULTS, normalize(raw))

local function prettyZone(id)
  local s = tostring(id or "")
  if s == "" then return "Local" end
  local tail = s:match("([^/]+)$") or s
  return (tail:gsub("_", " "))
end

local KNOWN = {
  clock = { "zones", "twelveHour" },
  services = { "weatherCity", "backlight", "keyboard", "budsMac", "budsName" },
  appearance = { "fontUi", "fontJp", "fontIcons", "fontPx", "style", "motion", "motionSpeed", "barEdge", "hoverMenus", "glass" },
  screens = { "gamma", "nightAt", "dayAt", "nightTemp", "nightOn" },
  idle = { "dimMin", "lockMin", "dpmsMin", "sleepMin", "hibernateMin" },
  theme = { "sampleWall" },
  notifications = { "dnd" },
}
local SECTIONS = { "clock", "services", "appearance", "screens", "idle", "theme", "notifications" }
local FLAT_KEYS = { "zones", "weatherCity", "backlight", "keyboard", "themeHook" }

local function plainZones(z)
  local out = {}
  if type(z) ~= "table" then return out end
  for _, it in ipairs(z) do
    if type(it) == "table" then
      local id = tostring(it.id or "")
      local label = it.label
      if label == nil or label == "" then label = prettyZone(id) end
      out[#out + 1] = { id = id, label = tostring(label) }
    end
  end
  return out
end

-- The known pins that differ from the defaults, like Quickshell sparseObject.
local function knownSparse()
  local out = {}

  local clock = type(values.clock) == "table" and values.clock or {}
  local c = {}
  local zones = plainZones(clock.zones)
  if #zones > 0 then c.zones = zones end
  if clock.twelveHour == true then c.twelveHour = true end
  if next(c) ~= nil then out.clock = c end

  local services = type(values.services) == "table" and values.services or {}
  local s = {}
  for _, key in ipairs(KNOWN.services) do
    local val = services[key]
    if type(val) == "string" and val ~= "" then s[key] = val end
  end
  if next(s) ~= nil then out.services = s end

  local defAp = DEFAULTS.appearance
  local ap = type(values.appearance) == "table" and values.appearance or {}
  local a = {}
  for _, key in ipairs({ "fontUi", "fontJp", "fontIcons" }) do
    local val = ap[key]
    if type(val) == "string" and val ~= "" and val ~= defAp[key] then a[key] = val end
  end
  local fontPx = finite(ap.fontPx)
  if fontPx then
    fontPx = math.floor(fontPx + 0.5)
    if fontPx > 0 and fontPx ~= defAp.fontPx then a.fontPx = fontPx end
  end
  for _, key in ipairs({ "style", "motion", "barEdge" }) do
    local val = ap[key]
    if type(val) == "string" and val ~= "" and val ~= defAp[key] then a[key] = val end
  end
  local speed = finite(ap.motionSpeed)
  if speed then
    speed = math.floor(speed + 0.5)
    if speed > 0 and speed ~= defAp.motionSpeed then a.motionSpeed = speed end
  end
  if ap.hoverMenus == false then a.hoverMenus = false end
  if ap.glass == false then a.glass = false end
  if next(a) ~= nil then out.appearance = a end

  local theme = type(values.theme) == "table" and values.theme or {}
  if theme.sampleWall == false then out.theme = { sampleWall = false } end

  local notifications = type(values.notifications) == "table" and values.notifications or {}
  if notifications.dnd == true then out.notifications = { dnd = true } end

  local defSc = DEFAULTS.screens
  local sc = type(values.screens) == "table" and values.screens or {}
  local o = {}
  local gamma = finite(sc.gamma)
  if gamma then
    gamma = math.floor(gamma + 0.5)
    if gamma > 0 and gamma ~= defSc.gamma then o.gamma = gamma end
  end
  for _, key in ipairs({ "nightAt", "dayAt" }) do
    local val = sc[key]
    if type(val) == "string" and val ~= "" and val ~= defSc[key] then o[key] = val end
  end
  local nightTemp = finite(sc.nightTemp)
  if nightTemp then
    nightTemp = math.floor(nightTemp + 0.5)
    if nightTemp > 0 and nightTemp ~= defSc.nightTemp then o.nightTemp = nightTemp end
  end
  if sc.nightOn == false then o.nightOn = false end
  if next(o) ~= nil then out.screens = o end

  local defIdle = DEFAULTS.idle
  local idle = type(values.idle) == "table" and values.idle or {}
  local i = {}
  for _, key in ipairs(KNOWN.idle) do
    local rawv = idle[key]
    if rawv ~= nil and rawv ~= "" then
      local n = finite(rawv)
      if n then
        n = math.floor(n + 0.5)
        if n >= 0 and (n == 0 or n ~= defIdle[key]) then i[key] = n end
      end
    end
  end
  if next(i) ~= nil then out.idle = i end

  return out
end

-- Overlay the known pins onto the saved file, preserving unknown sections and
-- unknown keys inside known sections.
local function mergedSparse(out)
  local base = clone(raw)
  for _, section in ipairs(SECTIONS) do
    local sec = base[section]
    if type(sec) ~= "table" then sec = {} end
    for _, key in ipairs(KNOWN[section]) do sec[key] = nil end
    local vals = type(out[section]) == "table" and out[section] or {}
    for k, v in pairs(vals) do sec[k] = clone(v) end
    if next(sec) ~= nil then base[section] = sec else base[section] = nil end
  end
  for _, key in ipairs(FLAT_KEYS) do base[key] = nil end
  return base
end

local C = state(values)
local M = {
  C = C,
  defaults = DEFAULTS,
  paths = paths,
  loaded = true,
  parseError = parseError,
  _parseError = parseError,
}

function M.save()
  if parseError then return false end
  local out = mergedSparse(knownSparse())
  raw = out
  file.write(paths.configFile, json.encode(out) .. "\n")
  return true
end

-- A state table keeps its values behind a metatable, so pairs() on C would
-- see nothing; the plain mirror is what gets diffed and written.
function M.update(section, patch)
  local cur = values[section]
  local nextv = {}
  if type(cur) == "table" then for k, v in pairs(cur) do nextv[k] = v end end
  for k, v in pairs(patch or {}) do
    if v == nil then nextv[k] = nil else nextv[k] = clone(v) end
  end
  values[section] = nextv
  C[section] = nextv
  M.save()
end

function M.set(section, key, value)
  M.update(section, { [key] = value })
end

function M.plain()
  return mergedSparse(knownSparse())
end

function M.appearance() return C.appearance end
function M.services() return C.services end
function M.screens() return C.screens end
function M.idle() return C.idle end
function M.clock() return C.clock end
function M.theme() return C.theme end

local initialZone = readZoneFile()
local zoneState = state { detected = initialZone }
if initialZone == "" and type(exec) == "function" then
  pcall(exec, { "readlink", "/etc/localtime" }, function(out)
    if zoneState.detected ~= "" then return end
    if type(out) ~= "string" or out == "" then return end
    local link = trim(out)
    local at = link:find("zoneinfo/", 1, true)
    local z = at and link:sub(at + #"zoneinfo/") or link
    z = trim(z)
    if z ~= "" and z:sub(1, 1) ~= "/" then zoneState.detected = z end
  end)
end

function M.localZone()
  local tz = trim(env.TZ or "")
  if tz ~= "" then return tz end
  if zoneState.detected ~= "" then return zoneState.detected end
  return "Local"
end

function M.prettyZone(id)
  return prettyZone(id)
end

function M.clockZones()
  local z = C.clock and C.clock.zones
  if type(z) ~= "table" or #z == 0 then
    local id = M.localZone()
    return { { id = id, label = M.prettyZone(id) } }
  end
  return z
end

return M
