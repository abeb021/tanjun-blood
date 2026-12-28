-- Workspaces, windows and session actions over the compositors bloodshell knows.
local C = state {
  niriWindows = {},
  niriWorkspaces = {},
  niriOutputs = {},
}

local hasNiri = env.NIRI_SOCKET ~= nil and env.NIRI_SOCKET ~= ""
local started = false
local hyprStarted = false
local niriDebounce = nil

local Compositor = { C = C }

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function envKind()
  local d = tostring(env.XDG_CURRENT_DESKTOP or ""):lower()
  if d:find("niri", 1, true) then return "niri" end
  if d:find("hyprland", 1, true) then return "hyprland" end
  if d:find("sway", 1, true) then return "sway" end
  if hasNiri then return "niri" end
  if env.HYPRLAND_INSTANCE_SIGNATURE and env.HYPRLAND_INSTANCE_SIGNATURE ~= "" then return "hyprland" end
  if env.SWAYSOCK and env.SWAYSOCK ~= "" then return "sway" end
  return ""
end

local function activeKind()
  local k = wm.kind
  if k and k ~= "" then return k end
  return envKind()
end

local function hyprUsesLua()
  local ok, v = pcall(function() return hypr.lua == true end)
  return ok and v == true
end

function Compositor.hyprLua()
  return hyprUsesLua()
end

function Compositor.kind()
  return wm.kind or ""
end

function Compositor.focusedOutput()
  local mons = wm.monitors or {}
  for _, m in ipairs(mons) do
    if m.focused == true then return tostring(m.name or "") end
  end
  local list = monitors.list or {}
  if list[1] and list[1].name then return tostring(list[1].name) end
  return ""
end

function Compositor.workspaces()
  return wm.workspaces or {}
end

local function deskIndexOf(w)
  local n = tonumber(w.index)
  if n and n > 0 then return math.floor(n) end
  n = tonumber(w.name)
  if n and n > 0 then return math.floor(n) end
  n = tonumber(w.id)
  if n and n > 0 then return math.floor(n) end
  return 0
end

local function focusedMonitorWorkspace()
  local mons = wm.monitors or {}
  for _, m in ipairs(mons) do
    if m.focused == true then return m.workspace end
  end
  return nil
end

function Compositor.deskList()
  local spaces = wm.workspaces or {}
  local focusWs = focusedMonitorWorkspace()
  local byIndex = {}
  for _, w in ipairs(spaces) do
    local idx = deskIndexOf(w)
    if idx >= 1 and idx <= 10 then
      local row = byIndex[idx]
      if not row then
        row = { index = idx, occupied = false, active = false, focused = false, onOutput = false, ws = nil, rank = -1 }
        byIndex[idx] = row
      end
      if (tonumber(w.windows) or 0) > 0 or w.occupied == true then row.occupied = true end
      local visible = w.visible == true or w.focused == true
      local focused = w.focused == true
      if visible then row.active = true end
      if focused then row.focused = true end
      local onOutput = focusWs ~= nil and w.id == focusWs
      if onOutput then row.onOutput = true end
      local rank = onOutput and 4 or focused and 3 or visible and 2 or 1
      if rank > row.rank then row.rank, row.ws = rank, w end
    end
  end
  local out = {}
  for i = 1, 10 do
    local row = byIndex[i]
    if i <= 3 or (row and (row.occupied or row.active)) then
      out[#out + 1] = {
        index = i,
        wsId = row and row.ws and row.ws.id or nil,
        occupied = row ~= nil and row.occupied,
        active = row ~= nil and row.active,
        focused = row ~= nil and row.focused,
        onOutput = row ~= nil and row.onOutput,
      }
    end
  end
  return out
end

function Compositor.focusedWorkspaceId()
  local spaces = wm.workspaces or {}
  for _, w in ipairs(spaces) do
    if w.focused == true then return deskIndexOf(w) end
  end
  local id = focusedMonitorWorkspace()
  if id ~= nil then
    for _, w in ipairs(spaces) do
      if w.id == id then return deskIndexOf(w) end
    end
  end
  return 0
