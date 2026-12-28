-- Palettes, chrome style, type and the wallpaper state, shared by every surface.
local Config = require("config")

local P = Config.paths
local Cfg = Config.C

local function read_text(path)
  if type(__read) ~= "function" then return nil end
  return __read(path)
end

local function decode_table(text)
  if type(text) ~= "string" or #text == 0 then return nil end
  local ok, v = pcall(json.decode, text)
  if ok and type(v) == "table" then return v end
  return nil
end

local function read_json(path)
  return decode_table(read_text(path))
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

local PRESETS = {
  { kind = "dark", name = "monochrome", label = "Monochrome" },
  { kind = "dark", name = "obsidian", label = "Obsidian" },
  { kind = "dark", name = "gray", label = "Gray" },
  { kind = "dark", name = "deepblue", label = "Deep Blue" },
  { kind = "dark", name = "emerald", label = "Emerald" },
  { kind = "dark", name = "goldenamber", label = "Golden Amber" },
  { kind = "dark", name = "fierysunset", label = "Fiery Sunset" },
  { kind = "dark", name = "rosepink", label = "Rose Pink" },
  { kind = "dark", name = "blood", label = "Blood" },
  { kind = "white", name = "mocha", label = "Mocha" },
  { kind = "white", name = "macchiato", label = "Macchiato" },
}

local FALLBACK = {
  name = "monochrome", label = "Monochrome", kind = "dark",
  accent = "#e0e0e0", accentHover = "#f0f0f0", critical = "#ef4444", warning = "#eab308",
  info = "#808080", good = "#7bc379", fg = "#d4d4d4", fgSub = "#9ca3af",
  bg = "#1b1b1f", surface = "#252525", surfaceHover = "#2e2e36",
}

local function loadPreset(kind, name)
  local file = P.config .. "/themes/" .. kind .. "/" .. name .. ".json"
  local pal = read_json(file)
  if not pal or not pal.accent then return nil end
  pal.kind, pal.name = kind, name
  return pal
end

local function enrich(p)
  local out = {}
  for k, v in pairs(FALLBACK) do out[k] = v end
  for k, v in pairs(p or {}) do out[k] = v end
  if not out.accentHover then out.accentHover = out.accent end
  out.kind = out.kind or "dark"
  out.name = out.name or "monochrome"
  out.label = out.label or out.name
  return out
end

local function hexrgb(hex)
  hex = tostring(hex or "#000000"):gsub("^#", "")
  if #hex == 3 then hex = hex:sub(1, 1) .. hex:sub(1, 1) .. hex:sub(2, 2) .. hex:sub(2, 2) .. hex:sub(3, 3) .. hex:sub(3, 3) end
  local r = tonumber(hex:sub(1, 2), 16) or 0
  local g = tonumber(hex:sub(3, 4), 16) or 0
  local b = tonumber(hex:sub(5, 6), 16) or 0
  return r, g, b
end
local function hex2(n)
  n = math.max(0, math.min(255, math.floor(n + 0.5)))
  return string.format("%02x", n)
end
local function rgbhex(r, g, b)
  return "#" .. hex2(r) .. hex2(g) .. hex2(b)
end

local function mix(a, b, k)
  local r1, g1, b1 = hexrgb(a)
  local r2, g2, b2 = hexrgb(b)
  k = k or 0.5
  return rgbhex(r1 + (r2 - r1) * k, g1 + (g2 - g1) * k, b1 + (b2 - b1) * k)
end

local M = { presets = PRESETS }

local saved
local stateText = read_text(P.stateFile)
if stateText ~= nil then
  saved = decode_table(stateText)
else
  -- Quickshell kept state.json next to config.json before the move to XDG state.
  local legacy = P.legacyStateFile or ((P.configDir or P.config or "") .. "/state.json")
  saved = read_json(legacy)
end
saved = saved or {}
local kind, name, label, pal, wall, wallStill = "dark", "monochrome", "Monochrome", enrich(FALLBACK), "", ""
if saved.name == "wall" and saved.accent then
  kind, name, label = "wall", "wall", "From wall"
  pal = enrich(saved)
  wall = saved.wall or ""
  wallStill = saved.wallStill or wall
elseif saved.kind and saved.name then
  local p = loadPreset(saved.kind, saved.name)
  if p then
    kind, name, label, pal = saved.kind, saved.name, p.label or saved.name, enrich(p)
    wall, wallStill = saved.wall or "", saved.wallStill or ""
  end
