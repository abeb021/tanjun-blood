-- Tanjun's screen lock: the bloodshell lock view, media pause and the PAM handshake.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Clock = require("clock")
local Wall = require("wall")
local Compositor = require("compositor")

local Lock = {}

local BATTERY_IDLE = {
  [0] = "󰂎", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹",
}

local function batteryGlyph(pct, charging)
  if charging then return "󰂄" end
  local i = math.floor((tonumber(pct) or 0) / 10 + 0.5)
  if i < 0 then i = 0 elseif i > 10 then i = 10 end
  return BATTERY_IDLE[i] or "󰁹"
end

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

local function selectedZone()
  local id = ""
  if type(Clock.tzId) == "function" then
    id = textOf(Clock.tzId())
  elseif type(Clock.tzId) == "string" then
    id = Clock.tzId
  end
  if id == "" and type(Config.localZone) == "function" then id = textOf(Config.localZone()) end
  return id
end

local function textFont(s, fallback)
  if type(Theme.fontFor) == "function" then
    local ok, f = pcall(Theme.fontFor, tostring(s or ""))
    if ok and type(f) == "string" and f ~= "" then return f end
  end
  return fallback
end

local function layoutLabel()
  local code = ""
  if type(Compositor) == "table" and type(Compositor.keymap) == "function" then
    local ok, v = pcall(Compositor.keymap)
    if ok and type(v) == "string" then code = v end
  end
  if code == "" then
    local ok, v = pcall(function() return keyboard.code end)
    if ok and type(v) == "string" then code = v end
  end
  local low = code:lower()
  if low == "" then return "EN" end
  if low == "us" or low:find("english", 1, true) then return "EN" end
  if low == "ru" or low:find("russian", 1, true) then return "RU" end
  return low:upper()
end

local function cycleLayout()
  if type(Compositor) == "table" and type(Compositor.cycleLayout) == "function" then
    pcall(Compositor.cycleLayout)
  end
end

