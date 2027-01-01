-- Launcher: one field for programs, the calculator, clips, the web, actions and music.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")
local Clock = require("clock")
local Weather = require("weather")
local Clipboard = require("clipboard")
local Storage = require("storage")
local Translator = require("translator")
local Ports = require("port")
local Emoji = require("emoji")
local Layout = require("layout")

local BUILTINS = {
  {
    id = "storage", name = "Storage", generic = "Disk usage and Trash",
    keywords = { "disk", "space", "files", "folders", "trash", "home", "drive" },
    glyph = "󰋊", prefix = "%",
  },
  {
    id = "clipboard", name = "Clipboard", generic = "Clipboard history",
    keywords = { "clips", "history", "copy", "paste", "cliphist" },
    glyph = "󰅌", prefix = ";",
  },
  {
    id = "translator", name = "Translator", generic = "Translate text",
    keywords = { "translate", "translation", "language", "languages" },
    glyph = "󰗊", prefix = "!",
  },
  {
    id = "emoji", name = "Emoji", generic = "Search emoji by name or :shortcode:",
    keywords = { "emoji", "emojis", "smiley", "smileys", "smile", "reaction", "reactions", "icon", "icons" },
    glyph = "😀", prefix = "+",
  },
}

local function value(v, ...)
  if type(v) == "function" then return v(...) end
  return v
end

local function trim(s)
  s = tostring(s or "")
  return (s:match("^%s*(.-)%s*$"))
end

local function modeOf(raw)
  local ch = tostring(raw or ""):sub(1, 1)
  if ch == "=" then return "calc" end
  if ch == ";" then return "clip" end
  if ch == "%" then return "storage" end
  if ch == "!" then return "translator" end
  if ch == "+" then return "emoji" end
  if ch == ":" then return "port" end
  if ch == "?" then return "web" end
  if ch == "/" then return "act" end
  if ch == "@" then return "music" end
  return "apps"
end

local function scriptPath(name)
  local root = Config.paths.config or Config.paths.shellDir or ""
  return root .. "/scripts/" .. name
end