end

function Compositor.activeWorkspaceOn(screenName)
  local name = tostring(screenName or "")
  if name == "" then return 0 end
  local spaces = wm.workspaces or {}
  for _, m in ipairs(wm.monitors or {}) do
    if m.name == name then
      for _, w in ipairs(spaces) do
        if w.id == m.workspace then return deskIndexOf(w) end
      end
    end
  end
  return 0
end

function Compositor.activateWorkspace(index)
  local n = math.floor(tonumber(index) or 0)
  if n <= 0 then return end
  local k = activeKind()
  if k == "niri" then
    niri.action("FocusWorkspace", { reference = { Index = n } })
  elseif k == "hyprland" then
    if hyprUsesLua() then
      hypr.dispatch("hl.dsp.focus({ workspace = " .. tostring(n) .. " })")
    else
      hypr.dispatch("workspace " .. tostring(n))
    end
  elseif k == "sway" then
    sway.command("workspace " .. tostring(n))
  elseif k == "wayland" then
    pcall(wm.focus_workspace, n)
  end
end

function Compositor.moveToWorkspace(index)
  local n = math.floor(tonumber(index) or 0)
  if n <= 0 then return end
  local k = activeKind()
  if k == "niri" then
    niri.action("MoveWindowToWorkspace", { reference = { Index = n } })
  elseif k == "hyprland" then
    if hyprUsesLua() then
      hypr.dispatch("hl.dsp.window.move({ workspace = " .. tostring(n) .. " })")
    else
      hypr.dispatch("movetoworkspace " .. tostring(n))
    end
  elseif k == "sway" then
    sway.command("move container to workspace " .. tostring(n))
  end
end

Compositor.moveWindowToWorkspace = Compositor.moveToWorkspace

function Compositor.cycleWorkspace(delta)
  local d = tonumber(delta) or 0
  local dir = d > 0 and 1 or (d < 0 and -1 or 1)
  local k = activeKind()
  if k == "niri" then
    niri.action(dir > 0 and "FocusWorkspaceUp" or "FocusWorkspaceDown")
  elseif k == "hyprland" then
    local sel = d > 0 and "e-1" or "e+1"
    if hyprUsesLua() then
      hypr.dispatch('hl.dsp.focus({ workspace = "' .. sel .. '" })')
    else
      hypr.dispatch("workspace " .. sel)
    end
  elseif k == "sway" then
    sway.command(dir > 0 and "workspace next" or "workspace prev")
  end
end

function Compositor.focusWindow(id)
  if id == nil or id == "" then return end
  windows.focus(id)
end

function Compositor.closeWindow(id)
  if id == nil or id == "" then return end
  windows.close(id)
end

local function usesUwsm()
  local desktop = tostring(env.DESKTOP_SESSION or ""):lower()
  if desktop:find("uwsm", 1, true) then return true end
  for _, name in ipairs { "UWSM_WAIT_VARNAMES", "UWSM_FINALIZE_VARNAMES", "UWSM_ID", "UWSM_UNIT", "UWSM_SESSION_ID" } do
    local v = env[name]
    if v and v ~= "" then return true end
  end
  return false
end

function Compositor.exitSession()
  if usesUwsm() then
    exec({ "uwsm", "stop" })
    return
  end
  local sid = env.XDG_SESSION_ID
  if sid and sid ~= "" then
    exec({ "loginctl", "terminate-session", tostring(sid) })
    return
  end
  local k = activeKind()
  if k == "niri" then
    niri.action("Quit", { skip_confirmation = true })
  elseif k == "hyprland" then
    if hyprUsesLua() then
      hypr.dispatch("hl.dsp.exit()")
    else
      hypr.dispatch("exit")
    end
  elseif k == "sway" then
    sway.command("exit")
  end
end

function Compositor.setDpms(on)
  local want = on == true
  local k = activeKind()
  if k == "niri" then
    niri.action(want and "PowerOnMonitors" or "PowerOffMonitors")
  elseif k == "hyprland" then
    hypr.dispatch("dpms " .. (want and "on" or "off"))
  end
