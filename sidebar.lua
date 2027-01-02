-- Sidebar drawer: session, player, host metrics, desk controls, skins and the wallpaper picker.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Clock = require("clock")
local Wall = require("wall")
local Compositor = require("compositor")

local GLYPH = {
  lock = "", logout = "󰍃", reboot = "󰜉", poweroff = "",
  cpu = "", ram = "", wifi = "󰤨", offline = "󰤭", down = "", up = "",
  kill = "󰅖", volume = "", muted = "", mic = "", brightness = "󰃠", battery = "",
  folder = "󰉋", video = "󰎁", music = "", pause = "", play = "", prev = "", next = "",
}

local S = state {
  cpuOpen = false,
  memOpen = false,
  memTop = {},
  memLoading = false,
  netOpen = true,
  presetsOpen = false,
  entries = {},
  folder = "",
  loading = false,
}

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
local function uiFont() return read(Theme, "fontUi") or "JetBrains Mono" end
local function iconFont() return read(Theme, "fontIcons") or "Symbols Nerd Font" end
local function sealFont() return read(Theme, "fontSeal") or uiFont() end
local function typeSize(key, fallback) return number(Theme[key], fallback) end

local function fontFor(text)
  if type(Theme.fontFor) == "function" then
    local ok, f = pcall(Theme.fontFor, tostring(text or ""))
    if ok and type(f) == "string" and f ~= "" then return f end
  end
  return uiFont()
end

local function cardBorder(c)
  local chrome = type(Theme.chrome) == "function" and Theme.chrome()
  if chrome then return c.accent or "#ffffff" end
  if type(Theme.hairline) == "function" then return Theme.hairline() end
  return Theme.alpha(c.fg or "#d4d4d4", 0.16)
end

local function hot() return type(Theme.hot) == "function" and Theme.hot() or colors().surfaceHover end
local function hotSoft() return type(Theme.hotSoft) == "function" and Theme.hotSoft() or colors().surfaceHover end

local function ghost(label, on_click, opts)
  opts = opts or {}
  local c = colors()
  local active = opts.active == true
  local b = {
    key = opts.key,
    h = opts.h or 28, pad_x = opts.pad_x or 10,
    radius = radius(), animate = Motion.fast,
    bg = active and hotSoft() or opts.bg,
    hover_bg = hot(), hover_color = c.accent,
    color = opts.color or (active and c.accent or c.fg),
    size = opts.size or typeSize("typeCaption", 11),
    font = opts.font or uiFont(),
    weight = opts.weight,
    text = label,
    on_click = on_click,
  }
  if opts.grow then b.grow = opts.grow end
  if opts.w then b.w = opts.w end
  if opts.border then
    b.border = opts.border_color or Theme.hairline()
    b.border_width = 1
  end
  return button(b)
end

local function iconBtn(glyph, on_click, opts)
  opts = opts or {}
  local c = colors()
  local active = opts.active == true
  return button {
    w = opts.w or 28, h = opts.h or 28, pad_x = 0,
    radius = radius(), animate = Motion.fast,
    bg = active and hotSoft() or opts.bg,
    hover_bg = hot(), hover_color = c.accent,
    color = opts.color or (active and c.accent or c.fg),
    opacity = opts.opacity,
    cursor = opts.enabled == false and "default" or "pointer",
    text = glyph, font = iconFont(), size = opts.size or 15,
    on_click = on_click,
  }
end

