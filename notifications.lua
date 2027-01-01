-- Notification server hooks, toast stack and expiry timers.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local S = state { toasts = {}, seen = {} }
local timers = {}
-- Tanjun's Notifs.qml kept at most 24 tracked notifications.
local KEEP = 24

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
local function uiFont() return read(Theme, "fontUi") or "JetBrains Mono" end
local function typeSize(key, fallback) return number(Theme[key], fallback) end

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
local function chrome() return type(Theme.chrome) == "function" and Theme.chrome() end

local function markSeen(id)
  if id == nil or S.seen[id] then return end
  local nextv = {}
  for k, v in pairs(S.seen) do nextv[k] = v end
  nextv[id] = true
  S.seen = nextv
end

local function unmarkSeen(id)
  if not S.seen[id] then return end
  local nextv = {}
  for k, v in pairs(S.seen) do
    if k ~= id then nextv[k] = v end
  end
  S.seen = nextv
end

local function stopTimer(id)
  local t = timers[id]
  if t then
    timers[id] = nil
    t:stop()
  end
end

local function hasToast(id)
  for _, n in ipairs(S.toasts) do
    if n.id == id then return true end
  end
  return false
end

local function removeToast(id)
  stopTimer(id)
  local old = S.toasts
  local out = {}
  local changed = false
  for _, n in ipairs(old) do
    if n.id ~= id then
      out[#out + 1] = n
    else
      changed = true
    end
  end
  if changed then S.toasts = out end
end

local function expireToast(id)
  if not hasToast(id) then return end
  removeToast(id)
  markSeen(id)
  notifications.expire(id)
end

local function armTimer(n)
  if not n or n.id == nil then return end
  local id = n.id
  stopTimer(id)
  if n.urgency == 2 or n.timeout == 0 then return end
  local ms = (type(n.timeout) == "number" and n.timeout > 0) and n.timeout or 6000
  if ms < 1 then ms = 1 end
  local handle
  handle = timer(ms, function()
    if timers[id] == handle then timers[id] = nil end
    expireToast(id)
  end)
  timers[id] = handle
end

local function clearToasts()
  local ids = {}
  for id in pairs(timers) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do stopTimer(id) end
  local old = S.toasts
  if #old > 0 then
    local nextv = {}
    for k, v in pairs(S.seen) do nextv[k] = v end
    for _, n in ipairs(old) do nextv[n.id] = true end
    S.seen = nextv
    S.toasts = {}
  end
end

local function markAllSeen()
  local nextv = {}
  for k, v in pairs(S.seen) do nextv[k] = v end
  for _, n in ipairs(notifications.list or {}) do nextv[n.id] = true end
  S.seen = nextv
end

local function pushToast(n)
  stopTimer(n.id)
  local list = { n }
  for _, old in ipairs(S.toasts) do
    if old.id ~= n.id then list[#list + 1] = old end
  end
  S.toasts = list
  armTimer(n)
end

local function trimTracked()
  local list = notifications.list or {}
  local extra = #list - KEEP
  if extra <= 0 then return end
  local drop = {}
  -- notifications.list is newest first, so the oldest ones are at the end.
  for i = #list, KEEP + 1, -1 do
    local n = list[i]
    if n and n.id ~= nil then drop[#drop + 1] = n.id end
  end
  for _, id in ipairs(drop) do notifications.dismiss(id) end
end

local function onUpdated(n)
  local list = {}
  local found = false
  for _, old in ipairs(S.toasts) do
    if old.id == n.id then
      list[#list + 1] = n
      found = true
    else
      list[#list + 1] = old
    end
  end
  if found then
    S.toasts = list
    armTimer(n)
  elseif not S.seen[n.id] and not Ui.dnd and Ui.popout ~= "notify" then
    pushToast(n)
  else
    markSeen(n.id)
  end
end

notifications.keep()
notifications.support { "inline-reply", "action-icons", "body-hyperlinks" }

notifications.on("added", function(n)
  if not n or n.id == nil then return end
  trimTracked()
  if Ui.dnd or Ui.popout == "notify" then
    markSeen(n.id)
    return
  end
  pushToast(n)
end)

notifications.on("updated", function(n)
  if not n or n.id == nil then return end
  onUpdated(n)
end)

notifications.on("closed", function(id)
  removeToast(id)
  unmarkSeen(id)
end)

trimTracked()

watch(function() return Ui.popout end, function(now)
  if now == "notify" then
    clearToasts()
    markAllSeen()
  end
end)

watch(function() return Ui.dnd end, function(on)
  if on then clearToasts() end
end)

local function toastCard(n, c)
  local summary = (n.summary and n.summary ~= "") and n.summary or (n.app or "")
  local app = n.app or ""
  local body = n.body or ""
  local hasDefault = false
  local actions = {}
  for _, a in ipairs(n.actions or {}) do
    if a.id == "default" then
      hasDefault = true
    elseif a.id then
      actions[#actions + 1] = a
    end
  end

  local function finish(id)
    markSeen(id)
    removeToast(id)
  end
  local function invoke(actionId)
    notifications.invoke(n.id, actionId)
    finish(n.id)
  end
  local function dismiss()
    notifications.dismiss(n.id)
    finish(n.id)
  end
  local function reply(text)
    if type(text) ~= "string" or text == "" then return end
    notifications.reply(n.id, text)
    finish(n.id)
  end

  local content = { pad = 10, gap = 4, align = "stretch" }
  if app ~= "" and app ~= summary then
    content[#content + 1] = text {
      app, lines = 1, size = typeSize("typeCaption", 11), weight = 600,
      color = chrome() and c.accent or c.fgSub, font = fontFor(app),
    }
  end
  content[#content + 1] = text {
    summary, lines = 2, size = typeSize("typeBody", 13), weight = 600,
    color = c.fg, font = fontFor(summary),
  }
  if body ~= "" then
    content[#content + 1] = text {
      body, markup = true, lines = 3, size = typeSize("typeCaption", 11),
      color = c.fgSub, font = fontFor(body),
    }
  end

  local actionButtons = { gap = 6, wrap = true, align = "center" }
  for _, a in ipairs(actions) do
    local label = (a.label and a.label ~= "") and a.label or tostring(a.id or "")
    if label ~= "" then
      actionButtons[#actionButtons + 1] = button {
        key = tostring(a.id), h = 24, pad_x = 8, radius = radius(), animate = Motion.fast,
        bg = hotSoft(), hover_bg = hot(), color = c.fg, hover_color = c.accent,
        text = label, font = uiFont(), size = typeSize("typeCaption", 11),
        on_click = function() invoke(a.id) end,
      }
    end
  end
  if #actionButtons > 0 then content[#content + 1] = row(actionButtons) end

  if n.can_reply then
    content[#content + 1] = input {
      key = "reply-" .. tostring(n.id),
      placeholder = (n.placeholder and n.placeholder ~= "") and n.placeholder or "Reply…",
      placeholder_color = c.fgSub,
      h = 28, pad_x = 8, radius = radius(),
      bg = c.bg, color = c.fg,
      border = Theme.hairline(), border_width = 1,
      font = uiFont(), size = typeSize("typeCaption", 11),
      selection_color = Theme.alpha(c.accent, 0.4),
      on_submit = function(text) reply(text) end,
    }
  end

  local card = {
    key = "toast-" .. tostring(n.id),
    gap = 0, clip = true, cursor = "pointer",
    bg = c.surface, hover_border = c.accent,
    border = cardBorder(c), border_width = 1, radius = radius(),
    animate = Motion.fast,
    on_click = function()
      if hasDefault then invoke("default") else dismiss() end
    end,
  }
  card[#card + 1] = col(content)
  if not (n.urgency == 2 or n.timeout == 0) then
    local ms = (type(n.timeout) == "number" and n.timeout > 0) and n.timeout or 6000
    if ms < 1 then ms = 1 end
    card[#card + 1] = stack {
      valign = "end", h = 3, pad_x = radius(), pad_bottom = 1,
      row {
        h = 2, bg = c.accent, countdown = ms,
        on_expire = function() expireToast(n.id) end,
      },
    }
  end
  return stack(card)
end

-- The layer surface itself is moved clear of a reserved bar, so the gap from
-- its edge is the same 8px whichever edge the bar is on.
toast_stack {
  name = "toasts",
  each = "monitor",
  anchor = { "top", "right" },
  margin = { top = 8, right = 8, bottom = 8, left = 8 },
  width = 320,
  gap = 6,
  layer = "overlay",
  keyboard = "on_demand",
  namespace = "tanjun-toast",
  -- Enter/leave opacity and x use Motion.fast; slide comes from Motion.toastX.
  ms = Motion.fast or 140,
  slide = Motion.toastX or 32,
  visible = function(monitor)
    return Ui.isFocused(monitor.name) and not Ui.dnd and Ui.popout ~= "notify"
  end,
  items = function(monitor) return S.toasts end,
  render = function(n, monitor)
    return toastCard(n, colors())
  end,
}

---------------------------------------------------------------- low battery

-- Warn once when the battery drops to 15% or lower while discharging; re-arm after
-- charging or climbing back above the threshold.
local LOW_BATTERY = 15
local lowBatteryArmed = true
local function batteryLow()
  if battery.available ~= true then return false end
  local pct = tonumber(battery.percent) or 0
  if battery.charging == true or pct > LOW_BATTERY then return false end
  return true
end
local function checkLowBattery()
  local low = batteryLow()
  if low then
    if lowBatteryArmed then
      lowBatteryArmed = false
      local pct = math.floor((tonumber(battery.percent) or 0) + 0.5)
      pcall(exec, {
        "notify-send", "-a", "Tanjun", "-u", "normal", "-t", "10000",
        "-i", "battery-caution", "Battery low",
        string.format("%d%% remaining. Plug in your charger.", pct),
      })
    end
  else
    lowBatteryArmed = true
  end
end
watch(function()
  if battery.available ~= true then return "none" end
  local pct = tonumber(battery.percent) or 0
  return string.format("%s:%d:%s", tostring(battery.charging == true), math.floor(pct + 0.5), tostring(battery.plugged == true))
end, function()
  checkLowBattery()
end)
timer(250, checkLowBattery)
