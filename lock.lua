-- Tanjun's screen lock: the bloodshell lock view, media pause and the PAM handshake.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Clock = require("clock")
local Wall = require("wall")

local Lock = {}

local function textOf(v)
  return type(v) == "string" and v or ""
end

local function anyText(...)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if type(v) == "string" and v ~= "" then return v end
  end
  return ""
end

local function palette()
  local p = Theme.colors and Theme.colors() or {}
  return type(p) == "table" and p or {}
end

local function colorOf(c, key, fallback)
  local v = c and c[key]
  if type(v) == "string" and v ~= "" then return v end
  return fallback
end

local function fontOf(name, fallback)
  local v = Theme[name]
  if type(v) == "function" then v = v() end
  if type(v) == "string" and v ~= "" then return v end
  return fallback
end

local function sizeOf(name, fallback)
  local v = Theme[name]
  if type(v) == "function" then v = v() end
  return tonumber(v) or fallback
end

local function wallStillPath()
  local path
  if type(Wall.wallStill) == "function" then path = Wall.wallStill()
  elseif type(Wall.wallStill) == "string" then path = Wall.wallStill end
  if (type(path) ~= "string" or path == "") and type(Theme.wallStill) == "function" then
    path = Theme.wallStill()
  end
  return type(path) == "string" and path or ""
end

local function localZone()
  if type(Clock.tzId) == "function" then return textOf(Clock.tzId()) end
  if type(Clock.tzId) == "string" then return Clock.tzId end
  if type(Config.localZone) == "function" then return textOf(Config.localZone()) end
  return ""
end

local function formatTime(id)
  if type(Clock.formatTime) == "function" then
    local v = Clock.formatTime(id)
    if type(v) == "string" and v ~= "" then return v end
  end
  if type(Clock.time) == "function" then
    local v = Clock.time(id)
    if type(v) == "string" and v ~= "" then return v end
  elseif type(Clock.time) == "string" and Clock.time ~= "" then
    return Clock.time
  end
  return time.format("%H:%M")
end

local function dateLabel()
  if type(Clock.date) == "function" then
    local v = Clock.date()
    if type(v) == "string" and v ~= "" then return v end
  elseif type(Clock.date) == "string" and Clock.date ~= "" then
    return Clock.date
  end
  return time.format("%A, %-d %B")
end

local function tzLabel(id)
  if type(Clock.tzLabel) == "function" then
    local v = Clock.tzLabel(id)
    if type(v) == "string" and v ~= "" then return v end
  elseif type(Clock.tzLabel) == "string" and Clock.tzLabel ~= "" then
    return Clock.tzLabel
  end
  if type(Config.prettyZone) == "function" and id ~= "" then return Config.prettyZone(id) end
  return id
end

local function zones()
  local z = Clock.zones
  if type(z) == "function" then z = z() end
  if type(z) ~= "table" then
    z = type(Config.clockZones) == "function" and Config.clockZones() or {}
  end
  return type(z) == "table" and z or {}
end

local function zoneId(z)
  if type(z) == "string" then return z end
  if type(z) ~= "table" then return "" end
  local v = z.id or z.zone or z.tz or z.key
  if v == nil then return "" end
  return tostring(v)
end

local function zoneName(z, id)
  if type(z) == "table" then
    local v = z.label or z.name
    if type(v) == "string" and v ~= "" then return v end
  end
  if type(Config.prettyZone) == "function" and id ~= "" then return Config.prettyZone(id) end
  return id
end

local function sameZone(a, b)
  if a == b then return true end
  local function bare(v) return v == "" or v == "Local" or v == "local" end
  return bare(a) and bare(b)
end