local function encode(s)
  return (tostring(s or ""):gsub("[^%w%-_%.~]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end))
end

-- Launch counts and recency, kept beside the rest of Tanjun's state.
local launchFile = (Config.paths.stateDir or "") .. "/launches.json"
local function normalizeTime(t)
  t = tonumber(t) or 0
  if t <= 0 then return 0 end
  -- Older files stored seconds; Tanjun's Launches service stores milliseconds.
  if t < 100000000000 then t = t * 1000 end
  return math.floor(t + 0.5)
end

local launches = {}
if type(__read) == "function" then
  local ok, raw = pcall(__read, launchFile)
  if ok and type(raw) == "string" and #raw > 0 then
    local good, data = pcall(json.decode, raw)
    if good and type(data) == "table" then launches = data end
  end
end
for _, h in pairs(launches) do
  if type(h) == "table" and h.t ~= nil then h.t = normalizeTime(h.t) end
end

local function launchInfo(id)
  local h = launches[id]
  if type(h) ~= "table" then return 0, 0 end
  return tonumber(h.n) or 0, normalizeTime(h.t)
end

local function bumpLaunch(id)
  if not id or id == "" then return end
  local h = launches[id]
  local n = type(h) == "table" and (tonumber(h.n) or 0) or 0
  launches[id] = { n = n + 1, t = math.floor(time.now() * 1000 + 0.5) }
  local keys = {}
  for k in pairs(launches) do keys[#keys + 1] = k end
  if #keys > 80 then
    table.sort(keys, function(a, b)
      local _, ta = launchInfo(a)
      local _, tb = launchInfo(b)
      return ta < tb
    end)
    for i = 1, #keys - 80 do launches[keys[i]] = nil end
  end
  file.write(launchFile, json.encode(launches))
end

local L = state {
  text = "",
  index = 1,
  browse = false,
  calcOut = "",
  calcBody = "",
  editing = false,
  draft = "",
}

local calcTimer = nil
local calcGen = 0
local activeView = "apps"
local setText
local latest = { rows = {}, idx = 1 }

local function resetOnOpen()
  if calcTimer then calcTimer:stop(); calcTimer = nil end
  calcGen = calcGen + 1
  activeView = "apps"
  Ports.clear()
  Translator.clear()
  Emoji.clear()
  L.text = ""
  L.index = 1
  L.browse = false
  L.editing = false
  L.draft = ""
  L.calcOut = ""
  L.calcBody = ""
end

local wasOpen, wasMonitor, skipResetOnce = false, "", false
watch(function()
  return { open = Ui.launcher == true, monitor = Ui.launcherMonitor or "" }
end, function(now)
  if now.open and (not wasOpen or now.monitor ~= wasMonitor) then
    if not wasOpen and skipResetOnce then
      skipResetOnce = false
    else
      resetOnOpen()
    end
  end
  wasOpen, wasMonitor = now.open, now.monitor
end)

local function appHay(a)
  local bits = {
    tostring(a.name or ""), tostring(a.generic or ""), tostring(a.comment or ""),
    tostring(a.id or ""), tostring(a.class or ""),
  }
  if type(a.keywords) == "table" then
    for _, k in ipairs(a.keywords) do bits[#bits + 1] = tostring(k) end
  elseif type(a.keywords) == "string" then
    bits[#bits + 1] = a.keywords
  end
  return table.concat(bits, " "):lower()
end

local iconCache = {}
local function iconFor(a)
  if not a then return nil end
  local name = a.icon or "application-x-executable"
  local hit = iconCache[name]
  if hit ~= nil then return hit or nil end
  local path
  local ok, p = pcall(apps.icon, name)
  if ok and type(p) == "string" and p ~= "" then path = p end
  if not path then
    local ok2, fb = pcall(apps.icon, "application-x-executable")
    if ok2 and type(fb) == "string" and fb ~= "" then path = fb end
  end
  iconCache[name] = path or false
  return path
end

local function currentPlayer()
  local list = media.players or {}
  for _, p in ipairs(list) do
    if p.status == "Playing" then return p end
  end
  for _, p in ipairs(list) do
    if p.status ~= "Stopped" then return p end
  end
  return list[1]
end

local function trackLine(p)
  if not p then return "" end
  local artist = tostring(p.artist or "")
  local title = tostring(p.title or "")
  if artist ~= "" and title ~= "" then return artist .. " — " .. title end
  if title ~= "" then return title end
  if artist ~= "" then return artist end
  return tostring(p.identity or p.name or "")
end

local function buildRows(raw)
  local mode = modeOf(raw)
  local q = mode == "apps" and raw or trim(raw:sub(2))
  local out = {}

  if mode == "calc" then
    if q == "" then
      out[1] = { kind = "hint", key = "hint:calc", name = "type an expression" }
    elseif L.calcBody == q then
      if L.calcOut ~= "" then
        out[1] = { kind = "calc", key = "calc", name = L.calcOut, value = L.calcOut }
      else
        out[1] = { kind = "hint", key = "hint:calc-none", name = "no result" }
      end
    else
      out[1] = { kind = "hint", key = "hint:calc-wait", name = "…" }
    end
    return out
  end

  if mode == "port" then
    local P = Ports.P
    if q == "" then
      out[1] = { kind = "hint", key = "hint:port", name = "type a port  ·  e.g. :3000" }
    elseif not q:match("^%d+$") then
      out[1] = { kind = "hint", key = "hint:port-bad", name = "type a port number" }
    elseif not tonumber(q) or tonumber(q) < 1 or tonumber(q) > 65535 then
      out[1] = { kind = "hint", key = "hint:port-bad", name = "port must be 1–65535" }
    elseif P.query ~= q then
      out[1] = { kind = "hint", key = "hint:port-wait", name = "looking up port " .. q .. "…" }
    elseif P.loading then
      out[1] = { kind = "hint", key = "hint:port-wait", name = "looking up port " .. q .. "…" }
    elseif P.error ~= "" then
      out[1] = { kind = "hint", key = "hint:port-error", name = P.error }
    elseif #(P.procs or {}) == 0 then
      out[1] = { kind = "hint", key = "hint:port-none", name = "no program listening on port " .. q }
    else
      for _, proc in ipairs(P.procs) do
        out[#out + 1] = {
          kind = "port", key = "port:" .. tostring(proc.pid) .. ":" .. q,
          pid = proc.pid, port = tonumber(q), name = tostring(proc.name or "process"),
          cmd = tostring(proc.cmdline or ""), proc = proc,
        }
      end
    end
    return out
  end

  if mode == "web" then
    if q == "" then
      out[1] = { kind = "hint", key = "hint:web", name = "type a search or url" }
      return out
    end
    local low = q:lower()
    local isUrl = low:match("^https?://") ~= nil
    if not isUrl and not q:find("%s") and q:match("^[%w%.%-]+%.[%a][%w%-]*") then isUrl = true end
    if isUrl then
      local url = low:match("^https?://") and q or ("https://" .. q)
      out[#out + 1] = { kind = "web", key = "web:open", name = "open  " .. q, url = url }
    end
    out[#out + 1] = {
      kind = "web", key = "web:search", name = "search  " .. q,
      url = "https://duckduckgo.com/?q=" .. encode(q),
    }
    return out
  end

  if mode == "act" then
    local acts = {
      { id = "lock", name = "lock" },
      { id = "logout", name = "logout" },
      { id = "reboot", name = "reboot" },
      { id = "shutdown", name = "shutdown" },
      { id = "dnd", name = Ui.dnd and "do not disturb · off" or "do not disturb · on" },
      { id = "clipboard", name = "clipboard" },
      { id = "storage", name = "storage" },
      { id = "translator", name = "translator" },
      { id = "emoji", name = "emoji" },
      { id = "sidebar", name = "system" },
      { id = "settings", name = "settings" },
    }
    local low = q:lower()
    for _, a in ipairs(acts) do
      if low == "" or a.name:lower():find(low, 1, true) or a.id:find(low, 1, true) then
        out[#out + 1] = { kind = "act", key = "act:" .. a.id, id = a.id, name = a.name }
      end
    end
    if #out == 0 then out[1] = { kind = "hint", key = "hint:act", name = "no actions" } end
    return out
  end

  if mode == "music" then
    local player = currentPlayer()
    if player then
      local line = trackLine(player)
      local playing = player.status == "Playing"
      out[#out + 1] = {
        kind = "music", key = "music:toggle", id = "toggle",
        name = (playing and "pause  " or "play  ") .. (line ~= "" and line or "now"),
      }
      out[#out + 1] = { kind = "music", key = "music:next", id = "next", name = "next" }
      out[#out + 1] = { kind = "music", key = "music:prev", id = "prev", name = "previous" }
    end
    if q ~= "" then
      out[#out + 1] = {
        kind = "music", key = "music:search", id = "search",
        name = "spotify  " .. q, query = q,
      }
    elseif not player then
      out[1] = { kind = "hint", key = "hint:music", name = "nothing playing · type to search spotify" }
    end
    return out
  end

  local low = raw:lower()
  local mapped = Layout.toLatin(raw)
  local hasLayoutAlt = mapped ~= low
  local function matchTier(hay)
    if low == "" or hay:find(low, 1, true) then return 0, low end
    if hasLayoutAlt and mapped ~= "" and hay:find(mapped, 1, true) then return 1, mapped end
    return nil, nil
  end
  for _, a in ipairs(apps.list or {}) do
    if a then
      local name = tostring(a.name or a.id or "")
      local id = tostring(a.id or name)
      local tier, qused = matchTier(appHay(a))
      if tier then
        local count, last = launchInfo(id)
        local prefix = (qused ~= "" and name:lower():sub(1, #qused) == qused) and 1 or 0
        out[#out + 1] = {
          kind = "app", key = "app:" .. id, id = id, name = name, app = a,
          count = count, last = last, prefix = prefix, tier = tier,
        }
      end
    end
  end
  for _, b in ipairs(BUILTINS) do
    local hay = (b.name .. " " .. b.generic .. " " .. table.concat(b.keywords, " ")):lower()
    local tier, qused = matchTier(hay)
    if tier then
      local prefix = (qused ~= "" and b.name:lower():sub(1, #qused) == qused) and 1 or 0
      out[#out + 1] = {
        kind = "builtin", key = "builtin:" .. b.id, id = b.id, name = b.name,
        generic = b.generic, glyph = b.glyph, builtin = b,
        count = 0, last = 0, prefix = prefix, tier = tier,
      }
    end
  end
  table.sort(out, function(x, y)
    local xb = x.kind == "builtin"
    local yb = y.kind == "builtin"
    if xb ~= yb then return yb end
    if (x.tier or 0) ~= (y.tier or 0) then return (x.tier or 0) < (y.tier or 0) end
    if x.count ~= y.count then return x.count > y.count end
    if x.last ~= y.last then return x.last > y.last end
    if x.prefix ~= y.prefix then return x.prefix > y.prefix end
    local xn, yn = x.name:lower(), y.name:lower()
    if xn ~= yn then return xn < yn end
    return x.id < y.id
  end)
  if #out == 0 then out[1] = { kind = "hint", key = "hint:apps", name = "no apps" } end
  return out
end

local function close()
  Ui.closeMenus()
end

local function runAction(id)
  if id == "lock" then
    require("lock").request()
    close()
  elseif id == "logout" then
    close()
    require("compositor").exitSession()
  elseif id == "reboot" then
    close()
    exec({ "systemctl", "reboot" })
  elseif id == "shutdown" then
    close()
    exec({ "systemctl", "poweroff" })
  elseif id == "dnd" then
    Ui.toggleDnd()
    close()
  elseif id == "clipboard" then
    if setText then setText(";") end
  elseif id == "storage" then
    if setText then setText("%") end
  elseif id == "translator" then
    if setText then setText("!") end
  elseif id == "emoji" then
    if setText then setText("+") end
  elseif id == "sidebar" then
    close()
    Ui.toggleSidebar()
  elseif id == "settings" then
    close()
    Ui.toggleSettings()
  end
end

local function runMusic(row)
  local p = currentPlayer()
  if row.id == "toggle" then
    if p then media.play_pause(p.id) end
  elseif row.id == "next" then
    if p and p.can_next ~= false then media.next(p.id) end
  elseif row.id == "prev" then
    if p and p.can_previous ~= false then media.previous(p.id) end
  elseif row.id == "search" then
    if row.query and row.query ~= "" then
      exec({ "xdg-open", "https://open.spotify.com/search/" .. encode(row.query) })
    end
    close()
  end
end

local function activateRow(row)
  if not row or row.kind == "hint" then return end
  if row.kind == "app" then
    bumpLaunch(row.id)
    apps.launch(row.id)
    close()
  elseif row.kind == "builtin" then
    if setText and row.builtin and row.builtin.prefix then setText(row.builtin.prefix) end
  elseif row.kind == "port" then
    if row.pid then exec({ "kill", "-TERM", tostring(row.pid) }) end
    close()
  elseif row.kind == "calc" then
    if row.value and row.value ~= "" then clipboard.copy(row.value) end
    close()
  elseif row.kind == "web" then
    if row.url and row.url ~= "" then exec({ "xdg-open", row.url }) end
    close()
  elseif row.kind == "act" then
    runAction(row.id)
  elseif row.kind == "music" then
    runMusic(row)
  end
end

setText = function(t)
  L.text = t
  L.index = 1
  if t ~= "" then L.browse = false end
  local mode = modeOf(t)
  if calcTimer then calcTimer:stop(); calcTimer = nil end
  calcGen = calcGen + 1
  local gen = calcGen
  if mode == "calc" then
    local body = trim(t:sub(2))
    if body == "" then
      L.calcOut = ""
      L.calcBody = ""
    else
      calcTimer = timer(140, function()
        calcTimer = nil
        if gen ~= calcGen or not Ui.launcher then return end
        if modeOf(L.text) ~= "calc" then return end
        exec({ "bash", scriptPath("tanjun-calc.sh"), body }, function(out, code)
          if gen ~= calcGen or not Ui.launcher then return end
          if modeOf(L.text) ~= "calc" then return end
          L.calcOut = (code == 0) and trim(out or "") or ""
          L.calcBody = body
        end)
      end)
    end
  else
    L.calcOut = ""
    L.calcBody = ""
  end

  local view = mode == "clip" and "clip"
    or (mode == "storage" and "storage"
    or (mode == "translator" and "translator"
    or (mode == "emoji" and "emoji" or "apps")))
  if view ~= activeView then
    if activeView == "translator" then Translator.clear()
    elseif activeView == "emoji" then Emoji.clear() end
    activeView = view
    if view == "clip" then
      Clipboard.open()
    elseif view == "storage" then
      Storage.open()
    elseif view == "translator" then
      Translator.open(tostring(t or ""):sub(2))
    elseif view == "emoji" then
      Emoji.open()
    end
  end
  if mode == "clip" then
    Clipboard.setQuery(tostring(t or ""):sub(2))
  elseif mode == "storage" then
    Storage.setQuery(tostring(t or ""):sub(2))
  elseif mode == "emoji" then
    Emoji.setQuery(tostring(t or ""):sub(2))
  elseif mode == "port" then
    Ports.lookup(tostring(t or ""):sub(2))
  else
    Ports.clear()
  end
end

local function commitCity()
  if not L.editing then return end
  local v = trim(L.draft or "")
  local cur = (Config.C.services and Config.C.services.weatherCity) or ""
  if v ~= cur then
    Config.set("services", "weatherCity", v)
    pcall(function()
      if type(Weather.refresh) == "function" then Weather.refresh() end
    end)
  end
  L.editing = false
  L.draft = ""
end

local function nudge(dir)
  if L.editing then return end
  local raw = L.text
  local mode = modeOf(raw)
  if mode == "clip" then
    Clipboard.move(dir)
    return
  elseif mode == "storage" then
    Storage.move(dir)
    return
  elseif mode == "translator" then
    return
  elseif mode == "emoji" then
    Emoji.moveVertical(dir)
    return
  end
  if raw == "" and not L.browse and mode == "apps" then
    if dir > 0 then
      L.browse = true
      L.index = 1
    end
    return
  end
  local rows = latest.rows or {}
  local n = #rows
  if n == 0 then return end
  local at = latest.idx or 1
  if dir > 0 then
    L.index = math.min(n, at + 1)
  elseif L.browse and raw == "" and at <= 1 then
    L.browse = false
    L.index = 1
  else
    L.index = math.max(1, at - 1)
  end
end

local function restCard(innerW, restH)
  local c = Theme.colors()
  local now = tostring(value(Clock.time) or "")
  local tz = tostring(value(Clock.tzLabel) or "")
  local date = tostring(value(Clock.date) or "")
  local wx = tostring(value(Weather.text) or "")
  if wx == "" then wx = "…" end

  local svc = Config.C.services or {}
  local city = tostring(svc.weatherCity or "")
  if L.editing then
    city = L.draft ~= "" and L.draft or (city ~= "" and city or "City")
  elseif city == "" then
    city = "Local"
  end

  local player = currentPlayer()
  local wxW = math.min(220, math.max(80, math.floor(innerW * 0.42)))
  local clockW = math.max(80, innerW - wxW - 16)

  local top = row {
    h = 104,
    align = "center",
    col {
      gap = 2,
      text {
        now ~= "" and now or "--:--",
        size = Theme.typeDisplay(), weight = 500, font = Theme.fontUi(), color = c.fg,
        lines = 1, elide = true, max_w = clockW,
      },
      text {
        (tz ~= "" and (tz .. "  ·  ") or "") .. date,
        size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub,
        lines = 1, elide = true, max_w = clockW,
      },
    },
    spacer(),
    col {
      w = wxW,
      gap = 2,
      align = "end",
      row {
        gap = 4,
        align = "center",
        text {
          city,
          size = Theme.typeCaption(), font = Theme.fontFor(city),
          color = L.editing and c.accent or c.fgSub, lines = 1, max_w = math.max(40, wxW - 26),
        },
        button {
          key = "launcher-weather-edit",
          w = 20, h = 20,
          bg = "transparent",
          hover_bg = Theme.hot(),
          radius = Theme.radius,
          on_click = function()
            if not L.editing then
              L.draft = tostring((Config.C.services and Config.C.services.weatherCity) or "")
              L.editing = true
            end
          end,
          text { "󰏫", font = Theme.fontIcons(), size = 10, color = c.fgSub },
        },
      },
      text {
        wx,
        size = Theme.typeTitle(), font = Theme.fontFor(wx), color = c.fg,
        lines = 2, text_align = "end", w = wxW,
      },
      L.editing and text {
        "enter to save · esc to cancel",
        size = Theme.typeCaption(), font = Theme.fontUi(), color = c.accent, lines = 1, elide = true, max_w = wxW,
      } or nil,
    },
  }

  local art = player and player.art or ""
  if type(art) ~= "string" then art = "" end
  local title = "nothing playing"
  if player then
    local t = tostring(player.title or "")
    if t ~= "" then title = t end
  end
  local artist = player and tostring(player.artist or "") or ""
  local playing = player and player.status == "Playing"

  local transport = nil
  if player then
    local function control(icon, color, check, fn)
      local available = check == nil or check ~= false
      return button {
        w = 32, h = 32,
        bg = "transparent",
        hover_bg = available and Theme.hot() or nil,
        radius = Theme.radius,
        opacity = available and 1 or 0.35,
        cursor = available and "pointer" or "default",
        on_click = function()
          if available then fn() end
        end,
        text {
          icon, font = Theme.fontIcons(), size = 12,
          color = available and color or c.fgSub,
        },
      }
    end
    transport = row {
      gap = 2,
      align = "center",
      control("", c.fg, player.can_previous, function() media.previous(player.id) end),
      control(playing and "" or "", c.accent, player.can_play, function() media.play_pause(player.id) end),
      control("", c.fg, player.can_next, function() media.next(player.id) end),
    }
  end

  local playerCard = row {
    h = 72,
    gap = 12,
    align = "center",
    stack {
      w = 72, h = 72,
      bg = c.surface,
      radius = Theme.radius,
      clip = true,
      align = "center",
      text { player and "" or "", font = Theme.fontIcons(), size = 23, color = c.fgSub },
      art ~= "" and image { src = art, w = 72, h = 72, fit = "cover" } or nil,
    },
    col {
      grow = 1, shrink = 1, gap = 2,
      text { title, size = Theme.typeBody(), font = Theme.fontFor(title), color = c.fg, lines = 1, elide = true },
      artist ~= "" and text {
        artist, size = Theme.typeCaption(), font = Theme.fontFor(artist), color = c.fgSub, lines = 1, elide = true,
      } or nil,
    },
    transport,
  }

  local hints = row { gap = 16, align = "center", wrap = true }
  for _, h in ipairs {
    { "↓", "apps" }, { "=", "calc" }, { ";", "clips" }, { "%", "storage" },
    { "!", "translate" }, { "+", "emoji" }, { ":", "port" }, { "?", "web" }, { "/", "act" }, { "@", "music" },
  } do
    hints[#hints + 1] = row {
      gap = 6,
      align = "center",
      text { h[1], size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub },
      text { h[2], size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub },
    }
  end

  return col { h = restH, gap = Theme.pad, top, playerCard, hints }
end

overlay {
  name = "launcher",
  each = "monitor",
  visible = function(monitor)
    return Ui.launcher and Ui.launcherMonitor == monitor.name
  end,
  anchor = { "top", "left", "right", "bottom" },
  layer = "overlay",
  keyboard = "exclusive",
  namespace = "tanjun-launcher",
  on_key = function(key, typed)
    local mode = modeOf(L.text)
    if key == "Escape" then
      if L.editing then
        L.editing = false
        L.draft = ""
      elseif mode == "storage" and Storage.back() then
        -- consumed: cancelled a confirmation or climbed one folder
      else
        Ui.closeMenus()
      end
    elseif mode == "emoji" then
      if key == "Down" then
        Emoji.moveVertical(1)
      elseif key == "Up" then
        Emoji.moveVertical(-1)
      elseif key == "Left" or key == "shift+Tab" or key == "ctrl+b" then
        Emoji.moveHorizontal(-1)
      elseif key == "Right" or key == "Tab" or key == "ctrl+f" then
        Emoji.moveHorizontal(1)
      elseif key == "PageDown" then
        Emoji.movePage(1)
      elseif key == "PageUp" then
        Emoji.movePage(-1)
      elseif key == "Home" then
        Emoji.moveToEdge(-1)
      elseif key == "End" then
        Emoji.moveToEdge(1)
      elseif key == "BackSpace" or key == "shift+BackSpace" then
        Emoji.backspace(false)
      elseif key == "ctrl+BackSpace" or key == "ctrl+w" then
        Emoji.backspaceWord()
      elseif key == "ctrl+u" then
        Emoji.clearQuery()
      elseif key == "ctrl+p" then
        Emoji.toggleFavorite()
      elseif key == "ctrl+t" then
        Emoji.cycleTone(1)
      elseif key == "Return" or key == "KP_Enter" or key == "ctrl+Return" or key == "ctrl+KP_Enter" then
        Emoji.activate()
      elseif key == "ctrl+v" or key == "shift+Insert" then
        pcall(function()
          clipboard.read(function(t)
            if Ui.launcher and modeOf(L.text) == "emoji" then Emoji.appendText(t) end
          end)
        end)
      else
        local chars = tostring(typed or ""):gsub("[%z\1-\31\127]", "")
        if chars ~= "" then Emoji.appendText(chars) end
      end
    elseif key == "Down" or key == "Tab" then
      nudge(1)
    elseif key == "Up" or key == "shift+Tab" then
      nudge(-1)
    elseif mode == "clip" then
      if key == "ctrl+p" then
        Clipboard.togglePin()
      elseif key == "ctrl+Delete" or key == "Delete" then
        Clipboard.deleteSelected()
      elseif key == "ctrl+Tab" then
        Clipboard.cycleFilter(1)
      elseif key == "ctrl+shift+Tab" then
        Clipboard.cycleFilter(-1)
      end
    elseif mode == "storage" then
      if key == "Delete" or key == "ctrl+Delete" then
        Storage.trashSelected()
      elseif key == "alt+Left" or key == "ctrl+Left" then
        Storage.goUp()
      elseif key == "ctrl+r" then
        Storage.rescan()
      elseif key == "shift+Return" or key == "shift+KP_Enter" then
        Storage.revealSelected()
      end
    elseif mode == "translator" then
      if key == "ctrl+l" then
        Translator.cycleTarget()
      end
    end
  end,
  view = function(monitor)
    local c = Theme.colors()
    local raw = L.text or ""
    local mode = modeOf(raw)
    local richClip = mode == "clip"
    local richStorage = mode == "storage"
    local richTranslator = mode == "translator"
    local richEmoji = mode == "emoji"
    local richTop = richClip or richStorage
    local rich = richClip or richStorage or richTranslator or richEmoji
    local showRest = raw == "" and not L.browse
    local rows = {}
    if not showRest and not rich then rows = buildRows(raw) end
    local n = #rows
    local idx = n > 0 and math.max(1, math.min(n, L.index or 1)) or 1
    latest.rows, latest.idx = rows, idx

    local function backView()
      if modeOf(L.text) == "storage" and Storage.back() then return end
      setText("")
    end

    local pad = Theme.pad
    local inputH = richTop and 34 or 32
    local maxCardH = math.max(220, monitor.height - 32)
    local cardW = richEmoji and math.min(780, math.max(300, monitor.width - 32))
      or (rich and math.min(920, math.max(300, monitor.width - 32))
      or math.min(560, math.max(260, monitor.width - 32)))
    local cardH
    if rich then
      cardH = math.min(640, maxCardH)
    else
      cardH = math.floor(math.min(monitor.height * 0.72, (raw ~= "" or L.browse) and 520 or 460))
    end
    if cardH < 1 then cardH = 1 end
    local innerW = cardW - pad * 2
    local listH = math.max(40, cardH - pad * 2 - ((richTranslator or richEmoji) and 0 or (inputH + Theme.gap)))

    local query
    if not richTranslator and not richEmoji then
      if L.editing then
        query = input {
          key = "launcher-input",
          text = L.draft,
          placeholder = "Weather city  ·  Enter to save, Esc to cancel",
          placeholder_color = c.fgSub,
          focus = true,
          h = inputH,
          grow = 0,
          pad_x = 10,
          bg = c.surface,
          border = c.accent,
          border_width = 1,
          radius = Theme.radius,
          color = c.fg,
          font = Theme.fontUi(),
          size = Theme.typeBody(),
          selection_color = Theme.alpha(c.accent, 0.35),
          on_change = function(t) L.draft = t end,
          on_submit = function() commitCity() end,
        }
      else
        local placeholder = richClip and "Search clipboard…  ·  Ctrl+Tab filters  ·  Ctrl+P pin"
          or richStorage and "Filter files and folders…"
          or "Search apps  ·  ; clips  % storage  ! translate  + emoji  : port  / act"
        local inputNode = input {
          key = "launcher-input",
          text = raw,
          placeholder = placeholder,
          placeholder_color = c.fgSub,
          focus = true,
          h = inputH,
          grow = rich and 1 or 0,
          shrink = rich and 1 or nil,
          pad_x = 10,
          bg = c.surface,
          border = c.accent,
          border_width = 1,
          radius = Theme.radius,
          color = c.fg,
          font = Theme.fontUi(),
          size = Theme.typeBody(),
          selection_color = Theme.alpha(c.accent, 0.35),
          on_change = function(t) setText(t) end,
          on_submit = function()
            if richClip then
              Clipboard.activateSelected()
            elseif richStorage then
              Storage.submit()
            elseif #rows > 0 then
              activateRow(rows[idx])
            end
          end,
        }
        if rich then
          query = row {
            h = inputH, gap = 8, align = "center", w_frac = 1,
            button {
              key = "launcher-back",
              w = inputH, h = inputH, pad_x = 0, align = "center", justify = "center",
              bg = c.surface, hover_bg = Theme.hot(),
              border = Theme.hairline(), border_width = 1,
              radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
              on_click = function() backView() end,
              text { "‹", size = 22, font = Theme.fontUi(), color = c.fg, lines = 1 },
            },
            inputNode,
          }
        else
          query = inputNode
        end
      end
    end

    local listNode = nil
    if not showRest and not rich then
      listNode = list {
        items = rows,
        row = 40,
        h = listH,
        w = innerW,
        gap = 0,
        selected = idx,
        render = function(item, i)
          local selected = i == idx
          local isApp = item.kind == "app"
          local isBuiltin = item.kind == "builtin"
          local isPort = item.kind == "port"
          local iconPath = isApp and iconFor(item.app) or nil
          local color = item.kind == "hint" and c.fgSub or c.fg
          local maxw = innerW - 16 - ((isApp or isBuiltin or isPort) and 30 or 0)
          if maxw < 40 then maxw = 40 end
          local content = row {
            h = 40,
            pad_x = 8,
            gap = 8,
            align = "center",
          }
          if isApp then
            if iconPath then
              content[#content + 1] = image {
                key = "icon:" .. tostring(item.key), src = iconPath, w = 22, h = 22, fit = "contain",
              }
            else
              content[#content + 1] = row { w = 22, h = 22, radius = Theme.radius, bg = c.surface }
            end
          elseif isBuiltin then
            content[#content + 1] = row {
              w = 22, h = 22, radius = Theme.radius, bg = c.surface,
              align = "center", justify = "center",
              text {
                item.glyph or "",
                font = item.id == "emoji" and Theme.fontUi() or Theme.fontIcons(),
                size = item.id == "emoji" and 15 or 14,
                color = c.accent, lines = 1,
              },
            }
          elseif isPort then
            content[#content + 1] = row {
              w = 22, h = 22, radius = Theme.radius, bg = c.surface,
              align = "center", justify = "center",
              text { "󰖟", font = Theme.fontIcons(), size = 13, color = c.accent, lines = 1 },
            }
          end
          if isPort then
            content[#content + 1] = col {
              gap = 0, grow = 1, shrink = 1,
              text {
                (item.name or "?") .. "  ·  pid " .. tostring(item.pid or "?"),
                size = Theme.typeBody(), font = Theme.fontFor(item.name or ""),
                color = color, lines = 1, elide = true,
              },
              text {
                item.cmd ~= "" and item.cmd or ("listening on port " .. tostring(item.port or "")),
                size = math.max(9, Theme.typeCaption() - 1),
                font = Theme.fontUi(), color = c.fgSub, lines = 1, elide = true,
              },
            }
            content[#content + 1] = text {
              "quit", size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1,
            }
          elseif isBuiltin then
            content[#content + 1] = col {
              gap = 0, grow = 1, shrink = 1,
              text {
                item.name or "", size = Theme.typeBody(), font = Theme.fontFor(item.name or ""),
                color = color, lines = 1, elide = true,
              },
              text {
                item.generic or "Tanjun view", size = Theme.typeCaption(), font = Theme.fontUi(),
                color = c.fgSub, lines = 1, elide = true,
              },
            }
          else
            content[#content + 1] = text {
              item.name or "",
              size = Theme.typeBody(), font = Theme.fontFor(item.name or ""),
              color = color, lines = 1, elide = true, max_w = maxw,
            }
          end
          return stack {
            key = item.key,
            h = 40,
            bg = selected and c.surfaceHover or nil,
            hover_bg = c.surfaceHover,
            radius = Theme.radius,
            cursor = "pointer",
            animate = Motion.fast,
            on_click = function()
              L.index = i
              if item.kind ~= "hint" then activateRow(item) end
            end,
            selected and row { w = 1, h = 30, bg = c.accent } or nil,
            content,
          }
        end,
      }
    end

    local cardBg = Theme.glass() and Theme.glassSurface() or c.bg
    local body
    if richClip then
      body = Clipboard.renderBody { width = innerW, height = listH }
    elseif richStorage then
      body = Storage.renderBody { width = innerW, height = listH }
    elseif richTranslator then
      body = Translator.renderBody { width = innerW, height = listH, onBack = function() setText("") end }
    elseif richEmoji then
      body = Emoji.renderBody { width = innerW, height = listH, onBack = function() setText("") end }
    elseif showRest then
      body = restCard(innerW, math.max(80, listH))
    else
      body = listNode
    end
    local card = col {
      key = "launcher-card",
      w = cardW,
      h = cardH,
      pad = pad,
      gap = Theme.gap,
      bg = cardBg,
      blur = Theme.glass(),
      border = Theme.planeBorder(),
      border_width = 1,
      radius = Theme.radius,
      shadow = { y = 8, blur = 24, color = "#00000080" },
      animate = Motion.panel,
      ease = Motion.enterEase,
      enter = { opacity = 0, y = Motion.panelY },
      exit = { opacity = 0, y = Motion.panelY },
      on_click = function() end,
      query,
      body,
    }
    return stack {
      w_frac = 1,
      h_frac = 1,
      align = "center",
      bg = "transparent",
      on_click = function() Ui.closeMenus() end,
      card,
    }
  end,
}

local function openView(prefix)
  if not Ui.launcher then
    skipResetOnce = true
    Ui.toggleLauncher()
  end
  activeView = "apps"
  setText(prefix or "")
end

return {
  toggle = function() Ui.toggleLauncher() end,
  close = function() Ui.closeMenus() end,
  openView = openView,
  openStorage = function() openView("%") end,
  openClipboard = function() openView(";") end,
  openTranslator = function() openView("!") end,
  openEmoji = function() openView("+") end,
}
