-- Which surface is open, on which monitor, and the values shared by all of them.
local Config = require("config")

local PAGES = {
  { key = "system", label = "SYSTEM", about = "Host, CPU, GPU, memory and storage." },
  { key = "sound", label = "SOUND", about = "Output, microphone and per-program volume." },
  { key = "network", label = "NETWORK", about = "Wi-Fi, VPN and connection state." },
  { key = "bluetooth", label = "BLUETOOTH", about = "Adapter and paired devices." },
  { key = "screen", label = "SCREEN", about = "Desk layout, brightness, night light and outputs." },
  { key = "battery", label = "POWER", about = "Battery and idle timers." },
  { key = "clock", label = "CLOCK", about = "Clock format and extra time zones." },
  { key = "font", label = "FONT", about = "UI, Japanese and icon typefaces." },
  { key = "style", label = "STYLE", about = "Bar edge, material, chrome and motion." },
  { key = "color", label = "COLOR", about = "Wallpaper colors and palette skins." },
}
local page_keys = {}
for i, p in ipairs(PAGES) do page_keys[i] = p.key end

local Ui = state {
  popout = "", popoutMonitor = "", popoutAnchor = "",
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
  barDragging = false, barDragEdge = "", barDragX = 0, barDragY = 0,
  hoverPop = false, hoverButton = "", hoverCard = "",
}

Ui.pages = PAGES
Ui.pageKeys = page_keys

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
  Ui.popout, Ui.popoutMonitor, Ui.popoutAnchor = "", "", ""
  Ui.sidebar, Ui.sidebarMonitor = false, ""
  Ui.launcher, Ui.launcherMonitor = false, ""
  Ui.clipboard, Ui.clipboardMonitor = false, ""
  Ui.overview, Ui.overviewMonitor = false, ""
  Ui.settings, Ui.settingsMonitor = false, ""
  Ui.wallsOpen = false
  Ui.overviewPick, Ui.overviewCount = "", 0
  Ui.hoverPop, Ui.hoverButton, Ui.hoverCard = false, "", ""
end

function Ui.togglePopout(name, monitor)
  if Ui.popout == name and (not monitor or Ui.popoutMonitor == monitor) then
    Ui.popout, Ui.popoutMonitor, Ui.popoutAnchor = "", "", ""
    return
  end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.popout, Ui.popoutMonitor = name, target
end

function Ui.closePopout()
  Ui.popout, Ui.popoutMonitor, Ui.popoutAnchor = "", "", ""
end

function Ui.toggleSidebar(monitor)
  if Ui.sidebar then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.sidebar, Ui.sidebarMonitor = true, target
end

function Ui.toggleLauncher(monitor)
  if Ui.launcher then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.launcher, Ui.launcherMonitor = true, target
end

function Ui.toggleClipboard(monitor)
  if Ui.clipboard then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.clipboard, Ui.clipboardMonitor = true, target
end

function Ui.toggleOverview(monitor)
  if Ui.overview then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.overview, Ui.overviewMonitor = true, target
end

function Ui.toggleSettings(monitor)
  if Ui.settings then Ui.closeMenus(); return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.settings, Ui.settingsMonitor = true, target
end

function Ui.openSettingsPage(id, monitor)
  if id and Ui.pageOk(id) then Ui.settingsPage = id end
  if Ui.settings and (not monitor or Ui.settingsMonitor == monitor) then return end
  local target = monitor or focused()
  Ui.closeMenus()
  Ui.settings, Ui.settingsMonitor = true, target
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
  Ui.wallsOpen = true
  Ui.sidebar, Ui.sidebarMonitor = true, Ui.sidebarMonitor ~= "" and Ui.sidebarMonitor or focused()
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
