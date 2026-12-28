-- Overview: every workspace on the active monitor as desks of live window cards.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Compositor = require("compositor")

local HEADER_H, CARD_W, CARD_H, GAP = 26, 280, 176, 10

local function filterFor(list, monitorName)
  local focused = ""
  if type(Compositor.focusedOutput) == "function" then
    focused = tostring(Compositor.focusedOutput() or "")
  end
  local out = {}
  for _, w in ipairs(list) do
    if w then
      local o = w.output
      local include
      if o == nil or o == "" then
        include = true
      else
        include = tostring(o) == tostring(monitorName)
      end
      if include then out[#out + 1] = w end
    end
  end
  return out
end

local function listFor(monitorName)
  local all = {}
  if type(Compositor.overviewWindows) == "function" then
    all = Compositor.overviewWindows() or {}
  end
  local out = filterFor(all, monitorName)
  table.sort(out, function(a, b)
    local wa, wb = tonumber(a.workspace) or 99, tonumber(b.workspace) or 99
    if wa ~= wb then return wa < wb end
    return tostring(a.id or "") < tostring(b.id or "")
  end)
  return out
end

local function deskIds(windows)
  local out, seen = {}, {}
  local function add(raw)
    local id = tonumber(raw)
    if not id then return end
    id = math.floor(id)
    if id >= 1 and id <= 10 and not seen[id] then
      seen[id] = true
      out[#out + 1] = id
    end
  end
  if type(Compositor.deskList) == "function" then
    local ok, list = pcall(Compositor.deskList)
    if ok and type(list) == "table" then
      for _, item in ipairs(list) do
        if type(item) == "table" then
          add(item.id or item.index or item.desk or item.workspace or item[1])
        else
          add(item)
        end
      end
    end
  end
  for _, w in ipairs(windows or {}) do
    add(w.workspace)
  end
  if #out == 0 then
    add(1)
    add(2)
    add(3)
  end
  table.sort(out)
  return out
end

local function activeMonitor()
  return Ui.overviewMonitor or ""
end

local S = state { index = 1 }
local O = {}

local winWatch = nil
local wasOpen = false

local function publish()
  if not Ui.overview then return end
  local list = listFor(activeMonitor())
  local n = #list
  if n == 0 then
    Ui.overviewCount = 0
    Ui.overviewPick = ""
    return
  end
  if S.index < 1 then S.index = 1 end
  if S.index > n then S.index = n end
  local w = list[S.index]
  Ui.overviewPick = w and tostring(w.id or "") or ""
  Ui.overviewCount = n
end

local function clampIndex(list)
  local n = #list
  if n == 0 then
    if S.index ~= 1 then S.index = 1 end
    return
  end
  local at = tonumber(S.index) or 1
  if at < 1 then at = 1 elseif at > n then at = n end
  if at ~= S.index then S.index = at end
end

-- Overview opens on the active window and immediately steps to the next one,
-- so one tap of Super+Tab switches windows; a lone window stays selected.
local function initialPick(list)
  local n = #list
  if n == 0 then
    S.index = 1
    return
  end
  local at = 1
  for i, w in ipairs(list) do
    if w.focused then at = i; break end
  end
  if n > 1 then at = (at % n) + 1 end
  S.index = at
end

local function activateWindow(w, index)
  if not w then Ui.closeMenus(); return end
  if index then S.index = index end
  picked = true
  local ws = tonumber(w.workspace)
  local id = w.id
  Ui.closeMenus()
  timer(40, function()
    if ws and ws > 0 and type(Compositor.activateWorkspace) == "function" then
      Compositor.activateWorkspace(ws)
    end
    if id ~= nil and id ~= "" and type(Compositor.focusWindow) == "function" then
      Compositor.focusWindow(id)
    end
  end)
end

local function goDesk(id)
  local ws = tonumber(id)
  if not ws then return end
  picked = true
  Ui.closeMenus()
  timer(40, function()
    if type(Compositor.activateWorkspace) == "function" then
      Compositor.activateWorkspace(ws)
    end
  end)
end

local function activateCurrent()
  if not Ui.overview then return end
  local list = listFor(activeMonitor())
  local n = #list
  if n == 0 then Ui.closeMenus(); return end
  local at = math.max(1, math.min(n, S.index))
  activateWindow(list[at], at)
end

function O.confirm()
  activateCurrent()
end

function O.move(delta)
  if not Ui.overview then return end
  local list = listFor(activeMonitor())
  local n = #list
  if n == 0 then return end
  local step = tonumber(delta) or 1
  local at = math.max(1, math.min(n, S.index))
  S.index = ((at - 1 + step) % n) + 1
  publish()
end

function O.select(index)
  if not Ui.overview then return end
  local list = listFor(activeMonitor())
  local n = #list
  if n == 0 then return end
  local at = tonumber(index) or 1
  if at < 1 then at = 1 elseif at > n then at = n end
  if S.index ~= at then S.index = at end
  publish()
end

function O.goDesk(id)
  if not Ui.overview then return end
  goDesk(id)
end

setmetatable(O, {
  __index = function(_, k)
    if k == "index" then return S.index end
    return nil
  end,
  __newindex = function(_, k, v)
    if k == "index" then S.index = v else rawset(O, k, v) end
  end,
})

local function stopWinWatch()
  if winWatch then
    winWatch.stop()
    winWatch = nil
  end
end

local function startWinWatch()
  stopWinWatch()
  if type(Compositor.refreshWindows) == "function" then pcall(Compositor.refreshWindows) end
  winWatch = watch(function()
    return listFor(activeMonitor())
  end, function(list)
    if not Ui.overview then return end
    clampIndex(list or listFor(activeMonitor()))
    publish()
  end)
  local list = listFor(activeMonitor())
  initialPick(list)
  publish()
end

watch(function()
  return { open = Ui.overview == true, monitor = Ui.overviewMonitor or "" }
end, function(now)
  if now.open then
    wasOpen = true
    S.index = 1
    startWinWatch()
  else
    if wasOpen or Ui.overviewPick ~= "" or Ui.overviewCount ~= 0 then
      stopWinWatch()
      Ui.overviewPick = ""
      Ui.overviewCount = 0
    end
    wasOpen = false
    S.index = 1
  end
end)

watch(function() return S.index end, function()
  if Ui.overview then publish() end
end)

-- UiMode.overviewNudge: toggleOverview while open steps the pick forward.
watch(function() return Ui.overviewNudge end, function()
  if Ui.overview then O.move(1) end
end)

-- UiMode.overviewCommit: confirmOverview activates the picked window.
watch(function() return Ui.overviewCommit end, function()
  if Ui.overview then activateCurrent() end
end)

local function previewArea(w, c)
  local area = stack {
    w = CARD_W - 10,
    h = 138,
    bg = c.bg,
    radius = Theme.radius,
    clip = true,
    align = "center",
    text { "…", size = 18, font = Theme.fontUi(), color = c.fgSub },
  }
  if w.id ~= nil and w.id ~= "" then
    area[#area + 1] = preview {
      key = "overview-preview:" .. tostring(w.id),
      window = w.id,
      w = CARD_W - 10,
      h = 138,
      radius = Theme.radius,
      fit = "cover",
    }
  end
  return area
end

overlay {
  name = "overview",
  each = "monitor",
  visible = function(monitor)
    return Ui.overview and Ui.overviewMonitor == monitor.name
  end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-overview",
  on_key = function(key)
    if not Ui.overview then return end
    if key == "Escape" then
      Ui.closeMenus()
    elseif key == "Tab" or key == "Right" or key == "Down" or key == "j" or key == "l"
        or key == "J" or key == "L" then
      O.move(1)
    elseif key == "shift+Tab" or key == "Left" or key == "Up" or key == "k" or key == "h"
        or key == "K" or key == "H" then
      O.move(-1)
    elseif key == "Return" or key == "KP_Enter" or key == "space" then
      activateCurrent()
    elseif key == "0" then
      goDesk(10)
    elseif key and #key == 1 and key >= "1" and key <= "9" then
      goDesk(tonumber(key))
    end
  end,
  view = function(monitor)
    local c = Theme.colors()
    local monitorName = monitor.name or ""
    local windows = listFor(monitorName)
    local n = #windows
    local idx = n > 0 and math.max(1, math.min(n, O.index or 1)) or 0
    local selectedWindow = idx > 0 and windows[idx] or nil
    local selectedDesk = selectedWindow and tonumber(selectedWindow.workspace) or nil
    local desks = deskIds(windows)

    local byDesk = {}
    for i, w in ipairs(windows) do
      local d = tonumber(w.workspace) or 0
      if not byDesk[d] then byDesk[d] = {} end
      byDesk[d][#byDesk[d] + 1] = { w = w, index = i }
    end

    local stageW = math.max(200, monitor.width - 56)
    local stageH = math.max(140, monitor.height - 56)
    local maxCols = math.max(1, math.floor((stageW + GAP) / (CARD_W + GAP)))

    local deskNodes = {}
    local revealY, revealH = -1, 0
    local y = 0
    for _, deskId in ipairs(desks) do
      local items = byDesk[deskId] or {}
      local selectedHere = selectedDesk == deskId
      local cols = #items == 0 and 1 or math.min(#items, maxCols)
      local groupW = #items == 0 and 160 or cols * (CARD_W + GAP) - GAP

      local header = row {
        w = groupW,
        h = HEADER_H,
        align = "center",
        justify = "center",
        button {
          key = "overview-desk-" .. deskId,
          text = tostring(deskId),
          h = HEADER_H,
          pad_x = 10,
          radius = Theme.radius,
          bg = selectedHere and Theme.hot() or "transparent",
          hover_bg = Theme.hot(),
          color = selectedHere and c.accent or c.fgSub,
          size = Theme.typeTitle(),
          font = Theme.fontUi(),
          on_click = function() goDesk(deskId) end,
        },
      }

      local cards = row { w = groupW, wrap = true, gap = GAP }
      if #items == 0 then
        cards[#cards + 1] = stack {
          key = "overview-empty:" .. deskId,
          w = 160,
          h = 100,
          bg = "transparent",
          hover_bg = Theme.hotSoft(),
          border = Theme.hairline(),
          border_width = 1,
          radius = Theme.radius,
          cursor = "pointer",
          animate = Motion.fast,
          on_click = function() goDesk(deskId) end,
        }
      else
        for _, it in ipairs(items) do
          local w = it.w
          local i = it.index
          local selected = i == idx
          local title = tostring(w.title or "")
          if title == "" then title = tostring(w.app or "") end
          if title == "" then title = "window" end
          cards[#cards + 1] = stack {
            key = "overview-card:" .. tostring(w.id or i),
            w = CARD_W,
            h = CARD_H,
            bg = selected and Theme.hot() or c.surface,
            hover_bg = Theme.hot(),
            border = selected and c.accent or Theme.hairline(),
            border_width = 1,
            radius = Theme.radius,
            clip = true,
            cursor = "pointer",
            animate = Motion.fast,
            ease = Motion.easeOut,
            on_click = function() activateWindow(w, i) end,
            on_hover = function(inside)
              if inside and Ui.overview then O.select(i) end
            end,
            col {
              w = CARD_W,
              h = CARD_H,
              pad = 5,
              gap = 6,
              previewArea(w, c),
              text {
                title,
                size = math.max(11, Theme.typeCaption()),
                font = Theme.fontFor(title),
                color = selected and c.accent or c.fg,
                lines = 1, elide = true, w = CARD_W - 10,
              },
            },
            selected and Theme.pip() and row { w = 2, h = CARD_H - 10, bg = c.accent } or nil,
          }
        end
      end

      local rows = #items == 0 and 0 or math.ceil(#items / cols)
      local areaH = #items == 0 and 100 or (rows * CARD_H + (rows - 1) * GAP)
      local deskH = HEADER_H + 8 + areaH
      if selectedDesk == deskId then
        revealY, revealH = y, deskH
      end
      y = y + deskH + 22

      deskNodes[#deskNodes + 1] = col {
        key = "overview-desk:" .. deskId,
        w = groupW,
        gap = 8,
        align = "start",
        header,
        cards,
      }
    end

    local stage = scroll {
      key = "overview-scroll",
      w = stageW,
      h = stageH,
      gap = 22,
      reveal = { revealY, revealH },
      on_click = function() end,
      animate = Motion.peek,
      ease = Motion.enterEase,
      enter = { opacity = 0, y = Motion.panelY },
    }
    for _, node in ipairs(deskNodes) do stage[#stage + 1] = node end

    return stack {
      w_frac = 1,
      h_frac = 1,
      align = "center",
      bg = Theme.alpha(c.bg, 0.62),
      on_click = function() Ui.closeMenus() end,
      animate = Motion.peek,
      ease = Motion.enterEase,
      enter = { opacity = 0 },
      stage,
    }
  end,
}

return O
