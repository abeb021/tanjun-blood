-- Storage view: folder sizes in a two-ring chart, with drill-down and Trash.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")

local M = {}

local S = state {
  cwd = "",
  query = "",
  index = 1,
  loading = false,
  scan = nil,
  progress = 0,
  error = "",
  confirming = "",
  notice = "",
  hoverKey = "",
  hoverLabel = "",
  hoverSize = 0,
}

local home = (Config.paths and Config.paths.home) or env.HOME or "/"
local script = ((Config.paths and (Config.paths.config or Config.paths.shellDir)) or "") .. "/scripts/tanjun-storage.py"

local cache = {}
local scanToken = 0
local activeJob = nil
local noticeToken = 0

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function fmtSize(bytes)
  local n = tonumber(bytes) or 0
  if n < 0 then n = 0 end
  local units = { "TB", "GB", "MB", "KB" }
  local divs = { 1099511627776, 1073741824, 1048576, 1024 }
  for i, div in ipairs(divs) do
    if n >= div then
      return string.format("%.1f %s", n / div, units[i])
    end
  end
  return string.format("%d B", math.floor(n + 0.5))
end

local function commas(n)
  local s = tostring(math.max(0, math.floor(tonumber(n) or 0)))
  local rev = s:reverse()
  local grouped = rev:gsub("(%d%d%d)", "%1,")
  local out = grouped:reverse()
  if out:sub(1, 1) == "," then out = out:sub(2) end
  return out
end