local function block(title, children)
  local c = colors()
  local out = {
    gap = 8, pad = 10, align = "stretch",
    bg = c.surface, border = cardBorder(c), border_width = 1, radius = radius(),
  }
  out[#out + 1] = text {
    title, size = typeSize("typeCaption", 11), weight = 600,
    color = (type(Theme.chrome) == "function" and Theme.chrome()) and c.accent or c.fgSub,
    font = uiFont(),
  }
  for _, child in ipairs(children or {}) do
    if child then out[#out + 1] = child end
  end
  return col(out)
end

local function square_slider(opts)
  local c = colors()
  local r = radius()
  local value = tonumber(opts.value) or 0
  if value ~= value or value < 0 then value = 0 elseif value > 1 then value = 1 end
  local fill = opts.color or c.accent
  local thumb = tonumber(opts.knob) or 12
  local track_h = 4
  local step = tonumber(opts.step) or 0.05
  local function norm(v)
    v = tonumber(v) or 0
    if v < 0 then return 0 elseif v > 1 then return 1 end
    return v
  end
  local function change(v)
    v = norm(v)
    if opts.on_change then opts.on_change(v) end
  end
  return stack {
    key = opts.key,
    h = tonumber(opts.h) or 16,
    cursor = "pointer",
    on_drag = function(x, _, stage)
      if stage == "end" then
        if opts.on_done then opts.on_done(norm(x)) end
      else
        change(x)
      end
    end,
    on_wheel = function(dy)
      local v = norm(value - (tonumber(dy) or 0) * step)
      change(v)
      if opts.on_done then opts.on_done(v) end
    end,
    row {
      w_frac = 1, h = track_h, valign = "center",
      bg = opts.track or c.bg, radius = r,
    },
    row {
      w_frac = value, h = track_h, valign = "center",
      bg = fill, radius = r, animate = Motion.fast, ease = "out",
      justify = "end", align = "center",
      row {
        x = thumb / 2,
        w = thumb, h = thumb,
        bg = opts.knob_color or c.fg,
        border = c.bg,
        border_width = 1,
        radius = r,
      },
    },
  }
end

local function meterRow(opts)
  local c = colors()
  local danger = opts.danger == true
  local ratio = tonumber(opts.ratio) or 0
  if ratio ~= ratio or ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
  local color = danger and c.critical or (opts.color or c.accent)
  local r = radius()
  local out = { key = opts.key, gap = 4, align = "stretch" }
  if opts.grow then out.grow = opts.grow end
  if opts.w then out.w = opts.w end
  if opts.on_click then
    out.on_click = opts.on_click
    out.cursor = "pointer"
  end
  local head = { gap = 6, align = "center" }
  if opts.icon then
    head[#head + 1] = icon { opts.icon, size = 12, font = iconFont(), color = danger and c.critical or c.fg }
  end
  local hasLabel = opts.label ~= nil and opts.label ~= ""
  local hasValue = opts.value ~= nil and opts.value ~= ""
  head[#head + 1] = text {
    hasLabel and opts.label or opts.value or "",
    grow = 1, shrink = 1, lines = 1, tnum = true,
    size = 11, font = opts.font or uiFont(),
    color = danger and c.critical or c.fg,
  }
  if hasLabel and hasValue then
    head[#head + 1] = text {
      opts.value, size = 11, font = opts.font or uiFont(), tnum = true,
      color = danger and c.critical or c.fgSub,
    }
  end
  out[#out + 1] = row(head)
  if opts.interactive then
    out[#out + 1] = square_slider {
      key = opts.key and (opts.key .. "-slider") or nil,
      value = ratio, color = color, track = c.bg,
      knob_color = c.fg, on_change = opts.on_change,
    }
  else
    out[#out + 1] = meter {
      value = ratio, h = 6, radius = r, color = color, track = c.bg, animate = Motion.fast,
    }
  end
  return col(out)
end

local function formatRate(bits)
  bits = tonumber(bits) or 0
  if bits < 0 then bits = 0 end
  if bits >= 1e9 then return string.format("%.1f Gb/s", bits / 1e9) end
  if bits >= 1e6 then return string.format("%.1f Mb/s", bits / 1e6) end
  if bits >= 1e3 then return string.format("%.0f kb/s", bits / 1e3) end
  return string.format("%.0f b/s", bits)
end

local function clockText(key, fallback)
  local v = read(Clock, key)
  if type(v) == "number" then v = tostring(v) end
  if type(v) == "string" and v ~= "" then return v end
  return fallback
end

local function wallPath(key, fallbackKey)
  local v = read(Wall, key)
  if type(v) == "string" and v ~= "" then return v end
  local p = Config.paths and Config.paths[fallbackKey]
  return type(p) == "string" and p or ""
end

local function prettyPath(path)
  path = tostring(path or "")
  local home = (Config.paths and Config.paths.home) or env.HOME or ""
  if home ~= "" and path:sub(1, #home) == home then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

local distroCache = nil
local function distroLabel()
  if distroCache ~= nil then return distroCache end
  if type(__read) ~= "function" then return "" end
  local text = __read("/etc/os-release") or ""
  local pretty, name, id = "", "", ""
  for line in tostring(text):gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k then
      v = (v or ""):gsub('^"', ""):gsub('"$', ""):gsub("^'", ""):gsub("'$", "")
      if k == "PRETTY_NAME" then pretty = v
      elseif k == "NAME" then name = v
      elseif k == "ID" then id = v end
    end
  end
  distroCache = pretty ~= "" and pretty or (name ~= "" and name or id)
  return distroCache
end

local function kernelLabel()
  local k = tostring(system.kernel or "")
  if k ~= "" then return k end
  if type(__read) == "function" then
    local raw = __read("/proc/sys/kernel/osrelease") or ""
    return (tostring(raw):match("^%s*(.-)%s*$")) or ""
  end
  return ""
end

local function vpnName()
  local ok, P = pcall(require, "popouts")
  if ok and type(P) == "table" and P.vpn then
    local n = P.vpn.name
    if type(n) == "function" then n = n() end
    return tostring(n or "")
  end
  return ""
end

local function parentPath(path)
  path = tostring(path or "")
  if path == "" or path == "/" then return "/" end
  local trimmed = path:gsub("/+$", "")
  if trimmed == "" then return "/" end
  local up = trimmed:match("^(.*)/[^/]+$")
  if up == nil then return trimmed end
  if up == "" then return "/" end
  return up
end

local function loadFolder(folder)
  folder = tostring(folder or "")
  if folder == "" then return end
  S.folder = folder
  S.loading = true
  S.entries = {}
  if type(Wall.listDir) ~= "function" then
    S.loading = false
    return
  end
  local requested = folder
  local ok = pcall(Wall.listDir, requested, function(list)
    if S.folder ~= requested then return end
    local entries = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
      if type(e) == "table" then
        local name = type(e.name) == "string" and e.name or nil
        if not name then
          local path = type(e.path) == "string" and e.path or ""
          name = path:match("([^/]+)$") or ""
        end
        if name ~= "" and name:sub(1, 1) ~= "." then entries[#entries + 1] = e end
      end
    end
    S.entries = entries
    S.loading = false
  end)
  if not ok then
    S.entries = {}
    S.loading = false
  end
end

local function goFolder(path)
  if type(path) ~= "string" or path == "" then return end
  Ui.setWallFolder(path)
  loadFolder(path)
end

local function headerBlock(c)
  local user = env.USER or env.LOGNAME or ""
  local dateShort = clockText("dateShort", time.format("%d.%m"))
  local distro = distroLabel()
  local kernel = kernelLabel()
  local machine = ""
  if distro ~= "" and kernel ~= "" then
    machine = distro .. "  ·  " .. kernel
  elseif distro ~= "" then
    machine = distro
  elseif kernel ~= "" then
    machine = kernel
  end
  local subline = dateShort
  if machine ~= "" then subline = subline .. "  ·  " .. machine end
  local sealSize = typeSize("typeSeal", 18)
  local seal = col {
    gap = 0, align = "center", justify = "center",
    text { read(Theme, "tan") or "単", font = sealFont(), size = sealSize, color = c.accent, text_align = "center" },
    text { read(Theme, "jun") or "純", font = sealFont(), size = sealSize, color = c.accent, text_align = "center" },
  }
  local buttons = row { gap = 2, align = "center" }
  local function sessionBtn(key, glyph, fn, size)
    local b = iconBtn(glyph, fn, { w = 28, h = 28, size = size or 15 })
    b.key = key
    return b
  end
  buttons[#buttons + 1] = sessionBtn("session-lock", GLYPH.lock, function() require("lock").request() end, 14)
  buttons[#buttons + 1] = sessionBtn("session-logout", GLYPH.logout, function() Compositor.exitSession() end)
  buttons[#buttons + 1] = sessionBtn("session-reboot", GLYPH.reboot, function() exec({ "systemctl", "reboot" }) end)
  buttons[#buttons + 1] = sessionBtn("session-poweroff", GLYPH.poweroff, function()
    Ui.closeMenus()
    exec({ "systemctl", "poweroff" })
  end)
  local info = col {
    gap = 2, grow = 1, shrink = 1, align = "stretch",
    row {
      gap = 2, align = "center",
      text { user, grow = 1, shrink = 1, lines = 1, size = typeSize("typeBody", 13), weight = 600, color = c.fg, font = fontFor(user) },
      buttons,
    },
    text { subline, lines = 1, size = typeSize("typeCaption", 11), color = c.fgSub, font = uiFont() },
  }
  return row { gap = 10, align = "center", seal, info }
end

local function playerCard(c)
  local p
  for _, pl in ipairs(media.players or {}) do
    if pl.status == "Playing" then p = pl; break end
    if not p then p = pl end
  end
  local title, artist = "nothing playing", ""
  if p then
    title = (p.title and p.title ~= "") and p.title or (p.identity or "")
    if title == "" then title = "nothing playing" end
    artist = p.artist or ""
  end
  local art = stack {
    w = 64, h = 64, align = "center", clip = true,
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = radius(),
  }
  if p and p.art and p.art ~= "" then
    art[#art + 1] = image { src = p.art, w = 64, h = 64, fit = "cover" }
  else
    art[#art + 1] = icon { GLYPH.music, size = 20, color = c.fgSub, font = iconFont() }
  end
  local info = col {
    gap = 2, grow = 1, shrink = 1, align = "stretch",
    text { title, lines = 1, size = typeSize("typeBody", 13), weight = 500, color = p and c.fg or c.fgSub, font = fontFor(title) },
  }
  if artist ~= "" then
    info[#info + 1] = text { artist, lines = 1, size = typeSize("typeCaption", 11), color = c.fgSub, font = fontFor(artist) }
  end
  local pc = { gap = 12, align = "center" }
  pc[#pc + 1] = art
  pc[#pc + 1] = info
  if p then
    local function tbtn(glyph, can, act, color)
      return button {
        w = 28, h = 28, pad_x = 0, radius = radius(), animate = Motion.fast,
        opacity = can and 1 or 0.35,
        cursor = can and "pointer" or "default",
        hover_bg = can and hot() or nil,
        color = color or (can and c.fg or c.fgSub),
        text = glyph, font = iconFont(), size = 12,
        on_click = function() if can then act() end end,
      }
    end
    local canPrev = p.can_previous == true
    local canPlay = p.can_play == true
    local canNext = p.can_next == true
    local transport = {
      gap = 2, align = "center",
      tbtn(GLYPH.prev, canPrev, function() media.previous(p.id) end),
      tbtn(p.status == "Playing" and GLYPH.pause or GLYPH.play, canPlay, function() media.play_pause(p.id) end, c.accent),
      tbtn(GLYPH.next, canNext, function() media.next(p.id) end),
    }
    pc[#pc + 1] = row(transport)
  end
  return row(pc)
end

local memScanToken = 0
local function loadMemoryReport()
  memScanToken = memScanToken + 1
  local token = memScanToken
  S.memLoading = true
  local ok = pcall(system.top_memory, function(list)
    if token ~= memScanToken then return end
    S.memTop = type(list) == "table" and list or {}
    S.memLoading = false
  end)
  if not ok then S.memLoading = false end
end

local function hostBlock(c)
  local cpu = tonumber(system.cpu) or 0
  local mem = system.memory or {}
  local used = tonumber(mem.used) or 0
  local total = tonumber(mem.total) or 0
  local ratio = tonumber(mem.ratio) or (total > 0 and used / total or 0)
  local gib = 1024 * 1024 * 1024
  local ramText = total > 0 and string.format("%.1f / %.1f GiB", used / gib, total / gib) or "—"
  local innerW = math.max(120, 320 - 2 * pad() - 20)
  local halfW = math.floor((innerW - 12) / 2)
  local cpuMeter = meterRow {
    key = "host-cpu", icon = GLYPH.cpu, value = string.format("%.0f%%", cpu), ratio = cpu / 100,
    danger = cpu >= 90, w = halfW,
    on_click = function() S.cpuOpen = not S.cpuOpen end,
  }
  local ramMeter = meterRow {
    key = "host-ram", icon = GLYPH.ram, value = ramText, ratio = ratio, danger = ratio >= 0.9, w = halfW,
    on_click = function()
      S.memOpen = not S.memOpen
      if S.memOpen then
        loadMemoryReport()
      else
        memScanToken = memScanToken + 1
        S.memLoading = false
      end
    end,
  }
  local rows = { row { gap = 12, align = "start", cpuMeter, ramMeter } }

  if S.cpuOpen then
    local cores = system.cores or {}
    local n = #cores
    local tip = n > 0 and (n == 1 and "1 thread" or (n .. " threads")) or "cpu"
    if system.sensors and system.sensors.mhz and system.sensors.mhz > 0 then
      tip = tip .. " · " .. tostring(math.floor(system.sensors.mhz + 0.5)) .. " MHz"
    end
    rows[#rows + 1] = text { tip, lines = 1, size = 10, color = c.fgSub, font = uiFont() }
    if n > 0 then
      local list = { gap = 3, align = "stretch" }
      for i, v in ipairs(cores) do
        local pct = tonumber(v) or 0
        local coreRatio = pct / 100
        if coreRatio ~= coreRatio or coreRatio < 0 then coreRatio = 0 elseif coreRatio > 1 then coreRatio = 1 end
        local danger = pct >= 90
        list[#list + 1] = row {
          key = "core-" .. tostring(i), gap = 6, align = "center",
          text { tostring(i - 1), w = 18, size = 10, color = c.fgSub, font = uiFont(), tnum = true },
          meter { value = coreRatio, grow = 1, h = 4, radius = radius(), color = danger and c.critical or c.accent, track = c.bg, animate = Motion.fast },
          text { string.format("%.0f", pct), w = 24, size = 10, text_align = "end", color = danger and c.critical or c.fg, font = uiFont(), tnum = true },
        }
      end
      rows[#rows + 1] = col(list)
    end
  end

  if S.memOpen then
    local mb = 1024 * 1024
    local usedMB = used / mb
    local totalMB = total / mb
    local freeMB = math.max(0, totalMB - usedMB)
    local swapUsedMB = (tonumber(mem.swap_used) or 0) / mb
    local swapTotalMB = (tonumber(mem.swap_total) or 0) / mb
    rows[#rows + 1] = text {
      string.format("RAM %.0f / %.0f MB  ·  %.1f%% used", usedMB, totalMB, ratio * 100),
      lines = 1, size = 10, color = c.fgSub, font = uiFont(), tnum = true,
    }
    rows[#rows + 1] = text {
      string.format("free %.0f MB  ·  swap %.0f / %.0f MB", freeMB, swapUsedMB, swapTotalMB),
      lines = 1, size = 10, color = c.fgSub, font = uiFont(), tnum = true,
    }
    if S.memLoading then
      rows[#rows + 1] = row {
        h = 18, gap = 6, align = "center",
        spinner { size = 12, color = c.accent },
        text { "measuring programs…", lines = 1, size = 10, color = c.fgSub, font = uiFont() },
      }
    elseif #(S.memTop or {}) > 0 then
      rows[#rows + 1] = text {
        "top programs · PSS", lines = 1, size = 10, color = c.fgSub, font = uiFont(),
      }
      for i, item in ipairs(S.memTop) do
        local name = item and tostring(item.name or "?") or "?"
        local value = item and tonumber(item.memory) or 0
        rows[#rows + 1] = row {
          key = "memproc-" .. tostring(i), h = 18, gap = 6, align = "center",
          text { name, grow = 1, shrink = 1, lines = 1, size = 11, color = c.fg, font = fontFor(name), elide = true },
          text {
            string.format("%.1f MB", value / mb), w = 66, size = 11,
            text_align = "end", color = c.fgSub, font = uiFont(), tnum = true,
          },
        }
      end
    else
      rows[#rows + 1] = text {
        "no program memory report", lines = 1, size = 10, color = c.fgSub, font = uiFont(),
      }
    end
  end

  local connected = network.wifi_connected == true or network.wired_connected == true
  local netText
  if network.wifi_connected == true then
    netText = (network.ssid and network.ssid ~= "") and network.ssid or "wifi"
  elseif network.wired_connected == true then
    local iface = network.interface
    netText = (iface and iface ~= "") and ("wired · " .. iface) or "wired"
  elseif not network.available then
    netText = "no network"
  elseif network.state and network.state ~= "" and network.state ~= "disconnected" then
    netText = network.state
  else
    netText = "offline"
  end
  local vpn = vpnName()
  local vpnUp = vpn ~= ""
  if vpnUp then netText = netText .. "  ·  vpn " .. vpn end
  local netColor = vpnUp and c.accent or (connected and c.fg or c.fgSub)
  local netHead = row {
    gap = 8, align = "center",
    button {
      key = "sidebar-net-toggle",
      w = 16, h = 16, pad_x = 0, radius = radius(), animate = Motion.fast,
      bg = "transparent", hover_bg = hot(), hover_color = c.accent,
      cursor = "pointer",
      color = netColor,
      text = connected and GLYPH.wifi or GLYPH.offline,
      font = iconFont(), size = 13,
      on_click = function() S.netOpen = not S.netOpen end,
    },
    text { netText, lines = 1, size = 12, color = netColor, grow = 1, shrink = 1, font = fontFor(netText) },
  }
  local netBlock = { gap = 4, align = "stretch", netHead }
  if S.netOpen then
    netBlock[#netBlock + 1] = row { gap = 12, align = "center",
      row { gap = 6, align = "center", w = halfW,
        icon { GLYPH.down, size = 12, font = iconFont(), color = c.fg },
        text { formatRate(network.down), lines = 1, size = 11, color = c.fg, grow = 1, shrink = 1, font = uiFont(), tnum = true },
      },
      row { gap = 6, align = "center", w = halfW,
        icon { GLYPH.up, size = 12, font = iconFont(), color = c.fg },
        text { formatRate(network.up), lines = 1, size = 11, color = c.fg, grow = 1, shrink = 1, font = uiFont(), tnum = true },
      },
    }
  end
  rows[#rows + 1] = col(netBlock)

  local procs = system.processes or {}
  for i = 1, math.min(#procs, 6) do
    local pr = procs[i] or {}
    local pid = tonumber(pr.pid) or 0
    local cpuPct = tonumber(pr.cpu) or 0
    local name = pr.name and tostring(pr.name) or ""
    local tail
    if pid > 1 then
      tail = iconBtn(GLYPH.kill, function()
        exec({ "kill", "-TERM", tostring(pid) })
      end, { w = 18, h = 18, size = 11, color = c.fgSub })
    else
      tail = row { w = 18, h = 18 }
    end
    rows[#rows + 1] = row {
      key = "proc-" .. tostring(pid ~= 0 and pid or i), h = 18, gap = 6, align = "center",
      text { name, grow = 1, shrink = 1, lines = 1, size = 11, color = c.fg, font = fontFor(name) },
      text { string.format("%.0f", cpuPct), w = 36, size = 11, text_align = "end", color = c.fgSub, font = uiFont(), tnum = true },
      tail,
    }
  end

  return block("host", rows)
end

local function deskBlock(c, monitor)
  local rows = {}
  if audio.available then
    local muted = audio.muted == true
    local vol = tonumber(audio.volume) or 0
    if vol < 0 then vol = 0 elseif vol > 1 then vol = 1 end
    rows[#rows + 1] = meterRow {
      key = "desk-audio", icon = muted and GLYPH.muted or GLYPH.volume, label = "audio",
      value = muted and "muted" or string.format("%.0f%%", math.floor(vol * 100 + 0.5)),
      ratio = vol, danger = muted, interactive = true,
      on_change = function(v) audio.set_volume(v) end,
    }
    if audio.source ~= nil then
      local mm = audio.mic_muted == true
      local mv = tonumber(audio.mic_volume) or 0
      if mv < 0 then mv = 0 elseif mv > 1 then mv = 1 end
      rows[#rows + 1] = meterRow {
        key = "desk-mic", icon = GLYPH.mic, label = "mic",
        value = mm and "muted" or string.format("%.0f%%", math.floor(mv * 100 + 0.5)),
        ratio = mv, danger = mm, interactive = true,
        on_change = function(v) audio.set_mic_volume(v) end,
      }
    end
  end
  local lightOn = brightness.available == true
  local bpct = tonumber(brightness.percent) or 0
  if bpct < 0 then bpct = 0 elseif bpct > 100 then bpct = 100 end
  rows[#rows + 1] = meterRow {
    key = "desk-light", icon = GLYPH.brightness, label = "light",
    value = lightOn and string.format("%.0f%%", math.floor(bpct + 0.5)) or "—",
    ratio = lightOn and bpct / 100 or 0, interactive = lightOn,
    on_change = function(v)
      brightness.set(math.max(1, math.min(100, math.floor(v * 100 + 0.5))))
    end,
  }
  if battery.available then
    local pct = tonumber(battery.percent) or 0
    if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
    local charging = battery.charging == true
    rows[#rows + 1] = meterRow {
      key = "desk-battery", icon = GLYPH.battery, label = charging and "charging" or "battery",
      value = string.format("%.0f%%", math.floor(pct + 0.5)),
      ratio = pct / 100, danger = pct <= 15 and not charging,
    }
  end
  rows[#rows + 1] = ghost(Ui.dnd and "dnd · on" or "dnd · off", function() Ui.toggleDnd() end, { key = "desk-dnd", active = Ui.dnd == true, h = 30 })
  rows[#rows + 1] = ghost("settings", function() Ui.openSettingsPage("system", monitor and monitor.name or nil) end, { key = "desk-settings", h = 30 })
  return block("desk", rows)
end

local function skinsBlock(c)
  local rows = {}
  local fromWall = type(Theme.fromWall) == "function" and Theme.fromWall() == true
  rows[#rows + 1] = row { gap = 4, align = "center",
    ghost("From wall", function()
      S.presetsOpen = false
      Theme.setTheme("wall", "wall")
    end, { key = "skin-from-wall", active = fromWall, grow = 1 }),
    ghost("pick", function() Ui.openWalls() end, { key = "skin-pick", active = Ui.wallsOpen == true, w = 52, pad_x = 4 }),
  }
  local sample = Config.C.theme.sampleWall ~= false
  rows[#rows + 1] = ghost(sample and "colors · pull" or "colors · keep", function()
    Config.update("theme", { sampleWall = not (Config.C.theme.sampleWall ~= false) })
  end, { key = "skin-sample", active = sample, h = 28 })
  local presetsOpen = S.presetsOpen == true
  local label = read(Theme, "label") or ""
  local textLabel
  if presetsOpen then
    textLabel = "presets  ▾"
  elseif not fromWall and label ~= "" then
    textLabel = "presets  ·  " .. tostring(label)
  else
    textLabel = "presets  ▸"
  end
  rows[#rows + 1] = ghost(textLabel, function() S.presetsOpen = not S.presetsOpen end, {
    key = "skin-presets",
    active = presetsOpen or not fromWall,
    color = not fromWall and c.accent or c.fgSub,
    h = 28,
  })
  if presetsOpen then
    local grid = { wrap = true, gap = 4, align = "center" }
    local kind = read(Theme, "kind")
    local name = read(Theme, "name")
    local presetW = math.floor((math.max(120, 320 - 2 * pad() - 20) - 4) / 2)
    for _, p in ipairs(Theme.presets or {}) do
      local on = kind == p.kind and name == p.name
      grid[#grid + 1] = ghost(p.label or p.name, function() Theme.setTheme(p.kind, p.name) end, {
        key = "preset:" .. tostring(p.kind) .. ":" .. tostring(p.name),
        active = on,
        color = on and c.accent or c.fg,
        w = presetW, h = 28, pad_x = 4,
        size = typeSize("typeCaption", 11),
      })
    end
    rows[#rows + 1] = row(grid)
  end
  return block("skins", rows)
end

local function mainContent(c, monitor)
  local out = { gap = 16, align = "stretch" }
  out[#out + 1] = headerBlock(c)
  out[#out + 1] = playerCard(c)
  out[#out + 1] = hostBlock(c)
  out[#out + 1] = deskBlock(c, monitor)
  out[#out + 1] = skinsBlock(c)
  return col(out)
end

local function wallsView(c)
  local r = radius()
  local nav = { wrap = true, gap = 4, align = "center" }
  nav[#nav + 1] = ghost("up", function()
    local up = parentPath(S.folder)
    if up ~= S.folder then goFolder(up) end
  end, { key = "wall-up", h = 26, pad_x = 8, size = 11 })
  nav[#nav + 1] = ghost("walls", function() goFolder(wallPath("wallDir", "wallsDir")) end, { key = "wall-walls", h = 26, pad_x = 8, size = 11 })
  nav[#nav + 1] = ghost("rice", function() goFolder(wallPath("legacyDir", "legacyWallsDir")) end, { key = "wall-rice", h = 26, pad_x = 8, size = 11 })
  nav[#nav + 1] = ghost("Pictures", function()
    local home = (Config.paths and Config.paths.home) or env.HOME or ""
    goFolder(home .. "/Pictures")
  end, { key = "wall-pictures", h = 26, pad_x = 8, size = 11 })
  nav[#nav + 1] = ghost("Wallpapers", function()
    local home = (Config.paths and Config.paths.home) or env.HOME or ""
    goFolder(home .. "/Pictures/Wallpapers")
  end, { key = "wall-wallpapers", h = 26, pad_x = 8, size = 11 })

  local out = { gap = 8, align = "stretch" }
  out[#out + 1] = row { gap = 8, align = "center",
    text { "walls", grow = 1, size = typeSize("typeBody", 13), weight = 600, color = c.fg, font = uiFont() },
    ghost("close", function() Ui.wallsOpen = false end, { key = "wall-close", h = 26, pad_x = 8, size = 11 }),
  }
  out[#out + 1] = text { prettyPath(S.folder), lines = 1, size = typeSize("typeCaption", 11), color = c.fgSub, font = fontFor(S.folder) }
  out[#out + 1] = row(nav)

  if S.loading then
    out[#out + 1] = row { h = 48, align = "center", justify = "center", text { "loading…", size = 11, color = c.fgSub, font = uiFont() } }
  elseif #S.entries == 0 then
    out[#out + 1] = row { h = 48, align = "center", justify = "center", text { "empty", size = 11, color = c.fgSub, font = uiFont() } }
  else
    local cells = { cols = 2, gap = 8 }
    for _, e in ipairs(S.entries) do
      local path = type(e.path) == "string" and e.path or ""
      local name = type(e.name) == "string" and e.name or (path:match("([^/]+)$") or "")
      local key = path ~= "" and path or name
      if e.dir then
        cells[#cells + 1] = col {
          key = key, h = 110, pad = 6, gap = 4, align = "center", justify = "center",
          bg = c.surface, hover_bg = hotSoft(), border = Theme.hairline(), hover_border = c.accent, border_width = 1,
          radius = r, cursor = "pointer", animate = Motion.fast,
          on_click = function() goFolder(path) end,
          text { GLYPH.folder, font = iconFont(), size = 22, color = c.fgSub },
          text { name, w = 120, lines = 2, text_align = "center", size = 10, color = c.fg, font = fontFor(name) },
        }
      elseif e.video then
        cells[#cells + 1] = col {
          key = key, h = 110, pad = 6, gap = 4, align = "center", justify = "center",
          bg = c.surface, hover_bg = hotSoft(), border = Theme.hairline(), hover_border = c.accent, border_width = 1,
          radius = r, cursor = "pointer", animate = Motion.fast,
          on_click = function()
            if type(Wall.setWallpaper) == "function" then Wall.setWallpaper(path) end
            Ui.wallsOpen = false
          end,
          text { GLYPH.video, font = iconFont(), size = 22, color = c.fgSub },
          text { name, w = 120, lines = 2, text_align = "center", size = 10, color = c.fg, font = fontFor(name) },
        }
      else
        cells[#cells + 1] = col {
          key = key, align = "center",
          bg = c.surface, hover_bg = hotSoft(), border = Theme.hairline(), hover_border = c.accent, border_width = 1,
          radius = r, clip = true, cursor = "pointer", animate = Motion.fast,
          on_click = function()
            if type(Wall.setWallpaper) == "function" then Wall.setWallpaper(path) end
            Ui.wallsOpen = false
          end,
          image { src = path, w = 140, h = 90, fit = "cover" },
          row { w = 140, h = 20, align = "center", justify = "center", pad_x = 4,
            text { name, lines = 1, max_w = 130, size = 10, color = c.fg, font = fontFor(name) },
          },
        }
      end
    end
    out[#out + 1] = grid(cells)
  end
  local sample = Config.C.theme.sampleWall ~= false
  out[#out + 1] = ghost(sample and "colors · pull" or "colors · keep", function()
    Config.update("theme", { sampleWall = not (Config.C.theme.sampleWall ~= false) })
  end, { key = "wall-sample", active = sample, h = 28 })
  return col(out)
end

local initialFolder = Ui.wallFolder
if type(initialFolder) == "string" and initialFolder ~= "" then S.folder = initialFolder end

watch(function() return Ui.sidebar end, function(open)
  if not open then
    S.cpuOpen = false
    S.memOpen = false
    S.memLoading = false
    memScanToken = memScanToken + 1
    S.presetsOpen = false
    if Ui.wallsOpen then Ui.wallsOpen = false end
  end
end)

watch(function() return Ui.wallsOpen end, function(open)
  if not open then return end
  local folder = wallPath("wallDir", "wallsDir")
  if folder == "" then
    folder = Ui.wallFolder
  end
  if type(folder) ~= "string" or folder == "" then return end
  if Ui.wallFolder ~= folder then Ui.setWallFolder(folder) end
  loadFolder(folder)
end)

watch(function() return Ui.wallFolder end, function(folder)
  if Ui.wallsOpen and type(folder) == "string" and folder ~= "" and folder ~= S.folder then
    loadFolder(folder)
  end
end)

overlay {
  name = "sidebar",
  each = "monitor",
  visible = function(monitor) return Ui.sidebar and Ui.sidebarMonitor == monitor.name end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-sidebar",
  on_key = function(key)
    if key ~= "Escape" then return end
    if Ui.wallsOpen then Ui.wallsOpen = false else Ui.closeMenus() end
  end,
  view = function(monitor)
    local c = colors()
    local edge = type(Theme.barEdge) == "function" and Theme.barEdge() or "top"
    local thick = number(Theme.barThickness, 28)
    local height = (monitor and monitor.height) or 720
    local topInset = edge == "top" and thick or 0
    local bottomInset = edge == "bottom" and thick or 0
    local maxH = math.max(240, height - topInset - bottomInset - 8)
    local cardPad = pad()
    local body = scroll { h = maxH - cardPad * 2 }
    body[#body + 1] = Ui.wallsOpen and wallsView(c) or mainContent(c, monitor)
    local drawerW = 320
    local card = col {
      w = drawerW, h = maxH, pad = cardPad, gap = 0, align = "stretch", clip = true,
      bg = (type(Theme.glass) == "function" and Theme.glass()) and Theme.glassSurface() or c.bg,
      border = cardBorder(c), border_width = 1, radius = radius(),
      blur = type(Theme.glass) == "function" and Theme.glass() or false,
      on_click = function() end,
      animate = Motion.panel, ease = Motion.easeOut,
      enter = { opacity = 0, x = -drawerW },
      exit = { opacity = 0, x = -drawerW },
    }
    card[#card + 1] = body
    -- A reserved bar already takes its strip out of the overlay window.
    local holder = row { align = "start", justify = "start" }
    holder[#holder + 1] = card
    return stack {
      w_frac = 1, h_frac = 1, bg = "transparent",
      on_click = function()
        if Ui.wallsOpen then Ui.wallsOpen = false else Ui.closeMenus() end
      end,
      holder,
    }
  end,
}
