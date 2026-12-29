-- Which local program is listening on a TCP port, for the launcher's :PORT mode.
local Config = require("config")

local P = state {
  query = "",
  loading = false,
  procs = {},
  error = "",
  at = 0,
}

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function scriptPath(name)
  local root = (Config.paths and (Config.paths.config or Config.paths.shellDir)) or ""
  return root .. "/scripts/" .. name
end

local gen = 0
local debounce = nil

local function stopDebounce()
  if debounce then
    debounce:stop()
    debounce = nil
  end
end

local M = { P = P }

function M.clear()
  gen = gen + 1
  stopDebounce()
  if P.query ~= "" or P.loading or #(P.procs or {}) > 0 or P.error ~= "" or P.at ~= 0 then
    P.query = ""
    P.loading = false
    P.procs = {}
    P.error = ""
    P.at = 0
  end
end

function M.lookup(raw)
  local q = trim(raw)
  if q == P.query and (P.loading or (P.at > 0 and (time.now() - P.at) < 1.5)) then
    return
  end
  gen = gen + 1
  local token = gen
  stopDebounce()
  P.query = q
  P.procs = {}
  P.error = ""
  P.at = 0
  if q == "" then
    P.loading = false
    return
  end
  if not q:match("^%d+$") then
    P.loading = false
    P.error = "invalid port"
    P.at = time.now()
    return
  end
  local port = tonumber(q)
  if not port or port < 1 or port > 65535 then
    P.loading = false
    P.error = "invalid port"
    P.at = time.now()
    return
  end
  P.loading = true
  debounce = timer(100, function()
    debounce = nil
    if token ~= gen then return end
    exec({ "python3", scriptPath("tanjun-port.py"), q }, function(out, code)
      if token ~= gen then return end
      P.loading = false
      P.at = time.now()
      local ok, data = pcall(json.decode, tostring(out or ""))
      if code == 0 and ok and type(data) == "table" and data.ok == true then
        P.procs = type(data.procs) == "table" and data.procs or {}
        P.error = ""
      else
        P.procs = {}
        local why = ok and type(data) == "table" and tostring(data.error or "") or ""
        P.error = why ~= "" and why or "port lookup failed"
      end
    end)
  end)
end

return M