end

function Compositor.keymap()
  if not keyboard.available then return "" end
  local code = tostring(keyboard.code or "")
  if code == "" then return "" end
  return code:upper()
end

function Compositor.cycleLayout()
  keyboard.next()
end

Compositor.switchLayout = Compositor.cycleLayout

---------------------------------------------------------------- overview windows

local function matchForeign(list, used, title, app)
  title = tostring(title or "")
  app = tostring(app or "")
  local titleLow, appLow = title:lower(), app:lower()
  local function find(pred)
    for _, f in ipairs(list or {}) do
      if f.id ~= nil and not used[f.id] and pred(f) then
        used[f.id] = true
        return f
      end
    end
  end
  return find(function(f)
      return tostring(f.title or "") == title and tostring(f.app or "") == app
    end)
    or find(function(f)
      return tostring(f.title or ""):lower() == titleLow and tostring(f.app or ""):lower() == appLow
    end)
    or find(function(f)
      return title ~= "" and tostring(f.title or "") == title
    end)
    or find(function(f)
      return app ~= "" and tostring(f.app or "") == app
    end)
    or find(function(f)
      return app ~= "" and tostring(f.app or ""):lower() == appLow
    end)
end

local function fallbackWindows(fromWm)
  local list = windows.list or {}
  local desk = 1
  if fromWm then
    local spaces = wm.workspaces or {}
    for _, w in ipairs(spaces) do
      if w.focused == true then
        local idx = deskIndexOf(w)
        if idx > 0 then desk = idx end
        break
      end
    end
  end
  local fallbackOut = ""
  local mons = monitors.list or {}
  if mons[1] and mons[1].name then fallbackOut = tostring(mons[1].name) end
  local out = {}
  for _, w in ipairs(list) do
    local output = ""
    if type(w.monitors) == "table" and w.monitors[1] then output = tostring(w.monitors[1]) end
    if output == "" then output = fallbackOut end
    out[#out + 1] = {
      id = w.id,
      niriId = nil,
      title = tostring(w.title or ""),
      app = tostring(w.app or ""),
      workspace = desk,
      output = output,
      focused = w.active == true,
    }
  end
  return out
end

local function niriOverview()
  local raw = C.niriWindows
  local wsList = C.niriWorkspaces
  local _outputs = C.niriOutputs
  local foreign = windows.list or {}
  if type(raw) ~= "table" or #raw == 0 then return fallbackWindows(false) end
  local map = {}
  for _, ws in ipairs(wsList or {}) do
    if ws.id ~= nil then
      local idx = tonumber(ws.idx) or tonumber(ws.name) or 0
      map[ws.id] = {
        idx = math.floor(idx),
        output = tostring(ws.output or ""),
      }
    end
  end
  local used = {}
  local out = {}
  for _, w in ipairs(raw) do
    local app = tostring(w.app_id or "")
    local title = tostring(w.title or "")
    local ws = map[w.workspace_id]
    local idx = ws and ws.idx or 0
    if idx < 0 then idx = 0 end
    local output = ws and ws.output or ""
    if output == "" and w.output ~= nil then output = tostring(w.output) end
    local f = matchForeign(foreign, used, title, app)
    out[#out + 1] = {
      id = f and f.id or w.id,
      niriId = w.id,
      title = title,
      app = app,
      workspace = idx,
      output = output,
      focused = w.is_focused == true,
    }
  end
  return out
end

local function hyprOverview()
  local wins = hypr.windows
  if type(wins) ~= "table" or #wins == 0 then return fallbackWindows(true) end
  local foreign = windows.list or {}
  local used = {}
  local out = {}
  for _, w in ipairs(wins) do
    local title = tostring(w.title or "")
    local app = tostring(w.class or "")
    local f = matchForeign(foreign, used, title, app)
    local ws = tonumber(w.workspace) or 0
    out[#out + 1] = {
      id = f and f.id or w.address,
      niriId = nil,
      title = title,
      app = app,
      workspace = math.floor(ws),
      output = tostring(w.monitor or ""),
      focused = w.focused == true,
    }
  end
  return out
