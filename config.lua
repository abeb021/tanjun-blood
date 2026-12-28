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
paths.wallsDir = paths.stateDir .. "/walls"
paths.legacyWallsDir = paths.configHome .. "/hypr/assets/wallpapers"
paths.pamDir = paths.configDir .. "/pam"
paths.dataDir = paths.dataHome .. "/tanjun-blood"
paths.cacheDir = paths.cacheHome .. "/tanjun-blood"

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

local function equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function sparse(v, default)
  if type(v) ~= "table" then return equal(v, default) and nil or v end
  local out, any = {}, false
  for k, x in pairs(v) do
    local d
    if type(default) == "table" then d = default[k] end
    local x2
    if type(x) == "table" and type(d) == "table" and not (x[1] ~= nil or d[1] ~= nil) then
      x2 = sparse(x, d)
    elseif not equal(x, d) and not (x == "" and type(d) == "string") then
      x2 = clone(x)
    end
    if x2 ~= nil then out[k] = x2; any = true end
  end
  return any and out or nil
end

local raw = {}
if type(__read) == "function" then
  local text = __read(paths.configFile)
  if text and #text > 0 then
    local ok, decoded = pcall(json.decode, text)
    if ok and type(decoded) == "table" then raw = decoded end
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
  return out
end

local values = merge(DEFAULTS, normalize(raw))
local C = state(values)
local M = { C = C, defaults = DEFAULTS, paths = paths }

function M.save()
  local out = sparse(values, DEFAULTS)
  file.write(paths.configFile, json.encode(out or {}) .. "\n")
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
  return sparse(values, DEFAULTS) or {}
end

function M.appearance() return C.appearance end
function M.services() return C.services end
function M.screens() return C.screens end
function M.idle() return C.idle end
function M.clock() return C.clock end
function M.theme() return C.theme end

function M.localZone()
  local tz = env.TZ
  if tz and tz ~= "" then return tz end
  return "Local"
end

function M.prettyZone(id)
  local s = tostring(id or "")
  if s == "" then return "Local" end
  local tail = s:match("([^/]+)$") or s
  return (tail:gsub("_", " "))
end

function M.clockZones()
  local z = C.clock and C.clock.zones
  if type(z) ~= "table" or #z == 0 then
    return { { id = M.localZone(), label = M.prettyZone(M.localZone()) } }
  end
  return z
end

return M