end

local T = state { kind = kind, name = name, label = label, pal = pal, wall = wall, wallStill = wallStill }
M.C = T

local function apply_bloodshell_theme(p)
  theme {
    bg = p.bg, surface = p.surface, raised = p.surfaceHover, ink = p.fg, muted = p.fgSub,
    line = M.alpha(p.fg, 0.16), accent = p.accent, on_accent = p.bg, soft = M.alpha(p.accent, 0.14), on_soft = p.fg,
    danger = p.critical, warning = p.warning, success = p.good, shadow = "#00000080",
  }
end

function M.applyPalette(p)
  local e = enrich(p)
  T.pal = e
  apply_bloodshell_theme(e)
end

function M.alpha(hex, a)
  local r, g, b = hexrgb(hex)
  return rgbhex(r, g, b) .. hex2((a or 1) * 255)
end
function M.mix(a, b, k) return mix(a, b, k) end
function M.lighten(hex, k) return mix(hex, "#ffffff", k or 0.1) end
function M.darken(hex, k) return mix(hex, "#000000", k or 0.1) end
function M.hexOf(c) return c end

apply_bloodshell_theme(T.pal)

function M.colors() return T.pal end
function M.kind() return T.kind end
function M.name() return T.name end
function M.label() return T.label end
function M.fromWall() return T.name == "wall" end
function M.wall() return T.wall end
function M.wallStill() return T.wallStill end

function M.preset(kind, name)
  for _, p in ipairs(PRESETS) do
    if p.kind == kind and p.name == name then
      local pal = loadPreset(kind, name) or FALLBACK
      pal.kind, pal.name, pal.label = kind, name, p.label
      return enrich(pal)
    end
  end
end

function M.writeState()
  local out = {
    kind = T.kind, name = T.name, label = T.label,
    accent = T.pal.accent, accentHover = T.pal.accentHover, critical = T.pal.critical,
    warning = T.pal.warning, info = T.pal.info, good = T.pal.good,
    fg = T.pal.fg, fgSub = T.pal.fgSub, bg = T.pal.bg, surface = T.pal.surface, surfaceHover = T.pal.surfaceHover,
  }
  if T.wall ~= "" then out.wall = T.wall end
  if T.wallStill ~= "" then out.wallStill = T.wallStill end
  file.write(P.stateFile, json.encode(out) .. "\n")
end

function M.setTheme(kind, name)
  if name == "wall" or (kind == "wall" and (name == "" or name == nil)) then
    local wallmod = require("wall")
    wallmod.sample()
    return M.snapshot()
  end
  local p = M.preset(kind, name)
  if not p then return M.snapshot() end
  T.kind, T.name, T.label = kind, name, p.label
  M.applyPalette(p)
  M.writeState()
  local wallmod = require("wall")
  wallmod.paint(kind, name)
  return M.snapshot()
end

function M.applyWallJson(d)
  if type(d) ~= "table" or not d.accent then return end
  d.kind, d.name, d.label = "wall", "wall", "From wall"
  if d.wall then T.wall = d.wall end
  T.wallStill = d.wallStill or d.wall or T.wall
  T.kind, T.name, T.label = "wall", "wall", "From wall"
  M.applyPalette(d)
  M.writeState()
end

function M.applyWallMedia(d)
  if type(d) ~= "table" then return end
  if d.wall then T.wall = d.wall end
  if d.wallStill then T.wallStill = d.wallStill elseif d.wall then T.wallStill = d.wall end
end

function M.snapshot()
  local p = T.pal
  return {
    kind = T.kind, name = T.name, label = T.label,
    accent = p.accent, accentHover = p.accentHover, critical = p.critical, warning = p.warning,
    info = p.info, good = p.good, fg = p.fg, fgSub = p.fgSub, bg = p.bg, surface = p.surface, surfaceHover = p.surfaceHover,
    wallDir = P.wallsDir, wall = T.wall, wallStill = T.wallStill, sampleWall = Cfg.theme.sampleWall,
  }
end

---------------------------------------------------------------- style and type

local STYLE_KEYS = { "minimal", "chrome" }
local STYLE_ROWS = {
  { key = "minimal", label = "MINIMAL", blurb = "Quiet 1px planes across the shell." },
  { key = "chrome", label = "CHROME", blurb = "Chips and marked rails. Palettes unchanged." },
}
M.styles = STYLE_ROWS
M.styleKeys = STYLE_KEYS