end

function Compositor.overviewWindows()
  local k = Compositor.kind()
  if k == "niri" or (k == "" and hasNiri) then
    return niriOverview()
  elseif k == "hyprland" then
    return hyprOverview()
  end
  return fallbackWindows(true)
end

---------------------------------------------------------------- niri cache

local function queryNiri()
  if not hasNiri then return end
  pcall(function()
    niri.query("Windows", function(v)
      if type(v) == "table" then C.niriWindows = v end
    end)
    niri.query("Workspaces", function(v)
      if type(v) == "table" then C.niriWorkspaces = v end
    end)
    niri.query("Outputs", function(v)
      if type(v) == "table" then C.niriOutputs = v end
    end)
  end)
end

local function refreshNiriSoon()
  if not hasNiri then return end
  if niriDebounce then niriDebounce:stop(); niriDebounce = nil end
  niriDebounce = timer(50, function()
    niriDebounce = nil
    queryNiri()
  end)
end

function Compositor.start()
  if not hyprStarted and activeKind() == "hyprland" then
    hyprStarted = true
    -- Reading hypr.lua only works once the service has answered j/status.
    pcall(function() hypr.keep() end)
  end
  if started or not hasNiri then return end
  started = true
  pcall(function()
    niri.on("WindowsChanged", function(data)
      local list = type(data) == "table" and data.windows or nil
      if type(list) == "table" then C.niriWindows = list end
    end)
    niri.on("WindowOpenedOrChanged", function(data)
      local win = type(data) == "table" and data.window or nil
      if type(win) ~= "table" then return end
      local list, found = {}, false
      for _, old in ipairs(C.niriWindows or {}) do
        if old.id == win.id then
          list[#list + 1] = win
          found = true
        else
          if win.is_focused == true and old.is_focused == true then
            local copy = {}
            for k, v in pairs(old) do copy[k] = v end
            copy.is_focused = false
            list[#list + 1] = copy
          else
            list[#list + 1] = old
          end
        end
      end
      if not found then list[#list + 1] = win end
      C.niriWindows = list
    end)
    niri.on("WindowClosed", function(data)
      local id = type(data) == "table" and data.id or nil
      if id == nil then return end
      local list = {}
      for _, old in ipairs(C.niriWindows or {}) do
        if old.id ~= id then list[#list + 1] = old end
      end
      C.niriWindows = list
    end)
    niri.on("WindowFocusChanged", function(data)
      local id = type(data) == "table" and data.id or nil
      local list = {}
      for _, old in ipairs(C.niriWindows or {}) do
        local copy = {}
        for k, v in pairs(old) do copy[k] = v end
        copy.is_focused = id ~= nil and copy.id == id
        list[#list + 1] = copy
      end
      C.niriWindows = list
    end)
    niri.on("WorkspaceActivated", function(data)
      if type(data) == "table" and data.id ~= nil then
        local targetOutput = nil
        for _, ws in ipairs(C.niriWorkspaces or {}) do
          if ws.id == data.id then targetOutput = ws.output end
        end
        local list = {}
        for _, ws in ipairs(C.niriWorkspaces or {}) do
          local copy = {}
          for k, v in pairs(ws) do copy[k] = v end
          if copy.id == data.id then
            copy.is_active = true
          elseif targetOutput ~= nil and copy.output == targetOutput then
            copy.is_active = false
          end
          if data.focused then copy.is_focused = copy.id == data.id end
          list[#list + 1] = copy
        end
        C.niriWorkspaces = list
      end
      refreshNiriSoon()
    end)
    niri.on("WorkspacesChanged", function(data)
      local list = type(data) == "table" and data.workspaces or nil
      if type(list) == "table" then C.niriWorkspaces = list end
    end)
  end)
  queryNiri()
end

Compositor.start()

return Compositor
