-- Full-screen settings overlay: ten pages, search, and live shell controls.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local Screens = nil
do
  local ok, mod = pcall(require, "screens")
  if ok and type(mod) == "table" then Screens = mod end
end
local Idle = nil
do
  local ok, mod = pcall(require, "idle")
  if ok and type(mod) == "table" then Idle = mod end
end

local function trim(s)
  s = tostring(s or "")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local S = state {
  page = Ui.settingsPage or "system",
  query = "",
  hitIndex = 1,
  face = "ui",
  fontQuery = "",
  fonts = {},
  fontsLoaded = false,
  fontsLoading = false,
  host = (env.HOSTNAME and env.HOSTNAME ~= "") and env.HOSTNAME or "",
  netPending = "",
  netPw = "",
  netError = "",
  btError = "",
  zoneDraft = "",
  sizeDraft = "",
  speedPreview = -1,
  brightnessPreview = -1,
  nightPreview = -1,
}

if S.host == "" then
  pcall(function()
    file.read("/etc/hostname", function(text)
      if text then
        local h = trim(text)
        if h ~= "" then S.host = h end
      end
    end)
  end)
end

---------------------------------------------------------------- helpers

local function palette()
  local p = Theme.colors() or {}
  local fg = p.fg or "#d4d4d4"
  return {
    bg = p.bg or "#1b1b1f",
    surface = p.surface or "#252525",
    raised = p.surfaceHover or p.raised or "#2e2e36",
    fg = fg,
    sub = p.fgSub or "#9ca3af",
    accent = p.accent or "#e0e0e0",
    accentHover = p.accentHover or p.accent or "#f0f0f0",
    danger = p.critical or "#ef4444",
    warning = p.warning or "#eab308",
    good = p.good or "#7bc379",
    line = Theme.hairline and Theme.hairline() or Theme.alpha(fg, 0.16),
  }
end

local function fade(hex, a)
  if type(hex) ~= "string" or hex == "" then hex = "#000000" end
  local ok, out = pcall(Theme.alpha, hex, a)
  if ok and type(out) == "string" then return out end
  return hex
end

local function applyFontDefaults()
  local c = Theme.colors() or {}
  defaults { font = Theme.fontUi(), size = Theme.fontPx(), color = c.fg or "#d4d4d4" }
end

local function sfield(key, default)
  if not Screens then return default end
  local v = Screens[key]
  if type(v) == "function" then
    local ok, r = pcall(v)
    if ok and r ~= nil then return r end
    return default
  end
  if v ~= nil then return v end
  local c = Screens.C
  if type(c) == "table" then
    local cv = c[key]
    if cv ~= nil then return cv end
  end
  return default
end

local function screenCall(name, ...)
  if not Screens then return nil end
  local f = Screens[name]
  if type(f) == "function" then return f(...) end
  return nil
end

local function outputsList()
  if not Screens then return {} end
  local c = Screens.C
  if type(c) == "table" and c.list ~= nil then return c.list end
  local l = Screens.list
  if type(l) == "function" then
    local ok, r = pcall(l)
    if ok and type(r) == "table" then return r end
  end
  if type(l) == "table" then return l end
  return {}
end

local function pickName()
  if not Screens then return "" end
  local p = Screens.pick
  if type(p) == "function" then
    local ok, r = pcall(p)
    if ok and r ~= nil then return tostring(r) end
  elseif p ~= nil then
    return tostring(p)
  end
  local c = Screens.C
  if type(c) == "table" and c.pick ~= nil then return tostring(c.pick) end
  return ""
end

local function setPick(name)
  if not Screens then return end
  if type(Screens.setPick) == "function" then
    Screens.setPick(name)
    return
  end
  local c = Screens.C
  if type(c) == "table" then c.pick = name; return end
  Screens.pick = name
end

local function scalesList()
  local s = sfield("scales", nil)
  if type(s) == "table" then return s end
  return {}
end

local function scalePos(scale, scales)
  if Screens and type(Screens.scaleSlider) == "function" then
    local ok, r = pcall(Screens.scaleSlider, scale)
    if ok and tonumber(r) then return tonumber(r) end
  end
  local n = #scales
  if n <= 1 then return 0 end
  local target = tonumber(scale) or 1
  local idx = 1
  for i = 1, n do
    if math.abs((tonumber(scales[i]) or 1) - target) < 0.02 then idx = i end
  end
  return (idx - 1) / (n - 1)
end

local function scaleFromPos(v, scales)
  if Screens and type(Screens.scaleAt) == "function" then
    local ok, r = pcall(Screens.scaleAt, v)
    if ok and tonumber(r) then return tonumber(r) end
  end
  local n = #scales
  if n == 0 then return 1 end
  local idx = math.floor(v * (n - 1) + 0.5) + 1
  if idx < 1 then idx = 1 elseif idx > n then idx = n end
  return tonumber(scales[idx]) or 1
end

local function fmtScale(s)
  if Screens and type(Screens.fmtScale) == "function" then
    local ok, r = pcall(Screens.fmtScale, s)
    if ok and r ~= nil then return tostring(r) end
  end
  local n = tonumber(s) or 1
  if math.abs(n - math.floor(n + 0.5)) < 0.01 then return string.format("%d", math.floor(n + 0.5)) end
  local out = string.format("%.2f", n)
  out = out:gsub("0+$", ""):gsub("%.$", "")
  return out
end

local function compactMode(mode)
  if Screens and type(Screens.compactMode) == "function" then
    local ok, r = pcall(Screens.compactMode, mode)
    if ok and r ~= nil then return tostring(r) end
  end
  return tostring(mode or "")
end

local function applyScreenScale(name, pos)
  local scales = scalesList()
  local value = scaleFromPos(pos, scales)
  local same = false
  if Screens and type(Screens.current) == "function" then
    local ok, cur = pcall(Screens.current)
    if ok and type(cur) == "table" and tostring(cur.name or "") == name
        and math.abs((tonumber(cur.scale) or 1) - value) < 0.001 then
      same = true
    end
  end
  setPick(name)
  if not same and Screens and type(Screens.setScale) == "function" then
    Screens.setScale(value)
  end
end

local IDLE_FIELDS = { "dimMin", "lockMin", "dpmsMin", "sleepMin", "hibernateMin" }

local function idleIsOn()
  local cur = Config.C.idle or {}
  for _, field in ipairs(IDLE_FIELDS) do
    if (tonumber(cur[field]) or 0) > 0 then return true end
  end
  return false
end

local function setIdleEnabled(on)
  if Idle and type(Idle.setEnabled) == "function" then
    Idle.setEnabled(on)
    return
  end
  local defaults = { dimMin = 2, lockMin = 5, dpmsMin = 10, sleepMin = 15, hibernateMin = 30 }
  local patch = {}
  for _, field in ipairs(IDLE_FIELDS) do
    patch[field] = on and defaults[field] or 0
  end
  Config.update("idle", patch)
end

local function bumpIdle(key, delta)
  if Idle and type(Idle.bump) == "function" then
    Idle.bump(key, delta)
    return
  end
  local map = { dim = "dimMin", lock = "lockMin", dpms = "dpmsMin", sleep = "sleepMin", hibernate = "hibernateMin" }
  local field = map[key]
  if not field then return end
  local cur = Config.C.idle or {}
  local n = (tonumber(cur[field]) or 0) + delta
  if n < 0 then n = 0 end
  local patch = {}
  patch[field] = n
  Config.update("idle", patch)
end

local function fmtBytes(n)
  n = tonumber(n) or 0
  if n <= 0 then return "0 B" end
  local units = { "B", "KB", "MB", "GB", "TB" }
  local i = 1
  while n >= 1024 and i < #units do n = n / 1024; i = i + 1 end
  if i == 1 then return string.format("%d B", math.floor(n + 0.5)) end
  return string.format("%.1f %s", n, units[i])
end

local function fmtGiB(n)
  return string.format("%.1f GiB", (tonumber(n) or 0) / 1073741824)
end

local function fmtUptime(sec)
  local s = math.floor(tonumber(sec) or 0)
  if s < 0 then s = 0 end
  local d = math.floor(s / 86400); s = s % 86400
  local h = math.floor(s / 3600); local m = math.floor((s % 3600) / 60)
  if d > 0 then return string.format("%dd %dh %dm", d, h, m) end
  if h > 0 then return string.format("%dh %dm", h, m) end
  return string.format("%dm", m)
end

local function fmtDuration(sec)
  local s = math.floor(tonumber(sec) or 0)
  if s <= 0 then return "" end
  local h = math.floor(s / 3600)
  local m = math.floor((s % 3600) / 60)
  if h > 0 then return string.format("%dh %dm", h, m) end
  return string.format("%dm", m)
end

---------------------------------------------------------------- page warming

