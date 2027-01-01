-- The Quickshell IPC verbs, kept under the same `tanjun` group:
--   bloodshell ipc call tanjun toggleLauncher
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local function mod(name)
  local ok, m = pcall(require, name)
  if ok then return m end
  return nil
end

local function enc(v) return json.encode(v) end

local function slug(s, fallback)
  local t = tostring(s or ""):lower()
  if #t > 0 and #t <= 64 and t:match("^[a-z0-9_-]+$") then return t end
  return fallback or ""
end

local function cleanPath(raw)
  if type(raw) ~= "string" then return "" end
  local s = raw
  if #s == 0 or #s > 4096 or s:find("[%z\1-\31\127]") then return "" end
  if s == "~" then s = env.HOME or "" elseif s:sub(1, 2) == "~/" then s = (env.HOME or "") .. s:sub(2) end
  if s:sub(1, 7) == "file://" then
    s = s:sub(8)
    if s:sub(1, 10) == "localhost/" then s = s:sub(10) end
  end
  if s:sub(1, 1) ~= "/" then return "" end
  local parts = {}
  for seg in s:gmatch("[^/]+") do
    if seg == ".." then return "" end
    if seg ~= "." then parts[#parts + 1] = seg end
  end
  return "/" .. table.concat(parts, "/")
end

local function on(verb, f) ipc.on("tanjun", verb, f) end

on("ping", function() return "ok" end)

---------------------------------------------------------------- summon and close

on("toggleLauncher", function() Ui.toggleLauncher() end)
on("openStorage", function()
  local l = mod("launcher")
  if l and l.openStorage then l.openStorage() end
  return "ok"
end)
on("openClipboardView", function()
  local l = mod("launcher")
  if l and l.openClipboard then l.openClipboard() end
  return "ok"
end)
on("openTranslator", function()
  local l = mod("launcher")
  if l and l.openTranslator then l.openTranslator() end
  return "ok"
end)
on("openEmoji", function()
  local l = mod("launcher")
  if l and l.openEmoji then l.openEmoji() end
  return "ok"
end)
on("toggleSidebar", function() Ui.toggleSidebar() end)
on("toggleAudio", function() Ui.togglePopout("audio") end)
on("toggleNetwork", function() Ui.togglePopout("network") end)
on("toggleBluetooth", function() Ui.togglePopout("bluetooth") end)
on("toggleCalendar", function() Ui.togglePopout("clock") end)
on("toggleBattery", function() Ui.togglePopout("battery") end)
on("toggleStats", function() Ui.togglePopout("stats") end)
on("toggleNotify", function() Ui.togglePopout("notify") end)
on("toggleClipboard", function() Ui.toggleClipboard() end)
on("toggleSettings", function() Ui.toggleSettings() end)
on("toggleOverview", function() Ui.toggleOverview() end)
on("confirmOverview", function()
  local ov = mod("overview")
  if ov and ov.confirm then ov.confirm() return "ok" end
  Ui.confirmOverview()
  local comp = mod("compositor")
  if comp and comp.overviewWindows then
    for _, w in ipairs(comp.overviewWindows()) do
      if tostring(w.id) == tostring(Ui.overviewPick) then
        Ui.closeMenus()
        timer(40, function()
          if comp.activateWorkspace and w.workspace then comp.activateWorkspace(w.workspace) end
          if comp.focusWindow then comp.focusWindow(w.id) end
        end)
        return "ok"
      end
    end
  end
  if not ov then Ui.closeMenus() end
  return "ok"
end)
on("toggleDnd", function() return Ui.toggleDnd() and "on" or "off" end)
on("closeMenus", function() Ui.closeMenus() end)
on("reload", function() reload() return "ok" end)

---------------------------------------------------------------- settings

on("openSettingsPage", function(id)
  if id then
    local s = tostring(id)
    if #s > 0 and #s <= 64 then Ui.openSettingsPage(s) end
  end
end)
on("settingsPages", function() return enc(Ui.pageKeys) end)

---------------------------------------------------------------- appearance, motion, skins

on("styles", function() return enc(Theme.styleKeys) end)
on("styleJson", function()
  return enc { key = Theme.style(), pip = Theme.pip(), railMark = Theme.chrome(), sliderGlow = Theme.sliderGlow(),
    pillToggle = Theme.pillToggle(), chipBorder = Theme.chipBorder(), cardPad = Theme.cardPad(),
    captionTracking = Theme.captionTracking(), barRule = Theme.barRule() }
end)
on("setStyle", function(id)
  if id and #tostring(id) <= 64 then Theme.setStyle(tostring(id)) end
  return Theme.style()
end)
on("setBarEdge", function(edge)
  if edge and #tostring(edge) <= 32 then Theme.setBarEdge(tostring(edge)) end
  return Theme.barEdge()
end)
on("motionStyles", function() return enc(Motion.styleKeys()) end)
on("motionJson", function() return enc(Motion.snapshot()) end)
on("setMotion", function(id)
  if id and #tostring(id) <= 32 then Motion.setMotion(tostring(id)) end
  return enc(Motion.snapshot())
end)
on("setMotionSpeed", function(raw)
  Motion.setSpeed(tonumber(raw) or 100)
  return enc(Motion.snapshot())
end)

local function themeSnapshot()
  local snap = Theme.snapshot()
  snap.sampleWall = Config.C.theme.sampleWall ~= false
  return snap
end

on("themeJson", function() return enc(themeSnapshot()) end)
on("setTheme", function(kind, name)
  local k, n = slug(kind), slug(name)
  if n == "wall" then
    Theme.setTheme("wall", "wall")
  elseif (k == "dark" or k == "white") and n ~= "" then
    Theme.setTheme(k, n)
  end
  return enc(themeSnapshot())
end)
on("setSampleWall", function(v)
  local onv = v == "true" or v == "1"
  Config.update("theme", { sampleWall = onv })
  return enc(onv)
end)

---------------------------------------------------------------- wallpaper

on("setWallpaper", function(path)
  local p = cleanPath(path)
  if p == "" then return "" end
  local wall = mod("wall")
  if wall then wall.setWallpaper(p) end
  return p
end)
on("openWalls", function() Ui.openWalls() end)
on("setWallFolder", function(path)
  local p = cleanPath(path)
  if p ~= "" then Ui.setWallFolder(p) end
  return Ui.wallFolder
end)
on("pickWall", function(path)
  local p = cleanPath(path)
  if p == "" then return "" end
  local wall = mod("wall")
  if wall then wall.setWallpaper(p) end
  Ui.wallsOpen = false
  return p
end)

---------------------------------------------------------------- screens, night light, idle

on("snapScale", function(raw)
  local s = mod("screens")
  if s and s.snapScale then return enc(s.snapScale(tonumber(raw) or 1)) end
  return "1"
end)
on("sunsetJson", function()
  local s = mod("screens")
  return s and s.sunsetJson and s.sunsetJson() or "{}"
end)
on("setSunset", function(raw)
  local s = mod("screens")
  if s and s.applySunset and type(raw) == "string" and #raw <= 4096 then
    local ok = pcall(s.applySunset, raw)
    if not ok then end
  end
  return s and s.sunsetJson and s.sunsetJson() or "{}"
end)
on("deskJson", function()
  local s = mod("screens")
  return s and s.deskJson and s.deskJson() or "{}"
end)
on("setDesk", function(kind)
  local s = mod("screens")
  if s and s.setDesk and type(kind) == "string" then pcall(s.setDesk, kind) end
  return s and s.deskJson and s.deskJson() or "{}"
end)
on("idleJson", function()
  local i = mod("idle")
  return i and i.json and i.json() or "{}"
end)
on("setIdle", function(raw)
  local i = mod("idle")
  if i and i.apply and type(raw) == "string" and #raw <= 4096 then pcall(i.apply, raw) end
  return i and i.json and i.json() or "{}"
end)

---------------------------------------------------------------- session and lock

on("lock", function()
  local l = mod("lock")
  if l and l.request then l.request() end
  return "ok"
end)
on("unlock", function()
  -- bloodshell only unlocks through PAM; no back door for local IPC.
  return ""
end)
on("logout", function()
  local c = mod("compositor")
  if c and c.exitSession then c.exitSession() end
  return "ok"
end)
on("lockJson", function()
  local active, locked, checking, prompt, error, info = false, false, false, "", "", ""
  local ok, v = pcall(function() return { active = lock.active, locked = lock.locked, checking = lock.checking, prompt = lock.prompt, error = lock.error, info = lock.info } end)
  if ok and type(v) == "table" then
    active, locked, checking, prompt, error, info = v.active, v.locked, v.checking, v.prompt, v.error, v.info
  end
  return enc { active = active == true, locked = locked == true, checking = checking == true, prompt = prompt or "", error = error or "", info = info or "" }
end)

---------------------------------------------------------------- config and test hooks

-- Enough of `system` is kept for the hostJson hook without polling anything heavy.
pcall(function()
  system.keep("kernel")
  system.keep("uptime")
  system.keep("disk")
end)

on("configJson", function() return enc(Config.plain()) end)

on("hostJson", function()
  local memory, disk = {}, {}
  local kernel, uptime, cpu = "", 0, 0
  pcall(function() kernel, uptime, cpu = system.kernel, system.uptime, system.cpu end)
  pcall(function() memory = system.memory or {}; disk = system.disk or {} end)
  return enc { kernel = kernel or "", uptime = tonumber(uptime) or 0, cpu = tonumber(cpu) or 0, memory = memory, disk = disk,
    hostname = env.HOSTNAME or "", user = env.USER or env.LOGNAME or "" }
end)
on("hostCaps", function()
  local s = mod("screens")
  return enc { pamDir = Config.paths.pamDir, wallDir = Config.paths.wallsDir, screenNote = s and s.screenNote and s.screenNote() or "" }
end)
on("settingsCatalog", function()
  local out = {}
  for _, p in ipairs(Ui.pages) do out[#out + 1] = { title = p.label, page = p.key, sub = "PAGE" } end
  for _, p in ipairs(Theme.presets) do out[#out + 1] = { title = p.label, kind = p.kind, name = p.name, sub = p.kind } end
  return enc(out)
end)
on("uiMode", function()
  local kind = ""
  if Ui.settings then kind = "settings"
  elseif Ui.launcher then kind = "launcher"
  elseif Ui.clipboard then kind = "clipboard"
  elseif Ui.overview then kind = "overview"
  elseif Ui.sidebar then kind = "sidebar"
  elseif Ui.popout ~= "" then kind = Ui.popout end
  return enc {
    kind = kind,
    launcherOpen = Ui.launcher == true, settingsOpen = Ui.settings == true,
    clipboardOpen = Ui.clipboard == true, sidebarOpen = Ui.sidebar == true,
    overviewOpen = Ui.overview == true, dnd = Ui.dnd == true,
    wallsOpen = Ui.wallsOpen == true, wallFolder = Ui.wallFolder or "",
    popout = Ui.popout or "", popoutKeep = Ui.popoutKeep or "",
    screen = Ui.popoutMonitor or "",
    overviewPick = Ui.overviewPick or "", overviewCount = tonumber(Ui.overviewCount) or 0,
    launcherReady = Ui.launcherReady == true, clipboardReady = Ui.clipboardReady == true,
    overviewReady = Ui.overviewReady == true, settingsReady = Ui.settingsReady == true,
    sidebarReady = Ui.sidebarReady == true,
    launcherCatchAway = Ui.launcherCatchAway == true,
  }
end)
on("sidebarJson", function()
  local comp = mod("compositor")
  local barLeft = 0
  pcall(function()
    if Theme.barEdge() == "left" then barLeft = tonumber(Theme.barThickness()) or 0 end
  end)
  local w = 320
  return enc {
    open = Ui.sidebar == true, ready = Ui.sidebarReady == true,
    x = barLeft, w = w, fromX = barLeft - w, edge = "left",
    screen = Ui.sidebarMonitor, width = w,
    focusedOutput = comp and comp.focusedOutput and comp.focusedOutput() or "",
  }
end)
on("popJson", function()
  return enc {
    open = Ui.popout ~= "", name = Ui.popout or "",
    popout = Ui.popout or "", keep = (Ui.popoutKeep and Ui.popoutKeep ~= "" and Ui.popoutKeep) or Ui.popout or "",
    screen = Ui.popoutMonitor or "", anchor = Ui.popoutAnchor or "",
  }
end)
on("launcherJson", function()
  local out = { open = Ui.launcher == true, screen = Ui.launcherMonitor or "", n = 0, unique = 0, count = 0, apps = 0, sample = {} }
  local list = {}
  local ok = pcall(function() list = apps.list or {} end)
  if ok and type(list) == "table" then
    local keys = {}
    local sample = {}
    local n = 0
    for i, a in ipairs(list) do
      if a then
        local id = tostring(a.id or a.name or (i - 1))
        local key = "app:" .. tostring(i - 1) .. ":" .. id
        n = n + 1
        keys[key] = true
        if #sample < 12 then sample[#sample + 1] = tostring(a.name or id) end
      end
    end
    local unique = 0
    for _ in pairs(keys) do unique = unique + 1 end
    out.n, out.unique, out.count, out.apps = n, unique, n, n
    out.sample = sample
  end
  return enc(out)
end)
on("workspaceJson", function()
  local comp = mod("compositor")
  local list = {}
  if comp and comp.workspaces then
    for _, w in ipairs(comp.workspaces()) do
      list[#list + 1] = { id = w.id, index = w.index, name = w.name, monitor = w.monitor, focused = w.focused, visible = w.visible, urgent = w.urgent, windows = w.windows }
    end
  end
  local out = { kind = comp and comp.kind and comp.kind() or "", workspaces = list }
  pcall(function()
    local ids, occupied, active = {}, {}, {}
    local rows = comp and comp.deskList and comp.deskList() or {}
    for _, r in ipairs(rows) do
      local id = tonumber(r.index) or tonumber(r.id)
      if id then
        ids[#ids + 1] = id
        if r.occupied then occupied[#occupied + 1] = id end
        if r.active then active[#active + 1] = id end
      end
    end
    local focused = comp and comp.focusedWorkspaceId and comp.focusedWorkspaceId() or 0
    local onOutput = {}
    if comp and comp.activeWorkspaceOn then
      for _, m in ipairs(monitors.list or {}) do
        if m and m.name then onOutput[tostring(m.name)] = tonumber(comp.activeWorkspaceOn(m.name)) or 0 end
      end
    end
    out.focused, out.ids, out.occupied, out.active, out.onOutput = focused, ids, occupied, active, onOutput
  end)
  return enc(out)
end)
on("pollJson", function()
  return enc {
    host = true,
    vpn = Ui.sidebar == true or Ui.popout == "network" or (Ui.settings == true and Ui.settingsPage == "network"),
    weather = Ui.launcher == true,
    mixer = Ui.popout == "audio" or (Ui.settings == true and Ui.settingsPage == "sound"),
    backlightMs = 0, idleInhibited = false,
  }
end)