local function withinHome(path)
  path = tostring(path or "")
  if path == home then return true end
  local prefix = home == "/" and "/" or (home .. "/")
  return path:sub(1, #prefix) == prefix
end

local function parentOf(path)
  path = tostring(path or ""):gsub("/+$", "")
  local parent = path:match("^(.*)/[^/]+$")
  if not parent or parent == "" then parent = "/" end
  return parent
end

local function folderName(path)
  if path == home then return "Home" end
  local name = tostring(path or ""):gsub("/+$", ""):match("([^/]+)$")
  return name and name ~= "" and name or "/"
end

local function prettyPath(path)
  if path == home then return "Home" end
  if withinHome(path) then return "~" .. path:sub(#home + 1) end
  return path
end

local function filteredChildren()
  local data = S.scan
  local children = (type(data) == "table" and type(data.children) == "table") and data.children or {}
  local q = trim(S.query):lower()
  if q == "" then return children end
  local out = {}
  for _, row in ipairs(children) do
    local name = tostring(row.name or ""):lower()
    if name:find(q, 1, true) then out[#out + 1] = row end
  end
  return out
end

local function selectedRow()
  local rows = filteredChildren()
  if #rows == 0 then return nil end
  local i = tonumber(S.index) or 1
  if i < 1 then i = 1 elseif i > #rows then i = #rows end
  return rows[i], i, rows
end

local function clampIndex()
  local rows = filteredChildren()
  local n = #rows
  if n == 0 then S.index = 1
  elseif (tonumber(S.index) or 1) > n then S.index = n
  elseif (tonumber(S.index) or 1) < 1 then S.index = 1 end
end

local function scan(path, force)
  path = tostring(path or home)
  local entry = cache[path]
  if not force and entry and (time.now() - entry.at) < 20 then
    if activeJob then pcall(function() activeJob:signal(15) end); activeJob = nil end
    scanToken = scanToken + 1
    S.loading = false
    S.error = ""
    S.scan = entry.data
    clampIndex()
    return
  end

  if activeJob then
    pcall(function() activeJob:signal(15) end)
    activeJob = nil
  end
  scanToken = scanToken + 1
  local token = scanToken
  S.loading = true
  S.progress = 0
  S.error = ""

  local lastDone = nil
  local function consume(line)
    if token ~= scanToken then return end
    local ok, msg = pcall(json.decode, tostring(line or ""))
    if not ok or type(msg) ~= "table" then return end
    if msg.type == "progress" then
      S.progress = tonumber(msg.items) or S.progress
    elseif msg.type == "done" then
      lastDone = msg
    end
  end

  local job
  job = spawn {
    cmd = { "python3", script, "scan", path },
    on_line = consume,
    on_exit = function(out, code, err)
      if activeJob == job then activeJob = nil end
      if token ~= scanToken then return end
      if not lastDone then
        for line in tostring(out or ""):gmatch("[^\r\n]+") do consume(line) end
      end
      S.loading = false
      if code ~= 0 or type(lastDone) ~= "table" or lastDone.ok ~= true then
        local why = type(lastDone) == "table" and tostring(lastDone.error or "") or trim(err or "")
        S.error = why ~= "" and why or ("Could not scan " .. prettyPath(path))
        return
      end
      lastDone.type = nil
      cache[path] = { data = lastDone, at = time.now() }
      if S.cwd == path then
        S.scan = lastDone
        clampIndex()
      end
    end,
  }
  activeJob = job
end

local function clearHover()
  if S.hoverKey ~= "" or S.hoverLabel ~= "" or (tonumber(S.hoverSize) or 0) ~= 0 then
    S.hoverKey = ""
    S.hoverLabel = ""
    S.hoverSize = 0
  end
end

local function setHover(hit)
  local key = hit and tostring(hit.key or "") or ""
  if S.hoverKey == key then return end
  S.hoverKey = key
  if hit then
    S.hoverLabel = tostring(hit.label or "")
    S.hoverSize = tonumber(hit.size) or 0
  else
    S.hoverLabel = ""
    S.hoverSize = 0
  end
end

local function atan2(y, x)
  if math.atan2 then return math.atan2(y, x) end
  if x > 0 then return math.atan(y / x) end
  if x < 0 then
    if y >= 0 then return math.atan(y / x) + math.pi end
    return math.atan(y / x) - math.pi
  end
  if y > 0 then return math.pi / 2 end
  if y < 0 then return -math.pi / 2 end
  return 0
end

local function hitSegment(hits, px, py, d)
  if not hits or #hits == 0 or d <= 0 then return nil end
  local cx, cy = d / 2, d / 2
  local dx, dy = px - cx, py - cy
  local dist = math.sqrt(dx * dx + dy * dy)
  local thick = d * 0.135
  local rInner = d * 0.255
  local rOuter = d * 0.415
  local outerThick = thick * 0.82
  local pad = d * 0.008
  local layer
  if dist >= rInner - thick / 2 - pad and dist <= rInner + thick / 2 + pad then
    layer = "inner"
  elseif dist >= rOuter - outerThick / 2 - pad and dist <= rOuter + outerThick / 2 + pad then
    layer = "outer"
  else
    return nil
  end
  local turns = (atan2(dx, -dy) / (2 * math.pi)) % 1
  for _, hit in ipairs(hits) do
    if hit.layer == layer and turns >= hit.from and turns <= hit.to then return hit end
  end
  local tol = 0.004
  for _, hit in ipairs(hits) do
    if hit.layer == layer then
      if (turns >= hit.from - tol and turns < hit.from) or (turns > hit.to and turns <= hit.to + tol) then
        return hit
      end
    end
  end
  return nil
end

local function go(path)
  clearHover()
  path = tostring(path or home)
  S.cwd = path
  S.query = ""
  S.index = 1
  S.confirming = ""
  S.error = ""
  local entry = cache[path]
  S.scan = entry and entry.data or nil
  scan(path, false)
end

local function clearConfirm()
  if S.confirming ~= "" then
    S.confirming = ""
    return true
  end
  return false
end

local function setNotice(text)
  S.notice = text
  noticeToken = noticeToken + 1
  local token = noticeToken
  timer(3500, function()
    if token == noticeToken then S.notice = "" end
  end)
end

local function revealPath(path)
  local parent = parentOf(path)
  exec({ "xdg-open", parent })
end

local function trashSelected()
  local row = selectedRow()
  if not row then return end
  local path = tostring(row.path or "")
  if path == "" or path == home or path == "/" then return end
  if S.confirming ~= path then
    S.confirming = path
    S.error = ""
    return
  end
  S.confirming = ""
  local name = tostring(row.name or folderName(path))
  exec({ "python3", script, "trash", path }, function(out, code)
    local ok, msg = pcall(json.decode, tostring(out or ""))
    if code == 0 and ok and type(msg) == "table" and msg.ok == true then
      cache = {}
      setNotice("Moved " .. name .. " to Trash")
      S.error = ""
      scan(S.cwd, true)
    else
      local why = ok and type(msg) == "table" and tostring(msg.error or "") or ""
      S.error = why ~= "" and why or ("Could not move " .. name .. " to Trash")
    end
  end)
end

local function activateSelected()
  local row = selectedRow()
  if not row then return end
  if row.is_dir then
    go(row.path)
  else
    revealPath(row.path)
  end
end

local function rgbToHsl(hex)
  hex = tostring(hex or "#808080"):gsub("^#", "")
  if #hex == 3 then
    hex = hex:sub(1, 1) .. hex:sub(1, 1) .. hex:sub(2, 2) .. hex:sub(2, 2) .. hex:sub(3, 3) .. hex:sub(3, 3)
  end
  local r = (tonumber(hex:sub(1, 2), 16) or 128) / 255
  local g = (tonumber(hex:sub(3, 4), 16) or 128) / 255
  local b = (tonumber(hex:sub(5, 6), 16) or 128) / 255
  local mx, mn = math.max(r, g, b), math.min(r, g, b)
  local l = (mx + mn) / 2
  local h, s = 0, 0
  if mx ~= mn then
    local d = mx - mn
    s = l > 0.5 and d / (2 - mx - mn) or d / (mx + mn)
    if mx == r then h = (g - b) / d + (g < b and 6 or 0)
    elseif mx == g then h = (b - r) / d + 2
    else h = (r - g) / d + 4 end
    h = h * 60
  end
  return h, s, l
end

local function hue2rgb(p, q, t)
  if t < 0 then t = t + 1 end
  if t > 1 then t = t - 1 end
  if t < 1 / 6 then return p + (q - p) * 6 * t end
  if t < 1 / 2 then return q end
  if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
  return p
end

local function hslHex(h, s, l)
  h = ((tonumber(h) or 0) % 360) / 360
  s = math.max(0, math.min(1, tonumber(s) or 0))
  l = math.max(0, math.min(1, tonumber(l) or 0))
  local r, g, b
  if s == 0 then
    r, g, b = l, l, l
  else
    local q = l < 0.5 and l * (1 + s) or l + s - l * s
    local p = 2 * l - q
    r = hue2rgb(p, q, h + 1 / 3)
    g = hue2rgb(p, q, h)
    b = hue2rgb(p, q, h - 1 / 3)
  end
  local function c(v)
    local n = math.floor(math.max(0, math.min(1, v)) * 255 + 0.5)
    return string.format("%02x", n)
  end
  return "#" .. c(r) .. c(g) .. c(b)
end

local function chartPalette(n, accent)
  local h, s = rgbToHsl(accent)
  local baseHue = (s or 0) < 0.12 and 220 or h
  local baseSat = math.max(0.42, math.min(0.60, (s or 0) < 0.12 and 0.50 or s))
  local offsets = { 0, -28, -72, -138, -184, -246, -290, -318, -342 }
  local out = {}
  for i = 1, n do
    local off = offsets[((i - 1) % #offsets) + 1]
    local cycle = math.floor((i - 1) / #offsets)
    local light = 0.59 + ((i % 2 == 0) and 0.055 or 0) - cycle * 0.05
    if light < 0.42 then light = 0.42 end
    out[i] = hslHex(baseHue + off, baseSat, light)
  end
  return out
end

local function buildDraw(rows, colors, total, d, c, selectedName, hoverKey)
  local draw, hits = {}, {}
  if d <= 0 or #rows == 0 or total <= 0 then return draw, hits end
  local cx, cy = d / 2, d / 2
  local thick = d * 0.135
  local rInner = d * 0.255
  local rOuter = d * 0.415
  local outerThick = thick * 0.82
  local track = Theme.alpha(c.fg, 0.05)
  draw[#draw + 1] = { "arc", cx, cy, rInner, 0, 1, track, thick }
  draw[#draw + 1] = { "arc", cx, cy, rOuter, 0, 1, track, outerThick }

  local n = #rows
  local gap = n > 1 and math.min(0.007, 0.085 / n) or 0
  local span = 1 - gap * n
  local cursor = gap / 2
  for i, item in ipairs(rows) do
    local name = tostring(item.name or "?")
    local frac = math.max(0, math.min(1, (tonumber(item.size) or 0) / total))
    local len = frac * span
    local a0, a1 = cursor, cursor + len
    local from, to = a0 + gap / 2, a1 - gap / 2
    if len > gap and to > from then
      local baseColor = colors[i] or c.accent
      local innerKey = "inner:" .. i
      local innerHover = hoverKey == innerKey
      local outerParentHover = hoverKey:match("^outer:" .. i .. ":") ~= nil
      local innerColor = baseColor
      if selectedName ~= nil and name == selectedName then innerColor = Theme.lighten(baseColor, 0.07) end
      if outerParentHover and not innerHover then innerColor = Theme.lighten(baseColor, 0.08) end
      if innerHover then innerColor = Theme.lighten(baseColor, 0.22) end
      draw[#draw + 1] = { "arc", cx, cy, rInner, from, to, innerColor, thick }
      hits[#hits + 1] = {
        layer = "inner", key = innerKey, index = i, row = item, rowName = name,
        from = from, to = to, label = name, size = tonumber(item.size) or 0,
      }

      local subs = type(item.children) == "table" and item.children or {}
      local picked, pickedSum = {}, 0
      local maxSubs = 5
      for j = 1, math.min(#subs, maxSubs) do
        picked[#picked + 1] = subs[j]
        pickedSum = pickedSum + (tonumber(subs[j].size) or 0)
      end
      local rowSize = tonumber(item.size) or 0
      if rowSize - pickedSum > rowSize * 0.001 and #picked > 0 then
        picked[#picked + 1] = { size = math.max(0, rowSize - pickedSum), rest = true }
      end
      if #picked == 0 then
        picked[1] = { size = rowSize, rest = true }
      end
      local denom = 0
      for _, sub in ipairs(picked) do denom = denom + (tonumber(sub.size) or 0) end
      if denom <= 0 then denom = 1 end

      local oLen = to - from
      local oGap = n > 1 and math.min(0.003, 0.04 / n) or 0
      local cur = from
      for j, sub in ipairs(picked) do
        local sl = oLen * ((tonumber(sub.size) or 0) / denom)
        if sl > 0 then
          local sg = (#picked > 1) and oGap * 0.5 or 0
          local sf = cur + (j > 1 and sg or 0)
          local st = cur + sl - (j < #picked and sg or 0)
          if st > sf then
            local outerKey = "outer:" .. i .. ":" .. j
            local shade = Theme.lighten(baseColor, 0.08 + ((j - 1) % 4) * 0.075)
            if hoverKey == outerKey then
              shade = Theme.lighten(shade, 0.18)
            elseif selectedName ~= nil and name == selectedName then
              shade = Theme.lighten(shade, 0.04)
            end
            draw[#draw + 1] = { "arc", cx, cy, rOuter, sf, st, shade, outerThick }
            local subName = type(sub.name) == "string" and sub.name or nil
            local rest = sub.rest == true or subName == nil
            local label = subName and (name .. " / " .. subName) or name
            hits[#hits + 1] = {
              layer = "outer", key = outerKey, index = i, row = item, rowName = name,
              sub = sub, rest = rest, from = sf, to = st,
              label = label, size = tonumber(sub.size) or rowSize,
            }
          end
        end
        cur = cur + sl
      end
    end
    cursor = cursor + len + gap
  end
  return draw, hits
end

local function keycap(label)
  local c = Theme.colors()
  return row {
    h = 20, pad_x = 6, align = "center", justify = "center",
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
    text { label, size = math.max(9, Theme.typeCaption() - 1), font = Theme.fontUi(), color = c.fgSub, lines = 1 },
  }
end

local function hint(label, keys, on_click)
  local c = Theme.colors()
  local parts = { gap = 5, align = "center" }
  parts[#parts + 1] = text { label, size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1 }
  for _, k in ipairs(keys) do parts[#parts + 1] = keycap(k) end
  local node = row(parts)
  if on_click then
    return button {
      h = 24, pad_x = 4, bg = "transparent", hover_bg = Theme.hot(),
      radius = Theme.radius, cursor = "pointer", on_click = on_click, node,
    }
  end
  return node
end

local function renderEmpty(c, width, height, textValue)
  return col {
    w = width, h = height, align = "center", justify = "center", gap = 10,
    spinner { size = 20, color = c.accent },
    text { textValue, size = Theme.typeBody(), font = Theme.fontUi(), color = c.fgSub },
  }
end

local function rescan()
  cache[S.cwd] = nil
  clearHover()
  scan(S.cwd, true)
end

local function revealSelected()
  local row = selectedRow()
  if not row then return end
  revealPath(row.path)
end

local function renderBody(opts)
  opts = opts or {}
  local width = math.max(260, tonumber(opts.width) or 600)
  local height = math.max(180, tonumber(opts.height) or 400)
  local c = Theme.colors()
  local caption = Theme.typeCaption()
  local body = Theme.typeBody()

  local data = S.scan
  local rows = filteredChildren()
  local n = #rows
  local idx = n > 0 and math.max(1, math.min(n, tonumber(S.index) or 1)) or 0
  local selected = idx > 0 and rows[idx] or nil
  local loading = S.loading == true

  local headerH = 26
  local footerH = 26
  local gap = Theme.gap
  local mainH = math.max(150, height - headerH - footerH - gap * 2)

  local headerTitle = prettyPath(S.cwd)
  local header = row {
    h = headerH, align = "center", gap = 8,
    text {
      data and tostring(data.name or folderName(S.cwd)) or "Home",
      size = Theme.typeTitle() + 2, weight = 600,
      font = Theme.fontFor(headerTitle),
      color = c.fg, lines = 1, elide = true, shrink = 1,
    },
    headerTitle ~= folderName(S.cwd) and text {
      headerTitle, size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1, elide = true, shrink = 1, max_w = math.floor(width * 0.38),
    } or nil,
    spacer(),
    button {
      key = "storage-rescan",
      h = 22, pad_x = 8, radius = Theme.radius, animate = Motion.fast,
      bg = "transparent", hover_bg = Theme.hot(),
      border = Theme.hairline(), border_width = 1,
      on_click = function() rescan() end,
      text { "rescan", size = math.max(9, caption - 1), font = Theme.fontUi(), color = c.fgSub },
    },
  }

  local splitW = width
  local leftW = math.max(180, math.floor((splitW - gap) * 0.48))
  local rightW = math.max(160, splitW - leftW - gap)

  local allChildren = type(data) == "table" and type(data.children) == "table" and data.children or {}
  local colors = chartPalette(#allChildren + 1, c.accent)
  local colorByName = {}
  for i, child in ipairs(allChildren) do colorByName[child.name] = colors[i] end

  local listNode
  if n == 0 then
    listNode = col {
      w = leftW, h = mainH, align = "center", justify = "center",
      text {
        data and (trim(S.query) ~= "" and "No matching files or folders" or "This folder is empty") or (loading and "Scanning…" or "Nothing scanned yet"),
        size = body, font = Theme.fontUi(), color = c.fgSub,
      },
    }
  else
    listNode = list {
      items = rows,
      row = 42,
      h = mainH,
      w = leftW,
      gap = 3,
      selected = idx,
      render = function(item, i)
        local active = i == idx
        local color = colorByName[item.name] or c.accent
        local pending = S.confirming ~= "" and S.confirming == item.path
        return stack {
          key = tostring(item.path or item.name or i),
          h = 42,
          bg = active and c.surfaceHover or nil,
          hover_bg = c.surfaceHover,
          radius = Theme.radius,
          cursor = "pointer",
          animate = Motion.fast,
          ease = Motion.enterEase,
          enter = { opacity = 0, x = -8 },
          exit = { opacity = 0, x = -8 },
          on_click = function()
            if active then
              if item.is_dir then
                S.index = i
                go(item.path)
              else
                S.index = i
                revealPath(item.path)
              end
            else
              S.index = i
              S.confirming = ""
            end
          end,
          active and row { w = 1, h = 24, bg = pending and c.critical or c.accent, animate = Motion.fast } or nil,
          row {
            h = 42, pad_x = 10, gap = 10, align = "center", w_frac = 1,
            row { w = 9, h = 9, radius = 5, bg = color, animate = Motion.fast },
            text {
              tostring(item.name or "?"),
              size = body, font = Theme.fontFor(tostring(item.name or "")),
              color = active and c.fg or c.fg, lines = 1, elide = true, grow = 1, shrink = 1,
            },
            text {
              fmtSize(item.size),
              size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1, tnum = true,
            },
            item.is_dir and text {
              "›", size = body, font = Theme.fontUi(), color = c.fgSub, lines = 1,
            } or spacer(6),
          },
        }
      end,
    }
  end

  local total = data and tonumber(data.total) or 0
  local chartD = math.max(120, math.min(rightW - 8, mainH - 34, 380))
  if data then chartD = math.max(120, math.min(chartD, rightW - 8)) end

  local chart
  if data then
    local selectedName = selected and tostring(selected.name or "") or nil
    local draw, hits = buildDraw(allChildren, colors, total, chartD, c, selectedName, S.hoverKey or "")

    local function handleChartHit(hit)
      if not hit then return end
      S.confirming = ""
      if hit.layer == "outer" and hit.sub and not hit.rest and hit.sub.is_dir and hit.sub.path then
        S.query = ""
        clearHover()
        go(hit.sub.path)
        return
      end
      local item = hit.row
      local wasSelected = trim(S.query) == "" and (tonumber(S.index) or 1) == hit.index
      S.query = ""
      S.index = hit.index
      clearHover()
      if wasSelected and item then
        if item.is_dir then
          go(item.path)
        else
          revealPath(item.path)
        end
      end
    end

    local centerSize = math.max(12, math.floor(chartD * 0.070 + 0.5))
    local subSize = math.max(9, math.floor(chartD * 0.034 + 0.5))
    local captionText = commas(data.items) .. " items"
    local captionColor = c.fgSub
    if S.hoverLabel ~= "" then
      captionText = S.hoverLabel
      if (tonumber(S.hoverSize) or 0) > 0 then
        captionText = captionText .. "  ·  " .. fmtSize(S.hoverSize)
      end
      captionColor = c.accent
    end
    local chartCursor = S.hoverKey ~= "" and "pointer" or "default"
    chart = col {
      key = "storage-chart:" .. tostring(S.cwd),
      w = rightW, h = mainH, align = "center", justify = "center", gap = 6,
      animate = Motion.panel,
      ease = Motion.enterEase,
      enter = { opacity = 0, x = 12 },
      exit = { opacity = 0, x = -12 },
      stack {
        w = chartD, h = chartD, align = "center", justify = "center",
        cursor = chartCursor,
        on_click = function(x, y)
          local hit = hitSegment(hits, x, y, chartD)
          handleChartHit(hit)
        end,
        on_move = function(nx, ny)
          local hit = hitSegment(hits, nx * chartD, ny * chartD, chartD)
          setHover(hit)
        end,
        on_hover = function(inside)
          if not inside then setHover(nil) end
        end,
        canvas { w = chartD, h = chartD, draw = draw, cursor = chartCursor },
        col {
          gap = 1, align = "center", justify = "center",
          text {
            fmtSize(total), size = centerSize, weight = 600,
            font = Theme.fontUi(), color = c.fg, lines = 1, tnum = true,
          },
          text {
            tostring(data.name or folderName(S.cwd)), size = subSize,
            font = Theme.fontFor(tostring(data.name or "")), color = c.fgSub, lines = 1,
          },
        },
      },
      text {
        captionText, size = caption, font = Theme.fontUi(), color = captionColor,
        lines = 1, tnum = true, animate = Motion.fast, elide = true, max_w = rightW,
      },
    }
  elseif loading then
    chart = renderEmpty(c, rightW, mainH, "Scanning " .. prettyPath(S.cwd) .. "…")
  else
    chart = renderEmpty(c, rightW, mainH, S.error ~= "" and S.error or "No scan data")
  end

  local main = row {
    h = mainH, gap = gap, align = "start",
    listNode,
    chart,
  }

  local footer
  if S.confirming ~= "" then
    local rowSel = selectedRow()
    local name = rowSel and tostring(rowSel.name or "") or folderName(S.confirming)
    footer = row {
      h = footerH, align = "center", gap = 8,
      text {
        "Move '" .. name .. "' to Trash?", size = caption, font = Theme.fontUi(),
        color = c.critical, lines = 1, elide = true, grow = 1, shrink = 1,
      },
      hint("confirm", { "Enter" }, function() trashSelected() end),
      hint("cancel", { "Esc" }, function()
        S.confirming = ""
      end),
    }
  else
    local status, statusColor
    if S.error ~= "" then
      status, statusColor = S.error, c.critical
    elseif S.notice ~= "" then
      status, statusColor = S.notice, c.good
    elseif loading then
      local bits = {}
      if (tonumber(S.progress) or 0) > 0 then bits[#bits + 1] = commas(S.progress) .. " items" end
      status = #bits > 0 and ("Scanning…  ·  " .. table.concat(bits, "  ·  ")) or ("Scanning " .. prettyPath(S.cwd) .. "…")
      statusColor = c.fgSub
    elseif data then
      status = fmtSize(data.free) .. " free  ·  Scan complete"
      statusColor = c.fgSub
    else
      status, statusColor = "Preparing scan…", c.fgSub
    end
    footer = row {
      h = footerH, align = "center", gap = 12,
      text {
        status, size = caption, font = Theme.fontUi(), color = statusColor,
        lines = 1, elide = true, grow = 1, shrink = 1,
      },
      hint("explore", { "Enter" }, function() activateSelected() end),
      hint("reveal", { "Shift", "Enter" }, function() revealSelected() end),
      hint("trash", { "Ctrl", "Del" }, function() trashSelected() end),
    }
  end

  return col {
    w = width, h = height, gap = gap, align = "stretch",
    header,
    main,
    footer,
  }
end

function M.open()
  S.cwd = home
  S.query = ""
  S.index = 1
  S.confirming = ""
  S.error = ""
  S.notice = ""
  clearHover()
  local entry = cache[home]
  S.scan = entry and entry.data or nil
  scan(home, false)
end

function M.setQuery(q)
  local nextQ = tostring(q or "")
  if S.query == nextQ then return end
  S.query = nextQ
  S.index = 1
  S.confirming = ""
  clearHover()
end

function M.move(dir)
  local rows = filteredChildren()
  local n = #rows
  if n == 0 then return end
  local at = math.max(1, math.min(n, tonumber(S.index) or 1))
  if dir > 0 then at = math.min(n, at + 1) else at = math.max(1, at - 1) end
  S.index = at
  S.confirming = ""
end

function M.select(i)
  local rows = filteredChildren()
  if #rows == 0 then return end
  S.index = math.max(1, math.min(#rows, tonumber(i) or 1))
  S.confirming = ""
end

function M.activateSelected()
  activateSelected()
end

function M.submit()
  if S.confirming ~= "" then
    trashSelected()
  else
    activateSelected()
  end
end

function M.revealSelected()
  revealSelected()
end

function M.trashSelected()
  trashSelected()
end

function M.back()
  if clearConfirm() then return true end
  if S.cwd ~= home and withinHome(S.cwd) then
    go(parentOf(S.cwd))
    return true
  end
  return false
end

function M.goUp()
  if S.cwd ~= home and withinHome(S.cwd) then
    go(parentOf(S.cwd))
    return true
  end
  return false
end

function M.rescan()
  rescan()
end

function M.cwd()
  return S.cwd
end

function M.state()
  return S
end

M.renderBody = renderBody

return M
