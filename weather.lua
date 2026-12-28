-- Weather text for the launcher, from wttr.in. The service starts only when read.
local Config = require("config")

local function escape(s)
  return (tostring(s or ""):gsub("[^%w%-._~]", function(c)
    return string.format("%%%02X", c:byte())
  end))
end

local function city()
  local svc = Config.C.services
  return tostring((svc and svc.weatherCity) or "")
end

local weather = service {
  name = "tanjun-weather",
  defaults = { text = "" },
  every = "15m",
  run = function(self)
    local url = "https://wttr.in/" .. escape(city()) .. "?format=%c+%t"
    pcall(exec, { "curl", "-s", "--max-time", "4", url }, function(out)
      if not out then return end
      local text = out:match("^%s*(.-)%s*$") or ""
      self.text = text
    end)
  end,
}

local Weather = { city = city }
return setmetatable(Weather, { __index = weather })
