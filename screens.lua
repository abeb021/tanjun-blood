-- Screens: outputs, scaling, desk modes, brightness and night light.
local Config = require("config")

local C = state { list = {}, pick = "", night = false, nightK = 6500 }
local SCALES = { 1, 1.2, 1.25, 1.5, 1.75, 2 }
local sunsetPath = Config.paths.configHome .. "/hypr/hyprsunset.conf"
local lastGamma = -1
local niriGammaWant = nil
local niriGammaBusy = nil
local appliedRows = {}
local internalIntent = nil
local pinnedRows = nil
local fallbackActive = false
local fallbackTries = 0
local fallbackTimer = nil
local refreshSoon = nil

local Screens = { C = C, scales = SCALES, sunsetPath = sunsetPath }

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function kind()
  local ok, comp = pcall(require, "compositor")
  if ok and comp and type(comp.kind) == "function" then
    local k = comp.kind()
    if k and k ~= "" then return k end
  end
  local d = tostring(env.XDG_CURRENT_DESKTOP or ""):lower()
  if d:find("niri", 1, true) then return "niri" end
  if d:find("hyprland", 1, true) then return "hyprland" end
  if d:find("sway", 1, true) then return "sway" end
  if env.NIRI_SOCKET and env.NIRI_SOCKET ~= "" then return "niri" end
  if env.HYPRLAND_INSTANCE_SIGNATURE and env.HYPRLAND_INSTANCE_SIGNATURE ~= "" then return "hyprland" end
  if env.SWAYSOCK and env.SWAYSOCK ~= "" then return "sway" end
  return ""
end

local function numText(v)
  local n = tonumber(v) or 0
  local s = string.format("%.4f", n)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  if s == "" or s == "-0" then s = "0" end
  return s
end

local function kdlStr(s)
  local t = tostring(s or "")
  t = t:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n]", " ")
  return t
end

local function luaStr(s)
  local t = tostring(s or "")
  t = t:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n]", " ")
  return t
end

local function compactMode(s)
  local t = tostring(s or ""):gsub("%s", "")
  t = t:gsub("[Hh][Zz]$", "")
  t = t:gsub("@(%d+%.?%d*)$", function(n)
    local hz = tonumber(n)
    if not hz or hz == 0 then return "@" .. n end
    local near = math.floor(hz + 0.5)
    if math.abs(hz - near) < 0.05 then return "@" .. tostring(near) end
    local r = math.floor(hz * 1000 + 0.5) / 1000
    local out = string.format("%.3f", r):gsub("0+$", ""):gsub("%.$", "")
    return "@" .. out
  end)
  return t
end

local function niriRate(raw)
  local n = tonumber(raw)
  if not n or n <= 0 then return tostring(raw or "") end
  local hz = n > 1000 and n / 1000 or n
  local s = string.format("%.3f", math.floor(hz * 1000 + 0.5) / 1000)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  return s
end

local function niriModeText(width, height, rate)
  local w = math.floor((tonumber(width) or 0) + 0.5)
  local h = math.floor((tonumber(height) or 0) + 0.5)
  return tostring(w) .. "x" .. tostring(h) .. "@" .. niriRate(rate)
end

local function normalizeRow(r)
  local out = {
    name = tostring(r.name or ""),
    desc = tostring(r.desc or ""),
    width = math.floor((tonumber(r.width) or 0) + 0.5),
    height = math.floor((tonumber(r.height) or 0) + 0.5),
    scale = (tonumber(r.scale) or 1) > 0 and tonumber(r.scale) or 1,
    mode = compactMode(r.mode or ""),
    modes = {},
    x = tonumber(r.x) or 0,
    y = tonumber(r.y) or 0,
    disabled = r.disabled == true,
  }
  for i, md in ipairs(r.modes or {}) do out.modes[i] = compactMode(md) end
  return out
end

local function cloneRow(r)
  local out = {}
  for k, v in pairs(r or {}) do
    if k == "modes" and type(v) == "table" then
      local modes = {}
      for i, md in ipairs(v) do modes[i] = md end
      out.modes = modes
    else
      out[k] = v
    end
  end
  return out
end

local function cloneRows(rows)
  local out = {}
  for i, r in ipairs(rows or {}) do out[i] = cloneRow(r) end
  return out
end

local function internalOf(rows)
  for _, r in ipairs(rows or {}) do
    local n = tostring(r.name or "")
    if n:sub(1, 3) == "eDP" or n:sub(1, 4) == "LVDS" then return r end
  end
  return (rows and rows[1]) or nil
end

local function externalOf(rows, internal)
  if not internal then return nil end
  for _, r in ipairs(rows or {}) do
    if r.name ~= internal.name then return r end
  end
  return nil
end

local function rowWidth(row)
  local w = tonumber(row and row.width) or 0
  if w > 0 then return w end
  local mw = tostring((row and row.mode) or ""):match("^(%d+)x")
  return tonumber(mw) or 1920
end

local function litCount(rows)
  local n = 0
  for _, r in ipairs(rows or {}) do
    if not r.disabled then n = n + 1 end
  end
  return n
end

local function rowSignature(r)
  local mode = compactMode(r.mode or "")
  local sc = math.floor((tonumber(r.scale) or 1) * 10000 + 0.5)
  local x = math.floor((tonumber(r.x) or 0) + 0.5)
  local y = math.floor((tonumber(r.y) or 0) + 0.5)
  return table.concat({ r.disabled and "0" or "1", mode, tostring(sc), tostring(x), tostring(y) }, "|")
end

