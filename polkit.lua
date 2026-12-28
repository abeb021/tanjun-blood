-- Polkit agent: one authentication card centered on the focused monitor.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

polkit.keep()

-- The input owns the text while typing; only the latest value is kept here
-- transiently so the ok button can submit it. Nothing survives a request.
local pw = ""

local function read(mod, key)
  local v = mod[key]
  if type(v) == "function" then return v() end
  return v
end

local function number(v, fallback)
  if type(v) == "function" then v = v() end
  return type(v) == "number" and v or fallback
end

local function colors() return Theme.colors() or {} end
local function radius() return number(Theme.radius, 1) end
local function pad() return number(Theme.pad, 14) end
local function gap() return number(Theme.gap, 8) end
local function uiFont() return read(Theme, "fontUi") or "JetBrains Mono" end
local function sealFont() return read(Theme, "fontSeal") or uiFont() end
local function typeSize(key, fallback) return number(Theme[key], fallback) end

local function str(v)
  return type(v) == "string" and v or ""
end

local function fontFor(text)
  if type(Theme.fontFor) == "function" then
    local ok, f = pcall(Theme.fontFor, tostring(text or ""))
    if ok and type(f) == "string" and f ~= "" then return f end
  end
  return uiFont()
end

local function cardBorder(c)
  if type(Theme.chrome) == "function" and Theme.chrome() then return c.accent or "#ffffff" end
  if type(Theme.hairline) == "function" then return Theme.hairline() end
  return Theme.alpha(c.fg or "#d4d4d4", 0.16)
end

local function hot() return type(Theme.hot) == "function" and Theme.hot() or colors().surfaceHover end
local function hotSoft() return type(Theme.hotSoft) == "function" and Theme.hotSoft() or colors().surfaceHover end

local function submit(text)
  local value = text
  if value == nil then value = pw end
  value = tostring(value or "")
  pw = ""
  polkit.respond(value)
end

local function cancel()
  pw = ""
  polkit.cancel()
end

local function requestIcon(name)
  if name == "" then return nil end
  local path = name
  if type(apps) == "table" and type(apps.icon) == "function" then
    local ok, resolved = pcall(apps.icon, name)
    if ok and type(resolved) == "string" and resolved ~= "" then path = resolved end
  end
  if path:sub(1, 1) == "/" or path:sub(1, 7) == "file://" or path:sub(1, 4) == "mem:" then return path end
  return nil
end

watch(function()
  local r = polkit.request
  return r and r.id or nil
end, function()
  pw = ""
end)

overlay {
  name = "polkit",
  each = "monitor",
  visible = function(monitor)
    return polkit.request ~= nil and Ui.isFocused(monitor.name)
  end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-polkit",
  on_key = function(key)
    if key == "Escape" then cancel() end
  end,
  view = function(monitor)
    local r = polkit.request
    local c = colors()
    if not r then
      return stack { w_frac = 1, h_frac = 1, bg = "transparent" }
    end
    local message = str(r.message)
    if message == "" then message = "Authentication required" end
    local prompt = str(r.prompt)
    local info = str(r.info)
    local errorText = str(r.error)
    local user = str(r.user)
    local echo = r.echo == true
    local canSubmit = prompt ~= ""
    local rPx = radius()

    local card = col {
      key = "polkit-card", w = 420, pad = pad(), gap = gap(), align = "stretch",
      bg = c.bg, border = cardBorder(c), border_width = 1, radius = rPx, clip = true,
      cursor = "default", on_click = function() end,
      animate = Motion.panel, ease = Motion.enterEase or "out",
      enter = { opacity = 0, y = Motion.panelY or 18 },
      exit = { opacity = 0, y = Motion.panelY or 18 },
    }

    local top = row { gap = 10, align = "center" }
    top[#top + 1] = text {
      read(Theme, "tan") or "単", font = sealFont(),
      size = typeSize("typeSeal", 18), color = c.accent,
    }
    local icon = requestIcon(str(r.icon))
    if icon then
      top[#top + 1] = image { src = icon, w = 24, h = 24, radius = rPx, fit = "contain" }
    end
    card[#card + 1] = row(top)

    card[#card + 1] = text {
      message, lines = 4, size = typeSize("typeBody", 13), weight = 500,
      color = c.fg, font = fontFor(message),
    }
    if user ~= "" then
      card[#card + 1] = text {
        user, lines = 1, size = typeSize("typeCaption", 11), color = c.fgSub, font = fontFor(user),
      }
    end
    if prompt ~= "" then
      card[#card + 1] = text {
        prompt, lines = 2, size = typeSize("typeCaption", 11), color = c.fgSub, font = fontFor(prompt),
      }
    end
    if info ~= "" then
      card[#card + 1] = text {
        info, lines = 2, size = typeSize("typeCaption", 11), color = c.fgSub, font = fontFor(info),
      }
    end
    if errorText ~= "" then
      card[#card + 1] = text {
        errorText, lines = 3, size = typeSize("typeCaption", 11),
        color = c.critical or c.danger or "#ef4444", font = fontFor(errorText),
      }
    end

    if prompt ~= "" then
      card[#card + 1] = input {
        key = "polkit-" .. tostring(r.id or ""),
        placeholder = "Password",
        placeholder_color = c.fgSub,
        password = not echo,
        focus = true,
        h = 32, pad_x = 10,
        bg = c.bg, color = c.fg,
        border = Theme.hairline(), border_width = 1, radius = rPx,
        font = uiFont(), size = typeSize("typeBody", 13),
        selection_color = Theme.alpha(c.accent, 0.4),
        animate = Motion.fast,
        on_change = function(text) pw = tostring(text or "") end,
        on_submit = function(text) submit(text) end,
      }
    else
      card[#card + 1] = text {
        "Checking…", lines = 1, size = typeSize("typeCaption", 11), color = c.fgSub, font = uiFont(),
      }
    end

    local actions = { gap = 8, align = "center" }
    actions[#actions + 1] = button {
      key = "polkit-ok", w = 72, h = 28, pad_x = 0, radius = rPx, animate = Motion.fast,
      bg = hotSoft(), hover_bg = canSubmit and hot() or nil,
      color = c.accent, hover_color = c.accent,
      opacity = canSubmit and 1 or 0.4,
      cursor = canSubmit and "pointer" or "default",
      text = "ok", font = uiFont(), size = typeSize("typeCaption", 11),
      on_click = function() if canSubmit then submit(pw) end end,
    }
    actions[#actions + 1] = button {
      key = "polkit-cancel", w = 72, h = 28, pad_x = 0, radius = rPx, animate = Motion.fast,
      bg = hotSoft(), hover_bg = hot(),
      color = c.fg, hover_color = c.accent,
      text = "cancel", font = uiFont(), size = typeSize("typeCaption", 11),
      on_click = cancel,
    }
    card[#card + 1] = row(actions)

    return stack {
      w_frac = 1, h_frac = 1, align = "center", bg = "transparent",
      on_click = cancel,
      card,
    }
  end,
}