function M.normStyle(id)
  local s = tostring(id or ""):lower()
  if s == "tanjun" or s == "minimal" then return "minimal" end
  if s == "panel" or s == "chrome" then return "chrome" end
  return "chrome"
end
function M.style() return M.normStyle(Cfg.appearance.style) end
function M.chrome() return M.style() == "chrome" end
function M.setStyle(id)
  local nextv = M.normStyle(id)
  Config.set("appearance", "style", nextv == "chrome" and "" or nextv)
end

function M.barEdge()
  local e = tostring(Cfg.appearance.barEdge or ""):lower()
  if e == "top" or e == "bottom" or e == "left" or e == "right" then return e end
  return "top"
end
function M.barVertical() local e = M.barEdge(); return e == "left" or e == "right" end
M.barHeight = 28
function M.barThickness() return M.barVertical() and 40 or M.barHeight end
function M.setBarEdge(id)
  local e = tostring(id or ""):lower()
  if e ~= "top" and e ~= "bottom" and e ~= "left" and e ~= "right" then e = "top" end
  Config.set("appearance", "barEdge", e == "top" and "" or e)
end

function M.glass() return Cfg.appearance.glass ~= false end
function M.glassSurface() return M.alpha(T.pal.bg, 0.6) end
function M.hoverMenus() return Cfg.appearance.hoverMenus ~= false end

M.radius = 1
function M.panelStyle() return M.chrome() end
function M.pip() return M.chrome() end
function M.sliderGlow() return M.chrome() end
function M.pillToggle() return M.chrome() end
function M.chipBorder() return M.chrome() and 1 or 0 end
function M.barRule() return M.chrome() and 1 or 0 end
function M.attachBorderWidth() return M.chrome() and 1 or 0 end
function M.captionTracking() return M.chrome() and 2 or 0 end
function M.brandTracking() return M.chrome() and 4 or 0 end
function M.titleTracking() return M.chrome() and 3 or 0 end
function M.chipTracking() return M.chrome() and 1 or 0 end
function M.cardPad() return M.chrome() and 28 or 20 end
function M.hairline() return M.alpha(T.pal.fg, 0.16) end
function M.planeBorder() return M.chrome() and T.pal.accent or M.hairline() end
function M.popBorder() return M.chrome() and T.pal.accent or M.hairline() end
function M.attachBorder() return M.popBorder() end
function M.barLine() return M.chrome() and M.attachBorder() or "transparent" end
function M.caption() return M.chrome() and T.pal.accent or T.pal.fgSub end
function M.hot() return M.chrome() and M.alpha(T.pal.accent, 0.10) or T.pal.surfaceHover end
function M.hotSoft() return M.chrome() and M.alpha(T.pal.accent, 0.08) or T.pal.surfaceHover end
function M.wash(c, a) return M.alpha(c, a) end

function M.fontPx()
  local n = tonumber(Cfg.appearance.fontPx) or 0
  return n > 0 and n or 13
end
function M.fontUi() return (Cfg.appearance.fontUi and Cfg.appearance.fontUi ~= "") and Cfg.appearance.fontUi or "JetBrains Mono" end
function M.fontJp() return (Cfg.appearance.fontJp and Cfg.appearance.fontJp ~= "") and Cfg.appearance.fontJp or "Noto Sans CJK JP" end
function M.fontIcons() return (Cfg.appearance.fontIcons and Cfg.appearance.fontIcons ~= "") and Cfg.appearance.fontIcons or "Symbols Nerd Font" end
function M.fontSeal() return "Tanjun Seal" end
M.tan = "単"
M.jun = "純"

function M.hasCjk(text)
  local s = tostring(text or "")
  for i = 1, #s do
    local b = s:byte(i)
    if b >= 0xE3 and b <= 0xE9 then return true end
  end
  return false
end
function M.fontFor(text)
  if M.hasCjk(text) then return M.fontJp() end
  return M.fontUi()
end
function M.typeCaption() return math.max(10, M.fontPx() - 2) end
function M.typeBody() return M.fontPx() end
function M.typeTitle() return M.fontPx() + 3 end
function M.typeDisplay() return math.floor(M.fontPx() * 4 + 0.5) end
function M.typeSeal() return M.fontPx() + 5 end
M.pad = 14
M.gap = 8

return M
