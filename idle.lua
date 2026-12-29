-- Idle steps: dim, lock, screen off, suspend and hibernate, from Config.idle.
local Config = require("config")

local Idle = {}

local KEYS = { "dim", "lock", "dpms", "sleep", "hibernate" }
local FIELDS = {
  dim = "dimMin",
  lock = "lockMin",
  dpms = "dpmsMin",
  sleep = "sleepMin",
  hibernate = "hibernateMin",
}
local FALLBACK = { dim = 2, lock = 5, dpms = 10, sleep = 15, hibernate = 30 }
local BOUNDS = {
  dim = { 0, 15 },
  lock = { 0, 30 },
  dpms = { 0, 60 },
  sleep = { 0, 120 },
  hibernate = { 0, 180 },
}

local function minsOf(raw, fallback)
  if raw == nil or raw == "" then return fallback end
  local n = tonumber(raw)
  if not n or n ~= n or n == math.huge or n == -math.huge then return fallback end
  n = math.floor(n + 0.5)
  if n < 0 then n = 0 end
  return n
end

local function clampMin(raw, lo, hi)
  local n = tonumber(raw)
  if not n or n ~= n then return lo end
  n = math.floor(n + 0.5)
  if n < lo then n = lo elseif n > hi then n = hi end
  return n
end

local function currentMins()
  local cfg = Config.C.idle or {}
  local out = {}
  for _, key in ipairs(KEYS) do
    out[key] = minsOf(cfg[FIELDS[key]], FALLBACK[key])
  end
  return out
end

local lastOn = nil

local function hasAny(m)
  for _, key in ipairs(KEYS) do
    if (m[key] or 0) > 0 then return true end
  end
  return false
end

local function remember(m)
  if not hasAny(m) then return end
  local copy = {}
  for _, key in ipairs(KEYS) do copy[key] = m[key] or 0 end
  lastOn = copy
end

remember(currentMins())

function Idle.json()
  local m = currentMins()
  return json.encode {
    enabled = hasAny(m),
    dim = m.dim,
    lock = m.lock,
    dpms = m.dpms,
    sleep = m.sleep,
    hibernate = m.hibernate,
    dimSec = m.dim * 60,
    lockSec = m.lock * 60,
    dpmsSec = m.dpms * 60,
    sleepSec = m.sleep * 60,
    hibernateSec = m.hibernate * 60,
  }
end

local function requestLock()
  local ok, lock = pcall(require, "lock")
  if ok and type(lock) == "table" and type(lock.request) == "function" then
    pcall(lock.request)
  end
end

local function setDpms(on)
  local ok, comp = pcall(require, "compositor")
  if ok and type(comp) == "table" and type(comp.setDpms) == "function" then
    pcall(comp.setDpms, on)
  end
end

local function dim()
  pcall(exec, { "brightnessctl", "-s", "set", "30%" })
  pcall(exec, { "brightnessctl", "-sd", "rgb:kbd_backlight", "set", "0" })
end

local function undim()
  pcall(exec, { "brightnessctl", "-r" })
  pcall(exec, { "brightnessctl", "-rd", "rgb:kbd_backlight" })
end

local sleepTimer = nil
local pendingSleep = ""

local function cancelSleep()
  if sleepTimer then
    pcall(sleepTimer.stop, sleepTimer)
    sleepTimer = nil
  end
  pendingSleep = ""
end

local function sleepNow(step)
  if pendingSleep == "hibernate" and step == "suspend" then return end
  if sleepTimer then
    pcall(sleepTimer.stop, sleepTimer)
    sleepTimer = nil
  end
  pendingSleep = step
  requestLock()
  sleepTimer = timer(400, function()
    sleepTimer = nil
    local what = pendingSleep
    pendingSleep = ""
    if what == "hibernate" then
      pcall(exec, "systemctl hibernate")
    elseif what == "suspend" then
      pcall(exec, "systemctl suspend")
    end
  end)
end