local function loadFonts()
  if S.fontsLoading then return end
  if S.fontsLoaded then return end
  S.fontsLoaded = true
  S.fontsLoading = true
  exec({ "bash", "-c", "fc-list : family | cut -d',' -f1 | sed 's/^ *//;s/ *$//' | sort -u" }, function(out)
    S.fontsLoading = false
    local list, seen = {}, {}
    for line in tostring(out or ""):gmatch("[^\r\n]+") do
      local name = trim(line)
      if name ~= "" and not seen[name] then
        seen[name] = true
        list[#list + 1] = name
      end
    end
    S.fonts = list
    if #list == 0 then S.fontsLoaded = false end
  end)
end

local function stopBtScan()
  if bluetooth.enabled and bluetooth.discovering then bluetooth.scan(false) end
end

local function warmPage(page)
  if not Ui.settings then return end
  if page == "font" then
    S.sizeDraft = tostring(Theme.fontPx())
    loadFonts()
  elseif page == "screen" then
    if Screens and type(Screens.refresh) == "function" then Screens.refresh() end
  elseif page == "network" then
    timer(40, function()
      if Ui.settings and Ui.settingsPage == "network" and network.enabled
          and not network.busy and not network.scanning then
        network.scan()
      end
    end)
  elseif page == "bluetooth" then
    timer(40, function()
      if Ui.settings and Ui.settingsPage == "bluetooth" and bluetooth.enabled and not bluetooth.discovering then
        bluetooth.scan(true)
      end
    end)
  end
end

local function resetOpen()
  S.query = ""
  S.hitIndex = 1
  S.face = "ui"
  S.fontQuery = ""
  S.netPending = ""
  S.netPw = ""
  S.netError = ""
  S.btError = ""
  S.zoneDraft = ""
  S.sizeDraft = tostring(Theme.fontPx())
  S.speedPreview = -1
  S.brightnessPreview = -1
  S.nightPreview = -1
end

---------------------------------------------------------------- watchers and events

network.on("error", function(msg)
  S.netError = tostring(msg or "")
end)

local btErrSub = nil
local function btErrors(on)
  if on and not btErrSub then
    btErrSub = bluetooth.on("error", function(msg)
      S.btError = tostring(msg or "")
    end)
  elseif not on and btErrSub then
    pcall(btErrSub.stop, btErrSub)
    btErrSub = nil
  end
end

watch(function()
  return { open = Ui.settings == true, page = Ui.settingsPage or "system", monitor = Ui.settingsMonitor or "" }
end, function(now, prev)
  local wasOpen = prev and prev.open == true
  if now.open and not wasOpen then
    resetOpen()
    S.page = now.page
    btErrors(now.page == "bluetooth")
    warmPage(now.page)
  elseif now.open and prev and now.page ~= prev.page then
    if prev.page == "bluetooth" then stopBtScan() end
    S.query = ""
    S.hitIndex = 1
    S.netPending = ""
    S.netPw = ""
    S.netError = ""
    S.btError = ""
    S.speedPreview = -1
    S.brightnessPreview = -1
    S.nightPreview = -1
    S.page = now.page
    btErrors(now.page == "bluetooth")
    warmPage(now.page)
  elseif not now.open and wasOpen then
    S.query = ""
    S.hitIndex = 1
    S.netPending = ""
    S.netPw = ""
    S.netError = ""
    S.btError = ""
    btErrors(false)
    stopBtScan()
  end
end)

---------------------------------------------------------------- widgets

local function head(title, desc, side)
  local t = palette()
  local left = { gap = 2, grow = 1 }
  left[#left + 1] = text { title, size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() }
  if desc and desc ~= "" then
    left[#left + 1] = text { desc, size = 11, color = t.sub, lines = 2, leading = 1.25 }
  end
  local rowKids = { gap = 12, align = "center" }
  rowKids[#rowKids + 1] = col(left)
  if side then rowKids[#rowKids + 1] = side end
  return row(rowKids)
end

local function panel(kids, opts)
  opts = opts or {}
  local t = palette()
  local n = {
    pad = opts.pad or 14,
    gap = opts.gap or 10,
    radius = opts.radius or Theme.radius,
    bg = opts.bg or t.surface,
    border = opts.border or (Theme.chrome() and fade(t.accent, 0.35) or t.line),
    border_width = opts.border_width or 1,
  }
  if opts.w then n.w = opts.w end
  if opts.h then n.h = opts.h end
  if opts.key then n.key = opts.key end
  if opts.align then n.align = opts.align end
  if opts.justify then n.justify = opts.justify end
  if opts.on_click then
    n.on_click = opts.on_click
    n.cursor = "pointer"
    n.hover_bg = opts.hover_bg or Theme.hotSoft()
  end
  for _, k in ipairs(kids or {}) do n[#n + 1] = k end
  return col(n)
end

local function pickBtn(label, active, onClick, opts)
  opts = opts or {}
  local t = palette()
  local h = opts.h or 42
  local node = stack {
    key = opts.key,
    w = opts.w, grow = opts.grow or 0, h = h,
    radius = Theme.radius,
    bg = active and Theme.hotSoft() or nil,
    hover_bg = Theme.hotSoft(),
    border = (Theme.chrome() or true) and nil or nil,
    animate = Motion.fast,
    ease = Motion.easeOut,
    cursor = "pointer",
    on_click = onClick,
  }
  if Theme.chipBorder() > 0 then
    node.border = active and t.accent or t.line
    node.hover_border = t.accent
    node.border_width = Theme.chipBorder()
  end
  node[#node + 1] = row {
    w = opts.w, h = h, pad_x = 8, align = "center", justify = "center",
    text {
      label, size = opts.size or 10, weight = active and 600 or 500,
      tracking = Theme.chipTracking(), color = active and t.accent or t.fg, font = Theme.fontUi(),
      text_align = "center",
    },
  }
  if not Theme.pip() and active then
    local rule_w, rule_frac = nil, nil
    if opts.w then rule_w = math.max(1, opts.w - 16) else rule_frac = 0.78 end
    node[#node + 1] = col {
      key = "pick-rule", x = 8, valign = "end", h = 1, w = rule_w, w_frac = rule_frac,
      bg = t.accent, radius = 1,
    }
  end
  return node
end

local function tinyBtn(label, onClick, opts)
  opts = opts or {}
  local t = palette()
  local n = {
    text = label,
    w = opts.w or 32,
    h = opts.h or 30,
    pad_x = 0,
    radius = Theme.radius,
    bg = opts.bg or t.surface,
    hover_bg = Theme.hotSoft(),
    border = opts.border or t.line,
    color = opts.color or t.fg,
    size = opts.size or 14,
    weight = 600,
    font = Theme.fontUi(),
    on_click = onClick,
  }
  if opts.key then n.key = opts.key end
  return button(n)
end

local function emptyState(title, hint)
  local t = palette()
  local n = { gap = 5, align = "center", justify = "center", pad_y = 22, pad_x = 16 }
  n[#n + 1] = text { title, size = 11, weight = 700, tracking = 2, color = t.sub, text_align = "center" }
  if hint and hint ~= "" then
    n[#n + 1] = text { hint, size = 11, color = t.sub, text_align = "center", lines = 2 }
  end
  return col(n)
end

local function errorLine(msg)
  msg = trim(msg)
  if msg == "" then return nil end
  local t = palette()
  return row {
    pad = 10, gap = 8, align = "center", radius = Theme.radius,
    bg = fade(t.danger, 0.12), border = t.danger,
    text { "!", size = 12, weight = 700, color = t.danger },
    text { msg, size = 11, color = t.danger, grow = 1, lines = 2 },
  }
end

local function note(msg, color)
  local t = palette()
  return text { msg, size = 11, color = color or t.sub, lines = 3, leading = 1.25 }
end

local function switchFor(on, toggle)
  local t = palette()
  return switch {
    on = on == true,
    on_toggle = toggle,
    radius = Theme.radius,
    color = t.accent,
    track = t.raised,
    knob_color = on and t.bg or t.fg,
  }
end

---------------------------------------------------------------- system

local SENSOR_ROWS = {
  { "cpu", "CPU" }, { "gpu", "GPU" }, { "nvme", "NVMe" }, { "board", "Board" },
  { "wifi", "Wi-Fi" }, { "memory", "Memory" }, { "battery", "Battery" },
}

local function statCard(label, value, sub)
  local t = palette()
  local n = {
    pad = 14, gap = 4, radius = Theme.radius, bg = t.surface,
    border = Theme.chrome() and fade(t.accent, 0.35) or t.line,
  }
  n[#n + 1] = text { label, size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() }
  n[#n + 1] = text { value or "—", size = 14, weight = 600, color = t.fg, lines = 2, leading = 1.2 }
  if sub and sub ~= "" then
    n[#n + 1] = text { sub, size = 10, color = t.sub, lines = 2, leading = 1.25 }
  end
  return col(n)
end

local function osPrettyName()
  if type(__read) ~= "function" then return "" end
  local text = __read("/etc/os-release") or ""
  for line in text:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k == "PRETTY_NAME" then return (v or ""):gsub('^"', ""):gsub('"$', "") end
  end
  return ""
end

local cpuModelCache = nil
local function cpuModelName()
  if cpuModelCache ~= nil then return cpuModelCache end
  cpuModelCache = ""
  if type(__read) ~= "function" then return cpuModelCache end
  local text = __read("/proc/cpuinfo") or ""
  for line in text:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([^:]+):%s*(.-)%s*$")
    if k and k:match("^model name$") then
      cpuModelCache = v
      break
    end
  end
  return cpuModelCache
end

local function pageSystem()
  local t = palette()
  local out = { gap = 16 }

  local host = (S.host and S.host ~= "") and S.host or (env.HOSTNAME and env.HOSTNAME ~= "" and env.HOSTNAME) or (env.USER or "host")
  local user = env.USER or env.LOGNAME or ""
  local kernel = tostring(system.kernel or "")
  local uptime = tonumber(system.uptime) or 0
  local cpu = tonumber(system.cpu) or 0
  local cores = system.cores or {}
  local mem = system.memory or {}
  local disk = system.disk or {}
  local sensors = system.sensors or {}
  local disks = system.disks or {}

  local heroKids = { pad = 16, gap = 14, align = "center", radius = Theme.radius, bg = t.surface, border = Theme.chrome() and fade(t.accent, 0.35) or t.line }
  local left = { gap = 3, grow = 1 }
  left[#left + 1] = text { host, size = Theme.typeTitle(), weight = 700, color = t.fg }
  local subBits = {}
  if user ~= "" then subBits[#subBits + 1] = user end
  local osName = osPrettyName()
  if osName ~= "" then subBits[#subBits + 1] = osName end
  subBits[#subBits + 1] = kernel ~= "" and ("Kernel " .. kernel) or "Kernel unknown"
  left[#left + 1] = text { table.concat(subBits, "  ·  "), size = 11, color = t.sub, lines = 2 }
  heroKids[#heroKids + 1] = col(left)
  local upCol = { gap = 2 }
  upCol[#upCol + 1] = text { "UPTIME", size = 10, weight = 700, tracking = 2, color = Theme.caption(), text_align = "end" }
  upCol[#upCol + 1] = text { fmtUptime(uptime), size = 14, weight = 600, color = t.fg, text_align = "end" }
  heroKids[#heroKids + 1] = col(upCol)
  out[#out + 1] = row(heroKids)

  local gpuAvailable = gpu.available == true
  local gpuVendor = tostring(gpu.vendor or "")
  local gpuDriver = tostring(gpu.driver or "")
  local gpuAsleep = gpu.asleep == true
  local gpuValue = "—"
  local gpuSub = "No graphics telemetry."
  if gpuAvailable then
    local gpuBusy = tonumber(gpu.busy)
    local gpuTemp = tonumber(gpu.temp)
    local gpuMem = gpu.memory
    if gpuAsleep then
      gpuValue = gpuVendor ~= "" and (gpuVendor .. " (asleep)") or "Asleep"
    else
      gpuValue = gpuVendor ~= "" and gpuVendor or "GPU"
    end
    local bits = {}
    if gpuDriver ~= "" then bits[#bits + 1] = gpuDriver end
    if not gpuAsleep then
      if gpuBusy then bits[#bits + 1] = string.format("%d%% busy", math.floor(gpuBusy + 0.5)) end
      if gpuTemp then bits[#bits + 1] = string.format("%d°C", math.floor(gpuTemp + 0.5)) end
      if type(gpuMem) == "table" and tonumber(gpuMem.total) and tonumber(gpuMem.total) > 0 then
        bits[#bits + 1] = fmtBytes(gpuMem.used) .. " / " .. fmtBytes(gpuMem.total) .. " VRAM"
      end
    end
    if #bits > 0 then gpuSub = table.concat(bits, "  ·  ") end
  end

  local cpuSub = {}
  local cpuModel = cpuModelName()
  if cpuModel ~= "" then cpuSub[#cpuSub + 1] = cpuModel end
  if #cores > 0 then cpuSub[#cpuSub + 1] = tostring(#cores) .. " cores" end
  if type(sensors.cpu) == "number" then cpuSub[#cpuSub + 1] = string.format("%d°C", math.floor(sensors.cpu + 0.5)) end
  if #cpuSub == 0 then cpuSub[1] = "live load" end

  local memUsed, memTotal = tonumber(mem.used) or 0, tonumber(mem.total) or 0
  local memValue = memTotal > 0 and (fmtGiB(memUsed) .. " / " .. fmtGiB(memTotal)) or "—"
  local memSubBits = {}
  if memTotal > 0 then memSubBits[#memSubBits + 1] = string.format("%d%% used", math.floor(memUsed / memTotal * 100 + 0.5)) end
  if tonumber(mem.swap_total) and tonumber(mem.swap_total) > 0 then
    memSubBits[#memSubBits + 1] = "swap " .. fmtBytes(mem.swap_used or 0) .. " / " .. fmtBytes(mem.swap_total)
  end
  local memSub = #memSubBits > 0 and table.concat(memSubBits, "  ·  ") or "physical memory"

  local diskUsed, diskTotal = tonumber(disk.used) or 0, tonumber(disk.total) or 0
  local diskValue = diskTotal > 0 and (fmtBytes(diskUsed) .. " / " .. fmtBytes(diskTotal)) or "—"
  local diskSub = diskTotal > 0 and string.format("%d%% used of /", math.floor(diskUsed / diskTotal * 100 + 0.5)) or "root filesystem"

  local stats = { cols = 2, gap = 10 }
  stats[#stats + 1] = statCard("CPU", string.format("%d%%", math.floor(cpu + 0.5)), table.concat(cpuSub, "  ·  "))
  stats[#stats + 1] = statCard("GPU", gpuValue, gpuSub)
  stats[#stats + 1] = statCard("MEMORY", memValue, memSub)
  stats[#stats + 1] = statCard("STORAGE", diskValue, diskSub)
  out[#out + 1] = grid(stats)

  local sensorBits = {}
  for _, pair in ipairs(SENSOR_ROWS) do
    local v = tonumber(sensors[pair[1]])
    if v then sensorBits[#sensorBits + 1] = pair[2] .. " " .. string.format("%d°C", math.floor(v + 0.5)) end
  end
  local mhz = tonumber(sensors.mhz)
  if mhz then sensorBits[#sensorBits + 1] = string.format("CPU %d MHz", math.floor(mhz + 0.5)) end
  if #sensorBits > 0 then
    out[#out + 1] = panel({
      row {
        gap = 10, align = "center",
        text { "SENSORS", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() },
        text { table.concat(sensorBits, "  ·  "), size = 11, color = t.fg, grow = 1, lines = 2 },
      },
    }, { pad = 12 })
  end

  if #disks > 0 then
    out[#out + 1] = head("DISKS", "Mounted filesystems.")
    local list = { gap = 6 }
    for _, d in ipairs(disks) do
      local used, total = tonumber(d.used) or 0, tonumber(d.total) or 0
      local pct = total > 0 and math.floor(used / total * 100 + 0.5) or 0
      local bits = {}
      if d.device and d.device ~= "" then bits[#bits + 1] = tostring(d.device) end
      if d.kind and d.kind ~= "" then bits[#bits + 1] = tostring(d.kind) end
      bits[#bits + 1] = fmtBytes(used) .. " / " .. fmtBytes(total)
      list[#list + 1] = row {
        key = tostring(d.path or d.device or "disk"), h = 44, pad_x = 12, gap = 10, align = "center",
        radius = Theme.radius, bg = t.surface, border = t.line,
        col {
          gap = 1, grow = 1,
          text { tostring(d.path or "?"), size = 12, weight = 500, color = t.fg },
          text { table.concat(bits, "  ·  "), size = 10, color = t.sub },
        },
        text { tostring(pct) .. "%", size = 12, weight = 600, color = pct >= 90 and t.danger or t.fg },
      }
    end
    out[#out + 1] = col(list)
  end
  return col(out)
end

---------------------------------------------------------------- sound

local function pageSound()
  local t = palette()
  if not audio.available then
    return col { gap = 16, emptyState("NO AUDIO", "PipeWire is not running.") }
  end
  local out = { gap = 16 }
  local volume = tonumber(audio.volume) or 0
  local muted = audio.muted == true
  local micVolume = tonumber(audio.mic_volume) or 0
  local micMuted = audio.mic_muted == true
  local pct = math.floor(math.min(volume, 1.5) * 100 + 0.5)
  local mpct = math.floor(math.min(micVolume, 1.5) * 100 + 0.5)

  local err = errorLine(audio.error)
  if err then out[#out + 1] = err end

  out[#out + 1] = head("OUTPUT", "Click mute to silence the default output.")

  local outKids = {
    row {
      gap = 10, align = "center",
      col {
        gap = 2, grow = 1,
        text { "VOLUME", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() },
        text { muted and ("MUTED  ·  " .. pct .. "%") or (pct .. "%"), size = 16, weight = 600, color = muted and t.danger or t.fg },
      },
      button {
        text = muted and "UNMUTE" or "MUTE", h = 30, pad_x = 12, radius = Theme.radius,
        bg = muted and fade(t.danger, 0.16) or t.surface, hover_bg = Theme.hotSoft(),
        border = muted and t.danger or t.line, color = muted and t.danger or t.fg,
        size = 10, weight = 700, tracking = 1, font = Theme.fontUi(),
        on_click = function() audio.set_muted(not muted) end,
      },
    },
    slider {
      value = muted and 0 or math.min(volume, 1), h = 10, radius = Theme.radius,
      color = muted and t.danger or t.accent, track = t.raised, knob = 10, knob_color = t.fg,
      on_change = function(v) audio.set_volume(v) end,
    },
  }
  out[#out + 1] = panel(outKids, { gap = 12 })

  local sinks, streams, sources = {}, {}, {}
  for _, n in ipairs(audio.nodes or {}) do
    if n.kind == "sink" then sinks[#sinks + 1] = n
    elseif n.kind == "stream" then streams[#streams + 1] = n
    elseif n.kind == "source" then sources[#sources + 1] = n end
  end

  local function nodeName(n)
    if n.kind == "stream" then
      if n.app and n.app ~= "" then return tostring(n.app) end
      if n.title and n.title ~= "" then return tostring(n.title) end
    end
    if n.description and n.description ~= "" then return tostring(n.description) end
    if n.nick and n.nick ~= "" then return tostring(n.nick) end
    return tostring(n.name or "Unknown device")
  end

  out[#out + 1] = head("OUTPUTS", #sinks > 0 and "Choose the default output." or "No output devices.")
  if #sinks == 0 then
    out[#out + 1] = emptyState("NO OUTPUTS", "Connect an audio output.")
  else
    local list = { gap = 6 }
    for _, n in ipairs(sinks) do
      local node = n
      local active = audio.sink ~= nil and node.id == audio.sink
      local npct = math.floor(math.min(tonumber(node.volume) or 0, 1) * 100 + 0.5)
      local label = nodeName(node)
      local subbits = {}
      if node.name and node.name ~= "" and tostring(node.name) ~= label then subbits[#subbits + 1] = tostring(node.name) end
      if active then subbits[#subbits + 1] = "DEFAULT" end
      local labelCol = {
        gap = 1, grow = 1,
        text { label, size = 12, weight = active and 600 or 500, color = t.fg },
      }
      if #subbits > 0 then
        labelCol[#labelCol + 1] = text { table.concat(subbits, "  ·  "), size = 10, color = t.sub }
      end
      local kids = {
        key = tostring(node.id or label), h = 44, pad_x = 12, gap = 10, align = "center", radius = Theme.radius,
        bg = active and Theme.hot() or t.surface,
        border = active and t.accent or t.line,
        hover_bg = Theme.hotSoft(), cursor = "pointer",
        on_click = function() audio.set_default(node.id) end,
        text { active and "●" or "○", size = 12, color = active and t.accent or t.sub },
        col(labelCol),
        text { tostring(npct) .. "%", size = 11, weight = 600, color = active and t.accent or t.sub },
      }
      list[#list + 1] = row(kids)
    end
    out[#out + 1] = col(list)
  end

  out[#out + 1] = head("APPS", #streams > 0 and (tostring(#streams) .. " playing  ·  click a row to mute") or "Nothing is playing.")
  if #streams == 0 then
    out[#out + 1] = note("No programs are playing sound.")
  else
    local list = { gap = 6 }
    for _, n in ipairs(streams) do
      local node = n
      local nm = node.muted == true
      local label = nodeName(node)
      local subbits = {}
      if node.title and node.title ~= "" and tostring(node.title) ~= label then subbits[#subbits + 1] = tostring(node.title) end
      if node.nick and node.nick ~= "" and tostring(node.nick) ~= label then subbits[#subbits + 1] = tostring(node.nick) end
      local labelCol = { gap = 1, grow = 1, shrink = 1 }
      labelCol[#labelCol + 1] = text { label, size = 12, weight = 500, color = nm and t.danger or t.fg }
      if #subbits > 0 then labelCol[#labelCol + 1] = text { table.concat(subbits, "  ·  "), size = 10, color = t.sub } end
      local rowKids = {
        key = tostring(node.id or label), h = 52, pad_x = 12, gap = 10, align = "center", radius = Theme.radius,
        bg = t.surface, border = t.line,
        col(labelCol),
        slider {
          w = 140, h = 8, radius = Theme.radius, value = nm and 0 or math.min(tonumber(node.volume) or 0, 1),
          color = nm and t.danger or t.accent, track = t.raised, knob = 8, knob_color = t.fg,
          on_change = function(v) audio.set_node_volume(node.id, v) end,
        },
        button {
          text = nm and "UNMUTE" or "MUTE", h = 28, pad_x = 8, radius = Theme.radius,
          bg = nm and fade(t.danger, 0.16) or t.surface, hover_bg = Theme.hotSoft(),
          border = nm and t.danger or t.line, color = nm and t.danger or t.fg,
          size = 9, weight = 700, tracking = 1, font = Theme.fontUi(),
          on_click = function() audio.set_node_muted(node.id, not nm) end,
        },
      }
      list[#list + 1] = row(rowKids)
    end
    out[#out + 1] = col(list)
  end

  out[#out + 1] = head("MICROPHONE", #sources > 0 and "Input volume and mute." or "No microphone.")
  if audio.source ~= nil or #sources > 0 then
    if #sources > 0 then
      local list = { gap = 6 }
      for _, n in ipairs(sources) do
        local node = n
        local active = audio.source ~= nil and node.id == audio.source
        local label = nodeName(node)
        local labelCol = {
          gap = 1, grow = 1,
          text { label, size = 12, weight = active and 600 or 500, color = t.fg },
        }
        if active then
          labelCol[#labelCol + 1] = text { "DEFAULT", size = 10, color = t.sub }
        end
        local kids = {
          key = tostring(node.id or label), h = 44, pad_x = 12, gap = 10, align = "center", radius = Theme.radius,
          bg = active and Theme.hot() or t.surface, border = active and t.accent or t.line,
          hover_bg = Theme.hotSoft(), cursor = "pointer",
          on_click = function() audio.set_default(node.id) end,
          text { active and "●" or "○", size = 12, color = active and t.accent or t.sub },
          col(labelCol),
        }
        list[#list + 1] = row(kids)
      end
      out[#out + 1] = col(list)
    end
    local micKids = {
      row {
        gap = 10, align = "center",
        col {
          gap = 2, grow = 1,
          text { "MIC VOLUME", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() },
          text { micMuted and ("MUTED  ·  " .. mpct .. "%") or (mpct .. "%"), size = 15, weight = 600, color = micMuted and t.danger or t.fg },
        },
        button {
          text = micMuted and "UNMUTE" or "MUTE", h = 30, pad_x = 12, radius = Theme.radius,
          bg = micMuted and fade(t.danger, 0.16) or t.surface, hover_bg = Theme.hotSoft(),
          border = micMuted and t.danger or t.line, color = micMuted and t.danger or t.fg,
          size = 10, weight = 700, tracking = 1, font = Theme.fontUi(),
          on_click = function() audio.set_mic_muted(not micMuted) end,
        },
      },
      slider {
        value = micMuted and 0 or math.min(micVolume, 1), h = 10, radius = Theme.radius,
        color = micMuted and t.danger or t.accent, track = t.raised, knob = 10, knob_color = t.fg,
        on_change = function(v) audio.set_mic_volume(v) end,
      },
    }
    out[#out + 1] = panel(micKids, { gap = 12 })
  else
    out[#out + 1] = emptyState("NO MICROPHONE", "Connect an input to adjust its level.")
  end

  return col(out)
end

---------------------------------------------------------------- network

local function pageNetwork()
  local t = palette()
  local out = { gap = 16 }
  local enabled = network.enabled == true
  local available = network.available == true
  local networks = network.networks or {}
  local scanning = network.scanning == true
  local busy = network.busy == true

  local err = errorLine(S.netError ~= "" and S.netError or "")
  if err then out[#out + 1] = err end

  local desc
  if not available then desc = "No Wi-Fi adapter."
  elseif not enabled then desc = "Disabled."
  elseif #networks > 0 then desc = "Click a network to connect."
  elseif scanning or busy then desc = "Scanning nearby networks…"
  else desc = "No networks in range." end

  local scanLabel = scanning and "SCANNING" or "SCAN"
  local side = row {
    gap = 8, align = "center",
    button {
      key = "net-scan",
      text = scanLabel, h = 30, pad_x = 10, radius = Theme.radius,
      bg = t.surface, hover_bg = Theme.hotSoft(), border = Theme.chrome() and fade(t.accent, 0.35) or t.line,
      color = (enabled and not busy) and t.accent or t.sub,
      size = 9, weight = 700, tracking = 1, font = Theme.fontUi(),
      on_click = function()
        if enabled and not busy and not scanning then
          S.netError = ""
          network.scan()
        end
      end,
    },
    switchFor(enabled, function(onv)
      S.netError = ""
      S.netPending = ""
      S.netPw = ""
      network.set_enabled(onv)
    end),
  }
  out[#out + 1] = head("WI-FI", desc, side)

  if network.wired_connected == true then
    local bits = {}
    if network.interface and network.interface ~= "" then bits[#bits + 1] = tostring(network.interface) end
    if network.address and network.address ~= "" then bits[#bits + 1] = tostring(network.address) end
    local speed = tonumber(network.speed) or 0
    if speed > 0 then bits[#bits + 1] = string.format("%d Mb/s", math.floor(speed + 0.5)) end
    local rr = { key = "network-wired", h = 46, pad_x = 12, gap = 10, align = "center", radius = Theme.radius, bg = Theme.hot(), border = t.accent }
    rr[#rr + 1] = text { "●", size = 12, color = t.accent }
    rr[#rr + 1] = col {
      gap = 1, grow = 1,
      text { "WIRED CONNECTION", size = 12, weight = 600, color = t.fg },
      text { #bits > 0 and table.concat(bits, "  ·  ") or "connected", size = 10, color = t.sub },
    }
    out[#out + 1] = row(rr)
  end

  if not available then
    out[#out + 1] = emptyState("NO WI-FI ADAPTER", "There is no wireless card to manage.")
  elseif not enabled then
    out[#out + 1] = emptyState("WI-FI IS OFF", "Turn it on to see networks.")
  elseif #networks == 0 then
    if scanning or busy then
      out[#out + 1] = emptyState("SCANNING", "Looking for networks nearby…")
    else
      out[#out + 1] = emptyState("NO NETWORKS", "Press scan to look again.")
    end
  else
    local list = { gap = 6 }
    for _, n in ipairs(networks) do
      local net = n
      local path = tostring(net.path or "")
      local connected = net.connected == true
      local known = net.known == true or net.type == "open"
      local pending = S.netPending ~= "" and S.netPending == path
      local name = (net.name and net.name ~= "") and tostring(net.name) or "hidden"
      local strength = tonumber(net.strength) or 0
      if strength < 0 then strength = 0 elseif strength > 1 then strength = 1 end
      local spct = math.floor(strength * 100 + 0.5)
      local action = connected and "DISCONNECT" or (pending and "CANCEL" or (known and "CONNECT" or "PASSWORD"))
      local onClick = function()
        S.netError = ""
        if connected then
          S.netPending = ""
          S.netPw = ""
          network.disconnect()
        elseif known then
          S.netPending = ""
          S.netPw = ""
          network.connect(path, "")
        else
          if pending then
            S.netPending = ""
            S.netPw = ""
          else
            S.netPending = path
            S.netPw = ""
          end
        end
      end
      local rr = {
        key = "net-" .. path, h = 46, pad_x = 12, gap = 10, align = "center", radius = Theme.radius,
        bg = connected and Theme.hot() or t.surface,
        border = connected and t.accent or (pending and fade(t.accent, 0.5) or t.line),
        hover_bg = connected and Theme.hot() or Theme.hotSoft(),
        cursor = "pointer", on_click = onClick,
        text { connected and "●" or "○", size = 12, color = connected and t.accent or t.sub },
        col {
          gap = 1, grow = 1, shrink = 1,
          text { name, size = 12, weight = connected and 600 or 500, color = t.fg },
          text { (known and "saved" or "secured") .. (connected and "  ·  connected" or ""), size = 10, color = connected and t.accent or t.sub },
        },
        row {
          gap = 6, align = "center",
          meter { value = strength, w = 38, h = 4, radius = Theme.radius, color = connected and t.accent or t.sub, track = t.raised },
          text { tostring(spct) .. "%", size = 10, color = t.sub, w = 32, text_align = "end" },
        },
        text { action, size = 9, weight = 700, tracking = 1, color = connected and t.danger or (pending and t.sub or t.accent), font = Theme.fontUi() },
      }
      local colKids = { gap = 6, row(rr) }
      if pending and not connected then
        local submit = function()
          local pw = S.netPw or ""
          S.netPending = ""
          S.netPw = ""
          S.netError = ""
          network.connect(path, pw)
        end
        colKids[#colKids + 1] = row {
          h = 34, gap = 8, align = "center",
          input {
            key = "net-password", grow = 1, h = 32, pad_x = 10, radius = Theme.radius,
            bg = t.bg, border = t.line, text = S.netPw, password = true,
            placeholder = "Password for " .. name, placeholder_color = t.sub,
            focus = true, font = Theme.fontUi(),
            on_change = function(v) S.netPw = v end,
            on_submit = function(v) S.netPw = v; submit() end,
          },
          button {
            key = "net-connect",
            text = "CONNECT", h = 32, pad_x = 12, radius = Theme.radius,
            bg = Theme.hot(), hover_bg = Theme.hotSoft(), border = t.accent, color = t.accent,
            size = 10, weight = 700, tracking = 1, font = Theme.fontUi(), on_click = submit,
          },
          button {
            key = "net-cancel",
            text = "CANCEL", h = 32, pad_x = 12, radius = Theme.radius,
            bg = t.surface, hover_bg = Theme.hotSoft(), border = t.line, color = t.sub,
            size = 10, weight = 700, tracking = 1, font = Theme.fontUi(),
            on_click = function() S.netPending = ""; S.netPw = "" end,
          },
        }
      end
      list[#list + 1] = col(colKids)
    end
    out[#out + 1] = col(list)
  end
  return col(out)
end

---------------------------------------------------------------- bluetooth

local function pageBluetooth()
  local t = palette()
  local out = { gap = 16 }
  local available = bluetooth.available == true
  local enabled = bluetooth.enabled == true
  local discovering = bluetooth.discovering == true
  local devices = bluetooth.devices or {}

  local err = errorLine(S.btError ~= "" and S.btError or "")
  if err then out[#out + 1] = err end

  local desc
  if not available then desc = "No adapter."
  elseif not enabled then desc = "Off."
  elseif discovering then desc = "Scanning…"
  elseif #devices == 0 then desc = "No devices yet."
  else desc = "Click a device to act." end

  local side = row {
    gap = 8, align = "center",
    button {
      key = "bt-scan",
      text = discovering and "STOP" or "SCAN", h = 30, pad_x = 10, radius = Theme.radius,
      bg = t.surface, hover_bg = Theme.hotSoft(), border = Theme.chrome() and fade(t.accent, 0.35) or t.line,
      color = enabled and (discovering and t.accent or t.fg) or t.sub,
      size = 9, weight = 700, tracking = 1, font = Theme.fontUi(),
      on_click = function()
        if enabled then
          S.btError = ""
          bluetooth.scan(not discovering)
        end
      end,
    },
    switchFor(enabled, function(onv)
      S.btError = ""
      bluetooth.set_enabled(onv)
    end),
  }
  out[#out + 1] = head("BLUETOOTH", desc, side)

  if not available then
    out[#out + 1] = emptyState("NO BLUETOOTH ADAPTER", "There is no adapter to manage.")
  elseif not enabled then
    out[#out + 1] = emptyState("BLUETOOTH IS OFF", "Turn it on to see devices.")
  elseif #devices == 0 then
    if discovering then
      out[#out + 1] = emptyState("SCANNING", "Looking for nearby devices…")
    else
      out[#out + 1] = emptyState("NO DEVICES", "Press scan to look for nearby devices.")
    end
  else
    local list = { gap = 6 }
    for _, d in ipairs(devices) do
      local dev = d
      local id = tostring(dev.id or "")
      local connected = dev.connected == true
      local paired = dev.paired == true
      local pairing = dev.pairing == true
      local busy = dev.busy == true
      local name = (dev.name and dev.name ~= "") and tostring(dev.name) or tostring(dev.address or "Unknown device")
      local address = tostring(dev.address or "")
      local bits = {}
      if address ~= "" and address ~= name then bits[#bits + 1] = address end
      if connected then bits[#bits + 1] = "connected"
      elseif paired then bits[#bits + 1] = "paired" end
      if pairing then bits[#bits + 1] = "pairing…" end
      if busy then bits[#bits + 1] = "working…" end
      local bat = tonumber(dev.battery)
      if bat then bits[#bits + 1] = string.format("%d%% battery", math.floor(bat + 0.5)) end
      local action, actionColor
      if connected then action, actionColor = "DISCONNECT", t.danger
      elseif pairing then action, actionColor = "CANCEL", t.warning
      elseif busy then action, actionColor = "WORKING", t.sub
      elseif paired then action, actionColor = "CONNECT", t.accent
      else action, actionColor = "PAIR", t.accent end
      local onClick = function()
        if pairing then
          S.btError = ""
          bluetooth.cancel_pair(id)
        elseif busy then
          return
        elseif connected then
          S.btError = ""
          bluetooth.disconnect(id)
        elseif paired then
          S.btError = ""
          bluetooth.connect(id)
        else
          S.btError = ""
          bluetooth.pair(id)
        end
      end
      local rr = {
        key = id ~= "" and ("bt-" .. id) or ("bt-" .. name), h = 48, pad_x = 12, gap = 10, align = "center",
        radius = Theme.radius, bg = connected and Theme.hot() or t.surface,
        border = connected and t.accent or (pairing and fade(t.warning, 0.6) or t.line),
        hover_bg = connected and Theme.hot() or Theme.hotSoft(), cursor = "pointer", on_click = onClick,
        text { connected and "●" or "○", size = 12, color = connected and t.accent or t.sub },
        col {
          gap = 1, grow = 1, shrink = 1,
          text { name, size = 12, weight = connected and 600 or 500, color = t.fg },
          text { #bits > 0 and table.concat(bits, "  ·  ") or "available", size = 10, color = t.sub },
        },
        text { action, size = 9, weight = 700, tracking = 1, color = actionColor, font = Theme.fontUi() },
      }
      list[#list + 1] = row(rr)
    end
    out[#out + 1] = col(list)
  end
  return col(out)
end

---------------------------------------------------------------- screen

local function pageScreen()
  local t = palette()
  local out = { gap = 16 }
  local desk = tostring(sfield("deskKind", "first") or "first")

  out[#out + 1] = head("MONITOR MODE", "Which output the bar and desk follow.")
  local deskGrid = { cols = 3, gap = 8 }
  for _, mode in ipairs({
    { id = "first", label = "FIRST" },
    { id = "second", label = "SECOND" },
    { id = "extend", label = "EXTEND" },
  }) do
    local id, label = mode.id, mode.label
    deskGrid[#deskGrid + 1] = pickBtn(label, desk == id, function() screenCall("setDesk", id) end, { key = "desk-" .. id })
  end
  out[#out + 1] = grid(deskGrid)

  local bavail = brightness.available == true
  local bpct = tonumber(brightness.percent) or 0
  local bprev = tonumber(S.brightnessPreview) or -1
  if bprev >= 0 then bpct = bprev * 100 end
  out[#out + 1] = head("BRIGHTNESS", bavail and "Screen backlight." or "No brightness control on this display.")
  if bavail then
    local brerr = errorLine(brightness.error)
    if brerr then out[#out + 1] = brerr end
    out[#out + 1] = panel({
      row {
        gap = 10, align = "center",
        text { "BRIGHTNESS", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi(), grow = 1 },
        text { string.format("%d%%", math.floor(bpct + 0.5)), size = 13, weight = 600, color = t.fg },
      },
      slider {
        value = math.max(0, math.min(1, bpct / 100)), h = 10, radius = Theme.radius,
        color = t.accent, track = t.raised, knob = 10, knob_color = t.fg,
        on_change = function(v)
          S.brightnessPreview = v
          brightness.set(math.max(1, math.floor(v * 100 + 0.5)))
        end,
        on_done = function(v)
          brightness.set(math.max(1, math.floor(v * 100 + 0.5)))
          S.brightnessPreview = -1
        end,
      },
    }, { gap = 12 })
  else
    out[#out + 1] = emptyState("NO BRIGHTNESS", "The screen does not report a backlight.")
  end

  local nightOn = sfield("nightOn", false) == true
  local kelvin = tonumber(sfield("nightKelvin", 5500)) or 5500
  local nightAt = tostring(sfield("nightAt", "21:00") or "21:00")
  local dayAt = tostring(sfield("dayAt", "5:30") or "5:30")
  local nightNow = sfield("nightIsNow", false) == true
  local nprev = tonumber(S.nightPreview) or -1
  local tempPos
  if nprev >= 0 then
    tempPos = nprev
    kelvin = 6500 - nprev * 3500
  else
    tempPos = math.max(0, math.min(1, (6500 - kelvin) / 3500))
  end
  local nightDesc = string.format("%dK  ·  %s%s", math.floor(kelvin + 0.5), nightOn and "on" or "off", nightNow and "  ·  active now" or "")
  out[#out + 1] = head("NIGHT LIGHT", nightDesc, switchFor(nightOn, function(onv) screenCall("setNightOn", onv) end))

  out[#out + 1] = panel({
    row {
      gap = 10, align = "center",
      text { "TEMPERATURE", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi(), grow = 1 },
      text { string.format("%dK", math.floor(kelvin + 0.5)), size = 13, weight = 600, color = t.fg },
    },
    slider {
      value = tempPos, h = 10, radius = Theme.radius, color = t.accent, track = t.raised, knob = 10, knob_color = t.fg,
      on_change = function(v)
        S.nightPreview = v
        screenCall("previewNight", 6500 - v * 3500)
      end,
      on_done = function(v)
        screenCall("setNightTemp", 6500 - v * 3500)
        S.nightPreview = -1
      end,
    },
    row {
      gap = 6, align = "center",
      text { "6500K", size = 9, color = t.sub },
      spacer(),
      text { "3000K", size = 9, color = t.sub },
    },
  }, { gap = 8 })

  local function timeRow(key, label, desc, value, minus, plus, onBump)
    local t2 = palette()
    local n = {
      key = "night-" .. key, h = 46, pad_x = 12, gap = 8, align = "center",
      radius = Theme.radius, bg = t2.surface, border = t2.line,
      col {
        gap = 1, grow = 1,
        text { label, size = 11, weight = 600, color = t2.fg },
        text { desc, size = 10, color = t2.sub },
      },
      tinyBtn(minus, function() onBump(-15) end, { w = 32, key = key .. "-minus" }),
      text { value, size = 12, weight = 600, color = t2.fg, w = 54, text_align = "center", reserve = "54" },
      tinyBtn(plus, function() onBump(15) end, { w = 32, key = key .. "-plus" }),
    }
    return row(n)
  end
  out[#out + 1] = col {
    gap = 6,
    timeRow("nightAt", "NIGHT AT", "warm from this time", nightAt, "−", "+", function(d) screenCall("bumpNight", d) end),
    timeRow("dayAt", "DAY AT", "identity from this time", dayAt, "−", "+", function(d) screenCall("bumpDay", d) end),
  }

  out[#out + 1] = head("OUTPUTS", "Scale is saved per output.")
  local outputs = outputsList()
  local scales = scalesList()
  local currentPick = pickName()
  if #outputs == 0 then
    out[#out + 1] = emptyState("NO OUTPUTS", "The compositor did not report any displays.")
  else
    for _, m in ipairs(outputs) do
      local mon = m
      local name = tostring(mon.name or "Display")
      local active = currentPick == name
      local sub = string.format("%sx%s", tostring(mon.width or "?"), tostring(mon.height or "?"))
      local mode = compactMode(mon.mode)
      if mode ~= "" then sub = sub .. "  ·  " .. mode end
      local kids = { gap = 6 }
      kids[#kids + 1] = row {
        key = "out-" .. name, h = 46, pad_x = 12, gap = 10, align = "center", radius = Theme.radius,
        cursor = "pointer", bg = active and Theme.hot() or t.surface,
        border = active and t.accent or t.line, hover_bg = active and Theme.hot() or Theme.hotSoft(),
        on_click = function() setPick(name) end,
        col {
          gap = 1, grow = 1, shrink = 1,
          text { name, size = 12, weight = active and 600 or 500, color = t.fg },
          text { sub, size = 10, color = t.sub },
        },
        active and text { "ACTIVE", size = 9, weight = 700, tracking = 1, color = t.accent, font = Theme.fontUi() } or nil,
      }
      local sc = tonumber(mon.scale) or 1
      local sl = {
        grow = 1, min_w = 80, h = 10, radius = Theme.radius,
        value = scalePos(sc, scales), color = t.accent, track = t.raised,
        knob = 10, knob_color = t.fg,
        on_change = function(v) applyScreenScale(name, v) end,
        on_done = function(v) applyScreenScale(name, v) end,
      }
      if #scales > 1 then sl.snap = 1 / (#scales - 1) end
      kids[#kids + 1] = row {
        gap = 10, align = "center", pad_left = 2, pad_right = 2,
        text { "SCALE", size = 10, weight = 700, tracking = 1, color = Theme.caption(), font = Theme.fontUi() },
        slider(sl),
        text { fmtScale(sc) .. "x", size = 11, weight = 600, color = t.fg, w = 46, text_align = "end" },
      }
      out[#out + 1] = col(kids)
    end
  end

  local noteText = tostring(sfield("screenNote", "") or "")
  if noteText ~= "" then
    out[#out + 1] = note(noteText)
  end
  return col(out)
end

---------------------------------------------------------------- battery and idle

local function pageBattery()
  local t = palette()
  local out = { gap = 16 }
  local available = battery.available == true
  local percent = tonumber(battery.percent) or 0
  local charging = battery.charging == true
  local state = tostring(battery.state or "")
  local health = tonumber(battery.health) or -1
  local plugged = battery.plugged == true

  local desc
  if available then
    desc = string.format("%d%%", math.floor(percent + 0.5)) .. (charging and "  ·  CHARGING" or "")
  else
    desc = "No battery reported."
  end
  out[#out + 1] = head("BATTERY", desc)

  if available then
    local bits = {}
    if state ~= "" then bits[#bits + 1] = state end
    if plugged then bits[#bits + 1] = "plugged in" end
    if health >= 0 then bits[#bits + 1] = string.format("health %d%%", math.floor(health + 0.5)) end
    local left = fmtDuration(battery.to_empty)
    local full = fmtDuration(battery.to_full)
    if charging and full ~= "" then bits[#bits + 1] = "full in " .. full
    elseif (not charging) and left ~= "" then bits[#bits + 1] = "time left " .. left end
    local low = percent < 15 and not charging
    out[#out + 1] = panel({
      row {
        gap = 10, align = "center",
        col {
          gap = 1, grow = 1,
          text { "CHARGE", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() },
          text { string.format("%d%%", math.floor(percent + 0.5)), size = 24, weight = 700, color = low and t.danger or t.fg },
        },
        text {
          charging and "CHARGING" or (plugged and "PLUGGED IN" or "ON BATTERY"),
          size = 10, weight = 700, tracking = 1, color = charging and t.good or (plugged and t.accent or t.sub),
          font = Theme.fontUi(),
        },
      },
      meter {
        value = math.max(0, math.min(1, percent / 100)), h = 8, radius = Theme.radius,
        color = charging and t.good or (low and t.danger or t.accent), track = t.raised,
      },
      #bits > 0 and text { table.concat(bits, "  ·  "), size = 10, color = t.sub, lines = 2 } or nil,
    }, { gap = 10 })
    local devices = battery.devices or {}
    if #devices > 0 then
      out[#out + 1] = head("DEVICES", "Peripherals with a battery.")
      local list = { gap = 6 }
      for _, d in ipairs(devices) do
        local name = tostring(d.name or d.kind or "Device")
        local p = tonumber(d.percent) or 0
        list[#list + 1] = row {
          key = "bat-" .. name, h = 42, pad_x = 12, gap = 10, align = "center",
          radius = Theme.radius, bg = t.surface, border = t.line,
          col {
            gap = 1, grow = 1,
            text { name, size = 12, weight = 500, color = t.fg },
            text { tostring(d.state or d.kind or ""), size = 10, color = t.sub },
          },
          text { string.format("%d%%", math.floor(p + 0.5)), size = 12, weight = 600, color = t.fg },
        }
      end
      out[#out + 1] = col(list)
    end
  end

  out[#out + 1] = head("IDLE", "Minutes until each step. 0 disables it.")
  local cfgIdle = Config.C.idle or {}
  local idleOn = idleIsOn()
  out[#out + 1] = row {
    key = "idle-master", h = 52, pad_x = 12, gap = 10, align = "center",
    radius = Theme.radius, bg = t.surface, border = t.line,
    col {
      gap = 1, grow = 1,
      text { "IDLE STAGES", size = 12, weight = 600, color = t.fg },
      text {
        idleOn and "armed — turn off to keep the session awake"
          or "disabled — the session never dims, locks, sleeps or hibernates",
        size = 10, color = t.sub, lines = 2,
      },
    },
    switchFor(idleOn, function(onv) setIdleEnabled(onv) end),
  }
  local rows = {
    { key = "dim", label = "DIM", desc = "dim the screen", field = "dimMin", step = 1 },
    { key = "lock", label = "LOCK", desc = "lock the session", field = "lockMin", step = 1 },
    { key = "dpms", label = "SCREEN OFF", desc = "turn displays off", field = "dpmsMin", step = 1 },
    { key = "sleep", label = "SLEEP", desc = "suspend to RAM", field = "sleepMin", step = 5 },
    { key = "hibernate", label = "HIBERNATE", desc = "write to disk and power off", field = "hibernateMin", step = 5 },
  }
  local idleList = { gap = 6 }
  for _, r in ipairs(rows) do
    local value = tonumber(cfgIdle[r.field]) or 0
    local key, step = r.key, r.step
    idleList[#idleList + 1] = row {
      key = "idle-" .. key, h = 44, pad_x = 12, gap = 8, align = "center",
      radius = Theme.radius, bg = t.surface, border = t.line,
      col {
        gap = 1, grow = 1,
        text { r.label, size = 12, weight = 600, color = t.fg },
        text { value > 0 and (tostring(value) .. " min") or "off", size = 10, color = t.sub },
      },
      tinyBtn("−", function() bumpIdle(key, -step) end, { w = 32, key = "idle-" .. key .. "-minus" }),
      text { value > 0 and (tostring(value) .. "m") or "—", size = 12, weight = 600, color = value > 0 and t.fg or t.sub, w = 42, text_align = "center" },
      tinyBtn("+", function() bumpIdle(key, step) end, { w = 32, key = "idle-" .. key .. "-plus" }),
    }
  end
  out[#out + 1] = col(idleList)
  return col(out)
end

---------------------------------------------------------------- clock

local function clockRawZones()
  local ck = Config.C.clock
  local z = ck and ck.zones
  if type(z) == "table" and #z > 0 then return z end
  return nil
end

local function clockZonesForWrite()
  local z = clockRawZones()
  local src = z or (Config.clockZones and Config.clockZones()) or {}
  local out = {}
  for i, v in ipairs(src) do
    local id = tostring(v.id or "")
    local label = v.label and v.label ~= "" and tostring(v.label) or (Config.prettyZone and Config.prettyZone(id)) or id
    out[i] = { id = id, label = label }
  end
  return out
end

local function dropClockZone(index)
  local z = clockRawZones()
  if not z then return end
  local out = {}
  for i, v in ipairs(z) do
    if i ~= index then
      local id = tostring(v.id or "")
      out[#out + 1] = { id = id, label = v.label and v.label ~= "" and tostring(v.label) or (Config.prettyZone and Config.prettyZone(id)) or id }
    end
  end
  Config.update("clock", { zones = out })
end

local function addClockZone()
  local id = trim(S.zoneDraft)
  if id == "" then return end
  local zones = clockZonesForWrite()
  for _, z in ipairs(zones) do
    if z.id == id then
      S.zoneDraft = ""
      return
    end
  end
  zones[#zones + 1] = { id = id, label = (Config.prettyZone and Config.prettyZone(id)) or id }
  Config.update("clock", { zones = zones })
  S.zoneDraft = ""
end

local function pageClock()
  local t = palette()
  local ck = Config.C.clock or {}
  local twelve = ck.twelveHour == true
  local out = { gap = 16 }

  out[#out + 1] = head("FORMAT", "How the bar clock reads.")
  local fmtGrid = { cols = 2, gap = 8 }
  fmtGrid[#fmtGrid + 1] = pickBtn("12 HOUR", twelve, function() Config.update("clock", { twelveHour = true }) end, { key = "clock-12" })
  fmtGrid[#fmtGrid + 1] = pickBtn("24 HOUR", not twelve, function() Config.update("clock", { twelveHour = false }) end, { key = "clock-24" })
  out[#out + 1] = grid(fmtGrid)

  out[#out + 1] = head("ZONES", "Extra clock zones. Click REMOVE to drop one.")
  local raw = clockRawZones()
  if not raw then
    local localZone = Config.localZone and Config.localZone() or "Local"
    local label = Config.prettyZone and Config.prettyZone(localZone) or localZone
    out[#out + 1] = note(label .. "  ·  AUTO", Theme.caption())
  else
    local zones = Config.clockZones and Config.clockZones() or raw
    local list = { gap = 6 }
    for i, z in ipairs(zones) do
      local index = i
      local id = tostring(z.id or "")
      local label = z.label and z.label ~= "" and tostring(z.label) or id
      list[#list + 1] = row {
        key = "zone-" .. tostring(index) .. "-" .. id, h = 44, pad_x = 12, gap = 10, align = "center",
        radius = Theme.radius, bg = t.surface, border = t.line,
        text { "●", size = 12, color = t.accent },
        col {
          gap = 1, grow = 1, shrink = 1,
          text { label, size = 12, weight = 500, color = t.fg },
          id ~= "" and text { id, size = 10, color = t.sub } or nil,
        },
        button {
          key = "zone-remove-" .. tostring(index),
          text = "REMOVE", h = 28, pad_x = 10, radius = Theme.radius,
          bg = t.surface, hover_bg = fade(t.danger, 0.14), border = t.line, color = t.danger,
          size = 9, weight = 700, tracking = 1, font = Theme.fontUi(),
          on_click = function() dropClockZone(index) end,
        },
      }
    end
    out[#out + 1] = col(list)
  end

  out[#out + 1] = row {
    h = 36, gap = 8, align = "center",
    input {
      key = "clock-zone", grow = 1, h = 34, pad_x = 10, radius = Theme.radius,
      bg = t.surface, border = t.line, text = S.zoneDraft,
      placeholder = "Add zone, e.g. Europe/Moscow", placeholder_color = t.sub,
      font = Theme.fontUi(),
      on_change = function(v) S.zoneDraft = v end,
      on_submit = function(v) S.zoneDraft = v; addClockZone() end,
    },
    button {
      key = "clock-zone-add",
      text = "ADD", h = 34, pad_x = 14, radius = Theme.radius,
      bg = Theme.hot(), hover_bg = Theme.hotSoft(), border = t.accent, color = t.accent,
      size = 10, weight = 700, tracking = 1, font = Theme.fontUi(),
      on_click = addClockZone,
    },
  }
  return col(out)
end

---------------------------------------------------------------- font

local function faceInfo(face)
  local ap = (Config.defaults and Config.defaults.appearance) or {}
  if face == "jp" then
    return { key = "fontJp", label = "JAPANESE", current = Theme.fontJp(), default = ap.fontJp or "Noto Sans CJK JP", preview = "単 あ" }
  elseif face == "icons" then
    return { key = "fontIcons", label = "ICONS", current = Theme.fontIcons(), default = ap.fontIcons or "Symbols Nerd Font", preview = "󰂜 󰃠" }
  end
  return { key = "fontUi", label = "UI", current = Theme.fontUi(), default = ap.fontUi or "JetBrains Mono", preview = "Aa" }
end

local function setFontFace(face, name)
  local info = faceInfo(face)
  if not info.key then return end
  local patch = {}
  patch[info.key] = (name == info.default) and "" or name
  Config.update("appearance", patch)
  applyFontDefaults()
end

local function setFontPx(n)
  n = tonumber(n)
  if not n then return end
  n = math.floor(n + 0.5)
  if n < 6 then n = 6 elseif n > 64 then n = 64 end
  local ap = (Config.defaults and Config.defaults.appearance) or {}
  local def = tonumber(ap.fontPx) or 13
  Config.update("appearance", { fontPx = (n == def) and 0 or n })
  S.sizeDraft = tostring(n)
  applyFontDefaults()
end

local function commitFontSize(textValue)
  local n = tonumber(trim(textValue))
  if not n then
    S.sizeDraft = tostring(Theme.fontPx())
    return
  end
  setFontPx(n)
end

local function resetType()
  Config.update("appearance", { fontUi = "", fontJp = "", fontIcons = "", fontPx = 0 })
  applyFontDefaults()
  S.sizeDraft = tostring(Theme.fontPx())
  S.fontQuery = ""
end

local function fontsShown()
  local q = trim(S.fontQuery or ""):lower()
  local info = faceInfo(S.face)
  local out, seen = {}, {}
  local function add(name)
    name = trim(name)
    if name == "" or seen[name] then return end
    seen[name] = true
    out[#out + 1] = name
  end
  if q == "" then
    add(info.default)
    add(info.current)
  end
  for _, name in ipairs(S.fonts or {}) do
    if q == "" or tostring(name):lower():find(q, 1, true) then add(name) end
  end
  return out
end

local function pageFont(bodyH, bodyW)
  local t = palette()
  local out = { gap = 12 }
  local info = faceInfo(S.face)

  local tabs = { h = 36, pad = 3, gap = 4, radius = Theme.radius, bg = t.surface, border = Theme.hairline(), w = math.min(330, bodyW) }
  for _, f in ipairs({ { id = "ui", label = "UI" }, { id = "jp", label = "JAPANESE" }, { id = "icons", label = "ICONS" } }) do
    local fid, flabel = f.id, f.label
    local active = S.face == fid
    tabs[#tabs + 1] = button {
      key = "face-" .. fid, text = flabel, grow = 1, h = 28, pad_x = 4, radius = Theme.radius,
      bg = active and Theme.hot() or "transparent", hover_bg = Theme.hotSoft(),
      border = active and t.accent or nil, color = active and t.accent or t.sub,
      size = 10, weight = active and 700 or 600, tracking = 1, font = Theme.fontUi(),
      on_click = function()
        if S.face ~= fid then
          S.face = fid
          S.fontQuery = ""
        end
      end,
    }
  end
  out[#out + 1] = row(tabs)

  local sizeRow = { gap = 8, align = "center", h = 32 }
  sizeRow[#sizeRow + 1] = text { "SIZE", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() }
  sizeRow[#sizeRow + 1] = row {
    h = 32, pad = 2, gap = 2, radius = Theme.radius, bg = t.surface, border = Theme.hairline(), align = "center",
    tinyBtn("−", function() setFontPx(Theme.fontPx() - 1) end, { w = 30, h = 28, bg = t.surface, key = "font-size-minus" }),
    input {
      key = "font-size", w = 54, h = 28, pad_x = 4, radius = Theme.radius,
      bg = t.bg, border = t.line, text = S.sizeDraft, placeholder = tostring(Theme.fontPx()),
      placeholder_color = t.sub, text_align = "center", size = 12, weight = 600, font = Theme.fontUi(),
      on_change = function(v) S.sizeDraft = v end,
      on_submit = function(v) S.sizeDraft = v; commitFontSize(v) end,
    },
    tinyBtn("+", function() setFontPx(Theme.fontPx() + 1) end, { w = 30, h = 28, bg = t.surface, key = "font-size-plus" }),
  }
  sizeRow[#sizeRow + 1] = text { "PX", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() }
  sizeRow[#sizeRow + 1] = button {
    text = "RESET", h = 30, pad_x = 12, radius = Theme.radius,
    bg = t.surface, hover_bg = Theme.hotSoft(), border = t.line, color = t.sub,
    size = 10, weight = 700, tracking = 1, font = Theme.fontUi(), on_click = resetType,
  }
  out[#out + 1] = row(sizeRow)

  local currentRow = { h = 42, gap = 10, align = "center" }
  currentRow[#currentRow + 1] = col {
    gap = 2, grow = 1,
    text { "CURRENT  ·  " .. info.label, size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi() },
    text { info.current, size = 13, weight = 600, color = t.fg },
  }
  currentRow[#currentRow + 1] = row {
    w = 96, h = 42, radius = Theme.radius, bg = t.surface, border = Theme.hairline(),
    align = "center", justify = "center",
    text { info.preview, font = info.current, size = 15, color = t.fg },
  }
  out[#out + 1] = row(currentRow)

  out[#out + 1] = row {
    h = 34, pad_x = 10, gap = 8, align = "center", radius = Theme.radius,
    bg = t.surface, border = Theme.hairline(),
    text { "󰍉", font = Theme.fontIcons(), size = 13, color = t.sub },
    input {
      key = "font-search", grow = 1, h = 28, pad_x = 0, bg = "transparent",
      text = S.fontQuery, placeholder = "Search fonts", placeholder_color = t.sub,
      font = Theme.fontUi(),
      on_change = function(v) S.fontQuery = v end,
    },
  }

  local shown = fontsShown()
  local fixed = 36 + 32 + 42 + 34 + 4 * 12
  local listH = math.max(80, bodyH - fixed - 2)
  local selIdx = nil
  for i, name in ipairs(shown) do
    if name == info.current then selIdx = i; break end
  end
  if #shown == 0 then
    out[#out + 1] = col { h = listH, align = "center", justify = "center", emptyState("NO FONTS", "Try another spelling.") }
  else
    out[#out + 1] = list {
      items = shown, row = 34, h = listH, w = bodyW, selected = selIdx, gap = 2,
      render = function(name)
        local active = name == info.current
        local t2 = palette()
        return button {
          key = name, h = 34, pad_x = 10, gap = 10, align = "center", radius = Theme.radius,
          bg = active and Theme.hot() or nil, hover_bg = Theme.hotSoft(),
          border = active and t2.accent or nil, cursor = "pointer",
          on_click = function() setFontFace(S.face, name) end,
          text { name, grow = 1, shrink = 1, size = 12, weight = active and 600 or 400, color = active and t2.accent or t2.fg },
          text { info.preview, font = name, size = 13, color = active and t2.accent or t2.sub },
        }
      end,
    }
  end
  out.h = bodyH
  return col(out)
end

---------------------------------------------------------------- style

local Demo = state { on = true, value = 1, runs = 0 }
local demoAnim, demoReplayTimer

local function stopDemoAnim()
  if demoAnim then
    pcall(function() demoAnim:stop() end)
    demoAnim = nil
  end
end

local function cancelDemoReplay()
  if demoReplayTimer then
    demoReplayTimer:stop()
    demoReplayTimer = nil
  end
end

local function startDemoSpring()
  stopDemoAnim()
  local dur = math.max(1, math.floor((tonumber(Motion.slow) or 380) * 1.6 + 0.5))
  if dur <= 1 or Motion.kind == "instant" then
    Demo.value = 1
    return
  end
  Demo.value = 0
  demoAnim = animate {
    from = 0, to = 1, ms = dur, ease = "linear",
    step = function(k)
      local v = 1 - math.exp(-7 * k) * (math.cos(5.62 * k) + 1.2456 * math.sin(5.62 * k))
      Demo.value = v
    end,
    done = function()
      demoAnim = nil
      Demo.value = 1
    end,
  }
end

local function replayDemo()
  stopDemoAnim()
  cancelDemoReplay()
  Demo.runs = Demo.runs + 1
  Demo.on = false
  Demo.value = 0
  demoReplayTimer = timer(16, function()
    demoReplayTimer = nil
    Demo.on = true
    startDemoSpring()
  end)
end

local function scheduleReplay(delay)
  cancelDemoReplay()
  demoReplayTimer = timer(delay or 16, function()
    demoReplayTimer = nil
    replayDemo()
  end)
end

watch(function() return Ui.settings == true and Ui.settingsPage == "style" end, function(on)
  if on then
    scheduleReplay(80)
  else
    cancelDemoReplay()
    stopDemoAnim()
    Demo.on, Demo.value = true, 1
  end
end)

watch(function() return tostring(Motion.kind) .. ":" .. tostring(Motion.speedPct) end, function()
  if Ui.settings == true and Ui.settingsPage == "style" then scheduleReplay(30) end
end)

local function stylePreview(t, panel, r)
  local tBg, tSurface, tFg, tFgSub, tAccent, tLine = t.bg, t.surface, t.fg, t.sub, t.accent, t.line
  local tChip = panel and fade(tAccent, 0.10) or t.raised
  local tHot = panel and fade(tAccent, 0.10) or t.raised
  local tBorder = panel and tAccent or tLine
  local chipBorder = panel and 1 or 0
  local thumb = panel and 12 or 8
  local trackH = panel and 6 or 4
  local frame = stack {
    w = 232, h = 112, bg = tBg, border = tBorder, border_width = 1, radius = Theme.radius,
    align = "start", valign = "start",
  }
  -- mini bar strip
  local strip = stack {
    x = 1, y = 0, w = 230, h = 16, bg = tBg, align = "start", valign = "start",
  }
  if panel then
    strip[#strip + 1] = row { x = 0, y = 15, w = 230, h = 1, bg = tAccent }
  end
  local desk = stack {
    x = 4, y = 0, w = 16, h = 16, align = "start", valign = "start",
  }
  if panel then
    desk[#desk + 1] = col { x = 0, y = 3, w = 2, h = 10, bg = tAccent, radius = 1 }
  else
    desk[#desk + 1] = row { x = 2, y = 15, w = 12, h = 1, bg = tAccent }
  end
  desk[#desk + 1] = row { x = 4, y = 7, w = 8, h = 2, bg = tFg }
  strip[#strip + 1] = desk
  strip[#strip + 1] = row { x = 105, y = 7, w = 22, h = 2, bg = tFgSub }
  frame[#frame + 1] = strip
  -- rail chip
  local rail = stack {
    x = 8, y = 24, w = 214, h = 18, bg = tHot, radius = Theme.radius,
    align = "start", valign = "start",
  }
  if panel then
    rail[#rail + 1] = col { x = 0, y = 4, w = 2, h = 10, bg = tAccent, radius = 1 }
  end
  rail[#rail + 1] = row { x = 10, y = 8, w = 30, h = 2, bg = tAccent }
  frame[#frame + 1] = rail
  -- chip button
  local chip = stack {
    x = 8, y = 49, w = 46, h = 16, bg = tChip, radius = Theme.radius,
    border = panel and tAccent or nil, border_width = chipBorder,
    align = "start", valign = "start",
  }
  chip[#chip + 1] = row { x = 11, y = 7, w = 24, h = 2, bg = tAccent }
  frame[#frame + 1] = chip
  -- slider
  local slider = stack {
    x = 8, y = 72, w = 214, h = 10, align = "start", valign = "start",
  }
  local ty = math.floor((10 - trackH) / 2)
  slider[#slider + 1] = col { x = 0, y = ty, w = 214, h = trackH, bg = tSurface, radius = Theme.radius }
  slider[#slider + 1] = col { x = 0, y = ty, w = 107, h = trackH, bg = tAccent, radius = Theme.radius }
  if panel then
    slider[#slider + 1] = col {
      x = -2, y = ty - 2, w = 111, h = trackH + 4, radius = Theme.radius,
      border = fade(tAccent, 0.35), border_width = 2,
    }
  end
  local thY = math.floor((10 - thumb) / 2)
  slider[#slider + 1] = col {
    x = 107 - thumb / 2, y = thY, w = thumb, h = thumb, bg = tAccent,
    radius = Theme.radius,
    border = tBg, border_width = 1,
  }
  frame[#frame + 1] = slider
  return frame
end

local function styleCard(st)
  local t = palette()
  local kind = tostring(st.key or st.kind or "")
  local panel = kind == "chrome" or kind == "panel"
  local active = Theme.style() == kind
  local r = Theme.radius
  local activeBg = active and fade(t.accent, 0.06) or nil
  local card = row {
    key = "style-" .. kind,
    h = 152, pad_left = 16, pad_right = 14, gap = 16, align = "center",
    radius = r,
    bg = activeBg,
    hover_bg = active and activeBg or t.raised,
    border = active and t.accent or t.line,
    hover_border = t.accent,
    border_width = 1,
    animate = Motion.fast, ease = Motion.easeOut,
    cursor = "pointer",
    on_click = function() Theme.setStyle(kind) end,
  }
  card[#card + 1] = stylePreview(t, panel, r)
  local info = { gap = 6, grow = 1, align = "start" }
  info[#info + 1] = text { tostring(st.label or kind), size = 14, weight = 500, color = active and t.accent or t.fg, font = Theme.fontUi() }
  info[#info + 1] = text { tostring(st.blurb or ""), size = 11, color = t.sub, lines = 3, leading = 1.2, font = Theme.fontUi() }
  if active then
    info[#info + 1] = text { "SELECTED", size = Theme.typeCaption(), weight = 400, tracking = Theme.captionTracking(), color = Theme.caption(), font = Theme.fontUi() }
  end
  card[#card + 1] = col(info)
  return card
end

local function motionDemo(t)
  local r = Theme.radius
  local bar = stack {
    key = "motion-demo", h = 112, pad = 10, radius = r, bg = t.bg, border = t.line, border_width = 1,
    cursor = "pointer", on_click = replayDemo, align = "stretch", valign = "stretch",
  }
  local stage = stack { key = "motion-stage", w_frac = 1, h_frac = 1, align = "start", valign = "start" }
  local minibar = row { x = 0, y = 0, w_frac = 1, h = 14, bg = t.surface, align = "center" }
  local tabs = { x = 8, gap = 5, align = "center" }
  tabs[#tabs + 1] = row { w = 14, h = 3, radius = 1, bg = t.accent }
  tabs[#tabs + 1] = row { w = 7, h = 3, radius = 1, bg = t.line }
  tabs[#tabs + 1] = row { w = 7, h = 3, radius = 1, bg = t.line }
  tabs[#tabs + 1] = row { w = 7, h = 3, radius = 1, bg = t.line }
  minibar[#minibar + 1] = row(tabs)
  stage[#stage + 1] = minibar

  -- 1. a popout pulled out of the bar, with the same damped spring as BarPop.
  local popH = math.max(0, math.floor(34 * (tonumber(Demo.value) or 0) + 0.5))
  local slot = stack {
    key = "demo-pop-slot", x = 0, y = 14, w = 96, h = popH, clip = true,
    align = "start", valign = "start",
  }
  local pop = col {
    key = "demo-pop", w = 96, h = 34, radius = r,
    bg = fade(t.accent, 0.14), border = t.accent, border_width = 1,
    align = "center", justify = "center", gap = 3,
  }
  pop[#pop + 1] = row { w = 54, h = 3, radius = 1, bg = fade(t.fg, 75 / 255) }
  pop[#pop + 1] = row { w = 34, h = 3, radius = 1, bg = fade(t.fg, 40 / 255) }
  slot[#slot + 1] = pop
  stage[#stage + 1] = slot

  -- 2. a panel arriving.
  if Demo.on then
    local panelCard = col {
      key = "demo-panel", align_self = "end", x = -4, y = 20, w = 116, h = 54, radius = r, pad = 9, gap = 5,
      bg = t.surface, border = t.line, border_width = 1,
      animate = Motion.panel, ease = Motion.enterEase,
      enter = { opacity = 0, y = 20 + (Motion.panelY or 18) },
    }
    panelCard[#panelCard + 1] = row { w = 84, h = 3, radius = 1, bg = fade(t.fg, 70 / 255) }
    panelCard[#panelCard + 1] = row { w = 84, h = 3, radius = 1, bg = fade(t.fg, 35 / 255) }
    panelCard[#panelCard + 1] = row { w = 48, h = 3, radius = 1, bg = fade(t.fg, 35 / 255) }
    stage[#stage + 1] = panelCard
  end

  -- 3. a toast sliding in from the right.
  if Demo.on then
    local toast = row {
      key = "demo-toast", align_self = "end", x = -4, y = 68, w = 74, h = 20, radius = r,
      bg = fade(t.good, 0.16), border = t.good, border_width = 1,
      animate = Motion.slow, ease = Motion.enterEase,
      enter = { opacity = 0, x = -4 + (Motion.toastX or 32) },
    }
    stage[#stage + 1] = toast
  end

  stage[#stage + 1] = text {
    string.format("pop %d · panel %d · toast %d ms · %d%%", tonumber(Motion.pop) or 0, tonumber(Motion.panel) or 0, tonumber(Motion.slow) or 0, tonumber(Motion.speedPct) or 100),
    x = 4, y = 2, valign = "end", size = 10, color = t.sub, font = Theme.fontUi(),
  }
  stage[#stage + 1] = text {
    Demo.on and "replay" or "…", align_self = "end", x = -4, y = 2, valign = "end", size = 10, color = t.accent, font = Theme.fontUi(),
  }
  bar[#bar + 1] = stage
  return bar
end

local function pageStyle()
  local t = palette()
  local out = { gap = 16 }

  out[#out + 1] = head("BAR", "Which screen edge holds the shell bar.")
  local edge = Theme.barEdge()
  local edgeGrid = { cols = 4, gap = 8 }
  for _, e in ipairs({ { "top", "TOP" }, { "bottom", "BOTTOM" }, { "left", "LEFT" }, { "right", "RIGHT" } }) do
    local id, label = e[1], e[2]
    edgeGrid[#edgeGrid + 1] = pickBtn(label, edge == id, function() Theme.setBarEdge(id) end, { key = "edge-" .. id })
  end
  out[#out + 1] = grid(edgeGrid)

  out[#out + 1] = head("MATERIAL", "Frosted wallpaper behind the bar, its menus and the drawer.",
    switchFor(Theme.glass(), function(onv) Config.update("appearance", { glass = onv }) end))
  out[#out + 1] = head("HOVER", "Resting on a bar button opens its menu; leaving closes it again. Clicked menus stay put.",
    switchFor(Theme.hoverMenus(), function(onv) Config.update("appearance", { hoverMenus = onv }) end))

  out[#out + 1] = head("CHROME", "Whole shell chrome. Palettes stay on Color.")
  local styleList = { gap = 8 }
  for _, st in ipairs(Theme.styles or {}) do
    styleList[#styleList + 1] = styleCard(st)
  end
  out[#out + 1] = col(styleList)

  out[#out + 1] = head("ANIMATION", "Pops drop from the bar. Panels, lock, and toasts travel.")
  out[#out + 1] = motionDemo(t)
  local motionGrid = { cols = 4, gap = 8 }
  for _, m in ipairs(Motion.styles or {}) do
    local key = m.key
    local active = Motion.kind == key
    motionGrid[#motionGrid + 1] = pickBtn(tostring(m.label or key), active, function()
      Motion.setMotion(key)
    end, { key = "motion-" .. tostring(key) })
  end
  out[#out + 1] = grid(motionGrid)

  local minS = tonumber(Motion.speedMin) or 50
  local maxS = tonumber(Motion.speedMax) or 200
  local span = math.max(1, maxS - minS)
  local curPct = tonumber(Motion.speedPct) or 100
  local preview = tonumber(S.speedPreview)
  local shownPct = curPct
  local sliderVal = (curPct - minS) / span
  if preview and preview >= 0 then
    sliderVal = preview
    shownPct = math.floor(minS + preview * span + 0.5)
  end
  out[#out + 1] = panel({
    row {
      gap = 10, align = "center",
      text { "SPEED", size = 10, weight = 700, tracking = 2, color = Theme.caption(), font = Theme.fontUi(), grow = 1 },
      text { tostring(math.floor(shownPct + 0.5)) .. "%", size = 13, weight = 600, color = t.fg },
    },
    slider {
      value = math.max(0, math.min(1, sliderVal)), h = 10, radius = Theme.radius,
      color = t.accent, track = t.raised, knob = 10, knob_color = t.fg, step = 0.05,
      on_change = function(v) S.speedPreview = v end,
      on_done = function(v)
        S.speedPreview = -1
        Motion.setSpeed(minS + v * span)
      end,
    },
  }, { gap = 10 })

  local blurb = ""
  for _, m in ipairs(Motion.styles or {}) do
    if m.key == Motion.kind then blurb = tostring(m.blurb or ""); break end
  end
  if blurb ~= "" then out[#out + 1] = note(blurb) end
  out[#out + 1] = note("Click the strip to replay it with the current preset and speed.")
  return col(out)
end

---------------------------------------------------------------- color

local presetCache = {}
local function presetPalette(kind, name)
  local key = tostring(kind) .. "/" .. tostring(name)
  local p = presetCache[key]
  if not p and Theme.preset then
    local ok, r = pcall(Theme.preset, kind, name)
    if ok and type(r) == "table" then p = r; presetCache[key] = p end
  end
  return p or { label = name, bg = "#1b1b1f", surface = "#252525", fg = "#d4d4d4", accent = "#e0e0e0" }
end

local function swatch(color, fallback)
  local t = palette()
  return row { w = 16, h = 16, radius = 2, bg = color or fallback, border = fade(t.fg, 0.25) }
end

local function skinChip(label, pal, active, onClick, key)
  local t = palette()
  local bg = pal.bg or t.surface
  local fg = pal.fg or t.fg
  local accent = pal.accent or t.accent
  return button {
    key = key, h = 68, pad = 9, gap = 6, radius = Theme.radius, align = "start", justify = "start",
    bg = active and Theme.hot() or bg, hover_bg = active and Theme.hot() or Theme.hotSoft(),
    border = active and accent or fade(fg, 0.25), cursor = "pointer", on_click = onClick,
    text { label, size = 11, weight = active and 700 or 600, color = fg, font = Theme.fontUi(), text_align = "start" },
    row {
      gap = 4, align = "center",
      swatch(pal.bg, t.bg),
      swatch(pal.surface, t.surface),
      swatch(pal.fg, t.fg),
      swatch(pal.accent, t.accent),
      spacer(),
      active and text { "●", size = 10, color = accent } or nil,
    },
  }
end

local function pageColor()
  local t = palette()
  local out = { gap = 16 }
  local sampleWall = Config.C.theme == nil or Config.C.theme.sampleWall ~= false

  out[#out + 1] = head("WALL", "Whether a new wallpaper also repaints the palette.")
  local wallGrid = { cols = 2, gap = 8 }
  wallGrid[#wallGrid + 1] = pickBtn("PULL COLORS", sampleWall, function() Config.update("theme", { sampleWall = true }) end, { key = "wall-pull" })
  wallGrid[#wallGrid + 1] = pickBtn("KEEP PALETTE", not sampleWall, function() Config.update("theme", { sampleWall = false }) end, { key = "wall-keep" })
  out[#out + 1] = grid(wallGrid)
  out[#out + 1] = note(sampleWall and "Pick a wall and pull colors from it." or "Pick a wall and keep this palette.")

  out[#out + 1] = head("PALETTES", "Named colors. Shell chrome is on Style.")
  local palNow = Theme.colors() or {}
  local chips = { cols = 4, gap = 8 }
  chips[#chips + 1] = skinChip(
    "From wall",
    { bg = palNow.bg, surface = palNow.surface, fg = palNow.fg, accent = palNow.accent },
    Theme.fromWall(),
    function() Theme.setTheme("wall", "wall") end,
    "skin-wall"
  )
  for _, pr in ipairs(Theme.presets or {}) do
    local kind, name = pr.kind, pr.name
    local pal = presetPalette(kind, name)
    local label = pr.label or pal.label or name
    local active = Theme.kind() == kind and Theme.name() == name
    chips[#chips + 1] = skinChip(
      label,
      { bg = pal.bg, surface = pal.surface, fg = pal.fg, accent = pal.accent },
      active,
      function() Theme.setTheme(kind, name) end,
      "skin-" .. tostring(kind) .. "-" .. tostring(name)
    )
  end
  out[#out + 1] = grid(chips)
  return col(out)
end

---------------------------------------------------------------- search

local PAGE_HAY = {
  system = "system host os kernel cpu gpu ram disk uptime",
  sound = "sound volume mute output mic mixer apps",
  network = "network wifi ssid vpn scan",
  bluetooth = "bluetooth buds adapter scan pair",
  screen = "screen monitor display scale gamma output edp brightness layout first second extend",
  battery = "battery idle dim lock sleep hibernate rest power",
  clock = "clock timezone 12 24 hour",
  font = "font type typeface ui japanese icons size reset",
  style = "style chrome panel tanjun minimal look shell rail animation motion speed bar edge position",
  color = "color theme palette preset wallpaper",
}

local function catalog()
  local out = {}
  for _, p in ipairs(Ui.pages or {}) do
    out[#out + 1] = { title = tostring(p.label or p.key), sub = "PAGE", hint = tostring(p.about or ""), hay = PAGE_HAY[p.key] or tostring(p.label or p.key), page = p.key }
  end
  out[#out + 1] = { title = "UI FONT", sub = "FONT", hint = "Browse interface typefaces", hay = "ui font jetbrains mono typeface", page = "font", face = "ui" }
  out[#out + 1] = { title = "JAPANESE FONT", sub = "FONT", hint = "Browse Japanese typefaces", hay = "japanese font noto sans cjk jp 単", page = "font", face = "jp" }
  out[#out + 1] = { title = "ICON FONT", sub = "FONT", hint = "Browse icon typefaces", hay = "icons font nerd symbols", page = "font", face = "icons" }
  out[#out + 1] = { title = "12 HOUR", sub = "CLOCK", hint = "Use a twelve-hour clock", hay = "12 hour am pm clock", page = "clock" }
  out[#out + 1] = { title = "24 HOUR", sub = "CLOCK", hint = "Use a twenty-four-hour clock", hay = "24 hour clock", page = "clock" }
  out[#out + 1] = { title = "SCALE", sub = "SCREEN", hint = "Fractional scaling for this output", hay = "scale 1.2 fractional scaling monitor", page = "screen" }
  out[#out + 1] = { title = "NIGHT AT", sub = "SCREEN", hint = "When the screen turns warm", hay = "night at sunset 21:00 timer hyprsunset warm", page = "screen" }
  out[#out + 1] = { title = "DAY AT", sub = "SCREEN", hint = "When the screen returns to normal", hay = "day at sunrise 5:30 identity timer hyprsunset", page = "screen" }
  out[#out + 1] = { title = "DIM", sub = "POWER", hint = "Time before the screen dims", hay = "dim brightness idle 2 min rest", page = "battery" }
  out[#out + 1] = { title = "LOCK", sub = "POWER", hint = "Time before the session locks", hay = "lock idle 5 min rest", page = "battery" }
  out[#out + 1] = { title = "SCREEN OFF", sub = "POWER", hint = "Time before the display sleeps", hay = "screen off dpms idle 10 min rest", page = "battery" }
  out[#out + 1] = { title = "SLEEP", sub = "POWER", hint = "Time before the machine suspends", hay = "sleep suspend idle 15 min rest", page = "battery" }
  out[#out + 1] = { title = "HIBERNATE", sub = "POWER", hint = "Time before the machine hibernates", hay = "hibernate idle 30 min rest later", page = "battery" }
  out[#out + 1] = { title = "ANIMATION SPEED", sub = "STYLE", hint = "Scale every duration", hay = "animation speed motion duration fast slow slider", page = "style" }
  out[#out + 1] = { title = "BAR POSITION", sub = "STYLE", hint = "Which screen edge holds the bar", hay = "bar position edge top bottom left right", page = "style" }
  out[#out + 1] = { title = "From wall", sub = "COLOR · WALL", hint = "Palette sampled from the wallpaper", hay = "from wall wallpaper accent sample", themeKind = "wall", themeName = "wall" }
  for _, p in ipairs(Theme.presets or {}) do
    local kind, name = p.kind, p.name
    local label = p.label or name
    out[#out + 1] = { title = tostring(label), sub = "COLOR · " .. string.upper(tostring(kind or "")), hint = "Palette preset", hay = tostring(label) .. " " .. tostring(name) .. " " .. tostring(kind) .. " color theme palette", themeKind = kind, themeName = name }
  end
  for _, s in ipairs(Theme.styles or {}) do
    out[#out + 1] = { title = tostring(s.label or s.key), sub = "STYLE", hint = tostring(s.blurb or ""), hay = tostring(s.key or "") .. " " .. tostring(s.label or "") .. " " .. tostring(s.blurb or "") .. " chrome panel tanjun minimal", styleKey = s.key }
  end
  for _, m in ipairs(Motion.styles or {}) do
    out[#out + 1] = { title = tostring(m.label or m.key), sub = "MOTION", hint = tostring(m.blurb or ""), hay = tostring(m.key or "") .. " " .. tostring(m.label or "") .. " " .. tostring(m.blurb or "") .. " animation motion", motionKey = m.key }
  end
  for _, e in ipairs({ { "top", "TOP" }, { "bottom", "BOTTOM" }, { "left", "LEFT" }, { "right", "RIGHT" } }) do
    out[#out + 1] = { title = "Bar on " .. e[2], sub = "BAR EDGE", hint = "Move the shell bar", hay = "bar position edge " .. e[1], action = "barEdge", value = e[1] }
  end
  out[#out + 1] = { title = "Glass material", sub = "MATERIAL", hint = Theme.glass() and "On · click to turn off" or "Off · click to turn on", action = "toggleGlass" }
  out[#out + 1] = { title = "Hover menus", sub = "HOVER", hint = Theme.hoverMenus() and "On · click to turn off" or "Off · click to turn on", action = "toggleHover" }
  out[#out + 1] = { title = "Pull colors from wall", sub = "COLOR", hint = "Sample the palette from each wallpaper", action = "sampleWall", value = true }
  out[#out + 1] = { title = "Keep palette on wall", sub = "COLOR", hint = "Do not repaint from the wallpaper", action = "sampleWall", value = false }
  out[#out + 1] = { title = "Night light", sub = "SCREEN", hint = sfield("nightOn", false) and "On · click to turn off" or "Off · click to turn on", hay = "night light kelvin temperature warmth hyprsunset", action = "toggleNight" }
  for _, d in ipairs({ { "first", "FIRST" }, { "second", "SECOND" }, { "extend", "EXTEND" } }) do
    out[#out + 1] = { title = "Desk: " .. d[1], sub = "SCREEN", hint = "Send bar and desk to display " .. d[2], hay = "desk display layout " .. d[1], action = "desk", value = d[1] }
  end
  return out
end

local function buildHits(query)
  local q = trim(query):lower()
  if q == "" then return {} end
  local tokens = {}
  for tok in q:gmatch("%S+") do tokens[#tokens + 1] = tok end
  local hits = {}
  local all = catalog()
  for i, item in ipairs(all) do
    local hay = (tostring(item.title or "") .. " " .. tostring(item.sub or "") .. " " .. tostring(item.hint or "") .. " " .. tostring(item.hay or "")):lower()
    local ok = true
    for _, tok in ipairs(tokens) do
      if not hay:find(tok, 1, true) then ok = false; break end
    end
    if ok then
      local title = tostring(item.title or ""):lower()
      local score = 3
      if title == q then score = 0
      elseif title:sub(1, #q) == q then score = 1
      elseif title:find(q, 1, true) then score = 2 end
      item.score = score
      item.order = i
      hits[#hits + 1] = item
    end
  end
  table.sort(hits, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    return a.order < b.order
  end)
  return hits
end

local function takeHit(hit)
  if not hit then return end
  S.query = ""
  S.hitIndex = 1
  if hit.page then
    if hit.face then
      S.face = hit.face
      S.fontQuery = ""
    end
    local monitor = Ui.settingsMonitor
    if monitor and monitor ~= "" then Ui.openSettingsPage(hit.page, monitor) else Ui.openSettingsPage(hit.page) end
  elseif hit.themeKind then
    Theme.setTheme(hit.themeKind, hit.themeName)
  elseif hit.styleKey then
    Theme.setStyle(hit.styleKey)
  elseif hit.motionKey then
    Motion.setMotion(hit.motionKey)
  elseif hit.action == "barEdge" then
    Theme.setBarEdge(hit.value)
  elseif hit.action == "toggleGlass" then
    Config.update("appearance", { glass = not Theme.glass() })
  elseif hit.action == "toggleHover" then
    Config.update("appearance", { hoverMenus = not Theme.hoverMenus() })
  elseif hit.action == "sampleWall" then
    Config.update("theme", { sampleWall = hit.value == true })
  elseif hit.action == "toggleNight" then
    screenCall("setNightOn", not (sfield("nightOn", false) == true))
  elseif hit.action == "desk" then
    screenCall("setDesk", hit.value)
  end
end

local function handleKey(key)
  if key == "Escape" then
    if S.query ~= "" then
      S.query = ""
      S.hitIndex = 1
    else
      Ui.closeMenus()
    end
    return
  end
  if S.query == "" then return end
  local hits = buildHits(S.query)
  if #hits == 0 then return end
  local at = math.max(1, math.min(tonumber(S.hitIndex) or 1, #hits))
  if key == "Down" then
    S.hitIndex = (at % #hits) + 1
  elseif key == "Up" then
    S.hitIndex = ((at - 2) % #hits) + 1
  elseif key == "Return" or key == "KP_Enter" then
    takeHit(hits[at])
  end
end

---------------------------------------------------------------- page dispatch and view

local function pageBody(page, bodyH, bodyW)
  if page == "font" then return pageFont(bodyH, bodyW) end
  local inner
  if page == "sound" then inner = pageSound()
  elseif page == "network" then inner = pageNetwork()
  elseif page == "bluetooth" then inner = pageBluetooth()
  elseif page == "screen" then inner = pageScreen()
  elseif page == "battery" then inner = pageBattery()
  elseif page == "clock" then inner = pageClock()
  elseif page == "style" then inner = pageStyle()
  elseif page == "color" then inner = pageColor()
  else inner = pageSystem() end
  return scroll { h = bodyH, inner }
end

local function searchBody(hits, bodyH)
  local t = palette()
  if #hits == 0 then
    return col { h = bodyH, align = "center", justify = "center", emptyState("NO MATCHES", "Try another word, or clear the search.") }
  end
  local inner = { gap = 4 }
  local at = math.max(1, math.min(tonumber(S.hitIndex) or 1, #hits))
  for i, hit in ipairs(hits) do
    local idx = i
    local h = hit
    local on = idx == at
    local rkids = {
      key = "hit-" .. tostring(idx), h = 44, pad_x = 12, gap = 10, align = "center",
      radius = Theme.radius, bg = on and Theme.hot() or nil, hover_bg = Theme.hotSoft(),
      border = on and t.accent or nil, cursor = "pointer",
      on_click = function() takeHit(h) end,
      col {
        gap = 1, grow = 1, shrink = 1,
        text { tostring(h.title or ""), size = 12, weight = on and 600 or 500, color = t.fg },
        (h.hint and h.hint ~= "") and text { tostring(h.hint), size = 10, color = t.sub } or nil,
      },
      text { tostring(h.sub or ""), size = 9, weight = 700, tracking = 1, color = on and t.accent or t.sub, font = Theme.fontUi() },
    }
    inner[#inner + 1] = row(rkids)
  end
  return scroll { h = bodyH, col(inner) }
end

local function findPage(key)
  for _, p in ipairs(Ui.pages or {}) do
    if p.key == key then return p end
  end
  return nil
end

local function settingsView(monitor)
  local t = palette()
  local mw = tonumber(monitor and monitor.width) or 1920
  local mh = tonumber(monitor and monitor.height) or 1080
  local cardW = math.max(320, math.min(1040, mw - 80))
  local cardH = math.max(280, math.min(680, mh - 80))
  local railW = cardW >= 760 and 212 or 176
  local mainW = cardW - railW - 1
  local mainInnerW = mainW - 24 - 20
  local bodyH = math.max(80, cardH - 119)

  local currentPage = S.page or "system"
  local pageDef = findPage(currentPage)
  local queryText = S.query or ""
  local looking = trim(queryText) ~= ""
  local hits = looking and buildHits(queryText) or {}

  local railKids = { w = railW, pad_left = 20, pad_right = 14, pad_top = 20, pad_bottom = 16, gap = 12 }
  local brand = { h = 38, gap = 10, align = "center" }
  brand[#brand + 1] = text { Theme.tan or "単", font = Theme.fontSeal(), size = 22, weight = 400, color = t.accent, valign = "center" }
  brand[#brand + 1] = text { "TANJUN", size = 12, weight = 600, tracking = Theme.brandTracking and Theme.brandTracking() or 4, color = t.fg, font = Theme.fontUi(), valign = "center" }
  railKids[#railKids + 1] = row(brand)
  railKids[#railKids + 1] = row { h = 1, bg = Theme.hairline() }

  local railScrollH = math.max(80, cardH - 119)
  local pageList = { gap = 2 }
  for _, p in ipairs(Ui.pages or {}) do
    local key = p.key
    local label = tostring(p.label or key)
    local icon = tostring(p.icon or "•")
    local active = currentPage == key
    local rkids = {
      key = "settings-page-" .. tostring(key), h = 34, pad_x = 0, gap = 0, align = "center", justify = "start",
      radius = Theme.radius, cursor = "pointer",
      bg = active and Theme.hot() or nil, hover_bg = Theme.hotSoft(),
      on_click = function()
        S.query = ""
        S.hitIndex = 1
        Ui.openSettingsPage(key, monitor and monitor.name or Ui.settingsMonitor)
      end,
      col { w = 2, h = 26, bg = active and t.accent or "transparent", radius = 1 },
      row {
        pad_left = 12, gap = 10, align = "center",
        text { icon, font = Theme.fontIcons(), size = 14, color = active and t.accent or t.sub },
        text { label, size = 12, weight = active and 500 or 400, color = active and t.fg or t.sub, font = Theme.fontUi() },
      },
    }
    pageList[#pageList + 1] = row(rkids)
  end
  railKids[#railKids + 1] = scroll { h = railScrollH, col(pageList) }

  local titleText = looking and "RESULTS" or string.upper(tostring((pageDef and pageDef.label) or "SETTINGS"))
  local titleSize = math.min(30, math.max(16, math.floor(Theme.fontPx() * 1.85 + 0.5)))
  local subtitle
  if looking then
    if #hits > 0 then
      subtitle = string.format("%d MATCH%s  ·  \"%s\"", #hits, #hits == 1 and "" or "ES", string.upper(queryText))
    else
      subtitle = string.format("NO MATCHES  ·  \"%s\"", string.upper(queryText))
    end
  else
    subtitle = tostring((pageDef and pageDef.about) or "")
  end

  local searchW = math.min(260, math.max(160, math.floor(mainInnerW * 0.38)))
  local searchKids = {
    h = 34, w = searchW, pad_left = 10, pad_right = 10, gap = 8, align = "center",
    radius = Theme.radius, bg = t.surface,
    border = looking and t.accent or Theme.hairline(),
  }
  searchKids[#searchKids + 1] = text { "󰍉", font = Theme.fontIcons(), size = 13, color = looking and t.accent or t.sub }
  searchKids[#searchKids + 1] = input {
    key = "settings-search", grow = 1, h = 28, pad_x = 0, bg = "transparent",
    text = queryText, placeholder = "Search", placeholder_color = t.sub, focus = true,
    font = Theme.fontUi(), size = math.max(10, Theme.fontPx() - 1), color = t.fg,
    selection_color = fade(t.accent, 0.35),
    on_change = function(v) S.query = v; S.hitIndex = 1 end,
    on_submit = function(v)
      local hs = buildHits(v)
      if #hs == 0 then return end
      local at = math.max(1, math.min(tonumber(S.hitIndex) or 1, #hs))
      takeHit(hs[at])
    end,
  }
  if looking then
    searchKids[#searchKids + 1] = text {
      "✕", size = 11, color = t.sub, cursor = "pointer", hover_color = t.accent,
      hit_left = 5, hit_right = 5,
      on_click = function() S.query = ""; S.hitIndex = 1 end,
    }
  end

  local header = { h = 42, gap = 12, align = "center" }
  local titleCol = { gap = 0, grow = 1 }
  titleCol[#titleCol + 1] = text { titleText, size = titleSize, weight = 700, tracking = Theme.titleTracking and Theme.titleTracking() or 2, color = t.fg, font = Theme.fontUi() }
  header[#header + 1] = col(titleCol)
  header[#header + 1] = row(searchKids)

  local mainKids = { w = mainW, pad_left = 24, pad_right = 20, pad_top = 18, pad_bottom = 16, gap = 10 }
  mainKids[#mainKids + 1] = row(header)
  mainKids[#mainKids + 1] = text { subtitle, size = 10, weight = 600, tracking = 1, color = t.sub, h = 16, lines = 1 }
  mainKids[#mainKids + 1] = row { h = 1, bg = Theme.hairline() }
  mainKids[#mainKids + 1] = looking and searchBody(hits, bodyH) or pageBody(currentPage, bodyH, mainInnerW)

  local cardRadius = Theme.radius
  local card = {
    key = "settings-card", w = cardW, h = cardH, radius = cardRadius,
    bg = Theme.glass() and fade(t.bg, 0.94) or t.bg,
    border = Theme.chrome() and t.accent or Theme.hairline(), border_width = 1,
    blur = Theme.glass(), clip = true,
    shadow = { y = 12, blur = 28, color = "#00000080" },
    on_click = function() end,
    animate = Motion.panel, ease = Motion.enterEase,
    enter = { opacity = 0, y = Motion.panelY or 18 },
    exit = { opacity = 0, y = Motion.panelY or 18 },
  }
  card[#card + 1] = row {
    h = cardH, align = "stretch",
    col(railKids),
    col { w = 1, bg = Theme.hairline() },
    col(mainKids),
  }

  return col {
    w_frac = 1, h_frac = 1, align = "center", justify = "center",
    bg = "transparent",
    on_click = function() Ui.closeMenus() end,
    col(card),
  }
end

---------------------------------------------------------------- window

overlay {
  name = "settings", each = "monitor",
  visible = function(monitor) return Ui.settings and Ui.settingsMonitor == monitor.name end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-settings",
  on_key = function(key) handleKey(key) end,
  view = function(monitor) return settingsView(monitor) end,
}

return {
  applyFontDefaults = applyFontDefaults,
  state = S,
}
