-- The popups that hang off the bar: calendar, audio, network, notifications,
-- battery, load and tray menus.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Config = require("config")
local Clock = require("clock")

local floor = math.floor
local function clamp(v, lo, hi)
  v = tonumber(v) or 0
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end
local function round(v)
  return floor((tonumber(v) or 0) + 0.5)
end
local function fmt_gib(bytes)
  local g = (tonumber(bytes) or 0) / 1073741824
  if g >= 10 then return string.format("%.0fG", g) end
  return string.format("%.1fG", g)
end

local BATTERY_IDLE = {
  [0] = "󰂎", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹",
}
local function battery_glyph(pct, charging)
  if charging then return "󰂄" end
  return BATTERY_IDLE[round(clamp(pct, 0, 100) / 10)] or "󰁹"
end

-- VPN state, read from NetworkManager when it is around. Polling is light and
-- only runs while something reads it (the bar does, for its accent colour).
local vpn = service {
  name = "tanjun-vpn",
  defaults = { name = "" },
  every = "15s",
  run = function(self)
    exec({ "bash", "-c", "nmcli -t -f TYPE,NAME connection show --active 2>/dev/null | awk -F: '$1 ~ /vpn|wireguard|tun|sstp|amnezia/ {print $2; exit}'" }, function(out)
      local s = tostring(out or "")
      s = s:gsub("^%s+", ""):gsub("%s+$", "")
      if s ~= self.name then self.name = s end
    end)
  end,
}

local M = { vpn = vpn }

local traySel = state { id = "", monitor = "", name = "" }
local cal = state { year = 1970, month = 1 }
local pw = state { path = "", name = "", value = "" }
local popSel = state { audio = 0, network = 0, bluetooth = 0 }
local btErr = state { msg = "" }
local btErrSub = nil

local function bt_watch(on)
  if on and not btErrSub then
    btErrSub = bluetooth.on("error", function(msg)
      btErr.msg = tostring(msg or "")
    end)
  elseif not on and btErrSub then
    pcall(btErrSub.stop, btErrSub)
    btErrSub = nil
  end
end

local function bt_stop_scan()
  if bluetooth.available and bluetooth.enabled and bluetooth.discovering then
    bluetooth.scan(false)
  end
end

local WEEKDAYS = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }
local MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}
local MDAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function is_leap(y)
  return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
end
local function days_in_month(y, m)
  if m == 2 and is_leap(y) then return 29 end
  return MDAYS[m] or 30
end
local function first_weekday(y, m)
  local ok, wd = pcall(function()
    local e = time.epoch(y, m, 1, 0, 0)
    local d = time.date(e)
    return type(d) == "table" and d.weekday or nil
  end)
  if ok and type(wd) == "number" and wd >= 1 and wd <= 7 then return wd end
  local t = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }
  local yy = m < 3 and (y - 1) or y
  local w = (yy + floor(yy / 4) - floor(yy / 100) + floor(yy / 400) + t[m] + 1) % 7
  return w == 0 and 7 or w
end

local function now_parts()
  local ok, v = pcall(Clock.now)
  if ok then
    if type(v) == "table" and v.year and v.month then return v end
    if type(v) == "number" then
      local d = time.date(v)
      if type(d) == "table" then return d end
    end
  end
  local d = time.date()
  return type(d) == "table" and d or { year = 1970, month = 1, day = 1 }
end

local function sync_calendar()
  local p = now_parts()
  cal.year = tonumber(p.year) or 1970
  cal.month = clamp(tonumber(p.month) or 1, 1, 12)
end
sync_calendar()

local function clear_pw()
  pw.path, pw.name, pw.value = "", "", ""
end
local function clear_tray()
  if traySel.id ~= "" then
    tray.close_menu(traySel.id)
    traySel.id, traySel.monitor, traySel.name = "", "", ""
  end
end
local function close_popup()
  clear_tray()
  clear_pw()
  Ui.closePopout()
  Ui.hoverPop = false
  Ui.hoverCard = ""
  Ui.hoverButton = ""
end
M.closePopup = close_popup

function M.openTray(item, monitorName)
  if type(item) ~= "table" or item.id == nil then return end
  local id = item.id
  if Ui.popout == "tray" and Ui.popoutMonitor == monitorName and traySel.id == id then
    close_popup()
    return
  end
  if traySel.id ~= "" then
    tray.close_menu(traySel.id)
    traySel.id, traySel.monitor, traySel.name = "", "", ""
  end
  if Ui.popout == "tray" and Ui.popoutMonitor == monitorName then
    Ui.togglePopout("tray", monitorName)
  end
  Ui.togglePopout("tray", monitorName)
  Ui.popoutAnchor = id
  traySel.id, traySel.monitor = id, monitorName
  local title = item.title
  if title == nil or tostring(title) == "" then title = item.tooltip end
  if title == nil or tostring(title) == "" then title = item.name end
  traySel.name = tostring(title or "")
  tray.open_menu(id)
end

watch(function() return Ui.popout end, function(p, prev)
  if p ~= "tray" then clear_tray() end
  if p ~= "network" then clear_pw() end
  if p == "clock" then sync_calendar() end
  if p == "audio" then popSel.audio = 0 end
  if p == "network" then popSel.network = 0 end
  if p == "network" and network.available and network.enabled and not network.busy then
    network.scan()
  end
  if p == "bluetooth" then
    popSel.bluetooth = 0
    btErr.msg = ""
    bt_watch(true)
    timer(40, function()
      if Ui.popout == "bluetooth" and bluetooth.available and bluetooth.enabled and not bluetooth.discovering then
        bluetooth.scan(true)
      end
    end)
  else
    bt_watch(false)
    if prev == "bluetooth" then bt_stop_scan() end
  end
  if p ~= "" and p ~= "tray" and Ui.popoutAnchor == "" then
    Ui.popoutAnchor = p
  end
end)

---------------------------------------------------------------- helpers

local PopAnim = state { opening = false }
local openTimer

local function stop_timer(t)
  if t then t:stop() end
  return nil
end

local function open_duration()
  return math.max(1, math.floor((tonumber(Motion.slow) or 380) * 1.6 + 0.5))
end

watch(function() return Ui.popout end, function(p)
  openTimer = stop_timer(openTimer)
  if p ~= nil and p ~= "" then
    PopAnim.opening = true
    openTimer = timer(open_duration() + 40, function()
      openTimer = nil
      PopAnim.opening = false
    end)
  else
    PopAnim.opening = false
  end
end)

