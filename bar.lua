-- The bar: one layer surface per monitor, and the popups that hang from it.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Config = require("config")
local Clock = require("clock")
local Compositor = require("compositor")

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
local function pad2(n)
  n = round(n)
  if n < 0 then n = 0 end
  return n < 10 and ("0" .. tostring(n)) or tostring(n)
end
local function fmt_gib(bytes)
  local g = (tonumber(bytes) or 0) / 1073741824
  if g >= 10 then return string.format("%.0fG", g) end
  return string.format("%.1fG", g)
end

-- The bar's distro mark, keyed by /etc/os-release like Tanjun's Host service.
local OS_GLYPHS = {
  nixos = "",
  arch = "", archarm = "", archlinux = "", cachyos = "", arcolinux = "", archcraft = "",
  archlabs = "", manjaro = "", ["manjaro-arm"] = "", endeavouros = "", artix = "", garuda = "",
  debian = "", devuan = "", ubuntu = "", kubuntu = "", xubuntu = "", lubuntu = "",
  linuxmint = "", pop = "", kali = "", raspbian = "", zorin = "", mx = "",
  elementary = "", deepin = "", trisquel = "", parabola = "",
  fedora = "", nobara = "", rhel = "", centos = "", rocky = "", almalinux = "", ol = "",
  ["opensuse-tumbleweed"] = "", ["opensuse-leap"] = "", opensuse = "", sles = "", sled = "",
  gentoo = "", alpine = "", void = "", solus = "", slackware = "", mageia = "",
  openbsd = "", freebsd = "", guix = "", qubes = "", tails = "", postmarketos = "",
  vanilla = "", hyperbola = "",
}

local function os_icon()
  if type(__read) ~= "function" then return "" end
  local text = __read("/etc/os-release") or ""
  local id, like = "", ""
  for line in text:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k == "ID" then id = (v or ""):gsub('^"', ""):gsub('"$', ""):lower()
    elseif k == "ID_LIKE" then like = (v or ""):gsub('^"', ""):gsub('"$', ""):lower() end
  end
  if OS_GLYPHS[id] then return OS_GLYPHS[id] end
  for word in like:gmatch("%S+") do if OS_GLYPHS[word] then return OS_GLYPHS[word] end end
  return ""
end

local BATTERY_IDLE = {
  [0] = "󰂎", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹",
}
local function battery_glyph(pct, charging)
  if charging then return "󰂄" end
  return BATTERY_IDLE[round(clamp(pct, 0, 100) / 10)] or "󰁹"
end

local function current_player()
  local list = media.players or {}
  for _, p in ipairs(list) do
    if p.status == "Playing" then return p end
  end
  for _, p in ipairs(list) do
    if p.status ~= "Stopped" then return p end
  end
  return list[1]
end

-- Keep media listening so the middle click can play or pause what is playing.
watch(function() return media.players end, function() end)

-- The battery button on a laptop adjusts the backlight with the wheel.
brightness.keep()

-- Notifications: keep the server on and count what arrived while the popup was closed.
local unread = state { n = 0 }
notifications.keep()
notifications.on("added", function()
  if Ui.popout ~= "notify" and not Ui.dnd then
    unread.n = unread.n + 1
  end
end)
watch(function() return Ui.popout end, function(p)
  if p == "notify" then unread.n = 0 end
end)

