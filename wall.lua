-- Wallpapers and palette samples through Tanjun's paint helper.
local Config = require("config")

local paths = Config.paths
local scriptPath = (paths.config or paths.shellDir or "") .. "/scripts/tanjun-paint.py"

local Wall = {
  scriptPath = scriptPath,
  home = paths.home or "",
  wallDir = paths.wallsDir or ((paths.stateDir or "") .. "/walls"),
  legacyDir = paths.legacyWallsDir or ((paths.configHome or "") .. "/hypr/assets/wallpapers"),
  wallDirLegacy = paths.legacyWallsDir or ((paths.configHome or "") .. "/hypr/assets/wallpapers"),
}

local function getTheme()
  local ok, theme = pcall(require, "theme")
  if ok and type(theme) == "table" then return theme end
  return nil
end

local function decodeOut(out)
  if type(out) ~= "string" or out == "" then return nil end
  local ok, d = pcall(json.decode, out)
  if ok and type(d) == "table" then return d end
  return nil
end

local function noteError(err, code)
  local s = type(err) == "string" and err:match("^%s*(.-)%s*$") or ""
  if s ~= "" then
    print("tanjun-paint: " .. s)
  elseif code and code ~= 0 then
    print("tanjun-paint: exited with code " .. tostring(code))
  end
end

local ensuredDirs = {}
local function ensureDir(dir)
  if type(dir) ~= "string" or dir == "" or ensuredDirs[dir] then return end
  ensuredDirs[dir] = true
  if type(exec) == "function" then
    pcall(exec, { "mkdir", "-p", dir })
  end
end
Wall.ensureWallDir = function() ensureDir(Wall.wallDir) end

local function run(args, cb)
  local cmd = { "python3", scriptPath }
  for _, a in ipairs(args or {}) do cmd[#cmd + 1] = tostring(a) end
  pcall(exec, cmd, function(out, code, err)
    noteError(err, code)
    if cb then cb(out, code, err) end
  end)
end

local function decodePercent(s)
  return (s:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

local function urlPath(raw)
  local s = tostring(raw or "")
  if s:sub(1, 7) == "file://" then
    s = decodePercent(s:sub(8))
    if s:sub(1, 9) == "localhost" then s = s:sub(10) end
  end
  return s
end

Wall.urlPath = urlPath

local function slug(s, fallback)
  local t = tostring(s or ""):lower()
  if t ~= "" and t:match("^[a-z0-9_%-]+$") then return t end
  return fallback or ""
end

local function mediaToTheme(out)
  local d = decodeOut(out)
  if d and (d.wall or d.wallStill) then
    local th = getTheme()
    if th and type(th.applyWallMedia) == "function" then
      pcall(th.applyWallMedia, d)
      if type(th.writeState) == "function" then pcall(th.writeState) end
    end
  end
end

function Wall.sample()
  ensureDir(Wall.wallDir)
  run({ "sample" }, function(out)
    local d = decodeOut(out)
    if d and d.accent then
      local th = getTheme()
      if th and type(th.applyWallJson) == "function" then pcall(th.applyWallJson, d) end
    end
  end)
end

function Wall.setWallpaper(path)
  local p = urlPath(path)
  if p == "" then return end
  ensureDir(Wall.wallDir)
  local sample = true
  local thcfg = Config.C.theme
  if thcfg ~= nil and thcfg.sampleWall == false then sample = false end
  if sample then
    run({ "set", p }, function(out)
      local d = decodeOut(out)
      if d and d.accent then
        local th = getTheme()
        if th and type(th.applyWallJson) == "function" then pcall(th.applyWallJson, d) end
      end
    end)
  else
    run({ "wall", p }, function(out)
      mediaToTheme(out)
    end)
  end
end

function Wall.pick(path)
  Wall.setWallpaper(path)
  pcall(function()
    local Ui = require("state")
    if Ui and type(Ui.closeMenus) == "function" then Ui.closeMenus() end
  end)
  return path
end

function Wall.paint(kindArg, nameArg)
  local th = getTheme()
  local kindDefault, nameDefault = "dark", "monochrome"
  if th then
    if type(th.kind) == "function" then kindDefault = th.kind() or kindDefault end
    if type(th.name) == "function" then nameDefault = th.name() or nameDefault end
  end
  local k = slug(kindArg ~= nil and kindArg ~= "" and kindArg or kindDefault, "dark")
  local n = slug(nameArg ~= nil and nameArg ~= "" and nameArg or nameDefault, "")
  if k == "wall" or n == "wall" then
    Wall.sample()
    return
  end
  if n == "" then return end
  ensureDir(Wall.wallDir)
  run({ k, n }, function(out)
    local d = decodeOut(out)
    if not d or next(d) == nil then return end
    local theme = getTheme()
    if not theme then return end
    if (d.wall or d.wallStill) and type(theme.applyWallMedia) == "function" then
      pcall(theme.applyWallMedia, d)
      if type(theme.writeState) == "function" then pcall(theme.writeState) end
    elseif d.accent and type(theme.applyWallJson) == "function" then
      pcall(theme.applyWallJson, d)
    end
  end)
end

function Wall.pause()
  run({ "pause" })
end

function Wall.resume()
  run({ "resume" })
end

function Wall.restore()
  run({ "restore" })
end

function Wall.listDir(folder, cb)
  if type(folder) ~= "string" or folder == "" or folder:find("%z") then
    if cb then pcall(cb, {}) end
    return
  end
  local cmd
  if folder == Wall.wallDir then
    ensureDir(folder)
    cmd = {
      "sh", "-c",
      'mkdir -p "$1" && find "$1" -mindepth 1 -maxdepth 1 -printf "%y\\t%f\\t%p\\n"',
      "sh", folder,
    }
  else
    cmd = {
      "find", folder, "-mindepth", "1", "-maxdepth", "1",
      "-printf", "%y\t%f\t%p\n",
    }
  end
  pcall(exec, cmd, function(out, code, err)
    noteError(err, code)
    local list = {}
    if out and out ~= "" then
      local videos = { mp4 = true, webm = true, mkv = true, mov = true, m4v = true }
      local images = { png = true, jpg = true, jpeg = true, webp = true, bmp = true, gif = true }
      for line in out:gmatch("[^\r\n]+") do
        local ty, name, path = line:match("^([^\t]+)\t([^\t]*)\t(.+)$")
        if ty and name and path then
          local low = name:lower()
          local ext = low:match("%.([%w]+)$")
          local isDir = ty == "d"
          local isVideo = ext ~= nil and videos[ext] == true
          local isImage = ext ~= nil and images[ext] == true
          if isDir then
            list[#list + 1] = { name = name, path = path, dir = true, video = false }
          elseif isVideo or isImage then
            list[#list + 1] = { name = name, path = path, dir = false, video = isVideo }
          end
        end
      end
    end
    table.sort(list, function(a, b)
      if a.dir ~= b.dir then return a.dir end
      local an, bn = a.name:lower(), b.name:lower()
      if an == bn then return a.name < b.name end
      return an < bn
    end)
    if cb then pcall(cb, list) end
  end)
end

function Wall.wallStill()
  local th = getTheme()
  if th and type(th.wallStill) == "function" then
    local ok, v = pcall(th.wallStill)
    if ok and type(v) == "string" then return v end
  end
  return ""
end

function Wall.wall()
  local th = getTheme()
  if th and type(th.wall) == "function" then
    local ok, v = pcall(th.wall)
    if ok and type(v) == "string" then return v end
  end
  return ""
end

-- Make sure the default picks folder exists when the shell starts.
ensureDir(Wall.wallDir)

return Wall