local function attach_corners(edge)
  if edge == "bottom" then return "top" end
  if edge == "left" then return "right" end
  if edge == "right" then return "left" end
  return "bottom"
end

local SPRING_EASE = { 0.4, 1.0, 0.1, 1.06 }
local IN_QUAD = { 0.55, 0.085, 0.68, 0.53 }

local function card(name, children, opts)
  opts = opts or {}
  local c = Theme.colors()
  local edge = Theme.barEdge()
  local glass = Theme.glass()
  local chrome = Theme.attachBorderWidth() > 0
  local box = col {
    key = "pop-card-" .. tostring(name),
    w_frac = 1,
    pad = 12,
    gap = opts.gap or 10,
    bg = glass and Theme.glassSurface() or c.bg,
    radius = Theme.radius,
    corners = attach_corners(edge),
    blur = glass,
  }
  for i = 1, #children do
    if children[i] ~= nil then box[#box + 1] = children[i] end
  end
  local content = stack {
    key = "pop-root-" .. tostring(name),
    align = "stretch",
    valign = "stretch",
    on_hover = function(inside)
      if inside then
        Ui.hoverCard = name
      elseif Ui.hoverCard == name then
        Ui.hoverCard = ""
      end
    end,
    box,
  }
  if chrome then
    local border = Theme.attachBorder()
    local vertical = edge == "left" or edge == "right"
    if vertical then
      content[#content + 1] = row { key = "pop-line-top", h = 1, w_frac = 1, valign = "start", bg = border }
      content[#content + 1] = row { key = "pop-line-bottom", h = 1, w_frac = 1, valign = "end", bg = border }
      if edge == "left" then
        content[#content + 1] = col { key = "pop-line-free", w = 1, h_frac = 1, align_self = "end", bg = border }
      else
        content[#content + 1] = col { key = "pop-line-free", w = 1, h_frac = 1, align_self = "start", bg = border }
      end
    else
      content[#content + 1] = col { key = "pop-line-left", w = 1, h_frac = 1, align_self = "start", bg = border }
      content[#content + 1] = col { key = "pop-line-right", w = 1, h_frac = 1, align_self = "end", bg = border }
      if edge == "bottom" then
        content[#content + 1] = row { key = "pop-line-free", h = 1, w_frac = 1, valign = "start", bg = border }
      else
        content[#content + 1] = row { key = "pop-line-free", h = 1, w_frac = 1, valign = "end", bg = border }
      end
    end
  end
  -- BarPop's SpringProgress reveals the card by growing a clip from the bar's
  -- edge while the contents stay still. `wipe` does the same in the engine.
  return stack {
    key = "pop-wipe-" .. tostring(name),
    clip = true,
    wipe = 1,
    wipe_from = edge,
    animate = PopAnim.opening and open_duration() or Motion.fast,
    ease = PopAnim.opening and SPRING_EASE or IN_QUAD,
    enter = { wipe = 0 },
    exit = { wipe = 0 },
    align = "stretch",
    valign = "stretch",
    content,
  }
end

local function head(title, status, extras, c)
  c = c or Theme.colors()
  local row_node = row { gap = 8, align = "center", min_h = 22 }
  row_node[#row_node + 1] = text {
    tostring(title or ""),
    size = Theme.typeCaption(),
    font = Theme.fontUi(),
    weight = 500,
    tracking = Theme.captionTracking(),
    color = Theme.caption(),
  }
  row_node[#row_node + 1] = spacer()
  if status ~= nil and tostring(status) ~= "" then
    row_node[#row_node + 1] = text {
      tostring(status),
      size = math.max(9, Theme.typeCaption() - 1),
      tracking = 1,
      color = c.fgSub,
      font = Theme.fontUi(),
    }
  end
  for _, e in ipairs(extras or {}) do
    if e then row_node[#row_node + 1] = e end
  end
  return row_node
end

local function chip(o)
  local c = Theme.colors()
  local active = o.active == true
  local label = o.label or o.icon or ""
  return button {
    key = o.key,
    h = 22,
    min_w = 26,
    pad_x = o.pad_x or 7,
    radius = Theme.radius,
    bg = active and Theme.hot() or c.surface,
    hover_bg = Theme.hotSoft(),
    border = active and c.accent or Theme.hairline(),
    hover_border = c.accent,
    border_width = 1,
    animate = Motion.fast,
    on_click = o.on_click,
    text {
      tostring(label),
      font = o.icon and Theme.fontIcons() or Theme.fontUi(),
      size = o.icon and 12 or math.max(9, Theme.typeCaption() - 1),
      weight = o.icon and 400 or 500,
      tracking = o.icon and 0 or 1,
      color = o.danger and c.critical or (active and c.accent or c.fg),
      text_align = "center",
    },
  }
end

local function pop_row(o)
  local c = Theme.colors()
  local clickable = o.clickable == true and o.on_click ~= nil
  local node = row {
    key = o.key,
    h = o.h or ((o.sub ~= nil and tostring(o.sub) ~= "") and 34 or 26),
    pad_left = 5 + (tonumber(o.indent) or 0) * 12,
    pad_right = 5,
    gap = 8,
    radius = Theme.radius,
    align = "center",
    bg = o.active and Theme.hot() or nil,
    hover_bg = clickable and Theme.hotSoft() or nil,
    cursor = clickable and "pointer" or nil,
    animate = Motion.fast,
    on_click = clickable and o.on_click or nil,
  }
  if o.icon ~= nil and tostring(o.icon) ~= "" then
    node[#node + 1] = text {
      tostring(o.icon),
      font = Theme.fontIcons(),
      size = 13,
      w = 20,
      text_align = "center",
      color = o.dimmed and c.fgSub or (o.danger and c.critical or (o.active and c.accent or c.fgSub)),
    }
  end
  local copy = col { grow = 1, shrink = 1, gap = 0, align = "start" }
  copy[#copy + 1] = text {
    tostring(o.label or ""),
    size = 12,
    color = o.dimmed and c.fgSub or (o.danger and c.critical or (o.active and c.accent or c.fg)),
    shrink = 1,
  }
  if o.sub ~= nil and tostring(o.sub) ~= "" then
    copy[#copy + 1] = text {
      tostring(o.sub),
      size = math.max(9, Theme.typeCaption() - 1),
      tracking = 1,
      color = c.fgSub,
      shrink = 1,
    }
  end
  node[#node + 1] = copy
  if o.trailing then node[#node + 1] = o.trailing end
  if o.control then node[#node + 1] = o.control end
  return node
end

local function volume_slider(o)
  local c = Theme.colors()
  local fill = o.color or c.accent
  local value = clamp(o.value, 0, 1)
  local step = tonumber(o.step) or 0.05
  local snap = tonumber(o.snap)
  local thumb = tonumber(o.knob) or 12
  local track_h = 4
  local function rounded(v)
    v = clamp(v, 0, 1)
    if snap and snap > 0 then
      v = clamp(floor(v / snap + 0.5) * snap, 0, 1)
    end
    return v
  end
  local function change(v)
    if o.on_change then o.on_change(rounded(v)) end
  end
  local function done(v)
    if o.on_done then o.on_done(rounded(v)) end
  end
  return stack {
    key = o.key,
    h = tonumber(o.h) or 16,
    cursor = "pointer",
    on_drag = function(x, _, stage)
      if stage == "end" then done(x) else change(x) end
    end,
    on_wheel = function(dy)
      local v = rounded(value - (tonumber(dy) or 0) * step)
      change(v)
      done(v)
    end,
    row {
      w_frac = 1, h = track_h, valign = "center",
      bg = o.track or Theme.hairline(), radius = Theme.radius,
    },
    row {
      w_frac = value, h = track_h, valign = "center",
      bg = fill, radius = Theme.radius, animate = Motion.fast, ease = "out",
      justify = "end", align = "center",
      row {
        x = thumb / 2,
        w = thumb, h = thumb,
        bg = o.knob_color or c.fg,
        border = c.bg,
        border_width = 1,
        radius = Theme.radius,
      },
    },
  }
end

local function divider_line()
  return row { h = 1, bg = Theme.hairline() }
end

local function empty_state(label, icon, c)
  c = c or Theme.colors()
  local box = col { align = "center", justify = "center", pad_y = 28, gap = 6 }
  if icon then
    box[#box + 1] = text { icon, font = Theme.fontIcons(), size = 22, color = c.fgSub, text_align = "center" }
  end
  box[#box + 1] = text {
    tostring(label or ""),
    size = math.max(9, Theme.typeCaption() - 1),
    tracking = 1,
    color = c.fgSub,
    text_align = "center",
  }
  return box
end

---------------------------------------------------------------- calendar

local function cal_prev()
  local m = (tonumber(cal.month) or 1) - 1
  local y = tonumber(cal.year) or 1970
  if m < 1 then m = 12; y = y - 1 end
  cal.month, cal.year = m, y
end
local function cal_next()
  local m = (tonumber(cal.month) or 1) + 1
  local y = tonumber(cal.year) or 1970
  if m > 12 then m = 1; y = y + 1 end
  cal.month, cal.year = m, y
end

local function calendar_view(monitor, c)
  local now = now_parts()
  local year = tonumber(cal.year) or tonumber(now.year) or 1970
  local month = clamp(tonumber(cal.month) or tonumber(now.month) or 1, 1, 12)
  local month_name = (time.names and time.names.months and time.names.months[month]) or MONTHS[month]
  local zones = Clock.zones() or {}
  if #zones == 0 then
    zones = { { id = Clock.tzId(), label = Clock.tzLabel() } }
  end
  local children = {}
  children[#children + 1] = head("CALENDAR", Clock.date(), nil, c)

  local zrow = row { gap = 16, align = "end" }
  for i, z in ipairs(zones) do
    local zid = z.id ~= nil and tostring(z.id) or ""
    local zlabel = z.label
    if zlabel == nil or tostring(zlabel) == "" then
      zlabel = (Config.prettyZone and Config.prettyZone(zid)) or zid
    end
    local selected = Clock.tzId() == zid
    local zone_col = col { key = "zone-" .. (zid ~= "" and zid or tostring(i)), gap = 0, min_w = 110 }
    zone_col[#zone_col + 1] = text {
      Clock.formatTime(zid),
      size = 22,
      weight = 500,
      color = selected and c.accent or c.fg,
      tnum = true,
    }
    zone_col[#zone_col + 1] = text {
      tostring(zlabel),
      size = math.max(9, Theme.typeCaption() - 1),
      tracking = 1,
      color = c.fgSub,
    }
    zrow[#zrow + 1] = zone_col
  end
  children[#children + 1] = zrow
  children[#children + 1] = divider_line()

  local nav = row { gap = 4, align = "center" }
  nav[#nav + 1] = button {
    key = "calendar-prev",
    w = 26, h = 26, pad_x = 0, radius = Theme.radius,
    hover_bg = Theme.hotSoft(), animate = Motion.fast,
    on_click = cal_prev,
    text { "‹", size = 16, color = c.fg, text_align = "center" },
  }
  nav[#nav + 1] = text {
    month_name .. " " .. tostring(year),
    grow = 1,
    text_align = "center",
    size = 12,
    weight = 500,
    color = c.fg,
  }
  nav[#nav + 1] = button {
    key = "calendar-next",
    w = 26, h = 26, pad_x = 0, radius = Theme.radius,
    hover_bg = Theme.hotSoft(), animate = Motion.fast,
    on_click = cal_next,
    text { "›", size = 16, color = c.fg, text_align = "center" },
  }
  children[#children + 1] = nav

  local wgrid = grid { cols = 7, gap = 0 }
  for _, d in ipairs(WEEKDAYS) do
    wgrid[#wgrid + 1] = text {
      d,
      size = math.max(9, Theme.typeCaption() - 1),
      tracking = 1,
      color = c.fgSub,
      text_align = "center",
    }
  end
  children[#children + 1] = wgrid

  local first = first_weekday(year, month)
  local offset = first - 1
  local count = days_in_month(year, month)
  local total = math.ceil((offset + count) / 7) * 7
  local dgrid = grid { cols = 7, gap = 0 }
  for i = 1, total do
    local day = i - offset
    if day >= 1 and day <= count then
      local today = tonumber(now.year) == year and tonumber(now.month) == month and tonumber(now.day) == day
      local cell = row { key = "cal-" .. tostring(day), h = 28, align = "center", justify = "center" }
      if today then
        local mark = row { w = 24, h = 24, radius = Theme.radius, bg = c.accent, align = "center", justify = "center" }
        mark[#mark + 1] = text { tostring(day), size = 11, weight = 600, color = c.bg, text_align = "center", tnum = true }
        cell[#cell + 1] = mark
      else
        cell[#cell + 1] = text { tostring(day), size = 11, color = c.fg, text_align = "center", tnum = true }
      end
      dgrid[#dgrid + 1] = cell
    else
      dgrid[#dgrid + 1] = row { key = "cal-empty-" .. tostring(i), h = 28 }
    end
  end
  children[#children + 1] = dgrid
  return card("clock", children)
end

local function calendar_width()
  local n = 1
  local ok, z = pcall(function() return Clock.zones() end)
  if ok and type(z) == "table" and #z > 0 then n = #z end
  return math.max(300, 24 + n * 120)
end

---------------------------------------------------------------- audio

local function device_name(n)
  local function nz(v) return v ~= nil and tostring(v) ~= "" end
  if nz(n.nick) then return tostring(n.nick) end
  if nz(n.description) then return tostring(n.description) end
  if nz(n.name) then return tostring(n.name) end
  return "device"
end

local function device_icon(n)
  local low = (tostring(n.nick or "") .. " " .. tostring(n.description or "") .. " " .. tostring(n.name or "") .. " " .. tostring(n.icon or "")):lower()
  if low:find("headset", 1, true) or low:find("headphone", 1, true) then return "󰋋" end
  if low:find("hdmi", 1, true) or low:find("displayport", 1, true) then return "󰍹" end
  if low:find("bluetooth", 1, true) then return "󰂯" end
  if low:find("microphone", 1, true) then return "󰍬" end
  if low:find("speaker", 1, true) or low:find("audio", 1, true) then return "󰓃" end
  if n.kind == "source" then return "󰍬" end
  return "󰓃"
end

local function stream_name(n)
  for _, k in ipairs({ "nick", "description", "title", "name", "app" }) do
    local v = n[k]
    if v ~= nil and tostring(v) ~= "" then return tostring(v) end
  end
  return "app"
end

local function audio_nodes(kind)
  local out = {}
  for _, n in ipairs(audio.nodes or {}) do
    if n.kind == kind and n.available ~= false and n.removed ~= true then out[#out + 1] = n end
  end
  return out
end

local function audio_picks()
  local out = {}
  for _, n in ipairs(audio_nodes("sink")) do out[#out + 1] = { kind = "sink", node = n } end
  for _, n in ipairs(audio_nodes("source")) do out[#out + 1] = { kind = "source", node = n } end
  return out
end

local function audio_step(delta)
  local picks = audio_picks()
  if #picks == 0 then return end
  popSel.audio = ((tonumber(popSel.audio) or 0) + delta) % #picks
  if popSel.audio < 0 then popSel.audio = popSel.audio + #picks end
end

local function audio_pick()
  local picks = audio_picks()
  local it = picks[(tonumber(popSel.audio) or 0) + 1]
  if not it then return end
  if it.kind == "sink" then audio.set_default(it.node.id) else audio.set_default(it.node.id) end
end

local function audio_pop(monitor, c)
  if not audio.available then
    return card("audio", {
      head("VOLUME", "", nil, c),
      empty_state("No audio", nil, c),
    })
  end
  local muted = audio.muted == true
  local raw_vol = tonumber(audio.volume) or 0
  local vol = clamp(raw_vol, 0, 1)
  local pct = round(math.max(0, raw_vol) * 100)
  local content = {}
  content[#content + 1] = head("VOLUME", muted and "MUTED" or (tostring(pct) .. "%"), {
    chip {
      key = "audio-mute",
      icon = muted and "󰝟" or "󰕾",
      danger = muted,
      on_click = function() audio.set_muted(not audio.muted) end,
    },
  }, c)
  content[#content + 1] = volume_slider {
    key = "audio-volume",
    value = vol,
    color = muted and c.critical or c.accent,
    on_change = function(v) audio.set_volume(v) end,
  }

  local sinks, sources, streams = audio_nodes("sink"), audio_nodes("source"), audio_nodes("stream")
  local selected = tonumber(popSel.audio) or 0
  for i, n in ipairs(sinks) do
    content[#content + 1] = pop_row {
      key = "sink-" .. tostring(n.id or i),
      icon = device_icon(n),
      label = device_name(n),
      active = audio.sink == n.id or (i - 1) == selected,
      clickable = true,
      on_click = function() audio.set_default(n.id) end,
    }
  end

  if #sources > 0 then
    local mic_muted = audio.mic_muted == true
    content[#content + 1] = head("MIC", nil, {
      chip {
        key = "audio-mic-mute",
        icon = mic_muted and "󰍭" or "󰍬",
        danger = mic_muted,
        on_click = function() audio.set_mic_muted(not audio.mic_muted) end,
      },
    }, c)
    for i, n in ipairs(sources) do
      content[#content + 1] = pop_row {
        key = "source-" .. tostring(n.id or i),
        icon = device_icon(n),
        label = device_name(n),
        active = audio.source == n.id or (#sinks + i - 1) == selected,
        clickable = true,
        on_click = function() audio.set_default(n.id) end,
      }
    end
    content[#content + 1] = volume_slider {
      key = "audio-mic-volume",
      value = clamp(audio.mic_volume, 0, 1),
      color = mic_muted and c.critical or c.accent,
      on_change = function(v) audio.set_mic_volume(v) end,
    }
  end

  if #streams > 0 then
    content[#content + 1] = head("APPS", tostring(#streams), nil, c)
    for i, n in ipairs(streams) do
      local muted_stream = n.muted == true
      local stream_col = col { key = "stream-" .. tostring(n.id or i), gap = 3 }
      stream_col[#stream_col + 1] = pop_row {
        key = "stream-row-" .. tostring(n.id or i),
        icon = "󰎆",
        label = stream_name(n),
        danger = muted_stream,
        clickable = true,
        on_click = function() audio.set_node_muted(n.id, not n.muted) end,
      }
      stream_col[#stream_col + 1] = volume_slider {
        key = "audio-stream-volume-" .. tostring(n.id or i),
        value = clamp(n.volume, 0, 1),
        color = muted_stream and c.critical or c.accent,
        on_change = function(v) audio.set_node_volume(n.id, v) end,
      }
      content[#content + 1] = stream_col
    end
  end

  local inner = col { gap = 10 }
  for _, ch in ipairs(content) do inner[#inner + 1] = ch end
  return card("audio", { scroll { max_h = 416, inner } })
end

---------------------------------------------------------------- network

local function signal_icon(strength)
  local s = tonumber(strength) or 0
  if s > 1 then s = s / 100 end
  if s >= 0.75 then return "󰤨" end
  if s >= 0.5 then return "󰤥" end
  if s >= 0.25 then return "󰤢" end
  if s > 0.05 then return "󰤟" end
  return "󰤯"
end

local function submit_pw()
  if pw.path == "" then return end
  local path, pass = pw.path, pw.value
  pw.path, pw.name, pw.value = "", "", ""
  network.connect(path, pass)
end

local function pick_network(n)
  if n.connected == true then
    network.disconnect()
    return
  end
  local kind = tostring(n.type or "")
  if kind == "open" or n.known == true then
    network.connect(n.path)
  else
    pw.path = n.path or ""
    pw.name = n.name or ""
    pw.value = ""
  end
end

local function network_pop(monitor, c)
  local content = {}
  local status
  if not network.available then
    status = "NO ADAPTER"
  elseif not network.enabled then
    status = "OFF"
  elseif network.wifi_connected and tostring(network.ssid or "") ~= "" then
    status = tostring(network.ssid)
  elseif network.wired_connected then
    status = "WIRED"
  else
    status = ""
  end
  local extras = {}
  if network.available then
    extras[#extras + 1] = chip {
      key = "network-scan",
      icon = "󰑐",
      on_click = function() network.scan() end,
    }
  end
  extras[#extras + 1] = switch {
    key = "network-switch",
    on = network.enabled == true,
    on_toggle = function(on) network.set_enabled(on == true) end,
    radius = Theme.radius,
    color = c.accent,
    track = c.surfaceHover,
    knob_color = network.enabled and c.bg or c.fg,
  }
  content[#content + 1] = head("WI-FI", status, extras, c)

  local vpn_name = tostring(vpn.name or "")
  if vpn_name ~= "" then
    content[#content + 1] = pop_row {
      key = "network-vpn",
      icon = "󰖂",
      label = vpn_name,
      active = true,
    }
  end

  if pw.path ~= "" then
    local prompt = col { key = "network-password", gap = 6 }
    prompt[#prompt + 1] = text {
      "Password for " .. ((pw.name ~= "" and pw.name or "network")),
      size = Theme.typeBody() - 1,
      color = c.fg,
      shrink = 1,
    }
    local prow = row { gap = 6, align = "center" }
    prow[#prow + 1] = input {
      key = "network-password-input-" .. tostring(pw.path),
      grow = 1,
      h = 30,
      pad_x = 8,
      radius = Theme.radius,
      bg = c.surface,
      border = Theme.hairline(),
      border_width = 1,
      color = c.fg,
      size = Theme.typeBody(),
      placeholder = "Password",
      placeholder_color = c.fgSub,
      password = true,
      focus = true,
      on_change = function(t) pw.value = t or "" end,
      on_submit = function(t)
        pw.value = t or pw.value
        submit_pw()
      end,
    }
    prow[#prow + 1] = chip {
      key = "network-password-connect",
      label = "CONNECT",
      active = true,
      on_click = submit_pw,
    }
    prow[#prow + 1] = chip {
      key = "network-password-cancel",
      label = "CANCEL",
      on_click = function() clear_pw() end,
    }
    prompt[#prompt + 1] = prow
    content[#content + 1] = prompt
  end

  local nets = network.networks or {}
  local selected = tonumber(popSel.network) or 0
  if #nets > 0 then selected = selected % #nets end
  if network.available and network.enabled and #nets > 0 then
    for i, n in ipairs(nets) do
      local name = (n.name ~= nil and tostring(n.name) ~= "") and tostring(n.name) or "hidden"
      local secured = n.type ~= nil and tostring(n.type) ~= "open"
      local trailing = secured and text {
        "󰌾",
        font = Theme.fontIcons(),
        size = 10,
        color = c.fgSub,
      } or nil
      content[#content + 1] = pop_row {
        key = "net-" .. tostring(n.path or i),
        icon = signal_icon(n.strength),
        label = name,
        active = n.connected == true or (i - 1) == selected,
        clickable = true,
        trailing = trailing,
        on_click = function() pick_network(n) end,
      }
    end
  elseif network.available and network.enabled then
    content[#content + 1] = empty_state("SCANNING", nil, c)
  elseif network.available and not network.enabled then
    content[#content + 1] = empty_state("WI-FI IS OFF", nil, c)
  else
    content[#content + 1] = empty_state("NO WI-FI ADAPTER", nil, c)
  end

  -- Keep the larger spacing between the header/status rows and the compact list rows.
  local list = col { gap = 10 }
  if content[1] then list[#list + 1] = content[1] end
  local rows = col { gap = 4 }
  for i = 2, #content do rows[#rows + 1] = content[i] end
  list[#list + 1] = rows
  return card("network", { scroll { max_h = 416, list } })
end

---------------------------------------------------------------- bluetooth

local function bt_icon(d)
  local low = (tostring(d.icon or "") .. " " .. tostring(d.name or "")):lower()
  if low:find("headset", 1, true) or low:find("headphone", 1, true) then return "󰋋" end
  if low:find("keyboard", 1, true) then return "󰌌" end
  if low:find("mouse", 1, true) then return "󰍽" end
  if low:find("phone", 1, true) then return "󰏲" end
  if low:find("speaker", 1, true) or low:find("audio", 1, true) then return "󰓃" end
  return d.connected == true and "󰂱" or "󰂯"
end

local function bt_action(d)
  if d.pairing == true then return "CANCEL", "warning" end
  if d.busy == true then return "WORKING", "sub" end
  if d.connected == true then return "DISCONNECT", "danger" end
  if d.paired == true then return "CONNECT", "accent" end
  return "PAIR", "accent"
end

local function bt_run(d)
  if type(d) ~= "table" then return end
  local id = tostring(d.id or "")
  if id == "" then return end
  btErr.msg = ""
  if d.pairing == true then
    bluetooth.cancel_pair(id)
  elseif d.busy == true then
    return
  elseif d.connected == true then
    bluetooth.disconnect(id)
  elseif d.paired == true then
    bluetooth.connect(id)
  else
    bluetooth.pair(id)
  end
end

local function bluetooth_pop(monitor, c)
  local available = bluetooth.available == true
  local enabled = bluetooth.enabled == true
  local discovering = bluetooth.discovering == true
  local devices = bluetooth.devices or {}
  local content = {}
  local status = ""
  if not available then
    status = "NO ADAPTER"
  elseif not enabled then
    status = "OFF"
  elseif discovering then
    status = "SCANNING"
  else
    for _, d in ipairs(devices) do
      if d.connected == true then
        local n = (d.name ~= nil and tostring(d.name) ~= "") and tostring(d.name) or tostring(d.address or "")
        status = n
        break
      end
    end
  end

  local extras = {}
  if available then
    extras[#extras + 1] = chip {
      key = "bluetooth-scan",
      label = discovering and "STOP" or "SCAN",
      active = discovering,
      on_click = function()
        if not bluetooth.enabled then return end
        btErr.msg = ""
        bluetooth.scan(not (bluetooth.discovering == true))
      end,
    }
  end
  extras[#extras + 1] = switch {
    key = "bluetooth-switch",
    on = enabled,
    on_toggle = function(on)
      btErr.msg = ""
      bluetooth.set_enabled(on == true)
    end,
    radius = Theme.radius,
    color = c.accent,
    track = c.surfaceHover,
    knob_color = enabled and c.bg or c.fg,
  }
  content[#content + 1] = head("BLUETOOTH", status, extras, c)

  local err = tostring(btErr.msg or "")
  if err ~= "" then
    content[#content + 1] = row {
      key = "bluetooth-error",
      pad = 10,
      gap = 8,
      align = "center",
      radius = Theme.radius,
      bg = Theme.alpha(c.critical, 0.12),
      border = c.critical,
      border_width = 1,
      text { "!", size = 12, weight = 700, color = c.critical },
      text { err, size = 11, color = c.critical, grow = 1, shrink = 1, lines = 2 },
    }
  end

  if not available then
    content[#content + 1] = empty_state("NO BLUETOOTH ADAPTER", nil, c)
  elseif not enabled then
    content[#content + 1] = empty_state("BLUETOOTH IS OFF", nil, c)
  elseif #devices == 0 then
    content[#content + 1] = empty_state(discovering and "SCANNING" or "NO DEVICES", nil, c)
  else
    local selected = tonumber(popSel.bluetooth) or 0
    selected = selected % #devices
    for i, d in ipairs(devices) do
      local id = tostring(d.id or "")
      local connected = d.connected == true
      local paired = d.paired == true
      local pairing = d.pairing == true
      local busy = d.busy == true
      local name = (d.name ~= nil and tostring(d.name) ~= "") and tostring(d.name) or tostring(d.address or "Unknown device")
      local bits = {}
      if connected then bits[#bits + 1] = "connected"
      elseif paired then bits[#bits + 1] = "paired" end
      if pairing then bits[#bits + 1] = "pairing…" end
      if busy then bits[#bits + 1] = "working…" end
      local bat = tonumber(d.battery)
      if bat then bits[#bits + 1] = string.format("%d%% battery", round(bat)) end
      local addr = tostring(d.address or "")
      if addr ~= "" and addr ~= name then bits[#bits + 1] = addr end
      local action, tone = bt_action(d)
      local action_color = tone == "danger" and c.critical
        or (tone == "warning" and c.warning or (tone == "sub" and c.fgSub or c.accent))
      content[#content + 1] = pop_row {
        key = "bt-" .. (id ~= "" and id or tostring(i)),
        icon = bt_icon(d),
        label = name,
        sub = table.concat(bits, "  ·  "),
        active = connected or (i - 1) == selected,
        dimmed = busy,
        clickable = not busy,
        on_click = function() bt_run(d) end,
        trailing = row {
          w = 96, shrink = 0, align = "center", justify = "end",
          text {
            action,
            size = math.max(9, Theme.typeCaption() - 1),
            weight = 600,
            tracking = 1,
            color = action_color,
          },
        },
      }
    end
  end

  local list = col { gap = 10 }
  if content[1] then list[#list + 1] = content[1] end
  if #content > 1 then
    local rows = col { gap = 4 }
    for i = 2, #content do rows[#rows + 1] = content[i] end
    list[#list + 1] = rows
  end
  return card("bluetooth", { scroll { max_h = 416, list } })
end

---------------------------------------------------------------- notifications

local function clear_all_notifications()
  local ids = {}
  for _, n in ipairs(notifications.list or {}) do ids[#ids + 1] = n.id end
  for _, id in ipairs(ids) do notifications.dismiss(id) end
end

local function notify_pop(monitor, c)
  local list = notifications.list or {}
  local children = {}
  children[#children + 1] = head("NOTIFICATIONS", tostring(#list), {
    chip {
      key = "notify-dnd",
      label = "DND",
      active = Ui.dnd == true,
      on_click = function() Ui.toggleDnd() end,
    },
    chip {
      key = "notify-clear",
      label = "CLEAR",
      on_click = clear_all_notifications,
    },
  }, c)
  local inner = col { gap = 6 }
  if #list == 0 then
    inner[#inner + 1] = empty_state(Ui.dnd and "DND" or "EMPTY", "", c)
  else
    for _, n in ipairs(list) do
      local item = col {
        key = "notification-" .. tostring(n.id),
        pad = 9,
        gap = 4,
        radius = Theme.radius,
        bg = c.surface,
        hover_bg = Theme.hotSoft(),
        animate = Motion.fast,
        cursor = "pointer",
        on_click = function() notifications.dismiss(n.id) end,
      }
      local summary = n.summary
      if summary == nil or tostring(summary) == "" then summary = n.app end
      if summary == nil or tostring(summary) == "" then summary = "Notification" end
      item[#item + 1] = text { tostring(summary), size = 12, weight = 500, color = c.fg }
      local body = n.body
      if body ~= nil and tostring(body) ~= "" then
        item[#item + 1] = text {
          tostring(body),
          markup = true,
          size = 11,
          color = c.fgSub,
          lines = 4,
        }
      end
      local arow = row { gap = 12, align = "center" }
      for _, a in ipairs(n.actions or {}) do
        local aid = tostring(a.id or "")
        local label = tostring(a.label or "")
        if aid ~= "" and (label ~= "" or aid ~= "default") then
          if label == "" then label = aid end
          arow[#arow + 1] = button {
            key = "notification-action-" .. tostring(n.id) .. "-" .. aid,
            h = 20,
            pad_x = 4,
            radius = Theme.radius,
            hover_bg = Theme.hotSoft(),
            animate = Motion.fast,
            on_click = function() notifications.invoke(n.id, a.id) end,
            text {
              label,
              size = math.max(9, Theme.typeCaption() - 1),
              tracking = 1,
              weight = 500,
              color = c.accent,
            },
          }
        end
      end
      if #arow > 0 then item[#item + 1] = arow end
      inner[#inner + 1] = item
    end
  end
  children[#children + 1] = scroll { max_h = 326, inner }
  return card("notify", children)
end

---------------------------------------------------------------- battery

local function battery_pop(monitor, c)
  local pct = clamp(tonumber(battery.percent) or 0, 0, 100)
  local low = pct <= 15
  local accent = low and c.critical or c.accent
  local children = {}
  children[#children + 1] = head("BATTERY", battery.charging and "CHARGING" or "", nil, c)
  local big = row { gap = 8, align = "center" }
  big[#big + 1] = text {
    battery_glyph(pct, battery.charging == true),
    font = Theme.fontIcons(),
    size = 18,
    color = accent,
  }
  big[#big + 1] = text {
    tostring(round(pct)) .. "%",
    size = 26,
    weight = 500,
    color = low and c.critical or c.fg,
    tnum = true,
  }
  children[#children + 1] = big
  children[#children + 1] = meter {
    value = pct / 100,
    h = 6,
    radius = Theme.radius,
    color = accent,
    track = Theme.hairline(),
  }
  local bavail = brightness.available == true
  local bpct = clamp(tonumber(brightness.percent) or 0, 0, 100)
  children[#children + 1] = head("DISPLAY", bavail and (tostring(round(bpct)) .. "%") or "—", nil, c)
  children[#children + 1] = volume_slider {
    key = "brightness-slider",
    value = bavail and (bpct / 100) or 0,
    color = c.accent,
    on_change = function(v)
      if not brightness.available then return end
      brightness.set(clamp(round(v * 100), 1, 100))
    end,
  }
  return card("battery", children)
end

---------------------------------------------------------------- stats

local function stats_pop(monitor, c)
  local cpu = clamp(tonumber(system.cpu) or 0, 0, 100)
  local mem = system.memory or {}
  local used, total = tonumber(mem.used) or 0, tonumber(mem.total) or 0
  local ratio = clamp(tonumber(mem.ratio) or (total > 0 and used / total or 0), 0, 1)
  local sensors = system.sensors or {}
  local temp = tonumber(sensors.cpu)
  local has_temp = temp ~= nil and temp > 0
  local load_tint = cpu >= 90 and c.critical or (cpu >= 70 and c.warning or c.accent)
  local mem_tint = ratio >= 0.9 and c.critical or (ratio >= 0.75 and c.warning or c.accent)
  local heat_tint = has_temp and (temp >= 90 and c.critical or (temp >= 75 and c.warning or c.accent)) or c.accent
  local cpu_text = tostring(round(cpu)) .. "%"
  local ram_text = total > 0 and (fmt_gib(used) .. " / " .. fmt_gib(total)) or "—"

  local children = {}
  children[#children + 1] = head("LOAD", "LIVE", nil, c)

  local function section(icon_glyph, label_text, value_text, ratio_value, fill)
    local box = col { gap = 5 }
    local toprow = row { gap = 6, align = "center" }
    toprow[#toprow + 1] = text { icon_glyph, font = Theme.fontIcons(), size = 12, color = fill }
    toprow[#toprow + 1] = text { label_text, size = 11, color = c.fgSub }
    toprow[#toprow + 1] = spacer()
    toprow[#toprow + 1] = text { value_text, size = 13, color = c.fg, tnum = true }
    box[#box + 1] = toprow
    box[#box + 1] = meter {
      value = clamp(ratio_value, 0, 1),
      h = 4,
      radius = Theme.radius,
      color = fill,
      track = Theme.hairline(),
    }
    return box
  end

  children[#children + 1] = section("󰓅", "cpu", cpu_text, cpu / 100, load_tint)
  local hist = system.cpu_history or {}
  if #hist > 1 then
    local pts = {}
    for i, v in ipairs(hist) do pts[i] = clamp((tonumber(v) or 0) / 100, 0, 1) end
    children[#children + 1] = graph {
      key = "stats-graph",
      points = pts,
      h = 24,
      color = load_tint,
      fill = Theme.alpha(c.accent, 0.22),
    }
  end
  children[#children + 1] = section("󰍛", "ram", ram_text, ratio, mem_tint)
  if has_temp then
    local trow = row { gap = 6, align = "center" }
    trow[#trow + 1] = text { "󰔏", font = Theme.fontIcons(), size = 12, color = heat_tint }
    trow[#trow + 1] = text { "temp", size = 11, color = c.fgSub }
    trow[#trow + 1] = spacer()
    trow[#trow + 1] = text { tostring(round(temp)) .. "°", size = 13, color = c.fg, tnum = true }
    children[#children + 1] = trow
  end
  local cores = system.cores or {}
  if #cores > 0 then
    local bits = #cores == 1 and "1 core" or (tostring(#cores) .. " cores")
    children[#children + 1] = text {
      bits,
      size = math.max(9, Theme.typeCaption() - 1),
      color = c.fgSub,
      tracking = 1,
    }
  end
  return card("stats", children, { gap = 12 })
end

---------------------------------------------------------------- tray

local function label_of(s)
  s = tostring(s or "")
  local mark = "\1"
  s = s:gsub("__", mark)
  s = s:gsub("_(.)", "%1")
  s = s:gsub(mark, "_")
  return s
end

local function tray_pop(monitor, c)
  local id = traySel.id ~= "" and traySel.id or Ui.popoutAnchor
  local raw_title = traySel.name or ""
  if raw_title == "" then
    for _, it in ipairs(tray.items or {}) do
      if it.id == id then
        raw_title = it.title or ""
        if raw_title == "" then raw_title = it.tooltip or "" end
        if raw_title == "" then raw_title = it.name or "" end
        break
      end
    end
  end
  local title = label_of(raw_title)
  local children = {}
  children[#children + 1] = head(title ~= "" and title or "TRAY", nil, nil, c)
  children[#children + 1] = row { h = 6 }
  local menu = id ~= "" and tray.menus[id] or nil
  local entries = type(menu) == "table" and menu.children or {}
  local inner = col { gap = 2 }
  local count = 0

  local function add_entries(list, depth)
    if type(list) ~= "table" then return end
    for _, e in ipairs(list) do
      if type(e) == "table" and e.visible ~= false then
        if e.separator then
          local wrap = col { h = 9, justify = "center" }
          wrap[#wrap + 1] = row { h = 1, bg = Theme.hairline() }
          inner[#inner + 1] = wrap
          count = count + 1
        else
          local label = label_of(e.label)
          local is_sub = e.submenu == true or (type(e.children) == "table" and #e.children > 0)
          if is_sub then
            label = label ~= "" and (label .. "  ▸") or "▸"
          elseif e.toggle ~= nil and tostring(e.toggle) ~= "" then
            label = (e.checked and "●  " or "○  ") .. label
          end
          local enabled = e.enabled ~= false
          local target_id = e.id
          count = count + 1
          inner[#inner + 1] = pop_row {
            key = "tray-item-" .. tostring(depth) .. "-" .. tostring(count),
            label = label,
            active = e.checked == true and not is_sub,
            dimmed = not enabled,
            clickable = enabled,
            indent = depth,
            on_click = enabled and function()
              if is_sub then
                if tray.open_submenu then tray.open_submenu(id, target_id) end
              else
                tray.menu_click(id, target_id)
                close_popup()
              end
            end or nil,
          }
          if is_sub and type(e.children) == "table" then
            add_entries(e.children, depth + 1)
          end
        end
      end
    end
  end
  add_entries(entries, 0)

  if count == 0 then
    local hint = label_of(raw_title)
    local box = col { align = "center", pad_y = 8 }
    if hint ~= "" then
      box[#box + 1] = text { hint, size = 10, color = c.fgSub, text_align = "center" }
    end
    inner[#inner + 1] = box
  end
  children[#children + 1] = scroll { max_h = 416, inner }
  return card("tray", children, { gap = 2 })
end

---------------------------------------------------------------- popup declarations

local popup_specs = {}

local function popup_side_for(edge)
  if edge == "bottom" then return "top" end
  if edge == "left" then return "right" end
  if edge == "right" then return "left" end
  return "bottom"
end

local function apply_popup_edge(edge)
  for _, row in ipairs(popup_specs) do
    row.spec.side = popup_side_for(edge)
    if row.end_align then
      row.spec.align = (edge == "left" or edge == "right") and "center" or "end"
    end
  end
end

local function declare_popup(name, spec)
  spec.name = name
  spec.parent = "bar"
  spec.each = "monitor"
  spec.namespace = "tanjun-pop"
  spec.keyboard = true
  spec.offset = 0
  local row = { spec = spec, end_align = spec.align == "end" }
  popup_specs[#popup_specs + 1] = row
  apply_popup_edge(Theme.barEdge())
  spec.visible = spec.visible or function(monitor)
    return Ui.popout == name and Ui.popoutMonitor == monitor.name
  end
  spec.on_close = spec.on_close or close_popup
  return popup(spec)
end

watch(function() return Theme.barEdge() end, function(edge)
  apply_popup_edge(edge)
end)

declare_popup("clock", {
  anchor_to = "clock",
  align = "center",
  width = calendar_width,
  view = function(monitor)
    return calendar_view(monitor, Theme.colors())
  end,
})

declare_popup("audio", {
  anchor_to = "audio",
  align = "end",
  width = 300,
  on_key = function(key)
    if key == "Escape" then close_popup()
    elseif key == "Down" or key == "j" then audio_step(1)
    elseif key == "Up" or key == "k" then audio_step(-1)
    elseif key == "Return" or key == "KP_Enter" or key == "space" then audio_pick() end
  end,
  view = function(monitor)
    return audio_pop(monitor, Theme.colors())
  end,
})

declare_popup("network", {
  anchor_to = "network",
  align = "end",
  width = 290,
  on_key = function(key)
    if key == "Escape" then close_popup()
    elseif pw.path ~= "" then return
    else
      local nets = network.networks or {}
      if #nets == 0 then return end
      if key == "Down" or key == "j" then
        popSel.network = ((tonumber(popSel.network) or 0) + 1) % #nets
      elseif key == "Up" or key == "k" then
        popSel.network = ((tonumber(popSel.network) or 0) - 1 + #nets) % #nets
      elseif key == "Return" or key == "KP_Enter" or key == "space" then
        local n = nets[((tonumber(popSel.network) or 0) % #nets) + 1]
        if n then pick_network(n) end
      end
    end
  end,
  view = function(monitor)
    return network_pop(monitor, Theme.colors())
  end,
})

declare_popup("bluetooth", {
  anchor_to = "bluetooth",
  align = "end",
  width = 320,
  on_key = function(key)
    if key == "Escape" then close_popup()
    else
      local devices = bluetooth.devices or {}
      if #devices == 0 then return end
      if key == "Down" or key == "j" then
        popSel.bluetooth = ((tonumber(popSel.bluetooth) or 0) + 1) % #devices
      elseif key == "Up" or key == "k" then
        popSel.bluetooth = ((tonumber(popSel.bluetooth) or 0) - 1 + #devices) % #devices
      elseif key == "Return" or key == "KP_Enter" or key == "space" then
        local d = devices[((tonumber(popSel.bluetooth) or 0) % #devices) + 1]
        if d then bt_run(d) end
      end
    end
  end,
  view = function(monitor)
    return bluetooth_pop(monitor, Theme.colors())
  end,
})

declare_popup("notify", {
  anchor_to = "notify",
  align = "end",
  width = 320,
  view = function(monitor)
    return notify_pop(monitor, Theme.colors())
  end,
})

declare_popup("battery", {
  anchor_to = "battery",
  align = "end",
  width = 240,
  view = function(monitor)
    return battery_pop(monitor, Theme.colors())
  end,
})

declare_popup("stats", {
  anchor_to = "stats",
  align = "end",
  width = 232,
  view = function(monitor)
    return stats_pop(monitor, Theme.colors())
  end,
})

declare_popup("tray", {
  anchor_to = function(monitor) return Ui.popoutAnchor end,
  align = "end",
  width = 260,
  visible = function(monitor)
    return Ui.popout == "tray" and Ui.popoutMonitor == monitor.name and traySel.id ~= ""
  end,
  view = function(monitor)
    return tray_pop(monitor, Theme.colors())
  end,
})

return M
