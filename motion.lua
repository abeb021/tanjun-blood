-- Duration and travel presets, scaled by motionSpeed like Tanjun did.
local Config = require("config")

local M = state {
  kind = "quiet", speedPct = 100, peek = 90, fast = 140, pop = 220, panel = 280, slow = 380, osdHold = 1400,
  easeOut = "out", easeIn = "in", easeOutBack = "out_back", enterEase = "out",
  panelFrom = 0.97, osdFrom = 0.94, pressFrom = 0.96, popY = 10, panelY = 18, osdY = 12, toastX = 32,
  spring = false, speed = 1, ready = true,
}

local STYLES = {
  { key = "instant", label = "INSTANT", blurb = "No motion." },
  { key = "quiet", label = "QUIET", blurb = "Pops drop from the bar. Panels rise." },
  { key = "snappy", label = "SNAPPY", blurb = "Short overshoot on every surface." },
  { key = "soft", label = "SOFT", blurb = "Longer travel, slower ease." },
}
M.styles = STYLES
M.speedMin, M.speedMax = 50, 200

local function norm(id)
  local s = tostring(id or ""):lower()
  if s == "off" or s == "none" or s == "instant" then return "instant" end
  if s == "snappy" or s == "fast" then return "snappy" end
  if s == "soft" or s == "slow" then return "soft" end
  if s == "quiet" or s == "default" then return "quiet" end
  return "quiet"
end

local function packOf(k)
  if k == "instant" then
    return { peek = 1, fast = 1, pop = 1, panel = 1, slow = 1, osdHold = 800, panelFrom = 1, osdFrom = 1, pressFrom = 1, popY = 0, panelY = 0, osdY = 0, toastX = 0, spring = false, easeOut = "linear", easeIn = "linear", easeOutBack = "linear", enterEase = "linear" }
  elseif k == "snappy" then
    return { peek = 50, fast = 90, pop = 160, panel = 180, slow = 220, osdHold = 1100, panelFrom = 0.97, osdFrom = 0.95, pressFrom = 0.94, popY = 6, panelY = 12, osdY = 8, toastX = 20, spring = true, easeOut = "out", easeIn = "in", easeOutBack = "out_back", enterEase = "out_back" }
  elseif k == "soft" then
    return { peek = 140, fast = 200, pop = 360, panel = 440, slow = 560, osdHold = 1800, panelFrom = 0.94, osdFrom = 0.90, pressFrom = 0.97, popY = 16, panelY = 24, osdY = 18, toastX = 40, spring = true, easeOut = "out", easeIn = "in", easeOutBack = "out_back", enterEase = "out_back" }
  end
  return { peek = 90, fast = 140, pop = 220, panel = 280, slow = 380, osdHold = 1400, panelFrom = 0.97, osdFrom = 0.94, pressFrom = 0.96, popY = 10, panelY = 18, osdY = 12, toastX = 32, spring = false, easeOut = "out", easeIn = "in", easeOutBack = "out_back", enterEase = "out" }
end

function M.refresh()
  local ap = Config.C.appearance or {}
  local k = norm(ap.motion)
  local rawNum = tonumber(ap.motionSpeed)
  if rawNum and (rawNum ~= rawNum or rawNum == math.huge or rawNum == -math.huge) then rawNum = nil end
  local raw = rawNum and math.floor(rawNum + 0.5) or 0
  local pct = raw <= 0 and 100 or math.max(50, math.min(200, raw))
  local pack = packOf(k)
  local function time(ms)
    local n = tonumber(ms)
    if not n or n ~= n or n == math.huge or n == -math.huge then n = 1 end
    local base = math.max(1, math.floor(n + 0.5))
    if pct == 100 then return base end
    return math.max(1, math.floor(base * 100 / pct + 0.5))
  end
  M.kind, M.speedPct, M.speed = k, pct, pct / 100
  M.peek, M.fast, M.pop, M.panel, M.slow = time(pack.peek), time(pack.fast), time(pack.pop), time(pack.panel), time(pack.slow)
  M.osdHold = pack.osdHold
  M.easeOut, M.easeIn, M.easeOutBack, M.enterEase = pack.easeOut, pack.easeIn, pack.easeOutBack, pack.enterEase
  M.panelFrom, M.osdFrom, M.pressFrom = pack.panelFrom, pack.osdFrom, pack.pressFrom
  M.popY, M.panelY, M.osdY, M.toastX, M.spring = pack.popY, pack.panelY, pack.osdY, pack.toastX, pack.spring
end

function M.setMotion(id)
  local k = norm(id)
  Config.set("appearance", "motion", k == "quiet" and "" or k)
end

function M.setSpeed(pct)
  local raw = tonumber(pct)
  if not raw or raw ~= raw or raw == math.huge or raw == -math.huge then return end
  local n = math.floor(raw + 0.5)
  Config.set("appearance", "motionSpeed", math.max(50, math.min(200, n)))
end

function M.snapshot()
  return { key = M.kind, peek = M.peek, fast = M.fast, pop = M.pop, panel = M.panel, slow = M.slow, osdHold = M.osdHold,
    panelFrom = M.panelFrom, osdFrom = M.osdFrom, pressFrom = M.pressFrom, popY = M.popY, panelY = M.panelY, osdY = M.osdY,
    toastX = M.toastX, spring = M.spring, speed = M.speedPct }
end

function M.styleKeys()
  local out = {}
  for i, s in ipairs(STYLES) do out[i] = s.key end
  return out
end

-- Called at load and whenever the appearance pins change.
M.refresh()
watch(function() return Config.C.appearance end, function() M.refresh() end)

return M