local function lockView(monitor)
  local c = palette()
  local bg = colorOf(c, "bg", "#1b1b1f")
  local surface = colorOf(c, "surface", "#252525")
  local fg = colorOf(c, "fg", "#d4d4d4")
  local fgSub = colorOf(c, "fgSub", "#9ca3af")
  local accent = colorOf(c, "accent", "#e0e0e0")
  local critical = colorOf(c, "critical", colorOf(c, "danger", "#ef4444"))
  local uiFont = fontOf("fontUi", "JetBrains Mono")
  local sealFont = fontOf("fontSeal", uiFont)

  local checking = lock.checking == true
  local prompt = textOf(lock.prompt)
  local lockError = textOf(lock.error)
  local lockInfo = textOf(lock.info)

  local localId = localZone()
  local localLabel = tzLabel(localId)
  local still = wallStillPath()

  local zrow = { align = "center", gap = 16 }
  if localLabel ~= "" then
    zrow[#zrow + 1] = text { localLabel, font = uiFont, size = sizeOf("typeCaption", 11), color = Theme.alpha(fg, 0.72) }
  end
  for _, z in ipairs(zones()) do
    local zid = zoneId(z)
    if zid ~= "" and not sameZone(zid, localId) then
      local zname = zoneName(z, zid)
      zrow[#zrow + 1] = text { zname .. "  " .. formatTime(zid), font = uiFont, size = sizeOf("typeCaption", 11), color = Theme.alpha(fgSub, 0.86) }
    end
  end
  local zoneRow = #zrow > 0 and row(zrow) or nil

  local borderColor = Theme.alpha(fg, 0.18)
  if checking then
    borderColor = accent
  elseif lockError ~= "" then
    borderColor = critical
  end

  local field = input {
    w = 300, h = 36, grow = 0, pad_x = 12, radius = 6,
    focus = true, password = true,
    placeholder = prompt ~= "" and prompt or "Password",
    placeholder_color = Theme.alpha(fgSub, 0.7),
    bg = surface, color = critical,
    border = borderColor, border_width = 1,
    font = uiFont, size = sizeOf("typeBody", 13),
    animate = Motion.fast, ease = Motion.easeOut,
  }

  local hint, hintColor = " ", Theme.alpha(fgSub, 0.75)
  if checking then
    hint, hintColor = "Checking...", accent
  elseif lockError ~= "" then
    hint, hintColor = lockError, critical
  elseif lockInfo ~= "" then
    hint, hintColor = lockInfo, fgSub
  end

  local note = lockError ~= "" and "PAM login" or " "
  local form = col {
    align = "center", gap = 7,
    field,
    text { hint, font = uiFont, size = sizeOf("typeBody", 13), color = hintColor, text_align = "center", max_w = 420, lines = 2 },
    text { note, font = uiFont, size = sizeOf("typeCaption", 11), color = Theme.alpha(fgSub, 0.5), text_align = "center" },
  }

  local head = col {
    align = "center", gap = 2,
    text { Theme.tan or "単", font = sealFont, size = 36, color = accent },
    text { formatTime(localId), font = uiFont, size = 64, weight = 300, color = fg },
    text { dateLabel(), font = uiFont, size = sizeOf("typeTitle", 16), color = Theme.alpha(fgSub, 0.95) },
  }

  local inner = { align = "center", gap = 20 }
  inner[#inner + 1] = head
  if zoneRow then inner[#inner + 1] = zoneRow end
  inner[#inner + 1] = form

  local bits = { align = "center", gap = 14 }
  local user = anyText(env.USER, env.LOGNAME)
  if user ~= "" then
    bits[#bits + 1] = text { user, font = uiFont, size = sizeOf("typeCaption", 11), color = Theme.alpha(fgSub, 0.8) }
  end
  if battery.available then
    local pct = tonumber(battery.percent) or 0
    local state = textOf(battery.state)
    local suffix = ""
    if battery.charging then
      suffix = " charging"
    elseif state == "discharging" then
      suffix = " on battery"
    elseif battery.full then
      suffix = " full"
    end
    bits[#bits + 1] = text { string.format("%d%%", math.floor(pct + 0.5)) .. suffix, font = uiFont, size = sizeOf("typeCaption", 11), color = Theme.alpha(fgSub, 0.8) }
  end

  local root = { w_frac = 1, h_frac = 1, bg = bg }
  if still ~= "" then
    root[#root + 1] = image { src = still, w_frac = 1, h_frac = 1, fit = "cover" }
  end
  root[#root + 1] = row {
    w_frac = 1, h_frac = 1,
    bg = still ~= "" and { Theme.alpha(bg, 0.42), Theme.alpha(bg, 0.86), angle = 180 } or bg,
  }
  if #bits > 0 then
    root[#root + 1] = col {
      w_frac = 1, h_frac = 1, align = "center", justify = "end", pad_bottom = 28, pad_x = 24,
      row(bits),
    }
  end
  root[#root + 1] = col {
    w_frac = 1, h_frac = 1, align = "center", justify = "center", pad = 24,
    col(inner),
  }
  return stack(root)
end

-- PAM from the old Tanjun install if present; bloodshell 0.1.x uses the login
-- service unless the engine has the custom config directory support.
local pam_dir = Config.paths.pamDir
local has_pam = type(__read) == "function" and __read(pam_dir .. "/password.conf") ~= nil
lock_screen {
  experimental = true,
  pam_dir = has_pam and pam_dir or nil,
  pam_service = has_pam and "password.conf" or nil,
  view = function(monitor) return lockView(monitor) end,
}

local pending = false
local pendingGen = 0
local videoPaused = false

local function pauseVideo()
  if videoPaused then return end
  videoPaused = true
  if type(Wall.pause) == "function" then Wall.pause() end
end

local function resumeVideo()
  if not videoPaused then return end
  videoPaused = false
  if type(Wall.resume) == "function" then Wall.resume() end
end

local function clearPending()
  pending = false
  pendingGen = pendingGen + 1
  return pendingGen
end

local function syncLocked()
  Ui.locked = (lock.active == true) or (lock.locked == true)
end

-- Locking pauses the wallpaper video; unlocking resumes it.
watch(function() return lock.active end, function(now)
  if now then
    clearPending()
    Ui.locked = true
    pauseVideo()
  else
    clearPending()
    syncLocked()
    resumeVideo()
  end
end)

watch(function() return lock.locked end, function(now)
  if now then
    Ui.locked = true
    pauseVideo()
  else
    syncLocked()
    if lock.active ~= true then resumeVideo() end
  end
end)

-- A failed request leaves active false; clear the guard and unpause right away.
watch(function() return lock.error end, function(now)
  if textOf(now) ~= "" and lock.active ~= true and lock.locked ~= true then
    clearPending()
    Ui.locked = false
    resumeVideo()
  end
end)

if lock.active == true or lock.locked == true then
  Ui.locked = true
  pauseVideo()
else
  Ui.locked = false
end

function Lock.request()
  if lock.active == true or lock.locked == true or pending then return false end
  Ui.closeMenus()
  pending = true
  pendingGen = pendingGen + 1
  local mine = pendingGen
  timer(1000, function()
    if pendingGen == mine then
      pending = false
      if lock.active ~= true and lock.locked ~= true then
        Ui.locked = false
        resumeVideo()
      end
    end
  end)
  pauseVideo()
  session_lock()
  return true
end

function Lock.isActive()
  return lock.active == true
end

function Lock.isLocked()
  return lock.locked == true or lock.active == true
end

function Lock.locked()
  return lock.locked == true or lock.active == true
end

-- Bloodshell only unlocks through PAM; this stays a no-op on purpose.
function Lock.unlock()
  return false
end

function Lock.pauseVideo()
  pauseVideo()
end

function Lock.resumeVideo()
  resumeVideo()
end

-- loginctl lock-session, and the documented `bloodshell ipc call lock now`.
session.on("lock", function() Lock.request() end)
ipc.on("lock", "now", function() return Lock.request() end)

return Lock
