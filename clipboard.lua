-- Clipboard history overlay: the last 40 clips, with thumbnails for images.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local function trim(s)
  s = tostring(s or "")
  return (s:match("^%s*(.-)%s*$"))
end

local function scriptPath(name)
  local root = Config.paths.config or Config.paths.shellDir or ""
  return root .. "/scripts/" .. name
end

local function splitLine(line)
  local s = tostring(line or "")
  local id, preview = s:match("^([^\t]*)\t(.*)$")
  if not id then return "", s end
  return (id:gsub("[^%d]", "")), preview
end

local function isPic(preview)
  return tostring(preview or ""):match("^%[%[%s*[Bb][Ii][Nn][Aa][Rr][Yy]") ~= nil
end

local S = state { rows = {}, index = 1, thumbs = {}, loaded = false }

local gen = 0
local decoding = {}

local function decodeRow(row)
  if not row or not row.pic then return end
  local id = row.id
  if id == "" or decoding[id] or S.thumbs[id] then return end
  local myGen = gen
  local flags = decoding
  flags[id] = true
  local job = spawn {
    cmd = { "bash", scriptPath("clip-decode.sh") },
    stdin = true,
    on_exit = function(out, code)
      flags[id] = nil
      if myGen ~= gen or code ~= 0 then return end
      local path = trim(out or "")
      if path == "" then return end
      local nextThumbs = {}
      for k, v in pairs(S.thumbs) do nextThumbs[k] = v end
      nextThumbs[id] = path
      S.thumbs = nextThumbs
    end,
  }
  job:write(id .. "\n")
  job:close()
end

local function load()
  gen = gen + 1
  local my = gen
  decoding = {}
  S.rows = {}
  S.index = 1
  S.thumbs = {}
  S.loaded = false
  exec({ "bash", scriptPath("clip-decode.sh"), "--gc" })
  exec({ "cliphist", "list" }, function(out)
    if my ~= gen then return end
    local rows = {}
    for line in tostring(out or ""):gmatch("[^\r\n]+") do
      if #rows >= 40 then break end
      local id, preview = splitLine(line)
      if id ~= "" then
        rows[#rows + 1] = {
          key = "clip:" .. id .. ":" .. tostring(#rows + 1),
          id = id,
          text = preview,
          pic = isPic(preview),
          line = line,
        }
      end
    end
    S.rows = rows
    S.index = 1
    S.loaded = true
    if rows[1] and rows[1].pic then decodeRow(rows[1]) end
  end)
end

watch(function()
  return { open = Ui.clipboard == true, monitor = Ui.clipboardMonitor or "" }
end, function(now)
  if now.open then
    load()
  else
    gen = gen + 1
  end
end)

watch(function() return S.index end, function(i)
  local row = S.rows[i]
  if row and row.pic then decodeRow(row) end
end)

local function move(dir)
  local rows = S.rows
  local n = #rows
  if n == 0 then return end
  local i = S.index
  if i < 1 or i > n then i = 1 end
  i = ((i - 1 + dir) % n) + 1
  S.index = i
  decodeRow(rows[i])
end

local function copyRow(row)
  if not row or row.id == "" then return end
  -- Only the row id goes on argv; the content travels through cliphist and wl-copy.
  exec({ "bash", "-c", 'cliphist decode "$1" | wl-copy', "_", row.id })
  Ui.closeMenus()
end

local function rowHeight(item)
  return item.pic and 76 or 36
end

overlay {
  name = "clipboard",
  each = "monitor",
  visible = function(monitor)
    return Ui.clipboard and Ui.clipboardMonitor == monitor.name
  end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-clipboard",
  on_key = function(key)
    if key == "Escape" then
      Ui.closeMenus()
    elseif key == "Down" then
      move(1)
    elseif key == "Up" then
      move(-1)
    elseif key == "Return" or key == "KP_Enter" then
      local row = S.rows[S.index]
      if row then copyRow(row) end
    end
  end,
  view = function(monitor)
    local c = Theme.colors()
    local rows = S.rows
    local n = #rows
    local idx = n > 0 and math.max(1, math.min(n, S.index or 1)) or 0
    local thumbs = S.thumbs
    local loaded = S.loaded
    local cardW = math.min(560, math.max(260, monitor.width - 32))
    local cardH = math.min(440, math.max(180, monitor.height - 32))
    local innerW = cardW - 24

    local body
    if n == 0 then
      body = row {
        h = math.max(40, cardH - 24),
        align = "center",
        justify = "center",
        text {
          loaded and "no clipboard history" or "…",
          size = Theme.typeBody(), font = Theme.fontUi(), color = c.fgSub,
        },
      }
    else
      body = list {
        items = rows,
        row = rowHeight,
        h = math.max(40, cardH - 24),
        w = innerW,
        gap = 4,
        selected = idx,
        render = function(item, i)
          local selected = i == idx
          local pic = item.pic
          local maxw = innerW - 12 - (pic and 72 or 0)
          if maxw < 40 then maxw = 40 end
          local content = row {
            h = pic and 76 or 36,
            pad_x = 6,
            gap = 8,
            align = "center",
          }
          if pic then
            local path = thumbs[item.id]
            if path then
              content[#content + 1] = image {
                src = path, w = 64, h = 64, fit = "cover", radius = Theme.radius, clip = true,
              }
            else
              content[#content + 1] = row {
                w = 64, h = 64,
                radius = Theme.radius,
                bg = c.surface,
                align = "center",
                justify = "center",
                text { "…", size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub },
              }
            end
          end
          content[#content + 1] = text {
            pic and "image" or item.text,
            size = Theme.typeBody(),
            font = Theme.fontFor(pic and "image" or item.text),
            color = pic and c.fgSub or c.fg,
            lines = 1, elide = true, max_w = maxw,
          }
          return stack {
            key = item.key,
            h = pic and 76 or 36,
            bg = selected and c.surfaceHover or nil,
            hover_bg = c.surfaceHover,
            radius = Theme.radius,
            cursor = "pointer",
            animate = Motion.fast,
            on_click = function()
              S.index = i
              copyRow(item)
            end,
            selected and row { w = 1, h = pic and 66 or 26, bg = c.accent } or nil,
            content,
          }
        end,
      }
    end

    local cardBg = Theme.glass() and Theme.glassSurface() or c.bg
    local card = col {
      key = "clipboard-card",
      w = cardW,
      h = cardH,
      pad = 12,
      bg = cardBg,
      blur = Theme.glass(),
      border = Theme.popBorder(),
      border_width = 1,
      radius = Theme.radius,
      shadow = { y = 8, blur = 24, color = "#00000080" },
      animate = Motion.panel,
      ease = Motion.enterEase,
      enter = { opacity = 0, y = Motion.panelY },
      on_click = function() end,
      body,
    }
    return stack {
      w_frac = 1,
      h_frac = 1,
      align = "center",
      bg = Theme.alpha(c.bg, 0.55),
      on_click = function() Ui.closeMenus() end,
      animate = Motion.peek,
      ease = Motion.enterEase,
      enter = { opacity = 0 },
      card,
    }
  end,
}

return {
  toggle = function() Ui.toggleClipboard() end,
  close = function() Ui.closeMenus() end,
}