local function batteryInfo()
  local ok, available, pct, charging = pcall(function()
    return battery.available == true, tonumber(battery.percent) or 0, battery.charging == true
  end)
  if not ok or not available then return nil end
  local percent = math.floor(pct + 0.5)
  if percent < 0 then percent = 0 elseif percent > 100 then percent = 100 end
  return { percent = percent, charging = charging == true }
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
  return time.format("%A, %-d %B %Y")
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
  local iconsFont = fontOf("fontIcons", "Symbols Nerd Font")
  local radiusPx = sizeOf("radius", 1)
  local fontPx = sizeOf("fontPx", 13)
  local captionSize = sizeOf("typeCaption", math.max(10, fontPx - 2))
  local bodySize = sizeOf("typeBody", fontPx)
  local displaySize = math.floor(fontPx * 6 + 0.5)
  local sealSize = sizeOf("typeSeal", fontPx + 5)
  local pad = sizeOf("pad", 14)

  local checking = lock.checking == true
  local prompt = textOf(lock.prompt)
  local lockError = textOf(lock.error)
  local lockInfo = textOf(lock.info)

  -- Original LockSurface uses the selected clock zone (Clock.tzId) for the
  -- headline and the zone label, and lists every other configured zone below.
  local selectedId = selectedZone()
  local selectedLabel = tzLabel(selectedId)
  local still = wallStillPath()

  local hoverBg = colorOf(c, "surfaceHover", "#2e2e36")
  if type(Theme.hotSoft) == "function" then
    local ok, v = pcall(Theme.hotSoft)
    if ok and type(v) == "string" and v ~= "" then hoverBg = v end
  end
  local borderDefault = Theme.alpha(fg, 0.18)
  if type(Theme.popBorder) == "function" then
    local ok, v = pcall(Theme.popBorder)
    if ok and type(v) == "string" and v ~= "" then borderDefault = v end
  elseif type(Theme.hairline) == "function" then
    local ok, v = pcall(Theme.hairline)
    if ok and type(v) == "string" and v ~= "" then borderDefault = v end
  end
  local borderColor = borderDefault
  if checking then
    borderColor = accent
  elseif lockError ~= "" then
    borderColor = critical
  end

  local field = input {
    key = "lock-password",
    w = 360, h = 36, grow = 0, pad_x = 10, radius = radiusPx,
    focus = true, password = true,
    placeholder = prompt ~= "" and prompt or "Password",
    placeholder_color = Theme.alpha(fgSub, 0.7),
    bg = surface, color = fg,
    border = borderColor, border_width = 1,
    font = uiFont, size = bodySize,
    animate = Motion.fast, ease = Motion.easeOut,
  }

  local hint, hintColor = " ", fgSub
  if checking then
    hint, hintColor = "Checking...", accent
  elseif lockError ~= "" then
    hint, hintColor = lockError, critical
  elseif lockInfo ~= "" then
    hint, hintColor = lockInfo, fgSub
  end
  -- The original showed "fingerprint" while its fingerprint PAM context ran.
  -- Bloodshell's lock has no fingerprint state: PAM still handles whatever the
  -- service file allows, but the view keeps the password field and no fake hint.

  local face = col { w = 360, align = "center", gap = 4 }
  local timeText = formatTime(selectedId)
  face[#face + 1] = text {
    timeText, w = 360, text_align = "center",
    font = uiFont, size = displaySize, weight = 300, tracking = -1, color = fg,
  }
  local dateText = dateLabel()
  face[#face + 1] = text {
    dateText, w = 360, text_align = "center",
    font = textFont(dateText, uiFont), size = captionSize, color = fgSub,
  }
  if selectedLabel ~= "" then
    face[#face + 1] = text {
      selectedLabel, w = 360, text_align = "center",
      font = textFont(selectedLabel, uiFont), size = captionSize, color = fgSub,
    }
  end
  for _, z in ipairs(zones()) do
    local zid = zoneId(z)
    if zid ~= "" and not sameZone(zid, selectedId) then
      local zname = zoneName(z, zid)
      local line = formatTime(zid) .. "  ·  " .. zname
      face[#face + 1] = text {
        line, w = 360, text_align = "center",
        font = textFont(line, uiFont), size = captionSize, color = fgSub,
      }
    end
  end
  face[#face + 1] = row { w = 1, h = pad }
  face[#face + 1] = field
  face[#face + 1] = text {
    hint, w = 360, max_w = 360, lines = 2, text_align = "center",
    font = textFont(hint, uiFont), size = captionSize, color = hintColor,
    min_h = captionSize + 2,
  }

  local root = { w_frac = 1, h_frac = 1, bg = bg }
  if type(monitor) == "table" then
    local mw, mh = tonumber(monitor.width), tonumber(monitor.height)
    if mw and mh and mw > 0 and mh > 0 then root.w, root.h = mw, mh end
  end
  if still ~= "" then
    root[#root + 1] = image { src = still, w_frac = 1, h_frac = 1, fit = "cover" }
  end
  root[#root + 1] = row {
    w_frac = 1, h_frac = 1,
    bg = still ~= "" and { Theme.alpha(bg, 0.42), Theme.alpha(bg, 0.86), angle = 180 } or bg,
  }
  root[#root + 1] = col {
    w_frac = 1, h_frac = 1, align = "center", justify = "center",
    pad_bottom = 48, pad_x = 24,
    face,
  }

  root[#root + 1] = col {
    w_frac = 1, h_frac = 1, align = "start", justify = "start", pad = pad,
    text { Theme.tan or "単", font = sealFont, size = sealSize, color = accent },
  }

  root[#root + 1] = col {
    w_frac = 1, h_frac = 1, align = "end", justify = "start",
    pad_top = pad - 4, pad_right = pad - 4,
    button {
      key = "lock-layout",
      w = 40, h = 28, pad_x = 0, radius = radiusPx,
      bg = "transparent", hover_bg = hoverBg,
      text = layoutLabel(),
      font = uiFont, size = captionSize, color = fg,
      animate = Motion.fast, ease = Motion.easeOut,
      on_click = cycleLayout,
    },
  }

  local bat = batteryInfo()
  if bat then
    local low = bat.percent <= 15
    root[#root + 1] = col {
      w_frac = 1, h_frac = 1, align = "start", justify = "end", pad = pad,
      row {
        align = "center", gap = 6,
        text {
          batteryGlyph(bat.percent, bat.charging),
          font = iconsFont, size = 13, color = low and critical or fg, text_align = "center",
        },
        text { tostring(bat.percent), font = uiFont, size = captionSize, color = fgSub, tnum = true },
      },
    }
  end

  local user = anyText(env.USER, env.LOGNAME)
  if user ~= "" then
    root[#root + 1] = col {
      w_frac = 1, h_frac = 1, align = "end", justify = "end", pad = pad,
      text { user, font = textFont(user, uiFont), size = captionSize, color = fgSub },
    }
  end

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
