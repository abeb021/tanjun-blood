-- Clock: local time from bloodshell's time module, extra zones through date with TZ.
local Config = require("config")

local S = state { tzIndex = 1, zoneTimes = {} }

local function hour12()
  local ck = Config.C.clock
  return ck ~= nil and ck.twelveHour == true
end

local function localId()
  return Config.localZone()
end

local function pad2(n)
  return (n < 10 and "0" or "") .. tostring(n)
end

local function formatClock(hhmm)
  local h, m = tostring(hhmm or ""):match("(%d%d?):(%d%d)")
  if not h then return tostring(hhmm or "") end
  h = tonumber(h) or 0
  if not hour12() then return pad2(h) .. ":" .. m end
  local suffix = h >= 12 and "PM" or "AM"
  h = h % 12
  if h == 0 then h = 12 end
  return pad2(h) .. ":" .. m .. " " .. suffix
end

local Clock = {}

function Clock.zones()
  return Config.clockZones()
end

local function effectiveIndex(n)
  local i = tonumber(S.tzIndex) or 1
  if i < 1 then i = 1 end
  if i > n then i = 1 end
  return math.floor(i)
end

function Clock.zone()
  local zones = Clock.zones()
  local n = #zones
  if n == 0 then
    local id = localId()
    return { id = id, label = Config.prettyZone(id) }
  end
  return zones[effectiveIndex(n)]
end

function Clock.tzId()
  local z = Clock.zone()
  local id = z and z.id
  if id == nil or id == "" then id = localId() end
  return tostring(id)
end

function Clock.tzLabel(id)
  if id ~= nil and id ~= "" then
    for _, z in ipairs(Clock.zones()) do
      local zid = tostring(z.id or "")
      if zid == tostring(id) then
        local label = z.label
        if label == nil or label == "" then label = Config.prettyZone(zid) end
        return tostring(label)
      end
    end
    return Config.prettyZone(id)
  end
  local z = Clock.zone()
  local label = z and z.label
  if label == nil or label == "" then label = Config.prettyZone(Clock.tzId()) end
  return tostring(label)
end

function Clock.formatTime(id)
  local want = id
  if want == nil or want == "" then want = Clock.tzId() end
  want = tostring(want)
  local here = localId()
  local raw
  if want ~= "" and want ~= "Local" and want ~= here then
    local times = S.zoneTimes or {}
    raw = times[want]
  end
  if not raw or raw == "" then
    raw = time.format("%H:%M")
  end
  return formatClock(raw)
end

function Clock.formatClock(hhmm)
  return formatClock(hhmm)
end

function Clock.time()
  return Clock.formatTime(Clock.tzId())
end

function Clock.hhmm()
  local h, m = Clock.time():match("(%d%d?):(%d%d)")
  return { h = tonumber(h) or 0, m = tonumber(m) or 0 }
end

function Clock.now()
  return time.date()
end

function Clock.date()
  return time.format("%A, %-d %B %Y")
end

function Clock.dateShort()
  return time.format("%d.%m")
end

function Clock.cycle(delta)
  local zones = Clock.zones()
  local n = #zones
  if n == 0 then return end
  local step = tonumber(delta) or 0
  if step > 0 then step = 1 elseif step < 0 then step = -1 else step = 1 end
  local cur = effectiveIndex(n)
  S.tzIndex = ((cur - 1 + step) % n) + 1
end

-- One date call for every extra zone, with TZ in its environment.
local function refreshZones()
  local zones = Clock.zones()
  local here = localId()
  local ids, seen = {}, {}
  for _, z in ipairs(zones or {}) do
    local id = tostring(z.id or "")
    if id ~= "" and id ~= "Local" and id ~= here and not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
  end
  if #ids == 0 then
    if next(S.zoneTimes or {}) ~= nil then S.zoneTimes = {} end
    return
  end
  local cmd = {
    "sh", "-c",
    'for z in "$@"; do printf "%s\\t%s\\n" "$z" "$(TZ="$z" date +%H:%M 2>/dev/null)"; done',
    "_",
  }
  for _, id in ipairs(ids) do cmd[#cmd + 1] = id end
  pcall(exec, cmd, function(out, code)
    if not out or out == "" then
      if next(S.zoneTimes or {}) ~= nil then S.zoneTimes = {} end
      return
    end
    local nextTimes = {}
    for line in out:gmatch("[^\r\n]+") do
      local id, val = line:match("^([^\t]+)\t(%d%d:%d%d)%s*$")
      if id and val then nextTimes[id] = val end
    end
    S.zoneTimes = nextTimes
  end)
end

Clock.refreshZones = refreshZones

refreshZones()
timer { every = 20000, run = refreshZones }
watch(function() return Config.clockZones() end, function() refreshZones() end)

return Clock