local function clear_notifications()
  local ids = {}
  for _, n in ipairs(notifications.list or {}) do ids[#ids + 1] = n.id end
  for _, id in ipairs(ids) do notifications.dismiss(id) end
  unread.n = 0
end

-- The popups live in popouts.lua; requiring it declares them, after the bar window exists.
local Popouts

local hoverDwell, hoverLinger, hoverAway
local hoverMonitor = ""

local function stop_timer(t)
  if t then t:stop() end
  return nil
end

local function arm_hover_away()
  if not Ui.hoverPop or Ui.hoverCard ~= "" or Ui.hoverButton ~= "" then
    hoverAway = stop_timer(hoverAway)
    return
  end
  if hoverAway then return end
  hoverAway = timer(340, function()
    hoverAway = nil
    if Ui.hoverPop and Ui.hoverCard == "" and Ui.hoverButton == "" then
      Ui.closePopout()
      Ui.hoverPop = false
      Ui.hoverCard = ""
      Ui.hoverButton = ""
    end
  end)
end

watch(function() return Ui.hoverCard end, function() arm_hover_away() end)
watch(function() return Ui.hoverButton end, function() arm_hover_away() end)

local function hover_enter(name, monitorName)
  if type(monitorName) == "table" then monitorName = monitorName.name end
  if not Theme.hoverMenus() or Ui.barDragging then return end
  hoverMonitor = monitorName or hoverMonitor
  hoverLinger = stop_timer(hoverLinger)
  hoverAway = stop_timer(hoverAway)
  if Ui.popout == name and Ui.popoutMonitor == hoverMonitor then
    Ui.hoverButton = name
    return
  end
  if Ui.hoverButton ~= name then
    Ui.hoverButton = name
    hoverDwell = stop_timer(hoverDwell)
    local held = name
    local where = hoverMonitor
    hoverDwell = timer(420, function()
      hoverDwell = nil
      if Ui.hoverButton ~= held then return end
      if not Theme.hoverMenus() or Ui.barDragging then return end
      if Ui.launcher or Ui.clipboard or Ui.overview or Ui.settings or Ui.sidebar then return end
      if Ui.popout == held and Ui.popoutMonitor == where then return end
      Ui.togglePopout(held, where)
      Ui.popoutAnchor = held
      Ui.hoverPop = true
      Ui.hoverCard = ""
      Ui.hoverButton = held
    end)
  end
end

local function hover_leave(name)
  if Ui.hoverButton ~= name then return end
  hoverLinger = stop_timer(hoverLinger)
  hoverLinger = timer(140, function()
    hoverLinger = nil
    if Ui.hoverButton == name then Ui.hoverButton = "" end
  end)
end

-- Dragging the bar to another edge: a ghost follows the pointer and a band
-- marks where it will land, like Tanjun's BarDragPreview.
local Drag = state { monitor = "" }
local dragStartX, dragStartY, dragStartEdge = 0, 0, ""

local function pick_edge(x, y, monitor, edge)
  local mw = tonumber(monitor and monitor.width) or 1920
  local mh = tonumber(monitor and monitor.height) or 1080
  local vertical = edge == "left" or edge == "right"
  local along = vertical and y or x
  local span = vertical and mh or mw
  local thick = Theme.barThickness()
  if along < span / 3 then return vertical and "top" or "left" end
  if along > span * 2 / 3 then return vertical and "bottom" or "right" end
  local off
  if vertical then
    if edge == "left" then off = x > thick else off = (mw - x) > thick end
  else
    if edge == "top" then off = y > thick else off = (mh - y) > thick end
  end
  if not off then return edge end
  if vertical then return edge == "left" and "right" or "left" end
  return edge == "top" and "bottom" or "top"
end

local function bar_button(o, c, vertical, bar_h)
  local active = o.active == true
  local h = o.h
  if h == nil and not o.auto_h then
    h = vertical and 28 or (bar_h or 26)
  end
  local content = row { gap = o.content_gap or 4, align = "center", justify = "center" }
  for _, ch in ipairs(o.content or {}) do
    if ch then content[#content + 1] = ch end
  end
  local clickable = row {
    w = o.w, h = h, pad_x = o.pad_x or (vertical and 0 or 5), pad_y = o.pad_y, gap = o.gap or 2,
    min_w = (not vertical and o.w == nil) and 28 or nil,
    align = "center", justify = "center",
  }
  local node = stack {
    key = o.key,
    w = o.w,
    h = h,
    radius = Theme.radius,
    bg = (active and not o.mark) and Theme.hotSoft() or nil,
    hover_bg = Theme.hotSoft(),
    press_bg = Theme.hot(),
    animate = Motion.fast,
    ease = Motion.easeOut,
    cursor = "pointer",
    on_click = o.on_click,
    on_right_click = o.on_right_click,
    on_middle_click = o.on_middle_click,
    on_wheel = o.on_wheel,
    on_hover = o.hover_name and function(inside)
      if inside then hover_enter(o.hover_name, o.monitor)
      else hover_leave(o.hover_name) end
    end or nil,
  }
  clickable[#clickable + 1] = content
  node[#node + 1] = clickable
  if active and not o.mark then
    if Theme.pip() then
      -- Chrome: a 2px pip on the inner edge, taking no layout space.
      node[#node + 1] = col {
        x = 0, y = 4, w = 2, h = math.max(12, (h or 24) - 8),
        bg = c.accent, radius = 1,
      }
    else
      -- Minimal: a hairline along the bar's inner edge, inset 5px.
      local rule_w, rule_frac = nil, nil
      if o.w then rule_w = math.max(1, o.w - 10) else rule_frac = 0.82 end
      node[#node + 1] = col {
        key = "active-rule",
        x = 5, valign = "end", h = 1,
        w = rule_w, w_frac = rule_frac,
        bg = c.accent, radius = 1,
      }
    end
  end
  return node
end

-- Workspace state: the desk list and which one is shown on this monitor.
local function desk_num(v)
  local n = tonumber(v)
  if n and n > 0 then return floor(n) end
end
local function desk_index_of(w)
  return desk_num(w.index) or desk_num(w.name) or desk_num(w.id)
end

local function workspace_snapshot(monitor)
  local activeId, occupied = nil, {}
  local ws = nil
  local ok2, wmws = pcall(function() return wm.workspaces end)
  if ok2 and type(wmws) == "table" and #wmws > 0 then ws = wmws end
  if not ws then
    local okc, cws = pcall(function() return Compositor.workspaces() end)
    if okc and type(cws) == "table" then ws = cws end
  end
  local index_by_id = {}
  if type(ws) == "table" then
    for _, w in ipairs(ws) do
      if type(w) == "table" then
        local idx = desk_index_of(w)
        if idx and idx <= 10 then
          if w.id ~= nil then index_by_id[w.id] = idx end
          if (tonumber(w.windows) or 0) > 0 or w.occupied == true then occupied[idx] = true end
          if w.monitor == monitor.name and (w.visible == true or w.active == true) and activeId == nil then
            activeId = idx
          end
        end
      end
    end
  end
  local okm, wmm = pcall(function() return wm.monitors end)
  if okm and type(wmm) == "table" then
    for _, m in ipairs(wmm) do
      if type(m) == "table" and m.name == monitor.name then
        if m.workspace ~= nil then
          local idx = index_by_id[m.workspace] or desk_num(m.workspace)
          if idx then activeId = idx end
        end
        break
      end
    end
  end
  if activeId == nil and type(Compositor.activeWorkspaceOn) == "function" then
    local oka, idx = pcall(Compositor.activeWorkspaceOn, monitor.name)
    if oka then idx = desk_num(idx); if idx then activeId = idx end end
  end
  return activeId, occupied
end

local function desk_list(monitor)
  local activeId, occupied = workspace_snapshot(monitor)
  local out = {}
  local ok, list = pcall(function() return Compositor.deskList() end)
  if not ok or type(list) ~= "table" then
    ok, list = pcall(function() return Compositor.deskList(monitor.name) end)
  end
  if ok and type(list) == "table" then
    for i, d in ipairs(list) do
      local id, occ, act
      if type(d) == "table" then
        id = desk_num(d.index) or desk_num(d.id) or desk_num(d.name) or i
        occ = d.occupied == true
        act = d.active == true or d.focused == true or d.visible == true or d.onOutput == true
      else
        id = desk_num(d) or i
        occ, act = false, false
      end
      if occupied[id] then occ = true end
      if activeId ~= nil then
        act = id == activeId
      end
      out[#out + 1] = { id = id, occupied = occ, active = act }
    end
  end
  if #out == 0 then
    for i = 1, 3 do
      out[#out + 1] = { id = i, occupied = occupied[i] == true, active = activeId == i }
    end
  end
  return out
end

local function workspaces_node(monitor, c, vertical, bar_h)
  local list = desk_list(monitor)
  local items = {}
  for _, d in ipairs(list) do
    local id = d.id
    local color = d.active and c.accent or (d.occupied and c.fg or c.fgSub)
    items[#items + 1] = bar_button({
      key = "ws-" .. tostring(id),
      monitor = monitor,
      active = d.active,
      w = vertical and Theme.barThickness() or 22,
      h = vertical and 28 or nil,
      pad_x = 2,
      gap = 0,
      content_gap = 2,
      on_click = function() Compositor.activateWorkspace(id) end,
      on_right_click = function() Compositor.moveToWorkspace(id) end,
      on_wheel = function(steps) Compositor.cycleWorkspace(-(tonumber(steps) or 0)) end,
      content = {
        text { key = "workspace-" .. tostring(id), tostring(id), size = 11, weight = 500, color = color, text_align = "center", tnum = true },
      },
    }, c, vertical, bar_h)
  end
  local ctor = vertical and col or row
  local box = ctor {
    key = "workspaces",
    w = vertical and Theme.barThickness() or nil,
    gap = 2,
    align = vertical and "stretch" or "center",
    justify = "center",
    on_wheel = function(steps) Compositor.cycleWorkspace(-(tonumber(steps) or 0)) end,
  }
  for _, it in ipairs(items) do box[#box + 1] = it end
  return box
end

local function layout_label()
  local code = ""
  local ok, v = pcall(function() return Compositor.keymap() end)
  if ok and type(v) == "string" then code = v end
  if code == "" then code = tostring(keyboard.code or "") end
  local low = code:lower()
  if low == "" then return "EN" end
  if low == "us" or low:find("english", 1, true) then return "EN" end
  if low == "ru" or low:find("russian", 1, true) then return "RU" end
  return low:upper()
end

local function clock_hm()
  local v, v2 = Clock.hhmm()
  local h, m = 0, 0
  if type(v) == "table" then
    h = v.h or v.hour or v[1] or 0
    m = v.m or v.min or v[2] or 0
  elseif type(v) == "number" and type(v2) == "number" then
    h, m = v, v2
  elseif type(v) == "string" then
    local a, b = v:match("(%d+):(%d+)")
    h, m = tonumber(a) or 0, tonumber(b) or 0
  end
  return pad2(h), pad2(m)
end

local function bar_view(monitor)
  local c = Theme.colors()
  local edge = Theme.barEdge()
  local vertical = Theme.barVertical()
  local thickness = Theme.barThickness()
  local glass = Theme.glass()
  local bg = glass and Theme.glassSurface() or c.bg
  local rule = Theme.barRule() > 0 and 1 or 0
  local bar_h = vertical and 28 or thickness
  local vpnName = ""
  if Popouts and Popouts.vpn then vpnName = tostring(Popouts.vpn.name or "") end

  local function is_open(name)
    return Ui.popout == name and Ui.popoutMonitor == monitor.name
  end
  local function toggle_popup(name)
    Ui.hoverPop = false
    Ui.togglePopout(name, monitor.name)
    if Ui.popout == name and Ui.popoutMonitor == monitor.name then
      Ui.popoutAnchor = name
    end
  end
  local function make_button(o)
    o.monitor = o.monitor or monitor
    if vertical and o.w == nil then o.w = thickness end
    return bar_button(o, c, vertical, bar_h)
  end

  local logo_glyph = os_icon()
  local logo_content = {}
  if logo_glyph ~= "" then
    logo_content[1] = text { key = "seal", logo_glyph, font = Theme.fontIcons(), size = Theme.typeSeal(), color = c.accent, text_align = "center" }
  else
    logo_content[1] = text { key = "seal", Theme.tan, font = Theme.fontSeal(), size = Theme.typeSeal(), color = c.accent, text_align = "center" }
  end
  local logo = make_button {
    key = "logo",
    mark = true,
    w = vertical and Theme.barThickness() or 32,
    h = vertical and 28 or nil,
    pad_x = 0,
    active = Ui.sidebar and (Ui.sidebarMonitor == monitor.name or Ui.sidebarMonitor == ""),
    on_click = function() Ui.toggleSidebar(monitor.name) end,
    content = logo_content,
  }

  local workspaces = workspaces_node(monitor, c, vertical, bar_h)

  local tray_buttons = {}
  for _, item in ipairs(tray.items or {}) do
    if item.status ~= "Passive" then
      local id = item.id
      local icon = apps.icon(item.icon) or item.icon
      local open_tray = Ui.popout == "tray" and Ui.popoutMonitor == monitor.name and Ui.popoutAnchor == id
      tray_buttons[#tray_buttons + 1] = make_button {
        key = id,
        active = open_tray,
        w = vertical and Theme.barThickness() or 24,
        h = vertical and 28 or nil,
        pad_x = 0,
        on_click = function()
          if item.only_menu and item.menu then
            Popouts.openTray(item, monitor.name)
          else
            if Ui.popout == "tray" then Popouts.closePopup() end
            tray.activate(id, 0, 0)
          end
        end,
        on_right_click = item.menu
          and function() Popouts.openTray(item, monitor.name) end
          or function() tray.secondary(id, 0, 0) end,
        on_middle_click = function() tray.secondary(id, 0, 0) end,
        on_wheel = function(steps) tray.scroll(id, tonumber(steps) or 0) end,
        content = { image { src = icon or "", w = 16, h = 16 } },
      }
    end
  end

  local clock_content
  if vertical then
    local hh, mm = clock_hm()
    local stack = col { gap = -4, align = "center", justify = "center" }
    stack[#stack + 1] = text { hh, size = 16, weight = 500, color = c.fg, text_align = "center", tnum = true }
    stack[#stack + 1] = text { mm, size = 16, weight = 500, color = c.fg, text_align = "center", tnum = true }
    clock_content = { stack }
  else
    clock_content = { text { tostring(Clock.time() or ""), size = Theme.fontPx(), weight = 500, color = c.fg, tnum = true } }
  end
  local clock_btn = make_button {
    key = "clock",
    active = is_open("clock"),
    hover_name = "clock",
    valign = vertical and "center" or nil,
    h = vertical and thickness or nil,
    pad_x = vertical and 0 or 5,
    content_gap = 2,
    on_click = function() toggle_popup("clock") end,
    on_right_click = function() Clock.cycle(1) end,
    on_middle_click = function()
      local zones = Clock.zones() or {}
      local first = zones[1]
      if first and first.id then
        local guard = 0
        while Clock.tzId() ~= first.id and guard < #zones do
          Clock.cycle(-1)
          guard = guard + 1
        end
      end
    end,
    on_wheel = function(steps) Clock.cycle(-(tonumber(steps) or 0)) end,
    content = clock_content,
  }

  local layout_btn = make_button {
    key = "layout",
    pad_x = vertical and 0 or 5,
    on_click = function() Compositor.cycleLayout() end,
    on_right_click = function() Compositor.cycleLayout() end,
    on_wheel = function() Compositor.cycleLayout() end,
    content = { text { layout_label(), size = 11, weight = 500, color = c.fg, text_align = "center" } },
  }

  local cpu = tonumber(system.cpu) or 0
  local mem = system.memory or {}
  local ratio = tonumber(mem.ratio) or 0
  local ram_text = (tonumber(mem.total) or 0) > 0 and fmt_gib(mem.used) or "—"
  local ram_color = ratio >= 0.9 and c.critical or (ratio >= 0.75 and c.warning or c.fg)
  local cpu_text = tostring(round(clamp(cpu, 0, 100))) .. "%"
  local stats_content
  if vertical then
    local col_stats = col { gap = 0, align = "center", justify = "center" }
    col_stats[#col_stats + 1] = text { "", font = Theme.fontIcons(), size = 13, color = c.fg, text_align = "center" }
    col_stats[#col_stats + 1] = text { cpu_text, size = 11, color = c.fg, text_align = "center", tnum = true }
    col_stats[#col_stats + 1] = row { w = 1, h = 5 }
    col_stats[#col_stats + 1] = text { "", font = Theme.fontIcons(), size = 13, color = ram_color, text_align = "center" }
    col_stats[#col_stats + 1] = text { ram_text, size = 11, color = ram_color, text_align = "center", tnum = true }
    stats_content = { col_stats }
  else
    stats_content = {
      text { "", font = Theme.fontIcons(), size = 13, color = c.fg },
      text { cpu_text, size = 11, color = c.fg, tnum = true },
      row { w = 4, h = 1 },
      text { "", font = Theme.fontIcons(), size = 13, color = ram_color },
      text { ram_text, size = 11, color = ram_color, tnum = true },
    }
  end
  local stats_btn = make_button {
    key = "stats",
    active = is_open("stats"),
    hover_name = "stats",
    auto_h = vertical,
    pad_x = vertical and 0 or 5,
    pad_y = vertical and 3 or nil,
    content_gap = 4,
    on_click = function() toggle_popup("stats") end,
    content = stats_content,
  }

  local muted = audio.muted == true
  local vol = tonumber(audio.volume) or 0
  local vol_glyph = muted and "" or (vol < 0.33 and "" or (vol < 0.66 and "" or ""))
  local audio_btn = make_button {
    key = "audio",
    active = is_open("audio"),
    hover_name = "audio",
    pad_x = vertical and 0 or 5,
    on_click = function() toggle_popup("audio") end,
    on_right_click = function() audio.set_muted(not audio.muted) end,
    on_middle_click = function()
      local p = current_player()
      if p then media.play_pause(p.id) end
    end,
    on_wheel = function(steps)
      local v = clamp((tonumber(audio.volume) or 0) - (tonumber(steps) or 0) * 0.05, 0, 1.5)
      audio.set_volume(v)
    end,
    content = {
      text { vol_glyph, font = Theme.fontIcons(), size = 13, color = muted and c.critical or c.fg, text_align = "center" },
    },
  }

  local wifi_up = network.wifi_connected == true
  local wired_up = network.wired_connected == true
  local connected = wifi_up or wired_up
  local net_glyph = connected and "󰤨" or "󰤭"
  local net_color = vpnName ~= "" and c.accent or (connected and c.fg or c.fgSub)
  local net_btn = make_button {
    key = "network",
    active = is_open("network"),
    hover_name = "network",
    pad_x = vertical and 0 or 5,
    on_click = function() toggle_popup("network") end,
    on_right_click = function() network.set_enabled(not network.enabled) end,
    content = {
      text { net_glyph, font = Theme.fontIcons(), size = 13, color = net_color, text_align = "center" },
    },
  }

  local bt_available = bluetooth.available == true
  local bt_enabled = bt_available and bluetooth.enabled == true
  local bt_connected = false
  if bt_enabled then
    for _, d in ipairs(bluetooth.devices or {}) do
      if d.connected == true then bt_connected = true break end
    end
  end
  local bt_glyph = not bt_enabled and "󰂲" or (bt_connected and "󰂱" or "󰂯")
  local bt_color = bt_connected and c.accent or (bt_enabled and c.fg or c.fgSub)
  local bt_btn = make_button {
    key = "bluetooth",
    active = is_open("bluetooth"),
    hover_name = "bluetooth",
    pad_x = vertical and 0 or 5,
    on_click = function() toggle_popup("bluetooth") end,
    on_right_click = function()
      if bluetooth.available then bluetooth.set_enabled(not bluetooth.enabled) end
    end,
    content = {
      text { bt_glyph, font = Theme.fontIcons(), size = 13, color = bt_color, text_align = "center" },
    },
  }

  local notif_children = {
    text { Ui.dnd and "" or "", font = Theme.fontIcons(), size = 13, color = c.fg, text_align = "center" },
  }
  if not Ui.dnd and unread.n > 0 then
    notif_children[#notif_children + 1] = row { w = 5, h = 5, radius = 3, bg = c.critical }
  end
  local notify_btn = make_button {
    key = "notify",
    active = is_open("notify"),
    hover_name = "notify",
    pad_x = vertical and 0 or 5,
    on_click = function() toggle_popup("notify") end,
    on_right_click = function() Ui.toggleDnd() end,
    on_middle_click = function() clear_notifications() end,
    content = notif_children,
  }

  local battery_btn = nil
  if battery.available then
    local pct = clamp(tonumber(battery.percent) or 0, 0, 100)
    local charging = battery.charging == true
    local glyph = battery_glyph(pct, charging)
    local icon_color = pct <= 15 and c.critical or (pct <= 30 and c.warning or (pct >= 70 and c.good or c.fg))
    local pct_color = pct <= 15 and c.critical or c.fg
    local content = {
      text { glyph, font = Theme.fontIcons(), size = 13, color = icon_color, text_align = "center" },
    }
    if not vertical then
      content[#content + 1] = text { tostring(round(pct)), size = 12, color = pct_color, tnum = true }
    end
    battery_btn = make_button {
      key = "battery",
      active = is_open("battery"),
      hover_name = "battery",
      pad_x = vertical and 0 or 5,
      on_click = function() toggle_popup("battery") end,
      on_wheel = function(steps)
        if brightness.available then
          local p = clamp(round((tonumber(brightness.percent) or 0) - (tonumber(steps) or 0) * 5), 1, 100)
          brightness.set(p)
        end
      end,
      content = content,
    }
  end

  local mw = tonumber(monitor and monitor.width) or 1920
  local mh = tonumber(monitor and monitor.height) or 1080
  -- A stack clamps a fixed child aligned at the start to the bar strip, which
  -- used to cut the drag area down to the bar thickness on top and left bars
  -- and made the pointer saturate to the opposite side. Center a double-size
  -- area on the strip instead: it overflows to cover the whole monitor on every
  -- edge, and the inverse transform below gives screen coordinates again.
  local strip_w = vertical and thickness or mw
  local strip_h = vertical and mh or thickness
  local strip_x = (vertical and edge == "right") and (mw - strip_w) or 0
  local strip_y = ((not vertical) and edge == "bottom") and (mh - strip_h) or 0
  local drag_w, drag_h = mw * 2, mh * 2
  local drag_x = (strip_w - drag_w) / 2
  local drag_y = (strip_h - drag_h) / 2
  local function wrap(root)
    local drag = stack {
      key = "bar-drag-area",
      w = drag_w, h = drag_h,
      align_self = "center",
      valign = "center",
      on_drag = function(fx, fy, stage)
        local gx = strip_x + clamp(fx, 0, 1) * drag_w + drag_x
        local gy = strip_y + clamp(fy, 0, 1) * drag_h + drag_y
        if stage == "start" then
          Ui.closeMenus()
          Drag.monitor = monitor.name
          dragStartX, dragStartY = gx, gy
          dragStartEdge = Theme.barEdge()
          Ui.barDragging = true
          Ui.barDragEdge = dragStartEdge
          Ui.barDragX, Ui.barDragY = gx, gy
        elseif stage == "move" then
          if not Ui.barDragging then return end
          Ui.barDragX, Ui.barDragY = gx, gy
          local moved = math.max(math.abs(gx - dragStartX), math.abs(gy - dragStartY))
          if moved >= 24 then Ui.barDragEdge = pick_edge(gx, gy, monitor, dragStartEdge) end
        elseif stage == "end" then
          if not Ui.barDragging then return end
          local chosen = Ui.barDragEdge
          if chosen == nil or chosen == "" then chosen = dragStartEdge end
          Ui.barDragging = false
          Drag.monitor = ""
          Ui.barDragEdge = ""
          if chosen ~= "" and chosen ~= Theme.barEdge() then
            Theme.setBarEdge(chosen)
          end
        end
      end,
    }
    root.w_frac, root.h_frac = 1, 1
    root.opacity = Ui.barDragging and 0.25 or 1
    root.animate = Motion.fast
    root.ease = Motion.easeOut
    return stack {
      key = "bar-shell",
      w_frac = 1, h_frac = 1, align = "stretch", justify = "start",
      drag,
      root,
    }
  end

  if vertical then
    local root = stack { key = "bar-root", w_frac = 1, h_frac = 1, bg = bg, blur = glass, align = "stretch", valign = "stretch" }
    if rule > 0 then
      root[#root + 1] = col {
        key = "bar-rule", w = rule, h_frac = 1,
        align_self = edge == "right" and "start" or "end",
        bg = Theme.barLine(),
      }
    end
    local top = col { key = "bar-top", valign = "start", align = "stretch", gap = 2 }
    top[#top + 1] = logo
    top[#top + 1] = workspaces
    for _, b in ipairs(tray_buttons) do top[#top + 1] = b end
    local bottom = col { key = "bar-bottom", valign = "end", align = "stretch", gap = 2 }
    bottom[#bottom + 1] = layout_btn
    bottom[#bottom + 1] = stats_btn
    bottom[#bottom + 1] = audio_btn
    bottom[#bottom + 1] = net_btn
    bottom[#bottom + 1] = bt_btn
    bottom[#bottom + 1] = notify_btn
    if battery_btn then bottom[#bottom + 1] = battery_btn end
    local content = stack { key = "bar-content", w_frac = 1, h_frac = 1, align = "stretch", valign = "stretch" }
    content[#content + 1] = top
    content[#content + 1] = clock_btn
    content[#content + 1] = bottom
    root[#root + 1] = content
    return wrap(root)
  end

  local root = stack { key = "bar-root", w_frac = 1, h_frac = 1, bg = bg, blur = glass, align = "stretch", valign = "stretch" }
  if rule > 0 then
    root[#root + 1] = row {
      key = "bar-rule", h = rule, w_frac = 1,
      valign = edge == "bottom" and "start" or "end",
      bg = Theme.barLine(),
    }
  end
  local left = row { key = "bar-left", gap = 2, align = "center", shrink = 1 }
  left[#left + 1] = logo
  left[#left + 1] = workspaces
  for _, b in ipairs(tray_buttons) do left[#left + 1] = b end
  local right = row { key = "bar-right", gap = 2, align = "center" }
  right[#right + 1] = layout_btn
  right[#right + 1] = stats_btn
  right[#right + 1] = audio_btn
  right[#right + 1] = net_btn
  right[#right + 1] = bt_btn
  right[#right + 1] = notify_btn
  if battery_btn then right[#right + 1] = battery_btn end
  root[#root + 1] = bar_layout {
    key = "bar-layout",
    w_frac = 1, h_frac = 1,
    pad_x = 0,
    left = left,
    center = clock_btn,
    right = right,
  }
  return wrap(root)
end

local bar_ready = state { on = true }

local function bar_anchor_for(edge)
  if edge == "top" then return { "top", "left", "right" } end
  if edge == "bottom" then return { "bottom", "left", "right" } end
  if edge == "left" then return { "left", "top", "bottom" } end
  return { "right", "top", "bottom" }
end

local bar_edge = Theme.barEdge()
local bar_vertical = Theme.barVertical()
local bar_thickness = Theme.barThickness()
local bar_anchor = bar_anchor_for(bar_edge)

local bar_window = window {
  name = "bar",
  each = "monitor",
  anchor = bar_anchor,
  width = bar_vertical and bar_thickness or nil,
  height = (not bar_vertical) and bar_thickness or nil,
  reserve = true,
  namespace = "tanjun-bar",
  layer = "top",
  visible = function() return bar_ready.on end,
  view = bar_view,
}

Popouts = require("popouts")

-- The bar's anchor and thickness are part of its layer surface, so applying a
-- new edge means reopening it with the new spec instead of only redrawing the
-- view. State of other overlays is kept.
watch(function() return Theme.barEdge() end, function(edge)
  bar_window.anchor = bar_anchor_for(edge)
  local vertical = edge == "left" or edge == "right"
  local thick = Theme.barThickness()
  bar_window.width = vertical and thick or nil
  bar_window.height = (not vertical) and thick or nil
  bar_ready.on = false
  timer(30, function() bar_ready.on = true end)
end)

overlay {
  name = "bar-drag",
  each = "monitor",
  visible = function(monitor) return Ui.barDragging and Drag.monitor == monitor.name end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  click_through = true,
  reserve = -1,
  namespace = "tanjun-bar-drag",
  view = function(monitor)
    local c = Theme.colors()
    local edge = (Ui.barDragEdge ~= "" and Ui.barDragEdge) or Theme.barEdge()
    local vertical = edge == "left" or edge == "right"
    local thick = Theme.barThickness()
    local mw = tonumber(monitor and monitor.width) or 1920
    local mh = tonumber(monitor and monitor.height) or 1080
    local gw = vertical and thick or math.min(260, mw * 0.45)
    local gh = vertical and math.min(260, mh * 0.45) or thick
    local gx = clamp(Ui.barDragX, gw / 2 + 14, mw - gw / 2 - 14)
    local gy = clamp(Ui.barDragY, gh / 2 + 14, mh - gh / 2 - 14)
    local root = stack { key = "bar-drag-view", w_frac = 1, h_frac = 1, align = "start", valign = "start" }
    root[#root + 1] = row {
      key = "bar-drag-band",
      x = edge == "right" and (mw - thick) or 0,
      y = edge == "bottom" and (mh - thick) or 0,
      w = vertical and thick or mw,
      h = vertical and mh or thick,
      bg = Theme.wash(c.accent, 0.10),
    }
    root[#root + 1] = row {
      key = "bar-drag-line",
      x = edge == "right" and (mw - 2) or 0,
      y = edge == "bottom" and (mh - 2) or 0,
      w = vertical and 2 or mw,
      h = vertical and mh or 2,
      bg = c.accent,
    }
    root[#root + 1] = stack {
      key = "bar-drag-ghost",
      x = gx - gw / 2,
      y = gy - gh / 2,
      w = gw, h = gh,
      bg = c.bg,
      border = c.accent,
      border_width = 1,
      radius = Theme.radius,
      align = "center", justify = "center",
      text { Theme.tan or "•", font = Theme.fontSeal(), size = 18, color = c.accent, text_align = "center" },
    }
    return root
  end,
}

return { view = bar_view, unread = unread, hover_enter = hover_enter, hover_leave = hover_leave }