function Idle.onActive()
  cancelSleep()
end

local function away(step)
  if step == "dim" then
    dim()
  elseif step == "lock" then
    requestLock()
  elseif step == "dpms" then
    setDpms(false)
  elseif step == "suspend" or step == "hibernate" then
    sleepNow(step)
  end
end

local function back()
  Idle.onActive()
  undim()
  setDpms(true)
end

local watchers = {}
local currentSig = nil

local function stopWatchers()
  for _, w in pairs(watchers) do
    if w and type(w.stop) == "function" then pcall(w.stop) end
  end
  watchers = {}
end

local function registerWatchers()
  local m = currentMins()
  local parts = {}
  for i, key in ipairs(KEYS) do parts[i] = tostring(m[key]) end
  local sig = table.concat(parts, ",")
  if sig == currentSig then return end
  currentSig = sig
  stopWatchers()
  for _, key in ipairs(KEYS) do
    local mins = m[key]
    if mins > 0 then
      local step = key
      local after = math.max(30, mins * 60)
      local ok, w = pcall(idle, {
        after = after,
        run = function(on)
          if on then away(step) else back() end
        end,
      })
      if ok and w then watchers[step] = w end
    end
  end
end

function Idle.enabled()
  return hasAny(currentMins())
end

local function writeMins(m)
  local patch = {}
  for _, key in ipairs(KEYS) do
    local bounds = BOUNDS[key]
    patch[FIELDS[key]] = clampMin(m[key] or 0, bounds[1], bounds[2])
  end
  Config.update("idle", patch)
  registerWatchers()
end

function Idle.setEnabled(on)
  if on then
    local m = lastOn or {}
    if not hasAny(m) then
      local defaults = (Config.defaults and Config.defaults.idle) or {}
      local restored = {}
      for _, key in ipairs(KEYS) do
        restored[key] = minsOf(defaults[FIELDS[key]], FALLBACK[key])
      end
      m = restored
    end
    writeMins(m)
  else
    remember(currentMins())
    cancelSleep()
    local zeros = {}
    for _, key in ipairs(KEYS) do zeros[key] = 0 end
    writeMins(zeros)
  end
  return Idle.json()
end

function Idle.reload()
  registerWatchers()
end

function Idle.apply(raw)
  local obj = raw
  if type(obj) == "string" then
    local ok, decoded = pcall(json.decode, obj)
    if ok and type(decoded) == "table" then obj = decoded else obj = {} end
  elseif type(obj) ~= "table" then
    obj = {}
  end
  local patch = {}
  for _, key in ipairs(KEYS) do
    local val = obj[key]
    if val == nil then val = obj[FIELDS[key]] end
    if val ~= nil then
      local bounds = BOUNDS[key]
      patch[FIELDS[key]] = clampMin(val, bounds[1], bounds[2])
    end
  end
  if next(patch) ~= nil then Config.update("idle", patch) end
  registerWatchers()
  remember(currentMins())
  return Idle.json()
end

function Idle.bump(key, delta)
  local k = tostring(key or "")
  if not FIELDS[k] then return Idle.json() end
  local m = currentMins()
  local step = tonumber(delta) or 0
  return Idle.apply { [k] = (m[k] or 0) + step }
end

local setupDone = false
local sessionEar = nil
local mediaWatch = nil
local configWatch = nil

function Idle.setup()
  if setupDone then return end
  setupDone = true
  pcall(function()
    sessionEar = session.on("sleep", function(starts)
      if starts then requestLock() end
    end)
  end)
  pcall(function()
    mediaWatch = watch(function()
      local players = media.players or {}
      for _, p in ipairs(players) do
        if p and p.status == "Playing" then return true end
      end
      return false
    end, function(playing)
      pcall(idle_inhibit, playing == true)
    end)
  end)
  pcall(function()
    configWatch = watch(function() return Config.C.idle end, function()
      Idle.reload()
    end)
  end)
  registerWatchers()
end

Idle.setup()

return Idle
