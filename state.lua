-- Which surface is open, on which monitor, and the values shared by all of them.
local Config = require("config")

local PAGES = {
  { key = "system", label = "System", icon = "󰒓", about = "Host, kernel, and session" },
  { key = "sound", label = "Sound", icon = "", about = "Volume, outputs, microphones" },
  { key = "screen", label = "Screen", icon = "󰍹", about = "Outputs, scale, and night light" },
  { key = "battery", label = "Battery", icon = "󰁹", about = "Idle, dim, lock, and sleep" },
  { key = "network", label = "Network", icon = "󰖩", about = "Wi-Fi, VPN, and scanning" },
  { key = "bluetooth", label = "Bluetooth", icon = "󰂯", about = "Adapter, devices, and pairing" },
  { key = "font", label = "Font", icon = "󰛖", about = "Families, icons, and UI size" },
  { key = "clock", label = "Clock", icon = "󰥔", about = "Clock format and time zones" },
  { key = "style", label = "Style", icon = "󰀼", about = "Chrome, motion, and speed" },
  { key = "color", label = "Color", icon = "󰏘", about = "Palettes and wallpaper" },
}
local page_keys = {}
for i, p in ipairs(PAGES) do page_keys[i] = p.key end

local Ui = state {
  popout = "", popoutMonitor = "", popoutAnchor = "", popoutKeep = "",
  sidebar = false, sidebarMonitor = "",
  launcher = false, launcherMonitor = "",
  clipboard = false, clipboardMonitor = "",
  overview = false, overviewMonitor = "",
  settings = false, settingsMonitor = "",
  settingsPage = "system",
  wallsOpen = false,
  wallFolder = require("config").paths.wallsDir,
  dnd = require("config").C.notifications.dnd == true,
  locked = false,
  overviewPick = "", overviewCount = 0,
  overviewNudge = 0, overviewCommit = 0,
  launcherReady = false, clipboardReady = false, overviewReady = false,
  settingsReady = false, sidebarReady = false,
  launcherCatchAway = false,
  barDragging = false, barDragEdge = "", barDragX = 0, barDragY = 0,
  hoverPop = false, hoverButton = "", hoverCard = "",
}

Ui.pages = PAGES
Ui.pageKeys = page_keys

local function setReady(kind)
  Ui.launcherReady = kind == "launcher"
  Ui.clipboardReady = kind == "clipboard"
  Ui.overviewReady = kind == "overview"
  Ui.settingsReady = kind == "settings"
  Ui.sidebarReady = kind == "sidebar"
end

local function focused()
  local ok, comp = pcall(require, "compositor")
  if ok and comp and comp.focusedOutput then return comp.focusedOutput() or "" end
  return ""
end

function Ui.pageOk(id)
  for _, k in ipairs(page_keys) do if k == id then return true end end
  return false
end

function Ui.closeMenus()
  Ui.popout, Ui.popoutMonitor, Ui.popoutAnchor, Ui.popoutKeep = "", "", "", ""
  Ui.sidebar, Ui.sidebarMonitor = false, ""
  Ui.launcher, Ui.launcherMonitor = false, ""
  Ui.clipboard, Ui.clipboardMonitor = false, ""
  Ui.overview, Ui.overviewMonitor = false, ""
  Ui.settings, Ui.settingsMonitor = false, ""
  Ui.wallsOpen = false
  Ui.overviewPick, Ui.overviewCount = "", 0
  Ui.hoverPop, Ui.hoverButton, Ui.hoverCard = false, "", ""
  setReady(nil)
end

function Ui.togglePopout(name, monitor)
  if Ui.popout == name and (not monitor or Ui.popoutMonitor == monitor) then
    Ui.closeMenus()
    return
  end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.popout, Ui.popoutMonitor, Ui.popoutKeep = name, target, name
end

function Ui.closePopout()
  Ui.popout, Ui.popoutMonitor, Ui.popoutAnchor, Ui.popoutKeep = "", "", "", ""
end

function Ui.toggleSidebar(monitor)
  if Ui.sidebar then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.sidebar, Ui.sidebarMonitor = true, target
  setReady("sidebar")
end

function Ui.toggleLauncher(monitor)
  if Ui.launcher then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.launcher, Ui.launcherMonitor = true, target
  setReady("launcher")
end

function Ui.toggleClipboard(monitor)
  if Ui.clipboard then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.clipboard, Ui.clipboardMonitor = true, target
  setReady("clipboard")
end

function Ui.toggleOverview(monitor)
  if Ui.overview then
    -- Super+Tab while the overview is open advances the pick instead of closing it.
    Ui.overviewNudge = (Ui.overviewNudge or 0) + 1
    return
  end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.overviewPick, Ui.overviewCount = "", 0
  Ui.overview, Ui.overviewMonitor = true, target
  setReady("overview")
end

function Ui.confirmOverview()
  if not Ui.overview then return end
  Ui.overviewCommit = (Ui.overviewCommit or 0) + 1
end

function Ui.toggleSettings(monitor)
  if Ui.settings then Ui.closeMenus(); return end
  if not Ui.pageOk(Ui.settingsPage) then Ui.settingsPage = "system" end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.settings, Ui.settingsMonitor = true, target
  setReady("settings")
end

function Ui.openSettingsPage(id, monitor)
  if type(id) ~= "string" or not Ui.pageOk(id) then return end
  Ui.settingsPage = id
  if Ui.settings and (not monitor or Ui.settingsMonitor == monitor) then return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.settingsPage = id
  Ui.settings, Ui.settingsMonitor = true, target
  setReady("settings")
end

function Ui.toggleDnd()
  local on = not (Config.C.notifications.dnd == true)
  Config.update("notifications", { dnd = on })
  Ui.dnd = on
  return on
end

function Ui.setDnd(on)
  Config.update("notifications", { dnd = on == true })
  Ui.dnd = on == true
end

function Ui.openWalls()
  local target = (Ui.sidebar and Ui.sidebarMonitor ~= "") and Ui.sidebarMonitor or focused()
  Ui.closeMenus()
  Ui.wallFolder = Config.paths.wallsDir or Ui.wallFolder
  Ui.sidebar, Ui.sidebarMonitor = true, target
  Ui.wallsOpen = true
  setReady("sidebar")
end

function Ui.setWallFolder(path)
  Ui.wallFolder = path
end

function Ui.isFocused(monitorName)
  local f = focused()
  if f == "" then return true end
  return monitorName == f
end

function Ui.overlayFor(monitor, name)
  if name == "launcher" then return Ui.launcher and Ui.launcherMonitor == monitor.name end
  if name == "clipboard" then return Ui.clipboard and Ui.clipboardMonitor == monitor.name end
  if name == "overview" then return Ui.overview and Ui.overviewMonitor == monitor.name end
  if name == "settings" then return Ui.settings and Ui.settingsMonitor == monitor.name end
  if name == "sidebar" then return Ui.sidebar and Ui.sidebarMonitor == monitor.name end
  if name == "popout" then return Ui.popout ~= "" and Ui.popoutMonitor == monitor.name end
  return false
end

return Ui