local function syncApplied(rows)
  local seen = {}
  for _, r in ipairs(rows or {}) do
    if r and r.name then
      appliedRows[r.name] = rowSignature(r)
      seen[r.name] = true
    end
  end
  for name in pairs(appliedRows) do
    if not seen[name] then appliedRows[name] = nil end
  end
end

local function rememberInternalIntent(rows, preservePin)
  local internal = internalOf(rows)
  if internal and not internal.disabled and not fallbackActive then
    internalIntent = cloneRow(internal)
  end
  if not preservePin and not fallbackActive and litCount(rows) > 0 then
    pinnedRows = cloneRows(rows)
  end
end

local function externalReturned(rows, internal)
  local intName = internal and internal.name or nil
  local anyOther, litOther = false, false
  for _, r in ipairs(rows or {}) do
    if r.name ~= intName then
      anyOther = true
      if not r.disabled then litOther = true end
    end
  end
  if litOther then return true end
  if not anyOther then return false end
  for _, r in ipairs(pinnedRows or {}) do
    if r.name ~= intName and not r.disabled then return true end
  end
  return false
end

local function mergePinnedRows(rows)
  if type(pinnedRows) ~= "table" or #pinnedRows == 0 then return nil end
  local byName = {}
  for _, r in ipairs(rows or {}) do byName[r.name] = r end
  local out, seen = {}, {}
  for _, pr in ipairs(pinnedRows) do
    local cur = byName[pr.name]
    if cur then
      local nr = cloneRow(cur)
      nr.disabled = pr.disabled == true
      if pr.mode and pr.mode ~= "" then nr.mode = pr.mode end
      local sc = tonumber(pr.scale)
      if sc and sc > 0 then nr.scale = sc end
      nr.x = tonumber(pr.x) or nr.x
      nr.y = tonumber(pr.y) or nr.y
      out[#out + 1] = nr
      seen[pr.name] = true
    end
  end
  if #out == 0 then return nil end
  for _, r in ipairs(rows or {}) do
    if not seen[r.name] then out[#out + 1] = r end
  end
  return out
end

local function scheduleFallback()
  if fallbackTimer then fallbackTimer:stop(); fallbackTimer = nil end
  fallbackTimer = timer(350, function()
    fallbackTimer = nil
    if type(Screens.ensureLit) == "function" then pcall(Screens.ensureLit) end
  end)
end

local function adopt(rows)
  local list = {}
  for _, r in ipairs(rows or {}) do
    if type(r) == "table" and r.name and tostring(r.name) ~= "" then
      list[#list + 1] = normalizeRow(r)
    end
  end
  local applied = list
  local restore = false
  if fallbackActive then
    local internal = internalOf(list)
    if externalReturned(list, internal) then
      local merged = mergePinnedRows(list)
      if merged then
        list = merged
      else
        local copied = {}
        for i, r in ipairs(list) do
          local nr = cloneRow(r)
          if internal and nr.name == internal.name then
            nr.disabled = true
            nr.x, nr.y = 0, 0
          end
          copied[i] = nr
        end
        list = copied
      end
      restore = true
      fallbackActive = false
      fallbackTries = 0
    end
  end
  local pick = tostring(C.pick or "")
  local found = false
  for _, r in ipairs(list) do
    if r.name == pick then found = true; break end
  end
  if not found then
    if #list > 0 then pick = list[1].name else pick = "" end
  end
  C.list = list
  C.pick = pick
  syncApplied(applied)
  rememberInternalIntent(list, restore)
  if restore then
    pinnedRows = cloneRows(list)
    Screens.applyRows(list)
  end
  scheduleFallback()
end

local function parseNiriOutputs(raw)
  if type(raw) ~= "table" then return {} end
  local keys = {}
  for key, value in pairs(raw) do
    if type(value) == "table" then keys[#keys + 1] = key end
  end
  table.sort(keys, function(a, b)
    local ma, mb = raw[a] or {}, raw[b] or {}
    local na = tostring(ma.name or a)
    local nb = tostring(mb.name or b)
    local ia = na:find("^eDP") ~= nil or na:find("^LVDS") ~= nil
    local ib = nb:find("^eDP") ~= nil or nb:find("^LVDS") ~= nil
    if ia ~= ib then return ia end
    return na < nb
  end)
  local out = {}
  for _, key in ipairs(keys) do
    local m = raw[key] or {}
    local name = tostring(m.name or key)
    local av = type(m.modes) == "table" and m.modes or {}
    local modes = {}
    for _, md in ipairs(av) do
      if type(md) == "table" and md.width ~= nil and md.height ~= nil then
        modes[#modes + 1] = compactMode(niriModeText(md.width, md.height, md.refresh_rate))
      end
    end
    local cur = nil
    local cm = tonumber(m.current_mode)
    if cm and cm >= 0 and av[cm + 1] then
      cur = av[cm + 1]
    elseif av[1] then
      cur = av[1]
    end
    local logical = type(m.logical) == "table" and m.logical or nil
    local width = tonumber(cur and cur.width) or tonumber(logical and logical.width) or 0
    local height = tonumber(cur and cur.height) or tonumber(logical and logical.height) or 0
    local mode = ""
    if cur and tonumber(cur.width) and tonumber(cur.height) then
      mode = compactMode(niriModeText(cur.width, cur.height, cur.refresh_rate))
    elseif width > 0 and height > 0 then
      mode = compactMode(tostring(math.floor(width + 0.5)) .. "x" .. tostring(math.floor(height + 0.5)))
    end
    local desc = trim(tostring(m.make or "") .. " " .. tostring(m.model or ""))
    out[#out + 1] = {
      name = name,
      desc = desc,
      width = math.floor(width + 0.5),
      height = math.floor(height + 0.5),
      scale = (tonumber(logical and logical.scale) or 1) > 0 and tonumber(logical and logical.scale) or 1,
      mode = mode,
      modes = modes,
      x = tonumber(logical and logical.x) or 0,
      y = tonumber(logical and logical.y) or 0,
      disabled = logical == nil,
    }
  end
  return out
end

local function parseHyprMonitors(text)
  local raw = text
  if type(raw) == "string" then
    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= "table" then return nil end
    raw = decoded
  end
  if type(raw) ~= "table" then return nil end
  local out = {}
  for _, m in ipairs(raw) do
    if type(m) == "table" then
      local name = tostring(m.name or "")
      if name ~= "" then
        local modes, av = {}, type(m.availableModes) == "table" and m.availableModes or {}
        for _, md in ipairs(av) do modes[#modes + 1] = compactMode(md) end
        local w = math.floor((tonumber(m.width) or 0) + 0.5)
        local h = math.floor((tonumber(m.height) or 0) + 0.5)
        local hz = tonumber(m.refreshRate)
        local mode
        if w > 0 and h > 0 then
          if hz and hz > 0 then
            mode = compactMode(tostring(w) .. "x" .. tostring(h) .. "@" .. tostring(hz))
          else
            mode = modes[1] or ""
          end
        else
          mode = modes[1] or "preferred"
          local mw, mh = mode:match("^(%d+)x(%d+)")
          if mw then
            w = tonumber(mw) or w
            h = tonumber(mh) or h
          end
          mode = compactMode(mode)
        end
        out[#out + 1] = {
          name = name,
          desc = trim(tostring(m.description or m.make or "")),
          width = w,
          height = h,
          scale = (tonumber(m.scale) or 1) > 0 and tonumber(m.scale) or 1,
          mode = mode,
          modes = modes,
          x = tonumber(m.x) or 0,
          y = tonumber(m.y) or 0,
          disabled = m.disabled == true,
        }
      end
    end
  end
  return out
end

---------------------------------------------------------------- outputs and scale

function Screens.adopt(rows)
  adopt(rows)
end

local function niriAvailable()
  if env.NIRI_SOCKET and env.NIRI_SOCKET ~= "" then return true end
  local ok, v = pcall(function() return niri.available end)
  return ok and v == true
end

function Screens.refresh()
  local k = kind()
  if k == "niri" or (k == "" and niriAvailable()) then
    local function fallback()
      pcall(exec, { "niri", "msg", "--json", "outputs" }, function(out, code)
        if code == 0 and out and out ~= "" then
          local ok, raw = pcall(json.decode, out)
          if ok and type(raw) == "table" then adopt(parseNiriOutputs(raw)) end
        end
      end)
    end
    if env.NIRI_SOCKET and env.NIRI_SOCKET ~= "" then
      local ok = pcall(function()
        niri.query("Outputs", function(v, err)
          if type(v) == "table" then
            adopt(parseNiriOutputs(v))
          elseif err then
            fallback()
          end
        end)
      end)
      if not ok then fallback() end
    else
      fallback()
    end
  elseif k == "hyprland" or (k == "" and env.HYPRLAND_INSTANCE_SIGNATURE and env.HYPRLAND_INSTANCE_SIGNATURE ~= "") then
    local function fallback()
      pcall(exec, { "hyprctl", "monitors", "all", "-j" }, function(out, code)
        if code == 0 and out and out ~= "" then
          local rows = parseHyprMonitors(out)
          if rows then adopt(rows) end
        end
      end)
    end
    if env.HYPRLAND_INSTANCE_SIGNATURE and env.HYPRLAND_INSTANCE_SIGNATURE ~= "" then
      local ok = pcall(function()
        hypr.query("j/monitors all", function(text)
          local rows = parseHyprMonitors(text or "")
          if rows then adopt(rows) else fallback() end
        end)
      end)
      if not ok then fallback() end
    else
      fallback()
    end
  end
end

function Screens.list()
  return C.list or {}
end

function Screens.pick()
  return C.pick or ""
end

function Screens.setPick(name)
  C.pick = tostring(name or "")
end

function Screens.current()
  local list = C.list or {}
  local pick = C.pick or ""
  for _, row in ipairs(list) do
    if row.name == pick then return row end
  end
  return list[1]
end

local function snapScale(raw)
  local n = tonumber(raw)
  if not n or n ~= n or n <= 0 then n = 1 end
  local best = SCALES[1]
  local bestD = math.abs(n - best)
  for i = 2, #SCALES do
    local d = math.abs(n - SCALES[i])
    if d < bestD then best, bestD = SCALES[i], d end
  end
  return best
end

local function scaleIndex(raw)
  local n = snapScale(raw)
  for i = 1, #SCALES do
    if math.abs(SCALES[i] - n) < 0.001 then return i - 1 end
  end
  return 0
end

local function scaleAt(t)
  local v = tonumber(t) or 0
  if v < 0 then v = 0 elseif v > 1 then v = 1 end
  local last = #SCALES - 1
  if last <= 0 then return SCALES[1] end
  local i = math.floor(v * last + 0.5)
  if i < 0 then i = 0 elseif i > last then i = last end
  return SCALES[i + 1]
end

local function scaleSlider(raw)
  local last = #SCALES - 1
  if last <= 0 then return 0 end
  return scaleIndex(raw) / last
end

local function fmtScale(raw)
  local n = snapScale(raw)
  local s = string.format("%.3f", n)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  return s
end

local function sameMode(a, b)
  return compactMode(a) == compactMode(b)
end

Screens.snapScale = snapScale
Screens.scaleIndex = scaleIndex
Screens.scaleAt = scaleAt
Screens.scaleSlider = scaleSlider
Screens.fmtScale = fmtScale
Screens.compactMode = compactMode
Screens.sameMode = sameMode

local function patchRow(row)
  local list, found = {}, false
  for i, r in ipairs(C.list or {}) do
    if r.name == row.name then
      list[i] = row
      found = true
    else
      list[i] = r
    end
  end
  if not found then list[#list + 1] = row end
  C.list = list
end

local function applyNiri(row)
  local name = tostring(row.name or "")
  if name == "" then return false end
  if row.disabled then
    return (pcall(function() niri.output(name, "off", function() end) end))
  end
  local ok = pcall(function() niri.output(name, "on", function() end) end)
  local sc = tonumber(row.scale) or 1
  pcall(function() niri.output(name, { scale = sc }, function() end) end)
  local mode = compactMode(row.mode or "")
  if mode ~= "" and mode ~= "preferred" then
    pcall(function() niri.output(name, { mode = mode }, function() end) end)
  end
  local x = math.floor((tonumber(row.x) or 0) + 0.5)
  local y = math.floor((tonumber(row.y) or 0) + 0.5)
  pcall(function() niri.output(name, { position = { x = x, y = y } }, function() end) end)
  return ok
end

local function hyprUsesLua()
  local ok, comp = pcall(require, "compositor")
  if ok and comp and type(comp.hyprLua) == "function" then
    local ok2, v = pcall(comp.hyprLua)
    if ok2 then return v == true end
  end
  local ok3, v = pcall(function() return hypr.lua == true end)
  return ok3 and v == true
end

local function hyprMonitorLua(row)
  local name = luaStr(tostring(row.name or ""):gsub('"', ""))
  local mode = compactMode(row.mode or "")
  if mode == "" then mode = "preferred" end
  local x = math.floor((tonumber(row.x) or 0) + 0.5)
  local y = math.floor((tonumber(row.y) or 0) + 0.5)
  local sc = tonumber(row.scale) or 1
  local off = row.disabled == true and "true" or "false"
  return 'hl.monitor({ output = "' .. name .. '", mode = "' .. luaStr(mode)
    .. '", position = "' .. tostring(x) .. "x" .. tostring(y)
    .. '", scale = ' .. numText(sc) .. ', disabled = ' .. off .. " })"
end

local function applyHyprLegacy(row)
  local name = tostring(row.name or "")
  if name == "" then return false end
  if row.disabled then
    return (pcall(function() hypr.dispatch("monitor " .. name .. ",disable") end))
  end
  local mode = compactMode(row.mode or "")
  if mode == "" then mode = "preferred" end
  local x = math.floor((tonumber(row.x) or 0) + 0.5)
  local y = math.floor((tonumber(row.y) or 0) + 0.5)
  local sc = tonumber(row.scale) or 1
  return (pcall(function()
    hypr.dispatch("monitor " .. name .. "," .. mode .. "," .. tostring(x) .. "x" .. tostring(y) .. "," .. numText(sc))
  end))
end

local function applyHyprRows(rows)
  local changed = {}
  for _, row in ipairs(rows) do
    local name = tostring(row.name or "")
    if name ~= "" then
      local sig = rowSignature(row)
      if appliedRows[name] ~= sig then
        changed[#changed + 1] = { row = row, sig = sig, name = name }
      end
    end
  end
  if #changed == 0 then return end
  if hyprUsesLua() then
    local parts = {}
    for _, c in ipairs(changed) do parts[#parts + 1] = hyprMonitorLua(c.row) end
    local ok = pcall(exec, { "hyprctl", "eval", table.concat(parts, "\n") .. "\n" })
    if ok then
      for _, c in ipairs(changed) do appliedRows[c.name] = c.sig end
    end
  else
    for _, c in ipairs(changed) do
      if applyHyprLegacy(c.row) then appliedRows[c.name] = c.sig end
    end
  end
end

local function orderedRows(rows)
  local out = {}
  for _, r in ipairs(rows or {}) do
    if type(r) == "table" and r.name and tostring(r.name) ~= "" and not r.disabled then
      out[#out + 1] = r
    end
  end
  for _, r in ipairs(rows or {}) do
    if type(r) == "table" and r.name and tostring(r.name) ~= "" and r.disabled then
      out[#out + 1] = r
    end
  end
  return out
end

local function applyRowsInternal(rows)
  local list = orderedRows(rows)
  if #list == 0 then return end
  local k = kind()
  if k == "niri" then
    for _, row in ipairs(list) do
      local name = tostring(row.name or "")
      local sig = rowSignature(row)
      if appliedRows[name] ~= sig then
        if applyNiri(row) then appliedRows[name] = sig end
      end
    end
  elseif k == "hyprland" then
    applyHyprRows(list)
  end
end

function Screens.applyRow(row)
  if not row or not row.name or row.name == "" then return end
  applyRowsInternal { row }
end

function Screens.applyRows(rows)
  applyRowsInternal(rows)
end

function Screens.ensureLit()
  local rows = C.list or {}
  if #rows == 0 then
    fallbackTries = 0
    return
  end
  if litCount(rows) > 0 then
    fallbackTries = 0
    return
  end
  if fallbackTries >= 3 then return end
  local internal = internalOf(rows)
  if not internal then return end
  if type(pinnedRows) ~= "table" or #pinnedRows == 0 then pinnedRows = cloneRows(rows) end
  local keep = internalIntent
  local nextRows = {}
  local row = nil
  for _, r in ipairs(rows) do
    local nr = cloneRow(r)
    if nr.name == internal.name then
      nr.disabled = false
      nr.x, nr.y = 0, 0
      if keep and keep.name == nr.name then
        if keep.mode and keep.mode ~= "" then
          local modes = nr.modes or {}
          local allowed = #modes == 0
          if not allowed then
            for _, md in ipairs(modes) do
              if compactMode(md) == compactMode(keep.mode) then
                allowed = true
                break
              end
            end
          end
          if allowed then nr.mode = keep.mode end
        end
        local sc = tonumber(keep.scale)
        if sc and sc > 0 then nr.scale = sc end
      end
      row = nr
    end
    nextRows[#nextRows + 1] = nr
  end
  if not row then return end
  fallbackTries = fallbackTries + 1
  fallbackActive = true
  C.list = nextRows
  Screens.applyRow(row)
end

local function persistNiri(rows)
  local out = { "// Outputs. Written by Settings -> screen.\n\n" }
  for _, r in ipairs(rows or {}) do
    local name = kdlStr(r.name)
    out[#out + 1] = 'output "' .. name .. '" {\n'
    if r.disabled then
      out[#out + 1] = "    off\n"
      out[#out + 1] = "}\n\n"
    else
      local mode = compactMode(r.mode or "")
      if mode ~= "" then
        out[#out + 1] = '    mode "' .. kdlStr(mode) .. '"\n'
      end
      out[#out + 1] = "    scale " .. numText(tonumber(r.scale) or 1) .. "\n"
      local x = math.floor((tonumber(r.x) or 0) + 0.5)
      local y = math.floor((tonumber(r.y) or 0) + 0.5)
      out[#out + 1] = "    position x=" .. tostring(x) .. " y=" .. tostring(y) .. "\n"
      out[#out + 1] = "}\n\n"
    end
  end
  file.write(Config.paths.configHome .. "/niri/output.kdl", table.concat(out))
end

local function persistHypr(rows)
  local out = { "---@module 'hl'\n\n" }
  for _, r in ipairs(rows or {}) do
    out[#out + 1] = "hl.monitor({\n"
    out[#out + 1] = '    output = "' .. luaStr(r.name) .. '",\n'
    local mode = compactMode(r.mode or "")
    if mode == "" then mode = "preferred" end
    out[#out + 1] = '    mode = "' .. luaStr(mode) .. '",\n'
    local x = math.floor((tonumber(r.x) or 0) + 0.5)
    local y = math.floor((tonumber(r.y) or 0) + 0.5)
    out[#out + 1] = '    position = "' .. tostring(x) .. "x" .. tostring(y) .. '",\n'
    out[#out + 1] = "    scale = " .. numText(tonumber(r.scale) or 1) .. ",\n"
    if r.disabled then out[#out + 1] = "    disabled = true,\n" end
    out[#out + 1] = "})\n\n"
  end
  file.write(Config.paths.configHome .. "/hypr/monitors.lua", table.concat(out))
end

function Screens.persistRows(rows)
  local k = kind()
  if k == "niri" then
    persistNiri(rows)
  elseif k == "hyprland" then
    persistHypr(rows)
  end
end

function Screens.setScale(v)
  local cur = Screens.current()
  if not cur then return end
  local row = cloneRow(cur)
  row.scale = snapScale(v)
  if math.abs((tonumber(cur.scale) or 1) - row.scale) < 0.001 then return cur end
  patchRow(row)
  fallbackActive = false
  fallbackTries = 0
  rememberInternalIntent(C.list)
  Screens.persistRows(C.list)
  Screens.applyRow(row)
  return row
end

function Screens.setMode(mode)
  local cur = Screens.current()
  if not cur then return end
  local row = cloneRow(cur)
  row.mode = compactMode(mode)
  if compactMode(cur.mode or "") == row.mode then return cur end
  patchRow(row)
  fallbackActive = false
  fallbackTries = 0
  rememberInternalIntent(C.list)
  Screens.persistRows(C.list)
  Screens.applyRow(row)
  return row
end

function Screens.deskKind()
  local rows = C.list or {}
  local internal = internalOf(rows)
  if not internal then return "" end
  local external = externalOf(rows, internal)
  local onInt = not internal.disabled
  local onExt = external ~= nil and not external.disabled
  if onInt and not onExt then return "first" end
  if onExt and not onInt then return "second" end
  if onInt and onExt then return "extend" end
  return ""
end

function Screens.deskJson()
  local rows = C.list or {}
  local names, enabled = {}, {}
  for _, r in ipairs(rows) do
    names[#names + 1] = r.name
    if not r.disabled then enabled[#enabled + 1] = r.name end
  end
  local internal = internalOf(rows)
  return json.encode {
    kind = Screens.deskKind(),
    names = names,
    enabled = enabled,
    internal = internal and internal.name or "",
  }
end

function Screens.setDesk(deskKindName)
  local src = C.list or {}
  if #src == 0 then return end
  local rows = {}
  for i, r in ipairs(src) do rows[i] = cloneRow(r) end
  local internal = internalOf(rows)
  if not internal then return end
  local external = externalOf(rows, internal)
  if deskKindName == "first" then
    for _, r in ipairs(rows) do
      r.disabled = r.name ~= internal.name
      if not r.disabled then r.x, r.y = 0, 0 end
    end
  elseif deskKindName == "second" and external then
    for _, r in ipairs(rows) do
      r.disabled = r.name ~= external.name
      if not r.disabled then r.x, r.y = 0, 0 end
    end
  elseif deskKindName == "extend" and external then
    for _, r in ipairs(rows) do r.disabled = false end
    external.x, external.y = 0, 0
    internal.x, internal.y = rowWidth(external), 0
  else
    return
  end
  C.list = rows
  fallbackActive = false
  fallbackTries = 0
  pinnedRows = cloneRows(rows)
  rememberInternalIntent(rows)
  Screens.persistRows(rows)
  Screens.applyRows(rows)
end

function Screens.screenNote()
  local k = kind()
  if k == "niri" then return "scale and mode persist in ~/.config/niri/output.kdl." end
  if k == "hyprland" then return "scale and mode persist in ~/.config/hypr/monitors.lua." end
  return ""
end

---------------------------------------------------------------- brightness

function Screens.brightnessPercent()
  if not brightness.available then return -1 end
  local p = tonumber(brightness.percent)
  if not p then return -1 end
  return p
end

function Screens.setBrightness(percent)
  local n = tonumber(percent)
  if not n then return end
  n = math.floor(n + 0.5)
  if n < 1 then n = 1 elseif n > 100 then n = 100 end
  brightness.set(n)
end

---------------------------------------------------------------- night light

local function parseHM(raw)
  local s = trim(raw)
  local h, m = s:match("^(%d%d?):(%d%d)$")
  if not h then return nil end
  h, m = tonumber(h), tonumber(m)
  if not h or not m or h > 23 or m > 59 then return nil end
  return { h = h, min = m }
end

local function fmtHM(h, min)
  return tostring(h) .. ":" .. (min < 10 and "0" or "") .. tostring(min)
end

local function normClock(raw, fallback)
  local t = parseHM(raw)
  if t then return fmtHM(t.h, t.min) end
  local fb = parseHM(fallback)
  if fb then return fmtHM(fb.h, fb.min) end
  return tostring(fallback or "")
end

local function addMins(raw, delta, fallback)
  local t = parseHM(normClock(raw, fallback))
  if not t then return fallback end
  local n = t.h * 60 + t.min + (tonumber(delta) or 0)
  n = ((n % 1440) + 1440) % 1440
  return fmtHM(math.floor(n / 60), n % 60)
end

local function clampKelvin(v)
  local n = tonumber(v) or 0
  n = math.floor(n + 0.5)
  if n < 3000 then n = 3000 elseif n > 6500 then n = 6500 end
  return n
end

local function screensCfg()
  return Config.C.screens or {}
end

function Screens.nightOn()
  local s = Config.C.screens
  return not (s ~= nil and s.nightOn == false)
end

function Screens.nightAt()
  local v = screensCfg().nightAt
  if v ~= nil then v = tostring(v) end
  if v and v ~= "" then return v end
  return "21:00"
end

function Screens.dayAt()
  local v = screensCfg().dayAt
  if v ~= nil then v = tostring(v) end
  if v and v ~= "" then return v end
  return "5:30"
end

function Screens.nightKelvin()
  local raw = tonumber(screensCfg().nightTemp) or 0
  if raw > 0 then return clampKelvin(raw) end
  return 5500
end

function Screens.nightIsNow()
  local _ = C.night
  local t = parseHM(Screens.nightAt())
  local d = parseHM(Screens.dayAt())
  if not t or not d then return false end
  local now = time.date()
  local cur = now.hour * 60 + now.min
  local nm, dm = t.h * 60 + t.min, d.h * 60 + d.min
  if nm == dm then return false end
  if nm < dm then return cur >= nm and cur < dm end
  return cur >= nm or cur < dm
end

local function runNiriGamma(k)
  local n = k
  -- One daemon call at a time. A burst (boot, config load, slider commit, the
  -- 30 s schedule) used to race, and the slowest busctl won. Requests made
  -- while one runs fold into a single follow-up with the latest value.
  niriGammaBusy = n
  -- The well-known name can be missing while the daemon starts or on
  -- dbus-broker; fall back to the connection's unique name like Tanjun did.
  local script =
    "command -v wl-gammarelay-rs >/dev/null 2>&1 || exit 0; "
    .. "pgrep -f '^([^ ]*/)?wl-gammarelay-rs' >/dev/null || { setsid wl-gammarelay-rs >/dev/null 2>&1 & sleep 0.4; }; "
    .. "set_t() { busctl --user set-property \"$1\" / rs.wl.gammarelay Temperature q " .. n .. " >/dev/null 2>&1; }; "
    .. "set_t rs.wl.gammarelay && exit 0; "
    .. "for i in 1 2 3 4 5 6 7 8; do "
    .. "u=$(busctl --user list 2>/dev/null | awk '$1 ~ /^:/ && $3 ~ /^wl-gammarelay/ {print $1; exit}'); "
    .. "[ -n \"$u\" ] && set_t \"$u\" && exit 0; sleep 0.25; done"
  local ok = pcall(exec, { "sh", "-c", script }, function()
    local ran = niriGammaBusy
    niriGammaBusy = nil
    if niriGammaWant ~= nil and niriGammaWant ~= ran then
      runNiriGamma(niriGammaWant)
    end
  end)
  if not ok then niriGammaBusy = nil end
end

local function setNiriTemperature(k)
  if env.TANJUN_TEST == "1" then return end
  local n = math.max(1000, math.min(20000, math.floor((tonumber(k) or 6500) + 0.5)))
  niriGammaWant = n
  if niriGammaBusy == nil then runNiriGamma(n) end
end

local function hyprGamma(cmd)
  if env.TANJUN_TEST == "1" then return end
  local script =
    "hyprctl hyprsunset " .. cmd .. " >/dev/null 2>&1 || "
    .. "{ hyprsunset >/dev/null 2>&1 & sleep 0.2; hyprctl hyprsunset " .. cmd .. "; }"
  pcall(exec, { "sh", "-c", script })
end

local function hyprIdentity()
  hyprGamma("identity")
end

local function setHyprTemperature(k)
  local n = math.max(1000, math.min(20000, math.floor((tonumber(k) or 6500) + 0.5)))
  hyprGamma("temperature " .. tostring(n))
end

function Screens.setTemperature(k)
  local name = kind()
  if name == "niri" then
    setNiriTemperature(k)
  elseif name == "hyprland" then
    setHyprTemperature(k)
  end
end

function Screens.identityGamma()
  local name = kind()
  if name == "niri" then
    setNiriTemperature(6500)
  elseif name == "hyprland" then
    hyprIdentity()
  end
end

function Screens.ensureSunset()
  if env.TANJUN_TEST == "1" then return end
  local k = kind()
  if k == "niri" then
    pcall(exec, { "sh", "-c",
      "command -v wl-gammarelay-rs >/dev/null 2>&1 || exit 0; "
      .. "pgrep -f '^([^ ]*/)?wl-gammarelay-rs' >/dev/null || { setsid wl-gammarelay-rs >/dev/null 2>&1 & }" })
  elseif k == "hyprland" then
    pcall(exec, { "sh", "-c",
      "pgrep -x hyprsunset >/dev/null 2>&1 || pgrep -x 'hyprsunset-wrap' >/dev/null 2>&1 || "
      .. "{ setsid hyprsunset -c \"$1\" >/dev/null 2>&1 & }", "_", sunsetPath })
  end
end

function Screens.reloadSunset()
  if env.TANJUN_TEST == "1" then return end
  local k = kind()
  if k == "niri" then
    pcall(exec, { "sh", "-c",
      "command -v wl-gammarelay-rs >/dev/null 2>&1 || exit 0; "
      .. "pkill -f '^([^ ]*/)?wl-gammarelay-rs' >/dev/null 2>&1; sleep 0.2; "
      .. "setsid wl-gammarelay-rs >/dev/null 2>&1 &" })
  elseif k == "hyprland" then
    pcall(exec, { "sh", "-c",
      "pkill -x hyprsunset >/dev/null 2>&1; sleep 0.2; setsid hyprsunset -c \"$1\" >/dev/null 2>&1 &",
      "_", sunsetPath })
  end
end

local function applySchedule(force)
  local k = kind()
  local nowNight = Screens.nightIsNow()
  C.night = nowNight
  local temp = (Screens.nightOn() and nowNight) and Screens.nightKelvin() or 6500
  C.nightK = temp
  if k ~= "niri" then return end
  if not force and temp == lastGamma then return end
  lastGamma = temp
  setNiriTemperature(temp)
end

Screens.applySchedule = applySchedule

function Screens.writeSunset(restart)
  local k = kind()
  local nowNight = Screens.nightIsNow()
  C.night = nowNight
  C.nightK = (Screens.nightOn() and nowNight) and Screens.nightKelvin() or 6500
  if k == "niri" then
    applySchedule(true)
    return
  end
  local nOn = Screens.nightOn()
  local body
  if not nOn then
    body = "max-gamma = 150\n\n"
      .. "profile {\n"
      .. "    time = 0:00\n"
      .. "    identity = true\n"
      .. "}\n"
  else
    body = "max-gamma = 150\n\n"
      .. "profile {\n"
      .. "    time = " .. Screens.dayAt() .. "\n"
      .. "    identity = true\n"
      .. "}\n\n"
      .. "profile {\n"
      .. "    time = " .. Screens.nightAt() .. "\n"
      .. "    temperature = " .. tostring(Screens.nightKelvin()) .. "\n"
      .. "}\n"
  end
  file.write(sunsetPath, body)
  if k ~= "hyprland" or env.TANJUN_TEST == "1" then return end
  if restart ~= false then
    Screens.reloadSunset()
  elseif nOn then
    setHyprTemperature(Screens.nightKelvin())
  end
end

function Screens.previewNight(v)
  if not Screens.nightOn() then return end
  if kind() ~= "hyprland" then return end
  setHyprTemperature(clampKelvin(v))
end

function Screens.setNightOn(on)
  local v = not (on == nil or on == false or on == 0 or on == "")
  Config.update("screens", { nightOn = v })
  Screens.writeSunset(true)
  if kind() == "hyprland" and env.TANJUN_TEST ~= "1" then
    if v then setHyprTemperature(Screens.nightKelvin()) else hyprIdentity() end
  end
  return Screens.nightOn()
end

function Screens.setNightTemp(v)
  local k = clampKelvin(v)
  Config.update("screens", { nightTemp = k })
  Screens.writeSunset(false)
  return k
end

function Screens.setNightAt(raw)
  local v = normClock(raw, Screens.nightAt())
  Config.update("screens", { nightAt = v })
  Screens.writeSunset(true)
  return v
end

function Screens.setDayAt(raw)
  local v = normClock(raw, Screens.dayAt())
  Config.update("screens", { dayAt = v })
  Screens.writeSunset(true)
  return v
end

function Screens.bumpNight(delta)
  return Screens.setNightAt(addMins(Screens.nightAt(), delta, "21:00"))
end

function Screens.bumpDay(delta)
  return Screens.setDayAt(addMins(Screens.dayAt(), delta, "5:30"))
end

function Screens.sunsetJson()
  return json.encode {
    on = Screens.nightOn(),
    nightAt = Screens.nightAt(),
    dayAt = Screens.dayAt(),
    nightTemp = Screens.nightKelvin(),
    path = sunsetPath,
  }
end

function Screens.applySunset(raw)
  local obj = raw
  if type(obj) == "string" then
    local ok, decoded = pcall(json.decode, obj)
    if ok and type(decoded) == "table" then obj = decoded else obj = {} end
  elseif type(obj) ~= "table" then
    obj = {}
  end
  local patch = {}
  if obj.nightAt ~= nil then patch.nightAt = normClock(obj.nightAt, Screens.nightAt()) end
  if obj.dayAt ~= nil then patch.dayAt = normClock(obj.dayAt, Screens.dayAt()) end
  if obj.nightTemp ~= nil then
    local k = tonumber(obj.nightTemp)
    if k and k > 0 then patch.nightTemp = clampKelvin(k) end
  end
  if obj.on ~= nil then
    local onv = obj.on
    patch.nightOn = not (onv == nil or onv == false or onv == 0 or onv == "")
  end
  if next(patch) ~= nil then Config.update("screens", patch) end
  Screens.writeSunset(true)
  return Screens.sunsetJson()
end

function Screens.normalizeConfig()
  local raw = tonumber(screensCfg().nightTemp)
  if raw and raw > 0 then
    local k = clampKelvin(raw)
    if k ~= raw then Config.update("screens", { nightTemp = k }) end
  end
end

local function rawConfigScreens()
  if type(__read) ~= "function" then return nil end
  local path = Config.paths and Config.paths.configFile
  if not path or path == "" then return nil end
  local okr, text = pcall(__read, path)
  if not okr then return nil end
  if not text or #text == 0 then return {} end
  local okj, decoded = pcall(json.decode, text)
  if not okj or type(decoded) ~= "table" then return nil end
  local sc = decoded.screens
  if type(sc) == "table" then return sc end
  return {}
end

local function ingestSunset()
  if type(__read) ~= "function" then return end
  local text = __read(sunsetPath)
  if not text or #text == 0 then return end
  local s = screensCfg()
  local raw = rawConfigScreens()
  local nightAt, dayAt = tostring(s.nightAt or ""), tostring(s.dayAt or "")
  local rawTemp = tonumber(s.nightTemp) or 0
  local hasNight, hasDay, hasTemp
  if raw ~= nil then
    hasNight = tostring(raw.nightAt or "") ~= ""
    hasDay = tostring(raw.dayAt or "") ~= ""
    hasTemp = (tonumber(raw.nightTemp) or 0) > 0
  else
    hasNight = nightAt ~= ""
    hasDay = dayAt ~= ""
    hasTemp = rawTemp > 0
  end
  if hasNight and hasDay and hasTemp then return end
  local day, night, temp = "", "", 0
  for block in text:gmatch("profile%s*{([^}]*)}") do
    local tm = block:match("time%s*=%s*(%d%d?:%d%d)")
    if tm then
      if block:match("identity%s*=%s*true") then
        day = tm
      else
        night = tm
        local k = block:match("temperature%s*=%s*(%d+)")
        if k then temp = tonumber(k) or 0 end
      end
    end
  end
  local patch = {}
  if not hasDay and day ~= "" then patch.dayAt = day end
  if not hasNight and night ~= "" then patch.nightAt = night end
  if not hasTemp and temp >= 1000 then patch.nightTemp = clampKelvin(temp) end
  if next(patch) ~= nil then Config.update("screens", patch) end
end

local booted = false
function Screens.boot()
  if booted then return end
  booted = true
  ingestSunset()
  Screens.normalizeConfig()
  Screens.refresh()
  local k = kind()
  C.night = Screens.nightIsNow()
  C.nightK = (Screens.nightOn() and C.night) and Screens.nightKelvin() or 6500
  if k == "hyprland" then
    Screens.writeSunset(true)
  elseif k == "niri" then
    Screens.ensureSunset()
    applySchedule(true)
  end
end

timer { every = 30000, run = function()
  local nowNight = Screens.nightIsNow()
  C.night = nowNight
  if kind() == "niri" then
    applySchedule(false)
  else
    C.nightK = (Screens.nightOn() and nowNight) and Screens.nightKelvin() or 6500
  end
end }

local settle = nil
watch(function() return Config.C.screens end, function()
  if settle then settle:stop(); settle = nil end
  settle = timer(150, function()
    settle = nil
    if kind() == "niri" then applySchedule(false) end
  end)
end)

local function scheduleRefresh(resetTries)
  if resetTries then fallbackTries = 0 end
  if refreshSoon then refreshSoon:stop(); refreshSoon = nil end
  refreshSoon = timer(180, function()
    refreshSoon = nil
    pcall(Screens.refresh)
  end)
end

local function monitorListSig()
  local ok, list = pcall(function() return monitors.list end)
  if not ok or type(list) ~= "table" then return "" end
  local parts = {}
  for i, m in ipairs(list) do parts[i] = tostring(m.name or "") end
  return table.concat(parts, ",")
end

local lastMonitorSig = monitorListSig()
pcall(function()
  watch(function() return monitors.list end, function()
    local sig = monitorListSig()
    local changed = sig ~= lastMonitorSig
    lastMonitorSig = sig
    scheduleRefresh(changed)
  end)
end)
pcall(function()
  watch(function() return wm.monitors end, function()
    scheduleRefresh(false)
  end)
end)

Screens.boot()

return Screens
