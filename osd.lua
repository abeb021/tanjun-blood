-- Volume and brightness indicator, shown for a moment on the focused monitor.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local GLYPH = {
  brightness = "󰃠", volume = "", muted = "",
}

local OSD = state { on = false, kind = "", value = 0 }
local hideTimer

local function read(mod, key)
  local v = mod[key]
  if type(v) == "function" then return v() end
  return v
end

local function number(v, fallback)
  if type(v) == "function" then v = v() end
  return type(v) == "number" and v or fallback
end

local function clamp01(v)
  v = tonumber(v) or 0
  if v ~= v or v < 0 then return 0 end
  if v > 1 then return 1 end
  return v
end

local function show(kind, value)
  OSD.on, OSD.kind, OSD.value = true, kind, clamp01(value)
  if hideTimer then hideTimer:stop() end
  hideTimer = timer(Motion.osdHold or 1400, function()
    hideTimer = nil
    OSD.on = false
  end)
end

-- The first value (or the one when the service answers) is not a change.
watch(function()
  if not audio.available then return nil end
  local v = clamp01(audio.volume)
  if audio.muted then v = 0 end
  return { v = v, muted = audio.muted == true }
end, function(now, before)
  if type(now) ~= "table" or type(before) ~= "table" then return end
  if now.v == before.v and now.muted == before.muted then return end
  show("volume", now.v)
end)

watch(function()
  if not brightness.available then return nil end
  return clamp01((tonumber(brightness.percent) or 0) / 100)
end, function(now, before)
  if now == nil or before == nil then return end
  if now == before then return end
  show("brightness", now)
end)

overlay {
  name = "osd",
  each = "monitor",
  anchor = { "bottom" },
  margin = { bottom = 48 },
  width = 220,
  height = 52,
  layer = "overlay",
  click_through = true,
  reserve = -1,
  namespace = "tanjun-osd",
  visible = function(monitor) return OSD.on == true and Ui.isFocused(monitor.name) end,
  view = function(monitor)
    local c = Theme.colors() or {}
    local r = number(Theme.radius, 1)
    local glyph = OSD.kind == "brightness" and GLYPH.brightness
      or (OSD.value <= 0 and GLYPH.muted or GLYPH.volume)
    return stack {
      w = 220, h = 52, align = "stretch",
      bg = c.surface,
      border = (type(Theme.chrome) == "function" and Theme.chrome()) and (c.accent or "#ffffff") or Theme.hairline(),
      border_width = 1, radius = r,
      animate = Motion.fast, ease = Motion.enterEase or "out",
      enter = { opacity = 0, y = Motion.osdY or 12 },
      exit = { opacity = 0, y = Motion.osdY or 12 },
      col {
        w_frac = 1, h_frac = 1, align = "center", justify = "center", gap = 6,
        text { glyph, font = read(Theme, "fontIcons") or "Symbols Nerd Font", size = number(Theme.typeBody, 13), color = c.fg },
        meter {
          value = OSD.value, w = 180, h = 6, radius = r,
          color = c.accent, track = c.bg, animate = Motion.fast,
        },
      },
    }
  end,
}
